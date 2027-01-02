-- Combined DreamyAH + VanaCore AH window using vana-client's ui API.

local protocol = require("src.protocol")
local catalog_mod = require("src.catalog")
local compare = require("src.compare")
local prices = require("src.prices")
local ledger = require("src.ledger")
local watch = require("src.watch")
local scanner = require("src.scanner")
local ah_packets = require("src.ah_packets")

local M = {}
M.WIN = "vc-dreamyah"

local TAB_BUY, TAB_WATCH, TAB_SELL, TAB_LISTINGS, TAB_ACTIVITY = 1, 2, 3, 4, 5

local state = {
  tab = TAB_BUY,
  category = 0,
  query = "",
  in_stock = false,
  usable = false,
  unlearned = false,
  selected_id = 0,
  form = protocol.ItemForm.Single,
  bid_text = "1",
  sellable_only = true,
  sell_slot = nil,
  sell_stack = false,
  sell_price = "1",
  watch_idx = nil,
  list_idx = nil,
  act_filter = "all",
  act_page = 1,
  status = "Select an item to inspect stock and price history.",
}

local last_matches = {}
local last_bag = {}
local last_watch = {}
local last_listings = {}

local function pg(el, tab)
  el.page = tab
  return el
end

local function parse_gil(s)
  local n, unit = tostring(s or ""):lower():gsub(",", ""):match("^(%d+%.?%d*)([km]?)$")
  if not n then return nil end
  local v = tonumber(n) * (unit == "k" and 1000 or unit == "m" and 1000000 or 1)
  return v >= 1 and math.floor(v) or nil
end

function M.set_status(msg)
  state.status = msg
  M.redraw()
end

function M.state() return state end

local function request_inspect(id)
  if not id or id == 0 then return end
  state.selected_id = id
  state.status = "Loading availability and sales history..."
  local req_id = protocol.send_request(protocol.Operation.InspectRequest, id, protocol.ItemForm.Single, 0)
  M.inspect_req = req_id
end

