-- Organize tools: options window, progress UI, wardrobe gear defrag, stack & sort.

local Cat = require("modules.bags.categories")

local WIN, GAUGE, MSG = "mui_bags_organize", "p", "msg"
local MENU, MENU_BTN = "mui_bags_organize_menu", "pick"
local GAP = 0.35
local PACK_VER = "0.1.32"
local YIELD_EVERY = 48

local WARDROBES = { 8, 10, 11, 12, 13, 14, 15, 16 }
local FIELD_HOLD = { 0, 5, 6, 7 }
local FIELD_CONSUMABLE = { 5, 6, 7 }
local MOG_STORAGE = { 1, 9, 2, 4 }

local WARDROBE_BAG, FIELD_BAG, MOG_BAG = {}, {}, {}
for _, w in ipairs(WARDROBES) do WARDROBE_BAG[w] = true end
for _, b in ipairs(FIELD_CONSUMABLE) do FIELD_BAG[b] = true end
for _, b in ipairs(MOG_STORAGE) do MOG_BAG[b] = true end
local EQUIP_SLOTS = { "main", "sub", "range", "ammo", "head", "body", "hands", "legs", "feet", "neck", "waist",
  "left_ear", "right_ear", "left_ring", "right_ring", "back" }

local busy
local cancel
local prog_hooked
local menu_hooked
local pending_reachable
local pending_ids
local pending_done

local function is_wardrobe(bag)
  return WARDROBE_BAG[bag] == true
end

local function is_gear(id)
  local r = res.item(id)
  return r and (r.kind == "armor" or r.kind == "weapon") and (r.slots or 0) ~= 0
end

local function worn()
  local out = {}
  for _, e in pairs(game.equipment() or {}) do
    if e.bag and e.slot then out[e.bag .. ":" .. e.slot] = true end
  end
  return out
end

local function movable(bag, slot, w)
  return w[bag .. ":" .. slot] == nil
end

local function primary_slot(slots)
  if not slots or slots == 0 then return 99 end
  for s = 0, 15 do
    if slots & (1 << s) ~= 0 then return s end
  end
  return 99
end

local function gear_key(id)
  local r = res.item(id)
  if not r then return { 9, 0, 0, 0, id } end
  local kind_i = r.kind == "weapon" and 0 or (r.kind == "armor" and 1 or 2)
  if r.kind == "weapon" then
    return { kind_i, r.skill or 0, r.type or 0, -(r.level or 0), r.name or "", id }
  end
  return { kind_i, primary_slot(r.slots), r.type or 0, -(r.level or 0), r.name or "", id }
end

local function cmp_key(a, b)
  for i = 1, #a do
    local x, y = a[i], b[i]
    if x ~= y then return x < y end
  end
  return false
end

local function set_status(line)
  ui.update(WIN, MSG, { text = line or "" })
end

local function set_bar(frac, working)
  local v = math.max(0, math.min(1, frac))
  local pct = working and math.min(99, math.floor(v * 100 + 0.5)) or 100
  ui.update(WIN, GAUGE, {
    value = working and v or 1,
    text = working and (pct .. "%") or "Done",
  })
end

local function make_progress(estimate)
  local step, total = 0, math.max(30, estimate)
  local function tick(msg)
    step = step + 1
    total = math.max(total, step + math.max(15, math.floor(step * 0.5)))
    set_bar(step / total, true)
    set_status(msg)
  end
  local function finish(msg)
    set_bar(1, false)
    set_status(msg or "Finished.")
  end
  return tick, finish
end

local function open_progress(title)
  if not ui.is_open(WIN) then
    ui.window(WIN, {
      modal = true,
      title = title or "Organizing",
      elements = {
        { type = "text", id = MSG, text = "Starting…", dim = true },
        { type = "gauge", id = GAUGE, label = "Progress", value = 0, text = "0%", kind = "hp" },
      },
    })
    ui.open(WIN)
  end
end

local function close_progress()
  ui.close(WIN)
end

