local runner = require("src.runner")

local ENFIRE = 100
local t = 0
local pending_cb
os.clock = function() return t end

game = {
  player = function() return { id = 1 } end,
  spells = function() return { ENFIRE } end,
  action_ready = function() return true end,
}
actions = {
  cast = function() end,
  when_done = function(fn) pending_cb = fn end,
}
commands = { run = function() end }
res = {
  spell = function(id)
    if id == ENFIRE then return { name = "Enfire", cast_time = 0 } end
  end,
  ability = function() end,
}

runner.SPELL_GAP = 0
runner.LINK_GAP = 0
runner.run("t", { '/ma "Enfire" <me>', 'then /ma "Gain-STR" <me>' })
runner.tick()
pending_cb({ state = "answered" })
t = 0.1
runner.tick()
runner.tick()
assert(runner.running(), "instant spell chains via when_done")