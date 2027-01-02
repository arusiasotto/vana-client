-- Target ID: formats the target's server ID (Decimal, Hex, Both), clears when no target or disabled, and saves drag position.

local E, texts, handlers, cleared, saved = {}, {}, {}, 0, 0
local S = { on = true, format = "Decimal" }
local target = nil

settings = { get = function(k) return S[k] end }
events = { on = function(n, f) E[n] = f end }
storage = {
  account = {},
  save = function() saved = saved + 1 end,
}
hud = {
  screen = function() return { width = 1280, height = 720, ui_scale = 1 } end,
  text = function(id, spec) texts[id] = spec end,
  on = function(id, fn) handlers[id] = fn end,
  clear = function()
    texts = {}
    cleared = cleared + 1
  end,
}
game = { target = function() return target end }

load(TEST.source("init.lua"), "@init.lua")()

-- No target: nothing drawn.
E.frame()
assert(texts.id == nil, "expected nothing drawn without a target")

-- Decimal format.
target = { id = 17604610 }
E.frame()
assert(texts.id and texts.id.text == "ID: 17604610", "got: " .. tostring(texts.id and texts.id.text))

-- Hex format.
S.format = "Hex"
E.settings_changed()
assert(texts.id and texts.id.text == "ID: 0x010CA002", "got: " .. tostring(texts.id and texts.id.text))

-- Both format.
S.format = "Both"
E.settings_changed()
assert(texts.id and texts.id.text == "ID: 17604610 (0x010CA002)", "got: " .. tostring(texts.id and texts.id.text))

-- Dragging moves and persists on drag_end.
handlers.id("id", { kind = "drag_start" })
handlers.id("id", { kind = "drag", dx = 25, dy = -10 })
assert(storage.account.place.x == 25 and storage.account.place.y == -10)
handlers.id("id", { kind = "drag_end", dx = 30, dy = -15 })
assert(storage.account.place.x == 30 and storage.account.place.y == -15 and saved == 1)

-- Clearing target clears HUD.
target = nil
E.frame()
assert(texts.id == nil and cleared >= 1)

-- Disabling setting clears HUD.
target = { id = 17604610 }
E.frame()
assert(texts.id ~= nil)
S.on = false
E.settings_changed()
assert(texts.id == nil)
