-- Trust client helpers, server auto-gear, and [VG ...] chat protocol (v1).

storage = { character = { trustgear = {} } }
settings = { get = function(k) return k == "on" end }
game = { party = function() return {} end }
res = setmetatable({}, { __index = function() return function() return nil end end })
local sent = {}
commands = { run = function(line) sent[#sent + 1] = line end }
filters = { chat = function() end }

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
assert(snap.info and snap.info_version == 0)
trusts.command({ "off" })
assert(not trusts.enabled())
trusts.command({ "on" })
assert(trusts.enabled())

-- Server gear picking: /vanatrust auto on|off sends !trustgear auto on|off.
trusts.command({ "auto", "on" })
assert(sent[#sent] == "/say !trustgear auto on")
assert(trusts.auto_gear_state() == true)
trusts.command({ "auto", "off" })
assert(sent[#sent] == "/say !trustgear auto off")
assert(trusts.auto_gear_state() == false)

-- Chat filter hides [VG ...] protocol lines (both v0 5-field and v1 7-field with save1) without touching game state.
game.items = function() error("game state is not available here") end
game.party = function() error("game state is not available here") end
assert(trusts.filter("[VG trust] 16777217|Kupofried|3|0|75") == false, "[VG trust] v0 is hidden")
assert(trusts.filter("[VG trust] 16777218|Amchuchu|7|1|99|20|save1") == false, "[VG trust] v1 save1 is hidden")
assert(trusts.filter("[VG uses] 16777217|cure_iv:cure") == false, "[VG uses] is hidden")
assert(trusts.filter("[VG off] 16777217|cureiv") == false, "[VG off] is hidden")
assert(trusts.filter("[VG saved] 16777218|20|1") == false, "[VG saved] is hidden")

local uses = trusts.uses_of({ id = 16777217 })
assert(#uses == 1 and uses[1].name == "cure_iv" and uses[1].off == true, "uses + off state parsed")

-- Multi-chunk [VG uses] lines append without dropping earlier chunks (even when arriving before [VG trust]).
assert(trusts.filter("[VG uses] 16777219|corsair_roll:ability,fire_shot:ability") == false)
assert(trusts.filter("[VG uses] 16777219|savage_blade:weaponskill,fire_shot:ability") == false)
assert(trusts.filter("[VG trust] 16777219|Qultada|17|0|99|100|save1") == false)
local quses = trusts.uses_of({ id = 16777219 })
assert(#quses == 3 and quses[1].name == "corsair_roll" and quses[3].name == "savage_blade",
  "multi-chunk [VG uses] keeps all actions and deduplicates")
