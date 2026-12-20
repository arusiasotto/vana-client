-- Shared equip/action packet helpers for builder and lac.

local M = {}


M.H = {
  player = function() return game.player() end,
  equipment = function() return game.equipment() end,
  items = function(bag) return game.items(bag) end,
  item = function(id) return res.item(id) end,
  inject = function(data) packets.inject_out(data) end,
  now = function() return clock() end,
}

-- Equipment slots 0..15 by name.
M.SLOTS = { "main", "sub", "range", "ammo", "head", "body", "hands", "legs", "feet", "neck", "waist", "left_ear",
  "right_ear", "left_ring", "right_ring", "back" }

-- Bags by id and by name.
M.BAG_NAMES = { [0] = "inventory", "safe", "storage", "temporary", "locker", "satchel", "sack", "case", "wardrobe",
  "safe2", "wardrobe2", "wardrobe3", "wardrobe4", "wardrobe5", "wardrobe6", "wardrobe7", "wardrobe8", "recycle" }
M.BAG_IDS = {}
for id, name in pairs(M.BAG_NAMES) do M.BAG_IDS[name] = id end

-- The bags gear is worn from.
M.EQUIP_BAGS = { 0, 8, 10, 11, 12, 13, 14, 15, 16 }


local records = {}
function M.record(id)
  local r = records[id]
  if r == nil then
    r = M.H.item(id) or false
    records[id] = r
  end
  return r or nil
end

-- Augment lines by extdata (res.augments works only in the mod phase: the frame handler fills this).
M.augments = {}
local pending_augs = {}

function M.want_augments(extdata, id)
  if extdata and M.augments[extdata] == nil then pending_augs[extdata] = id or 0 end
end

-- In the mod phase: decodes what the hooks asked for, a few each frame.
function M.decode_augments()
  local n = 0
  for ext, id in pairs(pending_augs) do
    pending_augs[ext] = nil
    local ok, a = pcall(res.augments, id, ext)
    M.augments[ext] = (ok and a and a.lines) or {}
    n = n + 1
    if n >= 6 then return end
  end
end

-- Letters, digits, '-' and ',' alone, lowercased: the loose form augments are compared in.
local function loose(s)
  return (tostring(s):lower():gsub("[^%w%-,]", ""))
end

-- Every wanted augment matches a different one of the item's.
function M.augments_match(extdata, wanted, id)
  if not wanted or #wanted == 0 then return true end
  if not extdata then return false end
  local have = M.augments[extdata]
  if not have then
    M.want_augments(extdata, id)
    return false
  end
  local free = {}
  for i, a in ipairs(have) do free[i] = loose(a) end
  for _, w in ipairs(wanted) do
    local lw, found = loose(w), false
    for i, a in ipairs(free) do
      if a == lw then
        table.remove(free, i)
        found = true
        break
      end
    end
    if not found then return false end
  end
  return true
end


-- slot -> {bag, index, id, at, gen, was_bag, was_index, tries}: sent, not yet seen worn (`was_*`: what the slot held).
M.sent = {}
M.SENT_HOLD = 2
-- Sent changes the server refused (the slot still holds what it held): sent again by retry, up to RETRIES times.
-- Only those sent around a weapon skill or a shot (LandSandBoat refuses weapons and ammo while one is under way)
-- and not overtaken by a later wear: other refusals would only fail again.
M.refused = {}
M.RETRIES = 4
M.gen = 0
M.LOCK = 6
M.lock_until = -1
-- slot -> {bag, index, id}: what we last put in each slot (a piece the player put on is not in here).
M.mine = {}

-- An action going out: a weapon skill or a shot opens the window in which refusals are retried.
function M.note_action(act)
  if act and (act.category == 7 or act.category == 16) then M.lock_until = M.H.now() + M.LOCK end
end

-- Whether the piece in `slot` (as worn() gives it) is the one we put there.
function M.put_by_us(slot, w)
  local m = M.mine[slot]
  return m ~= nil and w ~= nil and m.bag == w.bag and m.index == w.index and m.id == w.id
end

