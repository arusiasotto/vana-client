-- Trust client helpers and snapshot shape (the engine is tested in tests/engine.lua).

storage = { character = { trustgear = { own = {}, sent = {} } } }
settings = { get = function(k) return k == "on" end }
game = { party = function() return {} end }
res = setmetatable({}, { __index = function() return function() return nil end end })
commands = { run = function() end }
filters = { chat = function() end }

mods = {
  call = function() return false end,
  provide = function() end,
}

local trusts = require("src.trusts")

local opened
trusts.window = function() opened = true end
trusts.command({})
assert(opened, "bare /vanatrust opens the window")
opened = nil
trusts.command({ "window" })
assert(opened, "/vanatrust window opens the window")

assert(trusts.key("Savage Blade") == "savageblade" and trusts.pretty("cure_iv") == "Cure IV")
local snap = trusts.snapshot()
assert(snap.info and snap.own and snap.sent and snap.info_version == 0)
trusts.command({ "off" })
assert(not trusts.enabled())
trusts.command({ "on" })
assert(trusts.enabled())
-- The chat filter runs where game state cannot be read: answers are hidden and the bag scan waits for the timer.
game.items = function() error("game state is not available here") end
assert(trusts.filter("[VG trust] 16777217|Kupofried|3|0|75") == false, "[VG trust] is hidden")
assert(trusts.filter("[VG uses] 16777217|cure_iv:cure") == false, "[VG uses] is hidden")
assert(require("src.bags").due, "the bag scan is left for the timer")

game.party = function() error("game state is not available here") end
assert(trusts.filter("[VG trust] 16777217|Arciela|1|0|99") == false)
assert(trusts.filter("Arciela: engaged (12), weaponskill (3)") == false, "a trust listing is hidden without game.party")
