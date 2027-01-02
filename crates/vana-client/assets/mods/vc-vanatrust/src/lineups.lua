-- Trust summon lineups (same storage as trust-lineups): learned trusts from game.spells(), save and call named parties.

local M = {}

local busy = false

local function key(name)
  return (name:lower():gsub("[^%w]", ""))
end

local function party_key(spell)
  local n = spell:gsub("%s*%b()", "")
  n = n:gsub("%s+[IVX]+$", "")
  return key(n)
end

M.key = key
M.party_key = party_key

local function sets()
  local s = storage.character
  s.lineups = s.lineups or {}
  return s.lineups
end

local function called()
  local s = storage.character
  s.called = s.called or {}
  return s.called
end

-- Trust spells the character has learned (id 896..1023), same rule as trust-lineups.
function M.known_trusts()
  local out = {}
  for _, id in ipairs(game.spells()) do
    local s = res.spell(id)
    if s and id >= 896 and id < 1024 and s.name and s.name ~= "" then
      out[key(s.name)] = { id = id, name = s.name, cast = s.cast_time or 5 }
    end
  end
  return out
end

function M.known_count()
  local n = 0
  for _ in pairs(M.known_trusts()) do n = n + 1 end
  return n
end

function M.known_names()
  local known = M.known_trusts()
  local out = {}
  for _, t in pairs(known) do out[#out + 1] = t.name end
  table.sort(out, function(a, b) return a:lower() < b:lower() end)
  return out
end

-- Alter egos out at once: 3 default; "Rhapsody in White" → 4; "Rhapsody in Crimson" → 5 (retail / Vanadreams).
local KI_WHITE, KI_CRIMSON = 2884, 2887

local function has_ki(want)
  for _, id in ipairs(game.key_items()) do
    if id == want then return true end
  end
  return false
end

function M.max_slots()
  local pick = settings.get("summon_slots")
  if pick == "3" or pick == 3 then return 3 end
  if pick == "4" or pick == 4 then return 4 end
  if pick == "5" or pick == 5 then return 5 end
  local crimson = has_ki(KI_CRIMSON)
  local white = has_ki(KI_WHITE)
  if not crimson and not white then
    for _, id in ipairs(game.key_items()) do
      local k = res.key_item(id)
      local n = k and k.name and k.name:lower() or ""
      if n:find("rhapsody in crimson", 1, true) then crimson = true end
      if n:find("rhapsody in white", 1, true) then white = true end
    end
  end
  if crimson then return 5 end
  if white then return 4 end
  return 3
end

function M.trim(names)
  local max = M.max_slots()
  local out = {}
  for i = 1, math.min(max, #(names or {})) do
    local n = names[i]
    if n and n ~= "" then out[#out + 1] = n end
  end
  return out
end

local function trust_count()
  local max = M.max_slots()
  local n = 0
  for _, m in ipairs(game.party()) do
    if m.party == 0 and m.slot and m.slot >= 1 and m.slot <= max and m.name then
      n = n + 1
    end
  end
  return n
end

local function in_party()
  local out = {}
  for i, m in ipairs(game.party()) do
    if i <= 6 and m.name then out[key(m.name)] = true end
  end
  return out
end

local last_cast

local function learn()
  if not last_cast or os.clock() - last_cast.at > 30 then return end
  if in_party()[party_key(last_cast.name)] then
    called()[party_key(last_cast.name)] = last_cast.name
    storage.save()
    last_cast = nil
  end
end

function M.install()
  events.on("action", function(a)
    local me = game.player()
    if not me or a.actor ~= me.id or a.category ~= 4 or a.param < 896 or a.param >= 1024 then return end
    local s = res.spell(a.param)
    if s and s.name and s.name ~= "" then
      last_cast = { name = s.name, at = os.clock() }
      learn()
    end
  end)
  events.on("party_change", learn)
end

local function spell_of(party_name, known)
  local k = key(party_name)
  local seen = called()[k]
  if seen and known[key(seen)] then return known[key(seen)].name end
  local found
  for _, t in pairs(known) do
    if party_key(t.name) == k then
      if found then return known[k] and known[k].name end
      found = t
    end
  end
  return found and found.name
end

function M.from_party()
  local max = M.max_slots()
  local known = M.known_trusts()
  local by_slot = {}
  for _, m in ipairs(game.party()) do
    if m.party == 0 and m.slot and m.slot >= 1 and m.slot <= max and m.name then
      local spell = spell_of(m.name, known)
      if spell then by_slot[m.slot] = spell end
    end
  end
  local names = {}
  for slot = 1, max do
    if by_slot[slot] then names[#names + 1] = by_slot[slot] end
  end
  return names
end

function M.lineup_names()
  local s = sets()
  local out = {}
  for k in pairs(s) do
    if k ~= "_lead" then out[#out + 1] = k end
  end
  table.sort(out)
  return out
end

function M.same_spell(a, b)
  if not a or not b or a == "" or b == "" then return false end
  return party_key(a) == party_key(b)
end

function M.get_lead(lineup_name)
  if not lineup_name or lineup_name == "" then return nil end
  local leads = sets()._lead
  return leads and leads[key(lineup_name)] or nil
end

function M.set_lead(lineup_name, spell)
  if not lineup_name or lineup_name == "" then return end
  local s = sets()
  s._lead = s._lead or {}
  local k = key(lineup_name)
  if spell and spell ~= "" then
    s._lead[k] = spell
  else
    s._lead[k] = nil
  end
  storage.save()
end

-- Name for !trustlead (spell text without "(UC)" and similar).
function M.lead_server_name(spell)
  if not spell or spell == "" then return nil end
  local n = spell:gsub("%s*%b()", ""):gsub("%s+[IVX]+$", "")
  n = n:gsub("^Summon:%s*", ""):gsub("^Trust:%s*", "")
  return n:match("^%s*(.-)%s*$")
end

function M.get_lineup(name)
  if not name or name == "" then return nil end
  return sets()[name:lower()]
end

function M.save_lineup(name, names)
  if not name or name == "" then return false, "name the lineup first" end
  local clean = {}
  for _, n in ipairs(M.trim(names or {})) do
    if n and n ~= "" and n ~= "-" then clean[#clean + 1] = n end
  end
  if #clean == 0 then return false, "pick at least one trust" end
  sets()[name:lower()] = clean
  storage.save()
  return true, clean
end

function M.delete_lineup(name)
  if not name or name == "" then return false end
  local k = name:lower()
  sets()[k] = nil
  M.set_lead(name, nil)
  storage.save()
  return true
end

function M.busy() return busy end

function M.call(names, say, opts)
  if busy then
    if say then say("still calling the last lineup") end
    return false
  end
  busy = true
  local known, here = M.known_trusts(), in_party()
  local ok, err = pcall(function()
    for _, n in ipairs(M.trim(names or {})) do
      if trust_count() >= M.max_slots() then break end
      local t = known[key(n)]
      if not t then
        if say then say("you have not learned " .. n) end
      elseif not here[party_key(t.name)] then
        commands.run(('/ma "%s" <me>'):format(t.name))
        local waited = 0
        repeat
          sleep(0.5)
          waited = waited + 0.5
        until in_party()[party_key(t.name)] or waited >= t.cast + 12
        sleep(4)
      end
    end
  end)
  busy = false
  if not ok then error(err, 0) end
  local lead = opts and opts.lead
  if lead and lead ~= "" then
    local who = M.lead_server_name(lead)
    if who then commands.run("/say !trustlead " .. who) end
  end
  return true
end

return M