function M.worn(opt)
  opt = opt or {}
  local now, eq = M.H.now(), M.H.equipment() or {}
  local out = {}
  for s = 0, 15 do
    local cur = eq[s] or {}
    local p = M.sent[s]
    if p and cur.bag == p.bag and cur.slot == p.index then
      M.sent[s], p = nil, nil
    elseif p and now - p.at > M.SENT_HOLD then
      -- Still what it held: refused. Anything else is a change the player made.
      if cur.bag == p.was_bag and cur.slot == p.was_index and p.gen == M.gen and p.at <= M.lock_until then
        M.refused[s] = p
      end
      M.sent[s], p = nil, nil
    end
    if p and not opt.actual then
      out[s] = p.index ~= 0 and { bag = p.bag, index = p.index, id = p.id } or nil
    elseif cur.id then
      out[s] = { bag = cur.bag, index = cur.slot, id = cur.id }
    end
    -- Our piece seen gone: if it comes back, the player put it on.
    local m = M.mine[s]
    if not p and m and not (cur.bag == m.bag and cur.slot == m.index and cur.id == m.id) then M.mine[s] = nil end
  end
  return out
end


local function bit(n) return 1 << n end

-- Can we wear it now: our main job's bit (or the support job's: the Vanadreams server allows it), its level, the slot
-- (races are not checked: the game refuses).
local function wearable(r, slot, p)
  if not r or not r.slots or r.slots & bit(slot) == 0 then return false end
  if p.main_job and r.jobs and r.jobs ~= 0 and r.jobs & bit(p.main_job) == 0
    and not ((p.sub_job or 0) > 0 and r.jobs & bit(p.sub_job) ~= 0) then
    return false
  end
  if r.level and p.main_level and r.level > p.main_level then return false end
  return true
end

local function named(r, name, log_names)
  if not r or not name or name == "" then return false end
  local n = name:lower()
  return (r.name and r.name:lower() == n) or (log_names and r.log_name and r.log_name:lower() == n) or false
end

-- `wants`: {[slot] = {name=, augments=, bag=, priority=, test=, remove=true}} (`test(extdata)`: a further check on the
-- item); `opt`: {log_names, bags (search order), force (ignore in-flight sends; retry manual wears)}.
-- Returns the changes, in send order: {slot, bag, index, id, priority} (index 0 takes the slot off).
local function ext_at(items, bag, index)
  for _, it in ipairs(items(bag)) do
    if it.slot == index then return it.extdata end
  end
end

local function ext_for(cur, items, owned)
  if cur and owned then
    for _, o in ipairs(owned) do
      if o.bag == cur.bag and o.index == cur.index and o.id == cur.id then return o.extdata end
    end
  end
  return cur and ext_at(items, cur.bag, cur.index)
end

