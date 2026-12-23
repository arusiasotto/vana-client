-- A walking route over the ground: A* on a grid of CELL yalm squares, each node on a floor (a square can hold several
-- levels), a step no steeper than CLIMB a cell and no wall a yalm above the feet. It runs in slices (step's budget of
-- nodes), so a long search never holds a frame. y is down, as entity positions.

local M = {}

M.CELL = 2
M.CLIMB = 1.6 -- the most a CELL step may rise or fall (stairs and slopes, not a drop off a ledge)
M.HEAD = 1.0 -- the wall test runs this far above the feet
M.NEAR = 2.5 -- a node this close to the goal (across and up or down) reaches it
M.LIMIT = 30000 -- nodes searched before giving up with the nearest one reached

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

local function finish(s, last, reached)
  local path, n = {}, last
  while n do
    table.insert(path, 1, { x = n.x, y = n.y, z = n.z })
    n = n.parent
  end
  -- Points where the way bends only.
  local out = { path[1] }
  for i = 2, #path - 1 do
    local a, b, c = out[#out], path[i], path[i + 1]
    local d1x, d1z = b.x - a.x, b.z - a.z
    local d2x, d2z = c.x - b.x, c.z - b.z
    local cross = d1x * d2z - d1z * d2x
    if math.abs(cross) > 1e-3 or math.abs(c.y - b.y - (b.y - a.y)) > 0.3 then out[#out + 1] = b end
  end
  if #path > 1 then out[#out + 1] = path[#path] end
  if reached then out[#out + 1] = { x = s.to.x, y = s.to.y, z = s.to.z } end
  s.path, s.reached, s.done = out, reached, true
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

--- Searches up to `budget` nodes; true once done (s.path: the points from the start, ending at the goal when
--- s.reached, else at the node nearest it).
function M.step(s, budget)
  if s.done then return true end
  local env, to = s.env, s.to
  while budget > 0 do
    if #s.heap == 0 then
      finish(s, s.best, false)
      return true
    end
    local cur = pop(s)
    if not cur.closed then
      cur.closed = true
      budget = budget - 1
      s.count = s.count + 1
      if near(cur, to) then
        finish(s, cur, true)
        return true
      end
      if cur.h < s.best.h then s.best = cur end
      if s.count >= M.LIMIT then
        finish(s, s.best, false)
        return true
      end
      for _, d in ipairs(DIRS) do
        local ix, iz = cur.ix + d[1], cur.iz + d[2]
        local nx, nz = ix * M.CELL, iz * M.CELL
        local across = math.sqrt((nx - cur.x) ^ 2 + (nz - cur.z) ^ 2)
        local fy = env.floor(nx, nz, cur.y)
        if fy and math.abs(fy - cur.y) <= M.CLIMB * math.max(1, across / M.CELL) then
          local k = key(ix, iz, fy)
          local n = s.nodes[k]
          if not (n and n.closed) then
            local a = { x = cur.x, y = cur.y - M.HEAD, z = cur.z }
            local b = { x = nx, y = fy - M.HEAD, z = nz }
            if not env.ray(a, b) then
              local g = cur.g + math.sqrt(across * across + (fy - cur.y) ^ 2)
              if not n then
                n = { ix = ix, iz = iz, x = nx, y = fy, z = nz }
                n.h = dist(n, to)
                s.nodes[k] = n
              end
              if not n.g or g < n.g then
                n.g, n.parent, n.f = g, cur, g + n.h
                push(s, n)
              end
            end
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
