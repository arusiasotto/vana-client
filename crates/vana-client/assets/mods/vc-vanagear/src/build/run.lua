-- Set builder and auto-swap around actions (or lac when loaded).

local core = require("src.core")
local pick = require("src.build.pick")
local server = require("src.build.server")
local sets = require("src.build.sets")
local wslist = require("src.build.ws")
local blu = require("src.build.blu")
local engine = require("src.vg.player")
local vact = require("src.vg.actions")
local cache = require("src.build.cache")

local M = {}

M.H = {
  player = function() return game.player() end,
  me = function()
    local p = game.player()
    return p and game.entity(p.id)
  end,
  items = function(bag) return game.items(bag) end,
  item = function(id) return res.item(id) end,
  spell = function(id) return res.spell(id) end,
  ability = function(id) return res.ability(id) end,
  job = function(id) return res.job(id) end,
  time = function() return game.time() end,
  weather = function() return game.weather() end,
  buffs = function() return game.buffs() end,
  -- Our pet is out: an entity marked as ours.
  pet = function()
    for _, e in ipairs(game.entities() or {}) do
      if e.pet then return true end
    end
    return false
  end,
  pet_hpp = function()
    for _, e in ipairs(game.entities() or {}) do
      if e.pet then return e.hpp end
    end
  end,
  -- The name of the zone we are in.
  zone_name = function()
    local info = game.info and game.info()
    local zone = info and info.zone
    local name = zone and res.zone and res.zone(zone)
    return type(name) == "table" and name.name or name
  end,
  storage = function() return storage.character end,
  -- vanagear's engine picks the gear (off: the builder's references).
  engine = function() return settings.get("engine") ~= false end,
  cap_setting = function() return settings.get("cap") end,
  ws_line = function() return settings.get("ws_line") ~= false end,
  -- Gear Swapping and Set Builder on: the sets are built (worn only with the window's switch on too).
  on = function() return settings.get("on") ~= false and settings.get("builder") ~= false end,
}

-- Equipment item ids (armour and weapons).
M.RANGES = { { 0x2800, 0x3FFF }, { 0x4000, 0x59FF }, { 0x5A00, 0x6FFF } }
M.SLICE = 120

local state = {
  index = {}, next_id = nil, range = 1, ready = false,
  job = nil, level = nil, sub = nil, owned = nil, owned_sig = nil,
  at_cap = {}, at_level = {}, cands_ready = false, cands_phase = nil, cands_slot = nil,
  plan_refresh = nil, queue_fill = false, build_all = false, want_cache = false, cache_key = nil,
  -- built: the sets (stale ones kept through a rebuild); fresh: those built since the last rebuild began.
  built = {}, queue = {}, names = {}, fresh = {}, built_job = nil,
  build_track = nil, current_build = nil,
}
M.state = state

local first_prompted = {}

local frame_pace = function() end

function M.set_frame_pace(fn)
  frame_pace = fn or function() end
end


local function saved()
  local st = M.H.storage()
  st.builder = st.builder or { jobs = {}, modes = {} }
  return st.builder
end

-- The hand picks of a job's set: {slot name = {name, augments}}.
function M.hand(job, set_name)
  local b = saved()
  b.jobs[job] = b.jobs[job] or {}
  b.jobs[job][set_name] = b.jobs[job][set_name] or {}
  return b.jobs[job][set_name]
end

function M.modes() return saved().modes end

-- The player turned the builder's swapping on (the window's switch), per character.
function M.active() return saved().active == true end
function M.set_active(on) saved().active = on or nil end


local function gear_cache_key()
  return cache.gear_key(state)
end

local build_dirty, build_persist_count = false, 0

local function persist_cache()
  if not state.job or not state.cands_ready or not next(state.built or {}) then return end
  state.cache_key = gear_cache_key()
  cache.write_job(state, state.built)
  build_dirty, build_persist_count = false, 0
end

function M.flush_cache()
  if build_dirty then persist_cache() end
end

local function try_load_cache()
  if not state.job or not state.owned_sig or state.owned_sig == "" then return false end
  local sets = cache.read_job(state)
  if not sets then return false end
  state.built = cache.import(sets, state.level)
  state.built_job = state.job
  state.fresh = {}
  for name in pairs(state.built) do state.fresh[name] = true end
  state.cache_key = gear_cache_key()
  state.queue, state.queue_fill = {}, false
  return true
end

function M.cache_status()
  if not state.job then return "warming" end
  if state.cache_key == gear_cache_key() and next(state.built or {}) then return "loaded" end
  if state.owned_sig and cache.has_job(state) then return "file" end
  if not state.cands_ready then return "warming" end
  return "none"
end

-- While the item index or slot candidates are building: a line for //vg (nil when ready to build sets).
function M.warmup_status()
  if not M.H.on() then return "Vanagear builder is off (Extras: Gear Swapping / Set Builder)." end
  if not state.ready then
    local total, done = 0, 0
    for i, r in ipairs(M.RANGES) do
      total = total + (r[2] - r[1] + 1)
      if i < state.range then
        done = done + (r[2] - r[1] + 1)
      elseif i == state.range then
        local from = state.next_id or r[1]
        done = done + math.max(0, from - r[1])
      end
    end
    local pct = total > 0 and math.floor(done / total * 100 + 0.5) or 0
    return ("Reading the item list… %d%%"):format(pct)
  end
  if not state.cands_ready and state.job then
    local slot = (state.cands_slot or 0) + 1
    local phase = state.cands_phase == "level" and "your level" or "level cap"
    return ("Matching gear to slots (%s): %d / 16…"):format(phase, slot)
  end
  return nil
end

function M.maybe_first_build_prompt()
  if not state.job or not state.cands_ready then return end
  if cache.has_job(state) or next(state.built or {}) then return end
  local t = state.build_track
  if t and t.active then return end
  if #state.queue > 0 or state.queue_fill or state.build_all then return end
  if first_prompted[state.job] then return end
  first_prompted[state.job] = true
  chat.add(string.format(
    "vanagear: no saved sets for %s yet — open //vg and press Rebuild, or /vg build.", state.job))
end

function M.build_progress()
  local t = state.build_track
  if not t or not t.active then
    local n = 0
    for _ in pairs(state.built or {}) do n = n + 1 end
    return n, n, false
  end
  local n = 0
  for _ in pairs(t.done) do n = n + 1 end
  return n, t.total, true
end

