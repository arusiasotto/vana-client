-- Vanadreams trust client: !trustgear auto on|off, !trustgear <id> info, !trustuse <id> info / on|off.

local party = require("src.party")
local control = require("src.control")

local M = {}

M.H = {
  party = function() return game.party() end,
  job = function(id) return res.job(id) end,
  say = function(line) commands.run(line) end,
  now = function() return clock() end,
  print = function(text) chat.add(text) end,
}

M.key = party.key
M.pretty = party.pretty

local info = {}
local info_version = 0
local pending_uses = {}
local asked, echoes = {}, {}
local use_ask_at = {}
local queue, send_at = {}, 0
local party_sig = ""
local USE_RETRY = 8

local function trust_store()
  local st = storage.character
  st.trustgear = st.trustgear or {}
  return st.trustgear
end

function M.snapshot()
  local s = trust_store()
  return { info = info, info_version = info_version, disabled = s.disabled, auto_gear = s.auto_gear }
end

function M.enabled()
  return settings.get("on") ~= false and not trust_store().disabled
end

function M.enqueue(key, line)
  for _, q in ipairs(queue) do
    if q.key == key then q.line = line return end
  end
  queue[#queue + 1] = { key = key, line = line }
end

local function say(text) M.H.print("Trust: " .. text) end

function M.called()
  return party.trusts(M.H.party, M.H.job)
end

local function apply_uses(id, list)
  local i = info[id]
  if not i then
    pending_uses[id] = pending_uses[id] or {}
    pending_uses[id][#pending_uses[id] + 1] = list
    return
  end
  i.uses = i.uses or {}
  local seen = {}
  for idx, u in ipairs(i.uses) do seen[u.name] = idx end
  for name_u, kind in list:gmatch("([%w_%-']+):(%a+)") do
    local at = seen[name_u]
    if at then
      i.uses[at].kind = kind
    else
      i.uses[#i.uses + 1] = { name = name_u, kind = kind }
      seen[name_u] = #i.uses
    end
  end
  i.uses_ready = true
  info_version = info_version + 1
end

function M.filter(text)
  local id, name, job, sub, level = text:match("%[VG trust%] (%d+)|([^|]*)|(%d+)|(%d+)|(%d+)")
  if id then
    id = tonumber(id)
    local old = info[id]
    local nj, nsub, nlvl = tonumber(job), tonumber(sub), tonumber(level)
    local same = old and old.job == nj and old.sub == nsub and old.level == nlvl
    info[id] = {
      name = name, job = nj, sub = nsub, level = nlvl,
      uses = same and old.uses or {}, uses_ready = same and old.uses_ready or false,
      off = old and old.off or {},
    }
    local pending = pending_uses[id]
    if pending then
      pending_uses[id] = nil
      for _, chunk in ipairs(pending) do apply_uses(id, chunk) end
    end
    info_version = info_version + 1
    return false
  end
  local off_id, off_list = text:match("%[VG off%] (%d+)|([^\r\n]*)")
  if off_id then
    local i = info[tonumber(off_id)]
    if i then
      i.off = {}
      for key in off_list:gmatch("%w+") do i.off[key] = true end
      info_version = info_version + 1
    end
    return false
  end
  local uses_id, list = text:match("%[VG uses%] (%d+)|([^\r\n]*)")
  if uses_id then
    apply_uses(tonumber(uses_id), list)
    return false
  end
  if text:find("[VG saved]", 1, true) then return false end
  if next(echoes) and (text:find("!trustgear ", 1, true) or text:find("!trustuse ", 1, true)) then
    local now = M.H.now()
    for line, expires in pairs(echoes) do
      if expires < now then
        echoes[line] = nil
      elseif text:find(line, 1, true) then
        echoes[line] = nil
        return false
      end
    end
  end
end

function M.install()
  filters.chat(function(text)
    local r = M.filter(text)
    if r == false then return false end
  end)
end

function M.tick()
  if not M.enabled() then return end
  local order = party.trusts(M.H.party, M.H.job)
  local sig = {}
  for _, t in ipairs(order) do sig[#sig + 1] = t.id .. ":" .. t.job_id .. ":" .. t.level end
  sig = table.concat(sig, ",")
  if sig ~= party_sig then
    party_sig = sig
    local seen = {}
    for _, t in ipairs(order) do
      seen[t.id] = true
      if t.level > 0 and not asked[t.id] then
        asked[t.id] = true
        M.enqueue(t.id .. " info", string.format("/say !trustgear %d info", t.id))
        M.enqueue(t.id .. " off", string.format("/say !trustuse %d info", t.id))
      end
    end
    for id in pairs(asked) do
      if not seen[id] then
        asked[id], info[id], use_ask_at[id], pending_uses[id] = nil, nil, nil, nil
      end
    end
  end
  local now = M.H.now()
  for _, t in ipairs(order) do
    local i = info[t.id]
    if i and not i.uses_ready and now > (use_ask_at[t.id] or 0) then
      use_ask_at[t.id] = now + USE_RETRY
      M.enqueue(t.id .. " off", string.format("/say !trustuse %d info", t.id))
    end
  end
  if #queue > 0 and now >= send_at then
    local q = table.remove(queue, 1)
    local echo = q.line:gsub("^/say ", "")
    echoes[echo] = now + 8
    M.H.say(q.line)
    send_at = now + 1.2
  end
end

function M.uses_of(t)
  local i = t and info[t.id]
  if not i then return {} end
  local off = i.off or {}
  local out = {}
  for _, u in ipairs(i.uses or {}) do
    out[#out + 1] = { name = u.name, kind = u.kind, off = off[M.key(u.name)] == true }
  end
  return out
end

function M.info_of(t) return t and info[t.id] end
function M.queued() return #queue end

function M.auto_gear(on)
  trust_store().auto_gear = on == true
  control.auto_gear(on == true)
end

function M.auto_gear_state()
  return trust_store().auto_gear
end

function M.set_off(t, action, off)
  local i = info[t.id]
  if not i then return false end
  i.off = i.off or {}
  i.off[M.key(action)] = off and true or nil
  M.enqueue(t.id .. " use " .. action, string.format("/say !trustuse %d %s %s", t.id, off and "off" or "on", action))
  return true
end

local function find(word)
  if not word then return nil end
  local list = M.called()
  local id = tonumber(word)
  for _, t in ipairs(list) do
    if t.id == id then return t end
  end
  local w = word:lower()
  for _, t in ipairs(list) do
    local nm = (info[t.id] and info[t.id].name or t.name or ""):lower()
    if nm == w or nm:find(w, 1, true) == 1 then return t end
  end
end

local function describe(t)
  local i = info[t.id]
  local base = string.format("%s (%s/%s %d)", t.name or "?", t.job, t.sub ~= "" and t.sub or "-", t.level)
  if not i then return base .. ", not yours or not answered yet" end
  if not i.uses_ready then
    return base .. ", server trust OK — waiting for !trustuse info (retries every " .. USE_RETRY .. "s)"
  end
  return base .. ", " .. #(i.uses or {}) .. " actions"
end

M.LINES = {
  { "/vanatrust, /vt", "open the trust window (Lineups tab first)" },
  { "/vanatrust help", "these commands and each trust's status" },
  { "/vanatrust window", "open the trust window" },
  { "/vanatrust auto on|off", "tell the server to pick trust gear from what you carry (!trustgear auto)" },
  { "/vanatrust on, /vanatrust off", "start or stop querying trusts (!trustgear / !trustuse info)" },
  { "/vanatrust <trust>", "show a trust's status and actions" },
  { "/vanatrust use <trust> <on|off> <action>", "toggle a spell, ability or weaponskill (!trustuse)" },
}

local function status_summary()
  local s = trust_store()
  local list = M.called()
  say(s.disabled and "off (/vanatrust on)" or "on")
  if #list == 0 then say("no trusts in the party") end
  for _, trust in ipairs(list) do say(describe(trust)) end
  if #queue > 0 then say(#queue .. " line" .. (#queue == 1 and "" or "s") .. " waiting to be sent") end
end

function M.help()
  say("commands:")
  for _, l in ipairs(M.LINES) do chat.add("Trust: " .. l[1] .. "  " .. l[2]) end
  chat.add("Trust control (Vanadreams server !commands):")
  for _, l in ipairs(control.LINES) do chat.add("  " .. l[1] .. "  " .. l[2]) end
  status_summary()
end

function M.command(args)
  local cmd = (args[1] or ""):lower()
  local s = trust_store()
  if cmd == "" or cmd == "window" then
    if M.window then M.window() end
    return
  end
  if cmd == "help" or cmd == "commands" then
    M.help()
    return
  end
  if cmd == "off" or cmd == "on" then
    s.disabled = cmd == "off" or nil
    say(cmd == "off" and "off: queries paused" or "on")
    return
  end
  if cmd == "auto" or cmd == "gear" then
    local mode = (args[2] or ""):lower()
    if mode ~= "on" and mode ~= "off" then
      say("/vanatrust auto on|off  (!trustgear auto)")
      return
    end
    M.auto_gear(mode == "on")
    return
  end
  if cmd == "use" then
    local t = find(args[2])
    local state = (args[3] or ""):lower()
    local action = table.concat(args, " ", 4)
    if not t or (state ~= "on" and state ~= "off") or action == "" then
      say("/vanatrust use <trust> <on|off> <action>")
      return
    end
    say(M.set_off(t, action, state == "off") and (action .. " " .. state .. " for " .. (t.name or "?"))
      or "that trust has not answered yet")
    return
  end
  local t = cmd ~= "" and find(cmd)
  if t then
    say(describe(t))
    local i = info[t.id]
    if i and not i.uses_ready then
      say("To server: /say !trustuse " .. t.id .. " info (for the [VG uses] line)")
      return
    end
    local uses = M.uses_of(t)
    if #uses == 0 then
      say("  Uses only its weapon.")
    else
      for _, u in ipairs(uses) do
        say(string.format("  %-24s %s (%s)", M.pretty(u.name), u.off and "off" or "on", u.kind or ""))
      end
    end
    return
  end
  say("/vanatrust help lists commands (or /vt to open the window)")
end

return M
