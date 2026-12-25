-- Dynamis GPS: the guide goes to the nearest time extension not got (its key item held or its monster defeated drops
-- it), then to the nearest notorious monster; outside Dynamis nothing is drawn; the stagger hint follows the target.

local H, quads, rings, texts, huds = {}, {}, {}, {}, {}
local S = { on = true, guide = true, stagger = true, length = 80 }
local me = { x = 0, y = 0, z = 0 }
local zone, kis, target, mobs, status = 186, {}, nil, {}, 0
settings = { get = function(k) return S[k] end }
events = { on = function(n, f) H[n] = f end }
game = {
  player = function() return { zone = zone, pos = me, status = status } end,
  event = function() return nil end,
  entities = function() return mobs end,
  key_items = function() return kis end,
  target = function() return target end,
  time = function() return { hour = 3 } end,
  floor = function() return 0 end,
  raycast = function() return nil end,
}
draw = {
  quad = function(id, s) quads[id] = s end,
  ring = function(id, s) rings[id] = s end,
  text = function(id, s) texts[id] = s end,
  remove = function(id) quads[id], rings[id], texts[id] = nil, nil, nil end,
}
ui = { native = { rect = function() return { x = 10, y = 10, w = 200, h = 40, shown = true } end } }
hud = {
  screen = function() return { width = 1920, height = 1080, ui_scale = 1 } end,
  text = function(id, s) huds[id] = s end,
  remove = function(id) huds[id] = nil end,
}

local DATA = require("src.data")
local tes = DATA[186].extensions
load(TEST.source("init.lua"), "@init.lua")()

local function settle()
  -- The search runs in slices: frames until it is done (the clock moves on so the drawing refreshes).
  for _ = 1, 400 do H.frame(0.016) end
end
local function goal_at() return rings.goal and rings.goal.at end
local function near(a, b) return math.abs(a.x - b.x) < 0.01 and math.abs(a.z - b.z) < 0.01 end
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

-- Standing at the first extension's spot: it is the goal.
local first = tes[1].spots[1].at
me = { x = first.x + 3, y = 0, z = first.z }
settle()
assert(goal_at() and near(goal_at(), first), "the nearest extension is not the goal")
assert(texts.label.text:find("Time Extension"), texts.label.text)
assert(count(quads) > 0, "no guide line")
-- One strip: each piece starts on the edge the one before ended on.
for k = 1, count(quads) - 1 do
  local a, b = quads["r" .. k], quads["r" .. (k + 1)]
  assert(a and b and near(a.corners[2], b.corners[1]) and near(a.corners[3], b.corners[4]), "the line has a gap at " .. k)
end

-- Its key item held: another extension.
kis = { tes[1].key_item }
settle()
assert(goal_at() and not near(goal_at(), first), "an extension already got is still the goal")

