-- Watchlist: tracked items with optional "tell me under" price alerts.

local M = {}

local last_stock = {}

local function db()
  storage.character = storage.character or {}
  storage.character.dreamyah_watch = storage.character.dreamyah_watch or {}
  return storage.character.dreamyah_watch
end

local function key(id, stack)
  return tostring(id) .. (stack and ":k" or ":s")
end

function M.is_watched(id, stack)
  return db()[key(id, stack)] ~= nil
end

function M.get(id, stack)
  return db()[key(id, stack)]
end

function M.toggle(id, stack, name)
  local t = db()
  local k = key(id, stack)
  if t[k] then
    t[k] = nil
    return false
  end
  t[k] = { id = id, stack = stack and true or false, name = name, max_price = nil }
  return true
end

function M.set_max(id, stack, max_price)
  local e = db()[key(id, stack)]
  if e then e.max_price = (max_price and max_price > 0) and max_price or nil end
end

function M.list()
  local out = {}
  for _, e in pairs(db()) do out[#out + 1] = e end
  table.sort(out, function(a, b)
    if (a.name or "") ~= (b.name or "") then return (a.name or "") < (b.name or "") end
    return a.id < b.id
  end)
  return out
end

function M.check_alert(id, single_cnt, stack_cnt, summary_s, summary_k)
  local alerts = {}
  for _, stack in ipairs({ false, true }) do
    local w = M.get(id, stack)
    if w then
      local cnt = stack and stack_cnt or single_cnt
      local k = key(id, stack)
      local prev = last_stock[k]
      last_stock[k] = cnt
      if prev == 0 and cnt > 0 then
        alerts[#alerts + 1] = string.format("%s (%s) is back in stock (%d).", w.name or ("#" .. id), stack and "stack" or "single", cnt)
      end
      local sum = stack and summary_k or summary_s
      if w.max_price and sum and sum.last <= w.max_price and cnt > 0 then
        alerts[#alerts + 1] = string.format("%s (%s) last sold for %d gil (under %d).", w.name or ("#" .. id), stack and "stack" or "single", sum.last, w.max_price)
      end
    end
  end
  return alerts
end

return M
