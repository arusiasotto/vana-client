local runner = require("src.runner")

local A, B, C = 57, 81, 100
local t = 0
local sent = {}
local pending_cb

os.clock = function() return t end
actions = {
  cast = function(id) sent[#sent + 1] = id end,
  when_done = function(fn) pending_cb = fn end,
}
commands = { run = function() end }
game = {
  player = function() return { id = 1 } end,
  spells = function() return { A, B, C } end,
  action_ready = function() return true end,
}
res = {
  spell = function(id)
    if id == A then return { name = "Haste II" } end
    if id == B then return { name = "Refresh II" } end
    if id == C then return { name = "Enfire" } end
  end,
  ability = function() end,
}

runner.SPELL_GAP = 0
runner.LINK_GAP = 0

runner.run("t", {
  '/ma "Haste II" <me>',
  'then /ma "Refresh III" <me>',
  'then /ma "Enfire" <me>',
})

runner.tick()
t = t + 0.1
pending_cb({ state = "answered" })
runner.tick()
runner.tick()
t = t + 0.1
pending_cb({ state = "answered" })
runner.tick()
runner.tick()

assert(sent[1] == A, "first cast is haste")
assert(sent[2] == B, "second cast is refresh (then line must not be skipped)")