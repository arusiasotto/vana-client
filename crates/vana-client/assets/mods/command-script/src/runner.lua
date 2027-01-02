-- Runs a script's lines: wait, then / burst chains (client pending API), and ordinary game commands.

local data = require("src.data")
local match = require("src.match")

local M = {}

M.LINK_GAP = 3.3
M.SPELL_GAP = 1.25

M.hooks = { say = function(msg) chat.add("Command Script: " .. msg) end, dispatch_cs = nil }

local running = nil
local MAX_WAIT = 60

M.PET_TIMEOUT = 8

local PHASE = { idle = "idle", pending = "pending", pet = "pet", gap = "gap", ready = "ready" }
-- Action categories that end a pet's move: ws, spell, ability, monster move (Ready / Sic) and pet ability.
local PET_FINISH = { [3] = true, [4] = true, [6] = true, [11] = true, [13] = true, [14] = true }
local SPELL_CMDS = { ma = true, magic = true, nin = true, ninjutsu = true, so = true, song = true }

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

local function action_ready()
  local ok, ready = pcall(game.action_ready)
  return ok and ready
end

-- Counted from the step's answer (its finish), so a spell's cast time is already behind us.
local function link_gap(kind)
  return kind == "ma" and M.SPELL_GAP or M.LINK_GAP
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

-- The step (and, for /pet, the pet's move) is over: wait out the link gap before a then line, or go on.
local function step_done(r)
  r.pet_id = nil
  if r.deferred_line then
    r.phase = PHASE.gap
    r.at = now() + (r.deferred_gap or 0)
  else
    r.phase = PHASE.idle
    r.at = now()
    r.index = (r.step_index or r.index) + 1
  end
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
  if r.pet_id then
    r.phase = PHASE.pet
    r.at = now() + M.PET_TIMEOUT
    return
  end
  step_done(r)
end

local function queue_then(r, step, at_index)
  local next_line = r.lines[at_index + 1]
  if not next_line then return end
  local rest, burst = split_then_burst(next_line)
  if not rest then return end
  r.deferred_line = rest
  r.deferred_gap = burst and 0 or link_gap(step.kind)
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
  local spell_cmd = (line:match("^/(%a+)") or ""):lower()
  if SPELL_CMDS[spell_cmd] and not step then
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
    r.target_id = nil
    if line:find("<t>", 1, true) or line:find("<bt>", 1, true) then
      local tok, t = pcall(game.target)
      r.target_id = tok and t and t.id or nil
    end
    r.pet_id = nil
    if line:match("^/[Pp][Ee][Tt]%s") then
      local pok, pet = pcall(game.entity_by_tag, "pet")
      r.pet_id = pok and pet and pet.id or nil
    end
    r.phase = PHASE.pending
    queue_then(r, step, r.step_index)
    actions.when_done(function(res) finish_pending(r, res) end)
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

-- The target a <t> / <bt> step was sent at is dead, gone or swapped for another.
local function target_lost(r)
  if not r.target_id then return false end
  local ok, t = pcall(game.target)
  if not ok then return false end
  return not t or t.id ~= r.target_id or (t.hpp or 1) <= 0
end

function M.on_action(a)
  local r = running
  if not r or r.phase ~= PHASE.pet or not a or a.actor ~= r.pet_id then return end
  if PET_FINISH[a.category] then step_done(r) end
end

function M.tick()
  local r = running
  if not r then return end
  if r.phase ~= PHASE.idle and target_lost(r) then
    end_run(('Script "%s": target lost, stopped.'):format(r.word))
    return
  end
  if now() < r.at then return end
  if r.phase == PHASE.pending then return end

  if r.phase == PHASE.pet then
    step_done(r)
    return
  end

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

  line = split_then_burst(line) or line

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