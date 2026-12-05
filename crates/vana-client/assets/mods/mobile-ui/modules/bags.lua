-- Bags manager: bag picker, item icons in a hotbar-sized grid, scroll when tall, right-click actions.

local S = require("modules.bags.style")

local WIN, CANVAS, BAG_PICK, SCROLL = "mui_bags", "grid", "bag", "scroll"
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
local scroll_slider

local function layout_mode()
  return settings.get("layout_all_panels")
end

local function grid_w()
  return S.COLS * (S.CELL + S.GAP) - S.GAP
end

local function rows_for(size)
  return math.max(1, math.ceil(size / S.COLS))
end

local function viewport_h()
  return S.MAX_VIEW_ROWS * (S.CELL + S.GAP) - S.GAP
end

local function max_scroll_row(size)
  return math.max(0, rows_for(size) - S.MAX_VIEW_ROWS)
end

local function clamp_scroll()
  local bag = bags[bag_at]
  if not bag then
    scroll_row = 0
    return
  end
  local m = max_scroll_row(bag.size)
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

local function draw_grid(bag, scroll)
  local d = {}
  if not bag then return d end
  local by_slot = items_map(bag.id)
  local pitch = S.CELL + S.GAP
  for slot = 1, bag.size do
    local idx = slot - 1
    local col, row = idx % S.COLS, idx // S.COLS
    if row < scroll or row >= scroll + S.MAX_VIEW_ROWS then goto continue end
    local y = (row - scroll) * pitch
    local x = col * pitch
    d[#d + 1] = { type = "rect", x = x, y = y, w = S.CELL, h = S.CELL, colour = { 0, 0, 0, 90 } }
    d[#d + 1] = { type = "rect", x = x, y = y, w = S.CELL, h = S.CELL, line = 1, colour = S.EDGE_MUTED }
    local it = by_slot[slot]
    if it and it.id then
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
    ::continue::
  end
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
  if not bag then return nil end
  local pitch = S.CELL + S.GAP
  local col = math.floor(x / pitch) + 1
  local row = math.floor(y / pitch) + scroll + 1
  if col < 1 or col > S.COLS or row < 1 then return nil end
  local slot = (row - 1) * S.COLS + col
  if slot < 1 or slot > bag.size then return nil end
  return slot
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
  if not ui.native or not ui.native.windows then return false end
  local ok, wins = pcall(ui.native.windows)
  if not ok or not wins then return false end
  for _, name in ipairs(wins) do
    if name == "items" then return true end
  end
  return false
end

local function window_elements(bag)
  local els = {
    { type = "dropdown", id = BAG_PICK, label = "Bag", items = bag_labels(), at = bag_at },
    { type = "canvas", id = CANVAS, w = grid_w(), h = viewport_h(), draw = draw_grid(bag, scroll_row) },
  }
  local m = max_scroll_row(bag.size)
  if m > 0 then
    els[#els + 1] = { type = "slider", id = SCROLL, label = "Scroll", steps = m + 1, at = scroll_row + 1, shown = "" }
  end
  return els
end

local function define_window()
  if hooked then return end
  hooked = true
  ui.on(WIN, function(_, e)
    if not active then return end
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
    if e.kind == "set" and e.id == SCROLL then
      scroll_row = math.max(0, (e.index or 1) - 1)
      last_sig = nil
      return
    end
    if e.id ~= CANVAS then return end
    local bag = current_bag()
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
  local want_scroll = max_scroll_row(bag.size) > 0
  local els = window_elements(bag)
  define_window()
  if not ui.is_open(WIN) or want_scroll ~= scroll_slider then
    ui.window(WIN, {
      edge = true, grow = "up", resize = true, title = "Bags",
      elements = els,
    })
    ui.open(WIN)
    scroll_slider = want_scroll
  else
    ui.update(WIN, BAG_PICK, { items = bag_labels(), at = bag_at })
    ui.update(WIN, CANVAS, { w = grid_w(), h = viewport_h(), draw = draw_grid(bag, scroll_row) })
    if want_scroll then
      ui.update(WIN, SCROLL, { steps = max_scroll_row(bag.size) + 1, at = scroll_row + 1 })
    end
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
  last_sig, place_sig = nil, nil
  local place = storage.account[PLACE]
  if place and type(place.x) == "number" then last_place = place end
  tick()
end

function M.disable()
  active = false
  ui.close(WIN)
  last_sig, last_place, place_sig, dock_side, bag_at, scroll_row, scroll_slider = nil, nil, nil, nil, 1, 0, nil
end

events.on("frame", tick)
events.on("item_change", function() last_sig = nil end)
events.on("item_add", function() last_sig = nil end)
events.on("item_remove", function() last_sig = nil end)
events.on("zone_change", function() last_sig = nil end)

return M