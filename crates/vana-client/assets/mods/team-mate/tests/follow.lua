-- //tm follow and //tm start / stop: one window, a named window, every window; no follow without an entity; a far leader stops.

local C, E, sent, said, followed = {}, {}, {}, {}, {}
local stopped = 0
local info = {}
local entity = { id = 5, distance = 10 }
local SET = { on = true, follow_max = 40, cure_at = 75, rest_mp = 40, rest_full = 90 }
local party = {
  { slot = 0, name = "Mage", in_zone = true, hp = 800, hpp = 100, id = 1, buffs = {} },
  { slot = 1, name = "Tank", in_zone = true, hp = 900, hpp = 100, id = 5, buffs = {} },
}
local tick = {}
settings = { get = function(k) return SET[k] end }
commands = { register = function(n, f) C[n] = f end, usage = function() return {} end }
events = { on = function(n, f) E[n] = f end }
chat = { add = function(t) said[#said + 1] = t end }
ipc = { send = function(t, to) sent[#sent + 1] = { to = to or "*", text = t } end }
hud = { text = function() end, set = function() end, remove = function() end }
local click
ui = { on = function(_, f) click = f end, window = function() end, open = function() end, close = function() end,
  update = function() end, is_open = function() return true end }
timer = { every = function(_, f)
  if not tick.act then tick.act = f
  elseif not tick.beat then tick.beat = f
  end
end }
actions = {
  follow = function(id) followed[#followed + 1] = id info.follow = id end,
  stop = function() stopped = stopped + 1 info.follow = nil end,
  cast = function() end,
  heal = function() end,
}
game = {
  player = function() return { name = "Mage", id = 1, zone = 230, status = 0, mpp = 80, hp = 800, hpp = 100 } end,
  party = function() return party end,
  zone = function() return 230 end,
  entity = function(id) return entity and entity.id == id and entity or nil end,
  info = function() return info end,
  cast = function() return nil end,
  usable = function() return false end,
  spells = function() return {} end,
}
res = { spell = function() return nil end }
load(TEST.source("init.lua"), "@init.lua")()

C.tm("follow", "Tank")
tick.act()
assert(followed[1] == 5, tostring(followed[1]))
tick.act()
assert(#followed == 1, "already following")

info.follow = 5
entity.distance = 80
tick.act()
assert(stopped == 1, "far leader should stop")
assert(#followed == 1, "far leader is not followed")

entity = nil
info.follow = nil
stopped = 0
followed = {}
tick.act()
assert(#followed == 0, "no entity, no follow")
assert(stopped == 0, "a missing entity does not stop or follow")

entity = { id = 9, distance = 8 }
C.tm("follow", "Other")
assert((said[#said - 1] or ""):find("not in your party"), table.concat(said, " | "))
assert(sent[#sent].to == "Other", sent[#sent].to)
E.ipc_message(json.encode({ op = "beat", name = "Other", zone = 230, id = 9, leader = true }), "Other")
tick.act()
assert(followed[#followed] == 9, "heartbeat id is followed")

info.follow = 9
game.cast = function() return { spell = 1 } end
local n = #followed
tick.act()
assert(#followed == n, "no follow while a cast bar is up")
game.cast = function() return nil end
info.follow = nil
tick.act()
assert(followed[#followed] == 9, "follow again once the cast ends")

E.zone_change(231, 230)
assert(info.follow == nil, "zoning stops the current follow")
tick.act()
assert(followed[#followed] == 9, "follow again after the zone")

local before = #sent
C.tm("start", "Tank")
assert(sent[#sent].to == "Tank", sent[#sent].to)
assert(json.decode(sent[#sent].text).op == "start")
C.tm("start")
assert(#sent == before + 1, "start with no name stays in this window")
C.tm("stop", "all")
assert(sent[#sent].to == "*", sent[#sent].to)
assert(json.decode(sent[#sent].text).op == "stop")
C.tm("start", "all")
assert(json.decode(sent[#sent].text).op == "start")
E.ipc_message(json.encode({ op = "stop" }), "Tank")
E.ipc_message(json.encode({ op = "lead" }), "Tank")
tick.beat()
local beat = json.decode(sent[#sent].text)
assert(beat.op == "beat" and beat.leader == true and beat.id == 1, sent[#sent].text)

local n = #followed
C.tm("follow", "me")
local ask = json.decode(sent[#sent].text)
assert(sent[#sent].to == "*" and ask.op == "follow" and ask.name == "Mage", sent[#sent].text)
assert(#followed == n, "follow me does not follow this window")
local sent_n = #sent
click("team", { kind = "press", id = "go", index = 1 })
assert(json.decode(sent[#sent].text).name == "Mage" and #sent == sent_n + 1, sent[#sent].text)
tick.beat()
assert(json.decode(sent[#sent].text).leader == true, sent[#sent].text)

game.player = function() return { name = "Alt", id = 2, zone = 230, status = 0, mpp = 80, hp = 800, hpp = 100 } end
entity = { id = 1, distance = 10 }
E.ipc_message(json.encode({ op = "follow", name = "Mage" }), "Mage")
assert(said[#said] == "Team-mate: following Mage.", said[#said])
tick.act()
assert(followed[#followed] == 1, tostring(followed[#followed]))

local targeted = {}
actions.target = function(id) targeted[#targeted + 1] = id end
game.target = function() return { id = 44, name = "Bee" } end
C.tm("target")
local mark = json.decode(sent[#sent].text)
assert(sent[#sent].to == "*" and mark.op == "target" and mark.id == 44, sent[#sent].text)
E.ipc_message(sent[#sent].text, "Mage")
assert(targeted[#targeted] == 44)
click("team", { kind = "press", id = "go", index = 2 })
assert(json.decode(sent[#sent].text).id == 44)