function M.piece_fits(cur, w, items, opt)
  if not cur then return false end
  local r = M.record(cur.id)
  local log = opt and opt.log_names
  if not named(r, w.name, log) or (w.bag and w.bag ~= cur.bag) then return false end
  local need_ext = (w.augments and #w.augments > 0) or w.test
  local ext = need_ext and ext_for(cur, items, opt and opt.owned) or nil
  return M.augments_match(ext, w.augments, cur.id) and (not w.test or w.test(ext))
end

-- Whether what is on the character now matches `wants` (not optimistic in-flight sends).
function M.wants_met(wants, opt)
  opt = opt or {}
  local bags = {}
  local function items(bag)
    local l = bags[bag]
    if not l then
      l = M.H.items(bag) or {}
      bags[bag] = l
    end
    return l
  end
  local worn = M.worn({ actual = true })
  for slot, w in pairs(wants) do
    if w.remove then
      if worn[slot] then return false end
    elseif not M.piece_fits(worn[slot], w, items, opt) then
      return false
    end
  end
  return true
end

function M.resolve(wants, opt)
  opt = opt or {}
  -- A new wear: refusals of earlier ones are not sent again (this one decides each slot).
  M.gen = M.gen + 1
  M.refused = {}
  local p = M.H.player() or {}
  local worn = M.worn({ actual = true })
  -- Each bag read once: a read is a call into the game, and a wear runs inside the action packet's hook.
  local bags = {}
  local function items(bag)
    local l = bags[bag]
    if not l then
      l = M.H.items(bag) or {}
      bags[bag] = l
    end
    return l
  end
  local now = M.H.now()
  local out, used, left = {}, {}, {}
  local function key(bag, index) return bag * 256 + index end
  local function pending_ok(slot, w)
    if opt.force then return false end
    local pend = M.sent[slot]
    if not pend or now - pend.at > M.SENT_HOLD then return false end
    if w.remove then return pend.index == 0 end
    if pend.index == 0 then return false end
    local r = M.record(pend.id)
    if not named(r, w.name, opt.log_names) then return false end
    local need_ext = (w.augments and #w.augments > 0) or w.test
    local ext = need_ext and ext_for({ bag = pend.bag, index = pend.index, id = pend.id }, items, opt.owned) or nil
    return M.augments_match(ext, w.augments, pend.id) and (not w.test or w.test(ext))
  end
  for slot, w in pairs(wants) do
    local cur = worn[slot]
    if w.remove then
      if cur then out[#out + 1] = { slot = slot, bag = 0, index = 0, priority = w.priority or 0 } end
    elseif M.piece_fits(cur, w, items, opt) then
      used[key(cur.bag, cur.index)] = true
    elseif pending_ok(slot, w) then
      local pend = M.sent[slot]
      if pend.index ~= 0 then used[key(pend.bag, pend.index)] = true end
      if cur then used[key(cur.bag, cur.index)] = true end
    else
      left[slot] = w
    end
  end
  -- Worn items another wanted slot keeps are not taken.
  for s, c in pairs(worn) do
    if not left[s] and not wants[s] then used[key(c.bag, c.index)] = true end
  end
  if next(left) and opt.owned then
    local live_at = {}
    local function at_slot(bag, index)
      local b = live_at[bag]
      if b == nil then
        b = {}
        for _, it in ipairs(items(bag)) do
          local lock = it.locked or 0
          if lock == 0 or lock == 5 then b[it.slot] = it.id end
        end
        live_at[bag] = b
      end
      return b[index]
    end
    for slot, w in pairs(left) do
      local want_name = (w.name or ""):lower()
      for _, o in ipairs(opt.owned) do
        if (o.name or ""):lower() == want_name and not used[key(o.bag, o.index)]
          and at_slot(o.bag, o.index) == o.id then
          local r = M.record(o.id)
          if wearable(r, slot, p) and M.augments_match(o.extdata, w.augments, o.id)
            and (not w.test or w.test(o.extdata)) then
            out[#out + 1] = { slot = slot, bag = o.bag, index = o.index, id = o.id, priority = w.priority or 0 }
            used[key(o.bag, o.index)] = true
            left[slot] = nil
            break
          end
        end
      end
    end
  end
  if next(left) then
    for _, bag in ipairs(opt.bags or M.EQUIP_BAGS) do
      for _, it in ipairs(items(bag)) do
        local lock = it.locked or 0
        if (lock == 0 or lock == 5) and not used[key(bag, it.slot)] then
          local r = M.record(it.id)
          for slot, w in pairs(left) do
            if named(r, w.name, opt.log_names) and (not w.bag or w.bag == bag) and wearable(r, slot, p)
              and M.augments_match(it.extdata, w.augments, it.id) and (not w.test or w.test(it.extdata)) then
              out[#out + 1] = { slot = slot, bag = bag, index = it.slot, id = it.id, priority = w.priority or 0 }
              used[key(bag, it.slot)] = true
              left[slot] = nil
              break
            end
          end
        end
        if not next(left) then break end
      end
      if not next(left) then break end
    end
  end
  table.sort(out, function(a, b)
    if a.priority ~= b.priority then return a.priority > b.priority end
    return a.slot < b.slot
  end)
  return out, left
end


function M.equip_packet(c)
  return packets.build(0x050, string.pack("BBBB", c.index, c.slot, c.bag, 0))
end

-- Same shape as the client's /equipset: count then each change {index, slot, bag, 0} (not sixteen fixed slots).
function M.equipset_packet(list)
  local body = { string.pack("BBBB", #list, 0, 0, 0) }
  for _, c in ipairs(list) do
    body[#body + 1] = string.pack("BBBB", c.index, c.slot, c.bag, 0)
  end
  return packets.build(0x051, table.concat(body))
end

-- The changes as packets: one equipset (`style` "set"), single equips ("single"), or single ones up to `max`
-- pieces and an equipset above ("auto"). Each sent piece is remembered as worn.
function M.packets(list, style, max)
  local out = {}
  if #list == 0 then return out end
  if style == "set" or (style == "auto" and #list > (max or 2)) then
    out[1] = M.equipset_packet(list)
  else
    for _, c in ipairs(list) do out[#out + 1] = M.equip_packet(c) end
  end
  local now, eq = M.H.now(), M.H.equipment() or {}
  for _, c in ipairs(list) do
    local cur = eq[c.slot] or {}
    M.sent[c.slot] = { bag = c.bag, index = c.index, id = c.id, at = now, gen = M.gen, was_bag = cur.bag,
      was_index = cur.slot, tries = c.tries or 0 }
    M.mine[c.slot] = c.index ~= 0 and { bag = c.bag, index = c.index, id = c.id } or nil
  end
  return out
end

-- The changes the server refused, sent again one by one (a piece no longer where it was is dropped).
function M.retry()
  M.worn()
  local again = {}
  for s, p in pairs(M.refused) do
    if p.tries < M.RETRIES and M.sent[s] == nil then
      local there = p.index == 0
      for _, it in ipairs(p.index ~= 0 and M.H.items(p.bag) or {}) do
        if it.slot == p.index and it.id == p.id then there = true break end
      end
      if there then again[#again + 1] = { slot = s, bag = p.bag, index = p.index, id = p.id, tries = p.tries + 1 } end
    end
  end
  M.refused = {}
  if #again > 0 then M.send(M.packets(again, "single")) end
  return #again
end

function M.send(pkts)
  for _, d in ipairs(pkts) do M.H.inject(d) end
end


-- c2s 0x01A: target @4, its index @8, category @0x0a, param @0x0c; c2s 0x037: target @4, its index @0x0c, the item's
-- index @0x0e and bag @0x10.
function M.parse_action(p)
  local d = p.data
  if p.id == 0x01A and #d >= 0x10 then
    local target, tindex, cat, param = string.unpack("<I4I2I2I4", d, 5)
    if cat == 3 or cat == 7 or cat == 9 or cat == 16 then
      return { packet = d, kind = "action", category = cat, param = param, target = target, tindex = tindex }
    end
  elseif p.id == 0x037 and #d >= 0x14 then
    local target = string.unpack("<I4", d, 5)
    local tindex = string.unpack("<I2", d, 0x0c + 1)
    local index = string.unpack("B", d, 0x0e + 1)
    local bag = string.unpack("<I4", d, 0x10 + 1)
    return { packet = d, kind = "item", category = 0, bag = bag, index = index, target = target, tindex = tindex }
  end
end

-- The action's packet aimed at another target (id, index).
function M.retarget(act, id, index)
  local d = act.packet
  if act.kind == "item" then
    act.packet = d:sub(1, 4) .. string.pack("<I4", id) .. d:sub(9, 12) .. string.pack("<I2", index) .. d:sub(15)
  else
    act.packet = d:sub(1, 4) .. string.pack("<I4I2", id, index) .. d:sub(11)
  end
  act.target, act.tindex = id, index
end

-- The action's name-table id for res: spells as sent, weapon skills as sent, abilities 0x200 on.
function M.res_id(act)
  if act.category == 9 then return act.param + 0x200 end
  return act.param
end

-- Every item name a profile's sets hold: tables walked for slot keys (`slot_of`), each value a name or a table with
-- `name` / `Name`; nested sets followed once each.
function M.set_names(root, slot_of)
  local out, seen, found = {}, {}, {}
  local function walk(t)
    if type(t) ~= "table" or seen[t] then return end
    seen[t] = true
    for k, v in pairs(t) do
      if slot_of(k) then
        local n = type(v) == "string" and v or (type(v) == "table" and (rawget(v, "name") or rawget(v, "Name")))
        local l = type(n) == "string" and n:lower() or ""
        if l ~= "" and l ~= "empty" and l ~= "remove" and l ~= "ignore" and l ~= "displaced" and not found[l] then
          found[l] = true
          out[#out + 1] = n
        end
      elseif type(v) == "table" then
        walk(v)
      end
    end
  end
  walk(root)
  table.sort(out)
  return out
end

return M
