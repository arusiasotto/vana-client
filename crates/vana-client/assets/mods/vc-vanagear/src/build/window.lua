-- //vg window: your job's sets.

local run = require("src.build.run")
local pick = require("src.build.pick")
local sets = require("src.build.sets")
local grid = require("src.equip_grid")

local M = {}
M.WIN = "gsvg"
local PAGE = 1
local SLOT_LABEL = { [0] = "Main", "Sub", "Range", "Ammo", "Head", "Body", "Hands", "Legs", "Feet", "Neck", "Waist",
  "L. Ear", "R. Ear", "L. Ring", "R. Ring", "Back" }
local BAG_LABEL = { [1] = "Mog Safe", [2] = "Storage", [4] = "Mog Locker", [5] = "Mog Satchel", [6] = "Mog Sack",
  [7] = "Mog Case", [9] = "Mog Safe 2" }
local GOOD, FAIR, LOW = { 240, 170, 60, 255 }, { 230, 220, 110, 255 }, { 120, 170, 230, 255 }

local view = { tab = 1, set = 1, group = 1, slot = nil, job = nil }
local groups_cache = { key = nil, groups = nil }

local GROUP_ORDER = { "Status", "Melee & range", "Casting", "Spells", "Weapon skills", "Job abilities",
  "Element & obi", "Utility", "Other" }
local warn_cache = { key = nil, text = "" }
local warn_inv = { owned = nil, elsewhere = 0 }
local UI_SHARE = 0.0015
local POLL_WARMUP, POLL_REBUILD, POLL_OTHER = 0.4, 1.0, 0.5
local poll_last_stamp, poll_last_draw = nil, 0
local redraw_queued = false

local function pace_ui()
  local t0 = clock()
  local prev = pick.set_pacer(function()
    if clock() - t0 > UI_SHARE then
      sleep_frames(1)
      t0 = clock()
    end
  end)
  return function() pick.restore_pacer(prev) end
end

local function is_status_set(name)
  return name == "Idle" or name:match("^Idle_") or name == "Resting" or name == "Movement" or name == "Town"
    or name:match("^Dt") or name == "PDT" or name == "MDT" or name == "TH" or name == "Doomed" or name == "Sleeping"
    or name == "Reraise" or name == "HolyWater" or name:match("^PetD") or name == "Idle_Pet" or name == "Idle_Luopan"
    or name == "Idle_Avatar"
end

local function is_melee_set(name)
  return name:match("^Tp_") or name:match("^Ws_") or name:match("^Preshot") or name:match("^Midshot")
    or name:match("^WS:") or name:match("^PetT") or name:match("^PetA") or name == "Waltz" or name == "Steps"
    or name == "Jump" or name == "Automaton" or name == "WS" or name == "RangedWS" or name == "TP"
    or name == "TP_Hybrid" or name == "TP_Acc" or name == "TP_MNK" or name == "TP_Pet"
end

local function is_casting_template(name)
  if name:match("^Precast") or name == "Interim" or name:match("Precast$") then return true end
  if name:match("^Cure") or name == "Healing" or name == "NaSpells" then return true end
  if name:match("^Enhancing") or name == "Stoneskin" or name == "Phalanx" or name == "Regen" or name:match("^Refresh")
    or name == "Enspell" or name == "Helix" then return true end
  if name:match("^Enfeebling") or name == "Macc" or name == "Stun" then return true end
  if name:match("^Nuke") or name == "Burst" or name:match("^MagicAcc") then return true end
  if name == "Dark" or name:match("^Drain") or name == "Divine" or name == "Absorb" or name == "DreadSpikes" then return true end
  if name:match("^Song") or name == "March" or name == "Madrigal" or name == "Ballad" or name == "Minuet"
    or name == "Paeon" or name == "Etude" or name == "Carol" or name == "Mazurka" or name == "Lullaby"
    or name == "Elegy" or name == "Requiem" or name == "Threnody" or name == "Finale" or name == "Scherzo"
    or name == "Prelude" or name == "Hymnus" or name == "Virelai" or name == "Nocturne" then return true end
  if name:match("^Ninjutsu") or name == "Utsusemi" then return true end
  if name:match("^Blue") or name == "WhiteWind" then return true end
  if name:match("^Geo") or name == "Indi" or name == "BluPhys" or name == "BluMag" or name == "BluDebuff"
    or name == "BluHeal" or name == "BluBuff" then return true end
  if name == "BloodPact" or name == "BP_Delay" or name == "Ready" or name == "Reward" or name == "Charm"
    or name == "Roll" or name == "QuickDraw" then return true end
  return false