local function build_buy(els, catalog)
  local cat_name = catalog_mod.category_name(state.category)
  els[#els + 1] = pg({
    type = "buttons", id = "b_top",
    items = { "Category: " .. cat_name, "Refresh Catalog" },
  }, TAB_BUY)
  els[#els + 1] = pg({
    type = "input", id = "b_search", label = "Search", text = state.query, max = 64, filter = true,
  }, TAB_BUY)
  els[#els + 1] = pg({
    type = "buttons", id = "b_filters",
    items = {
      state.in_stock and "[x] In stock" or "[ ] In stock",
      state.usable and "[x] Usable" or "[ ] Usable",
      state.unlearned and "[x] Unlearned" or "[ ] Unlearned",
    },
  }, TAB_BUY)

  local matches, total = catalog:filter({
    query = state.query,
    category = state.category,
    in_stock_only = state.in_stock,
    usable_only = state.usable,
    unlearned_only = state.unlearned,
    prices = prices,
    limit = 80,
  })
  last_matches = matches

  -- Queue paced background 0x120 inspect for the top visible items.
  local scan_ids = {}
  for i = 1, math.min(40, #matches) do scan_ids[i] = matches[i].id end
  scanner.enqueue(scan_ids, prices, os.time())

  local rows = {}
  local sel_row = nil
  for i, it in ipairs(matches) do
    if it.id == state.selected_id then sel_row = i end
    local st = prices.stock(it.id)
    local stock_txt = st and (it.stack_size > 1 and (st.single .. "/" .. st.stack) or tostring(st.single)) or "..."
    local sum = prices.summary(it.id, false)
    local last_txt = sum and prices.fmt_gil(sum.last) or "-"
    rows[#rows + 1] = {
      it.name,
      it.level > 0 and tostring(it.level) or "",
      stock_txt,
      last_txt,
      icon = { kind = "item", id = it.id },
    }
  end

  local pending = scanner.pending()
  els[#els + 1] = pg({
    type = "text", id = "b_count",
    text = string.format("%d match%s%s", total, total == 1 and "" or "es",
      pending > 0 and (" (scanning " .. pending .. "...)") or ""),
    dim = true,
  }, TAB_BUY)
  els[#els + 1] = pg({
    type = "list", id = "b_list", height = 8, at = sel_row,
    columns = {
      { title = "Item", width = 220 },
      { title = "Lv", width = 34, align = "right" },
      { title = "Stock", width = 60, align = "right" },
      { title = "Last", width = 85, align = "right" },
    },
    rows = rows,
  }, TAB_BUY)

  if state.selected_id > 0 then
    local entry = catalog:get(state.selected_id)
    local r = res.item and res.item(state.selected_id)
    local name = (entry and entry.name) or (r and r.name) or ("Item #" .. state.selected_id)
    local stack_sz = (entry and entry.stack_size) or (r and r.stack) or 1
    local is_stack = (state.form == protocol.ItemForm.Stack and stack_sz > 1)
    local st = prices.stock(state.selected_id)
    local s_cnt = st and st.single or 0
    local k_cnt = st and st.stack or 0

    els[#els + 1] = pg({
      type = "text", id = "b_det_title",
      text = string.format("%s  |  Single: %d%s", name, s_cnt, stack_sz > 1 and ("  |  Stack (" .. stack_sz .. "): " .. k_cnt) or ""),
      colour = { 240, 190, 70, 255 },
    }, TAB_BUY)

    local cmp = compare.format_hover(state.selected_id)
    if cmp and cmp ~= "" then
      els[#els + 1] = pg({ type = "text", id = "b_det_cmp", text = cmp, dim = true }, TAB_BUY)
    end

    local sum = prices.summary(state.selected_id, is_stack)
    if sum then
      local tr = sum.trend and string.format(" (%+.0f%%)", sum.trend * 100) or ""
      els[#els + 1] = pg({
        type = "text", id = "b_det_stats",
        text = string.format("Last: %s  |  Median: %s  |  Range: %s-%s%s",
          prices.fmt_gil(sum.last), prices.fmt_gil(sum.median),
          prices.fmt_gil(sum.min), prices.fmt_gil(sum.max), tr),
        dim = true,
      }, TAB_BUY)
    end

    local series = prices.series(state.selected_id, is_stack)
    els[#els + 1] = pg({
      type = "canvas", id = "b_graph", w = 440, h = 86,
      draw = prices.draw_graph(series, 440, 86),
    }, TAB_BUY)

    local form_items = { is_stack and "Form: Stack" or "Form: Single" }
    form_items[#form_items + 1] = watch.is_watched(state.selected_id, is_stack) and "Unwatch" or "Watch"
    form_items[#form_items + 1] = "Re-inspect"
    els[#els + 1] = pg({ type = "buttons", id = "b_form_btns", items = form_items }, TAB_BUY)

    local cur_stock = st and (is_stack and k_cnt or s_cnt) or nil
    local buy_orders = (settings.get("buy_orders") == true)
    local bid_label = "Submit Bid"
    if cur_stock == 0 then
      bid_label = buy_orders and "Place Buy Order" or "Out of Stock"
    end
    els[#els + 1] = pg({
      type = "input", id = "b_bid_in", label = "Bid (gil)", text = state.bid_text, max = 16,
    }, TAB_BUY)
    els[#els + 1] = pg({
      type = "buttons", id = "b_bid_go",
      items = { bid_label, sum and ("Use Last (" .. prices.fmt_gil(sum.last) .. ")") or "Use 1" },
    }, TAB_BUY)
  end
end

local function build_watch(els)
  local list = watch.list()
  last_watch = list
  if #list == 0 then
    els[#els + 1] = pg({
      type = "text", id = "w_empty",
      text = "No watched items. Select an item on the Buy tab and press Watch.", dim = true,
    }, TAB_WATCH)
    return
  end
  local rows = {}
  for _, w in ipairs(list) do
    local st = prices.stock(w.id)
    local cnt = st and (w.stack and st.stack or st.single) or "..."
    local sum = prices.summary(w.id, w.stack)
    rows[#rows + 1] = {
      w.name or ("#" .. w.id),
      w.stack and "Stack" or "Single",
      tostring(cnt),
      sum and prices.fmt_gil(sum.last) or "-",
      sum and prices.fmt_gil(sum.median) or "-",
      w.max_price and prices.fmt_gil(w.max_price) or "-",
      icon = { kind = "item", id = w.id },
    }
  end
  els[#els + 1] = pg({
    type = "list", id = "w_list", height = 10, at = state.watch_idx,
    columns = {
      { title = "Item", width = 180 },
      { title = "Form", width = 52 },
      { title = "Stock", width = 48, align = "right" },
      { title = "Last", width = 76, align = "right" },
      { title = "Median", width = 76, align = "right" },
      { title = "Alert <", width = 76, align = "right" },
    },
    rows = rows,
  }, TAB_WATCH)
  if state.watch_idx and list[state.watch_idx] then
    els[#els + 1] = pg({
      type = "buttons", id = "w_ops",
      items = { "Inspect in Buy", "Poll Now", "Remove" },
    }, TAB_WATCH)
  end
