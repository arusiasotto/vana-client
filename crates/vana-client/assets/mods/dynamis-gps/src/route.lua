-- A walking route over the ground: A* on a grid of CELL yalm squares, each node on a floor (a square can hold several
-- levels), a step no steeper than CLIMB a cell, floor under its middle, no wall a yalm above the feet and no corner cut,
-- points beside a wall dearer; then resampled every yalm, each point moved to the middle between the walls beside it
-- (which pins the line there), and the route pulled straight wherever it walks clear of walls and pins. It runs in slices (step's budget), so a long search never holds a frame.
-- y is down, as entity positions.

local M = {}

M.CELL = 2
M.CLIMB = 1.6 -- the most a CELL step may rise or fall (stairs and slopes, not a drop off a ledge)
M.HEAD = 1.0 -- the wall test runs this far above the feet
M.SIDE = 0.5 -- a straightened leg keeps this clear of walls to either side
M.ROOM = 0.8 -- a grid point with a wall this near costs WALL more to step on, so routes keep off walls
M.WALL = 4
M.REACH = 4 -- how far to either side the centring looks for walls
M.KEEP = 1.5 -- with a wall on one side only, the route keeps this far from it
M.LEDGE = 0.6 -- a rise or drop over half a yalm across that bounds the way like a wall
M.NEAR = 2.5 -- a node this close to the goal (across and up or down) reaches it
M.LIMIT = 30000 -- nodes searched before giving up with the nearest one reached
M.SPAN = 40 -- the most route points (a yalm apart) one straightened leg may skip
M.PIN = 0.35 -- a straightened leg passes this near a point centred between two walls
M.OFFWALL = 1.0 -- and this near one moved off a wall on one side

local DIRS = {
  { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 },
}

local function round(v) return math.floor(v + 0.5) end

local function dist(a, b)
  local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function key(ix, iz, y)
  return ix .. "," .. iz .. "," .. round(y / 2)
end

-- The open set: a binary heap on f.
local function push(s, n)
  local h = s.heap
  h[#h + 1] = n
  local i = #h
  while i > 1 do
    local p = i // 2
    if h[p].f <= h[i].f then break end
    h[p], h[i] = h[i], h[p]
    i = p
  end
end

local function pop(s)
  local h = s.heap
  local top, last = h[1], h[#h]
  h[#h] = nil
  if #h > 0 then
    h[1] = last
    local i = 1
    while true do
      local l, r, m = i * 2, i * 2 + 1, i
      if l <= #h and h[l].f < h[m].f then m = l end
      if r <= #h and h[r].f < h[m].f then m = r end
      if m == i then break end
      h[m], h[i] = h[i], h[m]
      i = m
    end
  end
  return top
end

local function head(p, dx, dz)
  return { x = p.x + (dx or 0), y = p.y - M.HEAD, z = p.z + (dz or 0) }
end

--- Whether a body walks straight from a to b (both on floors): floor under every yalm of it, each found from the one
--- before and rising no steeper than a step, and no wall at head height over that floor or (unless `narrow`) half a body
--- to either side.
function M.clear(env, a, b, narrow)
  local dx, dz = b.x - a.x, b.z - a.z
  local l = math.sqrt(dx * dx + dz * dz)
  if l < 1e-3 then return true end
  local n = math.max(1, math.ceil(l))
  local rise = M.CLIMB * (l / n) / M.CELL + 0.3
  local pts = { a }
  for k = 1, n - 1 do
    local t = k / n
    local f = env.floor(a.x + dx * t, a.z + dz * t, pts[k].y)
    if not f or math.abs(f - pts[k].y) > rise then return false end
    pts[k + 1] = { x = a.x + dx * t, y = f, z = a.z + dz * t }
  end
  if math.abs(b.y - pts[#pts].y) > rise then return false end
  pts[#pts + 1] = b
  local sx, sz = -dz / l * M.SIDE, dx / l * M.SIDE
  for k = 2, #pts do
    local p, q = pts[k - 1], pts[k]
    if env.ray(head(p), head(q)) then return false end
    if not narrow and (env.ray(head(p, sx, sz), head(q, sx, sz)) or env.ray(head(p, -sx, -sz), head(q, -sx, -sz))) then
      return false
    end
  end
  return true
end

-- Whether a wall stands within ROOM of a point, at head height.
local function by_wall(env, p)
  local h = head(p)
  for _, d in ipairs({ { M.ROOM, 0 }, { -M.ROOM, 0 }, { 0, M.ROOM }, { 0, -M.ROOM } }) do
    if env.ray(h, head(p, d[1], d[2])) then return true end
  end
  return false
end

-- Drops the points a straight leg runs through (same heading, same slope).
local function merged(path)
  local out = { path[1] }
  for i = 2, #path - 1 do
    local a, b, c = out[#out], path[i], path[i + 1]
    local l1 = math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
    local l2 = math.sqrt((c.x - b.x) ^ 2 + (c.z - b.z) ^ 2)
    local cross = (b.x - a.x) * (c.z - b.z) - (b.z - a.z) * (c.x - b.x)
    local bend = l1 < 1e-3 or l2 < 1e-3 or math.abs(cross) > 0.05 * l1 * l2
    if bend or math.abs((b.y - a.y) / l1 - (c.y - b.y) / l2) > 0.15 then out[#out + 1] = b end
  end
  if #path > 1 then out[#out + 1] = path[#path] end
  return out
end

-- How far the side of the way is from p along (ux, uz) within REACH (nil: none): a wall at head height, or a ledge
-- (the floor gone or a step up or down of more than LEDGE).
local function wall_at(env, p, ux, uz)
  local h = env.ray(head(p), head(p, ux * M.REACH, uz * M.REACH))
  local reach = h and h.distance or M.REACH
  local y = p.y
  for d = 0.5, reach, 0.5 do
    local f = env.floor(p.x + ux * d, p.z + uz * d, y)
    if not f or math.abs(f - y) > M.LEDGE then return d - 0.25 end
    y = f
  end
  return h and h.distance
end

-- Grid leg a..b resampled at most a yalm apart onto `out`, each point on the floor found from the one before.
local function dense_leg(env, out, a, b)
  local n = math.max(1, math.ceil(math.sqrt((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)))
  for j = 1, n do
    local t = j / n
    local q = { x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t, z = a.z + (b.z - a.z) * t }
    if j < n then
      local f = env.floor(q.x, q.z, out[#out].y)
      if f and math.abs(f - q.y) <= M.CLIMB then q.y = f end
    else
      q.y = b.y
    end
    out[#out + 1] = q
  end
end

-- Inner point i moved across the route to the middle between the walls beside it (stairs, streets, doors), or out
-- to KEEP from a wall on one side only; kept where it is when there is no floor near the new place. Also how near a
-- straightened leg must pass it.
local function centred_at(env, path, i)
  local p, a, b = path[i], path[math.max(1, i - 3)], path[math.min(#path, i + 3)]
  local dx, dz = b.x - a.x, b.z - a.z
  local l = math.sqrt(dx * dx + dz * dz)
  if l <= 1e-3 then return p, math.huge end
  local ux, uz = -dz / l, dx / l
  local dl, dr = wall_at(env, p, ux, uz), wall_at(env, p, -ux, -uz)
  local shift, pin = 0, math.huge
  if dl and dr then
    shift, pin = (dl - dr) / 2, M.PIN
  elseif dl and dl < M.KEEP then
    shift, pin = dl - M.KEEP, M.OFFWALL
  elseif dr and dr < M.KEEP then
    shift, pin = M.KEEP - dr, M.OFFWALL
  end
  local x, z = p.x + ux * shift, p.z + uz * shift
  local y = p.y
  if math.abs(shift) > 0.05 then y = env.floor(x, z, p.y) end
  if y and math.abs(y - p.y) <= 1 then return { x = x, y = y, z = z }, pin end
  return p, math.huge
end

-- Whether the leg from raw[i] to raw[j] passes near enough every pinned point between them.
local function pinned(raw, tol, i, j)
  local a, b = raw[i], raw[j]
  local dx, dz = b.x - a.x, b.z - a.z
  local l2 = dx * dx + dz * dz
  for k = i + 1, j - 1 do
    if tol[k] < math.huge then
      local p = raw[k]
      local t = l2 > 1e-6 and math.max(0, math.min(1, ((p.x - a.x) * dx + (p.z - a.z) * dz) / l2)) or 0
      if (p.x - a.x - dx * t) ^ 2 + (p.z - a.z - dz * t) ^ 2 > tol[k] * tol[k] then return false end
    end
  end
  return true
end

-- The search is over: the grid route from the start to `last`, then (a step at a time, see refine) resampled and
-- centred.
local function finish(s, last, reached)
  local path, n = {}, last
  while n do
    table.insert(path, 1, { x = n.x, y = n.y, z = n.z })
    n = n.parent
  end
  if reached then path[#path + 1] = { x = s.to.x, y = s.to.y, z = s.to.z } end
  s.reached = reached
  s.grid, s.leg, s.dense = path, 2, { path[1] }
end

-- One step of finishing: a grid leg resampled, or one point centred; at the end the straightening starts.
local function refine(s)
  if s.leg <= #s.grid then
    dense_leg(s.env, s.dense, s.grid[s.leg - 1], s.grid[s.leg])
    s.leg = s.leg + 1
    return
  end
  local d = s.dense
  if not s.cen then s.cen, s.ctol, s.ci = { d[1] }, { math.huge }, 2 end
  if s.ci <= #d - 1 then
    s.cen[s.ci], s.ctol[s.ci] = centred_at(s.env, d, s.ci)
    s.ci = s.ci + 1
    return
  end
  if #d > 1 then s.cen[#s.cen + 1], s.ctol[#s.ctol + 1] = d[#d], math.huge end
  s.raw, s.tol = s.cen, s.ctol
  s.grid, s.dense, s.cen, s.ctol = nil, nil, nil, nil
  s.path, s.anchor, s.ahead = { s.raw[1] }, 1, 2
end

-- One test of the straightening: extend the leg from the anchor while it walks clear, else end it at the last point
-- that did.
local function pull(s)
  local raw = s.raw
  if s.ahead > #raw then
    if s.anchor < #raw then s.path[#s.path + 1] = raw[#raw] end
    s.path, s.done = merged(s.path), true
    return
  end
  local i, j = s.anchor, s.ahead
  if j - i <= 1 or (j - i <= M.SPAN and pinned(raw, s.tol, i, j) and M.clear(s.env, raw[i], raw[j])) then
    s.ahead = s.ahead + 1
  else
    s.anchor = s.ahead - 1
    s.path[#s.path + 1] = raw[s.anchor]
  end
end

--- A search from `from` to `to` ({x, y, z}) over `env`: floor(x, z, y) -> the floor a character at that height
--- stands on (or nil), ray(a, b) -> a hit (or nil) on the segment.
function M.new(from, to, env)
  local fy = env.floor(from.x, from.z, from.y) or from.y
  local ty = env.floor(to.x, to.z, to.y) or to.y
  local s = { env = env, to = { x = to.x, y = ty, z = to.z }, heap = {}, nodes = {}, count = 0, done = false }
  local start = { ix = round(from.x / M.CELL), iz = round(from.z / M.CELL), x = from.x, y = fy, z = from.z, g = 0 }
  start.h = dist(start, s.to)
  start.f = start.h
  s.nodes[key(start.ix, start.iz, fy)] = start
  s.best = start
  push(s, start)
  return s
end

local function near(n, to)
  local dx, dz = n.x - to.x, n.z - to.z
  return dx * dx + dz * dz <= M.NEAR * M.NEAR and math.abs(n.y - to.y) <= M.NEAR
end

-- The floor of grid square (ix, iz) a step from `cur`, or nil when there is none within a step.
local function step_floor(env, cur, ix, iz)
  local nx, nz = ix * M.CELL, iz * M.CELL
  local across = math.sqrt((nx - cur.x) ^ 2 + (nz - cur.z) ^ 2)
  local fy = env.floor(nx, nz, cur.y)
  if not fy or math.abs(fy - cur.y) > M.CLIMB * math.max(1, across / M.CELL) then return nil end
  -- Floor under the step's middle too (not a gap or a ledge between two floors).
  local my = env.floor((cur.x + nx) / 2, (cur.z + nz) / 2, (cur.y + fy) / 2)
  if not my or math.abs(my - (cur.y + fy) / 2) > M.CLIMB / 2 + 0.3 then return nil end
  return fy, across
end

local function open_step(env, cur, ix, iz)
  local fy, across = step_floor(env, cur, ix, iz)
  if not fy then return nil end
  if env.ray(head(cur), { x = ix * M.CELL, y = fy - M.HEAD, z = iz * M.CELL }) then return nil end
  return fy, across
end

local function expand(s, cur)
  local env, to = s.env, s.to
  for _, d in ipairs(DIRS) do
    local ix, iz = cur.ix + d[1], cur.iz + d[2]
    local fy, across = open_step(env, cur, ix, iz)
    -- A diagonal cuts no corner: both squares beside it are open too.
    if fy and d[1] ~= 0 and d[2] ~= 0 then
      if not (open_step(env, cur, cur.ix + d[1], cur.iz) and open_step(env, cur, cur.ix, cur.iz + d[2])) then
        fy = nil
      end
    end
    if fy then
      local k = key(ix, iz, fy)
      local n = s.nodes[k]
      if not (n and n.closed) then
        if not n then
          n = { ix = ix, iz = iz, x = ix * M.CELL, y = fy, z = iz * M.CELL }
          n.h = dist(n, to)
          n.cost = by_wall(env, n) and M.WALL or 0
          s.nodes[k] = n
        end
        local g = cur.g + math.sqrt(across * across + (fy - cur.y) ^ 2) + (n.cost or 0)
        if not n.g or g < n.g then
          n.g, n.parent, n.f = g, cur, g + n.h
          push(s, n)
        end
      end
    end
  end
end

--- Works up to `budget` nodes (or straightening tests); true once done (s.path: the points from the start, ending at
--- the goal when s.reached, else at the node nearest it).
function M.step(s, budget)
  if s.done then return true end
  local to = s.to
  while budget > 0 do
    if s.raw then
      pull(s)
      budget = budget - 1
      if s.done then return true end
    elseif s.grid then
      refine(s)
      budget = budget - 1
    elseif #s.heap == 0 then
      finish(s, s.best, false)
    else
      local cur = pop(s)
      if not cur.closed then
        cur.closed = true
        budget = budget - 1
        s.count = s.count + 1
        if near(cur, to) then
          finish(s, cur, true)
        else
          if cur.h < s.best.h then s.best = cur end
          if s.count >= M.LIMIT then
            finish(s, s.best, false)
          else
            expand(s, cur)
          end
        end
      end
    end
  end
  return false
end

--- The index of the path point nearest `p`, and how far it is (across).
function M.nearest(path, p)
  local best, bd = 1, math.huge
  for i, q in ipairs(path) do
    local dx, dz = q.x - p.x, q.z - p.z
    local d = dx * dx + dz * dz
    if d < bd then best, bd = i, d end
  end
  return best, math.sqrt(bd)
end

return M
