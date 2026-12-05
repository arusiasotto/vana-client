-- Bags manager: one tab per available bag, item icons in a grid with stack counts, right-click actions.

local S = require("modules.bags.style")

local WIN, CANVAS, TABS = "mui_bags", "grid", "tabs"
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
local tab_at = 1
local bags = {}       -- { id, label } available now
local last_sig
local last_place
local place_sig
local dock_side
local function layout_mode()
  return settings.get("layout_all_panels")
end

local function grid_w()
  return S.COLS * (S.CELL + S.GAP) - S.GAP
end

local function rows_for(size)
  return math.max(1, math.ceil(size / S.COLS))
end

local function grid_h(size)
  return rows_for(size) * (S.CELL + S.GAP) - S.GAP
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
  if tab_at > #bags then tab_at = math.max(1, #bags) end
end

local function current_bag()
  return bags[tab_at]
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

local function draw_grid(bag)
  local d = {}
  if not bag then return d end
  local by_slot = items_map(bag.id)
  for slot = 1, bag.size do
    local idx = slot - 1
    local col, row = idx % S.COLS, idx // S.COLS
    local x, y = col * (S.CELL + S.GAP), row * (S.CELL + S.GAP)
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
        d[#d + 1] = { type = "text", x = x + S.CELL - 4, y = y + S.CELL - 13, text = tostring(it.count), size = 0.68,
          colour = S.INK, align = "right", outline = S.OUTLINE }
      end
    end
  end
  return d
end

local function signature()
  local parts = { tab_at }
  for _, b in ipairs(bags) do
    parts[#parts + 1] = b.id .. ":" .. (game.bag_size(b.id) or 0)
    for _, it in ipairs(game.items(b.id) or {}) do
      parts[#parts + 1] = ("%d@%d=%d"):format(b.id, it.slot, it.id) .. "x" .. (it.count or 1)
    end
  end
  return table.concat(parts, "|") .. "#" .. (dock_side or "")
end

local function slot_at(x, y, bag)
  if not bag then return nil end
  local col = math.floor(x / (S.CELL + S.GAP)) + 1
  local row = math.floor(y / (S.CELL + S.GAP)) + 1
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

local function tab_labels()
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
    if e.kind == "set" and e.id == TABS then
      tab_at = e.index
      last_sig = nil
      return
    end
    if e.id ~= CANVAS then return end
    local bag = current_bag()
    if e.kind == "click" and e.button == "right" then
      local slot = slot_at(e.x, e.y, bag)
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
  local sig = signature()
  local gh = grid_h(bag.size)
  define_window()
  if not ui.is_open(WIN) then
    ui.window(WIN, {
      edge = true, grow = "up", resize = true, title = "Bags",
      elements = {
        { type = "tabs", id = TABS, items = tab_labels(), at = tab_at },
        { type = "canvas", id = CANVAS, w = grid_w(), h = gh, draw = draw_grid(bag) },
      },
    })
    ui.open(WIN)
  else
    ui.update(WIN, TABS, { items = tab_labels(), at = tab_at })
    ui.update(WIN, CANVAS, { h = gh, draw = draw_grid(bag) })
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
  last_sig, last_place, place_sig, dock_side, tab_at = nil, nil, nil, nil, 1
end

events.on("frame", tick)
events.on("item_change", function() last_sig = nil end)
events.on("item_add", function() last_sig = nil end)
events.on("item_remove", function() last_sig = nil end)
events.on("zone_change", function() last_sig = nil end)

return M