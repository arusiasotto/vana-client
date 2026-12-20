-- Capped table cache: O(1) get/set; when full, drop arbitrary entries (never wipe the whole table).
-- Full LRU was too expensive during index and candidate scans (touch scanned thousands of keys per frame).

local M = {}

function M.new(max)
  return { max = max, n = 0 }
end

function M.get(_cap, store, key)
  if store[key] == nil then return nil end
  return store[key]
end

function M.set(cap, store, key, val)
  if store[key] == nil then
    while cap.n >= cap.max do
      local evict = next(store)
      if not evict then break end
      store[evict] = nil
      cap.n = cap.n - 1
    end
    cap.n = cap.n + 1
  end
  store[key] = val
end

return M