local runner = require("src.runner")

local t = 0
local ran = {}
os.clock = function() return t end
game = { spells = function() return {} end, abilities = function() return {} end, action_ready = function() return true end }
res = { spell = function() end, ability = function() end }
actions = { when_done = function() end }
commands = { run = function(line) ran[#ran + 1] = line end }

runner.run("t", { "/echo a", "then /echo b", "/echo c" })
for _ = 1, 3 do
  t = t + 1
  runner.tick()
end
assert(#ran == 3 and ran[2] == "/echo b" and ran[3] == "/echo c", "a then after a plain command skips no line")
