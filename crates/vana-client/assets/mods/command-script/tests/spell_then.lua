local match = require("src.match")
local runner = require("src.runner")

local HASTE = 57
local REFRESH = 81
local pending_cb

game = {
  player = function() return { id = 0x42 } end,
  spells = function() return { HASTE, REFRESH } end,
  action_ready = function() return true end,
}
actions = {
  cast = function() end,
  when_done = function(fn) pending_cb = fn end,
}
res = {
  spell = function(id)
    if id == HASTE then return { name = "Haste II" } end
    if id == REFRESH then return { name = "Refresh II" } end
  end,
  ability = function() end,
}

match.lookup_spell("Haste II")
assert(match.lookup_spell("Haste II").wire == HASTE)
assert(match.lookup_spell("Refresh III").wire == REFRESH)
assert(match.lookup_spell("Refresh III").name == "Refresh II")

runner.SPELL_GAP = 0
runner.LINK_GAP = 0
runner.run("t", { '/ma "Haste II" <me>', 'then /ma "Refresh III" <me>' })
runner.tick()
pending_cb({ state = "answered" })
runner.tick()
runner.tick()
assert(runner.running(), "haste finish advances script")