local runner = require("src.runner")

local WS = 0x20
local t = 0
local said
local sent = {}
local pending_cb
local target = { id = 500, hpp = 40 }

os.clock = function() return t end
runner.hooks.say = function(msg) said = msg end
game = {
  abilities = function() return { WS } end,
  spells = function() return {} end,
  target = function() return target end,
  action_ready = function() return true end,
}
res = { ability = function(id) return id == WS and { name = "Fast Blade" } end, spell = function() end }
actions = {
  weaponskill = function(id) sent[#sent + 1] = id end,
  when_done = function(fn) pending_cb = fn end,
}
commands = { run = function() end }

runner.LINK_GAP = 1
runner.run("t", { '/ws "Fast Blade" <t>', 'then /ws "Fast Blade" <t>' })
runner.tick()
assert(#sent == 1)
pending_cb({ state = "answered" })
target = { id = 500, hpp = 0 }
t = 2
runner.tick()
assert(not runner.running(), "a dead target stops the chain")
assert(said and said:find("target lost"))
assert(#sent == 1, "the then line is not sent")

said, sent, target = nil, {}, { id = 500, hpp = 40 }
runner.run("t", { '/ws "Fast Blade" <t>', 'then /ws "Fast Blade" <t>' })
runner.tick()
target = { id = 501, hpp = 100 }
runner.tick()
assert(not runner.running(), "a changed target stops the chain")
