-- The gear we carry in the bags it is worn from: the pool every trust's sets are picked from.

local pick = require("src.build.pick")

local M = {}

M.H = {
  items = function(bag) return game.items(bag) end,
  equipment = function() return game.equipment() end,
}

M.EQUIP_BAGS = { 0, 8, 10, 11, 12, 13, 14, 15, 16 }

local owned, sig, hash, raw_sig = nil, nil, nil, nil
M.due = false

local function build_raw_sig()
  local parts = {}
  for _, bag in ipairs(M.EQUIP_BAGS) do
    for _, it in ipairs(M.H.items(bag) or {}) do
      pick.pace()
      if it.id and it.id > 0 then
        local key = bag .. ":" .. it.slot
        local aug = type(it.extdata) == "string" and it.extdata:sub(1, 12) or ""
        parts[#parts + 1] = key .. "=" .. it.id .. "/" .. aug
      end
    end
  end
  return table.concat(parts, ",")
end

-- Rescans; the list is kept (with the pieces scored from it) while the signature stays the same.
function M.refresh()
  local raw = build_raw_sig()
  if owned and raw == raw_sig then return owned end
  raw_sig = raw
  local list, parts = {}, {}
  for _, bag in ipairs(M.EQUIP_BAGS) do
    for _, it in ipairs(M.H.items(bag) or {}) do
      pick.pace()
      local rec = it.id and it.id > 0 and pick.item(it.id)
      if rec and rec.slots and rec.slots ~= 0 then
        local key = bag .. ":" .. it.slot
        list[#list + 1] = { id = it.id, name = rec.name, key = key, bag = bag, index = it.slot, extdata = it.extdata }
        -- The augment words only (bytes 1..12): an enchantment's timer later in the data changes as it is worn.
        local aug = type(it.extdata) == "string" and it.extdata:sub(1, 12) or ""
        parts[#parts + 1] = key .. "=" .. it.id .. "/" .. aug
      end
    end
  end
  local s = table.concat(parts, ",")
  if s ~= sig then
    owned, sig = list, s
    -- FNV-1a: a short stand-in for the signature in saves
    local h = 2166136261
    for i = 1, #s do h = ((h ~ s:byte(i)) * 16777619) & 0xffffffff end
    hash = string.format("%08x", h)
  end
  return owned
end

function M.ready() return owned ~= nil end
function M.owned() return owned or {} end
function M.sig() return hash end

-- The weapons and ammo we wear now (slots 0..3): not ours to give a trust.
function M.worn_weapons()
  local out, eq = {}, M.H.equipment() or {}
  for slot = 0, 3 do
    pick.pace()
    local w = eq[slot]
    local rec = w and w.id and w.id > 0 and pick.item(w.id)
    if rec then out[slot] = rec.name end
  end
  return out
end

return M
