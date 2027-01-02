-- Tests for vc-dreamyah: 0x120 protocol, catalog, compare, prices, watch, ledger, scanner, window.

storage = { character = {} }
settings = { get = function(k) if k == "on" or k == "confirm_bid" then return true end return nil end }
res = {
  item = function(id)
    if id == 16555 then
      return { id = id, name = "Ridill", description = "DMG:40 Delay:236 Occasionally attacks 2-3 times.", slots = 1, level = 73, stack = 1 }
    end
    if id == 16535 then
      return { id = id, name = "Joyeuse", description = "DMG:35 Delay:224 Occasionally attacks twice.", slots = 1, level = 70, stack = 1 }
    end
    if id == 4609 then
      return { id = id, name = "Scroll of Refresh", description = "Restores target's MP.", slots = 0, level = 41, stack = 1 }
    end
    if id == 4096 then
      return { id = id, name = "Fire Crystal", description = "Fire crystal.", slots = 0, level = 1, stack = 12 }
    end
    return { id = id, name = "Item " .. id, description = "", slots = 0, level = 1, stack = 1 }
  end,
  spell = function(id)
    if id == 109 then return { id = id, name = "Refresh", levels = { [5] = 41 } } end
    return nil
  end,
}
game = {
  player = function() return { main_job = 5, main_level = 75, sub_job = 3, sub_level = 37 } end,
  can_wear = function() return true end,
  spells = function() return {} end,
  equipment = function() return { [0] = { id = 16535 } } end,
  items = function() return { { slot = 1, id = 4096, count = 12, locked = 0 } } end,
  auction = function() return { slots = { { slot = 0, item = 4096, count = 12, price = 3000, state = "listed" } } } end,
}
local last_win
ui = {
  is_open = function() return true end,
  open = function() end,
  close = function() end,
  window = function(_, w) last_win = w end,
  on = function() end,
  menu = function() end,
  prompt = function() end,
}
timer = { after = function() end, every = function() end }
chat = { add = function() end }
commands = { register = function() end }
packets = { on_in = function() end }

-- 1. Protocol encode/decode
local protocol = require("src.protocol")
local body, req_id = protocol.encode_request_body(protocol.Operation.InspectRequest, 16555, protocol.ItemForm.Single, 0)
assert(#body == 20 and #req_id == 8, "request body is 20 bytes after 4-byte header")

local fake_hdr = "\x20\x01\x00\x00"
local resp_hdr = string.pack("<BBBBc8HBBHHHH", 1, protocol.Operation.History, protocol.Status.Success, 0, req_id, 16555, 3, 0, 1, 2, 0, 0, 1, 1)
local hist_entry = string.pack("<I4I4c16c16", 50000, 1700000000, "Seller\0\0\0\0\0\0\0\0\0\0", "Buyer\0\0\0\0\0\0\0\0\0\0\0")
local h, ents = protocol.decode_response(fake_hdr .. resp_hdr .. hist_entry)
assert(h and h.item_id == 16555 and #ents == 1 and ents[1].price == 50000 and ents[1].seller == "Seller")

local cats_retail = require("src.catalog").visible_categories(false)
local cats_vd = require("src.catalog").visible_categories(true)
local has_wanted_retail, has_wanted_vd = false, false
for _, c in ipairs(cats_retail) do if c[1] == 27 then has_wanted_retail = true end end
for _, c in ipairs(cats_vd) do if c[1] == 27 and c[2] == "Wanted" then has_wanted_vd = true end end
assert(not has_wanted_retail and has_wanted_vd, "Wanted (27) only visible when buy_orders is enabled")

-- 2. Catalog load_shipped + search + filters
local catalog = require("src.catalog").new()
assert(catalog:load_shipped() and catalog:size() > 1000, "shipped catalog loads")
local matches = catalog:filter({ query = "fire crystal", limit = 10 })
assert(#matches >= 1 and matches[1].id == 4096, "exact match ranks first")

-- 3. Compare
local compare = require("src.compare")
local hover = compare.format_hover(16555)
assert(hover and hover:find("Joyeuse", 1, true) and hover:find("DPS:", 1, true), "compare diffs Ridill vs Joyeuse")

-- 4. Prices, Watch, Ledger, Scanner
local prices = require("src.prices")
prices.set_stock(16555, 2, 0, 100)
prices.add_history(16555, false, {
  { price = 40000, timestamp = 1700000000, seller = "A", buyer = "B" },
  { price = 50000, timestamp = 1700000100, seller = "C", buyer = "D" },
})
local sum = prices.summary(16555, false)
assert(sum and sum.last == 50000 and sum.min == 40000 and sum.max == 50000)
local g = prices.draw_graph(prices.series(16555, false), 400, 80)
assert(#g > 3, "price graph emits canvas primitives")

local watch = require("src.watch")
assert(watch.toggle(4096, false, "Fire Crystal") == true)
watch.set_max(4096, false, 5000)
local alerts = watch.check_alert(4096, 3, 0, { last = 3000 }, nil)
assert(#alerts == 1 and alerts[1]:find("3000", 1, true), "watch alert triggers under max price")

local ledger = require("src.ledger")
ledger.add({ kind = "bought", id = 16555, price = 50000, name = "Ridill" })
ledger.add({ kind = "sold", id = 4096, price = 4000, name = "Fire Crystal" })
local tot = ledger.totals("all")
assert(tot.spent == 50000 and tot.earned == 4000 and tot.net == -46000)

-- 5. Window smoke test
local window = require("src.window")
window.install(catalog, function() end, function() end)
window.draw(catalog)
assert(last_win and #last_win.elements > 10, "window draws all 5 tabs cleanly")


-- 6. Standard AH packets (0x04E / 0x04C): intercept Open, AskCommit fee, and active listings
local ah_packets = require("src.ah_packets")
local ask_body = ah_packets.encode_body(ah_packets.CMD.AskCommit, -1, {
  { at = 0x08, u32 = 15000 },
  { at = 0x0C, u16 = 3 },
  { at = 0x0E, u16 = 4096 },
  { at = 0x10, u32 = 0 },
})
assert(#ask_body == 56 and ask_body:byte(1) == 0x04 and ask_body:byte(2) == 255)

local opened_by_ah = false
ah_packets.callbacks.on_open = function() opened_by_ah = true; return false end
local open_pkt = "\x4C\x1E\x00\x00\x02\x00\x00\x00"
assert(ah_packets.on_packet(open_pkt) == false and opened_by_ah, "0x04C Open intercepted and blocked")

local got_fee
ah_packets.callbacks.on_fee = function(ok, fee) got_fee = ok and fee or nil end
ah_packets.pending_ask = { slot = 3, item_id = 4096, price = 15000, stack = true }
local fee_pkt = "\x4C\x1E\x00\x00\x04\xFF\x01\x02" .. string.pack("<I4HHI4", 350, 3, 4096, 0)
ah_packets.on_packet(fee_pkt)
assert(got_fee == 350, "0x04C AskCommit parses listing fee")
