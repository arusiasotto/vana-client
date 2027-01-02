local runner = require("src.runner")

local TEMPER, ENFIRE = 493, 100
local t = 0
local sent = {}
local pending_cb

os.clock = function() return t end
actions = {
  cast = function(id, tgt) sent[#sent + 1] = ("cast:%d"):format(id) end,
  when_done = function(fn) pending_cb = fn end,
}
commands = { run = function() end }

game = {
  player = function() return { id = 1 } end,
  spells = function() return { TEMPER, ENFIRE } end,
  action_ready = function() return not game._cast end,
  _cast = nil,
}
res = {
  spell = function(id)
    if id == TEMPER then return { name = "Temper II", cast_time = 0 } end
    if id == ENFIRE then return { name = "Enfire", cast_time = 3 } end
  end,
  ability = function() end,
}

runner.SPELL_GAP = 0
runner.LINK_GAP = 0

runner.run("t", {
  '/ma "Temper II" <me>',
  'then /ma "Enfire" <me>',
  'then /ma "Gain-STR" <me>',
})

runner.tick()
t = 0.1
pending_cb({ state = "answered" })
runner.tick()
runner.tick()

game._cast = { spell = ENFIRE }
runner.tick()
assert(sent[#sent] == ("cast:%d"):format(ENFIRE), "enfire dispatches after temper when action_ready")
game._cast = nil
runner.tick()
assert(runner.running(), "enfire cast bar blocks ready until action_ready")