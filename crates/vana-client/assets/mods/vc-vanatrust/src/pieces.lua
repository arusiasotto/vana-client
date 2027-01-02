-- What the client knows about a piece of gear: name, description, usable bags, and augments.
-- Nothing here asks the server.

local M = {}

M.H = {
  items = function(bag) return game.items(bag) end,
  item = function(id) return res.item(id) end,
  augments = function(id, extdata) return res.augments and res.augments(id, extdata) end,
  now = function() return clock and clock() or os.clock() end,
}

local BAGS = {
  { 0, "Inventory" },
  { 8, "Wardrobe" },
  { 10, "Wardrobe 2" },
  { 11, "Wardrobe 3" },
  { 12, "Wardrobe 4" },
  { 13, "Wardrobe 5" },
  { 14, "Wardrobe 6" },
  { 15, "Wardrobe 7" },
  { 16, "Wardrobe 8" },
}

local known = {}
local function item_rec(id)
  if known[id] == nil then
    local r = M.H.item(id)
    if not r then return nil end
    local desc = r.description
    known[id] = {
      name = r.name or "",
      text = (type(desc) == "string" and desc ~= "") and desc or nil,
    }
  end
  return known[id]
end

function M.name(id)
  local r = item_rec(id)
  return (r and r.name ~= "" and r.name) or ("Item " .. tostring(id))
end

function M.text(id)
  local r = item_rec(id)
  return r and r.text or nil
end

local carried, read_at = {}, nil
local function read_bags()
  local now = M.H.now()
  if read_at and now < read_at then return end
  read_at, carried = now + 2, {}
  for _, bag in ipairs(BAGS) do
    for _, it in ipairs(M.H.items(bag[1]) or {}) do
      if it.id and it.id > 0 and it.id ~= 65535 and (it.count == nil or it.count > 0) then
        carried[it.id] = carried[it.id] or {}
        table.insert(carried[it.id], { bag = bag[2], extdata = it.extdata })
      end
    end
  end
end

function M.invalidate()
  read_at = nil
end

function M.copies(id)
  read_bags()
  local list = carried[id] or {}
  for _, c in ipairs(list) do
    if not c.augments then
      local aug = c.extdata and M.H.augments(id, c.extdata)
      c.augments = (aug and aug.lines) or {}
    end
  end
  return list
end

function M.place(id)
  local names, seen = {}, {}
  for _, c in ipairs(M.copies(id)) do
    if not seen[c.bag] then
      seen[c.bag] = true
      names[#names + 1] = c.bag
    end
  end
  if #names == 0 then return nil end
  if #names < 3 then return table.concat(names, " and ") end
  local last = table.remove(names)
  return table.concat(names, ", ") .. " and " .. last
end

return M
