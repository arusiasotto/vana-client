-- Hotbars' radial mode: HUD-only (no panel), round center button with outer round buttons hidden until pressed,
-- and cardinal N/E/S/W drag on the center button switching between 4 sets of 8.

local abilities = {
  [870] = { name = "Ignis", kind = 21, targets = 1, recast = 5 },
  [877] = { name = "Tenebrae", kind = 21, targets = 1, recast = 5 },
}
res = {
  spell = function() end,
  ability = function(id) return abilities[id] end,
  job = function(id) return ({ [22] = "RUN" })[id] end,
}
game = {
  player = function() return { main_job = 22, sub_job = 0 } end,
  spells = function() return {} end,
  abilities = function() return { 870, 877 } end,
  find_items = function() return {} end,
  recasts = function() return { spells = {}, abilities = {}, totals = { spells = {}, abilities = {} } } end,
}
chat = { add = function() end }
SENT = {}
commands.run = function(line) SENT[#SENT + 1] = line end
actions.ability = function(id, t) SENT[#SENT + 1] = ('/ja "%s" %s'):format(res.ability(id).name, t or "") end

local data = require("src.data")
data.init({ read = function() return nil end, write = function() end, decode = json.decode, encode = json.encode })

local OVER = { on = true, visible = true, mode = "Radial", display = "Window", size = 52, gap = 4 }
local real_get = settings.get
settings.get = function(k) if OVER[k] ~= nil then return OVER[k] end return real_get(k) end

local mode = require("src.mode")
assert(mode.get() == mode.RADIAL and mode.is_radial())

local SPECS = {}
local real_window = ui.window
ui.window = function(id, spec) SPECS[id] = spec; return real_window(id, spec) end

local HUD_ELEMS, HUD_ICONS, HUD_TEXTS, HUD_HANDLERS = {}, {}, {}, {}
local real_rect = hud.rect
hud.rect = function(id, spec) HUD_ELEMS[id] = spec; return real_rect(id, spec) end
local real_icon = hud.icon
hud.icon = function(id, spec) HUD_ICONS[id] = spec; return real_icon(id, spec) end
local real_text = hud.text
hud.text = function(id, spec) HUD_TEXTS[id] = spec; return real_text(id, spec) end
local real_remove = hud.remove
hud.remove = function(id)
  HUD_ELEMS[id], HUD_ICONS[id], HUD_TEXTS[id] = nil, nil, nil
  return real_remove(id)
end
local real_hud_on = hud.on
hud.on = function(id, fn) HUD_HANDLERS[id] = fn; return real_hud_on(id, fn) end
local real_hud_off = hud.off
hud.off = function(id) HUD_HANDLERS[id] = nil; return real_hud_off(id) end

local radial = require("src.radial")

-- Cardinal ring mapping: N = 1, E = 2, S = 3, W = 4, nil inside deadzone.
assert(radial.ring_from_delta(0, 0, 15) == nil, "deadzone cancels")
assert(radial.ring_from_delta(0, -60, 15) == 1, "north is ring 1")
assert(radial.ring_from_delta(60, 0, 15) == 2, "east is ring 2")
assert(radial.ring_from_delta(0, 60, 15) == 3, "south is ring 3")
assert(radial.ring_from_delta(-60, 0, 15) == 4, "west is ring 4")

-- Assign macros to Ring 1 Slice 1 and Ring 4 Slice 8.
local ignis = data.save_entry("RUN", nil, { name = "Ignis", action = { kind = "ja", name = "Ignis", target = "me" },
  lines = { "/p Ignis up" } })
local tenebrae = data.save_entry("RUN", nil, { name = "Tenebrae", action = { kind = "ja", name = "Tenebrae", target = "me" } })
data.assign("RUN", nil, 1, 1, ignis)
data.assign("RUN", nil, 4, 8, tenebrae)

radial.rebuild()
assert(SPECS.radial == nil, "no panel window created for radial")
assert(HUD_ELEMS.ovr_hub ~= nil, "center button drawn")
assert(HUD_ELEMS.ovr_hub.round == HUD_ELEMS.ovr_hub.w / 2, "center button is round")
assert(HUD_ELEMS.ovr_1 == nil and HUD_ELEMS.ovr_8 == nil, "outer buttons hidden until center button pressed")

-- Pressing the center button opens the current ring with 8 round buttons.
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "click", button = "left" })
assert(radial.is_open(), "center press opens ring")
assert(HUD_ELEMS.ovr_1 ~= nil and HUD_ELEMS.ovr_8 ~= nil, "all 8 outer buttons shown")
assert(HUD_ELEMS.ovr_1.round == HUD_ELEMS.ovr_1.w / 2, "outer buttons are round")

-- Pressing a round slice fires its macro.
SENT = {}
HUD_HANDLERS.ovr_1("ovr_1", { kind = "click", button = "left" })
assert(SENT[1] == '/ja "Ignis" <me>' and SENT[2] == "/p Ignis up", "slice 1 fires Ignis")