end

local function build_sell(els)
  els[#els + 1] = pg({
    type = "buttons", id = "s_top",
    items = { state.sellable_only and "[x] Sellable only" or "[ ] Sellable only", "Refresh Bag" },
  }, TAB_SELL)

  local bag = {}
  for _, it in ipairs(game.items and game.items(0) or {}) do
    if it.id and it.id > 0 and it.id ~= 65535 then
      local r = res.item and res.item(it.id)
      local no_ah = r and r.flags and ((r.flags & 0x4000) ~= 0 or (r.flags & 0x0800) ~= 0)
      local locked = (it.locked or 0) ~= 0
      if not state.sellable_only or (not no_ah and not locked) then
        bag[#bag + 1] = { slot = it.slot, id = it.id, count = it.count or 1, locked = locked, no_ah = no_ah, name = r and r.name or ("#" .. it.id), stack = r and r.stack or 1 }
      end
    end
  end
  last_bag = bag

  local rows, sel_row = {}, nil
  for i, b in ipairs(bag) do
    if b.slot == state.sell_slot then sel_row = i end
    local note = b.locked and "Equipped/Locked" or (b.no_ah and "Not AHable" or "")
    local sum = prices.summary(b.id, b.count >= b.stack and b.stack > 1)
    rows[#rows + 1] = {
      b.name,
      "x" .. b.count,
      sum and prices.fmt_gil(sum.last) or "-",
      note,
      icon = { kind = "item", id = b.id },
      colour = (b.locked or b.no_ah) and { 140, 140, 140, 255 } or nil,
    }
  end
  els[#els + 1] = pg({
    type = "list", id = "s_list", height = 9, at = sel_row,
    columns = {
      { title = "Item", width = 200 },
      { title = "Qty", width = 48, align = "right" },
      { title = "Last", width = 85, align = "right" },
      { title = "Note", width = 110 },
    },
    rows = rows,
  }, TAB_SELL)

  if sel_row and bag[sel_row] then
    local b = bag[sel_row]
    local can_stack = b.stack > 1 and b.count >= b.stack
    local use_stack = state.sell_stack and can_stack
    local sum = prices.summary(b.id, use_stack)
    local st = prices.stock(b.id)
    els[#els + 1] = pg({
      type = "text", id = "s_info",
      text = string.format("%s | Stock: %s | %s", b.name,
        st and (st.single .. "/" .. st.stack) or "?",
        sum and ("Last " .. prices.fmt_gil(sum.last) .. " / Med " .. prices.fmt_gil(sum.median)) or "No history"),
      dim = true,
    }, TAB_SELL)
    local btns = { use_stack and ("Stack (" .. b.stack .. ")") or "Single", "Inspect Market" }
    if sum then
      btns[#btns + 1] = "Use Last"
      btns[#btns + 1] = "Use Median"
    end
    els[#els + 1] = pg({ type = "buttons", id = "s_form", items = btns }, TAB_SELL)
    els[#els + 1] = pg({ type = "input", id = "s_price", label = "Ask (gil)", text = state.sell_price, max = 16 }, TAB_SELL)
    els[#els + 1] = pg({ type = "buttons", id = "s_go", items = { "List for Sale" } }, TAB_SELL)
  end
end

local function build_listings(els)
  local slots, zone_ok = ah_packets.active_listings()
  last_listings = slots
  els[#els + 1] = pg({
    type = "buttons", id = "l_top",
    items = { "Refresh Listings" },
  }, TAB_LISTINGS)
  if not zone_ok and #slots == 0 then
    els[#els + 1] = pg({
      type = "text", id = "l_closed",
      text = "Click an Auction House counter (or press Refresh Listings near one) to view and manage your active listings.", dim = true,
    }, TAB_LISTINGS)
    return
  end
  if #slots == 0 then
    els[#els + 1] = pg({ type = "text", id = "l_empty", text = "No active listings.", dim = true }, TAB_LISTINGS)
    return
  end
  local buy_orders = (settings.get("buy_orders") == true)
  local rows = {}
  for _, s in ipairs(slots) do
    local r = res.item and res.item(s.item)
    local is_order = buy_orders and (s.category == 3 or s.state == "buy_order" or s.state == "wanted")
    rows[#rows + 1] = {
      tostring(s.slot),
      r and r.name or ("Item #" .. s.item),
      "x" .. (s.count or 1),
      prices.fmt_gil(s.price),
      is_order and "Buy Order" or (s.state or "listed"),
      icon = { kind = "item", id = s.item },
      colour = is_order and { 128, 160, 224, 255 } or nil,
    }
  end
  if state.list_idx and state.list_idx > #slots then state.list_idx = nil end
  els[#els + 1] = pg({
    type = "list", id = "l_list", height = 9, at = state.list_idx,
    columns = {
      { title = "#", width = 32 },
      { title = "Item", width = 190 },
      { title = "Qty", width = 44, align = "right" },
      { title = "Price", width = 90, align = "right" },
      { title = "State", width = 90 },
    },
    rows = rows,
  }, TAB_LISTINGS)
  if state.list_idx and slots[state.list_idx] then
    els[#els + 1] = pg({
      type = "buttons", id = "l_ops",
      items = { "Take Down", "Inspect Market" },
    }, TAB_LISTINGS)
  end
end

local function build_activity(els)
  local kinds = { "all", "bought", "sold", "listed", "taken" }
  local labels = { "All", "Bought", "Sold", "Listed", "Taken" }
  local mark
  for i, k in ipairs(kinds) do if k == state.act_filter then mark = i end end
  els[#els + 1] = pg({ type = "buttons", id = "a_filter", items = labels, marked = mark }, TAB_ACTIVITY)

  local tot = ledger.totals(state.act_filter)
  els[#els + 1] = pg({
    type = "text", id = "a_totals",
    text = string.format("Spent: %s  |  Earned: %s  |  Fees: %s  |  Net: %s",
      prices.fmt_gil(tot.spent), prices.fmt_gil(tot.earned), prices.fmt_gil(tot.fees), prices.fmt_gil(tot.net)),
    dim = true,
  }, TAB_ACTIVITY)

  local page_rows, cur_p, pages = ledger.page(state.act_filter, state.act_page, 12)
  state.act_page = cur_p
  local rows = {}
  for _, r in ipairs(page_rows) do
    rows[#rows + 1] = {
      os.date("%m/%d %H:%M", r.at or 0),
      r.kind,
      (r.name or ("#" .. (r.id or 0))) .. (r.stack and " (x)" or ""),
      prices.fmt_gil(r.price),
    }
  end
  els[#els + 1] = pg({
    type = "list", id = "a_list", height = 10,
    columns = {
      { title = "Time", width = 88 },
      { title = "Kind", width = 58 },
      { title = "Item", width = 200 },
      { title = "Gil", width = 95, align = "right" },
    },
    rows = rows,
  }, TAB_ACTIVITY)
  els[#els + 1] = pg({
    type = "buttons", id = "a_nav",
    items = { "Newer", string.format("Page %d/%d", cur_p, pages), "Older", "Clear" },
  }, TAB_ACTIVITY)
