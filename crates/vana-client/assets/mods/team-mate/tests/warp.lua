-- //tm warp: the Home Point and Survival Guide walks pick the rows the menus showed live, through a second page.

local C, E, said, picks, menus, at = {}, {}, {}, {}, {}, 0
settings = { get = function(k) return k == "fare" and "Gil" or true end }
commands = { register = function(n, f) C[n] = f end }
chat = { add = function(t) said[#said + 1] = t end }
ui = { on = function() end, window = function() end, open = function() end, close = function() end,
  update = function() end, is_open = function() return false end }
events = { on = function(n, f) E[n] = f end }
local waits, timers = {}, {}
sleep = function(s) waits[#waits + 1] = s end
timer = { every = function(_, f) timers[#timers + 1] = f end }
game = {
  event = function()
    if at == 0 or at > #menus then return nil end
    return { menu = { question = menus[at][1], options = menus[at][2], cursor = 1 } }
  end,
  entities = function() return { { id = 7, name = "Home Point #1", distance = 3, pos = { x = 0, z = 0 } },
    { id = 8, name = "Survival Guide", distance = 40, pos = { x = 0, z = 0 } } } end,
}
actions = {
  talk = function() at = 1 end,
  choose = function(i) picks[#picks + 1] = i; at = at + 1 end,
}
load(TEST.source("init.lua"), "@init.lua")()
menus = {
  { "What will you do?", { "Travel to another home point.", "Set this as your home point.", "Other settings.", "On second thought, never mind." } },
  { "Teleport to which region?", { "On second thought, none.", "Select from favorites.", "Current region.", "San d'Oria.", "Bastok.", "Windurst.", "Jeuno.", "Next page." } },
  { "Teleport where?", { "Never mind.", "Ru'Lude Gardens.", "Upper Jeuno.", "Lower Jeuno.", "Port Jeuno." } },
  { "Teleport where?(Lower Jeuno)", { "Nowhere.", "Home Point #1 (E).", "Home Point #2 (M)." } },
  { "Teleport? (Current gil: 97531)", { "Add to favorites.", "Yes, please.", "No, thank you." } },
}
C.tm("warp","hp", "lower", "jeuno", "2")
assert(table.concat(picks, " ") == "1 7 4 3 2", table.concat(picks, " "))
C.tm("warp","jeuno")
assert(said[#said] == "Team-mate: which one: Upper Jeuno, Lower Jeuno, Port Jeuno?", said[#said])
picks, at = {}, 0
game.entities = function() return { { id = 8, name = "Survival Guide", distance = 2, pos = { x = 0, z = 0 } } } end
menus = {
  { "What chapter will you read?", { "None.", "\u{201C}Teleportation Assistance.\u{201D}", "\u{201C}Other mysteries.\u{201D}" } },
  { "Travel to which region?", { "On second thought, none.", "Select from amongst favorites.", "Bastok.", "Ronfaure.", "Next page." } },
  { "Travel to which region?", { "On second thought, none.", "Select from amongst favorites.", "Movalpolos.", "Mamool Ja Savage.", "Previous page." } },
  { "Where will you travel?", { "Nowhere.", "Wajaom Woodlands.", "Mamook.", "Aydeewa Subterrane." } },
  { "Travel to Wajaom Woodlands?", { "Add to favorites.", "Travel using 1000 gil. (97531 gil)", "Travel using 50 tabs. (0 total)", "Not just yet." } },
}
C.tm("warp","wajaom")
assert(table.concat(picks, " ") == "2 5 4 2 2", table.concat(picks, " "))

-- A warp sent to the other windows is the same walk, after that window's stagger. The window that typed it starts now.
local sent = {}
ipc = { send = function(t, to) sent[#sent + 1] = { to = to, text = t } end }
game.player = function() return { name = "Main" } end
local hp_menus = {
  { "What will you do?", { "Travel to another home point.", "Set this as your home point.", "Other settings.", "On second thought, never mind." } },
  { "Teleport to which region?", { "On second thought, none.", "Select from favorites.", "Current region.", "San d'Oria.", "Bastok.", "Windurst.", "Jeuno.", "Next page." } },
  { "Teleport where?", { "Never mind.", "Ru'Lude Gardens.", "Upper Jeuno.", "Lower Jeuno.", "Port Jeuno." } },
  { "Teleport where?(Lower Jeuno)", { "Nowhere.", "Home Point #1 (E).", "Home Point #2 (M)." } },
  { "Teleport? (Current gil: 97531)", { "Add to favorites.", "Yes, please.", "No, thank you." } },
}
local function arm()
  picks, at, waits, menus = {}, 0, {}, hp_menus
  game.entities = function()
    return { { id = 7, name = "Home Point #1", distance = 3, pos = { x = 0, z = 0 } } }
  end
end
arm()
C.tm("warp","all", "hp", "lower", "jeuno", "2")
assert(sent[1].to == nil, "all goes to every other window")
local asked = json.decode(sent[1].text)
assert(asked.args[1] == "hp" and asked.args[4] == "2", sent[1].text)
assert(waits[1] == 0.1, "the window that typed the warp does not wait")
assert(table.concat(picks, " ") == "1 7 4 3 2", table.concat(picks, " "))

arm()
local n = #sent
C.tm("warp","others", "home")
assert(#picks == 0, "others does not warp this window")
assert(json.decode(sent[n + 1].text).args[1] == "home")

arm()
C.tm("warp","others", "dim", "holla")
assert(json.decode(sent[#sent].text).args[2] == "holla")

arm()
game.player = function() return { name = "Alt" } end
E.ipc_message(json.encode({ op = "warp", args = { "hp", "lower", "jeuno", "2" } }), "Main")
assert(waits[1] >= 1, "the other window waits out its stagger: " .. tostring(waits[1]))
assert(table.concat(picks, " ") == "1 7 4 3 2", table.concat(picks, " "))

arm()
E.ipc_message(json.encode({ op = "warp", args = { "nopeville" } }), "Main")
assert(#picks == 0, "an unknown zone is not chosen")
assert(said[#said]:find("no Home Point"), said[#said])

-- A trip taken by hand, option by option, is sent to the other windows when the last yes is chosen.
local shown
game.event = function()
  if shown then return { menu = shown } end
  return nil
end
local function step(q, opts, cursor)
  shown = q and { question = q, options = opts, cursor = cursor } or nil
  timers[#timers]()
end
local before = #sent
step("What will you do?", { "Travel to another home point.", "Set this as your home point." }, 1)
step("Teleport to which region?", { "Jeuno.", "Next page." }, 1)
step("Teleport where?", { "Never mind.", "Lower Jeuno." }, 2)
step("Teleport where?(Lower Jeuno)", { "Nowhere.", "Home Point #2 (M)." }, 2)
step("Teleport? (Current gil: 1)", { "Add to favorites.", "Yes, please.", "No, thank you." }, 2)
step(nil)
local mirrored = json.decode(sent[before + 1].text)
assert(table.concat(mirrored.args, "|") == "hp|Lower Jeuno|2", table.concat(mirrored.args, "|"))
assert(#picks == 0, "sharing a manual warp does not walk this window")
