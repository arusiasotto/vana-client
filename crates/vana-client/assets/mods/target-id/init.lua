-- Shows the current target's server ID on the HUD. Dragged, it stays where you put it.

local last_sig
local shown = false
local drag_from

local function place()
  local p = storage.account.place or {}
  return p.x or 0, p.y or 0
end

local function format_id(id, fmt)
  if fmt == "Hex" then
    return ("ID: 0x%08X"):format(id)
  elseif fmt == "Both" then
    return ("ID: %d (0x%08X)"):format(id, id)
  end
  return ("ID: %d"):format(id)
end

local function clear()
  if shown then hud.clear() end
  shown = false
  last_sig = nil
end

local function update()
  if not settings.get("on") then return clear() end
  local t = game.target()
  if not t or not t.id then return clear() end
  local scr = hud.screen()
  local u = scr.ui_scale
  local dx, dy = place()
  local fmt = settings.get("format") or "Decimal"
  local sig = table.concat({ t.id, fmt, scr.width, scr.height, u, dx, dy }, "|")
  if sig == last_sig then return end
  last_sig = sig
  shown = true
  local x = math.floor(scr.width / 2 + dx)
  local y = math.floor(scr.height * 0.08 + dy)
  hud.text("id", {
    x = x,
    y = y,
    text = format_id(t.id, fmt),
    size = 0.95,
    align = "center",
    colour = { 240, 235, 220 },
    bg = { 16, 18, 24, 190 },
    pad = math.floor(6 * u),
    outline = { 0, 0, 0, 220 },
  })
  hud.on("id", function(_, e)
    if e.kind == "drag_start" then
      drag_from = { place() }
    elseif (e.kind == "drag" or e.kind == "drag_end") and drag_from then
      storage.account.place = { x = drag_from[1] + e.dx, y = drag_from[2] + e.dy }
      last_sig = nil
      if e.kind == "drag_end" then
        drag_from = nil
        storage.save()
      end
    end
  end)
end

events.on("frame", update)
events.on("settings_changed", function()
  last_sig = nil
  update()
end)
