local match = require("src.match")
local runner = require("src.runner")

local pending_cb

game = {
  player = function() return { id = 0x42 } end,
  abilities = function() return { 0x200 + 50 } end,
  spells = function() return {} end,
  action_ready = function() return true end,
}
actions = {
  ability = function() end,
  when_done = function(fn) pending_cb = fn end,
}
res = {
  ability = function(id) return id == 0x200 + 50 and { name = "Composure" } or nil end,
  spell = function() end,
}

local step = match.lookup_ja("Composure")
assert(step and step.wire == 50)

runner.SPELL_GAP = 0
runner.run("t", { '/ja "Composure" <me>', 'then /ma "Haste II" <me>' })
runner.tick()
pending_cb({ state = "answered", kind = "ja", id = 50 })
runner.tick()
runner.tick()
assert(runner.running(), "recognizes ja when_done answered")