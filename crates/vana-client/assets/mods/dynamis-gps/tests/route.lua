-- Dynamis GPS routes: around a wall through its gap, and up a ramp onto a raised floor (never up its sheer side).

local route = require("src.route")

local function run(s)
  local n = 0
  while not route.step(s, 50) do
    n = n + 1
    assert(n < 2000, "the search never ends")
  end
  return s
end

-- A flat floor at y 0 with a wall along x 5, open only for z 8..10 (y is down).
local flat = {
  floor = function() return 0 end,
  ray = function(a, b)
    if (a.x - 5) * (b.x - 5) > 0 then return nil end
    local t = (a.x == b.x) and 0 or (5 - a.x) / (b.x - a.x)
    local z = a.z + (b.z - a.z) * t
    if z >= 8 and z <= 10 then return nil end
    return { x = 5, y = a.y, z = z, distance = 0 }
  end,
}
local s = run(route.new({ x = 0, y = 0, z = 0 }, { x = 10, y = 0, z = 0 }, flat))
assert(s.reached, "no route through the gap")
local through = false
for _, p in ipairs(s.path) do
  if p.z >= 7 then through = true end
end
assert(through, "the route does not go through the gap")
local last = s.path[#s.path]
assert(last.x == 10 and last.z == 0, "the route does not end at the goal")

-- Ground at 0; a ramp for z 0..4 rising from x 10 to a floor 5 up past x 20, whose side is a wall elsewhere.
local function top(x, z)
  if x > 20 then return -5 end
  if x >= 10 and z >= 0 and z <= 4 then return -(x - 10) * 0.5 end
  return 0
end
local raised = {
  floor = function(x, z) return top(x, z) end,
  ray = function(a, b)
    if (a.x - 20) * (b.x - 20) > 0 then return nil end
    -- Crossing x 20 below the raised floor's top is the wall; the ramp meets it at the top.
    if math.max(a.y, b.y) > -5 then return { x = 20, y = a.y, z = a.z, distance = 0 } end
    return nil
  end,
}
s = run(route.new({ x = 0, y = 0, z = -10 }, { x = 30, y = -5, z = 2 }, raised))
assert(s.reached, "no route up the ramp")
-- Where the route climbs onto the raised floor (crosses x 20): the ramp's top.
local up
for k = 2, #s.path do
  local a, b = s.path[k - 1], s.path[k]
  if a.x <= 20 and b.x > 20 then up = a.x == b.x and a.z or a.z + (b.z - a.z) * (20 - a.x) / (b.x - a.x) end
end
assert(up and up >= 0 and up <= 4, "the route does not climb by the ramp: " .. tostring(up))

-- No way up (no ramp): the search ends at the point nearest the goal, not reached.
local sheer = {
  floor = function(x) return x > 20 and -5 or 0 end,
  ray = raised.ray,
}
route.LIMIT = 4000
s = run(route.new({ x = 0, y = 0, z = 0 }, { x = 30, y = -5, z = 0 }, sheer))
assert(not s.reached, "a route up a sheer wall")
last = s.path[#s.path]
assert(last.x <= 20 and last.x >= 16, "the partial route does not end at the wall's foot: " .. last.x)

-- Open ground: one straight leg, not the grid's zig-zag.
route.LIMIT = 30000
local open = { floor = function() return 0 end, ray = function() return nil end }
s = run(route.new({ x = 0.3, y = 0, z = 0.2 }, { x = 31, y = 0, z = 11 }, open))
assert(s.reached and #s.path == 2, "a zig-zag over open ground: " .. #s.path .. " points")

-- No leg of the route through the gap crosses the wall.
s = run(route.new({ x = 0, y = 0, z = 0 }, { x = 10, y = 0, z = 0 }, flat))
for k = 2, #s.path do
  assert(route.clear(flat, s.path[k - 1], s.path[k], true), "a leg through the wall at " .. k)
end

-- route.nearest: the index of the point nearest across, and how far.
local i, d = route.nearest({ { x = 0, y = 0, z = 0 }, { x = 10, y = 0, z = 0 } }, { x = 9, y = 0, z = 3 })
assert(i == 2 and math.abs(d - math.sqrt(10)) < 1e-6)
