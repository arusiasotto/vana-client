local pick = require("src.build.pick")
local bags = require("src.bags")
local cache = require("src.cache")
local party = require("src.party")
local vplan = require("src.vg.plan")
local score = require("src.vg.score")
local pieces_of = require("src.vg.pieces")
local vdata = require("src.vg.data")

local M = {}

M.client = {}

local function snap()
  return (M.client.snapshot and M.client.snapshot()) or {}
end

local function info_tbl()
  return snap().info or {}
end

M.H = {
  party = function() return game.party() end,
  job = function(id) return res.job(id) end,
  now = function() return clock() end,
}

M.key = party.key
M.pretty = party.pretty

-- What an Engaged set values, by job: one of roles.lua's modes, or "Tank" below.
M.MODE_FOR = {
  WAR = "Tp_Default", MNK = "Tp_Default", THF = "Tp_Default", DRK = "Tp_Default", BST = "Tp_Default",
  SAM = "Tp_Default", NIN = "Tp_Default", DRG = "Tp_Default", DNC = "Tp_Default", BLU = "Tp_Default",
  PUP = "Tp_Default", PLD = "Tank", RUN = "Tank", RNG = "Midshot", COR = "Midshot",
  WHM = "Idle_Refresh", BLM = "Idle_Refresh", SCH = "Idle_Refresh", RDM = "Tp_Default", BRD = "Idle_Refresh",
  GEO = "Idle_Refresh", SMN = "Idle_Refresh",
}

-- Jobs that hold hate: their Engaged set is a tank's and they get an Ability set for enmity.
M.TANKS = { PLD = true, RUN = true }

-- Jobs that stand back and cast: no Weaponskill set unless they use one.
local CASTERS = { WHM = true, BLM = true, SCH = true, BRD = true, GEO = true, SMN = true }

-- Trust-only modes, laid out like roles.lua's.
local DT = { PDT = -50, MDT = -50 }
local TRUST_MODES = {
  Tank = {
    Stats = { PDT = -6, MDT = -5, HP = 0.04, ENMITY = 1, DEF = 0.03, MEVA = 0.05, ACC = 0.3, STORETP = 0.6,
      DOUBLE_ATTACK = 0.8, HASTE_GEAR = 1.5 },
    Caps = { PDT = -50, MDT = -50, HASTE_GEAR = 25 },
  },
  Enmity = { Stats = { ENMITY = 3, PDT = -1.5, MDT = -1, HP = 0.03 }, Caps = DT },
}

-- The server's spell kinds (trustgearutils::SpellKind): the name of its set here and the roles.lua mode it is built
-- from.
M.KINDS = {
  { key = "cure", name = "Cure", mode = "Cure" },
  { key = "nuke", name = "Nuke", mode = "Nuke" },
  { key = "enfeebling", name = "Enfeebling", mode = "Enfeebling" },
  { key = "enhancing", name = "Enhancing", mode = "Enhancing" },
  { key = "dark", name = "Dark", mode = "Dark" },
  { key = "divine", name = "Divine", mode = "Divine" },
  { key = "song", name = "Song", mode = "Song" },
  { key = "ninjutsu", name = "Ninjutsu", mode = "Ninjutsu" },
  { key = "bluemagic", name = "Blue Magic", mode = "BluePhysical" },
  { key = "geomancy", name = "Geomancy", mode = "Geomancy" },
}
local KIND_BY_KEY = {}
for _, k in ipairs(M.KINDS) do KIND_BY_KEY[k.key] = k end

-- The spell kinds a job's trusts cast, until the server says what this one uses.
local JOB_KINDS = {
  WHM = { "cure", "enhancing", "divine" }, RDM = { "enfeebling", "enhancing", "cure", "nuke" },
  BLM = { "nuke", "enfeebling", "dark" }, SCH = { "nuke", "cure", "enhancing" }, PLD = { "cure", "divine" },
  DRK = { "dark" }, NIN = { "ninjutsu" }, BLU = { "bluemagic" }, BRD = { "song" }, GEO = { "geomancy", "nuke" },
  RUN = { "enhancing" },
}

