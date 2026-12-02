local runner = require("src.runner")

local said, ran = nil, {}
runner.hooks.say = function(msg) said = msg end
game = { spells = function() return {} end, action_ready = function() return true end }
res = { spell = function() end, ability = function() end }
actions = { when_done = function() end }
commands = { run = function(line) ran[#ran + 1] = line end }

runner.run("t", { '/ma "Not A Spell" <t>', "/echo after" })
runner.tick()
assert(not runner.running(), "an unknown spell stops the script")
assert(said and said:find("unknown"), "and says why")
assert(#ran == 0)
