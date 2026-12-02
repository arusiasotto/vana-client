-- Runs a script's lines: wait, then / burst chains (client pending API), and ordinary game commands.

local data = require("src.data")
local match = require("src.match")

local M = {}

M.LINK_GAP = 3.3
M.SPELL_GAP = 1.25

M.hooks = { say = function(msg) chat.add("Command Script: " .. msg) end, dispatch_cs = nil }

local running = nil
local MAX_WAIT = 60

local PHASE = { idle = "idle", pending = "pending", gap = "gap", ready = "ready" }

local function now() return os.clock() end

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function clamp_wait(text)
  local n = tonumber(text) or 0
  if n < 0 then n = 0 end
  if n > MAX_WAIT then n = MAX_WAIT end
  return n
end

local function parse_line(line)
  line = trim(line)
  if line == "" then return "skip" end
  local only = line:match("^[Ww][Aa][Ii][Tt]%s+([%d%.]+)$") or line:match("^/[Ww][Aa][Ii][Tt]%s+([%d%.]+)$")
  if only then return "wait", clamp_wait(only) end
  local body, after = line:match("^(.-)%s*<%s*[Ww][Aa][Ii][Tt]%s+([%d%.]+)%s*>%s*$")
  if body then
    body = trim(body)
    if body == "" then return "wait", clamp_wait(after) end
    return "cmd", body, clamp_wait(after)
  end
  return "cmd", line
end

M.parse_line = parse_line

local function say(msg)
  M.hooks.say(msg)
end

local function player_id()
  local p = game.player()
  return p and p.id
end

local function needs_target(line)
  return line:find("<t>", 1, true) or line:find("<st", 1, true)
end

local function action_ready()
  local ok, ready = pcall(game.action_ready)
  return ok and ready
end

local function link_gap(kind, wire)
  if kind == "ma" then
    local gap = M.SPELL_GAP
    if wire then
      local s = res.spell(wire)
      local t = s and s.cast_time
      if type(t) == "number" and t > 0.5 then
        gap = math.max(gap, t + 1.0)
      end
    end
    return gap
  end
  return M.LINK_GAP
end

local function step_label(step)
  return (step and step.name) or "?"
end

local function end_run(msg)
  if msg then say(msg) end
  running = nil
end

local function split_then_burst(line)
  local rest = line:match("^[Tt][Hh][Ee][Nn]%s+(.+)$")
  if rest then return rest, false end
  rest = line:match("^[Bb][Uu][Rr][Ss][Tt]%s+(.+)$")
  if rest then return rest, true end
  return nil
end

local function finish_pending(r, res)
  if not running or running ~= r or r.phase ~= PHASE.pending then return end
  local state = res and res.state or "quiet"
  if state == "idle" then
    end_run(('Script "%s": command was not sent (client refused or nothing pending).'):format(r.word))
    return
  end
  if state == "refused" then
    local why = res.why and (" — " .. res.why) or ""
    end_run(('Script "%s": %s refused%s.'):format(r.word, step_label(r.last_step), why))
    return
  end
  if state == "quiet" then
    end_run(('Script "%s": %s — no reply from the server.'):format(r.word, step_label(r.last_step)))
    return
  end
  if state == "interrupted" then
    end_run(('Script "%s": %s interrupted.'):format(r.word, step_label(r.last_step)))
    return
  end
  if state == "replaced" then
    end_run(('Script "%s": %s replaced before it finished.'):format(r.word, step_label(r.last_step)))
    return
  end
  if state ~= "answered" then
    end_run(('Script "%s": unexpected pending state "%s".'):format(r.word, tostring(state)))
    return
  end
  r.last_step = nil
  if r.deferred_line then
    r.phase = PHASE.gap
    r.at = now() + (r.deferred_gap or 0)
  else
    r.phase = PHASE.idle
    r.at = now()
    r.index = (r.step_index or r.index) + 1
  end
end

local function queue_then(r, step, at_index)
  local next_line = r.lines[at_index + 1]
  if not next_line then return end
  local rest, burst = split_then_burst(next_line)
  if not rest then return end
  r.deferred_line = rest
  r.deferred_gap = burst and 0 or link_gap(step.kind, step.wire)
  r.then_index = at_index + 1
end

