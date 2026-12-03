-- Vanadreams trust gear client: chat, queue, storage and commands (!trustgear / !trustuse).

local bridge = require("src.bridge")
local party = require("src.party")
local control = require("src.control")

local M = {}

M.H = {
  party = function() return game.party() end,
  job = function(id) return res.job(id) end,
  say = function(line) commands.run(line) end,
  now = function() return clock() end,
  print = function(text) chat.add(text) end,
}

M.key = party.key
M.pretty = party.pretty

local info = {}
local info_version = 0
local pending_uses = {}
local asked, echoes = {}, {}
local use_ask_at = {}
local queue, send_at = {}, 0
local party_sig = ""
local party_trusts = {}
local USE_RETRY = 8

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
  return { info = info, info_version = info_version, own = s.own, sent = s.sent, disabled = s.disabled }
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

function M.set_sent(name, map)
  trust_store().sent[name] = map
end

local function say(text) M.H.print("Trust gear: " .. text) end

function M.trust_built(name, from_cache)
  say(name .. ": " .. (from_cache and "sets ready" or "sets built"))
end

local function listing_trust_id(text)
  if not text:match("%w+ %(%d+%)") then return nil end
  local tname = text:match("^(.-): ")
  if not tname then return nil end
  local want = M.key(tname:match("^%s*(.-)%s*$"))
  for _, t in ipairs(party_trusts) do
    if M.key(t.name) == want then return t.id end
  end
  for id, i in pairs(info) do
    if type(id) == "number" and i.name and M.key(i.name) == want then return id end
  end
end

-- Server reply to !trustgear <id>: "<name>: set (n), ...". No game state here (only party_trusts from tick / info).
local function hide_trust_listing(text)
  if not M.enabled() or not listing_trust_id(text) then return false end
  bridge.verify_reply(text)
  return true
end

function M.called()
  return party.trusts(M.H.party, M.H.job)
end

