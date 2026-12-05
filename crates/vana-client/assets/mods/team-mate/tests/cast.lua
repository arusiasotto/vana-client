-- While started: raise, then wake, then the worst ailment, then a cure under the line, then a named buff. One cast at a time.

local C, cast, healed, said = {}, {}, {}, {}
local status, mpp, casting = 0, 80, false
local SET = { on = true, follow_max = 40, cure_at = 75, rest_mp = 40, rest_full = 90 }
local party = {
  { slot = 0, name = "Mage", in_zone = true, hp = 800, hpp = 100, mpp = 80, id = 1, buffs = {} },
  { slot = 1, name = "Tank", in_zone = true, hp = 400, hpp = 40, id = 5, buffs = {} },
}
local usable = {}
settings = { get = function(k) return SET[k] end }
commands = { register = function(n, f) C[n] = f end, usage = function() return {} end }
events = { on = function() end }
chat = { add = function(t) said[#said + 1] = t end }
ipc = { send = function() end }
hud = { text = function() end, set = function() end, remove = function() end }
ui = { on = function() end, window = function() end, open = function() end, close = function() end,
  update = function() end, is_open = function() return true end }
local act
timer = { every = function(_, f) if not act then act = f end end }
actions = {
  follow = function() end,
  stop = function() end,
  cast = function(spell, who) cast[#cast + 1] = spell .. ">" .. who end,
  heal = function(on) healed[#healed + 1] = on status = on and 33 or 0 end,
}
game = {
  player = function()
    return { name = "Mage", id = 1, zone = 230, status = status, mpp = mpp, hp = 800, hpp = 100 }
  end,
  party = function() return party end,
  zone = function() return 230 end,
  entity = function() return nil end,
  info = function() return {} end,
  cast = function() return casting and { spell = 1 } or nil end,
  usable = function(_, id) return usable[id] == true end,
  spells = function() return { 1, 3, 12, 14, 57 } end,
}
res = { spell = function(id) return { name = ({ [14] = "Poisona", [57] = "Haste" })[id] } end }
load(TEST.source("init.lua"), "@init.lua")()

local function tick()
  cast, healed = {}, {}
  act()
end

-- Stopped: a hurt party is not cured.
tick()
assert(#cast == 0, "automation starts off")

C.tm("start")
usable[3] = true
tick()
assert(cast[1] == "3>Tank", cast[1])

-- One cast while the bar is up.
casting = true
tick()
assert(#cast == 0, "no second cast while a cast is out")
casting = false

-- Raise before a cure.
party[2].hp, party[2].hpp = 0, 0
usable[12] = true
tick()
assert(cast[1] == "12>Tank", cast[1])

-- Wake before an ailment.
party[2].hp, party[2].hpp, party[2].buffs = 400, 40, { 2, 3 }
usable[1], usable[14] = true, true
tick()
assert(cast[1] == "1>Tank", cast[1])

-- The ailment before the cure. Poison (3) is removed by Poisona (14).
party[2].buffs = { 3 }
tick()
assert(cast[1] == "14>Tank", cast[1])

-- Healthy party: a named buff, and nothing else.
party[2].hpp, party[2].buffs = 100, {}
usable[3], usable[1], usable[14] = false, false, false
C.tm("buff", "Haste", "me")
usable[57] = true
tick()
assert(cast[1] == "57>Mage", cast[1])

-- Low MP rests when nothing is due. Standing comes first when a cure is due while resting.
usable[57] = false
mpp = 20
C.tm("rest", "on")
tick()
assert(healed[1] == true, "rest when MP is low")

status, mpp = 33, 20
party[2].hpp = 40
usable[3] = true
tick()
assert(healed[1] == false, "stand up before a cure")
assert(#cast == 0, "the cure waits until the next tick")
