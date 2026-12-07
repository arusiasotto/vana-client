-- Pack/sort lanes: consolidate same item id and group similar stacks (abjurations, shards, stones…).

local M = {}

local CAT = {
  abjuration = 10,
  shard = 15,
  cluster = 16,
  rema_stone = 17,
  ancient = 20,
  currency_token = 25,
  crystal = 30,
  usable = 40,
  gear = 50,
  general = 90,
}

local GROUP_CATS = {
  [CAT.abjuration] = true,
  [CAT.shard] = true,
  [CAT.cluster] = true,
  [CAT.rema_stone] = true,
  [CAT.ancient] = true,
  [CAT.crystal] = true,
  [CAT.currency_token] = true,
}

local ANCIENT_NAME = {
  "beastcoin", "abyssite", "cruor", "lucid", "pawn", "azureos",
  "mollifier", "penetrator", "herder", "solicitous", "prowler",
}

local MOG_DEFAULT = { 1, 9, 2, 4 }
local MOG_BY_CAT = {
  [CAT.abjuration] = { 4, 9, 2, 1 },
  [CAT.shard] = { 2, 4, 9, 1 },
  [CAT.cluster] = { 2, 4, 9, 1 },
  [CAT.rema_stone] = { 4, 9, 2, 1 },
  [CAT.ancient] = { 4, 9, 2, 1 },
  [CAT.currency_token] = { 4, 9, 2, 1 },
  [CAT.crystal] = { 2, 4, 1, 9 },
}

local function lower(s)
  return (s or ""):lower()
end

function M.classify(id)
  local r = res.item(id)
  if not r then return CAT.general, "" end
  local name = r.name or ""
  local lname = lower(name)
  if name:find("^Abjuration") then
    return CAT.abjuration, "abjuration"
  end
  if lname:find(" shard", 1, true) or lname:match(" shard$") then
    return CAT.shard, "shard"
  end
  if lname:find(" cluster", 1, true) or lname:match(" cluster$") then
    return CAT.cluster, "cluster"
  end
  if lname:find("pluton", 1, true) or lname:find("beitetsu", 1, true) or lname:find("riftborn boulder", 1, true) then
    return CAT.rema_stone, "rema_stone"
  end
  for _, bit in ipairs(ANCIENT_NAME) do
    if lname:find(bit, 1, true) then return CAT.ancient, "ancient" end
  end
  if r.kind == "currency" or name:find("^%d+ x ") then
    return CAT.currency_token, "currency"
  end
  if lname:find(" crystal", 1, true) or lname:match("^[a-z]+ crystal") then
    return CAT.crystal, "crystal"
  end
  if r.kind == "weapon" or r.kind == "armor" then return CAT.gear, name end
  if r.kind == "usable" then return CAT.usable, name end
  return CAT.general, name
end

function M.pack_lane(id)
  local cat = M.classify(id)
  if cat == CAT.usable then return "field" end
  if cat == CAT.gear then return nil end
  return "mog"
end

function M.sort_key(id)
  local cat, sub = M.classify(id)
  local r = res.item(id)
  local name = r and r.name or ""
  return { cat, sub, name, id }
end

function M.mog_dest_order(id)
  local cat = M.classify(id)
  return MOG_BY_CAT[cat] or MOG_DEFAULT
end

function M.same_group(id_a, id_b)
  if id_a == id_b then return true end
  local ca = M.classify(id_a)
  local cb = M.classify(id_b)
  if ca ~= cb then return false end
  return GROUP_CATS[ca] == true
end

return M