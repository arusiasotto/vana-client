-- Searchable AH catalog with category metadata and Usable/Unlearned filters.

local M = {}

M.H = {
  item = function(id) return res.item and res.item(id) or nil end,
  spell = function(id) return res.spell and res.spell(id) or nil end,
  player = function() return game.player and game.player() or nil end,
  can_wear = function(id) return game.can_wear and game.can_wear(id) or true end,
  spells = function() return game.spells and game.spells() or {} end,
}

-- Standard FFXI / LandSandBoat AH categories.
M.CATEGORIES = {
  { 0, "All Categories" },
  { 1, "Hand-to-Hand" }, { 2, "Daggers" }, { 3, "Swords" }, { 4, "Great Swords" },
  { 5, "Axes" }, { 6, "Great Axes" }, { 7, "Scythes" }, { 8, "Polearms" },
  { 9, "Katana" }, { 10, "Great Katana" }, { 11, "Clubs" }, { 12, "Staves" },
  { 13, "Ranged" }, { 14, "Instruments" }, { 15, "Ammunition" },
  { 16, "Shields" }, { 17, "Head" }, { 18, "Neck" }, { 19, "Body" },
  { 20, "Hands" }, { 21, "Waist" }, { 22, "Legs" }, { 23, "Feet" },
  { 24, "Back" }, { 25, "Earrings" }, { 26, "Rings" }, { 27, "Wanted" }, { 27, "Wanted" },
  { 28, "White Magic" }, { 29, "Black Magic" }, { 30, "Summoning" },
  { 31, "Ninjutsu" }, { 32, "Songs" }, { 60, "Dice" }, { 64, "Geomancy" },
  { 33, "Medicines" }, { 34, "Furnishings" }, { 35, "Crystals" },
  { 36, "Cards" }, { 37, "Cursed Items" }, { 38, "Smithing" },
  { 39, "Goldsmithing" }, { 40, "Clothcraft" }, { 41, "Leathercraft" },
  { 42, "Bonecraft" }, { 43, "Alchemy" }, { 44, "Woodworking" },
  { 45, "Misc." }, { 46, "Beast-made" }, { 47, "Fishing" },
  { 48, "Pet Items" }, { 49, "Ninja Tools" }, { 50, "Goldsmithing 2" },
  { 51, "Meat & Eggs" }, { 52, "Seafood" }, { 53, "Vegetables" },
  { 54, "Soups" }, { 55, "Breads & Rice" }, { 56, "Sweets" },
  { 57, "Drinks" }, { 58, "Ingredients" }, { 59, "Fish" },
  { 61, "Automaton" }, { 62, "Grips" }, { 63, "Geomancy 2" },
}

local CAT_NAME = {}
for _, c in ipairs(M.CATEGORIES) do CAT_NAME[c[1]] = c[2] end
function M.category_name(id) return CAT_NAME[id] or ("Category " .. tostring(id)) end

