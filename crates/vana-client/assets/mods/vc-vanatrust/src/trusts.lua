-- Vanadreams trust client: roster protocol v1 (!trustroster), !trustgear, !trustuse, !trustgambit.

local party = require("src.party")
local control = require("src.control")
local gambitlist = require("src.gambitlist")
local gearwindow = require("src.gearwindow")

local M = {}

local function default_transmit(line)
  local clean = line:gsub("^/say ", "")
  if packets and packets.inject_out then
    local pad = math.ceil((2 + #clean + 1) / 4) * 4 - (2 + #clean)
    local body = "\0\0" .. clean .. string.rep("\0", pad)
    if pcall(packets.inject_out, 0xB5, body) then return true end
  end
  M.H.say(line)
  return false
end

M.H = {
  party = function() return game.party() end,
  player = function() return game.player and game.player() or nil end,
  zone = function() return game.zone and game.zone() or nil end,
  job = function(id) return res.job(id) end,
  item = function(id) return res.item and res.item(id) or nil end,
  items = function(bag) return game.items and game.items(bag) or {} end,
  say = function(line) commands.run(line) end,
  transmit = default_transmit,
  now = function() return clock() end,
  print = function(text) chat.add(text) end,
}

M.key = party.key
M.pretty = party.pretty

local function name_matches(a, b)
  if M.key(a) == M.key(b) then return true end
  local ba = M.key((a or ""):gsub("%s+[IiVvXx]+$", ""))
  local bb = M.key((b or ""):gsub("%s+[IiVvXx]+$", ""))
  return ba ~= "" and ba == bb
end

M.SLOT_LABELS = {
  [0] = "Main", "Sub", "Range", "Ammo", "Head", "Body", "Hands", "Legs", "Feet",
  "Neck", "Waist", "L. Ear", "R. Ear", "L. Ring", "R. Ring", "Back",
}

M.EQUIP_BAGS = { 0, 8, 10, 11, 12, 13, 14, 15, 16 }

M.STANDARD_SETS = {
  "engaged", "weaponskill", "ability", "cure", "enhancing", "nuke", "enfeebling", "song",
}

M.CATEGORIES = {
  "cure", "nuke", "enfeebling", "enhancing", "dark", "divine", "song",
  "ninjutsu", "bluemagic", "geomancy", "summoning", "magic", "ability", "weaponskill",
}

M.CONDITIONS = {
  { 0, "Always", 0, 0 },
  { 1, "HP below %", 100, 5 },
  { 2, "HP at least %", 100, 5 },
  { 3, "MP below %", 100, 5 },
  { 4, "MP at least %", 100, 5 },
  { 5, "TP below", 3000, 100 },
  { 6, "TP at least", 3000, 100 },
  { 28, "HP missing", 9999, 100 },
}

M.TARGETS = { [0] = "Self", [1] = "Party", [2] = "Enemy", [3] = "Owner" }

local info = {}
local info_version = 0
local pending_uses = {}
local asked, echoes = {}, {}
local use_ask_at = {}
local queue, send_at = {}, 0
local builder = nil
local party_sig = ""
local roster, owner, zone_id = {}, nil, nil
local confirmed, pending_roster = {}, {}
local request, sequence, next_roster = nil, 0, 0
local versioned, attempted, legacy_at = false, false, nil
local pending_save = {}
local pending_gear_save = {}
local gambits, pending_gambits, gambit_error = {}, {}, {}
local gambit_version, list_version, wear_version = false, false, false
local USE_RETRY = 8
local ROSTER_INTERVAL = 10

local function now_fn() return M.H.now() end
M.lists = gambitlist.new(function(cmd) M.enqueue("list:" .. cmd, "/say " .. cmd) end, now_fn)
M.wear = gearwindow.new(function(cmd) M.enqueue("wear:" .. cmd, "/say " .. cmd) end, now_fn)

-- Server-confirmed order / option state (contracts/orders.json).
local LEADS_MODE = { defend = true, camp = true, hunt = true }
local orders_state = { known = {}, pressed = {}, asked = {}, quiet = {}, notice = nil }
M.orders = {}

function M.orders.reset(same_player)
  orders_state.pressed, orders_state.asked, orders_state.quiet, orders_state.notice = {}, {}, {}, nil
  orders_state.known.order, orders_state.known.leader, orders_state.known.why = nil, nil, nil
  if not same_player then orders_state.known = {} end
end

function M.orders.press(kind, value, cmd, seconds)
  orders_state.pressed[kind] = { value = value, expires = M.H.now() + (seconds or 8) }
  orders_state.notice = nil
  M.send_now("/say " .. cmd)
end

function M.orders.current(kind)
  local p = orders_state.pressed[kind]
  if p then return p.value end
  return orders_state.known[kind]
end

function M.orders.notice() return orders_state.notice end
function M.orders.clear_notice() orders_state.notice = nil end
function M.orders.set_known(kind, value) orders_state.known[kind] = value end

local function orders_learn(kind, value)
  orders_state.known[kind], orders_state.pressed[kind] = value, nil
end

function M.orders.question(kind, cmd)
  if orders_state.known[kind] ~= nil or orders_state.pressed[kind] then return end
  local a = orders_state.asked[kind] or { count = 0, at = 0 }
  local t = M.H.now()
  if a.count >= 2 or t < a.at then return end
  orders_state.asked[kind] = { count = a.count + 1, at = t + 30 }
  orders_state.quiet[kind] = true
  M.enqueue("q:" .. kind, "/say " .. cmd)
end

function M.orders.roster(trusts_map)
  local order, leader, auto, why = nil, nil, nil, false
  for id, t in pairs(trusts_map) do
    order = t.order
    if ("," .. (t.roles or "") .. ","):find(",puller,", 1, true) then leader = id end
    if t.gear == "auto" or t.gear == "mixed" then auto = true
    elseif t.gear == "off" then auto = false end
    if t.decision and t.decision ~= "diagnostics off" then why = true end
  end
  if not orders_state.pressed.order then orders_state.known.order = order end
  if not orders_state.pressed.leader then orders_state.known.leader = leader end
  if auto ~= nil and not orders_state.pressed.gear then orders_state.known.gear = auto end
  if why and not orders_state.pressed.why then orders_state.known.why = true end
end

function M.orders.tick()
  local t = M.H.now()
  for kind, p in pairs(orders_state.pressed) do
    if t >= p.expires then
      orders_state.pressed[kind] = nil
      orders_state.notice = "The server did not answer. Please press it again."
      info_version = info_version + 1
    end
  end
end

function M.orders.read(text)
  local clean = text:gsub("[\30\31].", ""):gsub("^%s*%[?%d%d?:%d%d[:%d]*%s*[AaPp]?[Mm]?%]?%s*", "")
  local order = clean:match("^Trust order: (%a+)")
  if order then orders_learn("order", order); info_version = info_version + 1; return false end
  local pull, who = clean:match("^Aggro order: (%a+); defend (%w+)%.")
  if pull then
    orders_learn("protect", who == "me" and "me" or tonumber(who))
    if pull ~= "defend" then
      orders_learn("pull", pull)
    else
      if orders_state.known.order == "hunt" then orders_state.known.pull = nil end
      if LEADS_MODE[orders_state.known.order] then orders_state.known.order = "defend" end
    end
    info_version = info_version + 1
    return false
  end
  if clean:find("^Aggro: ") then
    if orders_state.pressed.leader then orders_learn("leader", orders_state.pressed.leader.value); info_version = info_version + 1 end
    return false
  end
  if clean:find("^You have no trust called ") or clean:find("^Protected player must be ") then
    orders_state.pressed.leader, orders_state.pressed.protect, orders_state.pressed.pull = nil, nil, nil
    info_version = info_version + 1
    return false
  end
  local team = clean:match("^Trust coordination: (%a+)")
  if team then
    orders_learn("team", team == "on")
    info_version = info_version + 1
    local hide = orders_state.quiet.team
    orders_state.quiet.team = nil
    return hide == true
  end
  local auto = clean:match("^Trust gear auto%-pick is (%a+)")
  if auto then
    if not orders_state.pressed.gear then orders_state.known.gear = (auto == "on") end
    info_version = info_version + 1
    local hide = orders_state.quiet.gear
    orders_state.quiet.gear = nil
    return hide == true
  end
  if clean:find("^Trust gear: the server picks sets") then orders_learn("gear", true); info_version = info_version + 1
  elseif clean:find("^Trust gear: the server will not pick") then orders_learn("gear", false); info_version = info_version + 1
  elseif clean:find("^Trust diagnostics enabled") then orders_learn("why", true); info_version = info_version + 1
  elseif clean:find("^Trust diagnostics disabled") then orders_learn("why", false); info_version = info_version + 1 end
  return false
end

local function trust_store()
  local st = storage.character
  st.trustgear = st.trustgear or {}
  local s = st.trustgear
  s.sent = s.sent or {}
  s.own = s.own or {}
  return s
end

function M.snapshot()
  local s = trust_store()
  return {
    info = info,
    info_version = info_version,
    disabled = s.disabled,
    auto_gear = s.auto_gear,
    own = s.own,
    sent = s.sent,
    versioned = versioned,
    gambit_version = gambit_version,
    confirmed = confirmed,
    pending_save = pending_save,
    gambits = gambits,
    pending_gambits = pending_gambits,
    gambit_error = gambit_error,
  }
end

function M.bind_builder(b)
  builder = b
end

function M.set_sent(name, map)
  trust_store().sent[name] = map
  info_version = info_version + 1
end

function M.trust_built(name, from_cache)
  M.H.print("Trust: " .. name .. ": " .. (from_cache and "sets ready" or "sets built"))
  info_version = info_version + 1
end

function M.enabled()
  return settings.get("on") ~= false and not trust_store().disabled
end

function M.enqueue(key, line)
  for _, q in ipairs(queue) do
    if q.key == key then q.line = line return end
  end
  queue[#queue + 1] = { key = key, line = line }
end

function M.send_now(line)
  local now = M.H.now()
  if not M.H.transmit(line) then
    local echo = line:gsub("^/say ", "")
    echoes[echo] = now + 8
  end
end
function M.enqueue_front(key, line)
  for i, q in ipairs(queue) do
    if q.key == key then
      table.remove(queue, i)
      break
    end
  end
  table.insert(queue, 1, { key = key, line = line })
end

local function say(text) M.H.print("Trust: " .. text) end

function M.called()
  return party.trusts(M.H.party, M.H.job)
end

local function queue_remove_trust(id)
  for i = #queue, 1, -1 do
    if tonumber(queue[i].line:match("^/say !%w+ (%d+) ")) == id then
      table.remove(queue, i)
    end
  end
end

local function clear_gambits(id)
  gambits[id], pending_gambits[id], gambit_error[id] = nil, nil, nil
  M.lists.forget(id)
  M.wear.forget(id)
end

local function reconcile(order, now)
  local me = M.H.player()
  local player = me and me.id or nil
  local zone = M.H.zone()
  local current = {}
  for _, t in ipairs(order) do
    current[t.id] = t.name
  end
  local changed = false
  for id in pairs(current) do
    if roster[id] ~= current[id] then changed = true end
  end
  for id, name in pairs(roster) do
    if owner ~= player or zone_id ~= zone or current[id] ~= name then
      changed = true
      asked[id], info[id], use_ask_at[id], pending_uses[id] = nil, nil, nil, nil
      confirmed[id], pending_roster[id], pending_save[id], pending_gear_save[id] = nil, nil, nil, nil
      clear_gambits(id)
      if builder then builder.forget_trust(id) end
      queue_remove_trust(id)
    end
  end
  if owner ~= player or zone_id ~= zone then
    local same_player = (owner == player)
    confirmed, pending_roster, info, asked, use_ask_at, pending_uses = {}, {}, {}, {}, {}, {}
    pending_save, pending_gear_save, queue = {}, {}, {}
    gambits, pending_gambits, gambit_error = {}, {}, {}
    gambit_version, list_version, wear_version = false, false, false
    M.lists.reset()
    M.wear.reset()
    M.orders.reset(same_player)
    request, next_roster, versioned, attempted, legacy_at = nil, 0, false, false, nil
  elseif changed and (versioned or not legacy_at or now < legacy_at) then
    request, next_roster, pending_roster, attempted, legacy_at = nil, 0, {}, false, nil
    for i = #queue, 1, -1 do
      if queue[i].key == "roster" then table.remove(queue, i) end
    end
  end
  roster, owner, zone_id = current, player, zone
end

local function writable(id, now)
  if not next(roster) then return true end
  if not roster[id] then return false end
  if versioned then return confirmed[id] ~= nil end
  return legacy_at ~= nil and now >= legacy_at
end

local function ask_trust(id, now)
  now = now or M.H.now()
  if asked[id] and (info[id] or now < asked[id] + 20) then return end
  asked[id] = now
  M.enqueue(id .. " info", string.format("/say !trustgear %d info", id))
  M.enqueue(id .. " off", string.format("/say !trustuse %d info", id))
end

local function rule_identity(rule)
  return rule.key .. (rule.copy and ":copy" or ":base")
end

local function matching_gambit(nonce, entity, spell)
  local id = tonumber(entity)
  local status = versioned and gambit_version and confirmed[id]
  local operation = pending_gambits[id]
  if operation and status and (not next(roster) or roster[id])
    and operation.owner == owner and operation.zone == zone_id
    and operation.nonce == nonce and operation.spell == tonumber(spell)
    and status.spell == operation.spell
  then
    return operation, id
  end
end

local function apply_uses(id, list)
  local i = info[id]
  if not i then
    pending_uses[id] = pending_uses[id] or {}
    pending_uses[id][#pending_uses[id] + 1] = list
    return
  end
  i.uses = i.uses or {}
  local seen = {}
  for idx, u in ipairs(i.uses) do seen[u.name] = idx end
  for name_u, kind in list:gmatch("([%w_%-']+):(%a+)") do
    local at = seen[name_u]
    if at then
      i.uses[at].kind = kind
    else
      i.uses[#i.uses + 1] = { name = name_u, kind = kind }
      seen[name_u] = #i.uses
    end
  end
  i.uses_ready = true
  info_version = info_version + 1
end

local function server_line(text)
  local at = text:find("[V", 1, true)
  if not at then return nil end
  local before = text:sub(1, at - 1):gsub("[\30\31].", ""):gsub("[AaPp][Mm]", "")
  if before:find("%a") then return nil end
  return text:sub(at)
end

function M.filter(text)
  local now = M.H.now()
  local line = server_line(text)
  if not line then
    if M.orders.read(text) then return false end
    if next(echoes) and (
      text:find("!trustgear ", 1, true)
      or text:find("!trustuse ", 1, true)
      or text:find("!trustroster ", 1, true)
      or text:find("!trustgambit ", 1, true)
    ) then
      for echo_line, expires in pairs(echoes) do
        if expires < now then
          echoes[echo_line] = nil
        elseif text:find(echo_line, 1, true) then
          echoes[echo_line] = nil
          return false
        end
      end
    end
    return nil
  end
  text = line

  local nonce, player, entity, master_id, level, name, owner_level, roles, order_mode, gear, decision =
    text:match("%[VT 1%] (%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([^|]*)|(%d+)|([^|]*)|([^|]*)|([^|]*)|([^\r\n]*)")
  if nonce then
    entity = tonumber(entity)
    local player_ok = owner == nil or tonumber(player) == owner
    local roster_ok = not next(roster) or (roster[entity] and name_matches(roster[entity], name))
    if nonce == request and player_ok and roster_ok then
      pending_roster[entity] = {
        spell = tonumber(master_id),
        level = level,
        owner_level = owner_level,
        roles = roles,
        order = order_mode,
        gear = gear,
        decision = decision,
      }
    end
    return false
  end

  if M.lists.read(text) or M.wear.read(text) then
    info_version = info_version + 1
    return false
  end

  local done, who, feature, extra, more = text:match("%[VT end%] (%d+)|(%d+)|?(%w*)|?(%w*)|?(%w*)")
  if done then
    local who_ok = owner == nil or tonumber(who) == owner
    if done == request and who_ok then
      for id, status in pairs(confirmed) do
        if not pending_roster[id] or pending_roster[id].spell ~= status.spell then
          clear_gambits(id)
        end
      end
      confirmed = pending_roster
      pending_roster = {}
      versioned = true
      gambit_version = (feature == "gambit1")
      list_version = (extra == "list1")
      wear_version = (more == "gear1")
      M.orders.roster(confirmed)
      if not gambit_version then
        gambits, pending_gambits, gambit_error = {}, {}, {}
      end
      for id in pairs(info) do
        if not confirmed[id] then
          info[id], asked[id], pending_save[id], pending_gear_save[id] = nil, nil, nil, nil
        end
      end
      for id in pairs(confirmed) do
        if M.enabled() then ask_trust(id, now) end
      end
      info_version = info_version + 1
    end
    return false
  end

  local vn, ve, vs, vk, vc, vcond, varg, vtarget, vorig, vprio, venabled, veditable, vaction =
    text:match("%[VT g2%] (%d+)|(%d+)|(%d+)|([0-9a-f]+)|([01])|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([01])|([01])|([^\r\n]*)")
  if vn then
    local op = matching_gambit(vn, ve, vs)
    if op and #vk == 16 then
      local rule = {
        key = vk, copy = (vc == "1"), condition = tonumber(vcond), argument = tonumber(varg),
        target = tonumber(vtarget), original_target = tonumber(vorig), priority = tonumber(vprio),
        enabled = (venabled == "1"), editable = (veditable == "1"), action = vaction,
      }
      local ident = rule_identity(rule)
      if not op.rules[ident] then
        op.count = (op.count or 0) + 1
        rule.sequence = op.count
        op.rules[ident] = rule
      end
    end
    return false
  end

  local wn, we, ws, wk, wc, when_txt = text:match("%[VT g2w%] (%d+)|(%d+)|(%d+)|([0-9a-f]+)|([01])|([^\r\n]*)")
  if wn then
    local op = matching_gambit(wn, we, ws)
    local rule = op and op.rules[wk .. (wc == "1" and ":copy" or ":base")]
    if rule then rule.when = when_txt end
    return false
  end

  local gn, ge, gs, gk, gc, cond, arg, tgt, orig_tgt, prio, en, act =
    text:match("%[VT gambit%] (%d+)|(%d+)|(%d+)|([0-9a-f]+)|([01])|(%d+)|(%d+)|(%d+)|(%d+)|(%d+)|([01])|([^\r\n]*)")
  if gn then
    local op = matching_gambit(gn, ge, gs)
    if op and #gk == 16 then
      local rule = {
        key = gk,
        copy = (gc == "1"),
        condition = tonumber(cond),
        argument = tonumber(arg),
        target = tonumber(tgt),
        original_target = tonumber(orig_tgt),
        priority = tonumber(prio),
        enabled = (en == "1"),
        editable = true,
        action = act,
      }
      local ident = rule_identity(rule)
      if not op.rules[ident] then
        op.count = (op.count or 0) + 1
        rule.sequence = op.count
        op.rules[ident] = rule
      end
    end
    return false
  end

  local gn_end, ge_end, gs_end = text:match("%[VT gambit end%] (%d+)|(%d+)|(%d+)")
  if gn_end then
    local op, id = matching_gambit(gn_end, ge_end, gs_end)
    if op then
      gambits[id] = op.rules
      pending_gambits[id] = nil
      gambit_error[id] = nil
      info_version = info_version + 1
    end
    return false
  end

  local gn_err, ge_err, gs_err, reason = text:match("%[VT gambit error%] (%d+)|(%d+)|(%d+)|([^\r\n]*)")
  if gn_err then
    local op, id = matching_gambit(gn_err, ge_err, gs_err)
    if op then
      pending_gambits[id] = nil
      gambit_error[id] = reason
      info_version = info_version + 1
    end
    return false
  end

  local saved_id, spell_id, saved_nonce = text:match("%[VG saved%] (%d+)|(%d+)|(%d+)")
  if saved_id then
    local id = tonumber(saved_id)
    local save = pending_save[id]
    local gsave = pending_gear_save[id]
    local status = confirmed[id]
    if save and status and status.spell == tonumber(spell_id) and save.nonce == saved_nonce then
      if save.reset then
        info[id], asked[id], use_ask_at[id] = nil, nil, nil
        ask_trust(id)
      elseif info[id] then
        info[id].off = info[id].off or {}
        info[id].off[save.key] = save.off and true or nil
      end
      pending_save[id] = nil
      info_version = info_version + 1
    end
    if gsave and status and status.spell == tonumber(spell_id) and gsave.nonce == saved_nonce then
      pending_gear_save[id] = nil
      info_version = info_version + 1
    end
    return false
  end

  local id, tname, job, sub, tlevel = text:match("%[VG trust%] (%d+)|([^|]*)|(%d+)|(%d+)|(%d+)")
  if id then
    id = tonumber(id)
    if next(roster) and (not asked[id] or not writable(id, now) or not name_matches(roster[id], tname)) then
      return false
    end
    local reply_spell = tonumber(text:match("|(%d+)|save1"))
    if versioned and confirmed[id] and (not reply_spell or reply_spell ~= confirmed[id].spell) then
      return false
    end
    local old = info[id]
    local nj, nsub, nlvl = tonumber(job), tonumber(sub), tonumber(tlevel)
    local same = old and old.job == nj and old.sub == nsub and old.level == nlvl
    info[id] = {
      name = tname, job = nj, sub = nsub, level = nlvl,
      uses = same and old.uses or {}, uses_ready = same and old.uses_ready or false,
      off = old and old.off or {},
    }
    local pending = pending_uses[id]
    if pending then
      pending_uses[id] = nil
      for _, chunk in ipairs(pending) do apply_uses(id, chunk) end
    end
    info_version = info_version + 1
    return false
  end

  local off_id, off_list = text:match("%[VG off%] (%d+)|([^\r\n]*)")
  if off_id then
    local num_id = tonumber(off_id)
    local i = info[num_id]
    if i then
      i.off = {}
      for k in off_list:gmatch("%w+") do i.off[k] = true end
      info_version = info_version + 1
    end
    return false
  end

  local uses_id, list = text:match("%[VG uses%] (%d+)|([^\r\n]*)")
  if uses_id then
    apply_uses(tonumber(uses_id), list)
    return false
  end

  if next(echoes) and (
    text:find("!trustgear ", 1, true)
    or text:find("!trustuse ", 1, true)
    or text:find("!trustroster ", 1, true)
    or text:find("!trustgambit ", 1, true)
  ) then
    for line, expires in pairs(echoes) do
      if expires < now then
        echoes[line] = nil
      elseif text:find(line, 1, true) then
        echoes[line] = nil
        return false
      end
    end
  end
end

function M.install()
  filters.chat(function(text)
    local r = M.filter(text)
    if r == false then return false end
  end)
end

function M.poll_roster(force)
  if not M.enabled() then return end
  local order = M.called()
  local now = M.H.now()
  reconcile(order, now)
  if #order == 0 then return end
  if force or ((versioned or not attempted) and now >= next_roster) then
    attempted = true
    sequence = sequence + 1
    request = tostring(sequence)
    pending_roster = {}
    M.enqueue("roster", "/say !trustroster 1 " .. request)
    next_roster = now + ROSTER_INTERVAL
  end
end

function M.tick()
  local now = M.H.now()
  if not M.enabled() then
    M.flush_queue(now)
    return
  end
  local order = M.called()
  reconcile(order, now)

  local sig = {}
  for _, t in ipairs(order) do sig[#sig + 1] = t.id .. ":" .. t.job_id .. ":" .. t.level end
  sig = table.concat(sig, ",")
  if sig ~= party_sig then
    party_sig = sig
    if #order > 0 and (versioned or not attempted) then
      M.poll_roster(true)
    end
  end

  for _, t in ipairs(order) do
    if t.level > 0 and writable(t.id, now) then
      ask_trust(t.id, now)
    end
    local i = info[t.id]
    if i and not i.uses_ready and now > (use_ask_at[t.id] or 0) then
      use_ask_at[t.id] = now + USE_RETRY
      M.enqueue(t.id .. " off", string.format("/say !trustuse %d info", t.id))
    end
  end

  for id, save in pairs(pending_save) do
    if save.expires and now >= save.expires then
      pending_save[id], info[id], asked[id], use_ask_at[id] = nil, nil, nil, nil
      info_version = info_version + 1
    end
  end

  for id, gsave in pairs(pending_gear_save) do
    if gsave.expires and now >= gsave.expires then
      pending_gear_save[id] = nil
      info_version = info_version + 1
    end
  end

  for id, op in pairs(pending_gambits) do
    if op.expires and now >= op.expires then
      pending_gambits[id] = nil
      gambits[id] = nil
      gambit_error[id] = "No gambit response. Refresh to check saved rules (older servers may only support action switches)."
      info_version = info_version + 1
    end
  end

  M.lists.tick()
  M.wear.tick()
  M.orders.tick()
  M.flush_queue(now)
end

function M.flush_queue(now)
  now = now or M.H.now()
  while #queue > 0 do
    if now < send_at then return end
    local q = table.remove(queue, 1)
    if q.line:find("^/say !trustroster ") and not versioned then
      legacy_at = now + 5
    end
    local uid, nonce = q.line:match("^/say !trustuse (%d+) @%d+:(%d+) ")
    local save = uid and pending_save[tonumber(uid)]
    if save and save.nonce == nonce then
      save.expires = now + 10
    end
    local gear_id, gear_nonce = q.line:match("^/say !trustgear (%d+) @%d+:(%d+) ")
    local gsave = gear_id and pending_gear_save[tonumber(gear_id)]
    if gsave and gsave.nonce == gear_nonce then
      gsave.expires = now + 10
    end
    local gid, gspell, gnonce = q.line:match("^/say !trustgambit (%d+) (%d+) (%d+) ")
    local dropped = false
    if gid then
      local num_id = tonumber(gid)
      local op = pending_gambits[num_id]
      local status = confirmed[num_id]
      if not op or op.nonce ~= gnonce or op.owner ~= owner or op.zone ~= zone_id
        or not status or status.spell ~= tonumber(gspell) or (next(roster) and not roster[num_id])
      then
        dropped = true
      else
        op.expires = now + 15
      end
    end
    if not dropped then
      if not M.H.transmit(q.line) then
        local echo = q.line:gsub("^/say ", "")
        echoes[echo] = now + 8
        send_at = now + 1.2
        return
      end
    end
  end
end

function M.uses_of(t)
  local i = t and info[t.id]
  if not i then return {} end
  local off = i.off or {}
  local out = {}
  for _, u in ipairs(i.uses or {}) do
    out[#out + 1] = { name = u.name, kind = u.kind, off = off[M.key(u.name)] == true }
  end
  return out
end

function M.category_off(t, category)
  local i = t and info[t.id]
  local off = i and i.off
  return off and off[M.key(category)] == true or false
end

function M.info_of(t) return t and info[t.id] end
function M.server_status(t) return t and confirmed[t.id] end
function M.save_pending(t) return t and pending_save[t.id] ~= nil end
function M.gear_save_pending(t) return t and pending_gear_save[t.id] ~= nil end
function M.queued() return #queue end
function M.is_versioned() return versioned end
function M.gambit_supported() return versioned and gambit_version end
function M.list_supported() return versioned and list_version end
function M.wear_supported() return versioned and wear_version end
function M.gambits_loaded(t) return t and gambits[t.id] ~= nil end
function M.gambit_pending(t) return t and pending_gambits[t.id] ~= nil end
function M.gambit_error(t) return t and gambit_error[t.id] end

function M.gambits_of(t)
  local map = t and gambits[t.id]
  if not map then return {} end
  local out = {}
  for _, rule in pairs(map) do out[#out + 1] = rule end
  table.sort(out, function(a, b)
    if a.priority == b.priority then return (a.sequence or 0) < (b.sequence or 0) end
    return a.priority < b.priority
  end)
  return out
end

function M.gambit_rule(t, ident)
  local map = t and gambits[t.id]
  return map and ident and map[ident] or nil
end

function M.condition_meta(value)
  for idx, c in ipairs(M.CONDITIONS) do
    if c[1] == value then return idx, c end
  end
  return 1, M.CONDITIONS[1]
end

local function queue_gambit(t, cmd)
  if not t then return false end
  local status = versioned and gambit_version and confirmed[t.id]
  if not status or pending_gambits[t.id] then return false end
  if next(roster) and not roster[t.id] then return false end
  sequence = sequence + 1
  local nonce = tostring(sequence)
  pending_gambits[t.id] = {
    nonce = nonce,
    owner = owner,
    zone = zone_id,
    spell = status.spell,
    rules = {},
  }
  gambit_error[t.id] = nil
  M.enqueue(t.id .. " gambit", string.format("/say !trustgambit %d %d %s %s v2", t.id, status.spell, nonce, cmd))
  info_version = info_version + 1
  return true
end

function M.gambit_list(t) return queue_gambit(t, "list") end
function M.gambit_reset(t) return queue_gambit(t, "reset") end

function M.gambit_save(t, rule, copy)
  if not rule then return false end
  return queue_gambit(t, string.format(
    "set %s %s %d %d %d %d %s",
    rule.key, copy and "copy" or "base",
    rule.condition, rule.argument, rule.target, rule.priority,
    rule.enabled and "on" or "off"
  ))
end

function M.gambit_remove(t, rule)
  if not rule then return false end
  return queue_gambit(t, string.format("remove %s %s", rule.key, rule.copy and "copy" or "base"))
end

function M.auto_gear(on)
  trust_store().auto_gear = (on == true)
  control.auto_gear(on == true)
  if on ~= true and builder then
    M.rebuild()
  end
end

function M.auto_gear_state()
  return trust_store().auto_gear
end

function M.builder_active()
  return M.enabled() and trust_store().auto_gear == false
end

function M.has_builder()
  return builder ~= nil
end

function M.rebuild()
  if not builder then return end
  builder.rebuild()
  builder.refresh_scan()
  builder.note_pick()
  info_version = info_version + 1
end

function M.want_set_visible(t, entry)
  if builder and t and entry and entry.key then builder.want_set(t.id, entry.key) end
end

function M.build_progress(t)
  if not builder or not t then return 0, 0 end
  local p = builder.progress(t.id)
  return p.done or 0, p.total or 0
end

function M.plan_of(t)
  if not builder or not t then return {} end
  return builder.plan_of(t.id) or {}
end

function M.final_of_set(t, key)
  if not builder or not t then return {} end
  return builder.final_of(t.id, key) or {}
end

function M.alternatives(t, set_name, slot)
  if not builder or not t then return {} end
  return builder.alternatives(t, set_name, slot) or {}
end

function M.item_ids(name)
  if not builder or not name or name == "" then return nil end
  return builder.item_ids(name)
end

function M.slot_name(slot)
  if builder and builder.slot_name then return builder.slot_name(slot) end
  return M.SLOT_LABELS[slot]
end

function M.send_all()
  if builder then builder.send_all() end
end

function M.own_pick(t, set_name, slot_name)
  local own = trust_store().own
  local by_trust = t and own and own[t.name]
  return by_trust and by_trust[set_name] and by_trust[set_name][slot_name]
end

function M.set_pick(t, set_name, slot_name, value)
  if not t or not set_name or not slot_name then return end
  local s = trust_store()
  s.own[t.name] = s.own[t.name] or {}
  s.own[t.name][set_name] = s.own[t.name][set_name] or {}
  s.own[t.name][set_name][slot_name] = value
  if not next(s.own[t.name][set_name]) then s.own[t.name][set_name] = nil end
  if builder then
    builder.note_pick()
    builder.refresh_scan()
  end
  info_version = info_version + 1
end

function M.reset_set(t, set_name)
  if not t or not set_name then return end
  local own = trust_store().own and trust_store().own[t.name]
  if own then own[set_name] = nil end
  if builder then
    builder.note_pick()
    builder.refresh_scan()
  end
  info_version = info_version + 1
end

function M.set_off(t, action, off)
  if not t then return false end
  local i = info[t.id]
  if not i or pending_save[t.id] then return false end
  local now = M.H.now()
  if not writable(t.id, now) then return false end
  local k = M.key(action)
  local status = confirmed[t.id]
  if status then
    sequence = sequence + 1
    local nonce = tostring(sequence)
    pending_save[t.id] = { nonce = nonce, key = k, off = (off == true) }
    M.enqueue(t.id .. " use " .. action, string.format(
      "/say !trustuse %d @%d:%s %s %s",
      t.id, status.spell, nonce, off and "off" or "on", action
    ))
  else
    i.off = i.off or {}
    i.off[k] = off and true or nil
    M.enqueue(t.id .. " use " .. action, string.format(
      "/say !trustuse %d %s %s",
      t.id, off and "off" or "on", action
    ))
  end
  info_version = info_version + 1
  return true
end

function M.reset_uses(t)
  if not t then return false end
  local i = info[t.id]
  if not i or pending_save[t.id] then return false end
  local now = M.H.now()
  if not writable(t.id, now) then return false end
  local status = confirmed[t.id]
  if status then
    sequence = sequence + 1
    local nonce = tostring(sequence)
    pending_save[t.id] = { nonce = nonce, reset = true }
    M.enqueue(t.id .. " reset", string.format("/say !trustuse %d @%d:%s reset", t.id, status.spell, nonce))
  else
    M.enqueue(t.id .. " reset", string.format("/say !trustuse %d reset", t.id))
    info[t.id], asked[t.id], use_ask_at[t.id] = nil, nil, nil
  end
  info_version = info_version + 1
  return true
end

-- Cached sets previously sent to the server (storage.character.trustgear.sent).
local function sent_bucket_for(t)
  local sent = trust_store().sent
  if type(sent) ~= "table" or not t or not t.name then return nil, nil end
  if type(sent[t.name]) == "table" then return t.name, sent[t.name] end
  local want = M.key(t.name)
  for k, v in pairs(sent) do
    if type(v) == "table" and M.key(k) == want then return k, v end
  end
  local base = M.key(t.name:gsub("%s+[IiVvXx]+$", ""))
  if base ~= "" and base ~= want then
    for k, v in pairs(sent) do
      if type(v) == "table" and M.key(k) == base then return k, v end
    end
  end
  return nil, nil
end

local function parse_16_ids(str)
  local ids = {}
  local idx = 0
  for tok in tostring(str or ""):gmatch("%S+") do
    local n = tonumber(tok)
    if n and n > 0 then ids[idx] = n end
    idx = idx + 1
    if idx >= 16 then break end
  end
  return ids
end

local function set_rank(k)
  local low = k:lower()
  if low == "engaged" then return "0_" .. low end
  if low == "weaponskill" then return "1_" .. low end
  if low == "ability" then return "2_" .. low end
  return "3_" .. low
end

function M.saved_sets(t)
  local bucket_key, map = sent_bucket_for(t)
  if not map then return {}, nil end
  local out = {}
  for set_name, raw in pairs(map) do
    if type(raw) == "string" and raw ~= "" then
      out[#out + 1] = { key = set_name, name = set_name, raw = raw, ids = parse_16_ids(raw) }
    end
  end
  table.sort(out, function(a, b) return set_rank(a.name) < set_rank(b.name) end)
  return out, bucket_key
end

function M.clear_saved_set(t, set_name)
  if not t or not set_name or set_name == "" then return false end
  M.enqueue(t.id .. " clear " .. set_name, string.format("/say !trustgear %d %s clear", t.id, set_name))
  local bucket_key, map = sent_bucket_for(t)
  if map and map[set_name] then
    map[set_name] = nil
    if next(map) == nil and bucket_key then
      trust_store().sent[bucket_key] = nil
    end
  end
  info_version = info_version + 1
  return true
end

function M.clear_all_saved_sets(t)
  if not t then return false end
  local sets = M.saved_sets(t)
  if #sets == 0 then return false end
  for _, s in ipairs(sets) do
    M.clear_saved_set(t, s.name)
  end
  return true
end

local function ensure_sent_bucket(t)
  local st = trust_store()
  st.sent = st.sent or {}
  local k, map = sent_bucket_for(t)
  if map then return k, map end
  local key_name = t.name or tostring(t.id)
  st.sent[key_name] = {}
  return key_name, st.sent[key_name]
end

local function format_16_ids(ids)
  local parts = {}
  for s = 0, 15 do parts[#parts + 1] = tostring(ids[s] or 0) end
  return table.concat(parts, " ")
end

function M.ensure_saved_set(t, set_name)
  if not t or not set_name or set_name == "" then return nil end
  local _, map = ensure_sent_bucket(t)
  if not map[set_name] then
    map[set_name] = "0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0"
    info_version = info_version + 1
  end
  return map[set_name]
end

function M.send_saved_set(t, set_name)
  if not t or not set_name or set_name == "" then return false end
  local _, map = sent_bucket_for(t)
  local raw = map and map[set_name]
  if not raw then return false end
  local ids = parse_16_ids(raw)
  local payload = format_16_ids(ids)
  local status = confirmed[t.id]
  if status then
    sequence = sequence + 1
    local nonce = tostring(sequence)
    pending_gear_save[t.id] = { nonce = nonce, set = set_name }
    M.enqueue(t.id .. " set " .. set_name, string.format(
      "/say !trustgear %d @%d:%s %s %s",
      t.id, status.spell, nonce, set_name, payload
    ))
  else
    M.enqueue(t.id .. " set " .. set_name, string.format(
      "/say !trustgear %d %s %s",
      t.id, set_name, payload
    ))
  end
  info_version = info_version + 1
  return true
end

function M.set_slot_item(t, set_name, slot, item_id)
  if not t or not set_name or set_name == "" or slot == nil or slot < 0 or slot > 15 then return false end
  local _, map = ensure_sent_bucket(t)
  local ids = parse_16_ids(map[set_name])
  local id = tonumber(item_id) or 0
  ids[slot] = id > 0 and id or nil
  map[set_name] = format_16_ids(ids)
  return M.send_saved_set(t, set_name)
end

function M.available_set_names(t)
  local out, seen = {}, {}
  for _, s in ipairs(M.saved_sets(t)) do
    seen[s.name] = true
  end
  for _, s in ipairs(M.STANDARD_SETS) do
    if not seen[s] then
      seen[s] = true
      out[#out + 1] = s
    end
  end
  for _, u in ipairs(M.uses_of(t)) do
    if u.kind == "weaponskill" then
      local k = M.key(u.name)
      if k ~= "" and not seen[k] then
        seen[k] = true
        out[#out + 1] = k
      end
    end
  end
  return out
end

function M.slot_candidates(t, slot)
  if slot == nil or slot < 0 or slot > 15 then return {} end
  local out, seen = {}, {}
  local bit = 1 << slot
  local job_bit = t and t.job_id and t.job_id > 0 and (1 << t.job_id) or nil
  local sub_bit = t and t.sub_id and t.sub_id > 0 and (1 << t.sub_id) or nil
  local lvl = t and t.level and t.level > 0 and t.level or nil
  for _, bag in ipairs(M.EQUIP_BAGS) do
    for _, it in ipairs(M.H.items(bag) or {}) do
      local id = it and it.id
      if id and id > 0 and not seen[id] then
        seen[id] = true
        local rec = M.resolve_item(id)
        if rec and rec.slots and (rec.slots & bit) ~= 0 and (rec.name or "") ~= "" then
          local ok_lvl = not lvl or not rec.level or rec.level <= lvl
          local ok_job = not job_bit or not rec.jobs or (rec.jobs & job_bit) ~= 0 or (sub_bit and (rec.jobs & sub_bit) ~= 0)
          if ok_lvl and ok_job then
            out[#out + 1] = { id = id, name = rec.name, level = rec.level or 0 }
          end
        end
      end
    end
  end
  table.sort(out, function(a, b)
    if a.level ~= b.level then return a.level > b.level end
    return a.name < b.name
  end)
  return out
end

function M.resolve_item(id)
  if not id or id <= 0 then return nil end
  local ok, it = pcall(M.H.item, id)
  if ok and type(it) == "table" then return it end
  return nil
end

local function find(word)
  if not word then return nil end
  local list = M.called()
  local id = tonumber(word)
  for _, t in ipairs(list) do
    if t.id == id then return t end
  end
  local w = word:lower()
  for _, t in ipairs(list) do
    local nm = (info[t.id] and info[t.id].name or t.name or ""):lower()
    if nm == w or nm:find(w, 1, true) == 1 then return t end
  end
end

local function describe(t)
  local i = info[t.id]
  local base = string.format("%s (%s/%s %d)", t.name or "?", t.job, t.sub ~= "" and t.sub or "-", t.level)
  local status = confirmed[t.id]
  local extra = status and status.gear and status.gear ~= "" and (" [" .. status.gear .. " gear]") or ""
  if not i then return base .. extra .. ", not answered yet" end
  if not i.uses_ready then
    return base .. extra .. ", server trust OK — waiting for !trustuse info (retries every " .. USE_RETRY .. "s)"
  end
  return base .. extra .. ", " .. #(i.uses or {}) .. " actions"
end

M.LINES = {
  { "/vanatrust, /vt", "open the trust window (Lineups, Trusts + gear grid, Gambits)" },
  { "/vanatrust help", "these commands and each trust's status" },
  { "/vanatrust window", "open the trust window" },
  { "/vanatrust auto on|off", "tell the server to pick trust gear from what you carry (!trustgear auto)" },
  { "/vanatrust on, /vanatrust off", "start or stop querying trusts (!trustroster / !trustgear / !trustuse)" },
  { "/vanatrust <trust>", "show a trust's status and actions" },
  { "/vanatrust use <trust> <on|off> <action>", "toggle a spell, ability, category or weaponskill (!trustuse)" },
  { "/vanatrust reset <trust>", "reset all disabled actions for a trust (!trustuse reset)" },
}

local function status_summary()
  local s = trust_store()
  local list = M.called()
  say(s.disabled and "off (/vanatrust on)" or "on")
  if #list == 0 then say("no trusts in the party") end
  for _, trust in ipairs(list) do say(describe(trust)) end
  if #queue > 0 then say(#queue .. " line" .. (#queue == 1 and "" or "s") .. " waiting to be sent") end
end

function M.help()
  say("commands:")
  for _, l in ipairs(M.LINES) do chat.add("Trust: " .. l[1] .. "  " .. l[2]) end
  chat.add("Trust control (Vanadreams server !commands):")
  for _, l in ipairs(control.LINES) do chat.add("  " .. l[1] .. "  " .. l[2]) end
  status_summary()
end

function M.command(args)
  local cmd = (args[1] or ""):lower()
  local s = trust_store()
  if cmd == "" or cmd == "window" then
    if M.window then M.window() end
    return
  end
  if cmd == "show" then
    if M.window_show then M.window_show() elseif M.window then M.window() end
    return
  end
  if cmd == "hide" then
    if M.window_hide then M.window_hide() end
    return
  end
  if cmd == "help" or cmd == "commands" then
    M.help()
    return
  end
  if cmd == "off" or cmd == "on" then
    s.disabled = (cmd == "off") or nil
    say(cmd == "off" and "off: queries paused" or "on")
    return
  end
  if cmd == "auto" or cmd == "gear" then
    local mode = (args[2] or ""):lower()
    if mode ~= "on" and mode ~= "off" then
      say("/vanatrust auto on|off  (!trustgear auto)")
      return
    end
    M.auto_gear(mode == "on")
    return
  end
  if cmd == "order" then
    control.order({ table.unpack(args, 2) })
    return
  end
  if cmd == "coord" then
    control.coord({ table.unpack(args, 2) })
    return
  end
  if cmd == "status" then
    control.status({ table.unpack(args, 2) })
    return
  end
  if cmd == "reset" then
    local t = find(args[2])
    if not t then
      say("/vanatrust reset <trust>")
      return
    end
    say(M.reset_uses(t) and ("reset actions for " .. (t.name or "?")) or "cannot reset that trust yet")
    return
  end
  if cmd == "use" then
    local t = find(args[2])
    local state = (args[3] or ""):lower()
    local action = table.concat(args, " ", 4)
    if not t or (state ~= "on" and state ~= "off") or action == "" then
      say("/vanatrust use <trust> <on|off> <action>")
      return
    end
    say(M.set_off(t, action, state == "off") and (action .. " " .. state .. " for " .. (t.name or "?"))
      or "that trust has not answered yet (or save in flight)")
    return
  end
  local t = cmd ~= "" and find(cmd)
  if t then
    say(describe(t))
    local i = info[t.id]
    if i and not i.uses_ready then
      say("To server: /say !trustuse " .. t.id .. " info (for the [VG uses] line)")
      return
    end
    local uses = M.uses_of(t)
    if #uses == 0 then
      say("  Uses only its weapon.")
    else
      for _, u in ipairs(uses) do
        say(string.format("  %-24s %s (%s)", M.pretty(u.name), u.off and "off" or "on", u.kind or ""))
      end
    end
    return
  end
  say("/vanatrust help lists commands (or /vt to open the window)")
end

return M
