-- Status effects on mobs we are fighting, from action / battle_message packets.

local Dur = require("modules.targets.duration")

local M = {}

local LANDED = { [127] = true, [186] = true, [230] = true, [236] = true, [237] = true, [242] = true, [243] = true,
  [266] = true, [267] = true, [268] = true, [271] = true, [277] = true, [278] = true, [319] = true, [320] = true }
local REMOVED = { [83] = true, [123] = true, [159] = true, [321] = true, [341] = true, [343] = true, [378] = true,
  [453] = true }
local WORN = { [204] = true, [206] = true }
local DEFEATED = { [6] = true, [20] = true, [97] = true }

local on = {}

local function format_mmss(secs)
  secs = math.max(0, math.floor(secs))
  return ("%d:%02d"):format(math.floor(secs / 60), secs % 60)
end

local function put(target, status)
  if not target or target == 0 or not status or status == 0 then return end
  local bag = on[target]
  if not bag then
    bag = {}
    on[target] = bag
  end
  bag[status] = { landed = clock(), duration = Dur.seconds(status) }
end

local function take(target, status)
  local bag = on[target]
  if not bag then return end
  bag[status] = nil
  if not next(bag) then on[target] = nil end
end

function M.on_action(a)
  for _, t in ipairs(a.targets or {}) do
    for _, r in ipairs(t.results or {}) do
      if LANDED[r.message] and r.value and r.value > 0 then
        put(t.id, r.value)
      elseif REMOVED[r.message] then
        take(t.id, r.value)
      end
      local p = r.proc
      if p and (p.message == 160 or p.message == 164) and p.value and p.value > 0 then
        put(t.id, p.value)
      end
    end
  end
end

function M.on_battle_message(target, message, param1)
  if WORN[message] then
    take(target, param1)
  elseif DEFEATED[message] then
    on[target] = nil
  end
end

function M.ids(target_id, max_n)
  local out = {}
  local bag = on[target_id]
  if bag then
    for status in pairs(bag) do out[#out + 1] = status end
  end
  table.sort(out)
  while #out > max_n do table.remove(out) end
  return out
end

function M.tip(target_id, status_id)
  local title = res.status(status_id) or ("Status " .. tostring(status_id))
  local bag = on[target_id]
  local e = bag and bag[status_id]
  if not e or not e.landed then return title, "" end
  local info = res.status_info(status_id)
  if info and info.untimed then
    return title, ("Up %s (no wear timer)"):format(format_mmss(clock() - e.landed))
  end
  if e.duration and e.duration > 0 then
    local left = e.landed + e.duration - clock()
    if left > 0 then
      return title, ("%s left (est.)"):format(format_mmss(left))
    end
    return title, "Should wear off soon"
  end
  return title, ("Up %s (wear time unknown)"):format(format_mmss(clock() - e.landed))
end

function M.tick_slice()
  local now = clock()
  for _, bag in pairs(on) do
    for _, e in pairs(bag) do
      if e.duration and e.duration > 0 and e.landed + e.duration > now then
        return math.floor(now)
      end
    end
  end
  return ""
end

function M.clear()
  for k in pairs(on) do on[k] = nil end
end

return M