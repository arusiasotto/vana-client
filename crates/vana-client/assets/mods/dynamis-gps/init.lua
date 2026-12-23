-- Dynamis GPS: a guide on the floor to the nearest time extension not yet got (its granule key item not held, its
-- monster not seen defeated), else to the nearest notorious monster not yet defeated, at their spawn spots; and what
-- staggers the target. Zones without spawn data guide to the nearest leader in sight.

local DATA = require("src.data")
local route = require("src.route")
local stagger = require("src.stagger")

local DEFEATED = { [6] = true, [20] = true, [97] = true }
local LIFT = 0.06 -- the ribbon over the floor (y down)
local WIDTH = 0.35
local SAMPLE = 1.5 -- the most yalms between the ribbon's floor samples
local OFF = 6 -- yalms off the route (across) before it is planned again
local SWITCH = 0.8 -- another goal is taken once this much nearer than the current one
local SLICE = 0.001 -- seconds of route search a frame
local LEADER = { "leader$", "commander$", "general$" }
local TYPE_COLOUR = { ja = { 120, 230, 120, 255 }, ws = { 255, 160, 80, 255 }, magic = { 140, 175, 255, 255 },
  any = { 235, 235, 235, 255 } }

local zone, info
local done, killed = {}, {} -- extension index -> true; monster id -> true (this run)
local goal, search, path, planned_at, last_plan = nil, nil, nil, nil, -1
local drawn, last_draw, last_pick, badge, clock = {}, -1, -1, nil, 0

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
  drawn = {}
end

local function reset(z)
  zone = z
  info = stagger.index(DATA[z])
  done, killed = {}, {}
  goal, search, path, planned_at = nil, nil, nil, nil
  clear_drawing()
end

local function dead(e)
  return e.hpp == 0 or e.status == 2 or e.status == 3
end

-- Every goal still open: {key, at, label}; the extensions while any is left, else the notorious monsters.
local function candidates()
  local live = {}
  for _, e in ipairs(game.entities({ kinds = { "mob" } }) or {}) do live[e.id] = e end
  local held = {}
  for _, k in ipairs(game.key_items() or {}) do held[k] = true end
  local out = {}
  local function spot(s, label)
    local e = live[s.id]
    if e and dead(e) then
      killed[s.id] = true
      return
    end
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
  for _, nm in ipairs(info.nms or {}) do spot(nm, nm.name) end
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

local function plan(me, now)
  if planned_at ~= goal.key then path = nil end
  search = route.new(me, goal.at, { floor = game.floor, ray = game.raycast })
  planned_at, last_plan = goal.key, now
end

-- Whether the route no longer serves: another goal, or we strayed off it, or a partial one we came to the end of.
local function stale(me, now)
  if not path or planned_at ~= goal.key then return true end
  if now - last_plan < 1 then return false end
  if across(goal.at, search.to) > 5 then return true end
  local i, d = route.nearest(path, me)
  if d > OFF or math.abs(path[i].y - me.y) > 3 then return true end
  return not search.reached and i >= #path - 2 and now - last_plan > 3
end

local function ribbon(me, col)
  local now = {}
  local len = settings.get("length") or 80
  -- The points ahead: ours, then the route from the point nearest us.
  local i = route.nearest(path, me)
  local pts = { { x = me.x, y = me.y, z = me.z } }
  if i < #path and across(path[i], path[i + 1]) > 0 then
    -- Past the nearest point already when it is behind us.
    local a, b = path[i], path[i + 1]
    local t = ((me.x - a.x) * (b.x - a.x) + (me.z - a.z) * (b.z - a.z)) / ((b.x - a.x) ^ 2 + (b.z - a.z) ^ 2)
    if t > 0 then i = i + 1 end
  end
  for k = i, #path do pts[#pts + 1] = path[k] end
  -- Samples along it at most SAMPLE apart, each on the floor under it.
  local s, total, y = { pts[1] }, 0, me.y
  for k = 2, #pts do
    local a, b = pts[k - 1], pts[k]
    local l = across(a, b)
    local n = math.max(1, math.ceil(l / SAMPLE))
    for j = 1, n do
      local t = j / n
      local x, z = a.x + (b.x - a.x) * t, a.z + (b.z - a.z) * t
      local want = a.y + (b.y - a.y) * t
      local f = game.floor(x, z, want)
      y = (f and math.abs(f - want) < 1.5) and f or want
      total = total + l / n
      s[#s + 1] = { x = x, y = y, z = z, d = total }
      if total >= len then break end
    end
    if total >= len then break end
  end
  s[1].d = 0
  local function alpha(d)
    local fin = math.min(1, d / 1.5) -- clear under our feet
    local fout = math.min(1, math.max(0, (len - d) / 15))
    return math.floor(col[4] * fin * fout + 0.5)
  end
  for k = 1, #s - 1 do
    local a, b = s[k], s[k + 1]
    local dx, dz = b.x - a.x, b.z - a.z
    local l = math.sqrt(dx * dx + dz * dz)
    if l > 0.01 then
      local px, pz = -dz / l * WIDTH / 2, dx / l * WIDTH / 2
      local ca, cb = { col[1], col[2], col[3], alpha(a.d) }, { col[1], col[2], col[3], alpha(b.d) }
      local id = "r" .. k
      draw.quad(id, { corners = {
        { x = a.x + px, y = a.y - LIFT, z = a.z + pz }, { x = b.x + px, y = b.y - LIFT, z = b.z + pz },
        { x = b.x - px, y = b.y - LIFT, z = b.z - pz }, { x = a.x - px, y = a.y - LIFT, z = a.z - pz },
      }, colours = { ca, cb, cb, ca } })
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
  if planned_at ~= goal.key or (search.done and stale(me, now_t)) then plan(me, now_t) end
  if search and not search.done then
    local t0 = os.clock()
    repeat
      route.step(search, 8)
    until search.done or os.clock() - t0 >= SLICE
    if search.done then
      path = search.path
      last_draw = -1
    end
  end
  if now_t - last_draw >= 0.1 then draw_guide(me, now_t) end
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
  if DEFEATED[message] then killed[target] = true end
end)

events.on("zone_change", function(z) reset(z) end)
events.on("settings_changed", function()
  last_draw, last_pick, badge = -1, -1, nil
end)

local p = game.player()
reset(p and p.zone)
