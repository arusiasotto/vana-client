-- Dynamis GPS: a guide on the floor to the nearest time extension not yet got (its granule key item not held, its
-- monster not seen defeated), else to the nearest notorious monster that drops 100-piece currency (none a ??? spawns)
-- not down (defeated and not yet due to respawn), at their spawn spots; and what staggers the target. Zones without
-- spawn data guide to the nearest leader in sight. No new route is planned while engaged.

local DATA = require("src.data")
local route = require("src.route")
local stagger = require("src.stagger")

local DEFEATED = { [6] = true, [20] = true, [97] = true }
local LIFT = 0.06 -- the ribbon over the floor (y down)
local WIDTH = 0.35
local SAMPLE = 0.75 -- the most yalms between the ribbon's floor samples
local ROUND = 3 -- the ribbon's corner radius
local EDGE = 0.35 -- each sample takes the highest floor this far before and after it
local OFF = 3 -- yalms off the route (across) before it is planned again
local SWITCH = 0.8 -- another goal is taken once this much nearer than the current one
local SLICE = 0.0005 -- seconds of route search a frame (checked after each node)
local LEADER = { "leader$", "commander$", "general$" }
local TYPE_COLOUR = { ja = { 120, 230, 120, 255 }, ws = { 255, 160, 80, 255 }, magic = { 140, 175, 255, 255 },
  any = { 235, 235, 235, 255 } }

local zone, info
local done, killed = {}, {} -- extension index -> true; monster id -> the clock when seen defeated (this run)
local goal, search, path, planned_at, last_plan = nil, nil, nil, nil, -1
local lost = false -- no route point in a straight walk from us: plan again
local drawn, last_draw, last_pick, badge, clock = {}, -1, -1, nil, 0
local drawn_for -- where we and the goal were at the last drawing, and its route
local floors = {} -- the ribbon's floor samples for the current route, by place

local function colour()
  local c = settings.get("colour") or {}
  return { c.r or c[1] or 90, c.g or c[2] or 220, c.b or c[3] or 255, c.a or c[4] or 210 }
end

local function across(a, b)
  local dx, dz = a.x - b.x, a.z - b.z
  return math.sqrt(dx * dx + dz * dz)
end

local function clear_drawing()
  for id in pairs(drawn) do draw.remove(id) end
  drawn, drawn_for = {}, nil
end

local function reset(z)
  zone = z
  info = stagger.index(DATA[z])
  done, killed = {}, {}
  goal, search, path, planned_at = nil, nil, nil, nil
  floors = {}
  clear_drawing()
end

local function dead(e)
  return e.hpp == 0 or e.status == 2 or e.status == 3
end

