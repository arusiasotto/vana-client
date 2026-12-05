-- Bags manager: bag picker, item icons in a hotbar-sized grid, side scrollbar, right-click actions.

local S = require("modules.bags.style")

local WIN, CANVAS, BAG_PICK, SORT_BTN = "mui_bags", "grid", "bag", "sort"
local WINDOW_LAYOUT = 4
local PLACE = "mui_bags_place"

local BAG_DEFS = {
  { 0, "Inventory" }, { 1, "Safe" }, { 2, "Storage" }, { 3, "Temp" }, { 4, "Locker" },
  { 5, "Satchel" }, { 6, "Sack" }, { 7, "Case" },
  { 8, "Wardrobe" }, { 9, "Safe 2" },
  { 10, "Ward. 2" }, { 11, "Ward. 3" }, { 12, "Ward. 4" }, { 13, "Ward. 5" },
  { 14, "Ward. 6" }, { 15, "Ward. 7" }, { 16, "Ward. 8" },
  { 17, "Recycle" },
}

local EQUIP_SLOTS = { "main", "sub", "range", "ammo", "head", "body", "hands", "legs", "feet", "neck", "waist",
  "left_ear", "right_ear", "left_ring", "right_ring", "back" }

local active
local hooked
local bag_at = 1
local scroll_row = 0
local bags = {}       -- { id, label, size } available now
local last_sig
local last_place
local place_sig
local dock_side
local last_canvas_w
local last_layout
local mouse_filter
local bags_open
local binds_registered

local BAG_KEYS = { "^!i", "!^i" }

local function layout_mode()
  return settings.get("layout_all_panels")
end

local function grid_w()
  return S.COLS * (S.CELL + S.GAP) - S.GAP
end

local function viewport_h()
  return S.MAX_VIEW_ROWS * (S.CELL + S.GAP) - S.GAP
end

