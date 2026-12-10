-- Named weapon loadouts for macros: /vg wp save, apply, list, and plan.For uses pinned weapons.

local RING = (1 << 13) | (1 << 14)
local WHM, ALL = 1 << 3, 0x1fe
local ITEMS = {
  [1106] = { name = "Mind Ring", slots = RING, jobs = WHM, races = ALL, level = 1, description = "MND+4" },
  [16385] = { name = "Cesti", slots = 1, jobs = WHM, races = ALL, level = 1, skill = 11, description = "DMG:3" },
}
local BAG = { { slot = 1, id = 1106 }, { slot = 2, id = 16385 } }
game = {
  player = function()
    return { name = "Tester", id = 100, main_job = 3, main_level = 75, sub_job = 0, sub_level = 0, status = 0 }
  end,
  entity = function() return { race = 1 } end,
  items = function(bag)
    if bag ~= 0 then return {} end
    local t = {}
    for _, b in ipairs(BAG) do t[#t + 1] = { bag = 0, slot = b.slot, id = b.id, count = 1, locked = 0 } end
    return t
  end,
  time = function() return { weekday = 1 } end,
  weather = function() return 0 end,
  buffs = function() return {} end,
  equipment = function() return {} end,
}
res = setmetatable({
  item = function(id) return ITEMS[id] end,
  job = function(id) return ({ "WAR", "MNK", "WHM" })[id] end,
}, { __index = function() return function() return nil end end })
storage = { character = { builder = { jobs = {}, modes = {} } } }
settings = { get = function(k) return k ~= "engine" end }

local run = require("src.build.run")
local vg = require("src.vg")
run.RANGES = { { 1106, 16386 } }
run.refresh_bags(false)
run.pump_idle()

assert(run.set_weapon("main", "Mind Ring"))
assert(run.save_weapon_preset("ring"))
assert(run.set_weapon("main", "Cesti"))
assert(run.save_weapon_preset("club"))
assert(run.apply_weapon_preset("ring"))
assert(run.pieces("Idle")[0].name == "Mind Ring")
assert(run.apply_weapon_preset("nope") == false)

local spec = run.parse_weapon_spec({ "main", "Cesti", "sub", "none" }, 1)
assert(spec.main == "Cesti" and spec.sub == "none")
assert(run.save_weapon_preset("dw", spec))

local said = {}
chat.add = function(t) said[#said + 1] = t end
vg.command({ "wp", "list" }, { window = function() end, reload = function() end, file = function() end })
assert(said[1]:find("ring") and said[1]:find("club"), said[1])

said = {}
vg.command({ "w", "club", "hybrid" }, { window = function() end, reload = function() end, file = function() end })
assert(said[1]:find("Cesti") and said[2]:find("hybrid"), (said[1] or "") .. " " .. (said[2] or ""))