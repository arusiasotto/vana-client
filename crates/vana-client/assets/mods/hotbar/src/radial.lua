-- Radial menu UI on the HUD (no panel): a large round center button with 4 sets of 8 round buttons.
-- Outer buttons stay hidden until the center button is pressed; press and drag the center button N/E/S/W
-- to switch between rings 1-4.

local data = require("src.data")
local runner = require("src.runner")
local jobs = require("src.jobs")
local actions = require("src.actions")
local chooser = require("src.chooser")
local menu = require("src.menu")
local mode = require("src.mode")
local bar = require("src.bar")
local slotview = require("src.slotview")
local overlay = require("src.overlay")

local M = {}

-- Set by init.lua: changed(), open_manager().
M.hooks = {}

M.RINGS = 4
M.SLICES = 8

local EDGE = { main = { 184, 139, 73, 205 }, sub = { 104, 164, 232, 205 } }
local PAD = 12

local built_sig = nil
local geo = nil
local eff, main, sub = nil, nil, nil
local shades = {}
local suggested = {}
local st = slotview.state()
local open = false
local moving = false
local move_origin = nil
local hub_drag = nil -- { active = true, ring = integer? }

local draw

local function opts()
  return {
    size = settings.get("size"),
    gap = settings.get("gap"),
    scale = (tonumber(settings.get("radial_scale")) or 100) / 100,
  }
end

function M.is_open()
  return open
end

function M.set_open(v)
  local next_open = v and true or false
  if next_open == open then return open end
  open = next_open
  draw()
  return open
end

function M.toggle_open()
  return M.set_open(not open)
end

function M.is_moving()
  return moving or (M.hooks.editing and M.hooks.editing()) or false
end

function M.set_moving(v)
  local next_moving = v and true or false
  if next_moving == moving then return moving end
  moving = next_moving
  move_origin = nil
  hub_drag = nil
  draw()
  return moving
end

function M.toggle_moving()
  return M.set_moving(not moving)
end

function M.offset()
  local o = storage.character.hb_radial_offset
  if type(o) == "table" and tonumber(o.dx) and tonumber(o.dy) then
    return { dx = tonumber(o.dx), dy = tonumber(o.dy) }
  end
  return { dx = 0, dy = 0 }
end

function M.reset_pos()
  storage.character.hb_radial_offset = nil
  moving = false
  move_origin = nil
  draw()
end

function M.active_ring()
  local r = tonumber(storage.character.hb_radial_ring) or 1
  return math.max(1, math.min(M.RINGS, r))
end

function M.set_ring(r)
  local clamped = math.max(1, math.min(M.RINGS, tonumber(r) or 1))
  if clamped == M.active_ring() then return clamped end
  storage.character.hb_radial_ring = clamped
  hub_drag = nil
  M.rebuild()
  return clamped
end

-- Maps a (dx, dy) drag from the center button to a cardinal ring: 1 = N, 2 = E, 3 = S, 4 = W, or nil inside deadzone.
function M.ring_from_delta(dx, dy, deadzone)
  local dist = math.sqrt(dx * dx + dy * dy)
  if dist < (deadzone or 0) then return nil end
  local ang = math.atan(dy, dx)
  local step = (2 * math.pi) / M.RINGS
  local rel = (ang + math.pi / 2 + step / 2) % (2 * math.pi)
  local idx = math.floor(rel / step) + 1
  if idx < 1 then return 1 end
  if idx > M.RINGS then return M.RINGS end
  return idx
end

local function is_suggested(macro, act)
  if macro and macro.group then
    for _, m in ipairs(macro.group) do
      local a = actions.of(m)
      if a and suggested[a.kind .. ":" .. a.id] then return true end
    end
    return false
  end
  return act ~= nil and act ~= false and suggested[act.kind .. ":" .. act.id] == true
end

local function signature()
  local mj, sj = jobs.current()
  local o = opts()
  return table.concat({
    tostring(mj), tostring(sj), o.size, o.gap, o.scale, M.active_ring(), mode.get(),
  }, ":")
end

local function build_geo(o)
  local sc = math.max(0.5, math.min(2.0, o.scale or 1))
  local s = math.floor(o.size * sc)
  local gap = math.floor(o.gap * sc)
  local R = math.floor(1.55 * (s + gap))
  local hub_r = math.floor(math.max(28 * sc, s * 0.68))
  local width = 2 * R + s + 2 * PAD
  local height = 2 * R + s + 2 * PAD
  local cx = width / 2
  local cy = height / 2

  local slices = {}
  local step = (2 * math.pi) / M.SLICES
  for i = 1, M.SLICES do
    local theta = -math.pi / 2 + (i - 1) * step
    local scx = cx + R * math.cos(theta)
    local scy = cy + R * math.sin(theta)
    slices[i] = {
      i = i,
      scx = scx,
      scy = scy,
      x = math.floor(scx - s / 2),
      y = math.floor(scy - s / 2),
    }
  end

  return {
    size = s,
    gap = gap,
    scale = sc,
    rings = M.RINGS,
    radius = R,
    hub_r = hub_r,
    width = width,
    height = height,
    cx = cx,
    cy = cy,
    slices = slices,
  }
end

local function open_group_list(ring, slice, macro, tries)
  local place = overlay.list_at("ovr_" .. slice)
  if not place and (tries or 0) < 8 then
    timer.after(0.03, function() open_group_list(ring, slice, macro, (tries or 0) + 1) end)
    return
  end
  chooser.open(macro, place, function(m) return is_suggested(m, actions.of(m)) end, ring)
