-- Vanadreams trusts: lineups, party controls (!trustaggro/!trustengage/!trustlead),
-- ability toggles (!trustuse), and server-side trust gear (!trustgear auto on|off).

local trusts = require("src.trusts")
local control = require("src.control")
local trust_window = require("src.trust_window")
local lineups = require("src.lineups")

trusts.window = trust_window.toggle
trusts.install()
lineups.install()
trust_window.install()

timer.every(0.4, function()
  trusts.tick()
end)

events.on("party_change", function()
  if ui.is_open(trust_window.WIN) then trust_window.redraw() end
end)

timer.every(0.25, function()
  if ui.is_open(trust_window.WIN) then trust_window.poll_tick() end
end)

commands.register("vanatrust", function(...) trusts.command({ ... }) end)
commands.register("vt", function(...) trusts.command({ ... }) end)
commands.register("pull", function(...) control.pull({ ... }) end)
commands.register("defend", function(...) control.defend({ ... }) end)
commands.register("trustorder", function(...) control.order({ ... }) end)
commands.register("trustengage", function(...) control.trustengage({ ... }) end)
commands.register("trustlead", function(...) control.trustlead({ ... }) end)
commands.register("trustcoord", function(...) control.coord({ ... }) end)
commands.register("truststatus", function(...) control.status({ ... }) end)
commands.register("alliance", function(...) control.alliance({ ... }) end)