local function define_prog_hooks()
  if prog_hooked then return end
  prog_hooked = true
  ui.on(WIN, function(_, e)
    if e.kind == "close" then cancel = true end
  end)
end

local function bag_has_room(bag, reachable)
  if not reachable(bag) then return false end
  local size = game.bag_size(bag) or 0
  return size > #game.items(bag)
end

local function first_bag_with_room(order, reachable)
  for _, bag in ipairs(order) do
    if bag_has_room(bag, reachable) then return bag end
  end
end

local yield_scan
local function reset_yield()
  yield_scan = 0
end

local function maybe_yield()
  yield_scan = yield_scan + 1
  if yield_scan >= YIELD_EVERY then
    yield_scan = 0
    sleep(0)
  end
end

-- id_in_bag[id][bag] = stack count; group_in_bag[bag][group_cat] = true
local function build_pack_index(bags, reachable)
  local id_in_bag, group_in_bag = {}, {}
  reset_yield()
  for _, bag in ipairs(bags) do
    if is_wardrobe(bag) or not reachable(bag) then goto skip_bag end
    for _, it in ipairs(game.items(bag)) do
      local id = it.id
      local by_bag = id_in_bag[id]
      if not by_bag then
        by_bag = {}
        id_in_bag[id] = by_bag
      end
      by_bag[bag] = (by_bag[bag] or 0) + math.max(it.count or 1, 1)
      local gcat = Cat.group_cat(id)
      if gcat then
        local bg = group_in_bag[bag]
        if not bg then
          bg = {}
          group_in_bag[bag] = bg
        end
        bg[gcat] = true
      end
      maybe_yield()
    end
    ::skip_bag::
  end
  return id_in_bag, group_in_bag
end

-- Pick one home bag per lane: prefer where this id already stacks, else same group, else first free slot.
local function dest_bag_for_item(id, lane, reachable, id_in_bag, group_in_bag)
  local order = lane == "field" and FIELD_CONSUMABLE or Cat.mog_dest_order(id)
  local by_bag = id_in_bag[id]
  local best_id_bag, best_id_n = nil, 0
  for _, bag in ipairs(order) do
    if not reachable(bag) then goto skip_order end
    local n = by_bag and by_bag[bag] or 0
    if n > best_id_n then
      best_id_n, best_id_bag = n, bag
    end
    ::skip_order::
  end
  if best_id_bag and bag_has_room(best_id_bag, reachable) then return best_id_bag end
  local gcat = Cat.group_cat(id)
  if gcat then
    for _, bag in ipairs(order) do
      if reachable(bag) and group_in_bag[bag] and group_in_bag[bag][gcat] and bag_has_room(bag, reachable) then
        return bag
      end
    end
  end
  return first_bag_with_room(order, reachable)
end

local function consumable_dest_reachable(reachable)
  for _, b in ipairs(FIELD_CONSUMABLE) do
    if reachable(b) then return true end
  end
end

local function mog_dest_reachable(reachable)
  for _, b in ipairs(MOG_STORAGE) do
    if reachable(b) then return true end
  end
end

local function should_pack_move(from_bag, id, reachable, id_in_bag, group_in_bag)
  local lane = Cat.pack_lane(id)
  if not lane or not reachable(from_bag) then return false end
  local dest = dest_bag_for_item(id, lane, reachable, id_in_bag, group_in_bag)
  if not dest or from_bag == dest then return false end
  if from_bag == 0 then
    return lane == "field" and consumable_dest_reachable(reachable) or mog_dest_reachable(reachable)
  end
  if lane == "field" then return FIELD_BAG[from_bag] ~= nil end
  return MOG_BAG[from_bag] ~= nil
end

local function find_slot(bag, slot)
  for _, it in ipairs(game.items(bag)) do
    if it.slot == slot then return true end
  end
end

local function move_one(from_bag, slot, to_bag, count)
  if count then
    actions.move(from_bag, slot, to_bag, count)
  else
    actions.move(from_bag, slot, to_bag)
  end
  sleep(GAP)
