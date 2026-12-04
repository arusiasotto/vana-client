-- Trust gear window (/vanatrust, /vt): lineups tab first, then gear sets.

local trusts = require("src.trusts")
local bridge = require("src.bridge")
local bags = require("src.bags")
local grid = require("src.equip_grid")
local lineups = require("src.lineups")
local control = require("src.control")
local pick = require("src.build.pick")

local M = {}
M.WIN = "vc-vanatrust"
local TAB_LINEUP, TAB_GEAR = 1, 2
local view = { tab = TAB_LINEUP, trust = 1, set = 1, slot = nil, uses_top = 0,
  lineup_at = 1, lineup_name = "", lineup_slots = { "", "", "", "", "" } }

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

local function say_line(text) chat.add("Trust gear: " .. text) end

local SLOT_LABEL = { [0] = "Main", "Sub", "Range", "Ammo", "Head", "Body", "Hands", "Legs", "Feet", "Neck", "Waist",
  "L. Ear", "R. Ear", "L. Ring", "R. Ring", "Back" }
M.USES_GAP = 12
M.USES_W = 260

local GOOD, FAIR = { 240, 170, 60, 255 }, { 230, 220, 110, 255 }
local OFF = { 150, 150, 150, 255 }
local MUTED = { 140, 140, 140, 255 }
local DIVIDER = { 100, 95, 85, 140 }

local ROW_H = 17
local USES_HEAD = 36
local use_hits = {}
local LINEUP_ROW = 18
local lineup_slot_hits = {}
local POLL_BUILD, POLL_OTHER = 1.0, 0.5
local poll_last_stamp, poll_last_draw = nil, 0
local redraw_queued = false
local UI_SHARE = 0.0015
local item_ids_cache_sig, item_ids_by_name = nil, nil

local function pace_ui()
  local t0 = clock()
  local prev = pick.pace
  pick.pace = function()
    if clock() - t0 > UI_SHARE then
      sleep_frames(1)
      t0 = clock()
    end
  end
  return function() pick.pace = prev end
end

function M.apply_layout_scale()
  local pct = settings.get("grid_scale")
  if pct == nil then pct = 150 end
  return grid.configure(pct / 100)
end

function M.canvas_w()
  return M.USES_GAP + M.USES_W + grid.SIZE + 40
end

-- One width for both tabs (Gear needs the canvas); avoids the panel jumping when content or help text changes.
function M.window_width()
  return math.max(M.canvas_w() + 32, 480)
end

