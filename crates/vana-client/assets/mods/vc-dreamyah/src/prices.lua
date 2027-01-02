-- Session stock cache + persistent sales history, stats, and price graph primitives.

local M = {}

local KEEP = 160
local session_stock = {}

local function store()
  storage.character = storage.character or {}
  storage.character.dreamyah_prices = storage.character.dreamyah_prices or {}
  return storage.character.dreamyah_prices
end

function M.set_stock(id, single, stack, now)
  session_stock[id] = { single = single or 0, stack = stack or 0, at = now or os.time() }
end

function M.stock(id)
  return session_stock[id]
end

function M.clear_stock()
  session_stock = {}
end

function M.add_history(id, stack, sales)
  if not sales or #sales == 0 then return 0 end
  local db = store()
  local k = stack and "k" or "s"
  db[id] = db[id] or {}
  db[id][k] = db[id][k] or {}
  local rows = db[id][k]

  local seen = {}
  for _, r in ipairs(rows) do
    seen[r[2] .. "/" .. r[1] .. "/" .. (r[3] or "")] = true
  end

  local added = 0
  for _, s in ipairs(sales) do
    local ts = s.timestamp or s.date or 0
    local seller = s.seller or ""
    local key = ts .. "/" .. s.price .. "/" .. seller
    if not seen[key] then
      rows[#rows + 1] = { s.price, ts, seller, s.buyer or "" }
      seen[key] = true
      added = added + 1
    end
  end
  if added > 0 then
    table.sort(rows, function(a, b) return a[2] < b[2] end)
    while #rows > KEEP do table.remove(rows, 1) end
  end
  return added
end

function M.series(id, stack)
  local db = store()
  local entry = db[id]
  local rows = entry and entry[stack and "k" or "s"]
  local out = {}
  if rows then
    for i, r in ipairs(rows) do
      out[i] = { price = r[1], timestamp = r[2], seller = r[3], buyer = r[4] }
    end
  end
  return out
end

function M.summary(id, stack)
  local s = M.series(id, stack)
  local n = #s
  if n == 0 then return nil end
  local recent = {}
  for i = math.max(1, n - 9), n do recent[#recent + 1] = s[i].price end
  local sorted = { table.unpack(recent) }
  table.sort(sorted)
  local mid = sorted[math.ceil(#sorted / 2)]
  local lo, hi = sorted[1], sorted[#sorted]
  local last = s[n].price
  local trend = nil
  if n >= 2 then
    local prev = s[math.max(1, n - 9)].price
    if prev > 0 then trend = (last - prev) / prev end
  end
  return { last = last, median = mid, min = lo, max = hi, trend = trend, count = n }
end

function M.fmt_gil(n)
  local s = tostring(math.floor(n or 0))
  local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return out
end

function M.draw_graph(series, w, h)
  local cmds = {
    { type = "rect", x = 0, y = 0, w = w, h = h, colour = { 18, 22, 30, 220 }, round = 4 },
  }
  if not series or #series == 0 then
    cmds[#cmds + 1] = { type = "text", x = w / 2, y = h / 2 - 6, text = "No price history yet", align = "center", colour = { 140, 145, 160, 255 } }
    return cmds
  end

  local lo, hi = series[1].price, series[1].price
  for _, p in ipairs(series) do
    if p.price < lo then lo = p.price end
    if p.price > hi then hi = p.price end
  end
  local span = math.max(1, hi - lo)
  local pad_l, pad_r, pad_t, pad_b = 8, 8, 12, 12
  local gw, gh = w - pad_l - pad_r, h - pad_t - pad_b

  if #series == 1 then
    local y = pad_t + gh / 2
    cmds[#cmds + 1] = { type = "circle", x = pad_l + gw / 2, y = y, r = 3, colour = { 240, 190, 70, 255 } }
    return cmds
  end

  local prev_x, prev_y
  for i, p in ipairs(series) do
    local x = pad_l + (i - 1) / (#series - 1) * gw
    local y = pad_t + gh - ((p.price - lo) / span) * gh
    if prev_x then
      cmds[#cmds + 1] = { type = "line", x1 = prev_x, y1 = prev_y, x2 = x, y2 = y, width = 1.5, colour = { 100, 195, 240, 255 } }
    end
    cmds[#cmds + 1] = { type = "circle", x = x, y = y, r = 2.2, colour = { 240, 190, 70, 255 } }
    prev_x, prev_y = x, y
  end
  cmds[#cmds + 1] = { type = "text", x = 6, y = 2, text = M.fmt_gil(hi), size = 0.85, colour = { 160, 170, 185, 255 } }
  cmds[#cmds + 1] = { type = "text", x = 6, y = h - 13, text = M.fmt_gil(lo), size = 0.85, colour = { 160, 170, 185, 255 } }
  return cmds
end

return M