-- Every extension done (one by key item, the others by their monsters' defeat): the nearest notorious monster.
for i = 2, #tes do H.battle_message(1, tes[i].spots[1].id, 6, 0, 0) end
settle()
assert(texts.label.text:find("Time Extension") == nil, "an extension left after all were done")
local nm = goal_at()
local found = false
for _, n in ipairs(DATA[186].nms) do
  if near(nm, n.at) then found = true end
end
assert(found, "the goal is not a notorious monster's spot")
-- Only those that drop 100-piece currency, none a ??? spawns (Bastok's effigies and the named ones by its ???s).
for _, n in ipairs(DATA[186].nms) do
  assert(not n.name:find("Effigy") and n.name ~= "BuBho Truesteel" and n.name ~= "ZoPha Forgesoul", n.name)
end

-- Out of Dynamis: nothing drawn.
H.zone_change(230)
zone = 230
settle()
assert(count(quads) == 0 and rings.goal == nil and texts.label == nil, "drawn outside Dynamis")

-- The stagger hint, anchored to the target window.
H.zone_change(186)
zone = 186
local blm
for name, job in pairs(DATA[186].jobs) do
  if job == "blm" then blm = name end
end
target = { kind = "mob", name = blm }
H.frame(0.016)
assert(huds.stagger and huds.stagger.text == "Stagger: Magic" and huds.stagger.anchor == "target")
target = nil
H.frame(0.016)
assert(huds.stagger == nil, "the hint stays with no target")
S.stagger = false
target = { kind = "mob", name = blm }
H.frame(0.016)
assert(huds.stagger == nil, "the hint shown while off")

-- A zone without spawn data (Divergence): the nearest leader in sight, not other monsters, gone once defeated.
H.zone_change(295)
zone, kis, target = 295, {}, nil
S.stagger = true
me = { x = 0, y = 0, z = 0 }
mobs = {
  { id = 1, name = "Squadron Combatant", kind = "mob", pos = { x = 5, y = 0, z = 0 }, hpp = 100, status = 0 },
  { id = 2, name = "Fighter Leader", kind = "mob", pos = { x = 30, y = 0, z = 0 }, hpp = 100, status = 1 },
}
settle()
assert(goal_at() and near(goal_at(), mobs[2].pos), "the leader is not the goal")
assert(texts.label.text:find("Fighter Leader"), texts.label.text)
H.battle_message(1, 2, 6, 0, 0)
settle()
assert(rings.goal == nil, "a defeated leader is still the goal")

-- Notorious monsters: a defeated one is a goal again once due to respawn (not before), or once seen alive; the time
-- extensions stay done.
H.zone_change(186)
zone, kis, target, mobs = 186, {}, nil, {}
for _, te in ipairs(tes) do H.battle_message(1, te.spots[1].id, 6, 0, 0) end
local nm
for _, n in ipairs(DATA[186].nms) do
  if n.respawn and (not nm or n.respawn < nm.respawn) then nm = n end
end
assert(nm, "no notorious monster with a respawn time")
me = { x = nm.at.x + 3, y = 0, z = nm.at.z }
settle()
assert(goal_at() and near(goal_at(), nm.at), "the nearest notorious monster is not the goal")
for _, n in ipairs(DATA[186].nms) do H.battle_message(1, n.id, 6, 0, 0) end
settle()
assert(rings.goal == nil, "a defeated notorious monster is still the goal")
H.frame(nm.respawn - 20)
settle()
assert(rings.goal == nil, "a notorious monster back before its respawn time")
H.frame(20)
settle()
assert(goal_at() and near(goal_at(), nm.at), "a notorious monster not back after its respawn time")
assert(not texts.label.text:find("Time Extension"), "a time extension came back")
H.battle_message(1, nm.id, 6, 0, 0)
settle()
assert(not (goal_at() and near(goal_at(), nm.at)), "a notorious monster defeated again is still the goal")
mobs = { { id = nm.id, name = nm.name, kind = "mob", pos = nm.at, hpp = 100, status = 0 } }
settle()
assert(goal_at() and near(goal_at(), nm.at), "a notorious monster seen alive again is not the goal")

-- Engaged: the route is not planned again as the goal moves away; once disengaged it is.
local function line_end()
  local n = count(quads)
  return n > 0 and quads["r" .. n].corners[2]
end
local function within(a, b, d) return a and b and math.abs(a.x - b.x) < d and math.abs(a.z - b.z) < d end
me = { x = nm.at.x + 20, y = 0, z = nm.at.z }
settle()
assert(within(line_end(), nm.at, 2), "the line does not end at the goal")
local moved = { x = nm.at.x - 10, y = 0, z = nm.at.z }
mobs[1].pos = moved
status = 1
settle()
assert(goal_at() and near(goal_at(), moved), "the goal does not follow the monster")
assert(within(line_end(), nm.at, 2), "the route was planned again while engaged")
status = 0
settle()
assert(within(line_end(), moved, 2), "the route was not planned again once disengaged")

-- A lottery spawn (no respawn time) stays down.
H.zone_change(188)
zone, mobs = 188, {}
kis = {}
for _, te in ipairs(DATA[188].extensions) do kis[#kis + 1] = te.key_item end
local lot
for _, n in ipairs(DATA[188].nms) do
  local alone = true
  for _, o in ipairs(DATA[188].nms) do
    if o ~= n and math.abs(o.at.x - n.at.x) + math.abs(o.at.z - n.at.z) < 10 then alone = false end
  end
  if alone and not lot then lot = n end
end
assert(lot and lot.respawn == nil, "no lottery notorious monster on a spot of its own")
me = { x = lot.at.x + 1, y = lot.at.y, z = lot.at.z }
settle()
assert(goal_at() and near(goal_at(), lot.at), "the lottery notorious monster is not the goal")
H.battle_message(1, lot.id, 6, 0, 0)
H.frame(5000)
settle()
assert(not (goal_at() and near(goal_at(), lot.at)), "a defeated lottery notorious monster came back")
