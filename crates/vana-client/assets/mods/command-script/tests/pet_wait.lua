local runner = require("src.runner")

local SIC = 0x200 + 100
local PET = 900
local t = 0
local sent = {}
local pending_cb

os.clock = function() return t end
game = {
  abilities = function() return { SIC } end,
  spells = function() return {} end,
  entity_by_tag = function(tag) return tag == "pet" and { id = PET } or nil end,
  action_ready = function() return true end,
}
res = { ability = function(id) return id == SIC and { name = "Sic" } end, spell = function() end }
actions = {
  ability = function(id) sent[#sent + 1] = id end,
  when_done = function(fn) pending_cb = fn end,
}
commands = { run = function(line) sent[#sent + 1] = line end }

runner.LINK_GAP = 0
runner.run("t", { '/pet "Sic" <t>', "then /echo next" })
runner.tick()
assert(sent[1] == SIC)
pending_cb({ state = "answered" })
t = 1
runner.tick()
assert(#sent == 1, "waits for the pet's move, not just the command's answer")
runner.on_action({ actor = 1, category = 11 })
runner.tick()
assert(#sent == 1, "another actor's move does not count")
runner.on_action({ actor = PET, category = 11 })
runner.tick()
runner.tick()
assert(sent[2] == "/echo next", "the pet's finished move releases the then line")
t = t + 1
runner.tick()
assert(not runner.running())

sent = {}
runner.run("t", { '/pet "Sic" <t>', "then /echo late" })
runner.tick()
pending_cb({ state = "answered" })
t = t + runner.PET_TIMEOUT + 1
runner.tick()
runner.tick()
runner.tick()
assert(sent[2] == "/echo late", "a pet command with no move goes on after the timeout")