-- The sets planned for a trust: {name, key, mode (a roles.lua mode table), when}. `uses` is what the server said the
-- trust uses ({name, kind}), nil until it does.
function M.plan(t, uses)
  local job = vplan.Job(t.job)
  -- the job template's band for the trust's level laid over its all-level tweaks, as your own sets are built
  local tweaks = vplan.BandTweaks(job, t.level or 99)
  local function named(name)
    local m = TRUST_MODES[name]
    if m then
      local c = { Name = name, Stats = {}, Caps = {} }
      for k, v in pairs(m.Stats) do c.Stats[k] = v end
      for k, v in pairs(m.Caps or {}) do c.Caps[k] = v end
      return c
    end
    return vplan.Mode(name, tweaks)
  end

  local list, seen = {}, {}
  local function add(name, mode, when)
    local key = M.key(name)
    if key ~= "" and not seen[key] then
      seen[key] = true
      list[#list + 1] = { name = name, key = key, mode = mode, when = when }
    end
  end

  -- A trust needs no Idle set: it fights in Engaged and its abilities, spells and weaponskills swap in over that (out
  -- of a fight the server falls back to Engaged).
  local tank = M.TANKS[t.job]
  add("Engaged", named(M.MODE_FOR[t.job] or "Tp_Default"), tank and "fighting: damage taken down and enmity" or "fighting")

  local kinds, uses_ws = {}, false
  if uses ~= nil then
    for _, u in ipairs(uses) do
      if KIND_BY_KEY[u.kind] then kinds[u.kind] = true end
      if u.kind == "weaponskill" then uses_ws = true end
    end
    if #uses == 0 then uses_ws = not CASTERS[t.job] end
  else
    for _, k in ipairs(JOB_KINDS[t.job] or {}) do kinds[k] = true end
    uses_ws = not CASTERS[t.job]
  end
  if uses_ws then add("Weaponskill", named("Ws_Default"), "any weapon skill without a set of its own") end
  for _, k in ipairs(M.KINDS) do
    if kinds[k.key] then add(k.name, named(k.mode), string.lower(k.name) .. " spells") end
  end
  if tank then add("Ability", named("Enmity"), "job abilities: enmity") end

  -- Each weaponskill it uses that the server's scripts give stat modifiers for gets a set of its own, and each job
  -- ability it uses that the server reads gear for (data/abilities.lua) gets its own swap-in.
  if uses ~= nil then
    local ws_by_key, ability_by_key = {}, {}
    for _, ws in pairs(vdata.Weaponskills()) do ws_by_key[ws.key] = ws end
    for _, a in pairs(vdata.Abilities()) do ability_by_key[a.key] = a end
    for _, u in ipairs(uses) do
      local ws = ws_by_key[u.name]
      if u.kind == "weaponskill" and ws and next(ws.wsc) ~= nil then
        local display = M.pretty(u.name)
        add(display, vplan.WsMode(ws, display), display)
      end
      local a = ability_by_key[u.name]
      if u.kind == "ability" and a then
        local m = { Name = M.pretty(u.name), Stats = {}, Caps = {} }
        for _, mod in ipairs(a.mods) do
          if mod ~= "ONE_HOUR_RECAST" and vdata.ModId(mod) then m.Stats[mod] = 1 end
        end
        if next(m.Stats) ~= nil then add(m.Name, m, m.Name) end
      end
    end
  end
  return list
end


function M.called()
  return party.trusts(M.H.party, M.H.job)
end


local checked_at = 0       -- the work looks again at this time (an answer, a party change or a pick resets it)

local function saved()
  local s = snap()
  return { sent = s.sent or {}, own = s.own or {}, disabled = s.disabled }
end

local function enqueue(key, line)
  if M.client.enqueue then M.client.enqueue(key, line) end
end

-- A trust's support job: the server's word for it, else the party's. Its gear may be worn too (Vanadreams).
local function sub_of(t)
  local i = info_tbl()[t.id]
  return (i and (i.sub or 0) > 0) and i.sub or t.sub_id
end


-- The pieces a set group names, by lower-case name: the most copies any one set needs (two of the same ring in one
-- set need two rings; the same piece in two sets is one, as only one set is worn at a time).
-- groups: set name -> slot -> item name.
local function needed(groups, into)
  for _, set in pairs(groups or {}) do
    local in_set = {}
    for _, name in pairs(set) do
      if type(name) == "string" and name ~= "remove" then
        local key = name:lower()
        in_set[key] = (in_set[key] or 0) + 1
      end
    end
    for key, n in pairs(in_set) do
      if n > (into[key] or 0) then into[key] = n end
    end
  end
  return into
end

-- Our own sets as names (set name -> slot -> item name), from vc-vanagear; none without it.
local player_sets_cache = nil

local function invalidate_player_sets()
  player_sets_cache = nil
end

local function player_sets()
  if player_sets_cache == nil then
    player_sets_cache = M.client.player_sets and M.client.player_sets() or {}
  end
  return player_sets_cache
end

-- The weapons and ammo we wear now: not ours to give away.
local function worn_names()
  return { worn = bags.worn_weapons() }
end


local built = {}           -- trust id -> { sig, plan, final = {key -> {slot -> name}}, ids = {key -> "..."} }

-- The trust as the engine needs it. Trusts have no race limit, and their support job's gear may be worn too.
function M.who(t)
  return { Job = t.job_id, JobName = t.job, Level = t.level, Sub = sub_of(t), SubLevel = 0, Race = 0 }
end

-- The pool for a trust: our equip bags less what we and the trusts before it hold.
local function pool_for(order, upto)
  local held = needed(player_sets(), {})
  needed(worn_names(), held)
  for i = 1, upto - 1 do
    local b = built[order[i].id]
    if b then
      local finals = {}
      for key, names in pairs(b.final) do finals[key] = names end
      for key, n in pairs(needed(finals, {})) do held[key] = (held[key] or 0) + n end
    end
  end
  local keys = {}
  for k, n in pairs(held) do keys[#keys + 1] = k .. "=" .. n end
  table.sort(keys)
  local left, pool = {}, {}
  for k, n in pairs(held) do left[k] = n end
  for _, o in ipairs(bags.owned()) do
    pick.pace()
    local key = (o.name or ""):lower()
    if (left[key] or 0) > 0 then
      left[key] = left[key] - 1
    else
      pool[#pool + 1] = o
    end
  end
  return pool, table.concat(keys, ",")
end

-- The final piece names of a set (slots 0 to 15): our picks over what was built (slots 1 to 16, vanagear's numbering).
local function final_of(t, entry, set)
  local out = {}
  for slot, piece in pairs(set) do out[slot - 1] = piece.Name end
  local mine = saved().own[t.name] and saved().own[t.name][entry.name] or {}
  for slot, n in pairs(pick.SLOT_NAMES) do
    if mine[n] == "remove" then
      out[slot] = nil
    elseif mine[n] then
      out[slot] = mine[n]
    end
  end
  return out
end

-- An item id by name in our bags, a piece the trust may use first.
local function id_of(name, owned_index)
  return owned_index[name:lower()] or 0
end

local function ids_of(final, owned_index)
  local ids, any = {}, false
  for slot = 0, 15 do
    local name = final[slot]
    ids[slot + 1] = name and id_of(name, owned_index) or 0
    any = any or ids[slot + 1] ~= 0
  end
  return any and table.concat(ids, " ") or "clear"
end

-- Our picks for a trust, in a fixed order.
local function own_sig(t)
  local own, parts = saved().own[t.name] or {}, {}
  for set_name, picks in pairs(own) do
    for slot_name, v in pairs(picks) do parts[#parts + 1] = set_name .. "." .. slot_name .. "=" .. tostring(v) end
  end
  table.sort(parts)
  return table.concat(parts, ";")
end

local function signature(t, i, order, n)
  local uses = {}
  for _, u in ipairs(i.uses or {}) do uses[#uses + 1] = u.name .. ":" .. u.kind end
  table.sort(uses)
  local prior = {}
  for j = 1, n - 1 do prior[#prior + 1] = tostring(order[j].id) end
  return table.concat({ tostring(bags.sig()), table.concat(uses, ","), t.job_id, sub_of(t), t.level,
    table.concat(prior, ","), own_sig(t) }, "|")
end

local want_set = {} -- trust id -> set key (window picked a set before it was built)

function M.want_set(id, key)
  if id and key and key ~= "" then want_set[id] = key end
end

-- One set per step so rebuild does not blow the frame budget or Lua heap (four trusts × many sets).
local function prep_build(t, i, sig, pool)
  local plan = M.plan(t, i.uses)
  local b = { name = t.name, sig = sig, plan = plan, final = {}, ids = {}, result = {}, done = {}, ndone = 0,
    sent = false }
  built[t.id] = b
  local keys = {}
  for n, e in ipairs(plan) do keys[n] = e.key end
  local hit = cache.get(t.name, sig, keys)
  if hit then
    for _, key in ipairs(keys) do
      b.final[key], b.ids[key], b.done[key] = hit.final[key], hit.ids[key], true
    end
    b.ndone, b.cached = #keys, true
    return
  end
  local slots = {}
  for slot = 1, 16 do slots[slot] = slot end
  local pieces = {}
  for _, o in ipairs(pool) do
    pick.pace()
    local piece = pieces_of.of(o)
    if piece then pieces[#pieces + 1] = piece end
  end
  local owned_index = {}
  for _, o in ipairs(bags.owned()) do
    pick.pace()
    local key = (o.name or ""):lower()
    if not owned_index[key] then owned_index[key] = o.id end
  end
  b._pieces, b._who, b._slots, b._owned_index = pieces, M.who(t), slots, owned_index
end

-- The set to build next: the one the window shows when it is not built yet, else the first not built.
local function next_entry(t, b)
  local wkey = want_set[t.id]
  if wkey and not b.done[wkey] then
    for _, e in ipairs(b.plan) do
      if e.key == wkey then return e end
    end
  end
  for _, e in ipairs(b.plan) do
    if not b.done[e.key] then return e end
  end
end

-- One set of one trust per call. Trusts go in party order: each one's pool leaves out what the ones before it hold,
-- so a later trust starts only when the earlier ones are complete.
local function refresh(order, n)
  local info = info_tbl()
  local t = order[n]
  local i = info[t.id]
  if not i or not i.uses_ready or not bags.ready() then return false end
  local pool = pool_for(order, n)
  local sig = signature(t, i, order, n)
  local b = built[t.id]
  if not b or b.sig ~= sig then
    prep_build(t, i, sig, pool)
    b = built[t.id]
  end
  local entry = next_entry(t, b)
  if not entry then
    if not b.sent then
      b.sent = true
      if not b.cached then cache.put(t.name, b.sig, b.final, b.ids) end
      b._pieces, b._owned_index = nil, nil
      if M.client.on_built then M.client.on_built(t.name, b.cached) end
      M.send(t)
    end
    return false
  end
  local set, _, total = score.Build(score.Compile(entry.mode), b._pieces, b._who, b._slots, { 0 }, true)
  b.result[entry.key] = { set = set, score = total }
  b.final[entry.key] = final_of(t, entry, set)
  b.ids[entry.key] = ids_of(b.final[entry.key], b._owned_index)
  b.done[entry.key] = true
  b.ndone = b.ndone + 1
  return true
end


-- Trusts our record says the server has sets for, asked for once a session to make sure (one line per trust):
-- trust name key -> {id, by}.
local verifying, verified = {}, {}
M.VERIFY_WAIT = 10

local function send_set(id, key, ids)
  enqueue(id .. " " .. key, string.format("/say !trustgear %d %s %s", id, key, ids))
end

local function verify(t)
  local tkey = M.key(t.name)
  if verified[tkey] or verifying[tkey] then return end
  local queued = M.client.queued and M.client.queued() or 0
  verifying[tkey] = { id = t.id, by = M.H.now() + (queued + 1) * 1.2 + M.VERIFY_WAIT }
  enqueue(t.id .. " ?", string.format("/say !trustgear %d", t.id))
end

-- Puts the server's sets right against ours. have: set key -> piece count (nil: everything is sent).
local function reconcile(id, have)
  local b = built[id]
  if not b then return end
  local planned = {}
  for _, e in ipairs(b.plan) do
    local ids, n = b.ids[e.key], 0
    for _ in pairs(b.final[e.key] or {}) do n = n + 1 end
    planned[e.key] = true
    if ids and ids ~= "clear" then
      if not have or have[e.key] ~= n then send_set(id, e.key, ids) end
    elseif have and have[e.key] then
      send_set(id, e.key, "clear")
    end
  end
  for key in pairs(have or {}) do
    if not planned[key] then send_set(id, key, "clear") end
  end
end

-- The server's list of a trust's sets: "<Trust>: engaged (5), savageblade (2), ...", the pieces each holds. True
-- when it was ours to read (the line is then hidden). A set missing there or holding a different number of pieces is
-- sent again, one there we do not plan is cleared. Runs in the chat filter: no game state.
function M.verify_reply(text)
  if not text:match("%w+ %(%d+%)") then return false end
  local tname, list = text:match("^(.-): (.+)$")
  if not tname then return false end
  local tkey = M.key(tname)
  local v = verifying[tkey]
  if not v then return false end
  local have, rest = {}, list
  for key, n in list:gmatch("(%w+) %((%d+)%)") do have[key:lower()] = tonumber(n) end
  rest = rest:gsub("%w+ %(%d+%)", ""):gsub("[,%s]", "")
  if rest ~= "" then return false end
  verifying[tkey], verified[tkey] = nil, true
  reconcile(v.id, have)
  return true
end

-- Trusts the server never answered for: every set is sent again.
local function verify_timeouts()
  local now = M.H.now()
  for tkey, v in pairs(verifying) do
    if now > v.by then
      verifying[tkey], verified[tkey] = nil, true
      reconcile(v.id, nil)
    end
  end
end

-- What changed since the server last had this trust's sets (everything with all = true). A set our record says it
-- has is checked against its list instead, once a session.
function M.send(t, all)
  local b = built[t.id]
  if not b then return end
  local s = saved()
  local had = s.sent[t.name] or {}
  local now, changed, listed = {}, false, {}
  for _, entry in ipairs(b.plan) do
    listed[entry.key] = true
    local ids = b.ids[entry.key]
    if ids ~= "clear" then now[entry.key] = ids end
    if all or had[entry.key] ~= now[entry.key] then
      changed = true
      send_set(t.id, entry.key, ids)
    elseif now[entry.key] then
      verify(t)
    end
  end
  -- Sets the server has that are planned no more (a use switched off, a set of yours deleted).
  for key in pairs(had) do
    if not listed[key] then
      changed = true
      enqueue(t.id .. " " .. key, string.format("/say !trustgear %d %s clear", t.id, key))
    end
  end
  if changed and M.client.set_sent then M.client.set_sent(t.name, next(now) and now or nil) end
end


function M.step()
  if not M.client.snapshot then return false end
  local enabled = M.client.enabled and M.client.enabled()
  if enabled == false then return false end
  if not bags.ready() then return false end
  verify_timeouts()
  local now = M.H.now()
  if now < checked_at then return false end
  local order = M.called()
  local worked = false
  for n = 1, #order do
    if refresh(order, n) then
      worked = true
      break
    end
  end
  if not worked then checked_at = now + 2 end
  return worked
end

-- Your own picks changed or the sets were asked for again: everything is built and checked again.
function M.rebuild()
  cache.forget_all()
  pick.clear_stats_cache()
  for id in pairs(built) do built[id].sig = nil end
  checked_at = 0
  invalidate_player_sets()
end


function M.note_pick()
  checked_at = 0
  invalidate_player_sets()
end

-- What a trust's sets are now: {name, key, def, when}, in order (empty until it has answered).
function M.plan_of(t)
  local id = type(t) == "table" and t.id or t
  local b = built[id]
  return b and b.plan or {}
end

function M.progress(id)
  local b = built[id]
  if not b or not b.plan then return 0, 0 end
  return b.ndone or 0, #b.plan
end

-- A set's pieces by slot (0..15) as they will be sent: your picks over the built ones.
function M.final_of_set(t, key)
  local id = type(t) == "table" and t.id or t
  local b = built[id]
  return b and b.final[key] or {}
end

function M.send_id(id, all)
  for _, t in ipairs(M.called()) do
    if t.id == id then M.send(t, all) return end
  end
end

function M.alternatives(t, set_name, slot)
  local entry
  for _, e in ipairs(M.plan_of(t)) do
    if e.name == set_name then entry = e end
  end
  local compiled = entry and score.Compile(entry.mode)
  local who = M.who(t)
  if compiled then compiled.Who = who end
  local list, seen = {}, {}
  for _, o in ipairs(bags.owned()) do
    pick.pace()
    local piece = pieces_of.of(o)
    if piece and not seen[o.name] and pieces_of.can_wear(piece, slot + 1, who, true) then
      seen[o.name] = true
      local rate = 0
      if compiled then
        for k, v in pairs(score.Vector(piece, slot + 1, compiled, { 0 })) do rate = rate + (compiled.w[k] or 0) * v end
      end
      list[#list + 1] = { name = o.name, score = rate }
    end
  end
  table.sort(list, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.name < b.name
  end)
  return list
end

-- What the server said the trust uses, with whether it is switched off: {name (the server's), kind, off}.
function M.uses_of(t)
  local i = info_tbl()[t.id]
  local out = {}
  for _, u in ipairs(i and i.uses or {}) do
    out[#out + 1] = { name = u.name, kind = u.kind, off = (i.off and i.off[M.key(u.name)]) == true }
  end
  return out
end

function M.forget_trust(id)
  local b = built[id]
  if b and b.name then
    verified[M.key(b.name)] = nil
  end
  built[id] = nil
end

-- Sends every set of every trust again.
function M.send_all()
  for _, t in ipairs(M.called()) do M.send(t, true) end
end

M.built = built

return M
