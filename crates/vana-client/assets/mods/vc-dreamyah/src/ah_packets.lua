-- Standard FFXI Auction House packets (0x04E outgoing / 0x04C incoming) in pure Lua 5.4.
-- Lets vc-dreamyah replace the native AH menu while keeping Sell, Listings, Take Down, and Relist working.

local M = {}

M.PKT_OUT = 0x4E
M.PKT_INC = 0x4C
M.BODY_SIZE = 56 -- 60 bytes total minus 4-byte FFXI header

M.CMD = {
  Open = 0x02,
  AskCommit = 0x04,
  Info = 0x05,
  WorkCheck = 0x0A,
  LotIn = 0x0B,
  LotCancel = 0x0C,
  LotCheck = 0x0D,
  Bid = 0x0E,
}

M.RESULT = {
  Ok = 1,
  Fail = 197,
  Wait = 246,
  Unable = 0xC5,
  Full = 0xE5,
}

M.sales = {}
M.ah_zone_ok = false
M.cancel_pending = nil
M.pending_ask = nil
M.callbacks = {}

local function write_u16(buf, pos, v)
  v = math.max(0, math.floor(v or 0))
  buf[pos] = v & 0xFF
  buf[pos + 1] = (v >> 8) & 0xFF
end

local function write_u32(buf, pos, v)
  v = math.max(0, math.floor(v or 0))
  buf[pos] = v & 0xFF
  buf[pos + 1] = (v >> 8) & 0xFF
  buf[pos + 2] = (v >> 16) & 0xFF
  buf[pos + 3] = (v >> 24) & 0xFF
end

-- Encodes the 56-byte body after the 4-byte FFXI header.
-- Offsets in `params` are 0-based relative to the full 60-byte packet (so >= 0x04).
function M.encode_body(cmd, work_index, params)
  local buf = {}
  for i = 1, M.BODY_SIZE do buf[i] = 0 end
  buf[1] = cmd & 0xFF
  local wi = work_index or -1
  buf[2] = (wi < 0) and (256 + wi) or (wi & 0xFF)
  for _, p in ipairs(params or {}) do
    local bpos = (p.at - 4) + 1
    if bpos >= 1 and bpos <= M.BODY_SIZE then
      if p.u32 then write_u32(buf, bpos, p.u32)
      elseif p.u16 then write_u16(buf, bpos, p.u16)
      else buf[bpos] = (p.u8 or 0) & 0xFF end
    end
  end
  local chars = {}
  for i = 1, M.BODY_SIZE do chars[i] = string.char(buf[i]) end
  return table.concat(chars)
end

function M.send(cmd, work_index, params)
  local body = M.encode_body(cmd, work_index, params)
  if packets and packets.inject_out then
    pcall(packets.inject_out, M.PKT_OUT, body)
  end
  return body
end

function M.free_slot()
  local used = {}
  for _, s in ipairs(M.sales) do used[s.slot] = true end
  for i = 0, 6 do
    if not used[i] then return i end
  end
  return 0
end

function M.send_info()
  M.sales = {}
  return M.send(M.CMD.Info, -1)
end

function M.send_ask_commit(slot, item_id, price, stack)
  M.pending_ask = { slot = slot, item_id = item_id, price = price, stack = stack and true or false }
  return M.send(M.CMD.AskCommit, -1, {
    { at = 0x08, u32 = price },
    { at = 0x0C, u16 = slot },
    { at = 0x0E, u16 = item_id },
    { at = 0x10, u32 = stack and 0 or 1 },
  })
end

function M.send_lot_in(slot, price, stack)
  return M.send(M.CMD.LotIn, M.free_slot(), {
    { at = 0x08, u32 = price },
    { at = 0x0C, u16 = slot },
    { at = 0x10, u32 = stack and 0 or 1 },
  })
end

function M.send_cancel(slot)
  M.cancel_pending = slot
  return M.send(M.CMD.LotCancel, slot)
end

local function u8(d, off) return d:byte(off + 1) or 0 end
local function u16(d, off) return (string.unpack("<H", d, off + 1)) end
local function u32(d, off) return (string.unpack("<I4", d, off + 1)) end

local function on_sales_slot(d)
  if #d < 0x3C then return end
  local slot = u8(d, 0x05)
  local stat = u8(d, 0x14)
  if stat == 0 then return end
  local item = u16(d, 0x28)
  local qty = u8(d, 0x2A)
  local price = u32(d, 0x2C)
  local at = u32(d, 0x38)
  local entry = { slot = slot, item = item, stack = (qty == 0), count = (qty == 0 and 1 or qty), price = price, at = at, state = "listed" }
  for i, s in ipairs(M.sales) do
    if s.slot == slot then M.sales[i] = entry; return end
  end
  M.sales[#M.sales + 1] = entry
  table.sort(M.sales, function(a, b) return a.slot < b.slot end)
end

-- Processes an incoming 0x04C packet. Returns `false` to block the native AH menu when replacing it.
function M.on_packet(d)
  if type(d) ~= "string" or #d < 0x08 then return nil end
  local cmd = u8(d, 0x04)
  local work = u8(d, 0x05)
  if work >= 128 then work = work - 256 end
  local result = u8(d, 0x06)
  local status = u8(d, 0x07)

  if cmd == M.CMD.Open then
    M.ah_zone_ok = true
    if M.callbacks.on_open then
      return M.callbacks.on_open()
    end
  elseif cmd == M.CMD.WorkCheck then
    M.ah_zone_ok = true
  elseif cmd == M.CMD.Info then
    M.ah_zone_ok = true
    if result == M.RESULT.Wait and M.callbacks.on_wait then
      M.callbacks.on_wait()
    elseif M.callbacks.on_info then
      M.callbacks.on_info()
    end
  elseif cmd == M.CMD.LotCancel then
    if M.cancel_pending ~= nil then
      local slot = M.cancel_pending
      M.cancel_pending = nil
      if result == 0 then
        for i, s in ipairs(M.sales) do
          if s.slot == slot then table.remove(M.sales, i); break end
        end
        if M.callbacks.on_cancel then M.callbacks.on_cancel(true, slot) end
      else
        if M.callbacks.on_cancel then M.callbacks.on_cancel(false, slot, result) end
      end
    elseif work >= 0 and (#d < 0x15 or u8(d, 0x14) ~= 0) then
      on_sales_slot(d)
      if M.callbacks.on_sales_update then M.callbacks.on_sales_update() end
    end
  elseif cmd == M.CMD.LotCheck then
    on_sales_slot(d)
    if M.callbacks.on_sales_update then M.callbacks.on_sales_update() end
  elseif cmd == M.CMD.AskCommit then
    if status == 2 and result == M.RESULT.Ok and #d >= 0x14 then
      local fee = u32(d, 0x08)
      local ask = M.pending_ask
      if M.callbacks.on_fee then M.callbacks.on_fee(true, fee, ask) end
    else
      M.pending_ask = nil
      if M.callbacks.on_fee then M.callbacks.on_fee(false, nil, nil) end
    end
  elseif cmd == M.CMD.LotIn then
    local ask = M.pending_ask
    M.pending_ask = nil
    if result == M.RESULT.Ok then
      if M.callbacks.on_lot_in then M.callbacks.on_lot_in(true, ask) end
    else
      if M.callbacks.on_lot_in then M.callbacks.on_lot_in(false, ask, result) end
    end
  end
  return nil
end

function M.active_listings()
  local ah = game.auction and game.auction()
  if ah and ah.slots and #ah.slots > 0 then
    return ah.slots, true
  end
  return M.sales, (ah ~= nil or M.ah_zone_ok)
end

return M
