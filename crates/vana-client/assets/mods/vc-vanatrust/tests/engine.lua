-- Trust engine: scoring and pools from our bags, less what vc-vanagear's sets use (client mocked).

local HEAD, RING = 1 << 4, (1 << 13) | (1 << 14)
local WHM, ALL = 1 << 3, 0x1fe
local ITEMS = {
  [1001] = { name = "Fast Hat", slots = HEAD, jobs = WHM, races = ALL, level = 1, description = 'DEF:5 "Fast Cast"+5%' },
  [1002] = { name = "Healer Hat", slots = HEAD, jobs = WHM, races = ALL, level = 40, description = 'DEF:6 MND+3\n"Cure" potency +10%' },
  [1003] = { name = "Plain Hat", slots = HEAD, jobs = WHM, races = ALL, level = 1, description = "DEF:10" },
  [1004] = { name = "Mender Hat", slots = HEAD, jobs = WHM, races = ALL, level = 10, description = 'DEF:4 MND+2\n"Cure" potency +5%' },
  [1006] = { name = "Mind Ring", slots = RING, jobs = WHM, races = ALL, level = 1, description = "MND+4" },
  [1007] = { name = "Mind Club", slots = 1, jobs = WHM, races = ALL, level = 1, skill = 11, damage = 5, delay = 240,
    description = "DMG:5 Delay:240 MND+8" },
  [1008] = { name = "Lesser Club", slots = 1, jobs = WHM, races = ALL, level = 1, skill = 11, damage = 4, delay = 240,
    description = "DMG:4 Delay:240 MND+5" },
}
require("src.build.server").H.items = function()
  return {
    [1001] = "1|4|16||||1=5,170=5||", [1002] = "40|4|16||||1=6,13=3,374=10||", [1003] = "1|4|16||||1=10||",
    [1004] = "10|4|16||||1=4,13=2,374=5||", [1006] = "1|4|24576||||13=4||",
    [1007] = "1|4|1|11|240|5|13=8||", [1008] = "1|4|1|11|240|4|13=5||",
  }
end
local BAG = { { slot = 1, id = 1001 }, { slot = 2, id = 1002 }, { slot = 3, id = 1003 }, { slot = 4, id = 1004 },
  { slot = 5, id = 1006 }, { slot = 6, id = 1007 }, { slot = 7, id = 1008 } }
