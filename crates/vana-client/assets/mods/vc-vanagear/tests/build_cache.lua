-- Manual builds: save per job, reload when the same gear is still in the bags.

local HEAD = 1 << 4
local WHM, ALL = 1 << 3, 0x1fe
local ITEMS = {
  [1101] = { name = "Regen Hat", slots = HEAD, jobs = WHM, races = ALL, level = 1, description = "DEF:5 Regen+3" },
}
game = {
  player = function() return { main_job = 3, main_level = 75, sub_job = 0 } end,
  entity = function() return { race = 1 } end,
  entities = function() return {} end,
  equipment = function() return {} end,
  items = function(bag)
    if bag ~= 0 then return {} end
    return { { bag = 0, slot = 1, id = 1101, count = 1, locked = 0 } }
  end,
  time = function() return { weekday = 1 } end, weather = function() return 0 end, buffs = function() return {} end,
}
res = setmetatable({
  item = function(id) return ITEMS[id] end,
  job = function(id) return ({ "WAR", "MNK", "WHM" })[id] end,
}, { __index = function() return function() return nil end end })
storage = { character = { builder = { jobs = {}, modes = {} } } }
settings = {
  get = function(k)
    if k == "cap" then return "Auto" end
    if k == "engine" then return false end
    return true
  end,
}
fs = {
  data = nil,
  read = function(_) return fs.data end,
  write = function(_, text) fs.data = text end,
}

local run = require("src.build.run")
local cache = require("src.build.cache")
run.RANGES = { { 1101, 1101 } }

run.refresh_bags(false)
run.pump_idle()
assert(not run.state.built.Idle, "manual: nothing built until Rebuild")

run.rebuild(false)
run.pump_idle()
assert(run.state.built.Idle, "rebuild built Idle")
assert(fs.data and fs.data:find("WHM"), "saved to file")

run.state.built = {}
run.state.cache_key = nil
run.state.want_cache = true
for _ = 1, 200 do run.frame() end
assert(run.state.built.Idle, "loaded from file for same job and gear")

local cache_mod = cache
assert(cache_mod.sigs_match("0:1=1101/", "0:1=1101/000000000000000000000000"), "ext sig normalization")
assert(cache_mod.saved_sig("WHM") == run.state.owned_sig, "saved_sig reads after load_db is defined")

game.player = function() return { main_job = 3, main_level = 76, sub_job = 0 } end
run.refresh()
assert(run.state.built.Idle, "level up alone keeps saved sets")
assert(run.state.built.Idle.at == 76, "level on sets updated")

game.items = function(bag)
  if bag ~= 0 then return {} end
  return { { bag = 0, slot = 1, id = 1101, count = 1, locked = 0 }, { bag = 0, slot = 2, id = 1101, count = 1, locked = 0 } }
end
run.refresh_bags(false)
assert(not run.state.built.Idle, "new gear clears in-memory sets until rebuild or load")

run.rebuild(false)
run.pump_idle()
assert(run.state.built.Idle, "rebuild after gear change")
assert(run.state.ready and run.state.cands_ready, "index and candidates stay warm after idle")