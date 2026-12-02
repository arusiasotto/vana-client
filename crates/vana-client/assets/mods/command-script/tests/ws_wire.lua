local match = require("src.match")

local wid = 0x20
game = {
  abilities = function() return { wid } end,
  spells = function() return {} end,
}
res = { ability = function(id) return id == wid and { name = "Fast Blade" } end, spell = function() end }

local step = match.lookup_ws("Fast Blade")
assert(step and step.kind == "ws" and step.wire == wid)
assert(match.from_line('/ws "Fast Blade" <t>').wire == wid)
assert(match.from_line('/ws "Savage Blade" <t>') == nil, "unknown weapon skill")
