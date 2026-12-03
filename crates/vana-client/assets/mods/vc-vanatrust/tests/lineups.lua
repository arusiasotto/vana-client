-- Learned trust spells: id 896..1023 from game.spells() (same as trust-lineups).

storage = { character = {}, save = function() end }
settings = { get = function(k) return k == "summon_slots" and "Auto" or nil end }
game = {
  spells = function() return { 897, 900, 50 } end,
  party = function() return {} end,
  player = function() return nil end,
  key_items = function() return {} end,
}
res = {
  spell = function(id)
    if id == 897 then return { name = "Shantotto", cast_time = 5 } end
    if id == 900 then return { name = "Nanaa Mihgo", cast_time = 5 } end
    return nil
  end,
  key_item = function() return nil end,
}
commands = { run = function() end }
events = { on = function() end }

local lineups = require("src.lineups")

assert(lineups.max_slots() == 3 and lineups.known_count() == 2)
game.key_items = function() return { 2884 } end
assert(lineups.max_slots() == 4)
game.key_items = function() return { 2884, 2887 } end
assert(lineups.max_slots() == 5)
game.key_items = function() return {} end
assert(lineups.max_slots() == 3)
assert(#lineups.trim({ "A", "B", "C", "D" }) == 3)
local names = lineups.known_names()
assert(#names == 2)

local ok, saved = lineups.save_lineup("test", { "Shantotto", "Nanaa Mihgo" })
assert(ok and saved[1] == "Shantotto")
assert(lineups.get_lineup("test")[2] == "Nanaa Mihgo")
lineups.set_lead("test", "Shantotto")
assert(lineups.get_lead("test") == "Shantotto")
assert(lineups.lead_server_name("Apururu (UC)") == "Apururu")
assert(lineups.same_spell("Shantotto II", "Shantotto"))
assert(not lineups.same_spell("Shantotto", "Nanaa Mihgo"))