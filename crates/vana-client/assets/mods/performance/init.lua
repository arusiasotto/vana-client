-- Performance frame: FPS, frame time (avg, worst, 1% low), entity count and Lua memory in a dockable edge window.

local WINDOW_SECS = 2.0
local samples = {}
local elapsed = 0
local stats = { fps = 0, avg_ms = 0, worst_ms = 0, low1_fps = 0 }
local active = settings.get("on")
local detail_mode = settings.get("detail")

local function compute_stats()
  local n = #samples
  if n == 0 or elapsed <= 0 then
    return
  end
  local worst = 0
  local sorted = {}
  for i = 1, n do
    local dt = samples[i]
    if dt > worst then worst = dt end
    sorted[i] = dt
  end
  table.sort(sorted, function(a, b) return a > b end)
  local top_n = math.max(1, math.floor(n * 0.01 + 0.5))
  local top_sum = 0
  for i = 1, top_n do
    top_sum = top_sum + sorted[i]
  end
  local low1_dt = top_sum / top_n
  stats.fps = n / elapsed
  stats.avg_ms = (elapsed / n) * 1000
  stats.worst_ms = worst * 1000
  stats.low1_fps = low1_dt > 0 and (1 / low1_dt) or 0
end

events.on("frame", function(dt)
  if not active then
    return
  end
  if dt and dt > 0 then
    samples[#samples + 1] = dt
    elapsed = elapsed + dt
    if elapsed >= WINDOW_SECS then
      compute_stats()
      samples = {}
      elapsed = 0
    end
  end
end)

local function build_elements(detailed)
  local els = {}
  local function add(id, text, dim)
    els[#els + 1] = { type = "text", id = id, text = text, dim = dim }
  end

  add("frame", ("Frame %.2f ms  (worst %.1f)"):format(stats.avg_ms, stats.worst_ms))
  add("low1", ("1%% low %.1f fps"):format(stats.low1_fps))

  if not detailed then
    return els
  end

  els[#els + 1] = { type = "separator" }

  local ent_count = 0
  if game and game.entities then
    local ents = game.entities()
    if ents then
      for _ in pairs(ents) do
        ent_count = ent_count + 1
      end
    end
  end
  add("entities", ("Entities %d"):format(ent_count), true)

  if client and client.window then
    local win = client.window()
    if win then
      add("window", ("Window %dx%d%s"):format(win.w or 0, win.h or 0, win.focused and "" or " (unfocused)"), true)
    end
  end

  local mem_kb = collectgarbage("count")
  local mod_count = 0
  if mods and mods.list then
    local list = mods.list()
    if list then mod_count = #list end
  end
  add("lua", ("Lua %.0f KB  (%d mods)"):format(mem_kb, mod_count), true)

  return els
end

local function refresh()
  if not active then
    ui.close("performance")
    return
  end
  local detailed = detail_mode == "Detailed"
  local heading = stats.fps > 0 and ("%.1f fps  (%.1f ms)"):format(stats.fps, stats.avg_ms) or "Performance"
  ui.window("performance", {
    edge = true,
    resize = true,
    width = 280,
    title = "Performance",
    heading = heading,
    elements = build_elements(detailed),
  })
  ui.open("performance")
end

timer.every(1, refresh)
events.on("settings_changed", function(key, val)
  if key == "on" then active = val
  elseif key == "detail" then detail_mode = val
  else
    active = settings.get("on")
    detail_mode = settings.get("detail")
  end
  refresh()
end)

commands.register("perf", function(arg)
  local cmd = (arg or ""):lower():match("^%s*(.-)%s*$")
  if cmd == "" or cmd == "toggle" then
    active = not active
  elseif cmd == "on" then
    active = true
  elseif cmd == "off" then
    active = false
  elseif cmd == "summary" then
    detail_mode = "Summary"
    active = true
  elseif cmd == "detailed" then
    detail_mode = "Detailed"
    active = true
  else
    chat.add("Performance: //perf [on|off|summary|detailed]")
    return
  end
  refresh()
end)
