local runner = require("src.runner")

local ENFIRE, GAIN = 100, 486
local t = 0
local sent = {}
local pending_cb
os.clock = function() return t end

game = {
  player = function() return { id = 1 } end,
  spells = function() return { ENFIRE, GAIN } end,
  action_ready = function() return true end,
}
actions = {
  cast = function(id) sent[#sent + 1] = id end,
  when_done = function(fn) pending_cb = fn end,
}
commands = { run = function() end }
res = {
  spell = function(id)
    if id == ENFIRE then return { name = "Enfire", cast_time = 3 } end
    if id == GAIN then return { name = "Gain-STR" } end
  end,
  ability = function() end,
}

runner.SPELL_GAP = 0
runner.LINK_GAP = 0
runner.run("t", { '/ma "Enfire" <me>', 'then /ma "Gain-STR" <me>' })
runner.tick()
assert(#sent == 1 and sent[1] == ENFIRE, "enfire dispatched")
t = 0.3
pending_cb({ state = "answered" })
runner.tick()
runner.tick()
assert(runner.running(), "chain advances after when_done answered")