end

local function move_to_bag(from_bag, slot, to_bag)
  if not find_slot(from_bag, slot) then return false end
  move_one(from_bag, slot, to_bag)
  return not find_slot(from_bag, slot)
end

local function sort_bag_ids(ids, reachable)
  for _, bag in ipairs(ids) do
    if cancel then return end
    if reachable(bag) and not is_wardrobe(bag) then
      actions.sort(bag)
      sleep(GAP)
    end
  end
end

local function collect_pack_moves(bags, reachable, w, id_in_bag, group_in_bag)
  local stash = {}
  reset_yield()
  for _, bag in ipairs(bags) do
    if is_wardrobe(bag) then goto skip_bag end
    for _, it in ipairs(game.items(bag)) do
      if it.locked ~= 0 or not movable(bag, it.slot, w) then goto skip_it end
      if not should_pack_move(bag, it.id, reachable, id_in_bag, group_in_bag) then goto skip_it end
      local lane = Cat.pack_lane(it.id)
      local pri = bag == 0 and 0 or 1
      stash[#stash + 1] = {
        id = it.id,
        bag = bag,
        slot = it.slot,
        dest = dest_bag_for_item(it.id, lane, reachable, id_in_bag, group_in_bag),
        key = Cat.sort_key(it.id),
        bucket = lane,
        pri = pri,
      }
      maybe_yield()
      ::skip_it::
    end
    ::skip_bag::
  end
  maybe_yield()
  table.sort(stash, function(a, b)
    if a.pri ~= b.pri then return a.pri < b.pri end
    if a.id ~= b.id then return a.id < b.id end
    return cmp_key(a.key, b.key)
  end)
  return stash
end

local function run_pack_moves(bags, reachable, w, tick)
  sort_bag_ids(FIELD_CONSUMABLE, reachable)
  sort_bag_ids(MOG_STORAGE, reachable)
  local id_in_bag, group_in_bag = build_pack_index(bags, reachable)
  local stash = collect_pack_moves(bags, reachable, w, id_in_bag, group_in_bag)
  local moved = 0
  reset_yield()
  for _, s in ipairs(stash) do
    if cancel then return moved end
    local dest = s.dest
    if not dest then goto next_stash end
    w = worn()
    if movable(s.bag, s.slot, w) and move_to_bag(s.bag, s.slot, dest) then
      moved = moved + 1
      if s.bucket == "field" then
        tick("Moving consumables to Satchel/Sack/Case…")
      else
        tick("Moving items to Mog storage…")
      end
    end
    maybe_yield()
    ::next_stash::
  end
  return moved
end

local function sort_bags_in_order(bags, reachable, tick, msg)
  local done = {}
  local function sort_one(bag)
    if cancel or done[bag] or not reachable(bag) or is_wardrobe(bag) then return end
    done[bag] = true
    actions.sort(bag)
    sleep(GAP)
    tick(msg or "Sorting bags…")
  end
  for _, bag in ipairs(FIELD_CONSUMABLE) do sort_one(bag) end
  for _, bag in ipairs(MOG_STORAGE) do sort_one(bag) end
  for _, bag in ipairs(bags) do
    if bag ~= 0 then sort_one(bag) end
  end
  sort_one(0)
end

local function inventory_pack_leftovers(reachable, w, id_in_bag, group_in_bag)
  local use, store, need_mog = 0, 0, 0
  reset_yield()
  for _, it in ipairs(game.items(0) or {}) do
    if it.locked ~= 0 or not movable(0, it.slot, w) then goto cont end
    local lane = Cat.pack_lane(it.id)
    if lane == "field" then
      if should_pack_move(0, it.id, reachable, id_in_bag, group_in_bag) then use = use + 1 end
    elseif not lane then
      goto cont
    elseif not mog_dest_reachable(reachable) then
      need_mog = need_mog + 1
    elseif should_pack_move(0, it.id, reachable, id_in_bag, group_in_bag) then
      store = store + 1
    end
    maybe_yield()
    ::cont::
  end
  return use, store, need_mog
