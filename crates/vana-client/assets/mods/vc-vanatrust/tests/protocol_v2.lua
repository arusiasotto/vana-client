-- Tests for VanaTrust 0.8.1 updates: 0x0B5 direct send, timestamp stripping, list1, gear1, v2 gambits, orders.

storage = { character = { trustgear = {} } }
settings = { get = function(k) return k == "on" end }
res = {
  item = function(id)
    if id == 21960 then return { id = id, name = "Ashijiro no Tachi", description = "DMG:250" } end
    if id == 26961 then return { id = id, name = "Makora Meikogai", description = "Body" } end
    return nil
  end,
  augments = function(id)
    if id == 26961 then return { lines = { "STR+5", "Accuracy+10" } } end
    return { lines = {} }
  end,
  job = function(id) return id == 12 and "SAM" or "WAR" end,
}
game = {
  party = function()
    return {
      { party = 0, slot = 2, index = 2, id = 0x01000200, name = "Ayame", main_job = 12, main_level = 99, sub_job = 1 },
    }
  end,
  player = function() return { id = 670, name = "Player" } end,
  zone = function() return 130 end,
  items = function(bag)
    if bag == 0 then return { { id = 21960, slot = 1, count = 1 }, { id = 26961, slot = 2, count = 1, extdata = "x" } } end
    return {}
  end,
}
local injected = {}
packets = {
  inject_out = function(id, body)
    assert(id == 0xB5, "expected 0xB5 packet")
    assert(#body >= 3 and (4 + #body) % 4 == 0, "0xB5 packet size aligned to 4 bytes")
    local text = body:sub(3):gsub("%z+$", "")
    injected[#injected + 1] = text
  end,
}
commands = { run = function() error("commands.run should not be called when packets.inject_out exists") end }
filters = { chat = function() end }
chat = { add = function() end }
ui = { menu = function() end, prompt = function() end }

local fake_now = 100
local trusts = require("src.trusts")
trusts.H.now = function() return fake_now end

-- 1. show/hide commands
local shown, hidden = false, false
trusts.window_show = function() shown = true end
trusts.window_hide = function() hidden = true end
trusts.command({ "show" })
assert(shown, "/vanatrust show calls window_show")
trusts.command({ "hide" })
assert(hidden, "/vanatrust hide calls window_hide")

-- 2. Direct 0x0B5 packet transmission drains multiple queued lines in one tick with no 1.2s wait
trusts.tick()
assert(#injected >= 1, "roster poll sent immediately via 0x0B5")
local roster_cmd = injected[#injected]
local req = roster_cmd:match("^!trustroster 1 (%d+)$")
assert(req, "0x0B5 payload has no /say prefix: " .. tostring(roster_cmd))

-- 3. Timestamp / color code stripping on [VT 1] and [VT end] with list1 + gear1, while player chat is ignored
assert(trusts.filter("Alice : [VT 1] " .. req .. "|670|16777728|902|99|Ayame|99|melee|hunt|auto|accepted") == nil,
  "player chat containing [VT 1] is not swallowed")
assert(trusts.filter("\30\2[01:23:45 AM] [VT 1] " .. req .. "|670|16777728|902|99|Ayame|99|melee,puller|hunt|auto|accepted") == false,
  "timestamped [VT 1] is parsed and hidden")
assert(trusts.filter("\30\2[01:23:45 AM] [VT end] " .. req .. "|670|gambit1|list1|gear1") == false)
assert(trusts.gambit_supported() and trusts.list_supported() and trusts.wear_supported(),
  "gambit1, list1, and gear1 capabilities enabled")

-- 4. Orders state tracking + quiet question suppression
assert(trusts.orders.current("order") == "hunt")
assert(trusts.orders.current("leader") == 16777728)
assert(trusts.orders.current("gear") == true)
trusts.orders.question("team", "!trustcoord")
trusts.flush_queue()
assert(injected[#injected] == "!trustcoord")
assert(trusts.filter("[01:23:45] Trust coordination: on") == false, "quiet !trustcoord reply hidden")
assert(trusts.orders.current("team") == true)
assert(trusts.filter("Trust order: camp") == nil, "normal order reply stays visible")
assert(trusts.orders.current("order") == "camp")

-- 5. Gambit v2 ([VT g2] + [VT g2w])
local ayame = { id = 16777728, name = "Ayame" }
assert(trusts.gambit_list(ayame))
trusts.flush_queue()
local g_nonce = injected[#injected]:match("^!trustgambit 16777728 902 (%d+) list v2$")
assert(g_nonce, "v2 gambit list command sent")
assert(trusts.filter("[VT g2] " .. g_nonce .. "|16777728|902|0123456789abcdef|0|0|0|0|0|10|1|0|meditate") == false)
assert(trusts.filter("[VT g2w] " .. g_nonce .. "|16777728|902|0123456789abcdef|0|Self: always") == false)
assert(trusts.filter("[VT gambit end] " .. g_nonce .. "|16777728|902") == false)
local grules = trusts.gambits_of(ayame)
assert(#grules == 1 and grules[1].editable == false and grules[1].when == "Self: always")

-- 6. list1 (gambitlist)
local roster = { [16777728] = { name = "Ayame", spell = 902 } }
local gs = trusts.lists.ensure_loaded(16777728, 902)
trusts.flush_queue()
local l_nonce = injected[#injected]:match("^!trustlist 16777728 902 (%d+) actions$")
assert(l_nonce)
assert(trusts.filter("[VT La] " .. l_nonce .. "|16777728|902|0|cure|2.0.1=best_cure,2.2.1=cure") == false)
assert(trusts.filter("[VT L end] " .. l_nonce .. "|16777728|902") == false)
gs = trusts.lists.ensure_loaded(16777728, 902)
trusts.flush_queue()
l_nonce = injected[#injected]:match("^!trustlist 16777728 902 (%d+) get$")
assert(l_nonce)
assert(trusts.filter("[VT L] " .. l_nonce .. "|16777728|902|1|0|1|2") == false)
assert(trusts.filter("[VT Lr] " .. l_nonce .. "|16777728|902|1|1|1|2.0.1|1|0.0|best_cure") == false)
assert(trusts.filter("[VT Lr] " .. l_nonce .. "|16777728|902|2|1|1|2.2.1|1|1.50|cure") == false)
assert(trusts.filter("[VT L end] " .. l_nonce .. "|16777728|902") == false)
assert(#gs.rules == 2 and gs.rules[1].name == "best_cure")
for _, r in ipairs(gs.rules) do r.kind = gs.by_key[r.action].kind end
local shad = require("src.gambitlist").hidden(gs.rules)
assert(shad[2] == 1, "rule 2 is shadowed by rule 1")

-- 7. gear1 (gearwindow + pieces)
local pieces = require("src.pieces")
pieces.H.now = function() return fake_now end
assert(pieces.place(26961) == "Inventory")
assert(pieces.copies(26961)[1].augments[1] == "STR+5")
local els = {}
trusts.wear.append_elements(els, 16777728, roster, true, 4)
trusts.flush_queue()
local w_nonce = injected[#injected]:match("^!trustwear 16777728 902 (%d+) sets$")
assert(w_nonce)
assert(trusts.filter("[VT Ws] " .. w_nonce .. "|16777728|902|engaged,weaponskill") == false)
assert(trusts.filter("[VT W end] " .. w_nonce .. "|16777728|902") == false)
els = {}
trusts.wear.append_elements(els, 16777728, roster, true, 4)
trusts.flush_queue()
w_nonce = injected[#injected]:match("^!trustwear 16777728 902 (%d+) show engaged$")
assert(w_nonce)
assert(trusts.filter("[VT W] " .. w_nonce .. "|16777728|902|engaged|0|a21960 n n n n a26961 n n") == false)
assert(trusts.filter("[VT W] " .. w_nonce .. "|16777728|902|engaged|8|n n n n n n n n") == false)
assert(trusts.filter("[VT W end] " .. w_nonce .. "|16777728|902") == false)
local ws = trusts.wear.state_of(16777728)
assert(ws.worn.engaged[0].item == 21960 and ws.worn.engaged[5].item == 26961)
