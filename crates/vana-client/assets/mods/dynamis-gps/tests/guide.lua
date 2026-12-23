-- Dynamis GPS: the guide goes to the nearest time extension not got (its key item held or its monster defeated drops
-- it), then to the nearest notorious monster; outside Dynamis nothing is drawn; the stagger hint follows the target.

local H, quads, rings, texts, huds = {}, {}, {}, {}, {}
local S = { on = true, guide = true, stagger = true, length = 80 }
local me = { x = 0, y = 0, z = 0 }
local zone, kis, target, mobs = 186, {}, nil, {}
settings = { get = function(k) return S[k] end }
events = { on = function(n, f) H[n] = f end }
game = {
  player = function() return { zone = zone, pos = me } end,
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
