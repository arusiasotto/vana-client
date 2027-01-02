-- Trust window (/vanatrust, /vt): Lineups (+ server AI orders), Trusts (server status + gear grid + actions), Gambits (0.4.0 editor).

local trusts = require("src.trusts")
local lineups = require("src.lineups")
local control = require("src.control")
local grid = require("src.equip_grid")

local M = {}
M.WIN = "vc-vanatrust"
local TAB_LINEUP, TAB_TRUSTS, TAB_GAMBITS, TAB_GEAR = 1, 2, 3, 4
local view = {
  tab = TAB_LINEUP,
  trust = 1,
  set = 1,
  slot = nil,
  uses_top = 0,
  gambits_top = 0,
  editor_key = nil,
  draft = nil,
  lineup_at = 1,
  lineup_name = "",
  lineup_slots = { "", "", "", "", "" },
  more_orders = false,
}

local function summon_n()
  return lineups.max_slots()
end

local function sync_lineup_slots()
  local n = summon_n()
  for i = #view.lineup_slots + 1, n do view.lineup_slots[i] = "" end
  for i = n + 1, #view.lineup_slots do view.lineup_slots[i] = nil end
end

local function page(e, tab)
  e.page = tab
  return e
end

-- One button showing the current pick; click opens ui.menu (no dropdown/choice arrow glyphs).
local function picker_button(id, label, text, tip, tab)
  return page({
    type = "buttons", id = id, label = label, items = { text or "-" },
    tip = tip or "Click to open the list.",
  }, tab)
end

local function say_line(text) chat.add("Trust: " .. text) end

local GOOD, FAIR = { 240, 170, 60, 255 }, { 230, 220, 110, 255 }
local OFF = { 150, 150, 150, 255 }
local MUTED = { 140, 140, 140, 255 }
local INK = { 220, 220, 220, 255 }

local ROW_H = 18
local USES_HEAD = 22
local USES_H = 220
local GRID_GAP = 14
local CAT_ROW_H = 18
local GAMBIT_ROW_H = 22
local GAMBIT_H = 180
local use_hits = {}
local cat_hits = {}
local gambit_hits = {}
local LINEUP_ROW = 18
local lineup_slot_hits = {}
local POLL_INTERVAL = 0.5
local poll_last_stamp, poll_last_draw = nil, 0
local drawn_info_version = nil
local redraw_queued = false

function M.window_width()
  return 500
end

local function panel_w()
  return M.window_width() - 48
end

local function uses_x0()
  return grid.SIZE + GRID_GAP
end