end

local function set_group(name, plan_by)
  local entry = plan_by and plan_by[name]
  if entry then
    if entry.Spell then return "Spells" end
    if entry.Weaponskill then return "Weapon skills" end
    if entry.Ability then return "Job abilities" end
    if entry.Empty then return "Utility" end
  end
  if name:match("^Obi") then return "Element & obi" end
  if is_status_set(name) then return "Status" end
  if is_melee_set(name) then return "Melee & range" end
  if is_casting_template(name) then return "Casting" end
  return "Other"
end

local function groups_cache_key(list, plan_by)
  return table.concat({ run.state.job or "", run.state.owned_sig or "", tostring(#list),
    plan_by and "1" or "0", list[1] or "", list[#list] or "" }, "|")
end

-- Sets in plan order, split into broad groups for the window pickers.
local function set_groups(list, plan_by)
  local key = groups_cache_key(list, plan_by)
  if groups_cache.key == key and groups_cache.groups then return groups_cache.groups end
  local buckets = {}
  for _, g in ipairs(GROUP_ORDER) do buckets[g] = { label = g, indices = {} } end
  for i, name in ipairs(list) do
    pick.pace()
    local g = set_group(name, plan_by)
    buckets[g].indices[#buckets[g].indices + 1] = i
  end
  local out = {}
  for _, g in ipairs(GROUP_ORDER) do
    if #buckets[g].indices > 0 then out[#out + 1] = buckets[g] end
  end
  groups_cache.key, groups_cache.groups = key, out
  return out
end

local function group_for_index(groups, global_idx)
  for gi, g in ipairs(groups) do
    for si, idx in ipairs(g.indices) do
      if idx == global_idx then return gi, si end
    end
  end
  return 1, 1
end

local function sync_group_view(groups, list)
  if #groups == 0 then view.group = 1 return end
  view.group = math.max(1, math.min(view.group, #groups))
  local g = groups[view.group]
  local in_group = false
  for _, idx in ipairs(g.indices) do
    if idx == view.set then in_group = true break end
  end
  if not in_group then view.set = g.indices[1] or 1 end
end

local function preferred_set_index(list)
  local job, lvl = run.state.job, run.state.level or 99
  if job == "RDM" and lvl <= 30 then
    for i, s in ipairs(list) do
      if s == "Tp_Default" then return i end
    end
  end
  for i, s in ipairs(list) do
    if s == "Idle" then return i end
  end
  for i, s in ipairs(list) do
    if s == "Tp_Default" then return i end
  end
  return 1
end

local function sync_set_view(list, groups)
  local job = run.state.job
  if job ~= view.job then
    view.job = job
    groups_cache.key, groups_cache.groups = nil, nil
    view.set = preferred_set_index(list)
    if groups and #groups > 0 then
      view.group = group_for_index(groups, view.set)
    else
      view.group = 1
    end
  else
    view.set = math.max(1, math.min(view.set, math.max(1, #list)))
    if groups then sync_group_view(groups, list) end
  end
end

function M.apply_layout_scale()
  local pct = settings.get("grid_scale")
  if pct == nil then pct = 150 end
  return grid.configure(pct / 100)
end

-- Your-sets tab: centres the grid with side margin.
function M.canvas_w()
  return math.max(560, grid.SIZE + 40)
end

local function grid_click_x()
  return grid.offset_x(M.canvas_w())
end

local function page(e)
  e.page = PAGE
  return e
end

function M.tab() return view.tab end

local function item_name(id)
  local r = id and pick.item(id)
  return r and r.name or "-"
end

local LABEL = { mab = "MAB", macc = "Mag. Acc.", acc = "Acc.", att = "Atk.", racc = "Rng. Acc.", ratt = "Rng. Atk.",
  stp = "Store TP", da = "Dbl. Atk.", ta = "Tpl. Atk.", qa = "Quad. Atk.", wsd = "WS Dmg.", fc = "Fast Cast",
  dt = "DT", pdt = "PDT", mdt = "MDT", mdb = "MDB", meva = "Mag. Eva.", haste = "Haste", crit = "Crit.",
  cure = "Cure Pot.", cure2 = "Cure Pot. II", refresh = "Refresh", regen = "Regen", enmity = "Enmity",
  mbb = "MB Dmg.", mbb2 = "MB Dmg. II", mdmg = "Mag. Dmg.", move = "Move" }
local PCT = { da = true, ta = true, qa = true, wsd = true, fc = true, dt = true, pdt = true, mdt = true, haste = true,
  crit = true, cure = true, cure2 = true, move = true }
local function summary(s, def, n)
  if not s then return "" end
  local list = {}
  for k, w in pairs(def.weights) do
    local v = k:find(".", 1, true) and 0 or (s.stats[k] or 0)
    if v ~= 0 and w * v > 0 then list[#list + 1] = { k = k, v = v, score = w * v } end
  end
  table.sort(list, function(a, b) return a.score > b.score end)
  local out = {}
  for i = 1, math.min(n or 4, #list) do
    local x = list[i]
    out[#out + 1] = (LABEL[x.k] or x.k:upper()) .. (x.v > 0 and "+" or "") .. x.v .. (PCT[x.k] and "%" or "")
  end
  return table.concat(out, " ")
end

local function set_label(name)
  local def = run.set_def(name, true)
  return def and def.label or name
end

local function current(list, groups)
  sync_set_view(list, groups)
  local name = list[view.set] or list[1]
  return name, name and run.set_def(name, true)
end

local function warn_key(name, r)
  if not name or not r then return "" end
  local parts = { name, run.state.owned_sig or "", tostring(#(run.state.elsewhere or {})) }
  for slot = 0, 15 do
    local o = r.slots and r.slots[slot]
    parts[#parts + 1] = o and o.pick and tostring(o.pick.id) or ""
  end
  return table.concat(parts, "|")
end

local function warnings(name, def, r)
  local out = {}
  local p = run.H.player() or {}
  local me = run.H.me() or {}
  for _, e in ipairs(run.state.elsewhere or {}) do
    pick.pace()
    local rec = pick.item(e.id)
    for slot = 0, 15 do
      local o = r and r.slots[slot]
      if o and pick.fits(rec, slot, p.main_job or 0, me.race, run.state.level, p.sub_job) then
        local mine = o.pick and (o.pick.owned and run.rate(name, def, o.pick.owned, slot) or pick.score(o.pick.s, def)) or 0
        if run.rate(name, def, e, slot) > mine and #out < 3 then
          out[#out + 1] = ("%s is in your %s (%s)."):format(rec.name, BAG_LABEL[e.bag] or "bags", SLOT_LABEL[slot])
          break
        end
      end
    end
  end
  return table.concat(out, " ")
end

local function warnings_cached(name, def, r)
  if not name or not def or not r or r.engine then return "" end
  local key = warn_key(name, r)
  if warn_cache.key == key then return warn_cache.text end
  local text = warnings(name, def, r)
  warn_cache.key, warn_cache.text = key, text
  return text
end

local function sync_warn_inv()
  local n = #(run.state.elsewhere or {})
  if run.state.owned_sig ~= warn_inv.owned or n ~= warn_inv.elsewhere then
    warn_cache.key = nil
    warn_inv.owned, warn_inv.elsewhere = run.state.owned_sig, n
  end
end

local function held(name)
  for _, o in ipairs(run.state.owned or {}) do
    local rec = pick.item(o.id)
    if rec and rec.name == name then return true end
  end
  return false
end

local function id_of_name(name)
  local ids = run.state.names and run.state.names[name]
  return ids and ids[1]
end

local function player_grid(name, def, r)
  local hand = run.hand(run.state.job, name)
  local ids, labels, tips, hand_m = {}, {}, {}, {}
  for slot = 0, 15 do
    local o = r and r.slots[slot]
    local h = hand[pick.SLOT_NAMES[slot]]
    local title = SLOT_LABEL[slot]
    if h then
      ids[slot] = id_of_name(h.name)
      labels[slot] = h.name
      tips[slot] = { title = title, text = h.name .. (held(h.name) and "" or " (not in inventory)") }
      hand_m[slot] = true
    elseif o and o.pick and o.pick.id then
      ids[slot] = o.pick.id
      local extra = ""
      if o.share and not (r and r.engine) then
        extra = (" — %d%% of BIS"):format(math.floor(o.share * 100 + 0.5))
      end
      tips[slot] = { title = title, text = item_name(o.pick.id) .. extra }
    elseif not (sets.MAGE_JOBS[run.state.job] and not sets.MELEE_SETS[name] and not def.ws) and slot <= 2 then
      labels[slot] = "(kept)"
      tips[slot] = { title = title, text = "Your weapon — left alone for TP." }
    else
      tips[slot] = { title = title, text = "Empty" }
    end
  end
  local draw = grid.draw({ ids = ids, labels = labels, tips = tips, hand = hand_m, selected = view.slot }, M.canvas_w())
  return draw
end

local BUILD_LIST_ROWS = 10

-- Status line plus, while rebuilding, a scrollable list of every set (+ done, > building, · queued).
local function rebuild_list_label(name, plan_by)
  local e = plan_by and plan_by[name]
  if e and e.Spell then return e.Spell end
  if e and e.Weaponskill then return e.Weaponskill end
  if e and e.Ability then return e.Ability end
  return name
end

local function build_status_parts(list, plan_by)
  local n, total, active = run.build_progress()
  if active and total > 0 then
    local t = run.state.build_track
    local cur = run.state.current_build
    local queued = {}
    for _, s in ipairs(run.state.queue) do queued[s] = true end
    local rows, scroll_at = {}, 1
    for i, name in ipairs(list) do
      pick.pace()
      local mark, colour = " ", nil
      if t and t.done[name] then
        mark, colour = "+", GOOD
      elseif name == cur then
        mark, colour = ">", FAIR
        scroll_at = i
      elseif queued[name] then
        mark = "·"
      end
      rows[#rows + 1] = { mark, rebuild_list_label(name, plan_by), colour = colour }
    end
    return ("Rebuilding: %d / %d sets."):format(n, total), FAIR, rows, scroll_at
  end
  if not run.state.cands_ready then
    return run.warmup_status() or "Reading your gear and the item list…", nil, nil, nil
  end
  local cs = run.cache_status()
  if cs == "loaded" or cs == "file" then
    return "Sets loaded from save for this job; Rebuild after new gear.", nil, nil, nil
  end
  if cs == "none" and #list > 0 then
    return "No save for this job yet — press Rebuild once, then again only when gear changes.", FAIR, nil, nil
  end
  return "", nil, nil, nil
end

local function score_line(r)
  if not r then return run.warmup_status() or "Reading your gear and the item list…", nil end
  if r.engine then
    return ("Set score %.1f (Vanagear's engine)."):format(r.score or 0), GOOD
  end
  local reach = r.reach_score or 0
  if reach <= 0 then return ("Score %d"):format(math.floor(r.score + 0.5)), nil end
  local pct = r.score / reach * 100
  local colour = pct >= 90 and GOOD or (pct >= 70 and FAIR or LOW)
  return ("Score %d: %d%% of the best for level %d (%d); best in slot at %d: %d"):format(math.floor(r.score + 0.5),
    math.floor(pct + 0.5), run.state.level or 0, math.floor(reach + 0.5), run.cap(), math.floor(r.ref_score + 0.5)), colour
end

local function detail(name, def, r)
  if view.slot == nil then
    return "Click a slot in the grid to pick a piece or see how it compares to BIS."
  end
  if not r then return "" end
  local hand = run.hand(run.state.job, name)
  local h = hand[pick.SLOT_NAMES[view.slot]]
  if h then return SLOT_LABEL[view.slot] .. ": " .. h.name .. " (picked by hand)" end
  local o = r.slots[view.slot]
  if not o then return "" end
  local parts = { SLOT_LABEL[view.slot] .. ":" }
  if o.pick then parts[#parts + 1] = item_name(o.pick.id) .. " " .. summary(o.pick.s, def) end
  if o.ref then parts[#parts + 1] = "| best in slot " .. item_name(o.ref.id) .. " " .. summary(o.ref.s, def) end
  if o.worth then parts[#parts + 1] = "| worth getting " .. item_name(o.worth.id) .. " " .. summary(o.worth.s, def) end
  return table.concat(parts, " ")
end

local function player_elements(list, groups, plan_by)
  local name, def = current(list, groups)
  local r = name and run.state.built[name]
  if name and not r then run.want_first(name) end
  local score, colour = score_line(r)
  local eng = r and r.engine
  local g = groups[view.group]
  local pos_in_group = 1
  if g then
    for si, idx in ipairs(g.indices) do
      if idx == view.set then pos_in_group = si break end
    end
  end
  local list_hint = (#list == 0 and run.H.engine()) and "Preparing your set list…" or nil
  local out = {
    page({ type = "choice", id = "active", label = "Wear These Sets", items = { "Off", "On" }, at = run.active() and 2 or 1,
      tip = "On: wears these sets around your actions and between them. Off: they are only shown." }),
    page({ type = "buttons", id = "set_group", label = "Category", items = {
      #groups > 0 and g and ("%s (%d/%d)"):format(g.label, view.group, #groups) or "-" },
      tip = "Broad group: click for the scrollable list (status, melee, casting, spells, weapon skills, …)." }),
    page({ type = "buttons", id = "set", label = "Set", items = {
      g and #g.indices > 0 and ("%s (%d/%d)"):format(name and set_label(name) or "-", pos_in_group, #g.indices) or "-" },
      tip = "Sets in this category only — click for the scrollable list." }),
    page({ type = "text", id = "list_wait", text = list_hint or "", hidden = not list_hint, dim = true }),
    page({ type = "text", id = "when", text = def and ("Worn " .. (def.when or "") .. ".") or "", dim = true }),
    page({ type = "text", id = "score", text = score, colour = colour or false }),
    page({ type = "canvas", id = "gear", w = M.canvas_w(), h = grid.SIZE,
      draw = name and def and player_grid(name, def, r) or {},
      tip = "Equipment layout as in the game menu. Click a cell to pick that slot." }),
    page({ type = "text", id = "detail", text = name and def and detail(name, def, r) or "", dim = true }),
  }
  if not eng then
    out[#out + 1] = page({ type = "text", id = "warn", text = name and def and warnings_cached(name, def, r) or "",
      colour = FAIR })
  end
  local build_text, build_colour, build_rows, build_at = build_status_parts(list, plan_by)
  if build_text ~= "" then
    out[#out + 1] = page({ type = "text", id = "build", text = build_text, colour = build_colour or false,
      dim = not build_colour })
  end
  if build_rows and #build_rows > 0 then
    out[#out + 1] = page({
      type = "list", id = "build_sets", rows = build_rows,
      height = math.min(BUILD_LIST_ROWS, #build_rows), at = build_at or 1,
      columns = { { width = 20 }, {} },
      tip = "+ finished, > building now, · waiting in the queue.",
    })
  end
  out[#out + 1] = page({ type = "buttons", id = "actions", items = { "Rebuild", "Wear Now", "Close" } })
  return out
end

function M.draw()
  local done = pace_ui()
  local ok, err = pcall(function()
    M.apply_layout_scale()
    sync_warn_inv()
    local list = run.state.job and run.job_sets(run.state.job) or {}
    local plan_by = run.plan_entries()
    local groups = set_groups(list, plan_by)
    sync_set_view(list, groups)
    local title = run.state.job and ("Vanagear: %s %d"):format(run.state.job, run.state.level or 0) or "Vanagear"
    local els = {}
    for _, e in ipairs(player_elements(list, groups, plan_by)) do els[#els + 1] = e end
    ui.window(M.WIN, {
      title = title, width = M.canvas_w() + 32,
      help = "Your sets built from what you carry. Grid scale is on this mod's Extras page. Trust gear: /vt or /vanatrust.",
      elements = els,
    })
  end)
  done()
  if not ok then error(err, 0) end
end

local function alternatives(name, def, slot)
  local r = run.state.built[name]
  local o = r and r.slots[slot]
  local p = run.H.player() or {}
  local me = run.H.me() or {}
  local seen, cands = {}, {}
  for _, e in ipairs(run.state.owned or {}) do
    pick.pace()
    local rec = pick.item(e.id)
    if pick.fits(rec, slot, p.main_job or 0, me.race, run.state.level, p.sub_job) and not seen[e.key] then
      seen[e.key] = true
      local s = pick.stats_of(e.id, e.augments)
      local sh = o and o.ref and (pick.share(s, o.ref.s, def)) or 0
      cands[#cands + 1] = { name = rec.name, augments = e.augments, share = sh, score = run.rate(name, def, e, slot),
        engine = r and r.engine }
    end
  end
  table.sort(cands, function(a, b)
    if a.share ~= b.share then return a.share > b.share end
    return a.score > b.score
  end)
  return cands
end

local function choose_slot(slot, list, groups)
  local name, def = current(list, groups)
  if not name then return end
  local done = pace_ui()
  local ok, cands = pcall(alternatives, name, def, slot)
  done()
  if not ok then error(cands, 0) end
  local items = { "Automatic" }
  for _, c in ipairs(cands) do
    items[#items + 1] = c.engine and ("%s (%.1f)"):format(c.name, c.score)
      or ("%s (%d%%)"):format(c.name, math.floor(c.share * 100 + 0.5))
  end
  ui.menu(items, function(i)
    if not i then return end
    local hand = run.hand(run.state.job, name)
    if i == 1 then
      hand[pick.SLOT_NAMES[slot]] = nil
    else
      local c = cands[i - 1]
      hand[pick.SLOT_NAMES[slot]] = { name = c.name, augments = c.augments }
    end
    run.bump_wear()
    M.draw()
  end)
end

function M.toggle()
  if ui.is_open(M.WIN) then M.reset_poll(); ui.close(M.WIN) return end
  view.tab = 1
  M.draw()
  ui.open(M.WIN)
  timer.after(0, function()
    if not run.state.owned_sig then run.refresh_bags() end
    M.redraw()
  end)
end

function M.redraw()
  if not ui.is_open(M.WIN) or redraw_queued then return end
  redraw_queued = true
  timer.after(0, function()
    redraw_queued = false
    if not ui.is_open(M.WIN) then return end
    M.draw()
  end)
end

function M.reset_poll()
  poll_last_stamp, poll_last_draw = nil, 0
end

-- What the //vg status area would change on; skip redundant full redraws between worker ticks.
function M.poll_stamp()
  local st = run.state
  if not st.ready or not st.cands_ready then
    return ("w:%s:%s:%s:%s:%s:%s"):format(tostring(st.ready), tostring(st.range), tostring(st.next_id),
      tostring(st.cands_slot), tostring(st.cands_phase), tostring(st.owned_sig))
  end
  local t = st.build_track
  if t and t.active then
    local n = 0
    for _ in pairs(t.done) do n = n + 1 end
    return ("b:%d:%d:%s"):format(n, t.total, st.current_build or "")
  end
  if #st.queue > 0 or st.queue_fill or st.build_all then
    return ("q:%d:%s:%s"):format(#st.queue, tostring(st.current_build), tostring(st.plan_refresh))
  end
  if st.plan_refresh then return ("p:%s"):format(st.plan_refresh) end
  return nil
end

function M.poll_interval()
  local st = run.state
  if not st.ready or not st.cands_ready then return POLL_WARMUP end
  local t = st.build_track
  if t and t.active then return POLL_REBUILD end
  return POLL_OTHER
end

function M.needs_poll()
  local st = run.state
  if not st.ready or not st.cands_ready then return true end
  local t = st.build_track
  if t and t.active then return true end
  if #st.queue > 0 or st.queue_fill or st.build_all then return true end
  if st.plan_refresh then return true end
  return false
end

function M.poll_tick()
  if not M.needs_poll() then
    M.reset_poll()
    return
  end
  local now = clock()
  if now - poll_last_draw < M.poll_interval() then return end
  local stamp = M.poll_stamp()
  if stamp == poll_last_stamp then return end
  poll_last_stamp, poll_last_draw = stamp, now
  M.redraw()
end

function M.install()
  ui.on(M.WIN, function(_, e)
    local function ctx()
      local list = run.state.job and run.job_sets(run.state.job) or {}
      local plan_by = run.plan_entries()
      return list, set_groups(list, plan_by), plan_by
    end
    local redraw = function() M.redraw() end
    if e.kind == "set" and e.id == "tabs" then
      view.tab = e.index
      redraw()
    elseif e.kind == "set" and e.id == "active" then
      run.set_active(e.index == 2)
      redraw()
    elseif e.kind == "press" and e.id == "set_group" then
      local list, groups = ctx()
      if #groups == 0 then return end
      local labels = {}
      for i, gr in ipairs(groups) do labels[i] = ("%s (%d)"):format(gr.label, #gr.indices) end
      ui.menu(labels, function(i)
        if not i then return end
        view.group = i
        sync_group_view(groups, list)
        view.slot = nil
        redraw()
      end)
    elseif e.kind == "press" and e.id == "set" then
      local list, groups, plan_by = ctx()
      local g = groups[view.group]
      if not g or #g.indices == 0 then return end
      local done = pace_ui()
      local labels, indices = {}, {}
      local ok, err = pcall(function()
        for si, global_idx in ipairs(g.indices) do
          pick.pace()
          local n = list[global_idx]
          local ent = plan_by and plan_by[n]
          labels[si] = (ent and ent.Spell) or (ent and ent.Weaponskill) or (ent and ent.Ability) or set_label(n)
          indices[si] = global_idx
        end
      end)
      done()
      if not ok then error(err, 0) end
      ui.menu(labels, function(i)
        if not i then return end
        view.set, view.slot = indices[i], nil
        redraw()
      end)
    elseif e.kind == "click" and e.id == "gear" and e.button == "left" then
      local slot = grid.hit(e.x - grid_click_x(), e.y)
      if slot then
        view.slot = slot
        redraw()
        local list, groups = ctx()
        choose_slot(slot, list, groups)
      end
    elseif e.kind == "press" and e.id == "actions" then
      if e.index == 1 then
        run.rebuild()
        warn_cache.key = nil
        redraw()
      elseif e.index == 2 then
        local list, groups = ctx()
        local name = current(list, groups)
        if name then run.wear_set(name) end
      else
        ui.close(M.WIN)
      end
    end
  end)
end

return M