end

local function pack_leftover_message(reachable, w, bags)
  local id_in_bag, group_in_bag = build_pack_index(bags or { 0 }, reachable)
  local use, store, need_mog = inventory_pack_leftovers(reachable, w, id_in_bag, group_in_bag)
  if use + store + need_mog == 0 then
    return ("Mobile UI v%s: inventory cleared; consumables in field bags, rest in Mog storage."):format(PACK_VER)
  end
  local parts = {}
  if use > 0 then parts[#parts + 1] = ("%d consumable(s); Satchel/Sack/Case full"):format(use) end
  if store > 0 then parts[#parts + 1] = ("%d item(s); Mog Safe/Storage/Locker full"):format(store) end
  if need_mog > 0 then parts[#parts + 1] = ("%d non-usable(s); need Mog House for storage"):format(need_mog) end
  return ("Mobile UI v%s: could not move everything — %s."):format(PACK_VER, table.concat(parts, "; "))
end

local function reachable_list(reachable, ids)
  local out = {}
  for _, id in ipairs(ids) do
    if reachable(id) then out[#out + 1] = id end
  end
  return out
end

local function wardrobe_index(bag)
  for i, w in ipairs(WARDROBES) do
    if w == bag then return i end
  end
end

local function wardrobe_free(bag)
  local size = game.bag_size(bag) or 0
  return math.max(0, size - #game.items(bag))
end

-- Staging while clearing wardrobe k: later wardrobes first, then earlier, field bags last.
local function staging_dest(reachable, from_bag, packing_index)
  local best_bag, best_free = nil, 0
  local function consider(bag)
    if bag == from_bag or not reachable(bag) or not is_wardrobe(bag) then return end
    local free = wardrobe_free(bag)
    if free > best_free then
      best_free, best_bag = free, bag
    end
  end
  if packing_index then
    for i = packing_index + 1, #WARDROBES do
      consider(WARDROBES[i])
    end
    for i = 1, packing_index - 1 do
      consider(WARDROBES[i])
    end
  else
    for _, bag in ipairs(WARDROBES) do
      consider(bag)
    end
  end
  if best_bag then return best_bag end
  for _, bag in ipairs(FIELD_HOLD) do
    if reachable(bag) and wardrobe_free(bag) > 0 then
      return bag
    end
  end
end

local function collect_gear(bags, w, only_bag_filter)
  local gear = {}
  for _, bag in ipairs(bags) do
    if only_bag_filter and not only_bag_filter(bag) then goto skip_b end
    for _, it in ipairs(game.items(bag)) do
      if it.locked == 0 and movable(bag, it.slot, w) and is_gear(it.id) then
        gear[#gear + 1] = { bag = bag, slot = it.slot, id = it.id, key = gear_key(it.id) }
      end
    end
    ::skip_b::
  end
  table.sort(gear, function(a, b) return cmp_key(a.key, b.key) end)
  return gear
end

local function next_gear_from(list, packing_index, target_W)
  for _, g in ipairs(list) do
    local wi = wardrobe_index(g.bag)
    if (not wi or wi >= packing_index) and g.bag ~= target_W then
      return g
    end
  end
end

local function progress_label(g)
  if not g then return "Packing wardrobes…" end
  if g.key[1] == 0 then return "Packing weapons (type, then level)…" end
  if g.key[1] == 1 then return "Packing armor (slot, then level)…" end
  return "Packing equipment…"
end

local function estimate_gear_sort_steps(bags, reachable)
  local w = worn()
  local gear, ward_items = 0, 0
  local wards = 0
  for _, W in ipairs(WARDROBES) do
    if reachable(W) then wards = wards + 1 end
  end
  for _, bag in ipairs(bags) do
    for _, it in ipairs(game.items(bag)) do
      if it.locked ~= 0 or not movable(bag, it.slot, w) then goto skip end
      if is_gear(it.id) then gear = gear + 1 end
      if is_wardrobe(bag) then ward_items = ward_items + 1 end
      ::skip::
    end
  end
  return gear * 3 + ward_items + wards * 24 + 32
end

local function snapshot_equipment()
  local saved = {}
  for slot = 0, 15 do
    local e = (game.equipment() or {})[slot]
    if e and e.id then saved[EQUIP_SLOTS[slot + 1]] = e.id end
  end
  return saved
end

local function unequip_all(tick)
  for slot = 0, 15 do
    if cancel then return false end
    if (game.equipment() or {})[slot] then
      actions.unequip(slot)
      sleep(GAP)
      if tick then tick("Unequipping gear…") end
    end
  end
  return not cancel
end

local function restore_equipment(saved, tick)
  for slot = 0, 15 do
    if cancel then return false end
    local name = EQUIP_SLOTS[slot + 1]
    local id = saved[name]
    if id then
      actions.equip(name, id)
      sleep(GAP)
      if tick then tick("Re-equipping…") end
    end
  end
  return not cancel
end

local function estimate_stack_sort_steps(bags)
  local w = worn()
  local items = 0
  for _, bag in ipairs(bags) do
    for _, it in ipairs(game.items(bag)) do
      if it.locked == 0 and movable(bag, it.slot, w) then items = items + 1 end
    end
  end
  return items * 2 + #bags * 4
end

local function clear_wardrobe(W, packing_index, reachable, tick)
  while not cancel do
    local w = worn()
    local it
    for _, candidate in ipairs(game.items(W)) do
      if candidate.locked == 0 and movable(W, candidate.slot, w) then
        it = candidate
        break
      end
    end
    if not it then return true end
    local dest
    if is_gear(it.id) then
      dest = staging_dest(reachable, W, packing_index)
    else
      dest = nil
      for _, bag in ipairs(FIELD_HOLD) do
        if reachable(bag) and wardrobe_free(bag) > 0 then
          dest = bag
          break
        end
      end
    end
    if not dest then
      chat.add("Mobile UI: stopped — no space to empty wardrobe (free wardrobe slots).")
      return false
    end
    move_one(W, it.slot, dest)
    tick("Emptying wardrobe for repack…")
  end
  return false
end

local function fill_wardrobe(W, packing_index, reachable, bags, tick)
  local cap = game.bag_size(W) or 0
  local gear_list
  while not cancel and #game.items(W) < cap do
    local w = worn()
    if not gear_list then gear_list = collect_gear(bags, w, nil) end
    local g = next_gear_from(gear_list, packing_index, W)
    if not g then return end
    if not find_slot(g.bag, g.slot) or not movable(g.bag, g.slot, w) then return end
    move_one(g.bag, g.slot, W)
    gear_list = nil
    tick(progress_label(g))
  end
end

local M = {}

function M.running()
  return busy
end

function M.stop()
  cancel = true
end

-- Runs synchronously from the menu button (keeps the actions permission through sleep).
local function run_job(title, work)
  if busy then return end
  busy = true
  cancel = false
  define_prog_hooks()
  open_progress(title)
  local ok, err = pcall(work)
  if not ok then
    chat.add("Mobile UI: " .. tostring(err))
  end
  close_progress()
  busy = false
  if pending_done then pending_done() end
end

local function job_sort_gear(reachable, all_bag_ids)
  local bags = reachable_list(reachable, all_bag_ids)
  if #bags == 0 then
    chat.add("Mobile UI: no bags available.")
    return
  end
  local tick, finish = make_progress(estimate_gear_sort_steps(bags, reachable))
  local saved = snapshot_equipment()

  ui.update(WIN, MSG, { text = "Unequipping worn gear…" })
  if not unequip_all(tick) then
    finish("Cancelled.")
    chat.add("Mobile UI: sort gear cancelled.")
    return
  end

  local stopped = false
  for packing_index, W in ipairs(WARDROBES) do
    if cancel then
      stopped = true
      break
    end
    if not reachable(W) then goto next_ward end
    ui.update(WIN, MSG, { text = ("Wardrobe %d: emptying…"):format(packing_index) })
    if not clear_wardrobe(W, packing_index, reachable, tick) then
      stopped = true
      break
    end
    ui.update(WIN, MSG, { text = ("Wardrobe %d: packing…"):format(packing_index) })
    fill_wardrobe(W, packing_index, reachable, bags, tick)
    ::next_ward::
  end

  ui.update(WIN, MSG, { text = "Re-equipping…" })
  restore_equipment(saved, tick)

  if cancel then
    finish("Cancelled.")
    chat.add("Mobile UI: sort gear cancelled (equipment restored).")
  elseif stopped then
    finish("Stopped.")
    chat.add("Mobile UI: sort gear stopped — no space or cancelled (equipment restored).")
  else
    finish("Finished.")
    chat.add("Mobile UI: wardrobe gear sorted and equipment restored.")
  end
end

local function job_stack_sort(reachable, all_bag_ids)
  local bags = reachable_list(reachable, all_bag_ids)
  if #bags == 0 then return end
  local tick, finish = make_progress(estimate_stack_sort_steps(bags))

  set_bar(0, true)
  set_status("Sorting bags before packing…")
  sort_bags_in_order(bags, reachable, tick, "Sorting before pack…")
  if cancel then
    finish("Cancelled.")
    chat.add("Mobile UI: stack & sort cancelled.")
    return
  end

  for round = 1, 20 do
    local moved = run_pack_moves(bags, reachable, worn(), tick)
    if cancel then
      finish("Cancelled.")
      chat.add("Mobile UI: stack & sort cancelled.")
      return
    end
    if moved == 0 then break end
    set_status(("Pack round %d — sorting…"):format(round))
    sort_bags_in_order(bags, reachable, tick, "Sorting after pack…")
  end

  sort_bags_in_order(bags, reachable, tick, "Final sort…")

  if cancel then
    finish("Cancelled.")
    chat.add("Mobile UI: stack & sort cancelled.")
  else
    finish("Finished.")
    chat.add(pack_leftover_message(reachable, worn(), bags))
  end
end

local function start_job(which)
  ui.close(MENU)
  local r, ids = pending_reachable, pending_ids
  if which == "gear" then
    run_job("Sort gear", function() job_sort_gear(r, ids) end)
  elseif which == "stacks" then
    run_job("Stack & sort", function() job_stack_sort(r, ids) end)
  elseif pending_done then
    pending_done()
  end
end

local function define_menu_hooks()
  if menu_hooked then return end
  menu_hooked = true
  ui.on(MENU, function(_, e)
    if e.kind == "close" then
      if pending_done then pending_done() end
      return
    end
    if e.kind == "press" and e.id == MENU_BTN then
      if e.index == 1 then start_job("gear")
      elseif e.index == 2 then start_job("stacks")
      else
        ui.close(MENU)
        if pending_done then pending_done() end
      end
    end
  end)
end

function M.open_menu(reachable, all_bag_ids, on_done)
  if busy then return end
  pending_reachable, pending_ids, pending_done = reachable, all_bag_ids, on_done
  define_menu_hooks()
  ui.window(MENU, {
    modal = true,
    title = "Organize",
    help = "Sort gear empties each wardrobe in turn and repacks from sort order (weapons, then armor); overflow uses other wardrobes before inventory. Stack & sort moves and merges: same item id goes to one bag; abjurations, shards, clusters, job cards (P./M.), and i119 stones group together; usable → field bags; other non-equipment → Mog storage (equipment stays in inventory); retail sort after each round.",
    elements = {
      { type = "text", id = "hint", text = "Only reachable bags are touched (Mog storage in a Mog House, wardrobes you own, and so on). Equipped and locked items stay put.", dim = true },
      { type = "buttons", id = MENU_BTN, label = "", items = { "Sort gear", "Stack & sort", "Cancel" } },
    },
  })
  ui.open(MENU)
end

return M