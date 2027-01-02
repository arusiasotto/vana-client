-- Wear Now must resolve support-job-only pieces (Vanadreams); pick.fits already allowed them.

local core = require("src.core")
local WHM, BLM = 3, 4
local HAT_ID = 15073
local HAT = { name = "Black Hat", slots = 1 << 4, jobs = 1 << BLM, level = 20 }

core.H = {
  player = function() return { main_job = WHM, main_level = 75, sub_job = BLM } end,
  equipment = function() return {} end,
  items = function(bag)
  return bag == 0 and { { bag = 0, slot = 1, id = HAT_ID, count = 1, locked = 0 } } or {} end,
  item = function(id) return id == HAT_ID and HAT or nil end,
  inject = function() end,
  now = function() return 0 end,
}

local ch = core.resolve({ [4] = { name = "Black Hat" } }, { log_names = false })
assert(#ch == 1 and ch[1].slot == 4, "sub-only head should be sent to equip")