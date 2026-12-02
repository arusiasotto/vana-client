-- Location panel, two rows at a fixed width:
--   NE  Bastok Markets        F-11
--   Sun. 14:35        Clear - 3:42 PM

local W = require("modules.where.style")

local WIN, CANVAS = "mui_where", "c"
local HUD_PREFIX = "mui_where_"
local HUD_PARTS = { "bg", "dir", "zone", "grid", "vana", "right" }

local active, native_hidden
local last_sig, last_place, place_sig, dock_side

local DUMMY = { dir = "N", zone = "Preview Zone", grid = "F-7", vana = "Sun. 12:00", right = "Clear - 12:00" }

local function overlay_mode()
  return settings.get("party_display") == "Overlay"
end

local function layout_mode()
  return settings.get("layout_all_panels")
end

local function hide_native(want)
  if not settings.get("where_hide_native") then return end
  if want and not native_hidden then
    ui.native.hide("compass", true)
    native_hidden = true
  elseif not want and native_hidden then
    ui.native.hide("compass", false)
    native_hidden = nil
  end
end

local function compass_dir(h)
  if not h then return "?" end
  local labels = { "E", "SE", "S", "SW", "W", "NW", "N", "NE" }
  return labels[math.floor(h / (math.pi / 4) + 0.5) % 8 + 1]
end

local function shorten(s, n)
  if #s <= n then return s end
  return s:sub(1, n - 1) .. "..."
end

local function content()
  local p = game.player()
  if not p or p.name == "" then return layout_mode() and DUMMY or nil end
  local zid = game.zone()
  local t = game.time()
  local wid = game.weather()
  local clock = game.clock()
  local right = (wid and res.weather(wid)) or "?"
  if clock and clock.earth and clock.earth ~= "" then right = right .. " - " .. clock.earth end
  return {
    dir = compass_dir(p.heading),
    zone = shorten((zid and res.zone(zid)) or "?", W.ZONE_MAX),
    grid = game.info().map_grid or "",
    vana = t and ("%s %02d:%02d"):format(res.day(t.weekday) or "?", t.hour, t.minute) or "",
    right = right,
  }
end

local function sig_of(c)
  return c and table.concat({ c.dir, c.zone, c.grid, c.vana, c.right }, "\1") or ""
end

-- Each piece of the panel: offsets in panel units from its top left.
local function pieces(c)
  local y1, y2 = W.PAD, W.PAD + W.ROW_H
  local xr = W.FRAME_W - W.PAD
  return {
    dir = { x = W.PAD, y = y1, text = c.dir, colour = W.GOLD, font = "bold" },
    zone = { x = W.ZONE_X, y = y1, text = c.zone, colour = W.INK, font = "bold" },
    grid = { x = xr, y = y1, text = c.grid, colour = W.MUTED, align = "right" },
    vana = { x = W.PAD, y = y2, text = c.vana, colour = W.INK },
    right = { x = xr, y = y2, text = c.right, colour = W.MUTED, align = "right" },
  }
end

local function frame_h()
  return 2 * W.ROW_H + 2 * W.PAD
end

local function canvas_draw(c)
  local d = {}
  for _, k in ipairs({ "dir", "zone", "grid", "vana", "right" }) do
    local p = pieces(c)[k]
    d[#d + 1] = { type = "text", x = p.x, y = p.y, text = p.text, size = W.SIZE, colour = p.colour,
      font = p.font, align = p.align, outline = W.OUTLINE }
  end
  return d
end

local function remember_window_place()
  if not ui.is_open(WIN) then return end
  local b = ui.bounds(WIN, CANVAS)
  if not b then return end
  local ps = ("%d,%d"):format(math.floor(b.x), math.floor(b.y))
  if ps == place_sig then return end
  place_sig = ps
  last_place = { x = math.floor(b.x), y = math.floor(b.y) }
  storage.account.mui_where_place = last_place
  storage.save()
end

local function overlay_origin(u)
  if last_place then return last_place.x, last_place.y end
  local place = storage.account.mui_where_place
  if place and type(place.x) == "number" then
    return math.floor(place.x), math.floor(place.y)
  end
  local rect = ui.native.rect("where")
  if rect and rect.shown then
    return math.floor(rect.x), math.floor(rect.y)
  end
  return math.floor(12 * u), math.floor(12 * u)
end

local function refresh_window(c)
  if not c then
    ui.close(WIN)
    return
  end
  local draw = canvas_draw(c)
  if not ui.is_open(WIN) then
    ui.window(WIN, {
      edge = true, grow = "up", title = "Location",
      elements = { { type = "canvas", id = CANVAS, w = W.FRAME_W, h = frame_h(), draw = draw } },
    })
    ui.open(WIN)
  else
    ui.update(WIN, CANVAS, { draw = draw })
  end
  remember_window_place()
end

local function clear_overlay()
  for _, k in ipairs(HUD_PARTS) do hud.remove(HUD_PREFIX .. k) end
end

local function draw_overlay(c)
  remember_window_place()
  clear_overlay()
  if not c then return end
  local u = hud.screen().ui_scale or 1
  local x0, y0 = overlay_origin(u)
  hud.rect(HUD_PREFIX .. "bg", { x = x0, y = y0, w = W.FRAME_W * u, h = frame_h() * u, colour = W.BACK,
    round = 4 * u, layer = 3 })
  for k, p in pairs(pieces(c)) do
    hud.text(HUD_PREFIX .. k, { x = x0 + p.x * u, y = y0 + p.y * u, text = p.text, size = W.SIZE,
      colour = p.colour, font = p.font, align = p.align, outline = W.OUTLINE, layer = 4 })
  end
end

local function tick()
  if not active then return end
  local p = game.player()
  if not p or p.name == "" then return end
  local c = content()
  local sig = sig_of(c) .. "#" .. (dock_side or "") .. (overlay_mode() and "O" or "W")
  if sig == last_sig then
    if not overlay_mode() then remember_window_place() end
    return
  end
  last_sig = sig
  if overlay_mode() then
    ui.close(WIN)
    draw_overlay(c)
  else
    clear_overlay()
    refresh_window(c)
  end
end

ui.on(WIN, function(_, e)
  if not active then return end
  if e.kind == "dock" then
    dock_side = e.side
    last_sig = nil
    place_sig = nil
  end
end)

local M = {}

function M.enable()
  active = true
  hide_native(true)
  last_sig, place_sig = nil, nil
  local place = storage.account.mui_where_place
  if place and type(place.x) == "number" then last_place = place end
  tick()
end

function M.disable()
  active = false
  hide_native(false)
  clear_overlay()
  ui.close(WIN)
  last_sig, last_place, place_sig = nil, nil, nil
end

events.on("frame", tick)
events.on("zone_change", function() last_sig = nil end)
events.on("weather_change", function() last_sig = nil end)

return M