-- A script line's spell, ability or weapon skill: looked up by name in what the player knows.

local M = {}

local function norm(name) return (name or ""):lower() end

-- Full spell list by lowercased name (hotbar actions.lua), not only learned spells.
local spell_by_name

local function learned(id)
  for _, sid in ipairs(game.spells() or {}) do
    if sid == id then return true end
  end
  return false
end

local function spell_index()
  if spell_by_name then return spell_by_name end
  local idx = {}
  for id = 1, 1023 do
    local s = res.spell(id)
    if s and s.name and s.name ~= "" then
      local n = norm(s.name)
      local cur = idx[n]
      if not cur or (learned(id) and not learned(cur)) or (learned(id) == learned(cur) and id > cur) then
        idx[n] = id
      end
    end
  end
  spell_by_name = idx
  return spell_by_name
end

function M.clear_spell_cache()
  spell_by_name = nil
end

local function step_of(kind, res_id, wire, name)
  return { kind = kind, res_id = res_id, wire = wire, name = name }
end

function M.lookup_ja(name)
  name = norm(name)
  for _, id in ipairs(game.abilities() or {}) do
    if id >= 0x200 and id < 0x400 then
      local r = res.ability(id)
      if r and r.name and norm(r.name) == name then
        return step_of("ja", id, id - 0x200, r.name)
      end
    end
  end
end

function M.lookup_ws(name)
  name = norm(name)
  for _, id in ipairs(game.abilities() or {}) do
    if id < 0x200 then
      local r = res.ability(id)
      if r and r.name and norm(r.name) == name then
        return step_of("ws", id, id, r.name)
      end
    end
  end
end

function M.lookup_spell(name)
  local want = norm(name)
  -- Prefer a learned spell whose name matches exactly (e.g. Enfire id 100).
  for _, sid in ipairs(game.spells() or {}) do
    local s = res.spell(sid)
    if s and s.name and norm(s.name) == want then
      return step_of("ma", sid, sid, s.name)
    end
  end
  local idx = spell_index()
  local id = idx[want]
  if id and learned(id) then
    local s = res.spell(id)
    return step_of("ma", id, id, s and s.name or name)
  end
  -- Best learned tier when the script asks for a higher roman numeral than we have.
  local base = want:match("^(.+)%s+[ivx]+$") or want
  local esc = base:gsub("(%W)", "%%%1")
  local pick
  for _, sid in ipairs(game.spells() or {}) do
    local s = res.spell(sid)
    if s and s.name then
      local n = norm(s.name)
      if n == base or n == want or n:match("^" .. esc .. "[%s_%-]") then
        if not pick or sid > pick.id then pick = { id = sid, name = s.name } end
      end
    end
  end
  if pick then
    return step_of("ma", pick.id, pick.id, pick.name)
  end
end

function M.rewrite_line(line, step)
  if not step or not step.name then return line end
  local pre, tail = line:match('^(%S+%s+)"[^"]+"(.*)$')
  if pre then return pre .. '"' .. step.name .. '"' .. (tail or "") end
  local pre2, word, tail2 = line:match("^(%S+%s+)(%S+)(.*)$")
  if pre2 and not word:find("<", 1, true) then
    return pre2 .. '"' .. step.name .. '"' .. (tail2 or "")
  end
  return line
end

function M.target_token(line)
  local tags = {}
  for tag in (line or ""):gmatch("(<[^>]+>)") do tags[#tags + 1] = tag end
  return tags[#tags]
end

function M.from_line(line)
  local cmd, quoted = line:match("^/(%a+)%s+\"([^\"]+)\"")
  if not cmd then
    cmd, quoted = line:match("^/(%a+)%s+(%S+)")
    if quoted and quoted:find("<", 1, true) then quoted = nil end
  end
  if not cmd then return nil end
  cmd = cmd:lower()
  if cmd == "magic" then cmd = "ma" end
  if cmd == "jobability" then cmd = "ja" end
  if cmd == "weaponskill" then cmd = "ws" end
  if cmd == "ninjutsu" or cmd == "nin" then cmd = "ma" end
  if cmd == "song" or cmd == "so" then cmd = "ma" end
  if cmd == "pet" then cmd = "ja" end
  if cmd == "ja" then return M.lookup_ja(quoted) end
  if cmd == "ws" then return M.lookup_ws(quoted) end
  if cmd == "ma" then return M.lookup_spell(quoted) end
  return nil
end

return M