end

function M.fire(ring, slice)
  if chooser.is_open() then
    if chooser.bar() == ring then
      chooser.pick(slice)
      return
    end
    chooser.close()
  end
  local mj, sj = jobs.current()
  if not mj then return end
  local macro = data.resolve(mj, sj, ring, slice)
  if not macro then return end
  if macro.group then
    open_group_list(ring, slice, macro)
    return
  end
  runner.run_checked(macro)
end

local function open_menu(ring, slice)
  local macro = slice and main and data.resolve(main, sub, ring, slice) or nil
  local items = {}
  if M.hooks.open_manager then
    items[#items + 1] = { "Open manager", M.hooks.open_manager }
  end
  items[#items + 1] = { moving and "Lock position" or "Move wheel", function() M.toggle_moving() end }
  local off = M.offset()
  if off.dx ~= 0 or off.dy ~= 0 then
    items[#items + 1] = { "Reset position", function() M.reset_pos() end }
  end
  for r = 1, M.RINGS do
    if r ~= ring then
      items[#items + 1] = { "Switch to Ring " .. r, function() M.set_ring(r) end }
    end
  end
  if slice and macro and main then
    items[#items + 1] = { "Clear slot", function()
      data.clear_slot(main, sub, ring, slice)
      M.rebuild()
      if M.hooks.changed then M.hooks.changed() end
    end }
  end
  local where = slice and ("Ring " .. ring .. ", Slice " .. slice) or nil
  menu.open("Radial", macro, where, items)
end

local function swap_slices(ring, from_i, to_i)
  if not main or from_i == to_i then return end
  data.swap(main, sub, ring, from_i, ring, to_i)
  M.rebuild()
  if M.hooks.changed then M.hooks.changed() end
end

local function drop_on_slice(ring, i, lib_id)
  if not main or not lib_id then return end
  data.assign(main, sub, ring, i, lib_id)
  slotview.flash(st, ring .. ":" .. i, draw)
  M.rebuild()
  if M.hooks.changed then M.hooks.changed() end
end

draw = function()
  if not mode.is_radial() or not geo or not eff then return end
  local ring = M.active_ring()
  overlay.radial({
    width = geo.width,
    height = geo.height,
    cx = geo.cx,
    cy = geo.cy,
    radius = geo.radius,
    hub_r = geo.hub_r,
    size = geo.size,
    scale = geo.scale,
    ring = ring,
    rings = geo.rings,
    open = open,
    moving = M.is_moving(),
    explicit_move = moving,
    offset = M.offset(),
    job_label = (main or "") .. "/" .. (sub or "-"),
    slices = geo.slices,
    eff = eff,
    shades = shades,
    edge = EDGE,
    st = st,
    hub_drag = hub_drag,
    suggested = is_suggested,
    glow = 0.65,
    fire = M.fire,
    menu = open_menu,
    swap = swap_slices,
    drop = drop_on_slice,
    toggle_open = function() M.toggle_open() end,
    stop_moving = function() M.set_moving(false) end,
    move_start = function()
      move_origin = M.offset()
    end,
    move_to = function(dx, dy)
      if not move_origin then move_origin = M.offset() end
      storage.character.hb_radial_offset = { dx = move_origin.dx + dx, dy = move_origin.dy + dy }
      draw()
    end,
    move_end = function()
      move_origin = nil
    end,
    hub_drag_start = function()
      hub_drag = { active = true, ring = nil }
      draw()
    end,
    hub_drag_move = function(dx, dy, deadzone)
      if not hub_drag then return end
      local r = M.ring_from_delta(dx, dy, deadzone)
      if r ~= hub_drag.ring then
        hub_drag.ring = r
        draw()
      end
    end,
    hub_drag_end = function()
      if not hub_drag then return end
      local r = hub_drag.ring
      hub_drag = nil
      if r then
        open = true
        M.set_ring(r)
      end
      draw()
    end,
    redraw = draw,
  })
end

function M.rebuild()
  built_sig = signature()
  if bar.is_hidden() or not settings.get("on") or not settings.get("visible") or not mode.is_radial() then
    overlay.clear("ovr")
    geo, eff, hub_drag = nil, nil, nil
    return
  end
  main, sub = jobs.current()
  if not main then
    built_sig = nil
    overlay.clear("ovr")
    return
  end
  geo = build_geo(opts())
  eff = data.effective(main, sub)
  M.recasts()
end

function M.recasts()
  if not mode.is_radial() or not geo or not eff then return end
  local r = game.recasts()
  local me = game.player()
  local ring = M.active_ring()
  shades = {}
  for i = 1, M.SLICES do
    local cell = eff[ring] and eff[ring][i]
    shades[ring .. ":" .. i] = cell and cell.macro and slotview.shade(cell.macro, r, me) or nil
  end
  draw()
end

events.on("suggestions", function(rows)
  if not mode.is_radial() then return end
  suggested = {}
  for _, r in ipairs(rows or {}) do
    if r.kind and r.id then suggested[r.kind .. ":" .. r.id] = true end
    for _, g in ipairs(r.group or {}) do suggested["spell:" .. g] = true end
  end
  draw()
end)

function M.tick()
  if signature() ~= built_sig then M.rebuild() end
end

function M.tile_drag_ended()
  if not mode.is_radial() or st.tile_at == nil then return end
  st.tile_at = nil
  draw()
end

function M.clear_drag()
  hub_drag = nil
  slotview.reset(st)
end

function M.hover_overlay(key)
  if key == st.hover then return end
  st.hover = key
  draw()
end

return M