local function finish_build_if_done()
  local t = state.build_track
  if not t or not t.active then return end
  if not state.cands_ready or #state.queue > 0 or state.queue_fill or state.build_all then return end
  if state.plan_refresh then return end
  if not state.ready then return end
  local n = 0
  for _ in pairs(t.done) do n = n + 1 end
  if t.total <= 0 then return end
  if n < t.total and (#state.queue > 0 or state.queue_fill or state.build_all) then return end
  t.active = false
  persist_cache()
  if not t.announced then
    t.announced = true
    if n >= t.total then
      chat.add(string.format("vanagear: finished building %d sets for %s (saved).", t.total, state.job or "?"))
    else
      chat.add(string.format("vanagear: built %d of %d sets for %s (saved).", n, t.total, state.job or "?"))
    end
  end
end

local function bump_built_level()
  for _, r in pairs(state.built or {}) do r.at = state.level end
end

function M.cap()
  local c = M.H.cap_setting()
  if c == "75" or c == 75 then return 75 end
  if c == "99" or c == 99 then return 99 end
  return (state.level or 1) > 75 and 99 or 75
end


local ALL_BAGS = { 0, 1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 }
local EQUIP = {}
for _, b in ipairs(core.EQUIP_BAGS) do EQUIP[b] = true end

-- First 12 extdata bytes as hex (UTF-8 safe for built_sets.json; ignores enchant timers in later bytes).
local function extdata_sig_hex(extdata)
  if type(extdata) ~= "string" or #extdata == 0 then return "" end
  local out, n = {}, math.min(12, #extdata)
  for i = 1, n do out[i] = string.format("%02x", extdata:byte(i)) end
  return table.concat(out)
end

-- Every piece in the equippable bags, and the others' too (to say where a piece is kept).
local function scan()
  local owned, elsewhere, sig = {}, {}, {}
  for _, bag in ipairs(ALL_BAGS) do
    for _, it in ipairs(M.H.items(bag) or {}) do
      frame_pace()
      local rec = it.id and it.id > 0 and pick.item(it.id)
      if rec and rec.slots and rec.slots ~= 0 then
        core.want_augments(it.extdata, it.id)
        local entry = { id = it.id, name = rec.name, key = bag .. ":" .. it.slot, bag = bag, index = it.slot,
          augments = it.extdata and core.augments[it.extdata] or nil, extdata = it.extdata }
        if EQUIP[bag] then owned[#owned + 1] = entry else elsewhere[#elsewhere + 1] = entry end
        local ext = extdata_sig_hex(it.extdata)
        if ext == "" then ext = "000000000000000000000000" end
        sig[#sig + 1] = entry.key .. "=" .. it.id .. "/" .. ext
      end
    end
  end
  return owned, elsewhere, table.concat(sig, ",")
end


-- The weapon types we hold weapons of (their weapon skills get sets).
local SKILL_NAME = { [1] = "hand_to_hand", [2] = "dagger", [3] = "sword", [4] = "great_sword", [5] = "axe",
  [6] = "great_axe", [7] = "scythe", [8] = "polearm", [9] = "katana", [10] = "great_katana", [11] = "club",
  [12] = "staff", [25] = "archery", [26] = "marksmanship", [27] = "throwing" }

function M.weapon_types()
  local out = {}
  for _, o in ipairs(state.owned or {}) do
    local rec = pick.item(o.id)
    if rec and rec.skill and SKILL_NAME[rec.skill] then out[SKILL_NAME[rec.skill]] = true end
  end
  return out
end

-- A set by name: vanagear's plan entry when the engine is on, else a catalogue set / "WS:<id>".
local ctx
local sets_list_cache = { job = nil, key = nil, list = nil, by = nil }

-- plan.For lookup by set name (filled in the worker by plan_step; never runs plan.For from the UI).
function M.plan_entries()
  return sets_list_cache.by
end

function M.plan_entry(name)
  local by = sets_list_cache.by
  return by and by[name]
end

function M.set_def(name, no_plan)
  if M.H.engine() and state.job then
    local d = engine.def(name, ctx(), no_plan)
    if d then return d end
  end
  local id = name:match("^WS:(%d+)$")
  if id then
    id = tonumber(id)
    local ws = wslist[id]
    if not ws then return nil end
    local a = M.H.ability(id)
    return sets.ws_set(id, ws, a and a.name)
  end
  return sets.SETS[name]
end

local function catalogue_sets_key(job)
  local modes = M.modes()
  local bits = {}
  for _, o in ipairs(state.owned or {}) do
    local rec = pick.item(o.id)
    if rec and rec.skill and SKILL_NAME[rec.skill] then bits[#bits + 1] = SKILL_NAME[rec.skill] end
  end
  table.sort(bits)
  return table.concat({ job, state.owned_sig or "", modes.th and "th" or "", modes.kite and "k" or "",
    modes.idle or "", modes.hybrid and "h" or "", modes.acc and "a" or "", table.concat(bits, ",") }, "|")
end

local list_ref, list_map = nil, {}
local function job_sets_map(job)
  local list = M.job_sets(job)
  if list ~= list_ref then
    list_ref = list
    list_map = {}
    for _, s in ipairs(list) do list_map[s] = true end
  end
  return list_map
end

local function clear_sets_list_cache()
  sets_list_cache.job, sets_list_cache.key, sets_list_cache.list, sets_list_cache.by = nil, nil, nil, nil
  list_ref = nil
end

-- The job's sets in the window's order: vanagear's plan.For for the job, subjob and weapons you have right now.
function M.job_sets(job)
  if not M.H.engine() then
    local key = catalogue_sets_key(job)
    if sets_list_cache.job == job and sets_list_cache.key == key and sets_list_cache.list then
      return sets_list_cache.list
    end
    -- The Gearshift catalogue when vanagear's engine is off.
    local out, seen = {}, {}
    for _, s in ipairs(sets.JOBS[job] or {}) do out[#out + 1] = s; seen[s] = true end
    local function extra(name)
      if not seen[name] and sets.SETS[name] then seen[name] = true; out[#out + 1] = name end
    end
    if seen.Idle then
      extra("Idle_Regen") extra("Idle_Refresh")
      extra("Dt") extra("Doomed") extra("Sleeping") extra("Reraise") extra("Town")
    end
    if seen.TP_Pet or seen.Idle_Pet then extra("PetDT") end
    if seen.TP_Pet then extra("TP_Pet_DT") extra("TP_Pet_Acc") end
    local modes = M.modes()
    if modes.th then extra("TH") end
    if modes.kite or modes.idle == "speed" then extra("Movement") end
    local types = M.weapon_types()
    for _, id in ipairs(sets.ws_ids(job, wslist)) do
      if types[wslist[id].skill] then out[#out + 1] = "WS:" .. id end
    end
    sets_list_cache.job, sets_list_cache.key, sets_list_cache.list = job, key, out
    return out
  end
  if not state.job or state.job ~= job then return {} end
  local c = ctx()
  local key = engine.plan_key(c)
  if sets_list_cache.job == job and sets_list_cache.key == key and sets_list_cache.list then
    return sets_list_cache.list
  end
  if sets_list_cache.list and sets_list_cache.job == job then
    state.plan_refresh = key
    return sets_list_cache.list
  end
  state.plan_refresh = key
  return sets_list_cache.list or {}
end

-- A weapon in the off hand (dual wield is worth something only with one).
local function dual_wield()
  local w = core.worn()[1]
  local rec = w and w.id and pick.item(w.id)
  return rec ~= nil and rec.skill ~= nil and rec.skill >= 1 and rec.skill <= 12
end

ctx = function()
  local p = M.H.player() or {}
  local me = M.H.me() or {}
  local owns = {}
  for _, o in ipairs(state.owned or {}) do owns[o.id] = true end
  return { job = state.job, job_id = p.main_job, sub_id = p.sub_job, race = me.race, level = state.level, cap = M.cap(),
    owned = state.owned or {}, owns = owns, at_cap = state.at_cap or {}, at_level = state.at_level or {},
    names = state.names, player = p, dual = dual_wield(), locked = M.locks(),
    mage = sets.MAGE_JOBS[state.job], melee_sets = sets.MELEE_SETS, bis = nil }
end

-- Builds one set now (the window's selection may ask before the queue reaches it).
function M.build(name)
  local def = M.set_def(name)
  if not def or not state.ready or not state.cands_ready then return nil end
  local c = ctx()
  -- vanagear's engine where it has a mode for the set, else the builder's own way
  local r = M.H.engine() and engine.build(name, c) or nil
  if not r then
    local ok, bis = pcall(require, "src.build.bis")
    if ok and bis then c.bis = bis.lookup(M.cap(), state.job, name) end
    r = pick.build(c, def, name)
  end
  r.at = state.level
  state.built[name] = r
  state.fresh = state.fresh or {}
  state.fresh[name] = true
  if state.build_track and state.build_track.active then
    state.build_track.done[name] = true
  end
  build_dirty = true
  build_persist_count = build_persist_count + 1
  if (#state.queue == 0 and not state.queue_fill) or build_persist_count >= 16 then
    persist_cache()
  end
  return r
end


local function index_step()
  if state.ready then return end
  local r = M.RANGES[state.range]
  local from = state.next_id or r[1]
  local to = math.min(from + M.SLICE - 1, r[2])
  local ids = {}
  for id = from, to do ids[#ids + 1] = id end
  pick.index_add(state.index, ids)
  for _, id in ipairs(ids) do
    pick.pace()
    local rec = pick.item(id)
    if rec and rec.name and rec.name ~= "" and rec.slots and rec.slots ~= 0 then
      state.names[rec.name] = state.names[rec.name] or {}
      table.insert(state.names[rec.name], id)
    end
  end
  if to >= r[2] then
    state.range, state.next_id = state.range + 1, nil
    if state.range > #M.RANGES then state.ready = true end
  else
    state.next_id = to + 1
  end
end

-- Queues every set of the job again. The sets built stay in use until each is built again (a weapon skill right
-- after a loot still has its set); another job's are dropped.
local function reset_candidates()
  state.at_cap, state.at_level = {}, {}
  state.cands_ready, state.cands_phase, state.cands_slot = false, "cap", 0
end

function M.rebuild(paced_bags)
  M.refresh_bags(paced_bags)
  state.queue, state.fresh = {}, {}
  state.want_cache = false
  clear_sets_list_cache()
  engine.forget()
  pick.clear_stats_cache()
  state.built, state.built_job, state.cache_key = {}, state.job, nil
  state.built_job = state.job
  if not state.job then return end
  state.queue_fill, state.build_all = true, true
  state.build_track = { active = true, done = {}, total = 0, announced = false, job = state.job }
  state.current_build = nil
  if M.H.engine() then state.plan_refresh = engine.plan_key(ctx()) end
end

-- Puts a set first in the queue (the one the window shows, or an action wants).
function M.want_first(name)
  if state.fresh and state.fresh[name] then return end
  for i, s in ipairs(state.queue) do
    if s == name then table.remove(state.queue, i) break end
  end
  table.insert(state.queue, 1, name)
end

-- Job and level only (no bag scan). Bags are read when you open //vg or start Rebuild.
function M.refresh_light()
  if not M.H.on() then return end
  local p = M.H.player()
  if not p or not p.main_job or p.main_job == 0 then return end
  local job = M.H.job(p.main_job)
  local sub = p.sub_job or 0
  local job_changed = job ~= state.job
  local sub_changed = sub ~= (state.sub or 0)
  local level_changed = p.main_level ~= state.level or sub_changed
  if not job_changed and not level_changed then return end
  if job_changed or level_changed then reset_candidates() end
  state.job, state.level, state.sub = job, p.main_level, sub
  if job_changed or sub_changed then
    state.built, state.built_job, state.cache_key = {}, state.job, nil
    state.queue, state.queue_fill = {}, false
    state.want_cache = true
  else
    bump_built_level()
    if state.owned_sig and state.cache_key ~= gear_cache_key() then
      state.want_cache = true
    end
  end
end

local function apply_bag_scan()
  if not M.H.on() then return end
  local p = M.H.player()
  if not p or not p.main_job or p.main_job == 0 then return end
  local job = M.H.job(p.main_job)
  local sub = p.sub_job or 0
  local owned, elsewhere, sig = scan()
  state.elsewhere = elsewhere
  local dual = dual_wield()
  local job_changed = job ~= state.job
  local sub_changed = sub ~= (state.sub or 0)
  local gear_changed = sig ~= state.owned_sig or dual ~= state.dual
  local level_changed = p.main_level ~= state.level or sub_changed
  if job_changed or gear_changed or level_changed then
    reset_candidates()
    state.job, state.level, state.sub, state.owned, state.owned_sig, state.dual =
      job, p.main_level, sub, owned, sig, dual
    if gear_changed or job_changed or sub_changed then
      state.built, state.built_job, state.cache_key = {}, state.job, nil
      state.queue, state.queue_fill = {}, false
      state.want_cache = true
    else
      bump_built_level()
      if state.cache_key ~= gear_cache_key() then
        state.want_cache = true
      end
    end
  end
end

-- Every bag: for //vg and Rebuild. Yields so it stays inside the time budget (default: paced).
function M.refresh_bags(paced)
  if paced ~= false and not server.ready() then return end
  if paced == false then
    M.set_frame_pace()
    apply_bag_scan()
    return
  end
  pick.with_pacer(0.0015, function()
    M.set_frame_pace(pick.pace)
    local ok, err = pcall(apply_bag_scan)
    M.set_frame_pace()
    if not ok then error(err, 0) end
  end)
end

function M.refresh(opts)
  if opts and opts.bags then
    M.refresh_bags(opts.paced)
  else
    M.refresh_light()
  end
end

local function plan_step()
  if not state.plan_refresh or not state.job then return false end
  if not M.H.engine() then
    state.plan_refresh = nil
    return false
  end
  local c = ctx()
  local key = engine.plan_key(c)
  if sets_list_cache.job == state.job and sets_list_cache.key == key and sets_list_cache.list then
    state.plan_refresh = nil
    return false
  end
  local plan_list, by = engine.plan(c)
  local list = {}
  for _, o in ipairs(plan_list) do list[#list + 1] = o.Name end
  sets_list_cache.job, sets_list_cache.key, sets_list_cache.list, sets_list_cache.by = state.job, key, list, by
  state.plan_refresh = nil
  return true
end

local function queue_fill_step()
  if not state.queue_fill or not state.cands_ready or not state.job then return false end
  if not state.build_all then
    state.queue_fill = false
    return false
  end
  if M.H.engine() and not sets_list_cache.list then return false end
  for _, s in ipairs(M.job_sets(state.job)) do state.queue[#state.queue + 1] = s end
  state.queue_fill, state.build_all = false, false
  if state.build_track and state.build_track.active then
    state.build_track.total = #state.queue
  end
  return #state.queue > 0
end

-- One equipment slot toward cap-level and level candidates; paced.
local function candidates_step()
  if state.cands_ready or not state.ready or not state.job then return false end
  local p = M.H.player() or {}
  local me = M.H.me() or {}
  local slot = state.cands_slot or 0
  local phase = state.cands_phase or "cap"
  if phase == "cap" then
    state.at_cap[slot] = pick.candidates_slot(state.index, slot, p.main_job, me.race, M.cap())
  else
    state.at_level[slot] = pick.candidates_slot(state.index, slot, p.main_job, me.race, state.level, p.sub_job)
  end
  if slot >= 15 then
    if phase == "cap" then
      if state.level >= M.cap() then
        state.at_level = state.at_cap
        state.cands_ready, state.cands_phase, state.cands_slot = true, nil, nil
        if state.built_job ~= state.job then state.built, state.built_job = {}, state.job end
      else
        state.cands_phase, state.cands_slot = "level", 0
      end
    else
      state.cands_ready, state.cands_phase, state.cands_slot = true, nil, nil
      if state.built_job ~= state.job then state.built, state.built_job = {}, state.job end
    end
  else
    state.cands_slot = slot + 1
  end
  return true
end

-- One step of the work: prepare the server item table in small slices; check cached sets; plan.For off the UI;
-- lazily warm index/candidates only when sets are not already cached; one set from the queue.
function M.step()
  if not M.H.on() then return false end
  if not server.ready() then
    if not server.prepare_step(0.0015) then return true end
  end
  if state.want_cache and state.job and state.owned_sig and state.owned_sig ~= "" then
    if try_load_cache() then
      state.want_cache = false
    else
      local saved = cache.saved_sig(state.job)
      if not saved or not cache.sigs_match(state.owned_sig, saved) then
        state.want_cache = false
      end
    end
  end
  if plan_step() then return true end
  local have_cached = next(state.built or {}) ~= nil and state.cache_key == gear_cache_key()
  local need_warmup = not have_cached or state.build_all or state.queue_fill or #state.queue > 0
  if not state.ready then
    if not need_warmup then return false end
    index_step()
    if state.ready and state.cands_phase == nil then reset_candidates() end
    return true
  end
  if not state.job then return false end
  if not state.cands_ready then
    if not need_warmup then return false end
    if candidates_step() then return true end
  end
  if queue_fill_step() then return true end
  if #state.queue > 0 then
    local name = table.remove(state.queue, 1)
    state.current_build = name
    M.build(name)
    state.current_build = nil
    return true
  end
  finish_build_if_done()
  M.maybe_first_build_prompt()
  return false
end
M.frame = M.step

local function worker_queue_idle()
  return state.cands_ready and not state.queue_fill and not state.build_all and not state.plan_refresh
    and #state.queue == 0 and not state.current_build
end

-- Steps until the worker queue is idle, or limit (tests).
function M.pump_idle(limit)
  limit = limit or 10000
  for _ = 1, limit do
    M.step()
    if worker_queue_idle() then
      finish_build_if_done()
      return
    end
  end
end

-- The worker: steps the work in the background, yielding well under the 2 ms Lua soft cap.
local SHARE = 0.0007
function M.worker()
  local t0 = clock()
  local worker_pace = function()
    if clock() - t0 > SHARE then
      sleep_frames(1)
      t0 = clock()
    end
  end
  while true do
    t0 = clock()
    local prev = pick.set_pacer(worker_pace)
    local ok, more = pcall(M.step)
    pick.restore_pacer(prev)
    if not ok then
      chat.add("vanagear: build error: " .. tostring(more))
      sleep_frames(30)
    else
      sleep_frames(more and 1 or 30)
    end
  end
end

-- A set's pieces: the hand picks first, then the build's (a set not built yet is asked for first).
local pieces_cache = {}
local function copy_pieces(src)
  local out = {}
  for slot, p in pairs(src) do out[slot] = p end
  return out
end

function M.pieces(name)
  local r = state.built[name]
  if not (state.fresh and state.fresh[name]) then M.want_first(name) end
  local weps = saved().weapons
  local hand = M.hand(state.job, name)
  local sig_parts = {}
  for k, v in pairs(weps or {}) do sig_parts[#sig_parts + 1] = "w:" .. k .. "=" .. tostring(v) end
  for k, h in pairs(hand) do sig_parts[#sig_parts + 1] = "h:" .. k .. "=" .. tostring(h and h.name or "") end
  table.sort(sig_parts)
  local sig = table.concat(sig_parts, ";")
  local c = pieces_cache[name]
  if c and c.r == r and c.sig == sig then
    return copy_pieces(c.out)
  end
  local out = {}
  if r then
    for slot, o in pairs(r.slots) do
      if o.pick then
        local rec = pick.item(o.pick.id)
        out[slot] = { name = rec and rec.name, augments = o.pick.owned and o.pick.owned.augments or nil }
      end
    end
  end
  -- /vg weapon: the player's weapon in every set.
  for slot_name, weapon in pairs(weps or {}) do
    for slot, n in pairs(pick.SLOT_NAMES) do
      if n == slot_name then out[slot] = { name = weapon } end
    end
  end
  for slot_name, h in pairs(hand) do
    for slot, n in pairs(pick.SLOT_NAMES) do
      if n == slot_name then out[slot] = h end
    end
  end
  pieces_cache[name] = { r = r, sig = sig, out = out }
  return copy_pieces(out)
end

-- The owned piece named in `names` (the first we hold), for the element rules.
local function owned_named(names)
  for _, n in ipairs(names) do
    for _, o in ipairs(state.owned or {}) do
      if o.name == n then return { name = n } end
    end
  end
end

-- The element rules over a casting set's pieces: the element's staff (affinity; up to level 75, mages), the obi when
-- the day or the weather is the element.
local OBI_SETS = { Nuke = true, Nuke_MB = true, NukeACC = true, Burst = true, Cure = true, Drain = true,
  DrainAspir = true, Divine = true, Dark = true, Ninjutsu = true, Ninjutsu_Nuke = true, BlueMagical = true,
  BluMag = true, QuickDraw = true, MagicAcc = true, Macc = true, Enfeebling = true, Enfeebling_MND = true,
  Enfeebling_INT = true }
-- game.time().weekday (0 Firesday .. 7 Darksday) -> the day's element.
local DAY_ELEMENT = { [0] = "fire", "earth", "water", "wind", "ice", "thunder", "light", "dark" }

local function element_gear(pieces, set_name, el)
  if not el or not OBI_SETS[set_name] then return end
  if sets.MAGE_JOBS[state.job] and (state.level or 0) <= 75 then
    local staves = sets.STAVES[el]
    local staff = owned_named({ staves[2], staves[1] })
    if staff then pieces[0] = staff; pieces[1] = nil end
  end
  local t = M.H.time() or {}
  local weather = M.H.weather()
  local day_el = DAY_ELEMENT[t.weekday or -1]
  local w_el = weather and res and res.weather_element and sets.ELEMENT_ID[res.weather_element(weather) or -1]
  if day_el == el or w_el == el then
    if M.H.engine() then
      local named = "Obi_" .. el:sub(1, 1):upper() .. el:sub(2)
      local r = state.built[named] or state.built.Obi
      local waist = r and r.slots[10] and r.slots[10].pick
      if waist then pieces[10] = { name = pick.item(waist.id).name } end
    else
      local obi = owned_named({ sets.OBIS[el], sets.OBI_ALL })
      if obi then pieces[10] = obi end
    end
  end
end

-- A weapon skill's gorget and belt by its skillchain elements (Fotia for any).
local function ws_gear(pieces, ws)
  if not ws or not ws.sc then return end
  local els = {}
  for _, p in ipairs(ws.sc) do
    for _, e in ipairs(sets.SC_ELEMENTS[p] or {}) do els[e] = true end
  end
  local neck, waist = { sets.FOTIA.neck }, { sets.FOTIA.waist }
  for e in pairs(els) do
    neck[#neck + 1] = sets.GORGETS[e]
    waist[#waist + 1] = sets.BELTS[e]
  end
  pieces[9] = owned_named(neck) or pieces[9]
  pieces[10] = owned_named(waist) or pieces[10]
end

-- The pieces as core.resolve wants.
local function wants(pieces)
  local w = {}
  for slot, p in pairs(pieces) do
    if p and p.name then w[slot] = { name = p.name, augments = p.augments } end
  end
  return w
end

-- Ammo stays while a bow, gun or crossbow is worn, or while the ammo is thrown (shuriken): another piece there would
-- break the next shot or throw.
local function keep_ammo()
  local worn = core.worn()
  local range = worn[2] and pick.item(worn[2].id)
  local ammo = worn[3] and pick.item(worn[3].id)
  return (range and (range.skill == 25 or range.skill == 26)) or (ammo and ammo.skill == 27)
end

-- Usable gear the player put on (charges: Warp Ring, Empress Band...) keeps its slot until used or taken off.
local used = {}
local function keep_usable(pieces)
  local worn = core.worn()
  for slot, w in pairs(worn) do
    local rec = pick.item(w.id)
    if rec and (rec.max_charges or 0) > 0 and not used[w.id] and not core.put_by_us(slot, w) and pieces[slot]
      and pieces[slot].name ~= rec.name then
      pieces[slot] = nil
    end
  end
  for id in pairs(used) do
    local on = false
    for _, w in pairs(worn) do on = on or w.id == id end
    if not on then used[id] = nil end
  end
end

local function pieces_copy(pieces)
  local copy = {}
  for slot, p in pairs(pieces) do
    copy[slot] = p and { name = p.name, augments = p.augments } or nil
  end
  return copy
end

-- Returns how many slots it changed, and slots resolve could not find.
local function wear(pieces, style, resolve_opt)
  if pieces[3] and keep_ammo() then pieces[3] = nil end
  -- A locked slot (/vg lock) is left as it is.
  for slot in pairs(M.locks()) do pieces[slot] = nil end
  keep_usable(pieces)
  local want = wants(pieces)
  local list, left = core.resolve(want, {
    log_names = false,
    force = resolve_opt and resolve_opt.force,
    owned = state.owned,
  })
  core.send(core.packets(list, style or "auto", 8))
  return #list, left, want
end

-- Wears a set now (the window's Wear Now).
function M.wear_set(name)
  local pieces = M.pieces(name)
  if not next(wants(pieces)) then
    chat.add(("vanagear: %s has no built gear yet — Rebuild first."):format(name or "?"))
    return 0
  end
  -- Force: compare to real equipment and resend even if a prior swap is still in flight.
  local n, left, want = wear(pieces_copy(pieces), "auto", { force = true })
  if n == 0 and not core.wants_met(want, { log_names = false }) then
    n, left = wear(pieces_copy(pieces), "auto", { force = true })
  end
  if n > 0 then
    chat.add(("vanagear: wearing %s (%d piece%s)."):format(name or "?", n, n == 1 and "" or "s"))
  elseif n == 0 then
    if left and next(left) then
      chat.add(("vanagear: could not find pieces for %s in your bags (check wardrobes)."):format(name or "?"))
    elseif core.wants_met(want, { log_names = false }) then
      chat.add(("vanagear: %s is already what you are wearing."):format(name or "?"))
    else
      chat.add(("vanagear: %s did not equip — try again or check you are not locked from swapping."):format(name or "?"))
    end
  end
  return n
end

-- Auto idle: regen below 60% HP and refresh below 70% MP, held until 80% / 90% (not flapping at the edge).
local auto = { regen = false, refresh = false }
local function auto_idle(p)
  local hpp, mpp = p.hpp or 100, p.mpp or 100
  auto.regen = hpp < 60 or (auto.regen and hpp < 80)
  auto.refresh = (p.mp_max or 0) > 0 and (mpp < 70 or (auto.refresh and mpp < 90))
  return auto.regen and "regen" or (auto.refresh and "refresh") or nil
end

local function has_buff_name(target)
  local want = target:lower()
  for _, b in ipairs(M.H.buffs() or {}) do
    local ok, nm = pcall(function() return res and res.status and res.status(b.id) end)
    if ok and type(nm) == "string" and nm:lower() == want then return true end
  end
  return false
end

-- The set our status and toggles want between actions (vanagear template names when the engine is on).
function M.default_set()
  local p = M.H.player() or {}
  local job_sets = job_sets_map(state.job or "")
  local modes = M.modes()
  local function first(...)
    for _, s in ipairs({ ... }) do
      if job_sets[s] then return s end
    end
  end
  local eng = M.H.engine()
  if p.status == 1 then
    -- Engaged: Tp_<mode> (Default / Acc / Hybrid), stance variants, or a pet fighting set.
    local tp = modes.hybrid and "Hybrid" or (modes.acc and "Acc") or "Default"
    if eng then
      if M.H.pet() then
        if modes.pet == "dt" then return first("PetDT", "PetTP", "Tp_" .. tp, "Tp_Default") end
        if modes.pet == "acc" then return first("PetAcc", "PetTP", "Tp_" .. tp, "Tp_Default") end
        return first("PetTP", "Tp_" .. tp, "Tp_Default")
      end
      if has_buff_name("Hasso") then
        local st = tp == "Default" and "Hasso" or ("Hasso_" .. tp)
        return first(st, "Hasso", "Tp_" .. tp, "Tp_Default")
      end
      if has_buff_name("Seigan") then
        local st = tp == "Default" and "Seigan" or ("Seigan_" .. tp)
        return first(st, "Seigan", "Tp_" .. tp, "Tp_Default")
      end
      if has_buff_name("Footwork") then
        local st = tp == "Default" and "FootworkTP" or ("FootworkTP_" .. tp)
        return first(st, "FootworkTP", "Tp_" .. tp, "Tp_Default")
      end
      return first("Tp_" .. tp, "Tp_Default")
    end
    if modes.hybrid then return first("TP_Hybrid", "TP_MNK", "TP") end
    if modes.acc then return first("TP_Acc", "TP_MNK", "TP") end
    if M.H.pet() then
      if modes.pet == "dt" then return first("TP_Pet_DT", "TP_Pet", "Automaton", "TP_MNK", "TP") end
      if modes.pet == "acc" then return first("TP_Pet_Acc", "TP_Pet", "Automaton", "TP_MNK", "TP") end
      return first("TP_Pet", "Automaton", "TP_MNK", "TP")
    end
    return first("TP_MNK", "TP")
  end
  if p.status == 33 then return first("Resting", "Idle") end
  if M.H.pet() then
    if eng then return first("PetIdle", "Idle") end
    return first("Idle_Avatar", "Idle_Luopan", "Idle_Pet", "Idle")
  end
  local idle = modes.idle or "auto"
  if idle == "plain" then return "Idle" end
  if idle == "auto" then idle = auto_idle(p) end
  if idle == "regen" then return first("Idle_Regen", "Idle") end
  if idle == "refresh" then return first("Idle_Refresh", "Idle") end
  return "Idle"
end


local busy_until = 0
-- An action wore its sets: the status set goes back on once it ends.
local restore = false
local restore_tries = 0
-- /vg stage: timers for Interim and midcast are cancelled when the cast ends or a new one starts.
local cast_swaps = { gen = 0 }
local STAGE_MIN_CAST = 0.35
local STAGE_INTERIM_DELAY = 0.12
local STAGE_MIDCAST_LEAD = 0.25

local function bump_cast_swaps()
  cast_swaps.gen = cast_swaps.gen + 1
  return cast_swaps.gen
end

local function cast_swaps_live(gen)
  return gen == cast_swaps.gen
end

local function staging_on(modes)
  return modes.stage ~= false
end

-- Wearing the sets: the settings, and the player turned it on in the window (nothing moves after an update until
-- they do).
function M.loaded()
  return M.H.on() and M.active() and state.job ~= nil and (state.ready or next(state.built or {}) ~= nil)
end

-- The sets an action wears: {precast, midcast} names, and its element / weapon skill.
-- With the engine on, names are vanagear's (Cure, Nuke, Burst, Ws_Default, SavageBlade...); otherwise the catalogue's.
function M.route(act)
  local job_sets = job_sets_map(state.job)
  local modes = M.modes()
  local eng = M.H.engine()
  local function have(name) return name and job_sets[name] and name or nil end

  if act.category == 3 then
    local sp = M.H.spell(act.param)
    if not sp then return nil end
    sp.id = sp.id or act.param
    if eng then
      local vplan = require("src.vg.plan")
      local skill_name = ({
        [32] = "Divine Magic", [33] = "Healing Magic", [34] = "Enhancing Magic", [35] = "Enfeebling Magic",
        [36] = "Elemental Magic", [37] = "Dark Magic", [39] = "Ninjutsu", [40] = "Singing", [41] = "Singing",
        [42] = "Singing", [43] = "Blue Magic", [44] = "Geomancy",
      })[sp.skill]
      local own = vplan.WsSetName(sp.name)
      local kind = skill_name and vplan.SpellMode(skill_name, sp.name)
      local mid = have(own) or have(kind)
      -- family sets the templates wear (Regen II -> Regen, Aspir -> Drain)
      if not have(own) then
        local n = sp.name or ""
        if n:find("^Phalanx") then mid = have("Phalanx") or mid end
        if n:find("^Stoneskin") then mid = have("Stoneskin") or mid end
        if n:find("^Regen") then mid = have("Regen") or mid end
        if n:find("^Refresh") then mid = have("Refresh") or mid end
        if n:find("^Drain") or n:find("^Aspir") then mid = have("Drain") or mid end
        if n:find("helix") then mid = have("Helix") or mid end
        if n:find("na$") or n == "Cursna" then mid = have("Cursna") or mid end
      end
      local n = sp.name or ""
      local pre = have("Precast")
      if n:find("^Cur") then pre = have("Cure_Precast") or pre end
      if skill_name == "Singing" then pre = have("Song_Precast") or pre end
      if (skill_name == "Elemental Magic" or (skill_name == "Ninjutsu" and (sp.name or ""):find("^%a+ton:"))) then
        if modes.macc then mid = have("NukeACC") or mid end
        if modes.mb then mid = have("Burst") or mid end
      elseif skill_name == "Enfeebling Magic" and modes.macc then
        mid = have("Macc") or mid
      end
      if skill_name == "Summoning Magic" or sp.skill == 38 then
        pre = vact.summoning_pre(job_sets) or pre
        mid = vact.summoning_mid(sp.name, mid, job_sets)
      end
      local interim = staging_on(modes) and have("Interim") or nil
      return { pre, mid, element = sets.ELEMENT_ID[sp.element or -1], cast = sp.cast_time, interim = interim }
    end
    local r = sets.spell_sets(sp, blu)
    if r[2] == "Nuke" and modes.mb and job_sets.Nuke_MB then r[2] = "Nuke_MB" end
    if r[2] == "Nuke" and modes.macc and job_sets.MagicAcc then r[2] = "MagicAcc" end
    local interim = staging_on(modes) and job_sets.Interim and "Interim" or nil
    return { job_sets[r[1]] and r[1] or nil, job_sets[r[2]] and r[2] or nil, element = sets.ELEMENT_ID[sp.element or -1],
      cast = sp.cast_time, interim = interim }
  elseif act.category == 7 then
    local id = act.param
    local a = M.H.ability(id)
    local ws = wslist[id]
    if eng then
      local own = a and require("src.vg.plan").WsSetName(a.name)
      if have(own) then return { nil, own, ws = ws } end
      return { nil, have("Ws_Default"), ws = ws }
    end
    local own = "WS:" .. id
    if job_sets[own] then return { nil, own, ws = ws } end
    if ws and ws.kind == "ranged" and job_sets.RangedWS then return { nil, "RangedWS", ws = ws } end
    return { nil, job_sets.WS and "WS" or nil, ws = ws }
  elseif act.category == 9 then
    local a = M.H.ability(core.res_id(act))
    if not a then return nil end
    if eng then
      local pre, mid = vact.job_ability(a, job_sets, modes)
      return { pre, mid }
    end
    local r = sets.ability_sets(a.name, job_sets)
    return { nil, r[1] }
  elseif act.category == 16 then
    local mid = have("Midshot")
    if eng and modes.acc then mid = have("Midshot_Acc") or mid end
    return { have("Preshot"), mid }
  end
end


function M.action(act)
  if not M.loaded() or act.kind == "item" then return end
  -- Packet hooks have a short budget; skip bag scans until the paced inventory read has finished.
  if not state.owned_sig or not state.owned then return end
  local r = M.route(act)
  if not r or (not r[1] and not r[2]) then
    if act.category == 7 and M.H.ws_line() then
      local a = M.H.ability(act.param)
      chat.add("Gearshift: no set for " .. (a and a.name or ("weapon skill " .. act.param)) .. ".")
    end
    return
  end
  if r[1] then wear(M.pieces(r[1]), "auto") end
  local main
  if r[2] then
    main = M.pieces(r[2])
    element_gear(main, r[2], r.element)
    if r.ws then
      if r.ws.kind == "magic" then element_gear(main, "Nuke", r.ws.element) end
      ws_gear(main, r.ws)
    end
  end
  -- /vg stage on (default): precast, Interim during the bar, midcast just before the spell lands.
  local cast = r.cast or 0
  local staged = act.category == 3 and staging_on(M.modes()) and cast >= STAGE_MIN_CAST and r[2]
  if staged then
    local gen = bump_cast_swaps()
    core.H.inject(act.packet)
    if r.interim then
      timer.after(STAGE_INTERIM_DELAY, function()
        if not cast_swaps_live(gen) or not M.loaded() then return end
        wear(M.pieces(r.interim), "single")
      end)
    end
    local mid_at = math.max(0.05, cast - STAGE_MIDCAST_LEAD)
    timer.after(mid_at, function()
      if not cast_swaps_live(gen) or not M.loaded() then return end
      if main then wear(main, "single") end
    end)
    busy_until = clock() + math.max(3, cast + 2)
    restore = true
    restore_tries = 0
    return false
  end
  -- A weapon skill or an ability lands at once: its set goes first (the server also refuses weapons and ammo once a
  -- weapon skill has started). A spell's or a shot's comes after, for the cast (stage off or instant).
  local instant = act.category == 7 or act.category == 9
  local changed = main and instant and wear(main, "single")
  if act.category == 7 and M.H.ws_line() then
    local a = M.H.ability(act.param)
    local ws = a and a.name or ("weapon skill " .. act.param)
    local def = r[2] and M.set_def(r[2], true)
    local set = def and def.label or r[2]
    if changed == 0 then
      chat.add(string.format("Gearshift: %s, the %s set already on.", ws, set))
    else
      chat.add(string.format("Gearshift: %s, the %s set on before it (%d piece%s).", ws, set, changed,
        changed == 1 and "" or "s"))
    end
  end
  core.H.inject(act.packet)
  if main and not instant then wear(main, "single") end
  -- Held until the action ends (its finish or interruption below), at most its cast time and a margin.
  busy_until = clock() + math.max(3, (r.cast or 0) + 2)
  restore = true
  restore_tries = 0
  return false
end

local DONE = { [2] = true, [3] = true, [4] = true, [5] = true, [6] = true, [14] = true, [15] = true }
function M.on_action(a)
  if not M.loaded() then return end
  local p = M.H.player()
  if not p or a.actor ~= p.id then return end
  -- A finish, or an interrupted cast / shot (param 28787).
  if DONE[a.category] or ((a.category == 8 or a.category == 12) and a.param == 28787) then
    busy_until = 0
    bump_cast_swaps()
  end
  -- A worn charged piece used (category 5, the item's id): it is let go, and the status set comes back (a potion or
  -- food changes nothing).
  if a.category == 5 and a.param then
    for slot, w in pairs(core.worn()) do
      local rec = pick.item(w.id)
      if w.id == a.param and rec and (rec.max_charges or 0) > 0 and not core.put_by_us(slot, w) then
        used[a.param] = true
        restore = true
        restore_tries = 0
      end
    end
  end
end

function M.on_zone_change()
  if not M.loaded() then return end
  busy_until = 0
  bump_cast_swaps()
  restore = true
  restore_tries = 0
end

-- Between actions: the status's set, and the Movement set's moving pieces while we run.
local last_default, last_pos
local function moving()
  local p = M.H.player()
  local pos = p and p.pos
  if not pos then return false end
  local moved = last_pos and ((pos.x - last_pos.x) ^ 2 + (pos.z - last_pos.z) ^ 2) > 0.01
  last_pos = { x = pos.x, z = pos.z }
  return moved or false
end

-- A set's pieces that carry the stat, laid over the pieces of the set worn (a set not built yet is asked for first).
local function overlay(pieces, set_name, stat)
  local r = state.built[set_name]
  if not r then
    M.want_first(set_name)
    return
  end
  for slot, o in pairs(r.slots) do
    if o.pick and (o.pick.s.stats[stat] or 0) > 0 then pieces[slot] = { name = pick.item(o.pick.id).name } end
  end
end

-- The towns where the Town set goes on (GetAwayCoxn's list, as vanagear has it).
local TOWNS = {}
for _, n in ipairs({ "Tavnazian Safehold", "Al Zahbi", "Aht Urhgan Whitegate", "Nashmau", "Southern San d'Oria [S]",
  "Bastok Markets [S]", "Windurst Waters [S]", "San d'Oria-Jeuno Airship", "Bastok-Jeuno Airship",
  "Windurst-Jeuno Airship", "Kazham-Jeuno Airship", "Southern San d'Oria", "Northern San d'Oria", "Port San d'Oria",
  "Chateau d'Oraguille", "Bastok Mines", "Bastok Markets", "Port Bastok", "Metalworks", "Windurst Waters",
  "Windurst Walls", "Port Windurst", "Windurst Woods", "Heavens Tower", "Ru'Lude Gardens", "Upper Jeuno",
  "Lower Jeuno", "Port Jeuno", "Rabao", "Selbina", "Mhaura", "Kazham", "Norg", "Mog Garden",
  "Celennia Memorial Library", "Western Adoulin", "Eastern Adoulin" }) do
  TOWNS[n] = true
end
-- The status effects the ailment sets answer to (the server's effect ids).
local SLEEP, DOOM, WEAKNESS = { [2] = true, [19] = true }, { [15] = true, [30] = true }, { [1] = true }

-- A whole set laid over the pieces (no weapons: they would reset TP), when it holds anything.
local function lay(pieces, set_name)
  local r = state.built[set_name]
  local mine = M.hand(state.job, set_name)
  if not r then
    M.want_first(set_name)
  end
  local any = false
  for slot, piece in pairs(M.pieces(set_name)) do
    if slot > 2 and piece.name then
      pieces[slot] = piece
      any = true
    end
  end
  return any or next(mine) ~= nil
end

-- Vanagear's include.Default, over the status set: the Town set standing in a town, the damage taken gear (the toggle,
-- or below 40% HP), the pet's below half its HP, and the ailment sets last, so what you wear for them beats the rest.
function M.lay_status_sets(pieces, p, modes)
  local function has(ids)
    for _, b in ipairs(M.H.buffs() or {}) do
      if ids[b.id] then return true end
    end
  end
  if (p.status or 0) == 0 then
    local zone = M.H.zone_name()
    if zone and TOWNS[zone] then lay(pieces, "Town") end
  end
  if M.H.engine() then
    -- vanagear: /vg dt all|pdt|mdt
    if modes.pdt and not modes.mdt then
      lay(pieces, "Dt_Physical")
    elseif modes.mdt and not modes.pdt then
      lay(pieces, "Dt_Magic")
    elseif modes.pdt or modes.mdt then
      lay(pieces, "Dt")
    end
  else
    if modes.pdt and modes.mdt then
      lay(pieces, "Dt")
    elseif modes.pdt then
      lay(pieces, "PDT")
    elseif modes.mdt then
      lay(pieces, "MDT")
    end
  end
  if (p.hpp or 100) < 40 then lay(pieces, "Dt") end
  local pet_hpp = M.H.pet_hpp()
  if pet_hpp and pet_hpp < 50 then lay(pieces, "PetDT") end
  if has(SLEEP) then lay(pieces, "Sleeping") end
  if has(DOOM) then lay(pieces, "Doomed") end
  if has(WEAKNESS) then lay(pieces, "Reraise") end
end

-- The status set is worn when it changes (the status, a toggle, the level's picks, running) or after an action, not
-- every tick: a piece changed by hand stays on until then.
local last_sig, last_tick_state
function M.tick()
  if not M.loaded() or clock() < busy_until then return end
  if #state.queue > 0 or state.queue_fill or state.build_all or state.current_build then return end
  local name = M.default_set()
  -- Not while it is being built: half a set would be worn, then the whole one.
  local built_ref = state.built[name]
  if not built_ref then
    M.want_first(name)
    return
  end
  local modes = M.modes()
  local running = moving()
  local p = M.H.player() or {}
  if not restore then
    local mparts = {}
    for k, v in pairs(modes) do
      if v then mparts[#mparts + 1] = k .. "=" .. tostring(v) end
    end
    table.sort(mparts)
    local slp, dom, wk = false, false, false
    for _, b in ipairs(M.H.buffs() or {}) do
      local id = b.id
      if SLEEP[id] then slp = true
      elseif DOOM[id] then dom = true
      elseif WEAKNESS[id] then wk = true end
    end
    local zone = (p.status or 0) == 0 and (M.H.zone_name() or "") or ""
    local pet_low = (M.H.pet_hpp() or 100) < 50 and "1" or "0"
    local quick = ("%s|%s|%s|%s|%s|%s|%s|%s|%s%s%s"):format(
      name, tostring(p.status or 0), running and "1" or "0",
      tostring(p.hpp or 100), tostring(p.mpp or 100), table.concat(mparts, ","),
      tostring(zone), pet_low, slp and "1" or "0", dom and "1" or "0", wk and "1" or "0"
    )
    if last_tick_state and quick == last_tick_state.quick and built_ref == last_tick_state.built then
      return
    end
    last_tick_state = { quick = quick, built = built_ref }
  else
    last_tick_state = nil
  end
  -- Gear laid over the status set: Movement while we run, or always with /vg kite (and /vg idle speed, standing
  -- still), Treasure Hunter with /vg th.
  local pieces = M.pieces(name)
  if running or modes.kite or (modes.idle == "speed" and (p.status or 0) == 0) then overlay(pieces, "Movement", "move") end
  if modes.th and p.status == 1 then overlay(pieces, "TH", "th") end
  M.lay_status_sets(pieces, p, modes)
  last_default = name
  local sig = {}
  for slot = 0, 15 do sig[#sig + 1] = pieces[slot] and pieces[slot].name or "" end
  sig = name .. "|" .. table.concat(sig, "|")
  if sig == last_sig and not restore then return end
  local force_restore = restore and restore_tries > 0
  local n = wear(pieces, "auto", force_restore and { force = true } or nil)
  last_sig = sig
  if restore then
    if (force_restore and n == 0) or core.wants_met(wants(pieces), { log_names = false, owned = state.owned }) then
      restore, restore_tries = false, 0
    elseif restore_tries < 5 then
      restore_tries = restore_tries + 1
    else
      restore, restore_tries = false, 0
    end
  end
end

function M.current() return last_default end

-- //vg mode <hybrid|acc|pdt|mdt|mb|macc> toggles one; "off" clears them.
function M.toggle(mode)
  local modes = M.modes()
  if mode == "off" then
    for k in pairs(modes) do modes[k] = nil end
    return "toggles off"
  end
  modes[mode] = not modes[mode] or nil
  return mode .. (modes[mode] and " on" or " off")
end


-- Slot words: ours, and the equipment menu's (ear1, ring2...).
local SLOT_ALIAS = { ear1 = "left_ear", ear2 = "right_ear", lear = "left_ear", rear = "right_ear", ring1 = "left_ring",
  ring2 = "right_ring", lring = "left_ring", rring = "right_ring" }
M.SLOT_NAME = pick.SLOT_NAMES
M.SLOT_LABEL = { [0] = "Main", "Sub", "Range", "Ammo", "Head", "Body", "Hands", "Legs", "Feet", "Neck", "Waist",
  "L. Ear", "R. Ear", "L. Ring", "R. Ring", "Back" }
function M.slot_index(word)
  word = (word or ""):lower()
  word = SLOT_ALIAS[word] or word
  for slot, n in pairs(pick.SLOT_NAMES) do
    if n == word then return slot end
  end
end

local function norm(s) return (tostring(s or ""):lower():gsub("[^%w]", "")) end

-- A set of the job by its name or label ("tp", "Cure", "Savage Blade"), as the window lists them.
function M.find_set(word)
  local w = norm(word)
  if w == "" then return nil end
  for _, name in ipairs(M.job_sets(state.job or "")) do
    local def = M.set_def(name, true)
    if norm(name) == w or (def and norm(def.label) == w) then return name end
  end
end

-- Slots left alone for the job (/vg lock): {slot = true}.
function M.locks()
  local b = saved()
  b.locks = b.locks or {}
  return b.locks[state.job or ""] or {}
end

-- slot: 0..15, or "all".
function M.lock(slot, on)
  local b = saved()
  b.locks = b.locks or {}
  local job = state.job or ""
  b.locks[job] = b.locks[job] or {}
  for s = 0, 15 do
    if slot == "all" or slot == s then b.locks[job][s] = on or nil end
  end
  if not next(b.locks[job]) then b.locks[job] = nil end
  last_sig = nil
  M.rebuild()   -- the engine leaves a locked slot out of every set
end

-- A piece we carry by name (any case), as it is spelled.
local function owned_name(word)
  local w = norm(word)
  for _, o in ipairs(state.owned or {}) do
    if norm(o.name) == w then return o.name end
  end
end

-- /vg weapon main|sub|range <item | none>: kept in every set. Returns the piece's name, or nil for none.
function M.set_weapon(slot_name, item)
  local b = saved()
  b.weapons = b.weapons or {}
  if item == nil or item:lower() == "none" then
    b.weapons[slot_name] = nil
    if not next(b.weapons) then b.weapons = nil end
    return true
  end
  local name = owned_name(item)
  if not name then return false end
  b.weapons[slot_name] = name
  last_sig, last_tick_state = nil, nil
  return true, name
end

-- Hand picks changed: the auto-wear tick should run again.
function M.bump_wear()
  last_sig, last_tick_state = nil, nil
end

-- /vg set <set> <slot> <item | auto>: one slot of a built set by hand, as the window's lists do.
function M.set_slot(set_name, slot_name, item)
  local h = M.hand(state.job, set_name)
  if item:lower() == "auto" then
    h[slot_name] = nil
    return true
  end
  local name = owned_name(item)
  if not name then return false end
  h[slot_name] = { name = name }
  last_sig, last_tick_state = nil, nil
  return true, name
end

-- What an owned piece is worth in a slot of a set: by the engine's weights for a set it built, else the builder's.
function M.rate(set_name, def, o, slot)
  local r = state.built[set_name]
  local v = r and r.engine and engine.rate(set_name, ctx(), o, slot)
  if v then return v end
  return pick.score(pick.stats_of(o.id, o.augments), def)
end

-- /vg why <set> <slot>: the piece that won and the ones behind it, by the set's score.
function M.why(set_name, slot)
  local def, r = M.set_def(set_name), state.built[set_name]
  if not def or not r then
    M.want_first(set_name)
    return nil
  end
  local c = ctx()
  local list, seen = {}, {}
  for _, o in ipairs(state.owned or {}) do
    pick.pace()
    local rec = pick.item(o.id)
    if not seen[o.name] and pick.fits(rec, slot, c.job_id, c.race, c.level, c.sub_id) then
      seen[o.name] = true
      list[#list + 1] = { name = o.name, score = M.rate(set_name, def, o, slot) }
    end
  end
  table.sort(list, function(a, b) return a.score > b.score end)
  local won = r.slots[slot] and r.slots[slot].pick
  return { won = won and pick.item(won.id).name, how = r.slots[slot] and r.slots[slot].how, list = list, def = def }
end

-- /vg upgrades: pieces in storage (outside the bags we wear from) that would win a slot of a set we built.
function M.upgrades()
  local c = ctx()
  local out, seen = {}, {}
  for _, name in ipairs(M.job_sets(state.job or "")) do
    local def, r = M.set_def(name), state.built[name]
    if def and r then
      for slot = 4, 15 do
        local cur = r.slots[slot] and r.slots[slot].pick
        local cur_score = cur and (cur.owned and M.rate(name, def, cur.owned, slot) or pick.score(cur.s, def)) or 0
        for _, o in ipairs(state.elsewhere or {}) do
          pick.pace()
          local rec = pick.item(o.id)
          if pick.fits(rec, slot, c.job_id, c.race, c.level, c.sub_id) then
            local sc = M.rate(name, def, o, slot)
            if sc > cur_score and sc > 0 and not seen[o.name] then
              seen[o.name] = true
              out[#out + 1] = { name = o.name, bag = core.BAG_NAMES[o.bag] or tostring(o.bag), set = def.label or name,
                slot = pick.SLOT_NAMES[slot] }
            end
          end
        end
      end
    end
  end
  return out
end

return M
