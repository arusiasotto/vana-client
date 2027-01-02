-- DreamyAH wire protocol (packet 0x120) in pure Lua 5.4 (string.pack/unpack).
-- Mirrors VanaDreams server/src/common/dreamy_ah_protocol.h.

local M = {}

M.ProtocolVersion = 1
M.PacketId = 0x120
M.GameHeaderSize = 4

M.Operation = {
  CatalogRequest = 0x01,
  InspectRequest = 0x02,
  BidRequest = 0x03,
  CatalogFragment = 0x81,
  InspectSummary = 0x82,
  History = 0x83,
  BidResult = 0x84,
}

M.ItemForm = {
  Single = 0,
  Stack = 1,
}

M.Status = {
  Success = 0,
  NoMatchingListing = 1,
  InsufficientGil = 2,
  InventoryFull = 3,
  RareConflict = 4,
  InvalidItem = 5,
  NotAuctionable = 6,
  InvalidForm = 7,
  AhUnavailable = 8,
  RateLimited = 9,
  DuplicateRequestPayloadMismatch = 10,
  TransactionFailed = 11,
  InvalidProtocol = 12,
}

local STATUS_TEXT = {
  [M.Status.Success] = "Bid successful. The item was delivered.",
  [M.Status.NoMatchingListing] = "No listing matched that bid.",
  [M.Status.InsufficientGil] = "You do not have enough gil.",
  [M.Status.InventoryFull] = "Your inventory is full.",
  [M.Status.RareConflict] = "You cannot possess another copy of this Rare item.",
  [M.Status.InvalidItem] = "The selected item is invalid.",
  [M.Status.NotAuctionable] = "This item is not supported by the Auction House.",
  [M.Status.InvalidForm] = "The selected Single/Stack form is invalid.",
  [M.Status.AhUnavailable] = "The Auction House is unavailable from your current state or zone.",
  [M.Status.RateLimited] = "Please wait briefly before submitting another request.",
  [M.Status.DuplicateRequestPayloadMismatch] = "The server rejected a reused request identifier.",
  [M.Status.InvalidProtocol] = "DreamyAH protocol mismatch.",
}

function M.status_text(status)
  return STATUS_TEXT[status] or "The Auction House transaction failed."
end

local seq = 0
function M.next_request_id()
  seq = seq + 1
  local t = os.time and os.time() or 0
  return string.pack("<I8", t * 65536 + seq)
end

-- Encodes the 20-byte body after the 4-byte FFXI packet header.
function M.encode_request_body(op, item_id, form, bid_amount, req_id)
  req_id = req_id or M.next_request_id()
  local body = string.pack(
    "<BBBBc8HHI4",
    M.ProtocolVersion,
    op,
    form or M.ItemForm.Single,
    0,
    req_id,
    item_id or 0,
    0,
    bid_amount or 0
  )
  return body, req_id
end

function M.send_request(op, item_id, form, bid_amount)
  local body, req_id = M.encode_request_body(op, item_id, form, bid_amount)
  if packets and packets.inject_out then
    pcall(packets.inject_out, M.PacketId, body)
  end
  return req_id
end

local function trim_cstr(s)
  return (s:match("^[^%z]*") or "")
end

-- Decodes an incoming 0x120 packet (full packet bytes including 4-byte header).
function M.decode_response(raw)
  if type(raw) ~= "string" or #raw < M.GameHeaderSize + 24 then return nil end
  local version, op, status, form, req_id, item_id, category, _, stack_size, single_count, stack_count, frag_idx, frag_cnt, entry_cnt =
    string.unpack("<BBBBc8HBBHHHHH", raw, M.GameHeaderSize + 1)
  local header = {
    version = version,
    operation = op,
    status = status,
    form = form,
    request_id = req_id,
    item_id = item_id,
    category = category,
    stack_size = stack_size,
    single_count = single_count,
    stack_count = stack_count,
    fragment_index = frag_idx,
    fragment_count = frag_cnt,
    entry_count = entry_cnt,
  }
  local payload_pos = M.GameHeaderSize + 25
  local entries = {}
  if op == M.Operation.CatalogFragment then
    for i = 1, entry_cnt do
      if payload_pos + 5 > #raw then break end
      local eid, ecat, _, estack = string.unpack("<HBBH", raw, payload_pos)
      entries[i] = { id = eid, category = ecat, stack_size = estack }
      payload_pos = payload_pos + 6
    end
  elseif op == M.Operation.History then
    for i = 1, entry_cnt do
      if payload_pos + 39 > #raw then break end
      local price, ts, seller, buyer = string.unpack("<I4I4c16c16", raw, payload_pos)
      entries[i] = {
        price = price,
        timestamp = ts,
        seller = trim_cstr(seller),
        buyer = trim_cstr(buyer),
      }
      payload_pos = payload_pos + 40
    end
  end
  return header, entries
end

return M
