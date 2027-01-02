-- Trust client helpers, server auto-gear, and [VG ...] chat protocol (v1).

storage = { character = { trustgear = {} } }
settings = { get = function(k) return k == "on" end }
game = { party = function() return {} end }
res = setmetatable({}, { __index = function() return function() return nil end end })
local sent = {}
commands = { run = function(line) sent[#sent + 1] = line end }
filters = { chat = function() end }

local trusts = require("src.trusts")

local opened
trusts.window = function() opened = true end
trusts.command({})
assert(opened, "bare /vanatrust opens the window")
opened = nil
trusts.command({ "window" })
assert(opened, "/vanatrust window opens the window")

assert(trusts.key("Savage Blade") == "savageblade" and trusts.pretty("cure_iv") == "Cure IV")
local snap = trusts.snapshot()
assert(snap.info and snap.info_version == 0)
trusts.command({ "off" })
assert(not trusts.enabled())
trusts.command({ "on" })
assert(trusts.enabled())

-- Server gear picking: /vanatrust auto on|off sends !trustgear auto on|off.
trusts.command({ "auto", "on" })
assert(sent[#sent] == "/say !trustgear auto on")
assert(trusts.auto_gear_state() == true)
trusts.command({ "auto", "off" })
assert(sent[#sent] == "/say !trustgear auto off")
assert(trusts.auto_gear_state() == false)

-- Chat filter hides [VG ...] protocol lines (both v0 5-field and v1 7-field with save1) without touching game state.
game.items = function() error("game state is not available here") end
game.party = function() error("game state is not available here") end
assert(trusts.filter("[VG trust] 16777217|Kupofried|3|0|75") == false, "[VG trust] v0 is hidden")
assert(trusts.filter("[VG trust] 16777218|Amchuchu|7|1|99|20|save1") == false, "[VG trust] v1 save1 is hidden")
assert(trusts.filter("[VG uses] 16777217|cure_iv:cure") == false, "[VG uses] is hidden")
assert(trusts.filter("[VG off] 16777217|cureiv") == false, "[VG off] is hidden")
assert(trusts.filter("[VG saved] 16777218|20|1") == false, "[VG saved] is hidden")

local uses = trusts.uses_of({ id = 16777217 })
assert(#uses == 1 and uses[1].name == "cure_iv" and uses[1].off == true, "uses + off state parsed")

-- Multi-chunk [VG uses] lines append without dropping earlier chunks (even when arriving before [VG trust]).
assert(trusts.filter("[VG uses] 16777219|corsair_roll:ability,fire_shot:ability") == false)
assert(trusts.filter("[VG uses] 16777219|savage_blade:weaponskill,fire_shot:ability") == false)
assert(trusts.filter("[VG trust] 16777219|Qultada|17|0|99|100|save1") == false)
local quses = trusts.uses_of({ id = 16777219 })
assert(#quses == 3 and quses[1].name == "corsair_roll" and quses[3].name == "savage_blade",
  "multi-chunk [VG uses] keeps all actions and deduplicates")

-- Roster protocol v1 ([VT 1] / [VT end]), confirmed @spell:nonce saves, gambits, and cached sets.
local fake_now = 100
trusts.H.now = function() return fake_now end
trusts.H.player = function() return { id = 670, name = "Arusiasotto" } end
trusts.H.zone = function() return 130 end
trusts.H.job = function(id) return id == 12 and "SAM" or "WAR" end
trusts.H.party = function()
  return {
    { party = 0, slot = 2, index = 2, id = 0x01000200, name = "Ayame", main_job = 12, main_level = 99, sub_job = 1 },
    { party = 0, slot = 3, index = 3, id = 0x01000201, name = "Shantotto II", main_job = 4, main_level = 99, sub_job = 0 },
  }
end
trusts.H.item = function(id)
  if id == 21960 then
    return { id = id, name = "Ashijiro no Tachi", description = "DMG:250", slots = 1, jobs = 1 << 12, level = 99 }
  end
  if id == 26961 then
    return { id = id, name = "Makora Meikogai", description = "Body", slots = 1 << 5, jobs = 1 << 12, level = 99 }
  end
  return nil
end
trusts.H.items = function(bag)
  if bag == 0 then return { { id = 21960 }, { id = 26961 } } end
  return {}
end

storage.character.trustgear.sent = {
  Ayame = {
    engaged = "21960 22214 0 0 0 0 0 0 0 0 0 0 0 0 0 0",
    tachigekko = "21960 18801 0 21345 25579 26961 25825 25873 28306 11605 28420 0 0 0 0 11007",
  },
}

trusts.tick()
local function drain()
  local guard = 0
  while trusts.queued() > 0 and guard < 10 do
    guard = guard + 1
    fake_now = fake_now + 2
    trusts.tick()
  end
end
drain()
local roster_cmd = sent[#sent]
local req_nonce = roster_cmd:match("^/say !trustroster 1 (%d+)$")
assert(req_nonce, "tick polls !trustroster 1: " .. tostring(roster_cmd))

assert(trusts.filter(string.format(
  "[VT 1] %s|670|16777728|902|99|Ayame|99|Melee|defend|auto|Waiting for threat", req_nonce)) == false)
assert(trusts.filter(string.format(
  "[VT 1] %s|670|16777729|1019|119|Shantotto|99|magic|defend|manual|accepted", req_nonce)) == false)
assert(trusts.filter(string.format("[VT end] %s|670|gambit1", req_nonce)) == false)
assert(trusts.is_versioned() and trusts.gambit_supported(), "roster v1 + gambit1 enabled")
assert(trusts.server_status({ id = 0x01000201, name = "Shantotto II" }).spell == 1019,
  "Roman-numeral II trust matches server base name")

local ayame = { id = 0x01000200, name = "Ayame" }
local st = trusts.server_status(ayame)
assert(st and st.spell == 902 and st.gear == "auto" and st.order == "defend")

assert(trusts.filter("[VG trust] 16777728|Ayame|12|1|99|902|save1") == false)
assert(trusts.filter("[VG uses] 16777728|tachi_gekko:weaponskill,meditate:ability") == false)
assert(trusts.set_off(ayame, "weaponskill", true))
drain()
local use_cmd = sent[#sent]
local u_nonce = use_cmd:match("^/say !trustuse 16777728 @902:(%d+) off weaponskill$")
assert(u_nonce, "confirmed save sends @spell:nonce: " .. tostring(use_cmd))
assert(trusts.save_pending(ayame))
assert(trusts.filter("[VG saved] 16777728|902|" .. u_nonce) == false)
assert(not trusts.save_pending(ayame) and trusts.category_off(ayame, "weaponskill"))

assert(trusts.gambit_list(ayame))
drain()
local g_cmd = sent[#sent]
local g_nonce = g_cmd:match("^/say !trustgambit 16777728 902 (%d+) list v2$")
assert(g_nonce, "gambit list command queued: " .. tostring(g_cmd))
assert(trusts.filter(string.format(
  "[VT gambit] %s|16777728|902|0123456789abcdef|0|6|1000|2|2|10|1|Tachi_Gekko", g_nonce)) == false)
assert(trusts.filter(string.format("[VT gambit end] %s|16777728|902", g_nonce)) == false)
local rules = trusts.gambits_of(ayame)
assert(#rules == 1 and rules[1].action == "Tachi_Gekko" and rules[1].argument == 1000)

local sets = trusts.saved_sets(ayame)
assert(#sets == 2 and sets[1].name == "engaged" and sets[2].name == "tachigekko" and sets[2].ids[0] == 21960)
assert(trusts.resolve_item(21960).name == "Ashijiro no Tachi")
assert(trusts.clear_saved_set(ayame, "tachigekko"))
drain()
assert(sent[#sent] == "/say !trustgear 16777728 tachigekko clear")
assert(#trusts.saved_sets(ayame) == 1)

local grid = require("src.equip_grid")
local cmds = grid.draw({ ids = sets[2].ids, selected = 0 }, grid.SIZE)
assert(#cmds > 16, "equip_grid draws slots and icons")

-- Manual slot editing, candidate filtering, and confirmed !trustgear @spell:nonce set saves.
local cands = trusts.slot_candidates(ayame, 5)
assert(#cands == 1 and cands[1].id == 26961, "slot_candidates filters carried items for trust job/slot")
local avail = trusts.available_set_names(ayame)
assert(#avail > 0, "available_set_names includes weaponskills and standard sets")
assert(trusts.set_slot_item(ayame, "tachigekko", 5, 26961))
drain()
local set_cmd = sent[#sent]
local g_save_nonce = set_cmd:match("^/say !trustgear 16777728 @902:(%d+) tachigekko 0 0 0 0 0 26961 0 0 0 0 0 0 0 0 0 0$")
assert(g_save_nonce, "set_slot_item sends 16 item ids with @spell:nonce: " .. tostring(set_cmd))
assert(trusts.gear_save_pending(ayame))
assert(trusts.filter("[VG saved] 16777728|902|" .. g_save_nonce) == false)
assert(not trusts.gear_save_pending(ayame), "[VG saved] clears gear_save_pending")

-- Front-of-queue control commands jump ahead of background queries, respect 1.2s spacing,
-- and still drain when trusts.enabled() is false.
fake_now = fake_now + 2
local before = #sent
trusts.enqueue("bg:1", "/say !trustuse 16777728 info")
trusts.enqueue_front("ctrl:trustgear auto", "/say !trustgear auto on")
trusts.flush_queue()
assert(#sent == before + 1 and sent[#sent] == "/say !trustgear auto on", "enqueue_front jumps ahead of background queue")
trusts.enqueue_front("ctrl:trustgear auto", "/say !trustgear auto off")
trusts.flush_queue()
assert(#sent == before + 1, "flush_queue respects 1.2s cooldown")
fake_now = fake_now + 1.2
trusts.command({ "off" })
assert(not trusts.enabled())
trusts.tick()
assert(#sent == before + 2 and sent[#sent] == "/say !trustgear auto off", "tick flushes queued commands even when disabled")
trusts.command({ "on" })
