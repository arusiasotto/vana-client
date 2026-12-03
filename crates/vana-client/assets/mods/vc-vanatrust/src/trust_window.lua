-- Trust gear window (/vanatrust window).

local trusts = require("src.trusts")
local bridge = require("src.bridge")
local grid = require("src.equip_grid")

local M = {}
M.WIN = "vc-vanatrust"
local view = { trust = 1, set = 1, slot = nil, uses_top = 0 }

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

function M.apply_layout_scale()
  local pct = settings.get("grid_scale")
  if pct == nil then pct = 150 end
  return grid.configure(pct / 100)
end

function M.canvas_w()
  return M.USES_GAP + M.USES_W + grid.SIZE + 40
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

local function id_of_name(name)
  if not name or name == "-" then return nil end
  local ids = bridge.item_ids(name)
  return ids and ids[1]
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

function M.draw()
  M.apply_layout_scale()
  local t, list = current()
  local names = {}
  for i, u in ipairs(list) do names[i] = string.format("%s (%s%d)", u.name, u.job, u.level) end
  local entry, plan = t and set_entry(t) or nil, t and trusts.plan_of(t) or {}
  if t and entry then trusts.want_set_visible(t, entry) end
  local built_n, built_total = t and trusts.build_progress(t) or 0, 0
  local labels = {}
  for i, e in ipairs(plan) do labels[i] = e.name end
  local info_text, info_colour = t and describe(t) or "No trusts in the party. Call one and its sets appear here.", nil
  local b_queue = trusts.queued()
  local body_w = grid.SIZE + M.USES_GAP + M.USES_W
  local els = {
    { type = "dropdown", id = "t_trust", label = "Trust", items = #names > 0 and names or { "-" }, at = view.trust },
    { type = "text", id = "t_info", text = info_text, colour = info_colour or false },
    { type = "dropdown", id = "t_set", label = "Set", items = #labels > 0 and labels or { "-" }, at = view.set,
      tip = "A set goes on over Engaged while its action goes off." },
    { type = "text", id = "t_when", text = entry and ("Worn for " .. entry.when .. ".") or (t and trusts.info_of(t) and
      (#plan == 0 and "Building sets from your bags (item index may still be warming)…"
        or "Pick a set when the list fills in.") or "Waiting for the server's answer."),
      dim = true },
    { type = "text", id = "t_build", text = t and built_total > 0 and
      ("Sets built for this trust: " .. built_n .. " / " .. built_total) or "", dim = true },
    { type = "canvas", id = "t_gear", w = body_w, h = grid.SIZE,
      draw = entry and trust_body(t, entry) or {},
      tip = "Equipment grid and Uses panel. Click a slot or an action." },
    { type = "text", id = "t_slot_detail", text = entry and slot_detail(t, entry) or "", dim = true },
    { type = "text", id = "t_status", text = b_queue > 0 and (b_queue .. " line" .. (b_queue == 1 and "" or "s")
      .. " waiting to go to the server.")
      or (built_total > 0 and built_n < built_total and
        ("Built " .. built_n .. "/" .. built_total .. " sets for this trust — grid fills as sets finish."))
      or (entry and next(trusts.final_of_set(t, entry.key)) and "Everything has been sent.")
      or (built_total > 0 and "Waiting for this set's gear (use Rebuild trusts or wait a few seconds).")
      or "Everything has been sent.", colour = b_queue > 0 and FAIR or GOOD },
    { type = "buttons", id = "t_actions", items = { "Send all again", "Rebuild trusts", "Reset set" } },
  }
  ui.window(M.WIN, {
    title = "Vanadreams trust gear",
    width = M.canvas_w(),
    help = "Trust sets built from your bags (pieces your vc-vanagear sets use are left out). Grid scale is on this mod's settings.",
    elements = els,
  })
end

local function choose_slot(slot, redraw)
  local t = current()
  local entry = t and set_entry(t)
  if not entry then return end
  local cands = trusts.alternatives(t, entry.name, slot)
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
end

function M.install()
  ui.on(M.WIN, function(_, e)
    local redraw = function() M.draw() end
    if e.kind == "set" and e.id == "t_trust" then
      view.trust, view.set, view.slot, view.uses_top = e.index, 1, nil, 0
      redraw()
    elseif e.kind == "set" and e.id == "t_set" then
      view.set, view.slot = e.index, nil
      local t = current()
      local entry = t and set_entry(t)
      if t and entry then trusts.want_set_visible(t, entry) end
      redraw()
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
        trusts.rebuild_push(4)
        redraw()
      elseif e.index == 3 and entry then
        trusts.reset_set(t, entry.name)
        redraw()
      end
    end
  end)
end

function M.toggle()
  if ui.is_open(M.WIN) then ui.close(M.WIN) return end
  M.draw()
  ui.open(M.WIN)
end

function M.redraw()
  if ui.is_open(M.WIN) then M.draw() end
end

return M