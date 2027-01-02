-- Paced background 0x120 Inspect scanner for visible/filtered items and watchlist polling.

local protocol = require("src.protocol")

local M = {}

local queue = {}
local queued_set = {}
local in_flight = nil
local next_at = 0
local CACHE_TTL = 180

function M.clear()
  queue, queued_set, in_flight = {}, {}, nil
end

function M.enqueue(ids, prices, now)
  for _, id in ipairs(ids) do
    if not queued_set[id] then
      local st = prices.stock(id)
      if not st or (now - st.at) >= CACHE_TTL then
        queued_set[id] = true
        queue[#queue + 1] = id
      end
    end
  end
end

function M.on_response(req_id, status, now)
  if in_flight and in_flight.req_id == req_id then
    in_flight = nil
    if status == protocol.Status.RateLimited then
      next_at = now + 3.0
    end
  end
end

function M.step(now, interval_ms, prices)
  if in_flight then
    if now >= in_flight.expires then in_flight = nil else return false end
  end
  if now < next_at or #queue == 0 then return false end

  while #queue > 0 do
    local id = table.remove(queue, 1)
    queued_set[id] = nil
    local st = prices.stock(id)
    if not st or (now - st.at) >= CACHE_TTL then
      local req_id = protocol.send_request(protocol.Operation.InspectRequest, id, protocol.ItemForm.Single, 0)
      in_flight = { id = id, req_id = req_id, expires = now + 5.0 }
      next_at = now + (interval_ms or 350) / 1000.0
      return true, req_id, id
    end
  end
  return false
end

function M.pending() return #queue + (in_flight and 1 or 0) end

return M