-- Retail lists bags in view order (game.items), not by physical slot index in a fixed grid.
local function bag_entries(bag_id)
  local out = {}
  for _, it in ipairs(game.items(bag_id) or {}) do
    if it.slot and it.slot ~= 0 and it.id then out[#out + 1] = it end
  end
  return out
end

local function display_rows(bag)
  local n = #bag_entries(bag.id)
  return math.max(1, math.ceil(n / S.COLS))
end

local function max_scroll_row(bag)
  if not bag then return 0 end
  return math.max(0, display_rows(bag) - S.MAX_VIEW_ROWS)
end

local function scrollable(bag)
  return max_scroll_row(bag) > 0
end

local function canvas_w(bag)
  local w = grid_w()
  if bag and scrollable(bag) then w = w + S.SBAR_GAP + S.SBAR_W end
  return w
end

local function sb_origin()
  return grid_w() + S.SBAR_GAP
end

local function clamp_scroll()
  local bag = bags[bag_at]
  if not bag then
    scroll_row = 0
    return
  end
  local m = max_scroll_row(bag)
  if scroll_row > m then scroll_row = m end
  if scroll_row < 0 then scroll_row = 0 end
end

local function refresh_bags()
  local out = {}
  for _, def in ipairs(BAG_DEFS) do
    local id, label = def[1], def[2]
    local size = game.bag_size(id)
    if size and size > 0 then
      out[#out + 1] = { id = id, label = label, size = size }
    end
  end
  -- Currency tab: add a { id = "currency", label = "Currency" } entry here in a later phase.
  bags = out
  if bag_at > #bags then bag_at = math.max(1, #bags) end
  clamp_scroll()
end

local function current_bag()
  return bags[bag_at]
end

local function items_map(bag_id)
  local map = {}
  for _, it in ipairs(game.items(bag_id) or {}) do
    map[it.slot] = it
  end
  return map
end

local function item_name(id)
  local r = res.item(id)
  return r and r.name or ("#" .. tostring(id))
end

local function item_tip(it)
  if not it or not it.id then return "Empty", "" end
  local r = res.item(it.id)
  local title = r and r.name or item_name(it.id)
  local text = r and r.description or ""
  if it.count and it.count > 1 then
    text = ("Stack: %d\n%s"):format(it.count, text)
  end
  return title, text
end

local function thumb_geom(bag, scroll)
  local track = viewport_h()
  local total = display_rows(bag)
  local thumb_h = math.max(S.THUMB_MIN, math.floor(track * S.MAX_VIEW_ROWS / total + 0.5))
  local m = max_scroll_row(bag)
  local travel = math.max(0, track - thumb_h)
  local thumb_y = m > 0 and (scroll / m) * travel or 0
  return thumb_y, thumb_h, m, travel
end

local function draw_scrollbar(d, bag, scroll)
  if not scrollable(bag) then return end
  local x, track = sb_origin(), viewport_h()
  local thumb_y, thumb_h = thumb_geom(bag, scroll)
  d[#d + 1] = { type = "rect", x = x, y = 0, w = S.SBAR_W, h = track, colour = S.TRACK }
  d[#d + 1] = { type = "rect", x = x, y = 0, w = S.SBAR_W, h = track, line = 1, colour = S.EDGE_MUTED }
  d[#d + 1] = { type = "rect", x = x, y = thumb_y, w = S.SBAR_W, h = thumb_h, colour = S.GOLD }
  d[#d + 1] = { type = "rect", x = x, y = thumb_y, w = S.SBAR_W, h = thumb_h, line = 1, colour = S.EDGE }
end

local function draw_tile(d, x, y, it)
  d[#d + 1] = { type = "rect", x = x, y = y, w = S.CELL, h = S.CELL, colour = { 0, 0, 0, 90 } }
  d[#d + 1] = { type = "rect", x = x, y = y, w = S.CELL, h = S.CELL, line = 1, colour = S.EDGE_MUTED }
  local isz = S.CELL - 6
  d[#d + 1] = { type = "icon", x = x + 3, y = y + 3, size = isz, kind = "item", id = it.id }
  local title, text = item_tip(it)
  d[#d + 1] = { type = "tip", x = x, y = y, w = S.CELL, h = S.CELL, title = title, text = text,
    icon = { kind = "item", id = it.id } }
  if it.count and it.count > 1 then
    d[#d + 1] = { type = "text", x = x + S.CELL - 4, y = y + S.CELL - 15, text = tostring(it.count), size = 0.72,
      colour = S.INK, align = "right", outline = S.OUTLINE }
  end
end

local function draw_canvas(bag, scroll)
  local d = {}
  if not bag then return d end
  local pitch = S.CELL + S.GAP
  for i, it in ipairs(bag_entries(bag.id)) do
    local idx = i - 1
    local col, row = idx % S.COLS, idx // S.COLS
    if row < scroll or row >= scroll + S.MAX_VIEW_ROWS then goto continue end
    draw_tile(d, col * pitch, (row - scroll) * pitch, it)
    ::continue::
  end
  draw_scrollbar(d, bag, scroll)
  return d
end

local function signature()
  local parts = { bag_at, scroll_row }
  for _, b in ipairs(bags) do
    parts[#parts + 1] = b.id .. ":" .. (game.bag_size(b.id) or 0)
    for _, it in ipairs(game.items(b.id) or {}) do
      parts[#parts + 1] = ("%d@%d=%d"):format(b.id, it.slot, it.id) .. "x" .. (it.count or 1)
    end
  end
  return table.concat(parts, "|") .. "#" .. (dock_side or "")
end

local function slot_at(x, y, bag, scroll)
  if not bag or x >= grid_w() then return nil end
  local pitch = S.CELL + S.GAP
  local col = math.floor(x / pitch) + 1
  local row = math.floor(y / pitch) + scroll + 1
  if col < 1 or col > S.COLS or row < 1 then return nil end
  local i = (row - 1) * S.COLS + col
  local it = bag_entries(bag.id)[i]
  return it and it.slot
end

local function scrollbar_click(y, bag, scroll)
  local thumb_y, thumb_h, m, travel = thumb_geom(bag, scroll)
  if m <= 0 then return scroll end
  local page = math.max(1, math.floor(S.MAX_VIEW_ROWS / 2))
  if y < thumb_y then
    return math.max(0, scroll - page)
  end
  if y > thumb_y + thumb_h then
    return math.min(m, scroll + page)
  end
  if travel <= 0 then return scroll end
  local t = math.max(0, math.min(1, (y - thumb_h / 2) / travel))
  return math.floor(t * m + 0.5)
end

local function usable(id)
  local r = res.item(id)
  return r and r.kind == "usable"
end

local function armor_or_weapon(id)
  local r = res.item(id)
  return r and (r.kind == "armor" or r.kind == "weapon") and (r.slots or 0) ~= 0
end

local function equip_piece(bag_id, slot, id)
  local r = res.item(id)
  if not r or not game.can_wear(id) then return end
  for s = 0, 15 do
    if r.slots and r.slots & (1 << s) ~= 0 then
      actions.equip(EQUIP_SLOTS[s + 1], { bag = bag_id, index = slot })
      return
    end
  end
end

local function discard_item(bag_id, slot)
  if bag_id == 0 then
    actions.drop(slot)
    return
  end
  chat.add("Mobile UI: move the item to the inventory to discard it.")
end

local function split_item(bag_id, slot, count)
  if not count or count < 2 then return end
  local half = math.floor(count / 2)
  if half < 1 then return end
  actions.move(bag_id, slot, bag_id, half)
end

local function move_submenu(bag_id, slot, count)
  local labels, targets = {}, {}
  for _, b in ipairs(bags) do
    if b.id ~= bag_id then
      labels[#labels + 1] = b.label
      targets[#targets + 1] = b.id
    end
  end
  if #labels == 0 then return end
  ui.menu(labels, function(i)
    if not i then return end
    actions.move(bag_id, slot, targets[i], count)
  end)
end

local function context_menu(bag_id, slot, it)
  if not it or not it.id then return end
  local items = {}
  local handlers = {}
  if usable(it.id) then
    items[#items + 1] = "Use"
    handlers[#handlers + 1] = function() actions.use_slot(bag_id, slot) end
  end
  items[#items + 1] = "Discard"
  handlers[#handlers + 1] = function() discard_item(bag_id, slot) end
  if it.count and it.count > 1 then
    local r = res.item(it.id)
    local stack = r and r.stack or 1
    if stack > 1 then
      items[#items + 1] = "Split stack"
      handlers[#handlers + 1] = function() split_item(bag_id, slot, it.count) end
    end
  end
  items[#items + 1] = "Move to another bag"
  handlers[#handlers + 1] = function() move_submenu(bag_id, slot, it.count) end
  if armor_or_weapon(it.id) then
    items[#items + 1] = "Equip"
    handlers[#handlers + 1] = function() equip_piece(bag_id, slot, it.id) end
  end
  ui.menu(items, function(i)
    if not i then return end
    handlers[i]()
  end)
end

local function remember_place()
  if not ui.is_open(WIN) then return end
  local b = ui.bounds(WIN, CANVAS)
  if not b then return end
  local ps = ("%d,%d"):format(math.floor(b.x), math.floor(b.y))
  if ps == place_sig then return end
  place_sig = ps
  last_place = { x = math.floor(b.x), y = math.floor(b.y) }
  storage.account[PLACE] = last_place
  storage.save()
end

local function bag_labels()
  local out = {}
  for _, b in ipairs(bags) do out[#out + 1] = b.label end
  return out
end

local function should_show()
  if not active then return false end
  local p = game.player()
  if not p or p.name == "" then return false end
  if layout_mode() then return true end
  return bags_open
end

local function register_binds()
  if binds_registered or not binds or not binds.set then return end
  binds_registered = true
  for _, k in ipairs(BAG_KEYS) do
    binds.set(k, function()
      if not active then return end
      bags_open = not bags_open
      scroll_row = 0
      last_sig = nil
      if not bags_open and ui.is_open(WIN) then ui.close(WIN) end
    end)
  end
end

local function unregister_binds()
  if not binds_registered or not binds or not binds.unset then return end
  binds_registered = nil
  for _, k in ipairs(BAG_KEYS) do binds.unset(k) end
end

local function nudge_scroll(delta)
  local bag = current_bag()
  if not bag or not scrollable(bag) or not delta or delta == 0 then return false end
  local m = max_scroll_row(bag)
  local step = math.max(1, math.min(5, math.floor(math.abs(delta) + 0.5)))
  local row = scroll_row
  if delta > 0 then
    row = math.max(0, row - step)
  else
    row = math.min(m, row + step)
  end
  if row == scroll_row then return false end
  scroll_row = row
  last_sig = nil
  return true
end

local function pointer_on_canvas(x, y)
  if not ui.is_open(WIN) then return false end
  local b = ui.bounds(WIN, CANVAS)
  if not b then return false end
  return x >= b.x and y >= b.y and x < b.x + b.w and y < b.y + b.h
end

local function on_mouse(e)
  if not active or e.kind ~= "wheel" then return end
  if not should_show() then return end
  if not pointer_on_canvas(e.x, e.y) then return end
  if nudge_scroll(e.delta) then return true end
end

local function window_elements(bag)
  return {
    { type = "dropdown", id = BAG_PICK, label = "Bag", items = bag_labels(), at = bag_at },
    { type = "buttons", id = SORT_BTN, label = "", items = { "Sort" } },
    { type = "canvas", id = CANVAS, w = canvas_w(bag), h = viewport_h(), draw = draw_canvas(bag, scroll_row) },
  }
end

local function define_window()
  if hooked then return end
  hooked = true
  ui.on(WIN, function(_, e)
    if not active then return end
    if e.kind == "close" then
      if not layout_mode() then bags_open = false end
      last_sig = nil
      return
    end
    if e.kind == "dock" then
      dock_side = e.side
      last_sig = nil
      place_sig = nil
      return
    end
    if e.kind == "set" and e.id == BAG_PICK then
      bag_at = e.index
      scroll_row = 0
      last_sig = nil
      return
    end
    if e.kind == "press" and e.id == SORT_BTN and e.index == 1 then
      local bag = current_bag()
      if bag then actions.sort(bag.id) end
      scroll_row = 0
      last_sig = nil
      return
    end
    if e.id ~= CANVAS then return end
    local bag = current_bag()
    if e.kind == "click" and e.button == "left" and bag and e.x >= sb_origin() then
      local row = scrollbar_click(e.y, bag, scroll_row)
      if row ~= scroll_row then
        scroll_row = row
        last_sig = nil
      end
      return
    end
    if e.kind == "click" and e.button == "right" then
      local slot = slot_at(e.x, e.y, bag, scroll_row)
      if not slot then return end
      local it = items_map(bag.id)[slot]
      if it then context_menu(bag.id, slot, it) end
    end
  end)
end

local function refresh()
  refresh_bags()
  if #bags == 0 then
    ui.close(WIN)
    last_sig = nil
    return
  end
  local bag = current_bag()
  clamp_scroll()
  local sig = signature()
  local cw = canvas_w(bag)
  local els = window_elements(bag)
  define_window()
  if not ui.is_open(WIN) or cw ~= last_canvas_w or last_layout ~= WINDOW_LAYOUT then
    ui.window(WIN, {
      edge = true, grow = "up", resize = true, title = "Bags",
      elements = els,
    })
    ui.open(WIN)
    last_canvas_w = cw
    last_layout = WINDOW_LAYOUT
  else
    ui.update(WIN, BAG_PICK, { items = bag_labels(), at = bag_at })
    ui.update(WIN, CANVAS, { w = cw, h = viewport_h(), draw = draw_canvas(bag, scroll_row) })
  end
  remember_place()
  last_sig = sig
end

local function tick()
  if not active then return end
  if not should_show() then
    if ui.is_open(WIN) then ui.close(WIN) end
    last_sig = nil
    return
  end
  refresh_bags()
  local sig = signature()
  if sig == last_sig and ui.is_open(WIN) then
    remember_place()
    return
  end
  refresh()
end

local M = {}

function M.enable()
  active = true
  bags_open = false
  last_sig, place_sig, last_canvas_w, last_layout = nil, nil, nil, nil
  local place = storage.account[PLACE]
  if place and type(place.x) == "number" then last_place = place end
  register_binds()
  tick()
end

function M.disable()
  active = false
  bags_open = false
  unregister_binds()
  ui.close(WIN)
  last_sig, last_place, place_sig, dock_side, bag_at, scroll_row, last_canvas_w, last_layout =
    nil, nil, nil, nil, 1, 0, nil, nil
end

events.on("frame", tick)
events.on("item_change", function() last_sig = nil end)
events.on("item_add", function() last_sig = nil end)
events.on("item_remove", function() last_sig = nil end)
events.on("zone_change", function() last_sig = nil end)

if input and input.on_mouse then
  mouse_filter = input.on_mouse(on_mouse)
end

return M