function M.visible_categories(include_wanted)
  local out = {}
  for _, c in ipairs(M.CATEGORIES) do
    if include_wanted or c[1] ~= 27 then
      out[#out + 1] = c
    end
  end
  return out
end

function M.visible_categories(include_wanted)
  local out = {}
  for _, c in ipairs(M.CATEGORIES) do
    if include_wanted or c[1] ~= 27 then
      out[#out + 1] = c
    end
  end
  return out
end

function M.normalize(value)
  local out = tostring(value or ""):lower():gsub("[%s_]+", " ")
  return (out:gsub("^ ", ""):gsub(" $", ""))
end

local scroll_by_name = nil
local function find_spell_for_scroll(item_name)
  if not scroll_by_name then
    scroll_by_name = {}
    for sid = 1, 1024 do
      local sp = M.H.spell(sid)
      if sp and sp.name and sp.name ~= "" then
        scroll_by_name[M.normalize(sp.name)] = sid
      end
    end
  end
  local clean = item_name:gsub("^Scroll of ", ""):gsub("^scroll of ", "")
  return scroll_by_name[M.normalize(clean)]
end

function M.new()
  local obj = { items = {}, by_id = {}, counts = {} }

  local function enrich_one(entry)
    if entry.name then return end
    local r = M.H.item(entry.id)
    local name = (r and r.name and r.name ~= "") and r.name or ("Item #" .. entry.id)
    entry.name = name
    entry.normalized = M.normalize(name)
    entry.level = r and r.level or 0
    entry.slots = r and r.slots or 0
    entry.kind = r and r.kind or ""
  end

  function obj:set_entries(raw_entries)
    table.sort(raw_entries, function(a, b) return a.id < b.id end)
    local unique, by_id, counts = {}, {}, {}
    for _, e in ipairs(raw_entries) do
      if #unique == 0 or unique[#unique].id ~= e.id then
        local entry = {
          id = e.id,
          category = e.category,
          stack_size = e.stack_size or 1,
        }
        unique[#unique + 1] = entry
        by_id[entry.id] = entry
        counts[entry.category] = (counts[entry.category] or 0) + 1
      end
    end
    self.items = unique
    self.by_id = by_id
    self.counts = counts
    self.enriched = false
  end

  function obj:load_shipped()
    local ok, flat = pcall(require, "data.catalog")
    if not ok or type(flat) ~= "table" or #flat == 0 then return false end
    local entries, by_id, counts = {}, {}, {}
    for i = 1, #flat - 2, 3 do
      local id, cat, stack_sz = flat[i], flat[i + 1], flat[i + 2]
      local entry = { id = id, category = cat, stack_size = stack_sz }
      entries[#entries + 1] = entry
      by_id[id] = entry
      counts[cat] = (counts[cat] or 0) + 1
    end
    self.items = entries
    self.by_id = by_id
    self.counts = counts
    self.enriched = false
    return true
  end

  function obj:enrich_step(batch_size, yield_fn)
    batch_size = batch_size or 300
    local n = 0
    for _, entry in ipairs(self.items) do
      if not entry.name then
        enrich_one(entry)
        n = n + 1
        if yield_fn and n % batch_size == 0 then yield_fn() end
      end
    end
    self.enriched = true
  end

  function obj:size() return #self.items end
  function obj:get(id)
    local e = self.by_id[id]
    if e then enrich_one(e) end
    return e
  end

  -- Checks whether an item is usable (gear wearable by current job/race/level, or scroll learnable)
  -- and whether a scroll is already learned.
  function obj:eligibility(entry)
    local is_gear = (entry.slots or 0) ~= 0
    if is_gear then
      return M.H.can_wear(entry.id), false
    end
    if entry.name:find("^Scroll of ") or entry.category >= 28 and entry.category <= 32 or entry.category == 64 then
      local sid = find_spell_for_scroll(entry.name)
      if sid then
        local sp = M.H.spell(sid)
        local me = M.H.player()
        local learned = false
        for _, known_id in ipairs(M.H.spells() or {}) do
          if known_id == sid then learned = true break end
        end
        if sp and sp.levels and me then
          local mj, ml = me.main_job, me.main_level or 0
          local sj, sl = me.sub_job, me.sub_level or 0
          local can_learn = (mj and sp.levels[mj] and sp.levels[mj] <= ml)
            or (not sp.main_only and sj and sp.levels[sj] and sp.levels[sj] <= sl)
          return can_learn == true, learned
        end
        return true, learned
      end
    end
    return true, false
  end

  function obj:filter(opts)
    local query = M.normalize(opts.query or "")
    local cat = opts.category or 0
    local usable_only = opts.usable_only == true
    local unlearned_only = opts.unlearned_only == true
    local in_stock_only = opts.in_stock_only == true
    local prices = opts.prices
    local limit = opts.limit or 80

    -- Fast path: browsing without search or filters takes up to `limit` items without sorting 10k entries.
    if query == "" and not usable_only and not unlearned_only and not in_stock_only then
      local out = {}
      local total = (cat == 0) and #self.items or (self.counts[cat] or 0)
      for _, item in ipairs(self.items) do
        if cat == 0 or item.category == cat then
          enrich_one(item)
          out[#out + 1] = item
          if #out >= limit then break end
        end
      end
      return out, total
    end

    local matches = {}
    for _, item in ipairs(self.items) do
      if cat == 0 or item.category == cat then
        enrich_one(item)
        local rank = 2
        local ok = true
        if query ~= "" then
          local pos = item.normalized:find(query, 1, true)
          if not pos then ok = false
          elseif item.normalized == query then rank = 0
          elseif pos == 1 then rank = 1 end
        end
        if ok and in_stock_only and prices then
          local st = prices.stock(item.id)
          if not st or (st.single == 0 and st.stack == 0) then ok = false end
        end
        if ok and (usable_only or unlearned_only) then
          local usable, learned = self:eligibility(item)
          if usable_only and not usable then ok = false end
          if unlearned_only and learned then ok = false end
        end
        if ok then
          matches[#matches + 1] = { rank = rank, item = item }
        end
      end
    end

    table.sort(matches, function(a, b)
      if a.rank ~= b.rank then return a.rank < b.rank end
      if a.item.normalized ~= b.item.normalized then return a.item.normalized < b.item.normalized end
      return a.item.id < b.item.id
    end)

    local out = {}
    for i = 1, math.min(limit, #matches) do
      out[i] = matches[i].item
    end
    return out, #matches
  end

  return obj
end

return M
