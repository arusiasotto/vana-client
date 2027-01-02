-- c2s 0x051: count then one entry per change (index, slot, bag), matching the client /equipset packet.

local core = require("src.core")
core.H.equipment = function() return {} end
core.H.now = function() return 0 end

local list = { { index = 7, slot = 4, bag = 0, id = 1 } }
local d = core.packets(list, "set")[1]
local body = d:sub(5)
assert(body:byte(1) == 1, "one piece")
local index, slot, bag = string.unpack("BBB", body, 5)
assert(index == 7 and slot == 4 and bag == 0, "head entry in the compact equipset body")