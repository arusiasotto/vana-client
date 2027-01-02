-- DreamyAH for vana-client: 0x120 searchable Auction House + compare, price graphs, watchlist, selling, and ledger.

local protocol = require("src.protocol")
local catalog_mod = require("src.catalog")
local prices = require("src.prices")
local ledger = require("src.ledger")
local watch = require("src.watch")
local scanner = require("src.scanner")
local ah_packets = require("src.ah_packets")
local window = require("src.window")

local Op = protocol.Operation
local Status = protocol.Status

local catalog = catalog_mod.new()
catalog:load_shipped()
timer.after(0, function()
  catalog:enrich_step(250, function() sleep_frames(1) end)
end)

local cat_req_id = nil
local cat_frags, cat_seen = {}, {}
local pending_bid = nil

local function refresh_catalog()
  cat_frags, cat_seen = {}, {}
  cat_req_id = protocol.send_request(Op.CatalogRequest, 0, protocol.ItemForm.Single, 0)
  window.set_status("Refreshing catalog from server...")
end

local function submit_bid(item_id, form, amount)
  local entry = catalog:get(item_id)
  local name = entry and entry.name or ("Item #" .. item_id)
  local stack_sz = entry and entry.stack_size or 1
  local is_stack = (form == protocol.ItemForm.Stack and stack_sz > 1)
  local st = prices.stock(item_id)
  local cur_stock = st and (is_stack and st.stack or st.single) or nil
  local buy_orders = (settings.get("buy_orders") == true)
  local is_order = (buy_orders and cur_stock == 0)

  if cur_stock == 0 and not buy_orders then
    window.set_status("Out of stock. Enable VanaDreams Buy Orders in mod settings to place buy orders.")
    return
  end

  local function send()
    local req_id = protocol.send_request(Op.BidRequest, item_id, is_stack and protocol.ItemForm.Stack or protocol.ItemForm.Single, amount)
    pending_bid = { req_id = req_id, id = item_id, stack = is_stack, price = amount, name = name, is_order = is_order }
    window.set_status(is_order and "Submitting buy order..." or "Submitting bid...")
  end
  if settings.get("confirm_bid") ~= false then
    local prompt_text = is_order
      and string.format("Place buy order of %s gil on %s (%s)? Your gil is held until someone sells you this.", prices.fmt_gil(amount), name, is_stack and "Stack" or "Single")
      or string.format("Bid %s gil on %s (%s)?", prices.fmt_gil(amount), name, is_stack and "Stack" or "Single")
    local ok_label = is_order and "Place Order" or "Bid"
    ui.prompt(prompt_text,
      { ok_label, "Cancel" }, function(ans)
        if ans == 1 then send() end
      end)
  else
    send()
  end
end

window.install(catalog, submit_bid, refresh_catalog)

ah_packets.callbacks.on_open = function()
  if settings.get("on") == false or settings.get("replace_ah") == false then return nil end
  window.open("buy")
  ah_packets.send_info()
  return false
end

ah_packets.callbacks.on_fee = function(ok, fee, ask)
  if not ok or not ask then
    window.set_status("The house refused that item (used, locked, or not for auction).")
    return
  end
  local r = res.item and res.item(ask.item_id)
  local name = (r and r.name) or ("Item #" .. ask.item_id)
  ui.prompt(
    string.format("List %s (%s) for %s gil?\nListing fee: %s gil",
      name, ask.stack and "Stack" or "Single", prices.fmt_gil(ask.price), prices.fmt_gil(fee)),
    { "List it", "Cancel" },
    function(ans)
      if ans == 1 then
        ah_packets.send_lot_in(ask.slot, ask.price, ask.stack)
        window.set_status("Listing " .. name .. "...")
      else
        ah_packets.pending_ask = nil
        window.set_status("Listing cancelled.")
      end
    end
  )
end

ah_packets.callbacks.on_lot_in = function(ok, ask)
  if ok then
    if ask then
      local r = res.item and res.item(ask.item_id)
      ledger.add({ kind = "listed", id = ask.item_id, stack = ask.stack, price = ask.price, name = r and r.name })
    end
    ah_packets.send_info()
    window.set_status("Up for sale!")
  else
    window.set_status("Couldn't list item (not enough gil for fee, slots full, or item changed).")
  end
