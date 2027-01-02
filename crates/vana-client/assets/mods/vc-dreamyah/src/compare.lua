-- Gear comparison: parses item descriptions and diffs stats + DPS against equipped gear.

local M = {}

M.H = {
  item = function(id) return res.item and res.item(id) or nil end,
  equipment = function() return game.equipment and game.equipment() or {} end,
}

local SLOT = {
  [0] = "Main", "Sub", "Ranged", "Ammo", "Head", "Body", "Hands", "Legs",
  "Feet", "Neck", "Waist", "Ear 1", "Ear 2", "Ring 1", "Ring 2", "Back",
}
local ELEMENTS = { "Fire", "Ice", "Wind", "Earth", "Lightning", "Water", "Light", "Dark" }
local COMPANION = { Pet = true, Avatar = true, Wyvern = true, Automaton = true, Luopan = true }

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

local function readable(desc)
  return ((desc or ""):gsub("\239([\31-\38])", function(c)
    return (ELEMENTS[c:byte() - 30] or "") .. " res."
  end):gsub("\129\96", "~"))
end

local function is_companion(head)
  for w in head:gmatch("[^&]+") do
    if not COMPANION[trim(w)] then return false end
  end
  return true
end

local function slots_for(mask)
  mask = tonumber(mask) or 0
  if mask == 0 then return nil end
  if (mask & 0x1800) ~= 0 then return { 11, 12 } end
  if (mask & 0x6000) ~= 0 then return { 13, 14 } end
  for s = 0, 15 do
    if (mask & (1 << s)) ~= 0 then return { s } end
  end
  return nil
end

local parsed = {}
function M.stats(id)
  if parsed[id] then return parsed[id] end
  local r = M.H.item(id)
  if not r then return { v = {}, order = {}, label = {}, notes = {} } end
  local s = readable(r.description or "")
  local out = { v = {}, order = {}, label = {}, notes = {} }
  local function add(name, n)
    local k = name:lower()
    if out.v[k] == nil then
      out.v[k] = 0
      out.order[#out.order + 1] = k
      out.label[k] = name
    end
    out.v[k] = out.v[k] + n
  end

  local def = s:match("DEF:%s*%+?(%d+)")
  if def then add("DEF", tonumber(def)) end

  local dsign, dtext = s:match("DMG:%s*(%+?)(%d+)")
  local lsign, ltext = s:match("Delay:%s*(%+?)(%d+)")
  local dmg = tonumber(dtext) or ((r.damage or 0) > 0 and r.damage or nil)
  local delay = tonumber(ltext) or ((r.delay or 0) > 0 and r.delay < 999 and r.delay or nil)
  if dmg and dmg > 0 then
    add("DMG", dmg)
    if delay then add("Delay", delay) end
    out.added = (dsign == "+" or lsign == "+")
  end
  s = s:gsub("DEF:%s*[%+%-]?%d+", ""):gsub("DMG:%s*[%+%-]?%d+", ""):gsub("Delay:%s*[%+%-]?%d+", "")

  local cond, pet = false, ""
  for raw in (s .. "\n"):gmatch("([^\n]*)\n") do
    local line = trim(raw)
    if line ~= "" and cond then
      out.notes[#out.notes + 1] = line
    elseif line ~= "" then
      local prefix = pet
      local head, rest = line:match("^([^:%+%-]+):%s*(.*)$")
      if head and is_companion(head) then
        prefix, line = trim(head) .. ": ", rest
        pet = prefix
      elseif head then
        cond = true
        out.notes[#out.notes + 1] = line
      else
        pet = ""
      end
      if not cond then
        local handled = false
        for tok in line:gmatch("[^,]+") do
          local name, num, pct = trim(tok):match("^([%a%s%.%-:]-)%s*([%+%-]%d+)(%%?)$")
          if name and name ~= "" and not trim(tok):find("~", 1, true) then
            add(prefix .. trim(name) .. pct, tonumber(num))
            handled = true
          end
        end
        if not handled then out.notes[#out.notes + 1] = line end
      end
    end
  end
  parsed[id] = out
  return out
end

local function dps_of(st)
  if st.added or not st.v.dmg or not st.v.delay or st.v.delay <= 0 then return nil end
  return st.v.dmg * 60 / st.v.delay
end

function M.diff(new_id, equipped_id)
  local a = M.stats(new_id)
  local b = equipped_id and M.stats(equipped_id) or { v = {}, order = {}, label = {}, notes = {} }
  local seen, keys = {}, {}
  for _, k in ipairs(a.order) do seen[k] = true; keys[#keys + 1] = k end
  for _, k in ipairs(b.order) do if not seen[k] then seen[k] = true; keys[#keys + 1] = k end end

  local rows, better, worse = {}, 0, 0
  for _, k in ipairs(keys) do
    local va, vb = a.v[k] or 0, b.v[k] or 0
    local delta = va - vb
    if delta ~= 0 then
      local good = (k == "delay") and (delta < 0) or (delta > 0)
      if good then better = better + 1 else worse = worse + 1 end
      rows[#rows + 1] = {
        label = a.label[k] or b.label[k] or k,
        from = vb, to = va, delta = delta, good = good,
      }
    end
  end
  local dps_a, dps_b = dps_of(a), dps_of(b)
  local dps_delta = (dps_a and dps_b) and (dps_a - dps_b) or (dps_a or nil)
  return rows, better, worse, dps_delta, a.notes
end

function M.format_hover(id)
  local r = M.H.item(id)
  if not r then return nil end
  local lines = {}
  if (r.level or 0) > 0 then lines[#lines + 1] = "Lv " .. r.level end
  local slots = slots_for(r.slots)
  if not slots then
    if r.description and r.description ~= "" then lines[#lines + 1] = readable(r.description) end
    return table.concat(lines, "\n")
  end

  local eq = M.H.equipment() or {}
  local best_slot, best_eq, best_rows, best_b, best_w, best_dps, notes = slots[1], nil, nil, -1, 0, nil, nil
  for _, sl in ipairs(slots) do
    local cur = eq[sl] and eq[sl].id or nil
    if cur == 0 then cur = nil end
    local rows, b, w, dps_d, n = M.diff(id, cur)
    if not cur then
      best_slot, best_eq, best_rows, best_b, best_w, best_dps, notes = sl, nil, rows, b, w, dps_d, n
      break
    end
    if b - w > best_b - best_w or best_rows == nil then
      best_slot, best_eq, best_rows, best_b, best_w, best_dps, notes = sl, cur, rows, b, w, dps_d, n
    end
  end

  local eq_name = best_eq and (M.H.item(best_eq) and M.H.item(best_eq).name or ("#" .. best_eq)) or "Empty"
  lines[#lines + 1] = string.format("vs %s (%s): +%d / -%d", SLOT[best_slot] or "?", eq_name, best_b, best_w)
  if best_dps and math.abs(best_dps) >= 0.05 then
    lines[#lines + 1] = string.format("DPS: %+.2f", best_dps)
  end
  for i = 1, math.min(8, #best_rows) do
    local row = best_rows[i]
    lines[#lines + 1] = string.format("  %s: %d -> %d (%+d)", row.label, row.from, row.to, row.delta)
  end
  if #best_rows > 8 then lines[#lines + 1] = string.format("  ...and %d more", #best_rows - 8) end
  if notes and #notes > 0 then lines[#lines + 1] = notes[1] end
  return table.concat(lines, "\n")
end

return M
