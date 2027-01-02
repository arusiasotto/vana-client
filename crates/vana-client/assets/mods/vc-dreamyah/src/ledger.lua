-- Activity ledger: persistent per-character record of AH purchases, listings, take-downs, and sales.

local M = {}

local KEEP = 2000

local function rows()
  storage.character = storage.character or {}
  storage.character.dreamyah_ledger = storage.character.dreamyah_ledger or {}
  return storage.character.dreamyah_ledger
end

function M.add(e)
  local list = rows()
  table.insert(list, 1, {
    kind = e.kind,
    id = e.id,
    stack = e.stack and true or false,
    price = e.price or 0,
    fee = e.fee or 0,
    who = e.who,
    name = e.name,
    at = e.at or os.time(),
  })
  while #list > KEEP do table.remove(list) end
end

function M.filtered(kind, query)
  local list = rows()
  local q = (query or ""):lower()
  local out = {}
  for _, r in ipairs(list) do
    local ok_kind = (not kind or kind == "all" or r.kind == kind)
    local ok_name = (q == "" or (r.name or ""):lower():find(q, 1, true) ~= nil)
    if ok_kind and ok_name then out[#out + 1] = r end
  end
  return out
end

function M.page(kind, page_num, per, query)
  local all = M.filtered(kind, query)
  per = per or 15
  local pages = math.max(1, math.ceil(#all / per))
  local p = math.max(1, math.min(pages, page_num or 1))
  local out = {}
  for i = (p - 1) * per + 1, math.min(#all, p * per) do
    out[#out + 1] = all[i]
  end
  return out, p, pages, #all
end

function M.totals(kind, query)
  local t = { spent = 0, fees = 0, earned = 0, bought = 0, sold = 0, listed = 0, taken = 0 }
  for _, r in ipairs(M.filtered(kind, query)) do
    if r.kind == "bought" then t.spent = t.spent + (r.price or 0); t.bought = t.bought + 1
    elseif r.kind == "sold" then t.earned = t.earned + (r.price or 0); t.sold = t.sold + 1
    elseif r.kind == "listed" then t.fees = t.fees + (r.fee or 0); t.listed = t.listed + 1
    elseif r.kind == "taken" then t.taken = t.taken + 1 end
  end
  t.net = t.earned - t.spent - t.fees
  return t
end

function M.clear()
  if storage.character then storage.character.dreamyah_ledger = {} end
end

return M