end

ah_packets.callbacks.on_cancel = function(ok, slot)
  if ok then
    window.set_status("Listing returned to your bag.")
  else
    window.set_status("Couldn't take down listing (inventory full or already sold).")
  end
end

ah_packets.callbacks.on_sales_update = function()
  window.redraw()
end

packets.on_in(ah_packets.PKT_INC, function(pkt)
  if settings.get("on") == false then return end
  return ah_packets.on_packet(pkt.data)
end)

events.on("zone_change", function()
  ah_packets.ah_zone_ok = false
  ah_packets.sales = {}
end)

packets.on_in(protocol.PacketId, function(pkt)
  if settings.get("on") == false then return end
  local header, entries = protocol.decode_response(pkt.data)
  if not header then return end
  local now = clock()

  if header.operation == Op.CatalogFragment then
    if header.request_id ~= cat_req_id then return end
    if header.status ~= Status.Success then
      cat_req_id = nil
      window.set_status(protocol.status_text(header.status))
      return
    end
    local idx = header.fragment_index + 1
    if not cat_seen[idx] then
      cat_seen[idx] = true
      cat_frags[idx] = entries
    end
    local count = 0
    for _ in pairs(cat_seen) do count = count + 1 end
    if header.fragment_count == 0 or count >= header.fragment_count then
      local all = {}
      for i = 1, header.fragment_count do
        for _, e in ipairs(cat_frags[i] or {}) do all[#all + 1] = e end
      end
      catalog:set_entries(all)
      cat_req_id = nil
      timer.after(0, function()
        catalog:enrich_step(250, function() sleep_frames(1) end)
      end)
      window.set_status(string.format("Catalog synchronized: %d AH items.", catalog:size()))
    end
  elseif header.operation == Op.InspectSummary then
    scanner.on_response(header.request_id, header.status, now)
    if header.status == Status.Success then
      prices.set_stock(header.item_id, header.single_count, header.stack_count, os.time())
      local alerts = watch.check_alert(
        header.item_id, header.single_count, header.stack_count,
        prices.summary(header.item_id, false), prices.summary(header.item_id, true)
      )
      for _, msg in ipairs(alerts) do chat.add("DreamyAH: " .. msg) end
      if header.item_id == window.state().selected_id and header.request_id == window.inspect_req then
        window.set_status(string.format("Loaded stock for item #%d.", header.item_id))
      else
        window.redraw()
      end
    elseif header.request_id == window.inspect_req then
      window.set_status(protocol.status_text(header.status))
    end
  elseif header.operation == Op.History then
    if header.status == Status.Success then
      local is_stack = (header.form == protocol.ItemForm.Stack)
      prices.add_history(header.item_id, is_stack, entries)
      if header.item_id == window.state().selected_id then window.redraw() end
    end
  elseif header.operation == Op.BidResult then
    if pending_bid and pending_bid.req_id == header.request_id then
      if header.status == Status.Success then
        ledger.add({
          kind = "bought",
          id = pending_bid.id,
          stack = pending_bid.stack,
          price = pending_bid.price,
          name = pending_bid.name,
        })
      end
      pending_bid = nil
      window.set_status(protocol.status_text(header.status))
    end
  end
end)

timer.every(0.15, function()
  if settings.get("on") == false then return end
  if ui.is_open(window.WIN) then
    scanner.step(clock(), settings.get("scan_rate") or 350, prices)
  end
end)

timer.every(300, function()
  if settings.get("on") == false then return end
  local ids = {}
  for _, w in ipairs(watch.list()) do ids[#ids + 1] = w.id end
  if #ids > 0 then scanner.enqueue(ids, prices, os.time()) end
end)

local function handle_cmd(arg)
  local cmd = (arg or ""):lower()
  if cmd == "refresh" then
    refresh_catalog()
    window.open("buy")
  else
    window.toggle(cmd ~= "" and cmd or nil)
  end
end

commands.register("dreamyah", handle_cmd)
commands.register("ahsearch", handle_cmd)
