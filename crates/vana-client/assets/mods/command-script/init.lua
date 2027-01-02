-- Command Script: named multi-line scripts per job, run with //cs <word>.

local data = require("src.data")
local jobs = require("src.jobs")
local runner = require("src.runner")
local manager = require("src.manager")

local ok, err, bad = data.init({
  read = fs.read,
  write = fs.write,
  decode = json.decode,
  encode = function(value) return json.encode(value, { pretty = true }) end,
  log = log.warn,
})
local function read_failed(why, file)
  file = file or data.file()
  chat.add("Command Script: " .. file .. " could not be read (" .. tostring(why) .. "); a copy was kept as " .. file .. ".bad.")
end
if not ok then read_failed(err, bad) end

local function changed()
  manager.refresh()
end

manager.hooks.changed = changed
manager.hooks.run = function(word)
  if not settings.get("on") then return end
  if runner.run(word) then
    chat.add(('Command Script: running "%s".'):format(word))
  else
    chat.add('Command Script: no script "' .. tostring(word) .. '" for this job.')
  end
end

local function usage()
  chat.add("Command Script:")
  for _, line in ipairs(commands.usage("cs")) do chat.add("  " .. line) end
  chat.add("  //cs <word>  runs a saved script")
end

local function list_scripts()
  local mj = select(1, jobs.current()) or "?"
  local rows = data.sorted(mj)
  chat.add(("Command Script (%s):"):format(mj))
  if #rows == 0 then
    chat.add("  (none)")
    return
  end
  for _, row in ipairs(rows) do
    chat.add(("  %s (%s): %s"):format(row.word, row.entry.scope, table.concat(row.entry.lines or {}, "; ")))
  end
end

-- //cs add [all] <word> <command>; <command>
local function add_script(words)
  local every = (words[1] or ""):lower() == "all"
  if every then table.remove(words, 1) end
  local word = data.sanitize_word(table.remove(words, 1))
  local lines = data.split_lines(table.concat(words, " "), ";")
  if not word or #lines == 0 then
    chat.add('Command Script: //cs add [all] <word> <command>; <command>, e.g. //cs add pull /ja "Provoke" <t>; then /ws "Fast Blade" <t>')
    return
  end
  local scope = every and "ALL" or (select(1, jobs.current()) or "ALL")
  local saved, why = data.set(word, lines, scope)
  if saved then
    chat.add(("Command Script: saved //cs %s (%s, %d line%s)."):format(word, scope, #lines, #lines == 1 and "" or "s"))
    changed()
  else
    chat.add("Command Script: could not save: " .. tostring(why))
  end
end

local function remove_script(word)
  local removed, scope = data.remove(word)
  if removed then
    chat.add(("Command Script: removed //cs %s (%s)."):format(data.sanitize_word(word), scope))
    changed()
  else
    chat.add('Command Script: no script "' .. tostring(word) .. '" for this job.')
  end
end

-- //cs typed in chat and /cs lines inside a script.
local function dispatch_cs(cmd, ...)
  local a = ...
  cmd = (cmd or ""):lower()
  if cmd == "add" then
    add_script({ ... })
  elseif cmd == "remove" or cmd == "delete" then
    remove_script(a)
  elseif cmd == "help" then
    usage()
  elseif cmd == "stop" then
    runner.stop()
  elseif cmd == "reload" then
    local loaded, why, file = data.load()
    if not loaded then read_failed(why, file) end
    changed()
  elseif cmd == "list" then
    list_scripts()
  elseif cmd == "run" then
    if a and a ~= "" then manager.hooks.run(a) else usage() end
  else
    local word = data.sanitize_word(cmd)
    if word and data.get(word, select(1, jobs.current())) then
      manager.hooks.run(word)
    else
      chat.add('Command Script: unknown //cs command or script "' .. cmd .. '".')
      usage()
    end
  end
end

runner.hooks.dispatch_cs = dispatch_cs

commands.register("cs", function(cmd, ...)
  if not settings.get("on") then
    chat.add("Command Script is off (Mods page).")
    return
  end
  if (cmd or "") == "" then
    manager.toggle()
  else
    dispatch_cs(cmd, ...)
  end
end)

events.on("job_change", changed)
events.on("action", runner.on_action)
timer.every(0.05, runner.tick)

local function use_world()
  local ok, info = pcall(game.info)
  if not ok or type(info) ~= "table" then return end
  local switched, loaded, why, file = data.set_world(info.server)
  if not switched then return end
  if loaded then changed() else read_failed(why, file) end
end

timer.every(1, use_world)
use_world()