local function run_cs_line(line)
  local args = {}
  for w in line:gmatch("%S+") do args[#args + 1] = (w:gsub('^"(.*)"$', "%1")) end
  local first = (args[1] or ""):lower()
  table.remove(args, 1)
  if M.hooks.dispatch_cs then
    M.hooks.dispatch_cs(first, table.unpack(args))
  end
end

local function fire_step(line, step)
  local tgt = match.target_token(line)
  if step.kind == "ma" and actions and actions.cast then
    actions.cast(step.wire, tgt or "<me>")
  elseif step.kind == "ws" and actions and actions.weaponskill then
    actions.weaponskill(step.wire, tgt or "<t>")
  elseif step.kind == "ja" and actions and actions.ability then
    actions.ability(step.res_id, tgt or "<me>")
  else
    commands.run(line)
  end
end

-- Send one game command line; returns false if the script should stop.
local function dispatch_line(r, line)
  local kind, cmd, after = parse_line(line)
  if kind == "skip" then
    return true
  end
  if kind == "wait" then
    r.at = now() + cmd
    return true
  end
  line = cmd
  local step = match.from_line(line)
  local spell_cmd = (line:match("^(%S+)") or ""):lower()
  if spell_cmd:match("^/(ma|magic|nin|ninjutsu|so|song)") and not step then
    local label = line:match('"([^"]+)"') or line:match("^/%S+%s+(%S+)") or line
    say(('Script "%s": unknown or unlearned spell %s, stopped.'):format(r.word, label))
    return false
  end
  if step and line:find('"', 1, true) then
    line = match.rewrite_line(line, step)
  end
  if line:match("^/(cs)%s") then
    run_cs_line(line)
    r.at = now() + ((after and after > 0) and after or 0.3)
    return true
  end
  if step and (actions and actions.when_done) then
    local ok, err = pcall(function() fire_step(line, step) end)
    if not ok then
      say(('Script "%s": could not cast (%s); trying the line.'):format(r.word, tostring(err)))
      commands.run(line)
      r.at = now() + ((after and after > 0) and after or 0.3)
      return true
    end
    r.step_index = r.index
    r.last_step = step
    actions.when_done(function(res) finish_pending(r, res) end)
    r.phase = PHASE.pending
    queue_then(r, step, r.step_index)
    return true
  end
  if step then
    local ok, err = pcall(function() fire_step(line, step) end)
    if not ok then
      say(('Script "%s": could not cast (%s); trying the line.'):format(r.word, tostring(err)))
    end
  else
    commands.run(line)
  end
  r.at = now() + ((after and after > 0) and after or 0.3)
  return true
end

function M.tick()
  local r = running
  if not r or now() < r.at then return end
  if r.phase == PHASE.pending then return end

  if r.phase == PHASE.gap then
    r.phase = PHASE.ready
    r.at = now()
    return
  end

  if r.phase == PHASE.ready then
    if not action_ready() then
      r.at = now() + 0.05
      return
    end
    local line = r.deferred_line
    r.deferred_line = nil
    r.deferred_gap = nil
    r.index = r.then_index or r.index
    r.step_index = r.index
    r.then_index = nil
    r.phase = PHASE.idle
    if not dispatch_line(r, line) then
      running = nil
      return
    end
    if r.phase ~= PHASE.pending then
      r.index = r.index + 1
    end
    return
  end

  local line = r.lines[r.index]
  if not line then
    say(('Script "%s" finished.'):format(r.word))
    running = nil
    return
  end

  local rest = split_then_burst(line)
  if (line:match("^[Tt][Hh][Ee][Nn]%s+") or line:match("^[Bb][Uu][Rr][Ss][Tt]%s+")) and not rest then
    say(('Script "%s": empty then/burst line, stopped.'):format(r.word))
    running = nil
    return
  end
  if rest then
    line = rest
    r.index = r.index + 1
  end

  if not dispatch_line(r, line) then
    running = nil
    return
  end
  if r.phase ~= PHASE.pending then
    r.index = r.index + 1
  end
end

function M.run(word, lines)
  if running then
    say(('Script "%s" is still running.'):format(running.word))
    return true
  end
  lines = lines or (data.get(word, select(1, require("src.jobs").current())) or {}).lines
  if type(lines) ~= "table" or #lines == 0 then
    return false
  end
  local copy = {}
  for i, l in ipairs(lines) do copy[i] = l end
  running = {
    word = word,
    lines = copy,
    index = 1,
    at = 0,
    phase = PHASE.idle,
  }
  return true
end

function M.stop()
  if running then
    say(('Script "%s" stopped.'):format(running.word))
    running = nil
  end
end

function M.running() return running ~= nil end

return M