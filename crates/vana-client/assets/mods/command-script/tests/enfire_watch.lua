local runner = require("src.runner")
local match = require("src.match")

local ENFIRE, ENFIRE_II, GAIN = 100, 312, 486
local t = 0
local sent = {}
local pending_cb

os.clock = function() return t end
game = {
  player = function() return { id = 1 } end,
  spells = function() return { ENFIRE_II, GAIN } end,
  action_ready = function() return not game._cast end,
  _cast = nil,
}
actions = {
  cast = function(id) sent[#sent + 1] = id end,
  when_done = function(fn) pending_cb = fn end,
}
commands = { run = function() end }
res = {
  spell = function(id)
    if id == ENFIRE then return { name = "Enfire" } end
    if id == ENFIRE_II then return { name = "Enfire II" } end
    if id == GAIN then return { name = "Gain-STR" } end
  end,
  ability = function() end,
}

match.clear_spell_cache()
local step = match.lookup_spell("Enfire")
assert(step.wire == ENFIRE_II, "Enfire script picks learned Enfire II")

runner.SPELL_GAP = 0
runner.LINK_GAP = 0
runner.run("t", { '/ma "Enfire" <me>', 'then /ma "Gain-STR" <me>' })
runner.tick()
assert(sent[1] == ENFIRE_II)
t = 0.1
game._cast = { spell = ENFIRE_II }
pending_cb({ state = "answered" })
runner.tick()
runner.tick()
assert(#sent == 1, "waits while the client is not ready")
t = 0.2
game._cast = nil
runner.tick()
assert(sent[2] == GAIN, "Gain-STR casts once the client is ready")