-- Pressing the center button again hides the outer buttons.
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "click", button = "left" })
assert(not radial.is_open() and HUD_ELEMS.ovr_1 == nil, "center press closes ring")

-- Pressing and dragging the center button in cardinal directions switches between the 4 rings.
local hcx = HUD_ELEMS.ovr_hub.x + HUD_ELEMS.ovr_hub.w / 2
local hcy = HUD_ELEMS.ovr_hub.y + HUD_ELEMS.ovr_hub.h / 2

HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag_start", x = hcx, y = hcy })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag", x = hcx + 80, y = hcy })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag_end", x = hcx + 80, y = hcy })
assert(radial.active_ring() == 2 and radial.is_open(), "east drag switches to ring 2")

HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag_start", x = hcx, y = hcy })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag", x = hcx, y = hcy + 80 })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag_end", x = hcx, y = hcy + 80 })
assert(radial.active_ring() == 3, "south drag switches to ring 3")

HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag_start", x = hcx, y = hcy })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag", x = hcx - 80, y = hcy })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag_end", x = hcx - 80, y = hcy })
assert(radial.active_ring() == 4, "west drag switches to ring 4")

-- Ring 4 Slice 8 fires Tenebrae.
SENT = {}
HUD_HANDLERS.ovr_8("ovr_8", { kind = "click", button = "left" })
assert(SENT[1] == '/ja "Tenebrae" <me>', "ring 4 slice 8 fires Tenebrae")

-- Dragging back into the deadzone keeps the current ring.
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag_start", x = hcx, y = hcy })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag", x = hcx, y = hcy - 80 })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag", x = hcx, y = hcy })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag_end", x = hcx, y = hcy })
assert(radial.active_ring() == 4, "deadzone release keeps current ring")

-- Radial HUD elements belong to the 'radial' HUD window, center icons, place labels below, and scale with radial_scale.
assert(HUD_ELEMS.ovr_hub.window == "radial", "hub uses radial HUD window")
assert(HUD_ELEMS.ovr_1.window == "radial", "slices use radial HUD window")
assert(HUD_TEXTS.ovr_8_l.y > HUD_ELEMS.ovr_8.y + HUD_ELEMS.ovr_8.h, "button name is below the circle")
local base_hub_w, base_slice_w, base_icon_sz = HUD_ELEMS.ovr_hub.w, HUD_ELEMS.ovr_8.w, HUD_ICONS.ovr_8_i.size
OVER.radial_scale = 150
radial.rebuild()
assert(HUD_ELEMS.ovr_hub.w > base_hub_w and HUD_ELEMS.ovr_8.w > base_slice_w, "radial_scale 150% enlarges wheel")
assert(HUD_ICONS.ovr_8_i.size > base_icon_sz, "icon scales with button")
assert(math.abs((HUD_ICONS.ovr_8_i.x + HUD_ICONS.ovr_8_i.size / 2) - (HUD_ELEMS.ovr_8.x + HUD_ELEMS.ovr_8.w / 2)) <= 1, "icon stays horizontally centered")
assert(math.abs((HUD_ICONS.ovr_8_i.y + HUD_ICONS.ovr_8_i.size / 2) - (HUD_ELEMS.ovr_8.y + HUD_ELEMS.ovr_8.h / 2)) <= 1, "icon stays vertically centered")

-- Mod-only move mode: dragging the center button moves the wheel and tapping locks it.
local start_x, start_y = HUD_ELEMS.ovr_hub.x, HUD_ELEMS.ovr_hub.y
radial.set_moving(true)
assert(radial.is_moving())
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag_start", x = hcx, y = hcy })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag", dx = 100, dy = -50 })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag_end", dx = 100, dy = -50 })
assert(HUD_ELEMS.ovr_hub.x > start_x and HUD_ELEMS.ovr_hub.y < start_y, "move mode shifts wheel")
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "click", button = "left" })
assert(not radial.is_moving(), "tap locks move mode")
radial.reset_pos()
assert(HUD_ELEMS.ovr_hub.x == start_x and HUD_ELEMS.ovr_hub.y == start_y, "reset_pos restores center")

-- When //hb manager is open (hooks.editing), dragging the center button moves the wheel too.
local mgr_open = true
radial.hooks.editing = function() return mgr_open end
radial.rebuild()
assert(radial.is_moving(), "editing hook enables move mode")
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag_start", x = hcx, y = hcy })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag", dx = -40, dy = 30 })
HUD_HANDLERS.ovr_hub("ovr_hub", { kind = "drag_end", dx = -40, dy = 30 })
assert(HUD_ELEMS.ovr_hub.x < start_x and HUD_ELEMS.ovr_hub.y > start_y, "editing drag moves wheel")
mgr_open = false
radial.hooks.editing = nil
radial.reset_pos()