local function current()
  local list = trusts.called()
  if #list == 0 then return nil, list end
  view.trust = math.max(1, math.min(view.trust, #list))
  return list[view.trust], list
end

local function set_entry(t)
  local plan = trusts.plan_of(t)
  if #plan == 0 then return nil, plan end
  view.set = math.max(1, math.min(view.set, #plan))
  return plan[view.set], plan
end

local function rebuild_item_id_cache()
  local sig = bags.sig()
  if sig == item_ids_cache_sig and item_ids_by_name then return end
  item_ids_cache_sig, item_ids_by_name = sig, {}
  for _, o in ipairs(bags.owned()) do
    pick.pace()
    if o.name and o.id and not item_ids_by_name[o.name] then item_ids_by_name[o.name] = o.id end
  end
end

local function id_of_name(name)
  if not name or name == "-" then return nil end
  rebuild_item_id_cache()
  return item_ids_by_name[name]
end

local function trust_grid(t, entry)
  local final = trusts.final_of_set(t, entry.key)
  local ids, labels, tips, hand = {}, {}, {}, {}
  for slot = 0, 15 do
    local piece = final[slot]
    local slot_name = bridge.slot_name(slot)
    local mine = trusts.own_pick(t, entry.name, slot_name)
    local title = SLOT_LABEL[slot]
    if piece and piece ~= "-" then
      ids[slot] = id_of_name(piece)
      labels[slot] = piece
      local note = mine == "remove" and "Slot left empty by you." or (mine and "Picked by you." or "")
      tips[slot] = { title = title, text = piece .. (note ~= "" and (" — " .. note) or "") }
      if mine then hand[slot] = true end
    else
      tips[slot] = { title = title, text = mine == "remove" and "Empty by your choice." or "Empty" }
    end
  end
  return grid.draw({ ids = ids, labels = labels, tips = tips, hand = hand, selected = view.slot }, grid.SIZE)
end

local function uses_x0()
  return grid.SIZE + M.USES_GAP
end

local function uses_visible_rows()
  return math.max(1, math.floor((grid.SIZE - USES_HEAD - 10) / ROW_H))
end

local function draw_uses_panel(t, out)
  local x0, panel_w = uses_x0(), M.USES_W
  local uses = trusts.uses_of(t)
  local vis = uses_visible_rows()
  local max_top = math.max(0, #uses - vis)
  view.uses_top = math.max(0, math.min(view.uses_top or 0, max_top))

  use_hits = {}

  out[#out + 1] = { type = "line", x1 = x0 - 6, y1 = 4, x2 = x0 - 6, y2 = grid.SIZE - 4, width = 1, colour = DIVIDER }
  out[#out + 1] = { type = "text", x = x0, y = 4, text = "Uses", size = 1, colour = { 220, 220, 220, 255 } }
  out[#out + 1] = { type = "text", x = x0, y = 18, text = "Click to toggle (grey = off)", size = 1, colour = MUTED }

  if #uses == 0 then
    out[#out + 1] = { type = "text", x = x0, y = USES_HEAD, text = "Waiting for the server…", size = 1, colour = MUTED }
    return
  end

  for row = 1, vis do
    local idx = view.uses_top + row
    local u = uses[idx]
    if not u then break end
    local y = USES_HEAD + (row - 1) * ROW_H
    local ink = u.off and OFF or { 220, 220, 220, 255 }
    local label = trusts.pretty(u.name)
    local tip = (u.off and "Off — click to turn on." or "On — click to turn off.") .. "  " .. (u.kind or "")
    out[#out + 1] = { type = "tip", x = x0, y = y, w = panel_w, h = ROW_H - 2, title = label, text = tip }
    out[#out + 1] = { type = "text", x = x0 + 2, y = y + 2, text = label, size = 1, colour = ink }
    use_hits[#use_hits + 1] = { index = idx, x = x0, y = y, w = panel_w, h = ROW_H - 2 }
  end
end

local function trust_body(t, entry)
  if not entry then return {} end
  local out = trust_grid(t, entry)
  draw_uses_panel(t, out)
  return out
end

local function slot_detail(t, entry)
  if view.slot == nil then return "Click a slot in the grid to pick a piece for this trust's set." end
  if not entry then return "" end
  local final = trusts.final_of_set(t, entry.key)
  local piece = final[view.slot] or "-"
  local slot_name = bridge.slot_name(view.slot)
  local mine = trusts.own_pick(t, entry.name, slot_name)
  local note = mine == "remove" and " (empty by your choice)" or (mine and " (picked by you)" or "")
  return SLOT_LABEL[view.slot] .. ": " .. piece .. note
end

local function describe(t)
  local i = trusts.info_of(t)
  if not i then
    return "The server has not answered for this trust (it answers only for your own trusts).", FAIR
  end
  local n = #trusts.uses_of(t)
  local sub = t.sub ~= "" and t.sub or "no support job"
  if not i.uses_ready then
    return string.format("%s: %s%d / %s — waiting for !trustuse info (action list).", i.name ~= "" and i.name or t.name,
      t.job, t.level, sub), FAIR
  end
  return string.format("%s: %s%d / %s, %d actions it uses.", i.name ~= "" and i.name or t.name, t.job, t.level, sub, n),
    nil
end

local function hit_uses(x, y)
  for _, h in ipairs(use_hits) do
    if x >= h.x and x < h.x + h.w and y >= h.y and y < h.y + h.h then return h end
  end
end

local function lineup_canvas_w()
  return math.max(320, M.window_width() - 48)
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
    out[#out + 1] = { type = "text", x = 4, y = y, text = tostring(i), size = 1, colour = { 220, 220, 220, 255 } }
    out[#out + 1] = { type = "text", x = 40, y = y, text = spell or "(empty)", size = 1,
      colour = spell and { 220, 220, 220, 255 } or MUTED }
    if spell then
      add_lead_mark(out, lead_x + 4, y,
        lead and lineups.same_spell(lead, spell))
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

local function pick_lineup_slot_menu(redraw)
  local labels = {}
  for i = 1, summon_n() do labels[i] = ("Slot %d"):format(i) end
  ui.menu(labels, function(i)
    if i then pick_lineup_slot(i, redraw) end
  end)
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

local function lineup_name_text()
  if ui.is_open(M.WIN) then
    local ok, v = pcall(ui.get, M.WIN, "l_name")
    if ok and v and v.text ~= nil then return v.text end
  end
  return view.lineup_name
end

local function lineup_elements()
  local saved = lineups.lineup_names()
  local pick_items = #saved > 0 and saved or { "(none saved yet)" }
  view.lineup_at = math.max(1, math.min(view.lineup_at, #pick_items))
  local busy = lineups.busy()
  local nsum = summon_n()
  sync_lineup_slots()
  local name_text = lineup_name_text()
  local out = {
    page({ type = "text", id = "l_info",
      text = string.format(
        "Summon slots: %d. Learned trust spells: %d (game.spells, ids 896–1023). Lineups use the first %d slots.",
        nsum, lineups.known_count(), nsum) }, TAB_LINEUP),
    picker_button("l_pick", "Saved lineup", pick_items[view.lineup_at], "Saved lineups — click to pick one.", TAB_LINEUP),
    page({ type = "input", id = "l_name", label = "Lineup name", text = name_text, max = 24 }, TAB_LINEUP),
    page({ type = "canvas", id = "l_slots", w = lineup_canvas_w(), h = LINEUP_ROW * (nsum + 1) + 4,
      draw = lineup_slots_draw() }, TAB_LINEUP),
    page({ type = "text", id = "l_hint", text = busy and "Calling trusts…" or "Call runs /ma for each trust not already in the party.",
      dim = not busy, colour = busy and FAIR or false }, TAB_LINEUP),
    page({ type = "buttons", id = "l_actions",
      items = { "Call lineup", "Save", "From party", "Set trust", "Delete" } }, TAB_LINEUP),
    page({ type = "text", id = "l_ctrl",
      text = "Trust AI: !trustaggro low/farm/high/nm/defend; defend can add a party member's id to protect them.",
      dim = true }, TAB_LINEUP),
    page({ type = "buttons", id = "l_pull", label = "Pull", items = { "Low", "Farm", "High", "NM" } }, TAB_LINEUP),
    page({ type = "buttons", id = "l_defend", label = "Defend", items = control.defend_button_items() }, TAB_LINEUP),
    page({ type = "buttons", id = "l_engage", label = "Engage", items = { "On", "Off", "Ask" } }, TAB_LINEUP),
    page({ type = "buttons", id = "l_lead", label = "Leader", items = { "First called" } }, TAB_LINEUP),
  }
  return out
end

function M.draw()
  local done = pace_ui()
  M.apply_layout_scale()
  local t, list = current()
  local names = {}
  for i, u in ipairs(list) do names[i] = string.format("%s (%s%d)", u.name, u.job, u.level) end
  local entry, plan = t and set_entry(t) or nil, t and trusts.plan_of(t) or {}
  if t and entry then trusts.want_set_visible(t, entry) end
  local built_n, built_total = 0, 0
  if t then built_n, built_total = trusts.build_progress(t) end
  local labels = {}
  for i, e in ipairs(plan) do labels[i] = e.name end
  local info_text, info_colour = t and describe(t) or "No trusts in the party. Call one and its sets appear here.", nil
  local b_queue = trusts.queued()
  local body_w = grid.SIZE + M.USES_GAP + M.USES_W
  local els = {
    { type = "tabs", id = "tabs", items = { "Lineups", "Gear" }, at = view.tab },
  }
  for _, e in ipairs(lineup_elements()) do els[#els + 1] = e end
  els[#els + 1] = picker_button("t_trust", "Trust", names[view.trust] or (#names == 0 and "-" or names[1]),
    "Trusts in your party — click to switch.", TAB_GEAR)
  els[#els + 1] = page({ type = "text", id = "t_info", text = info_text, colour = info_colour or false }, TAB_GEAR)
  local set_label = labels[view.set] or (#labels == 0 and "-" or labels[1])
  els[#els + 1] = picker_button("t_set", "Set", set_label, "Sets for this trust — click to switch.", TAB_GEAR)
  els[#els + 1] = page({ type = "text", id = "t_when", text = entry and ("Worn for " .. entry.when .. ".") or (t and trusts.info_of(t) and
    (#plan == 0 and "Building sets from your bags (item index may still be warming)…"
      or "Pick a set when the list fills in.") or "Waiting for the server's answer."),
    dim = true }, TAB_GEAR)
  els[#els + 1] = page({ type = "text", id = "t_build", text = t and built_total > 0 and
    ("Sets built for this trust: " .. built_n .. " / " .. built_total) or "", dim = true }, TAB_GEAR)
  els[#els + 1] = page({ type = "canvas", id = "t_gear", w = body_w, h = grid.SIZE,
    draw = entry and trust_body(t, entry) or {} }, TAB_GEAR)
  els[#els + 1] = page({ type = "text", id = "t_slot_detail", text = entry and slot_detail(t, entry) or "", dim = true },
    TAB_GEAR)
  els[#els + 1] = page({ type = "text", id = "t_status", text = b_queue > 0 and (b_queue .. " line" .. (b_queue == 1 and "" or "s")
    .. " waiting to go to the server.")
    or (built_total > 0 and built_n < built_total and
      ("Built " .. built_n .. "/" .. built_total .. " sets for this trust — grid fills as sets finish."))
    or (entry and next(trusts.final_of_set(t, entry.key)) and "Everything has been sent.")
    or (built_total > 0 and "Waiting for this set's gear (use Rebuild trusts or wait a few seconds).")
    or "Everything has been sent.", colour = b_queue > 0 and FAIR or GOOD }, TAB_GEAR)
  els[#els + 1] = page({ type = "buttons", id = "t_actions", items = { "Send all again", "Rebuild trusts", "Reset set" } },
    TAB_GEAR)
  ui.window(M.WIN, {
    title = "Vanadreams trusts",
    width = M.window_width(),
    help = "Lineups: click a row with a trust to toggle Lead (check in the box); empty row picks a spell; Set trust changes a slot.",
    elements = els,
  })
  done()
end

local function choose_slot(slot, redraw)
  local t = current()
  local entry = t and set_entry(t)
  if not entry then return end
  timer.after(0, function()
    local restore = pace_ui()
    local cands = trusts.alternatives(t, entry.name, slot)
    restore()
    local items = { "Automatic", "Empty" }
    for _, c in ipairs(cands) do items[#items + 1] = c.name end
    ui.menu(items, function(i)
      if not i then return end
      local slot_name = bridge.slot_name(slot)
      if i == 1 then
        trusts.set_pick(t, entry.name, slot_name, nil)
      elseif i == 2 then
        trusts.set_pick(t, entry.name, slot_name, "remove")
      else
        trusts.set_pick(t, entry.name, slot_name, cands[i - 2].name)
      end
      redraw()
    end)
  end)
end

function M.install()
  ui.on(M.WIN, function(_, e)
    local redraw = function() M.redraw() end
    if e.kind == "set" and e.id == "tabs" then
      view.tab = e.index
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
          say_line("no trusts in the party (slots 2–6)")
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
    elseif e.kind == "press" and e.id == "l_pull" then
      local modes = { "low", "farm", "high", "nm" }
      control.pull({ modes[e.index] })
    elseif e.kind == "press" and e.id == "l_defend" then
      if e.index then control.defend_button(e.index) end
    elseif e.kind == "press" and e.id == "l_engage" then
      if e.index == 1 then control.trustengage({ "on" })
      elseif e.index == 2 then control.trustengage({ "off" })
      elseif e.index == 3 then control.trustengage({}) end
    elseif e.kind == "press" and e.id == "l_lead" and e.index == 1 then
      control.trustlead({ "first" })
    elseif e.kind == "press" and e.id == "t_trust" then
      local _, list = current()
      if #list == 0 then return end
      local menu_labels = {}
      for i, u in ipairs(list) do
        menu_labels[i] = string.format("%s (%s%d)", u.name, u.job, u.level)
      end
      ui.menu(menu_labels, function(i)
        if not i then return end
        view.trust, view.set, view.slot, view.uses_top = i, 1, nil, 0
        redraw()
      end)
    elseif e.kind == "press" and e.id == "t_set" then
      local t = current()
      if not t then return end
      local plan = trusts.plan_of(t)
      if #plan == 0 then return end
      local menu_labels = {}
      for i, ent in ipairs(plan) do menu_labels[i] = ent.name end
      ui.menu(menu_labels, function(i)
        if not i then return end
        view.set, view.slot = i, nil
        local entry = set_entry(t)
        if entry then trusts.want_set_visible(t, entry) end
        redraw()
      end)
    elseif e.kind == "click" and e.id == "t_gear" and e.button == "left" then
      local x0 = uses_x0()
      if e.x >= x0 - 8 then
        local h = hit_uses(e.x, e.y)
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
    elseif e.kind == "press" and e.id == "t_actions" then
      local t = current()
      local entry = t and set_entry(t)
      if e.index == 1 then
        trusts.send_all()
        redraw()
      elseif e.index == 2 then
        local te = current()
        local en = te and set_entry(te)
        if te and en then trusts.want_set_visible(te, en) end
        trusts.rebuild()
        redraw()
      elseif e.index == 3 and entry then
        trusts.reset_set(t, entry.name)
        redraw()
      end
    end
  end)
end

function M.toggle()
  if ui.is_open(M.WIN) then M.reset_poll(); ui.close(M.WIN) return end
  view.tab = TAB_LINEUP
  load_lineup_at(view.lineup_at, lineups.lineup_names())
  M.draw()
  ui.open(M.WIN)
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
  if view.tab ~= TAB_GEAR then return nil end
  local list = trusts.called()
  if #list == 0 then return nil end
  local parts = {}
  for ti, t in ipairs(list) do
    local n, total = trusts.build_progress(t)
    parts[#parts + 1] = ("%d:%d:%d"):format(t.id, n, total)
    if ti == view.trust then
      local p = trusts.plan_of(t)
      parts[#parts + 1] = ("v:%d:%d"):format(view.set, #p)
    end
  end
  return table.concat(parts, ",")
end

function M.poll_interval()
  if view.tab == TAB_GEAR then
    local t = current()
    if t then
      local n, total = trusts.build_progress(t)
      if total > 0 and n < total then return POLL_BUILD end
    end
  end
  return POLL_OTHER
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

-- Full ui.window() rebuild is expensive and resets inputs unless we ui.get them back; poll only while something moves.
function M.needs_poll()
  if lineups.busy() then return true end
  if trusts.queued() > 0 then return true end
  if view.tab ~= TAB_GEAR then return false end
  local list = trusts.called()
  if #list == 0 then return false end
  for _, t in ipairs(list) do
    local n, total = trusts.build_progress(t)
    if total > 0 and n < total then return true end
    local i = trusts.info_of(t)
    if i and #trusts.plan_of(t) == 0 and i.uses_ready then return true end
  end
  return false
end

return M