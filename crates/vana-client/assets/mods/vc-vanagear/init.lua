-- LuAshitacast profile per job if present; otherwise the set builder wears sets around outgoing actions.

local core = require("src.core")
local lac = require("src.lac")
local builder = require("src.build.run")
local builder_window = require("src.build.window")
local pick = require("src.build.pick")
local server = require("src.build.server")

builder_window.install()

-- Our sets as names (set name -> slot -> item name: what was built, then what we picked by hand).
-- Runs synchronously inside mods.call (short FILTER_CAP, cannot yield), so never call pick.pace() here.
local player_sets_cache, player_sets_key

mods.provide("player_sets", function()
  local st = builder.state
  local key = (st.owned_sig or "") .. "|" .. (st.job or "") .. "|" .. tostring(st.level or 0)
  for name in pairs(st.built or {}) do key = key .. "|" .. name end
  if key == player_sets_key and player_sets_cache then return player_sets_cache end
  local out = {}
  for name, r in pairs(st.built or {}) do
    local set = {}
    for slot, o in pairs(r.slots) do
      local rec = o.pick and pick.item(o.pick.id)
      if rec then set[slot] = rec.name end
    end
    out[name] = set
  end
  local job = st.job
  local saved = job and builder.H.storage().builder and builder.H.storage().builder.jobs[job] or {}
  for name, picks in pairs(saved) do
    out[name] = out[name] or {}
    for slot, slot_name in pairs(pick.SLOT_NAMES) do
      local h = picks[slot_name]
      if h and h.name then out[name][slot] = h.name end
    end
  end
  player_sets_key, player_sets_cache = key, out
  return out
end)

timer.after(0, function() builder.worker() end)

local function file_loaded()
  return lac.loaded()
end

local job_now

local function load_for_job()
  lac.unload()
  if not settings.get("on") then return end
  local f = lac.find()
  if f then lac.load(f) end
end

local function main_job()
  local p = game.player()
  return p and p.main_job
end

local started = false
local function start()
  started = true
  job_now = main_job()
  load_for_job()
end

local function on_out(p)
  if p.injected then return end
  local act = core.parse_action(p)
  if not act then return end
  core.note_action(act)
  if lac.loaded() then return lac.action(act) end
  return builder.action(act)
end
packets.on_out(0x01A, on_out)
packets.on_out(0x037, on_out)

events.on("action", function(a)
  lac.on_action(a)
  if not file_loaded() then builder.on_action(a) end
end)
events.on("job_change", function(main)
  if main ~= job_now and main ~= 0 then
    started, job_now = true, main
    load_for_job()
  end
end)
events.on("zone_change", function()
  if not file_loaded() then builder.on_zone_change() end
end)
events.on("logout", function() builder.flush_cache() end)
events.on("unload", function() builder.flush_cache() end)
events.on("settings_changed", start)
events.on("frame", function()
  core.decode_augments()
  if not started and main_job() and main_job() ~= 0 then start() end
end)

local bags_scanned = false
local function maybe_scan_bags()
  if not started or bags_scanned or not settings.get("on") or not server.ready() then return end
  bags_scanned = true
  player_sets_key, player_sets_cache = nil, nil
  builder.refresh_bags()
end

timer.every(0.4, function()
  builder.refresh_light()
  if started and not bags_scanned and settings.get("on") and server.ready() then
    timer.after(0, maybe_scan_bags)
  end
  core.retry()
  lac.tick()
  if not file_loaded() then
    builder.tick()
  end
end)
timer.every(0.25, function()
  if ui.is_open(builder_window.WIN) then builder_window.poll_tick() end
end)
events.on("settings_changed", function(key)
  if key == "grid_scale" then builder_window.redraw() end
  if key == "on" or key == "builder" then
    bags_scanned = false
    player_sets_key, player_sets_cache = nil, nil
  end
end)

mods.provide("gear_names", function()
  if lac.loaded() then return { file = lac.file, names = lac.gear_names() } end
  return nil
end)

commands.register("lac", function(...) lac.command({ ... }) end)
local vg = require("src.vg")
local vg_ctx = {
  window = function() builder_window.toggle() end,
  reload = function() start() end,
  file = function() return lac.file end,
}
commands.register("vg", function(...) vg.command({ ... }, vg_ctx) end)
commands.register("gs", function(...) vg.gs({ ... }, vg_ctx) end)