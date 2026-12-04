-- resolve() must not treat optimistic in-flight sends as worn; wear retries when packets never land.

local core = require("src.core")

local T, EQ, out = 0, { [4] = { bag = 0, slot = 9, id = 100 } }, {}
core.H = {
  player = function() return { main_job = 4, main_level = 99 } end,
  equipment = function() return EQ end,
  items = function(bag)
    if bag == 0 then return { { bag = 0, slot = 9, id = 100, count = 1, locked = 0 },
      { bag = 0, slot = 2, id = 200, count = 1, locked = 0 } } end
    return {}
  end,
  item = function(id)
    if id == 100 then return { name = "Old Hat", slots = 1 << 4, level = 1, jobs = 0xffff } end
  if id == 200 then return { name = "Nuke Hat", slots = 1 << 4, level = 1, jobs = 0xffff } end
  end,
  inject = function(d) out[#out + 1] = d end,
  now = function() return T end,
}
core.record = core.H.item

out = {}
core.send(core.packets(core.resolve({ [4] = { name = "Nuke Hat" } }, { log_names = false }), "single"))
assert(#out == 1, "first wear sends the swap")

EQ[4] = { bag = 0, slot = 9, id = 100 }
T = 0.5
local again, _ = core.resolve({ [4] = { name = "Nuke Hat" } }, { log_names = false })
assert(#again == 0, "in-flight send waits instead of duplicating")

T = 3
assert(not core.wants_met({ [4] = { name = "Nuke Hat" } }, { log_names = false }), "server still on old hat")
again = core.resolve({ [4] = { name = "Nuke Hat" } }, { log_names = false, force = true })
assert(#again == 1 and again[1].id == 200, "after hold expires, force retries the swap")