end

function M.draw(catalog)
  local els = {
    { type = "tabs", id = "tabs", items = { "Buy", "Watch", "Sell", "Listings", "Activity" }, at = state.tab },
  }
  build_buy(els, catalog)
  build_watch(els)
  build_sell(els)
  build_listings(els)
  build_activity(els)
  els[#els + 1] = { type = "text", id = "status", text = state.status or "", dim = true }

  ui.window(M.WIN, {
    title = "DreamyAH",
    width = 500,
    help = "0x120 searchable Auction House with category scanning, gear compare, price history, watchlist, selling, and ledger.",
    elements = els,
  })
end

function M.install(catalog, on_bid, on_refresh)
  M.catalog = catalog
  local redraw_queued = false
  function M.redraw()
    if not ui.is_open(M.WIN) or redraw_queued then return end
    redraw_queued = true
    timer.after(0, function()
      redraw_queued = false
      if ui.is_open(M.WIN) then M.draw(catalog) end
    end)
  end

  ui.on(M.WIN, function(_, e)
    if e.kind == "set" and e.id == "tabs" then
      state.tab = e.index
      M.redraw()
    elseif e.id == "b_search" and (e.kind == "change" or e.kind == "set") then
      state.query = e.text or ""
      M.redraw()
    elseif e.id == "b_top" and e.kind == "press" then
      if e.index == 1 then
        local cats = catalog_mod.visible_categories(settings.get("buy_orders") == true)
        local labels = {}
        for i, c in ipairs(cats) do
          local cnt = (c[1] == 0) and catalog:size() or (catalog.counts[c[1]] or 0)
          labels[i] = string.format("%s (%d)", c[2], cnt)
        end
        ui.menu(labels, function(idx)
          if idx then
            state.category = cats[idx][1]
            M.redraw()
          end
        end)
      elseif e.index == 2 then
        on_refresh()
      end
    elseif e.id == "b_filters" and e.kind == "press" then
      if e.index == 1 then state.in_stock = not state.in_stock
      elseif e.index == 2 then state.usable = not state.usable
      elseif e.index == 3 then state.unlearned = not state.unlearned end
      M.redraw()
    elseif e.id == "b_list" and (e.kind == "set" or e.kind == "press") then
      local idx = e.index or e.at
      local item = idx and last_matches[idx]
      if item then
        state.form = protocol.ItemForm.Single
        local sum = prices.summary(item.id, false)
        if sum then state.bid_text = tostring(sum.last) end
        request_inspect(item.id)
        M.redraw()
      end
    elseif e.id == "b_form_btns" and e.kind == "press" then
      local entry = catalog:get(state.selected_id)
      local stack_sz = entry and entry.stack_size or 1
      local is_stack = (state.form == protocol.ItemForm.Stack and stack_sz > 1)
      if e.index == 1 and stack_sz > 1 then
        state.form = is_stack and protocol.ItemForm.Single or protocol.ItemForm.Stack
        local sum = prices.summary(state.selected_id, not is_stack)
        if sum then state.bid_text = tostring(sum.last) end
        M.redraw()
      elseif e.index == 2 then
        watch.toggle(state.selected_id, is_stack, entry and entry.name)
        M.redraw()
      elseif e.index == 3 then
        request_inspect(state.selected_id)
        M.redraw()
      end
    elseif e.id == "b_bid_in" and (e.kind == "change" or e.kind == "set") then
      state.bid_text = e.text or ""
    elseif e.id == "b_bid_go" and e.kind == "press" then
      if e.index == 1 then
        local g = parse_gil(state.bid_text)
        if not g then state.status = "Enter a valid gil amount."; M.redraw(); return end
        on_bid(state.selected_id, state.form, g)
      elseif e.index == 2 then
        local is_stack = (state.form == protocol.ItemForm.Stack)
        local sum = prices.summary(state.selected_id, is_stack)
        state.bid_text = tostring(sum and sum.last or 1)
        M.redraw()
      end
    elseif e.id == "w_list" and (e.kind == "set" or e.kind == "press") then
      state.watch_idx = e.index or e.at
      M.redraw()
    elseif e.id == "w_ops" and e.kind == "press" then
      local w = state.watch_idx and last_watch[state.watch_idx]
      if not w then return end
      if e.index == 1 then
        state.tab = TAB_BUY
        state.form = w.stack and protocol.ItemForm.Stack or protocol.ItemForm.Single
        request_inspect(w.id)
      elseif e.index == 2 then
        request_inspect(w.id)
      elseif e.index == 3 then
        watch.toggle(w.id, w.stack, w.name)
        state.watch_idx = nil
      end
      M.redraw()
    elseif e.id == "s_top" and e.kind == "press" then
      if e.index == 1 then state.sellable_only = not state.sellable_only end
      M.redraw()
    elseif e.id == "s_list" and (e.kind == "set" or e.kind == "press") then
      local b = last_bag[e.index or e.at]
      if b then
        state.sell_slot = b.slot
        state.sell_stack = (b.stack > 1 and b.count >= b.stack)
        local sum = prices.summary(b.id, state.sell_stack)
        if sum then state.sell_price = tostring(sum.last) end
        M.redraw()
      end
    elseif e.id == "s_form" and e.kind == "press" then
      local b
      for _, row in ipairs(last_bag) do if row.slot == state.sell_slot then b = row break end end
      if not b then return end
      local use_stack = state.sell_stack and b.stack > 1 and b.count >= b.stack
      local sum = prices.summary(b.id, use_stack)
      if e.index == 1 and b.stack > 1 and b.count >= b.stack then
        state.sell_stack = not state.sell_stack
      elseif e.index == 2 then
        protocol.send_request(protocol.Operation.InspectRequest, b.id, protocol.ItemForm.Single, 0)
        state.status = "Inspecting " .. b.name .. "..."
      elseif e.index == 3 and sum then
        state.sell_price = tostring(sum.last)
      elseif e.index == 4 and sum then
        state.sell_price = tostring(sum.median)
      end
      M.redraw()
    elseif e.id == "s_price" and (e.kind == "change" or e.kind == "set") then
      state.sell_price = e.text or ""
    elseif e.id == "s_go" and e.kind == "press" then
      local g = parse_gil(state.sell_price)
      if not g or not state.sell_slot then
        state.status = "Select an item and enter a valid price."
        M.redraw()
        return
      end
      local b
      for _, row in ipairs(last_bag) do if row.slot == state.sell_slot then b = row break end end
      if not b then return end
      local use_stack = state.sell_stack and b.stack > 1 and b.count >= b.stack
      ah_packets.send_ask_commit(b.slot, b.id, g, use_stack)
      state.status = "Asking Auction House for listing fee..."
      M.redraw()
    elseif e.id == "l_top" and e.kind == "press" then
      ah_packets.send_info()
      state.status = "Refreshing active listings..."
      M.redraw()
    elseif e.id == "l_list" and (e.kind == "set" or e.kind == "press") then
      state.list_idx = e.index or e.at
      M.redraw()
    elseif e.id == "l_ops" and e.kind == "press" then
      local s = state.list_idx and last_listings[state.list_idx]
      if not s then return end
      if e.index == 1 then
        ah_packets.send_cancel(s.slot)
        state.list_idx = nil
        state.status = "Taking down listing..."
        M.redraw()
      elseif e.index == 2 then
        state.tab = TAB_BUY
        state.form = s.stack and protocol.ItemForm.Stack or protocol.ItemForm.Single
        request_inspect(s.item)
        M.redraw()
      end
    elseif e.id == "a_filter" and e.kind == "press" then
      local kinds = { "all", "bought", "sold", "listed", "taken" }
      state.act_filter = kinds[e.index] or "all"
      state.act_page = 1
      M.redraw()
    elseif e.id == "a_nav" and e.kind == "press" then
      if e.index == 1 then state.act_page = math.max(1, state.act_page - 1)
      elseif e.index == 3 then state.act_page = state.act_page + 1
      elseif e.index == 4 then ledger.clear(); state.act_page = 1 end
      M.redraw()
    end
  end)
end

function M.open(tab_name)
  local map = { buy = TAB_BUY, watch = TAB_WATCH, sell = TAB_SELL, listings = TAB_LISTINGS, activity = TAB_ACTIVITY }
  if tab_name and map[tab_name] then state.tab = map[tab_name] end
  M.draw(M.catalog)
  ui.open(M.WIN)
end

function M.toggle(tab_name)
  if ui.is_open(M.WIN) and not tab_name then ui.close(M.WIN); return end
  M.open(tab_name)
end

return M