-- Every goal still open: {key, at, label}; the extensions while any is left, else the notorious monsters.
-- `respawn` (seconds): a defeated monster is a goal again once due, or once seen alive.
local function candidates()
  local live = {}
  for _, e in ipairs(game.entities({ kinds = { "mob" } }) or {}) do live[e.id] = e end
  local held = {}
  for _, k in ipairs(game.key_items() or {}) do held[k] = true end
  local out = {}
  local function spot(s, label, respawn)
    local e = live[s.id]
    if e and dead(e) then
      killed[s.id] = killed[s.id] or clock
      return
    end
    if respawn and killed[s.id] and (e or clock - killed[s.id] >= respawn) then killed[s.id] = nil end
    if not killed[s.id] then
      out[#out + 1] = { key = s.id, at = e and e.pos or s.at, label = label }
    end
  end
  for i, te in ipairs(info.extensions or {}) do
    if held[te.key_item] then done[i] = true end
    for _, s in ipairs(te.spots) do
      if killed[s.id] then done[i] = true end
    end
    if not done[i] then
      for _, s in ipairs(te.spots) do spot(s, ("Time Extension +%d min"):format(te.minutes)) end
    end
  end
  if #out > 0 then return out end
  for _, nm in ipairs(info.nms or {}) do spot(nm, nm.name, nm.respawn) end
  if #out > 0 or #(info.nms or {}) > 0 then return out end
  -- No spawn data: the leaders in sight.
  for _, e in pairs(live) do
    local k = stagger.key(e.name)
    for _, pat in ipairs(LEADER) do
      if k:find(pat) and not dead(e) and not killed[e.id] then
        out[#out + 1] = { key = e.id, at = e.pos, label = e.name }
        break
      end
    end
  end
  return out
end

local function pick(me)
  local best, bd, cur, cd
  for _, c in ipairs(candidates()) do
    local d = across(c.at, me) + math.abs(c.at.y - me.y) * 2
    if not best or d < bd then best, bd = c, d end
    if goal and c.key == goal.key then cur, cd = c, d end
  end
  -- Keep the current goal (its place brought up to date) unless another is clearly nearer.
  if cur and bd > cd * SWITCH then return cur end
  return best
end

local ENV = { floor = game.floor, ray = game.raycast }

local function plan(me, now)
  if planned_at ~= goal.key then path = nil end
  search = route.new(me, goal.at, ENV)
  planned_at, last_plan, lost = goal.key, now, false
end

-- Whether the route no longer serves: another goal, or we strayed off it, or a partial one we came to the end of.
local function stale(me, now)
  if not path or planned_at ~= goal.key then return true end
  if now - last_plan < 1 then return false end
  if across(goal.at, search.to) > 5 then return true end
  if lost then return true end
  local i, d = route.nearest(path, me)
  if d > OFF or math.abs(path[i].y - me.y) > 3 then return true end
  return not search.reached and i >= #path - 2 and now - last_plan > 3
end

-- The first route point to draw to: the farthest of the next few we walk to straight (none: we are lost).
local function ahead(me)
  local i = route.nearest(path, me)
  local from = { x = me.x, y = game.floor(me.x, me.z, me.y) or me.y, z = me.z }
  for k = math.min(#path, i + 3), i, -1 do
    if route.clear(ENV, from, path[k], true) then return k, from end
  end
end

local function lerp(a, b, t)
  return { x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t, z = a.z + (b.z - a.z) * t }
end

-- The corners rounded: a curve from ROUND (at most under half of either leg) before each to as far after it.
local function rounded(pts)
  local out = { pts[1] }
  for k = 2, #pts - 1 do
    local a, b, c = pts[k - 1], pts[k], pts[k + 1]
    local l1, l2 = across(a, b), across(b, c)
    local r = math.min(ROUND, l1 * 0.45, l2 * 0.45)
    if r < 0.05 then
      out[#out + 1] = b
    else
      local p, q = lerp(b, a, r / l1), lerp(b, c, r / l2)
      for j = 0, 6 do
        local t = j / 6
        local u, v, w = (1 - t) ^ 2, 2 * (1 - t) * t, t * t
        out[#out + 1] = { x = u * p.x + v * b.x + w * q.x, y = u * p.y + v * b.y + w * q.y,
          z = u * p.z + v * b.z + w * q.z }
      end
    end
  end
  if #pts > 1 then out[#out + 1] = pts[#pts] end
  return out
end

-- Floor samples along the points at most SAMPLE apart, up to the guide's length, each with its distance along.
local function samples(pts, len)
  local s = { { x = pts[1].x, y = pts[1].y, z = pts[1].z, d = 0 } }
  local total = 0
  for k = 2, #pts do
    local a, b = pts[k - 1], pts[k]
    local l = across(a, b)
    local n = math.max(1, math.ceil(l / SAMPLE))
    local ux, uz = (b.x - a.x) / math.max(l, 1e-3) * EDGE, (b.z - a.z) / math.max(l, 1e-3) * EDGE
    for j = 1, n do
      local p = lerp(a, b, j / n)
      -- The highest floor about the point (y down): over a stair's edges, not through its risers.
      local top
      for _, o in ipairs({ -1, 0, 1 }) do
        local x, z = p.x + ux * o, p.z + uz * o
        local key = ("%.2f %.2f %.1f"):format(x, z, p.y)
        local f = floors[key]
        if f == nil then
          f = game.floor(x, z, p.y) or false
          floors[key] = f
        end
        if f and math.abs(f - p.y) < 1.5 and (not top or f < top) then top = f end
      end
      p.y = top or p.y
      total = total + l / n
      p.d = total
      s[#s + 1] = p
      if total >= len then return s end
    end
  end
  return s
end

local function ribbon(me, col)
  local now = {}
  local len = settings.get("length") or 80
  local i, from = ahead(me)
  if not i then
    lost = true
    return now
  end
  local pts = { from }
  for k = i, #path do pts[#pts + 1] = path[k] end
  local s = samples(rounded(pts), len)
  local function alpha(d)
    local fin = math.min(1, d / 1.5) -- clear under our feet
    local fout = math.min(1, math.max(0, (len - d) / 15))
    return math.floor(col[4] * fin * fout + 0.5)
  end
  -- Each sample's two edge points, across the way it runs there: the quads between them share their edges.
  local edges = {}
  for k = 1, #s do
    local a, b = s[math.max(1, k - 1)], s[math.min(#s, k + 1)]
    local dx, dz = b.x - a.x, b.z - a.z
    local l = math.sqrt(dx * dx + dz * dz)
    if l > 1e-3 then
      local px, pz = -dz / l * WIDTH / 2, dx / l * WIDTH / 2
      local p = s[k]
      edges[k] = { { x = p.x + px, y = p.y - LIFT, z = p.z + pz }, { x = p.x - px, y = p.y - LIFT, z = p.z - pz } }
    else
      edges[k] = edges[k - 1]
    end
  end
  for k = 1, #s - 1 do
    local ea, eb = edges[k], edges[k + 1]
    if ea and eb and across(s[k], s[k + 1]) > 0.01 then
      local ca = { col[1], col[2], col[3], alpha(s[k].d) }
      local cb = { col[1], col[2], col[3], alpha(s[k + 1].d) }
      local id = "r" .. k
      draw.quad(id, { corners = { ea[1], eb[1], eb[2], ea[2] }, colours = { ca, cb, cb, ca } })
      now[id] = true
    end
  end
  return now
end

local function draw_guide(me, now_t)
  local now = {}
  local col = colour()
  if path and #path > 0 then now = ribbon(me, col) end
  local at = goal.at
  local fy = (search and search.done and search.reached and path[#path].y) or game.floor(at.x, at.z, at.y) or at.y
  draw.ring("goal", { at = { x = at.x, y = fy - LIFT, z = at.z }, radius = 1.5, colour = col })
  now.goal = true
  local d = math.floor(across(at, me) + 0.5)
  draw.text("label", { at = { x = at.x, y = fy - 3, z = at.z }, text = ("%s  %d'"):format(goal.label, d),
    colour = { col[1], col[2], col[3], 255 }, outline = { 0, 0, 0, 220 } })
  now.label = true
  for id in pairs(drawn) do
    if not now[id] then draw.remove(id) end
  end
  drawn, last_draw = now, now_t
  drawn_for = { me = me, at = at, path = path }
end

-- Whether anything the drawing shows has moved since it was made.
local function moved(me)
  local d = drawn_for
  if not d or d.path ~= path then return true end
  return across(d.me, me) > 0.05 or math.abs(d.me.y - me.y) > 0.05 or across(d.at, goal.at) > 0.05
end

local function guide(now_t)
  local p = game.player()
  if not (settings.get("on") and settings.get("guide") and info and p and p.pos) or game.event() then
    if next(drawn) then clear_drawing() end
    return
  end
  -- The frame can come before the zone_change event.
  if p.zone ~= zone then reset(p.zone) end
  if not info then return end
  local me = p.pos
  if now_t - last_pick >= 0.5 or not goal then goal, last_pick = pick(me), now_t end
  if not goal then
    if next(drawn) then clear_drawing() end
    return
  end
  -- While fighting, the way you move is no reason to plan again (a new goal is).
  if planned_at ~= goal.key or (p.status ~= 1 and search.done and stale(me, now_t)) then plan(me, now_t) end
  if search and not search.done then
    local t0 = os.clock()
    repeat
      route.step(search, 1)
    until search.done or os.clock() - t0 >= SLICE
    if search.done then
      path, floors = search.path, {}
      last_draw = -1
    end
  end
  if last_draw < 0 or (now_t - last_draw >= 0.1 and moved(me)) then draw_guide(me, now_t) end
end

local function hint()
  local t = settings.get("on") and settings.get("stagger") and info and game.target()
  local kind, change
  if t and t.kind == "mob" then kind, change = stagger.of(zone, t.name, (game.time() or {}).hour, info) end
  local text = kind and ("Stagger: " .. stagger.LABEL[kind] .. (change and (" (until %d:00)"):format(change) or ""))
  local panel = ui.native.rect("target")
  local sig = text and (text .. "|" .. (panel and panel.w or "-") .. "|" .. hud.screen().width)
  if sig == badge then return end
  badge = sig
  if not text then return hud.remove("stagger") end
  local u = hud.screen().ui_scale
  local spec = { text = text, size = 1.2, colour = TYPE_COLOUR[kind], bg = { 0, 0, 0, 200 }, pad = 4 * u,
    outline = { 0, 0, 0, 200 } }
  if panel then
    -- Over the target window's right end (the party list sits under it, chat often beside it; effect icons start
    -- over its left end).
    spec.anchor, spec.corner, spec.x, spec.y, spec.align = "target", "top_right", 0, -30 * u, "right"
  else
    -- The classic UI has no panels to anchor to: under the top of the screen, centred.
    spec.anchor, spec.x, spec.y, spec.align = false, hud.screen().width / 2, 72 * u, "centre"
  end
  hud.text("stagger", spec)
end

events.on("frame", function(dt)
  clock = clock + (dt or 0)
  guide(clock)
  hint()
end)

events.on("battle_message", function(_, target, message)
  if DEFEATED[message] then killed[target] = clock end
end)

events.on("zone_change", function(z) reset(z) end)
events.on("settings_changed", function()
  last_draw, last_pick, badge = -1, -1, nil
end)

local p = game.player()
reset(p and p.zone)