local TRUST = 0x01000001
local PARTY = {
  { party = 0, id = 100, index = 1, name = "Tester", main_job = 3, main_level = 75, sub_job = 0, sub_level = 0 },
  { party = 0, id = TRUST, index = 2, name = "Kupofried", main_job = 3, main_level = 75, sub_job = 0, sub_level = 0 },
}
game = {
  player = function() return { name = "Tester", id = 100, index = 1, main_job = 3, main_level = 75, sub_job = 0,
    status = 0, pos = { x = 0, y = 0, z = 0 } } end,
  entity = function() return { race = 1 } end,
  entities = function() return {} end,
  equipment = function() return {} end,
  items = function(bag)
    if bag ~= 0 then return {} end
    local t = {}
    for _, b in ipairs(BAG) do t[#t + 1] = { bag = 0, slot = b.slot, id = b.id, count = 1, locked = 0 } end
    return t
  end,
  time = function() return { weekday = 1 } end, weather = function() return 0 end, buffs = function() return {} end,
  party = function() return PARTY end,
}
res = setmetatable({
  item = function(id) return ITEMS[id] end,
  spell = function() end,
  job = function(id) return ({ "WAR", "MNK", "WHM" })[id] end,
  ability = function() return nil end,
}, { __index = function() return function() return nil end end })
storage = { character = { builder = { jobs = {}, modes = {} }, trustgear = { own = {}, sent = {} } } }
settings = { get = function(k) if k == "build" then return "auto" end return true end }

local bags = require("src.bags")
local files = {}
local cache = require("src.cache")
cache.H = { read = function(n) return files[n] end, write = function(n, text) files[n] = text end }
local engine = require("src.engine")
local info, info_version, lines = {}, 0, {}
engine.client = {
  snapshot = function()
    return { info = info, info_version = info_version, own = storage.character.trustgear.own,
      sent = storage.character.trustgear.sent, disabled = false }
  end,
  enqueue = function(_, line) lines[#lines + 1] = line end,
  set_sent = function(name, map) storage.character.trustgear.sent[name] = map end,
  enabled = function() return true end,
  -- as mods.call returns vc-vanagear's: slot keys as text
  player_sets = function() return { Cure = { ["4"] = "Healer Hat" } } end,
}
assert(not engine.step(), "nothing is built before the bags are scanned")
local list = bags.refresh()
assert(#list == 7, "every piece in the bag is in the pool")
assert(bags.refresh() == list, "an unchanged bag keeps its list (and the pieces scored from it)")

info[TRUST] = { name = "Kupofried", job = 3, sub = 0, level = 75, uses = {
  { name = "cure_iv", kind = "cure" }, { name = "savage_blade", kind = "weaponskill" } }, off = {} }
info_version = info_version + 1
local guard = 0
while engine.step() and guard < 80 do guard = guard + 1 end
local b = assert(engine.built[TRUST], "no sets built")
local head = b.final.cure and b.final.cure[4]
assert(head ~= "Healer Hat" and head ~= nil, "the trust took our hat or none: " .. tostring(head))
assert(b.ids.cure:match("^(%d+) ") == "1007", "the trust's main hand is the best club: " .. b.ids.cure)
assert(#lines > 0 and lines[1]:find("^/say !trustgear " .. TRUST), "the sets are sent: " .. tostring(lines[1]))
assert(not engine.built[TRUST].cached and files["trust_sets.json"], "a fresh build is saved")

-- A reload: the save is used, nothing is scored or sent again.
engine.forget_trust(TRUST)
cache.unload()
engine.note_pick()
local sent_before = #lines
guard = 0
while engine.step() and guard < 80 do guard = guard + 1 end
local c = assert(engine.built[TRUST], "no sets after reload")
assert(c.cached, "the saved sets are used")
assert(c.ids.cure == b.ids.cure and c.final.cure[4] == head, "the saved cure set is the built one")
-- The server is asked for its list of the trust's sets, not sent them.
local now_t = 0
engine.H.now = function() return now_t end
assert(#lines == sent_before + 1 and lines[#lines] == "/say !trustgear " .. TRUST, "one list query: " .. lines[#lines])
local function count(key)
  local n = 0
  for _ in pairs(engine.built[TRUST].final[key]) do n = n + 1 end
  return n
end
local counts = {}
for _, e in ipairs(engine.plan_of(TRUST)) do
  if engine.built[TRUST].ids[e.key] ~= "clear" then counts[#counts + 1] = e.key .. " (" .. count(e.key) .. ")" end
end
local n0 = #lines
assert(not engine.verify_reply("Arusiasotto : !trustgear Kupofried"), "our own line is not the answer")
assert(engine.verify_reply("Kupofried: " .. table.concat(counts, ", ")), "the list is ours")
assert(#lines == n0, "sets the server has as ours are not sent again")

-- Again, with the server holding a different cure set, no divine set and an old set we no longer plan.
engine.forget_trust(TRUST)
engine.note_pick()
guard = 0
while engine.step() and guard < 80 do guard = guard + 1 end
n0 = #lines
assert(engine.verify_reply("Kupofried: cure (" .. (count("cure") + 1) .. "), oldset (2)"), "the list is ours")
local got = {}
for n = n0 + 1, #lines do got[lines[n]:match("^/say !trustgear %d+ (%S+)")] = lines[n] end
assert(got.cure and got.cure:match(" [%d ]+$"), "a cure set of another size is sent again")
assert(got.divine, "a set the server lacks is sent")
assert(got.oldset and got.oldset:match(" clear$"), "a set we do not plan is cleared")

-- No answer: everything is sent again.
engine.forget_trust(TRUST)
engine.note_pick()
guard = 0
while engine.step() and guard < 80 do guard = guard + 1 end
n0 = #lines
now_t = 1000
engine.note_pick()
engine.step()
assert(#lines > n0 and lines[#lines]:match(" [%d ]+$"), "an unanswered query sends the sets again")

-- A pick of ours changes the signature: that trust is scored again.
storage.character.trustgear.own.Kupofried = { Cure = { head = "Plain Hat" } }
engine.note_pick()
guard = 0
while engine.step() and guard < 80 do guard = guard + 1 end
assert(not engine.built[TRUST].cached and engine.built[TRUST].final.cure[4] == "Plain Hat", "a pick rebuilds")