local function apply_uses(id, list)
  local i = info[id]
  if not i then
    pending_uses[id] = list
    return
  end
  i.uses = {}
  for name_u, kind in list:gmatch("([%w_]+):(%a+)") do i.uses[#i.uses + 1] = { name = name_u, kind = kind } end
  i.uses_ready = true
  info_version = info_version + 1
  bridge.note_pick()
  bridge.refresh_scan()
end

function M.filter(text)
  local id, name, job, sub, level = text:match("%[VG trust%] (%d+)|([^|]*)|(%d+)|(%d+)|(%d+)")
  if id then
    id = tonumber(id)
    local old = info[id]
    local nj, nsub, nlvl = tonumber(job), tonumber(sub), tonumber(level)
    local same = old and old.job == nj and old.sub == nsub and old.level == nlvl
    info[id] = {
      name = name, job = nj, sub = nsub, level = nlvl,
      uses = same and old.uses or {}, uses_ready = same and old.uses_ready or false,
      off = old and old.off or {},
    }
    local pending = pending_uses[id]
    if pending then
      pending_uses[id] = nil
      apply_uses(id, pending)
    end
    info_version = info_version + 1
    bridge.note_pick()
    bridge.refresh_scan()
    return false
  end
  local off_id, off_list = text:match("%[VG off%] (%d+)|([^\r\n]*)")
  if off_id then
    local i = info[tonumber(off_id)]
    if i then
      i.off = {}
      for key in off_list:gmatch("%w+") do i.off[key] = true end
    end
    return false
  end
  local uses_id, list = text:match("%[VG uses%] (%d+)|([^\r\n]*)")
  if uses_id then
    apply_uses(tonumber(uses_id), list)
    return false
  end
  if hide_trust_listing(text) then return false end
  if next(echoes) and (text:find("!trustgear ", 1, true) or text:find("!trustuse ", 1, true)) then
    local now = M.H.now()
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

function M.tick()
  if not M.enabled() then return end
  party_trusts = party.trusts(M.H.party, M.H.job)
  local order = party_trusts
  local sig = {}
  for _, t in ipairs(order) do sig[#sig + 1] = t.id .. ":" .. t.job_id .. ":" .. t.level end
  sig = table.concat(sig, ",")
  if sig ~= party_sig then
    party_sig = sig
    bridge.note_pick()
    local seen = {}
    for _, t in ipairs(order) do
      seen[t.id] = true
      if t.level > 0 and not asked[t.id] then
        asked[t.id] = true
        M.enqueue(t.id .. " info", string.format("/say !trustgear %d info", t.id))
        M.enqueue(t.id .. " off", string.format("/say !trustuse %d info", t.id))
      end
    end
    for id in pairs(asked) do
      if not seen[id] then
        asked[id], info[id], use_ask_at[id] = nil, nil, nil
        bridge.forget_trust(id)
      end
    end
  end
  local now = M.H.now()
  for _, t in ipairs(order) do
    local i = info[t.id]
    if i and not i.uses_ready and now > (use_ask_at[t.id] or 0) then
      use_ask_at[t.id] = now + USE_RETRY
      M.enqueue(t.id .. " off", string.format("/say !trustuse %d info", t.id))
    end
  end
  if #queue > 0 and now > send_at then
    local q = table.remove(queue, 1)
    local echo = q.line:gsub("^/say ", "")
    echoes[echo] = now + 8
    M.H.say(q.line)
    send_at = now + 1.2
  end
end

function M.rebuild()
  bridge.rebuild()
  bridge.refresh_scan()
  bridge.note_pick()
end

function M.want_set_visible(t, entry)
  if t and entry and entry.key then bridge.want_set(t.id, entry.key) end
end

function M.build_progress(t)
  if not t then return 0, 0 end
  local p = bridge.progress(t.id)
  return p.done or 0, p.total or 0
end

function M.plan_of(t) return bridge.plan_of(t.id) end
function M.final_of_set(t, key) return bridge.final_of(t.id, key) end
function M.uses_of(t) return bridge.uses_of(t.id) end
function M.info_of(t) return info[t.id] end
function M.alternatives(t, set, slot) return bridge.alternatives(t, set, slot) end
function M.send_all() bridge.send_all() end
function M.queued() return #queue end

function M.own_pick(t, set_name, slot_name)
  local own = trust_store().own[t.name]
  return own and own[set_name] and own[set_name][slot_name]
end

function M.set_pick(t, set_name, slot_name, value)
  local s = trust_store()
  s.own[t.name] = s.own[t.name] or {}
  s.own[t.name][set_name] = s.own[t.name][set_name] or {}
  s.own[t.name][set_name][slot_name] = value
  if not next(s.own[t.name][set_name]) then s.own[t.name][set_name] = nil end
  bridge.note_pick()
  bridge.refresh_scan()
end

function M.reset_set(t, set_name)
  local own = trust_store().own[t.name]
  if own then own[set_name] = nil end
  bridge.note_pick()
  bridge.refresh_scan()
end

function M.set_off(t, action, off)
  local i = info[t.id]
  if not i then return false end
  i.off = i.off or {}
  i.off[M.key(action)] = off and true or nil
  M.enqueue(t.id .. " use " .. action, string.format("/say !trustuse %d %s %s", t.id, off and "off" or "on", action))
  return true
end

local SLOT_BY_NAME = {}
function M.slot_index(name)
  if not name or name == "" then return nil end
  return SLOT_BY_NAME[name:lower()]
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
  local nsets = bridge.plan_count(t.id)
  local base = string.format("%s (%s/%s %d)", t.name or "?", t.job, t.sub ~= "" and t.sub or "-", t.level)
  if not i then return base .. ", not yours or not answered yet" end
  if not i.uses_ready then
    return base .. ", server trust OK — waiting for !trustuse info (retries every " .. USE_RETRY .. "s)"
  end
  if nsets then return base .. ", " .. nsets .. " sets" end
  if not bridge.bags_ready() then return base .. ", scanning bags…" end
  return base .. ", no sets built — /vanatrust rebuild"
end

M.LINES = {
  { "/vanatrust, /vt", "open the trust window (Lineups tab first)" },
  { "/vanatrust help", "these commands and each trust's status" },
  { "/vanatrust window", "open the trust gear window" },
  { "/vanatrust on, /vanatrust off", "start or stop sending !trustgear to the server" },
  { "/vanatrust send", "send every set of every trust again" },
  { "/vanatrust rebuild", "build every trust's sets again in the background" },
  { "/vanatrust <trust>", "list a trust's sets" },
  { "/vanatrust <trust> <set>", "show one set's pieces" },
  { "/vanatrust set <trust> <set> <slot> <item | remove | auto>", "pick a piece for one slot" },
  { "/vanatrust use <trust> <on|off> <action>", "toggle a spell, ability or weaponskill (!trustuse)" },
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
  say("gear:")
  for _, l in ipairs(M.LINES) do chat.add("Trust gear: " .. l[1] .. "  " .. l[2]) end
  chat.add("Trust control (Vanadreams server !commands):")
  for _, l in ipairs(control.LINES) do chat.add("  " .. l[1] .. "  " .. l[2]) end
  status_summary()
end

function M.command(args)
  local cmd = (args[1] or ""):lower()
  local s = trust_store()
  if cmd == "" then
    if M.window then M.window() end
    return
  end
  if cmd == "help" or cmd == "commands" then
    M.help()
    return
  end
  if cmd == "off" or cmd == "on" then
    s.disabled = cmd == "off" or nil
    say(cmd == "off" and "off: nothing is sent to the server" or "on")
    return
  end
  if cmd == "window" then
    if M.window then M.window() end
    return
  end
  if cmd == "send" then
    local n = 0
    for _, t in ipairs(M.called()) do
      bridge.send(t.id, true)
      n = n + 1
    end
    say("sending every set of " .. n .. " trust" .. (n == 1 and "" or "s") .. " again")
    return
  end
  if cmd == "rebuild" then
    M.rebuild()
    say("building every trust's sets again in the background, one trust after another")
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
      or "that trust has not answered yet")
    return
  end
  if cmd == "set" then
    local t, set_name, slot, item = find(args[2]), args[3], (args[4] or ""):lower(), table.concat(args, " ", 5)
    if not t or not set_name or not M.slot_index(slot) or item == "" then
      say("/vanatrust set <trust> <set> <slot> <item | remove | auto>")
      return
    end
    local plan = M.plan_of(t)
    local entry
    for _, e in ipairs(plan) do
      if e.key == M.key(set_name) then entry = e end
    end
    if not entry then say("no set " .. set_name .. " for " .. (t.name or "?")) return end
    local slot_name = bridge.slot_name(M.slot_index(slot))
    M.set_pick(t, entry.name, slot_name, item:lower() ~= "auto" and item or nil)
    say(entry.name .. " " .. slot .. ": " .. (item:lower() == "auto" and "automatic" or item))
    return
  end
  local t = cmd ~= "" and find(cmd)
  if t then
    local plan = M.plan_of(t)
    if #plan == 0 then
      say(describe(t))
      local i = info[t.id]
      if i and not i.uses_ready then
        say("To server: /say !trustuse " .. t.id .. " info (for the [VG uses] line)")
      elseif i then
        say("Sets are built on this client from your bags, not downloaded. Try /vanatrust rebuild.")
      end
      return
    end
    local want = args[2] and M.key(table.concat(args, " ", 2))
    if not want then
      say(describe(t))
      for _, e in ipairs(plan) do say("  " .. e.name .. ": " .. e.when) end
      return
    end
    for _, e in ipairs(plan) do
      if e.key == want then
        local final = M.final_of_set(t, e.key)
        say(e.name .. " for " .. (t.name or "?"))
        for slot = 0, 15 do
          say(string.format("  %-9s %s", bridge.slot_name(slot), final[slot] or "-"))
        end
        return
      end
    end
    say("no set " .. table.concat(args, " ", 2))
    return
  end
  say("/vanatrust help lists commands (or /vt to open the window)")
end

function M.bind_slots(names)
  for slot, n in pairs(names) do SLOT_BY_NAME[n:lower()] = slot end
end

return M