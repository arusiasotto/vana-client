-- Mobile UI: XIV-like visuals on top of the client's data and panels — not a reimplementation of the xiv-ui mod.

local party = require("modules.party")
local where = require("modules.where")
local targets = require("modules.targets")
local bags = require("modules.bags")
local notify = require("modules.notify")
local dock = require("modules.dock")
local RemaScan = require("modules.bags.rema_scan")

local function sync()
  local on = settings.get("on")
  if on and settings.get("mod_party") then party.enable() else party.disable() end
  if on and settings.get("mod_where") then where.enable() else where.disable() end
  if on and settings.get("mod_targets") then targets.enable() else targets.disable() end
  if on and settings.get("mod_bags") then bags.enable() else bags.disable() end
  if on and settings.get("mod_notify") then notify.enable() else notify.disable() end
  if on and settings.get("mod_dock") then dock.enable() else dock.disable() end
end

sync()
events.on("settings_changed", sync)

commands.register("mui-rema-scan", function()
  RemaScan.run(true)
end)