local function current()
  local list = trusts.called()
  if #list == 0 then return nil, list end
  view.trust = math.max(1, math.min(view.trust, #list))
  return list[view.trust], list
end

local function combined_sets(t)
  if not t then return {} end
  local out, seen = {}, {}
  if trusts.builder_active() then
    for _, p in ipairs(trusts.plan_of(t)) do
      seen[trusts.key(p.name)] = true
      out[#out + 1] = {
        is_plan = true,
        name = p.name,
        key = p.key,
        when = p.when,
        mode = p.mode,
      }
    end
  end
  for _, s in ipairs(trusts.saved_sets(t)) do
    if not seen[trusts.key(s.name)] then
      out[#out + 1] = s
    end
  end
  return out
end

local function current_set(t)
  if not t then return nil, {} end
  local sets = combined_sets(t)
  if #sets == 0 then
    view.set = 1
    return nil, sets
  end
  view.set = math.max(1, math.min(view.set, #sets))
  return sets[view.set], sets
end

local function uses_visible_rows()
  return math.max(1, math.floor((math.max(grid.SIZE, USES_H) - USES_HEAD - 4) / ROW_H))
end

local function gambits_visible_rows()
  return math.max(1, math.floor((GAMBIT_H - 4) / GAMBIT_ROW_H))
end

local function rule_identity(rule)
  return rule.key .. (rule.copy and ":copy" or ":base")
end

local function copy_rule(rule)
  local d = {}
  for k, v in pairs(rule) do d[k] = v end
  return d
end

local function slot_tip_and_label(id, slot)
  local sname = trusts.SLOT_LABELS[slot] or ("Slot " .. slot)
  if not id or id <= 0 then
    return nil, { title = sname, text = "(empty)" }
  end
  local it = trusts.resolve_item(id)
  if it and it.name and it.name ~= "" then
    local desc = it.description and it.description ~= "" and it.description or ("ID " .. id)
    return it.name, { title = string.format("%s: %s", sname, it.name), text = desc }
  end
  return "#" .. id, { title = string.format("%s: #%d", sname, id), text = "Item ID " .. id }
end

local function slot_detail_text(t, set_entry)
  local status = t and trusts.server_status(t)
  local done, total = 0, 0
  if t then done, total = trusts.build_progress(t) end
  if not t then return "" end
  if view.slot ~= nil and set_entry then
    local sname = trusts.SLOT_LABELS[view.slot] or ("Slot " .. view.slot)
    if set_entry.is_plan then
      local sname_key = trusts.slot_name(view.slot)
      local final = trusts.final_of_set(t, set_entry.key)
      local picked = trusts.own_pick(t, set_entry.name, sname_key)
      local name = final[view.slot]
      if picked == "remove" then
        return string.format("%s (%s): forced empty (manual override)", set_entry.name, sname)
      elseif picked then
        return string.format("%s (%s): %s (manual override)", set_entry.name, sname, picked)
      elseif name and name ~= "" then
        return string.format("%s (%s): %s (built for %s)", set_entry.name, sname, name, set_entry.when or set_entry.name)
      end
      return string.format("%s (%s): (empty)", set_entry.name, sname)
    end
    local id = set_entry.ids[view.slot]
    if not id then
      return string.format("%s (%s): (empty)", set_entry.name, sname)
    end
    local it = trusts.resolve_item(id)
    if it and it.name and it.name ~= "" then
      local desc = (it.description or ""):gsub("\n", " | ")
      return string.format("%s (%s): %s%s", set_entry.name, sname, it.name, desc ~= "" and (" — " .. desc) or "")
    end
    return string.format("%s (%s): item #%d", set_entry.name, sname, id)
  end
  if set_entry and set_entry.is_plan then
    return string.format("Built %d/%d sets (%s: worn for %s). Click a slot to override (*).",
      done, total, set_entry.name, set_entry.when or set_entry.name)
  end
  if set_entry then
    if status and status.gear and status.gear ~= "" then
      return string.format("Server gear: %s. Grid shows cached manual '%s' set.", status.gear, set_entry.name)
    end
    return string.format("Grid shows cached manual '%s' set.", set_entry.name)
  end
  if trusts.builder_active() then
    return total > 0 and string.format("Building %d/%d sets from your bags...", done, total)
      or "Auto gear is off: scanning bags to build nuanced sets..."
  end
  if status and status.gear and status.gear ~= "" then
    return string.format("Server gear: %s. Turn Auto gear off to build nuanced sets locally.", status.gear)
  end
  return "Turn Auto gear off to build nuanced sets locally, or click a grid slot to set gear manually."
end

local function draw_trust_body(t, set_entry)
  local w = panel_w()
  local x0 = uses_x0()
  local uw = w - x0
  local out = {}
  use_hits = {}
  if not t then
    out[#out + 1] = { type = "text", x = 4, y = 8, text = "No summoned Trusts in this party.", size = 1, colour = MUTED }
    return out, 0, 0
  end

  local ids, labels, tips, hand = {}, {}, {}, {}
  if set_entry and set_entry.is_plan then
    trusts.want_set_visible(t, set_entry)
    local final = trusts.final_of_set(t, set_entry.key)
    for s = 0, 15 do
      local sname_key = trusts.slot_name(s)
      local picked = trusts.own_pick(t, set_entry.name, sname_key)
      if picked then hand[s] = true end
      local item_name = final[s]
      if item_name and item_name ~= "" then
        labels[s] = item_name
        local item_ids = trusts.item_ids(item_name)
        if item_ids and item_ids[1] then
          ids[s] = item_ids[1]
          local _, tip = slot_tip_and_label(item_ids[1], s)
          tips[s] = tip
        else
          tips[s] = { title = (trusts.SLOT_LABELS[s] or ("Slot " .. s)) .. ": " .. item_name,
            text = picked and "Manual override" or "Built piece" }
        end
      else
        tips[s] = { title = trusts.SLOT_LABELS[s] or ("Slot " .. s),
          text = picked == "remove" and "Forced empty" or "(empty)" }
      end
    end
  elseif set_entry then
    for s = 0, 15 do
      local id = set_entry.ids[s]
      if id then
        ids[s] = id
        local lbl, tip = slot_tip_and_label(id, s)
        labels[s], tips[s] = lbl, tip
      else
        tips[s] = { title = trusts.SLOT_LABELS[s] or ("Slot " .. s), text = "(empty)" }
      end
    end
  end
  local grid_cmds = grid.draw({ ids = ids, labels = labels, tips = tips, hand = hand, selected = view.slot }, grid.SIZE)
  for _, c in ipairs(grid_cmds) do out[#out + 1] = c end

  local i = trusts.info_of(t)
  local uses = trusts.uses_of(t)
  local vis = uses_visible_rows()
  local max_top = math.max(0, #uses - vis)
  view.uses_top = math.max(0, math.min(view.uses_top or 0, max_top))

  out[#out + 1] = { type = "text", x = x0, y = 2,
    text = trusts.save_pending(t) and "Waiting for server save..."
      or (#uses > vis and string.format("Actions (%d-%d/%d) — click to toggle",
        view.uses_top + 1, math.min(#uses, view.uses_top + vis), #uses)
        or "Actions — click to toggle (!trustuse)"),
    size = 1, colour = trusts.save_pending(t) and FAIR or MUTED }

  if not i or not i.uses_ready then
    out[#out + 1] = { type = "text", x = x0, y = USES_HEAD,
      text = "Asking server what " .. (t.name or "Trust") .. " uses...", size = 1, colour = MUTED }
    return out, 0, 0
  end
  if #uses == 0 then
    out[#out + 1] = { type = "text", x = x0, y = USES_HEAD, text = "Uses only its weapon.", size = 1, colour = MUTED }
    return out, 0, 0
  end

  for row = 1, vis do
    local idx = view.uses_top + row
    local u = uses[idx]
    if not u then break end
    local y = USES_HEAD + (row - 1) * ROW_H
    local ink = u.off and OFF or INK
    local label = trusts.pretty(u.name)
    local kind = u.kind and u.kind ~= "" and (" (" .. u.kind .. ")") or ""
    local tip = (u.off and "Off — click to turn on." or "On — click to turn off.") .. kind
    out[#out + 1] = { type = "tip", x = x0, y = y, w = uw, h = ROW_H - 2, title = label, text = tip }
    out[#out + 1] = { type = "text", x = x0 + 2, y = y + 2, text = label, size = 1, colour = ink }
    out[#out + 1] = { type = "text", x = x0 + uw - 4, y = y + 2, align = "right",
      text = u.off and "off" or (u.kind or "on"), size = 1, colour = u.off and OFF or MUTED }
    use_hits[#use_hits + 1] = { index = idx, x = x0, y = y, w = uw, h = ROW_H - 2 }
  end
  return out, #uses, vis
end

local function draw_categories(t)
  local w = panel_w()
  local cols = 4
  local col_w = math.floor(w / cols)
  local out = {}
  cat_hits = {}
  if not t or not trusts.is_versioned() or not trusts.info_of(t) then return out, 0 end
  for idx, cat in ipairs(trusts.CATEGORIES) do
    local r = math.floor((idx - 1) / cols)
    local c = (idx - 1) % cols
    local x, y = c * col_w, r * CAT_ROW_H
    local off = trusts.category_off(t, cat)
    out[#out + 1] = { type = "rect", x = x + 1, y = y + 1, w = col_w - 4, h = CAT_ROW_H - 3, line = 1,
      colour = off and OFF or GOOD }
    out[#out + 1] = { type = "text", x = x + 6, y = y + 3, text = (off and "[-] " or "[+] ") .. cat,
      size = 1, colour = off and OFF or INK }
    out[#out + 1] = { type = "tip", x = x + 1, y = y + 1, w = col_w - 4, h = CAT_ROW_H - 3,
      title = "Category: " .. cat, text = off and "Off — click to enable category." or "On — click to disable whole category." }
    cat_hits[#cat_hits + 1] = { category = cat, x = x, y = y, w = col_w, h = CAT_ROW_H }
  end
  local rows = math.ceil(#trusts.CATEGORIES / cols)
  return out, rows * CAT_ROW_H
end

local function describe(t)
  local i = trusts.info_of(t)
  local st = trusts.server_status(t)
  if st then
    local uses_n = i and i.uses_ready and (#trusts.uses_of(t) .. " actions") or "querying actions..."
    return string.format("%s: Trust Lv %s (Owner Lv %s) | %s | %s gear | %s: %s (%s)",
      t.name or "?", st.level, st.owner_level, st.roles ~= "" and st.roles or "-",
      st.gear ~= "" and st.gear or "-", st.order ~= "" and st.order or "-",
      st.decision ~= "" and st.decision or "-", uses_n), nil
  end
  if not i then
    return "The server has not answered for this trust (it answers only for your own trusts).", FAIR
  end
  local n = #trusts.uses_of(t)
  local sub = t.sub ~= "" and t.sub or "no support job"
  if not i.uses_ready then
    return string.format("%s: %s%d / %s — waiting for !trustuse info.",
      i.name ~= "" and i.name or t.name, t.job, t.level, sub), FAIR
  end
  return string.format("%s: %s%d / %s, %d actions.", i.name ~= "" and i.name or t.name, t.job, t.level, sub, n), nil
end

local function hit_list(hits, x, y)
  for _, h in ipairs(hits) do
    if x >= h.x and x < h.x + h.w and y >= h.y and y < h.y + h.h then return h end
  end
end

local function lineup_canvas_w()
  return math.max(320, panel_w())
end

local function hit_lineup_row(y)
  for i, h in ipairs(lineup_slot_hits) do
    if y >= h.y and y < h.y + h.h then return i end
  end
end

local function add_lead_mark(out, bx, by, on)
  out[#out + 1] = { type = "rect", x = bx, y = by + 1, w = 10, h = 10, line = 1, colour = MUTED }
  if not on then return end
  local cx, cy = bx + 5, by + 6
  out[#out + 1] = { type = "tri", x1 = cx - 4, y1 = cy, x2 = cx - 4, y2 = cy - 5, x3 = cx, y3 = cy - 1,
    colour = GOOD }
  out[#out + 1] = { type = "tri", x1 = cx - 4, y1 = cy, x2 = cx, y2 = cy - 1, x3 = cx + 5, y3 = cy + 4,
    colour = GOOD }
end

local function lineup_slots_draw()
  sync_lineup_slots()
  local lead = lineups.get_lead(view.lineup_name)
  local nsum = summon_n()
  local w = lineup_canvas_w()
  local lead_x = w - 28
  local out = {}
  out[#out + 1] = { type = "text", x = 4, y = 2, text = "Slot", size = 1, colour = MUTED }
  out[#out + 1] = { type = "text", x = 40, y = 2, text = "Trust spell", size = 1, colour = MUTED }
  out[#out + 1] = { type = "text", x = lead_x + 12, y = 2, text = "Lead", size = 1, align = "right",
    colour = MUTED }
  lineup_slot_hits = {}
  for i = 1, nsum do
    local y = LINEUP_ROW * i + 2
    local n = view.lineup_slots[i]
    local spell = (n and n ~= "" and n or nil)
    out[#out + 1] = { type = "text", x = 4, y = y, text = tostring(i), size = 1, colour = INK }
    out[#out + 1] = { type = "text", x = 40, y = y, text = spell or "(empty)", size = 1,
      colour = spell and INK or MUTED }
    if spell then
      add_lead_mark(out, lead_x + 4, y, lead and lineups.same_spell(lead, spell))
    end
    lineup_slot_hits[i] = { x = 0, y = LINEUP_ROW * i, w = w, h = LINEUP_ROW }
  end
  return out
end

local function set_lineup_lead(row, redraw)
  local trust = view.lineup_slots[row]
  if not trust or trust == "" then return end
  local name = view.lineup_name
  if name == "" then
    say_line("name the lineup before picking a leader")
    return
  end
  local cur = lineups.get_lead(name)
  if cur and lineups.same_spell(cur, trust) then
    lineups.set_lead(name, nil)
    say_line("leader cleared")
  else
    lineups.set_lead(name, trust)
    local who = lineups.lead_server_name(trust)
    if who then control.trustlead({ who }) end
    say_line((who or trust) .. " is trust leader (!trustlead)")
  end
  redraw()
end

local function lineup_index(names, name)
  local low = (name or ""):lower()
  for i, n in ipairs(names) do
    if n:lower() == low then return i end
  end
  return nil
end

local function load_lineup_at(index, names)
  if #names == 0 then
    view.lineup_at = 1
    view.lineup_name, view.lineup_slots = "", { "", "", "", "", "" }
    return
  end
  index = math.max(1, math.min(index, #names))
  view.lineup_at = index
  view.lineup_name = names[index]
  sync_lineup_slots()
  local saved = lineups.trim(lineups.get_lineup(names[index]) or {})
  for i = 1, summon_n() do view.lineup_slots[i] = saved[i] or "" end
end

local function pick_lineup_slot(row, redraw)
  local names = lineups.known_names()
  local items = { "(empty)" }
  for _, n in ipairs(names) do items[#items + 1] = n end
  ui.menu(items, function(i)
    if not i then return end
    local old = view.lineup_slots[row]
    view.lineup_slots[row] = i == 1 and "" or items[i]
    local lname = view.lineup_name
    if lname ~= "" and old and old ~= "" and lineups.get_lead(lname) and lineups.same_spell(lineups.get_lead(lname), old) then
      local neu = view.lineup_slots[row]
      lineups.set_lead(lname, neu ~= "" and neu or nil)
    end
    redraw()
  end)
end

local function pick_lineup_slot_menu(redraw)
  local labels = {}
  for i = 1, summon_n() do labels[i] = ("Slot %d"):format(i) end
  ui.menu(labels, function(i)
    if i then pick_lineup_slot(i, redraw) end
  end)
end

local function lineup_name_text()
  if ui.is_open(M.WIN) then
    local ok, v = pcall(ui.get, M.WIN, "l_name")
    if ok and v and v.text ~= nil then return v.text end
  end
  return view.lineup_name
end

local ORDER_EXPLAIN = {
  follow = "Your Trusts follow you. They attack after you land your first hit.",
  assist = "Your Trusts follow you. They attack as soon as you start a fight.",
  defend = "Your Trusts follow you. They fight anything that attacks the one they protect.",
  camp = "Your Trusts stay where they are. They fight anything that attacks the one they protect.",
  hunt = "Your Trusts look for enemies and start fights on their own.",
  hold = "Your Trusts stop fighting and stay where they are.",
  retreat = "Your Trusts stop fighting and follow you.",
}
local PULL_EXPLAIN = {
  low = "Easy Prey up to a normal Even Match.",
  farm = "The same as Easy, and Too Weak enemies as well.",
  high = "A strong Even Match and anything tougher.",
  nm = "Only enemies that are impossible to gauge.",
}
local LEADS_ORDER = { defend = true, camp = true, hunt = true }

local function index_of(list, val)
  for i, v in ipairs(list) do if v == val then return i end end
  return nil
end

local function roster_map(list)
  local map = {}
  for _, u in ipairs(list) do
    local st = trusts.server_status(u)
    if st then map[u.id] = { name = u.name, spell = st.spell } end
  end
  return map
end

local function lineup_elements(list)
  local saved = lineups.lineup_names()
  local pick_items = #saved > 0 and saved or { "(none saved yet)" }
  view.lineup_at = math.max(1, math.min(view.lineup_at, #pick_items))
  local busy = lineups.busy()
  local nsum = summon_n()
  sync_lineup_slots()
  local name_text = lineup_name_text()

  local cur_order = trusts.orders.current("order")
  local cur_pull = trusts.orders.current("pull")
  local cur_protect = trusts.orders.current("protect")
  local cur_gear = trusts.orders.current("gear")
  local cur_team = trusts.orders.current("team")
  local cur_why = trusts.orders.current("why")

  local els = {
    page({ type = "text", id = "l_info",
      text = string.format(
        "Summon slots: %d. Learned trust spells: %d (game.spells, ids 896-1023).",
        nsum, lineups.known_count()) }, TAB_LINEUP),
    picker_button("l_pick", "Saved lineup", pick_items[view.lineup_at], "Saved lineups — click to pick one.", TAB_LINEUP),
    page({ type = "input", id = "l_name", label = "Lineup name", text = name_text, max = 24 }, TAB_LINEUP),
    page({ type = "canvas", id = "l_slots", w = lineup_canvas_w(), h = LINEUP_ROW * (nsum + 1) + 4,
      draw = lineup_slots_draw() }, TAB_LINEUP),
    page({ type = "text", id = "l_hint", text = busy and "Calling trusts..." or "Call runs /ma for each trust not already in the party.",
      dim = not busy, colour = busy and FAIR or false }, TAB_LINEUP),
    page({ type = "buttons", id = "l_actions",
      items = { "Call lineup", "Save", "From party", "Set trust", "Delete" } }, TAB_LINEUP),
    page({ type = "buttons", id = "l_order_1", label = "Fight",
      items = { "Follow", "Assist", "Defend", "Hunt" },
      marked = index_of({ "follow", "assist", "defend", "hunt" }, cur_order),
      tip = "Sends !trustorder follow|assist|defend|hunt." }, TAB_LINEUP),
    page({ type = "buttons", id = "l_order_2", label = "Stop",
      items = { "Camp", "Hold", "Retreat" },
      marked = index_of({ "camp", "hold", "retreat" }, cur_order),
      tip = "Sends !trustorder camp|hold|retreat." }, TAB_LINEUP),
    page({ type = "text", id = "l_order_desc",
      text = ORDER_EXPLAIN[cur_order] or "Pick what your Trusts should do.", dim = true }, TAB_LINEUP),
  }

  local notice = trusts.orders.notice()
  if notice then
    els[#els + 1] = page({ type = "text", id = "l_notice", text = notice, colour = FAIR }, TAB_LINEUP)
  end

  if cur_order == "hunt" or cur_order == nil then
    els[#els + 1] = page({ type = "buttons", id = "l_pull", label = "What to hunt",
      items = { "Easy", "Farm", "Tough", "NM" },
      marked = index_of({ "low", "farm", "high", "nm" }, cur_pull) }, TAB_LINEUP)
    if cur_pull and PULL_EXPLAIN[cur_pull] then
      els[#els + 1] = page({ type = "text", id = "l_pull_desc", text = PULL_EXPLAIN[cur_pull], dim = true }, TAB_LINEUP)
    end
  end
  if cur_order == "defend" or cur_order == "camp" or cur_order == nil then
    local def_items = control.defend_button_items()
    local def_mark = (cur_protect == "me") and 1 or nil
    if type(cur_protect) == "number" then
      for idx, m in ipairs(game.party and game.party() or {}) do
        if m.id == cur_protect and m.slot and m.slot >= 2 and m.slot <= 4 then def_mark = m.slot end
      end
    end
    els[#els + 1] = page({ type = "buttons", id = "l_defend", label = "Who to protect",
      items = def_items, marked = def_mark }, TAB_LINEUP)
  end

  els[#els + 1] = page({ type = "buttons", id = "l_gear_auto", label = "Server auto gear",
    items = { "On", "Off" },
    marked = cur_gear == true and 1 or (cur_gear == false and 2 or nil),
    tip = "The server dresses each Trust from gear you carry and are not wearing." }, TAB_LINEUP)

  els[#els + 1] = page({ type = "buttons", id = "l_more_btn", label = "Options",
    items = { view.more_orders and "Fewer options" or "More options" } }, TAB_LINEUP)

  if view.more_orders then
    trusts.orders.question("team", "!trustcoord")
    els[#els + 1] = page({ type = "buttons", id = "l_coord", label = "Skillchain team",
      items = { "On", "Off" },
      marked = cur_team == true and 1 or (cur_team == false and 2 or nil),
      tip = "Trusts time weapon skills and magic bursts together (!trustcoord)." }, TAB_LINEUP)
    els[#els + 1] = page({ type = "buttons", id = "l_diag", label = "Diagnostics",
      items = { "On", "Off", "Print status" },
      marked = cur_why == true and 1 or (cur_why == false and 2 or nil),
      tip = "Says beside each Trust what it is doing or waiting for (!truststatus)." }, TAB_LINEUP)
    els[#els + 1] = page({ type = "buttons", id = "l_engage", label = "Engage", items = { "On", "Off", "Ask" } }, TAB_LINEUP)
    els[#els + 1] = page({ type = "buttons", id = "l_lead", label = "Leader",
      items = { "First called", "Back to normal" } }, TAB_LINEUP)
  end

  return els
end

local function draw_gambit_list(t)
  local w = panel_w()
  local out = {}
  gambit_hits = {}
  if not t then
    out[#out + 1] = { type = "text", x = 4, y = 8, text = "No summoned Trusts in this party.", size = 1, colour = MUTED }
    return out, 0, 0
  end
  if not trusts.gambit_supported() then
    out[#out + 1] = { type = "text", x = 4, y = 8,
      text = "Waiting for server roster with gambit1 support...", size = 1, colour = MUTED }
    return out, 0, 0
  end
  if trusts.gambit_pending(t) then
    out[#out + 1] = { type = "text", x = 4, y = 8,
      text = "Waiting for server gambit rules...", size = 1, colour = FAIR }
    return out, 0, 0
  end
  local rules = trusts.gambits_of(t)
  if #rules == 0 then
    out[#out + 1] = { type = "text", x = 4, y = 8,
      text = trusts.gambits_loaded(t) and "No editable gambit templates for this Trust."
        or "Press Refresh rules to load editable gambits for this Trust.",
      size = 1, colour = MUTED }
    return out, 0, 0
  end
  local vis = gambits_visible_rows()
  local max_top = math.max(0, #rules - vis)
  view.gambits_top = math.max(0, math.min(view.gambits_top or 0, max_top))
  for row = 1, vis do
    local idx = view.gambits_top + row
    local rule = rules[idx]
    if not rule then break end
    local y = (row - 1) * GAMBIT_ROW_H + 2
    local ident = rule_identity(rule)
    local sel = (view.editor_key == ident)
    local _, cond = trusts.condition_meta(rule.condition)
    local tgt = trusts.TARGETS[rule.target] or "?"
    local title = string.format("%s %s%s", rule.enabled and "[On]" or "[Off]",
      rule.action:gsub("_", " "), rule.copy and " (copy)" or "")
    local meta = string.format("P%d | %s | %s %d", rule.priority, tgt, cond[2], rule.argument)
    if sel then
      out[#out + 1] = { type = "rect", x = 0, y = y, w = w, h = GAMBIT_ROW_H - 2, line = 1, colour = GOOD }
    end
    out[#out + 1] = { type = "text", x = 4, y = y + 3, text = title, size = 1,
      colour = rule.enabled and INK or OFF }
    out[#out + 1] = { type = "text", x = w - 4, y = y + 3, align = "right", text = meta, size = 1, colour = MUTED }
    out[#out + 1] = { type = "tip", x = 0, y = y, w = w, h = GAMBIT_ROW_H - 2, title = title, text = meta }
    gambit_hits[#gambit_hits + 1] = { rule = rule, x = 0, y = y, w = w, h = GAMBIT_ROW_H - 2 }
  end
  return out, #rules, vis
end

local function sync_draft(t)
  if not t or not view.editor_key then
    view.draft = nil
    return nil
  end
  local base = trusts.gambit_rule(t, view.editor_key)
  if not base then
    view.editor_key, view.draft = nil, nil
    return nil
  end
  if not view.draft or rule_identity(view.draft) ~= view.editor_key then
    view.draft = copy_rule(base)
  end
  return view.draft
end

local function append_gambit_elements(els, t, names, list)
  els[#els + 1] = picker_button("g_trust", "Trust", names[view.trust] or (#names == 0 and "-" or names[1]),
    "Trusts in your party — click to switch.", TAB_GAMBITS)
  if trusts.list_supported() and t then
    trusts.lists.append_elements(els, t.id, roster_map(list), TAB_GAMBITS)
    return
  end
  els[#els + 1] = page({ type = "buttons", id = "g_actions", label = "Gambits",
    items = { "Refresh rules", "Reset gambits" },
    tip = "Query or reset editable server gambit templates (!trustgambit)." }, TAB_GAMBITS)
  local gerr = t and trusts.gambit_error(t)
  local rules = t and trusts.gambits_of(t) or {}
  local status_txt = gerr or (t and trusts.gambit_pending(t) and "Waiting for server response...")
    or (#rules > 0 and (#rules .. " rule" .. (#rules == 1 and "" or "s") .. " loaded. Click one below to edit.")
      or (t and trusts.gambits_loaded(t) and "This Trust has no spell or ability rules (weapon skills are in Trusts)."
        or "Select a Trust and press Refresh rules."))
  els[#els + 1] = page({ type = "text", id = "g_status", text = status_txt,
    colour = gerr and FAIR or false }, TAB_GAMBITS)
  local gdraw, total_rules, vis_rules = draw_gambit_list(t)
  els[#els + 1] = page({ type = "canvas", id = "g_list", w = panel_w(), h = GAMBIT_H,
    draw = gdraw, tip = "Click a gambit rule to edit it." }, TAB_GAMBITS)
  if total_rules > vis_rules then
    els[#els + 1] = page({ type = "buttons", id = "g_scroll", label = "Rules", items = { "Up", "Down" } }, TAB_GAMBITS)
  end
  local d = sync_draft(t)
  if d then
    local _, cond = trusts.condition_meta(d.condition)
    local tgt = trusts.TARGETS[d.target] or "?"
    local cond_desc = d.when or (tgt .. " | " .. cond[2] .. " " .. d.argument)
    els[#els + 1] = page({ type = "text", id = "g_edit_info",
      text = string.format("Edit %s%s — Priority %d | %s | %s",
        d.action:gsub("_", " "), d.copy and " (copy)" or "", d.priority, cond_desc,
        d.enabled and "On" or "Off"),
      colour = GOOD }, TAB_GAMBITS)
    if d.editable == false then
      els[#els + 1] = page({ type = "text", id = "g_fixed",
        text = "Its conditions and target are fixed. Switch it on or off, or change its priority.", dim = true }, TAB_GAMBITS)
      els[#els + 1] = page({ type = "buttons", id = "g_cond", label = "Rule",
        items = { d.enabled and "Enabled: On" or "Enabled: Off" } }, TAB_GAMBITS)
    else
      local ctrl_items = { "Cond: " .. cond[2], d.enabled and "Enabled: On" or "Enabled: Off" }
      if d.original_target == 1 then ctrl_items[#ctrl_items + 1] = "Target: " .. tgt end
      els[#els + 1] = page({ type = "buttons", id = "g_cond", label = "Rule", items = ctrl_items }, TAB_GAMBITS)
      if cond[3] > 0 then
        local step = cond[4]
        els[#els + 1] = page({ type = "buttons", id = "g_arg", label = "Value (" .. d.argument .. ")",
          items = { "-" .. step, "+" .. step, "-1", "+1" } }, TAB_GAMBITS)
      end
    end
    els[#els + 1] = page({ type = "buttons", id = "g_prio", label = "Priority (" .. d.priority .. ")",
      items = { "-5", "+5", "-1", "+1" } }, TAB_GAMBITS)
    local save_items = { "Save rule" }
    if d.editable ~= false and not d.copy and not trusts.gambit_rule(t, d.key .. ":copy") then
      save_items[#save_items + 1] = "Create copy"
    end
    save_items[#save_items + 1] = d.copy and "Remove copy" or "Restore default"
    els[#els + 1] = page({ type = "buttons", id = "g_rule_save", label = "Apply", items = save_items }, TAB_GAMBITS)
  end
end

local function append_gear_elements(els, t, names, list)
  els[#els + 1] = picker_button("w_trust", "Trust", names[view.trust] or (#names == 0 and "-" or names[1]),
    "Trusts in your party — click to switch.", TAB_GEAR)
  if trusts.wear_supported() and t then
    trusts.wear.append_elements(els, t.id, roster_map(list), trusts.orders.current("gear"), TAB_GEAR)
  elseif not t then
    els[#els + 1] = page({ type = "text", id = "gw_empty", text = "Call a Trust to inspect and pick its server gear.", dim = true }, TAB_GEAR)
  else
    els[#els + 1] = page({ type = "text", id = "gw_unsup",
      text = "Server Gear window requires a server with gear1. Use the Trusts tab for local gear sets.", dim = true }, TAB_GEAR)
  end
end

function M.draw()
  drawn_info_version = trusts.snapshot().info_version
  trusts.orders.question("gear", "!trustgear auto")
  local t, list = current()
  local names = {}
  for i, u in ipairs(list) do names[i] = string.format("%s (%s%d)", u.name, u.job, u.level) end
  local set_entry, sets = current_set(t)
  local set_label = set_entry and set_entry.name or "(none cached)"
  local info_text, info_colour = t and describe(t) or "No trusts in the party. Call one to inspect gear or toggle actions.", nil
  local b_queue = trusts.queued()
  local body_draw, total_uses, vis_uses = draw_trust_body(t, set_entry)
  local cat_draw, cat_h = draw_categories(t)
  local els = {
    { type = "tabs", id = "tabs", items = { "Lineups", "Trusts", "Gambits", "Gear" }, at = view.tab },
  }
  for _, e in ipairs(lineup_elements(list)) do els[#els + 1] = e end

  els[#els + 1] = picker_button("t_trust", "Trust", names[view.trust] or (#names == 0 and "-" or names[1]),
    "Trusts in your party — click to switch.", TAB_TRUSTS)
  els[#els + 1] = page({ type = "buttons", id = "t_lead", label = "Party lead",
    items = { "Set as lead", "First called" },
    tip = "Server accepts only your own summoned Trust as leader (!trustlead)." }, TAB_TRUSTS)
  els[#els + 1] = page({ type = "text", id = "t_info", text = info_text, colour = info_colour or false }, TAB_TRUSTS)
  els[#els + 1] = picker_button("t_set", "Gear set", set_label,
    (#sets > 0 and "Cached manual sets for this Trust — click to switch." or "No cached manual sets stored locally."), TAB_TRUSTS)
  els[#els + 1] = page({ type = "canvas", id = "t_body", w = panel_w(), h = math.max(grid.SIZE, USES_H),
    draw = body_draw, tip = "Left: cached equipment set grid. Right: click an action to toggle (!trustuse)." }, TAB_TRUSTS)
  els[#els + 1] = page({ type = "text", id = "t_slot_detail", text = slot_detail_text(t, set_entry), dim = true }, TAB_TRUSTS)

  local gear_items = { "Auto gear on", "Auto gear off" }
  if t and trusts.builder_active() then
    gear_items[#gear_items + 1] = "Send all"
    gear_items[#gear_items + 1] = "Rebuild"
    if set_entry and set_entry.is_plan then
      gear_items[#gear_items + 1] = "Reset set"
      gear_items[#gear_items + 1] = "Clear set"
    elseif set_entry then
      gear_items[#gear_items + 1] = "Clear set"
    end
  elseif t and set_entry and not set_entry.is_plan then
    gear_items[#gear_items + 1] = "Send set"
    gear_items[#gear_items + 1] = "Clear set"
    gear_items[#gear_items + 1] = "Clear all"
  end
  els[#els + 1] = page({ type = "buttons", id = "t_gear", label = "Gear",
    items = gear_items,
    tip = "Auto gear on|off; Clear set / Clear all removes manual server sets (!trustgear ... clear)." }, TAB_TRUSTS)

  local uses_btns = {}
  if total_uses > vis_uses then
    uses_btns[#uses_btns + 1] = "Up"
    uses_btns[#uses_btns + 1] = "Down"
  end
  if t and trusts.info_of(t) then uses_btns[#uses_btns + 1] = "Reset abilities" end
  if #uses_btns > 0 then
    els[#els + 1] = page({ type = "buttons", id = "t_uses_ctrl", label = "Abilities", items = uses_btns }, TAB_TRUSTS)
  end
  if cat_h > 0 then
    els[#els + 1] = page({ type = "canvas", id = "t_cats", w = panel_w(), h = cat_h,
      draw = cat_draw, tip = "Click a category to turn the whole group on or off (!trustuse)." }, TAB_TRUSTS)
  end
  els[#els + 1] = page({ type = "text", id = "t_status",
    text = b_queue > 0 and (b_queue .. " line" .. (b_queue == 1 and "" or "s") .. " waiting to go to the server.")
      or (t and trusts.gear_save_pending(t) and "Waiting for server gear save ([VG saved])...")
      or (trusts.auto_gear_state() == true and "Server auto gear: On (last sent)."
        or trusts.auto_gear_state() == false and "Server auto gear: Off (last sent)."
        or "Ready."),
    colour = b_queue > 0 and FAIR or GOOD }, TAB_TRUSTS)

  append_gambit_elements(els, t, names, list)
  append_gear_elements(els, t, names, list)

  ui.window(M.WIN, {
    title = "Vanadreams trusts",
    width = M.window_width(),
    help = "Lineups: summon & AI orders. Trusts: local gear grid & ability toggles. Gambits: FFXII-style gambit lists (!trustlist) or legacy editor. Gear: server gear picker (!trustwear).",
    elements = els,
  })
end

local function select_set_named(t, name)
  for idx, s in ipairs(combined_sets(t)) do
    if s.name == name then view.set = idx return end
  end
end

local function choose_slot(slot, redraw)
  local t = current()
  if not t then return end
  local set_entry = current_set(t)
  if set_entry and set_entry.is_plan then
    local sname_key = trusts.slot_name(slot)
    local cands = trusts.alternatives(t, set_entry.name, slot)
    local items = { "Automatic", "Empty" }
    for _, c in ipairs(cands) do items[#items + 1] = c.name end
    ui.menu(items, function(i)
      if not i then return end
      if i == 1 then
        trusts.set_pick(t, set_entry.name, sname_key, nil)
      elseif i == 2 then
        trusts.set_pick(t, set_entry.name, sname_key, "remove")
      else
        trusts.set_pick(t, set_entry.name, sname_key, cands[i - 2].name)
      end
      redraw()
    end)
    return
  end
  local set_name = set_entry and set_entry.name or nil
  if not set_name then
    trusts.ensure_saved_set(t, "engaged")
    set_name = "engaged"
    select_set_named(t, set_name)
  end
  local sname = trusts.SLOT_LABELS[slot] or ("Slot " .. slot)
  local cands = trusts.slot_candidates(t, slot)
  local labels = { "(Empty)" }
  for _, c in ipairs(cands) do
    labels[#labels + 1] = c.level > 0 and string.format("%s (Lv%d)", c.name, c.level) or c.name
  end
  ui.menu(labels, function(i)
    if not i then return end
    local id = (i == 1) and 0 or cands[i - 1].id
    trusts.set_slot_item(t, set_name, slot, id)
    say_line(string.format("%s %s %s: %s", t.name or "Trust", set_name, sname,
      id == 0 and "(empty)" or cands[i - 1].name))
    redraw()
  end)
end

local function maybe_load_gambits()
  if view.tab ~= TAB_GAMBITS then return end
  local t = current()
  if t and trusts.gambit_supported() and trusts.server_status(t)
    and not trusts.gambits_loaded(t) and not trusts.gambit_pending(t) and not trusts.gambit_error(t)
  then
    trusts.gambit_list(t)
  end
end

function M.install()
  ui.on(M.WIN, function(_, e)
    local redraw = function() M.redraw() end
    if e.kind == "set" and e.id == "tabs" then
      view.tab = e.index
      if view.tab == TAB_TRUSTS or view.tab == TAB_GAMBITS then trusts.poll_roster(false) end
      maybe_load_gambits()
      redraw()
    elseif e.kind == "press" and e.id == "l_pick" then
      local saved = lineups.lineup_names()
      if #saved == 0 then
        say_line("no saved lineups yet")
        return
      end
      ui.menu(saved, function(i)
        if not i then return end
        load_lineup_at(i, saved)
        redraw()
      end)
    elseif (e.kind == "edit" or e.kind == "change") and e.id == "l_name" then
      view.lineup_name = e.text or ""
    elseif e.kind == "click" and e.id == "l_slots" and e.button == "left" then
      local row = hit_lineup_row(e.y)
      if not row then return end
      local trust = view.lineup_slots[row]
      if trust and trust ~= "" then
        set_lineup_lead(row, redraw)
      else
        pick_lineup_slot(row, redraw)
      end
    elseif e.kind == "press" and e.id == "l_actions" then
      if e.index == 1 then
        local lead = view.lineup_name ~= "" and lineups.get_lead(view.lineup_name) or nil
        timer.after(0, function()
          lineups.call(lineups.trim(view.lineup_slots), say_line, { lead = lead })
          M.redraw()
        end)
      elseif e.index == 2 then
        view.lineup_name = lineup_name_text()
        local ok, msg = lineups.save_lineup(view.lineup_name, lineups.trim(view.lineup_slots))
        if ok then
          say_line(("%s saved (%s)"):format(view.lineup_name, table.concat(msg, ", ")))
          local all = lineups.lineup_names()
          load_lineup_at(lineup_index(all, view.lineup_name) or 1, all)
        else
          say_line(msg)
        end
        redraw()
      elseif e.index == 3 then
        local from = lineups.from_party()
        if #from == 0 then
          say_line("no trusts in the party (slots 2-6)")
        else
          sync_lineup_slots()
          for i = 1, summon_n() do view.lineup_slots[i] = from[i] or "" end
          say_line("loaded " .. table.concat(from, ", "))
        end
        redraw()
      elseif e.index == 4 then
        pick_lineup_slot_menu(redraw)
      elseif e.index == 5 then
        if lineups.delete_lineup(view.lineup_name) then
          say_line(view.lineup_name .. " deleted")
          view.lineup_name = ""
          load_lineup_at(1, lineups.lineup_names())
        else
          say_line("pick a lineup name to delete")
        end
        redraw()
      end
    elseif e.kind == "press" and e.id == "l_order_1" then
      local modes = { "follow", "assist", "defend", "hunt" }
      if modes[e.index] then
        trusts.orders.press("order", modes[e.index], "!trustorder " .. modes[e.index])
        redraw()
      end
    elseif e.kind == "press" and e.id == "l_order_2" then
      local modes = { "camp", "hold", "retreat" }
      if modes[e.index] then
        trusts.orders.press("order", modes[e.index], "!trustorder " .. modes[e.index])
        redraw()
      end
    elseif e.kind == "press" and e.id == "l_pull" then
      local modes = { "low", "farm", "high", "nm" }
      local mode = modes[e.index]
      if mode then
        local protect = trusts.orders.current("protect")
        local suffix = (type(protect) == "number") and (" " .. protect) or ""
        trusts.orders.press("pull", mode, "!trustaggro " .. mode .. suffix)
        redraw()
      end
    elseif e.kind == "press" and e.id == "l_defend" then
      if e.index then
        local cur_order = trusts.orders.current("order")
        control.defend_button(e.index)
        if cur_order == "camp" then
          trusts.orders.press("order", "camp", "!trustorder camp", 15)
        end
        redraw()
      end
    elseif e.kind == "press" and e.id == "l_gear_auto" then
      if e.index == 1 or e.index == 2 then
        local on = (e.index == 1)
        trusts.orders.press("gear", on, "!trustgear auto " .. (on and "on" or "off"))
        trusts.auto_gear(on)
        redraw()
      end
    elseif e.kind == "press" and e.id == "l_more_btn" then
      view.more_orders = not view.more_orders
      redraw()
    elseif e.kind == "press" and e.id == "l_engage" then
      if e.index == 1 then control.trustengage({ "on" })
      elseif e.index == 2 then control.trustengage({ "off" })
      elseif e.index == 3 then control.trustengage({}) end
    elseif e.kind == "press" and e.id == "l_coord" then
      local on = (e.index == 1)
      trusts.orders.press("team", on, "!trustcoord " .. (on and "on" or "off"))
      redraw()
    elseif e.kind == "press" and e.id == "l_diag" then
      if e.index == 1 or e.index == 2 then
        local on = (e.index == 1)
        trusts.orders.press("why", on, "!truststatus " .. (on and "on" or "off"))
        redraw()
      elseif e.index == 3 then control.status({}) end
    elseif e.kind == "press" and e.id == "l_lead" then
      if e.index == 1 then
        control.trustlead({ "first" })
      elseif e.index == 2 then
        trusts.orders.press("order", "follow", "!trustorder reset")
        trusts.orders.set_known("pull", "low")
        trusts.orders.set_known("protect", "me")
        redraw()
      end
    elseif e.kind == "press" and (e.id == "t_trust" or e.id == "g_trust" or e.id == "w_trust") then
      local _, list = current()
      if #list == 0 then return end
      local menu_labels = {}
      for i, u in ipairs(list) do
        menu_labels[i] = string.format("%s (%s%d)", u.name, u.job, u.level)
      end
      ui.menu(menu_labels, function(i)
        if not i then return end
        view.trust, view.set, view.slot, view.uses_top = i, 1, nil, 0
        view.gambits_top, view.editor_key, view.draft = 0, nil, nil
        maybe_load_gambits()
        redraw()
      end)
    elseif e.kind == "press" and e.id == "t_set" then
      local t = current()
      if not t then return end
      local _, sets = current_set(t)
      local avail = trusts.available_set_names(t)
      local labels = {}
      for i, s in ipairs(sets) do labels[i] = s.name end
      for _, name in ipairs(avail) do labels[#labels + 1] = "+ Add " .. name end
      if #labels == 0 then return end
      ui.menu(labels, function(i)
        if not i then return end
        if i <= #sets then
          view.set, view.slot = i, nil
        else
          local name = avail[i - #sets]
          trusts.ensure_saved_set(t, name)
          select_set_named(t, name)
          view.slot = nil
        end
        redraw()
      end)
    elseif e.kind == "press" and e.id == "t_lead" then
      if e.index == 1 then
        local t = current()
        if t then control.trustlead_id(t.id) end
      elseif e.index == 2 then
        control.trustlead({ "first" })
      end
    elseif e.kind == "click" and e.id == "t_body" and e.button == "left" then
      local x0 = uses_x0()
      if e.x >= x0 - 4 then
        local h = hit_list(use_hits, e.x, e.y)
        if h and h.index then
          local t = current()
          local u = t and trusts.uses_of(t)[h.index]
          if u then trusts.set_off(t, u.name, not u.off) end
          redraw()
        end
      else
        local slot = grid.hit(e.x, e.y)
        if slot then
          view.slot = slot
          redraw()
          choose_slot(slot, redraw)
        end
      end
    elseif e.kind == "click" and e.id == "t_cats" and e.button == "left" then
      local h = hit_list(cat_hits, e.x, e.y)
      if h and h.category then
        local t = current()
        if t then trusts.set_off(t, h.category, not trusts.category_off(t, h.category)) end
        redraw()
      end
    elseif e.kind == "press" and e.id == "t_uses_ctrl" then
      local t = current()
      local total = t and #trusts.uses_of(t) or 0
      local has_scroll = total > uses_visible_rows()
      local step = math.max(1, math.floor(uses_visible_rows() / 2))
      if has_scroll and e.index == 1 then
        view.uses_top = (view.uses_top or 0) - step
      elseif has_scroll and e.index == 2 then
        view.uses_top = (view.uses_top or 0) + step
      else
        if t then trusts.reset_uses(t) end
      end
      redraw()
    elseif e.kind == "press" and e.id == "t_gear" then
      if e.index == 1 or e.index == 2 then
        trusts.auto_gear(e.index == 1)
      else
        local t = current()
        local set_entry = current_set(t)
        if t and trusts.builder_active() then
          if e.index == 3 then
            trusts.send_all()
            say_line("sending all built trust sets (!trustgear)")
          elseif e.index == 4 then
            trusts.rebuild()
            say_line("rebuilding trust sets...")
          elseif e.index == 5 and set_entry then
            if set_entry.is_plan then
              trusts.reset_set(t, set_entry.name)
              say_line(string.format("reset overrides for %s %s", t.name or "Trust", set_entry.name))
            else
              trusts.clear_saved_set(t, set_entry.name)
              view.set, view.slot = 1, nil
            end
          elseif e.index == 6 and set_entry and set_entry.is_plan then
            trusts.clear_saved_set(t, set_entry.key)
            say_line(string.format("clearing %s %s on server", t.name or "Trust", set_entry.key))
          end
        elseif t and set_entry and not set_entry.is_plan then
          if e.index == 3 then
            trusts.send_saved_set(t, set_entry.name)
            say_line(string.format("sending %s %s to server (!trustgear)", t.name or "Trust", set_entry.name))
          elseif e.index == 4 then
            trusts.clear_saved_set(t, set_entry.name)
            view.set, view.slot = 1, nil
          elseif e.index == 5 then
            trusts.clear_all_saved_sets(t)
            say_line(string.format("clearing all cached sets for %s on server", t.name or "Trust"))
            view.set, view.slot = 1, nil
          end
        end
      end
      redraw()
    elseif e.kind == "press" and e.id == "g_actions" then
      local t = current()
      if e.index == 1 and t then
        if not trusts.gambit_list(t) and not trusts.gambit_pending(t) then
          trusts.poll_roster(true)
          say_line("refreshing server roster for " .. (t.name or "Trust") .. "...")
        end
      elseif e.index == 2 and t then
        view.editor_key, view.draft = nil, nil
        trusts.gambit_reset(t)
      end
      redraw()
    elseif e.kind == "click" and e.id == "g_list" and e.button == "left" then
      local h = hit_list(gambit_hits, e.x, e.y)
      if h and h.rule then
        view.editor_key = rule_identity(h.rule)
        view.draft = copy_rule(h.rule)
        redraw()
      end
    elseif e.kind == "press" and e.id == "g_scroll" then
      local step = math.max(1, math.floor(gambits_visible_rows() / 2))
      view.gambits_top = (view.gambits_top or 0) + (e.index == 1 and -step or step)
      redraw()
    elseif e.kind == "press" and e.id == "g_cond" and view.draft then
      local d = view.draft
      if d.editable == false then
        d.enabled = not d.enabled
      elseif e.index == 1 then
        local idx = trusts.condition_meta(d.condition)
        idx = idx % #trusts.CONDITIONS + 1
        local cond = trusts.CONDITIONS[idx]
        d.condition = cond[1]
        d.argument = math.max(0, math.min(cond[3], d.argument))
      elseif e.index == 2 then
        d.enabled = not d.enabled
      elseif e.index == 3 and d.original_target == 1 then
        d.target = (d.target == 1 and 3) or (d.target == 3 and 0) or 1
      end
      redraw()
    elseif e.kind == "press" and e.id == "g_arg" and view.draft then
      local d = view.draft
      local _, cond = trusts.condition_meta(d.condition)
      local delta = ({ -cond[4], cond[4], -1, 1 })[e.index] or 0
      d.argument = math.max(0, math.min(cond[3], d.argument + delta))
      redraw()
    elseif e.kind == "press" and e.id == "g_prio" and view.draft then
      local delta = ({ -5, 5, -1, 1 })[e.index] or 0
      view.draft.priority = math.max(1, math.min(100, view.draft.priority + delta))
      redraw()
    elseif e.kind == "press" and e.id == "g_rule_save" and view.draft then
      local t = current()
      local d = view.draft
      if not t then return end
      local can_copy = d.editable ~= false and not d.copy and not trusts.gambit_rule(t, d.key .. ":copy")
      if e.index == 1 then
        trusts.gambit_save(t, d, d.copy)
      elseif e.index == 2 and can_copy then
        trusts.gambit_save(t, d, true)
      else
        trusts.gambit_remove(t, d)
      end
      redraw()
    else
      local t, list = current()
      local rmap = roster_map(list)
      if t and trusts.list_supported() and trusts.lists.handle_event(e, t.id, rmap, redraw) then return end
      if t and trusts.wear_supported() and trusts.wear.handle_event(e, t.id, rmap, redraw) then return end
    end
  end)
end

function M.show()
  if ui.is_open(M.WIN) then return end
  view.tab = TAB_LINEUP
  load_lineup_at(view.lineup_at, lineups.lineup_names())
  M.draw()
  ui.open(M.WIN)
end

function M.hide()
  if not ui.is_open(M.WIN) then return end
  M.reset_poll()
  ui.close(M.WIN)
end

function M.toggle()
  if ui.is_open(M.WIN) then M.hide() return end
  M.show()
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

function M.poll_stamp()
  if lineups.busy() then return ("l:%s"):format(tostring(lineups.busy())) end
  local q = trusts.queued()
  if q > 0 then return ("q:%d"):format(q) end
  if view.tab ~= TAB_TRUSTS and view.tab ~= TAB_GAMBITS then return nil end
  local snap = trusts.snapshot()
  local list = trusts.called()
  if #list == 0 then return nil end
  local parts = { "v:" .. tostring(snap.info_version), tostring(view.tab) }
  for _, t in ipairs(list) do
    local i = trusts.info_of(t)
    local g = trusts.gambits_of(t)
    local done, total = trusts.build_progress(t)
    parts[#parts + 1] = ("%d:%s:%d:%d:%d:%d"):format(
      t.id, i and i.uses_ready and "1" or "0", #(trusts.uses_of(t)), #g, done, total
    )
  end
  return table.concat(parts, ",")
end

function M.poll_interval()
  return POLL_INTERVAL
end

function M.needs_poll()
  if lineups.busy() then return true end
  if trusts.queued() > 0 then return true end
  if view.tab ~= TAB_TRUSTS and view.tab ~= TAB_GAMBITS then return false end
  if drawn_info_version ~= trusts.snapshot().info_version then return true end
  for _, t in ipairs(trusts.called()) do
    local i = trusts.info_of(t)
    if not i or not i.uses_ready or trusts.save_pending(t) or trusts.gear_save_pending(t) or trusts.gambit_pending(t) then
      return true
    end
  end
  return true
end

function M.poll_tick()
  if view.tab == TAB_TRUSTS or view.tab == TAB_GAMBITS then
    trusts.poll_roster(false)
    maybe_load_gambits()
  end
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

return M
