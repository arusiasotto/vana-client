-- Vanadreams trusts: lineups, 0.4.0 AI orders/gambits, server auto-gear (!trustgear auto on|off),
-- and local nuanced Trust set builder when auto gear is off.

local trusts = require("src.trusts")
local control = require("src.control")
local trust_window = require("src.trust_window")
local lineups = require("src.lineups")
local bridge = require("src.bridge")
local engine = require("src.engine")
local bags = require("src.bags")
local pick = require("src.build.pick")

trusts.window = trust_window.toggle
trusts.bind_builder(bridge)
trusts.install()
control.H.say = function(line)
  local key = line:match("^/say !(%S+%s+%S+)") or line:match("^/say !(%S+)") or line
  trusts.enqueue_front("ctrl:" .. key, line)
  trusts.flush_queue()
end
lineups.install()
trust_window.install()

engine.client = {
  snapshot = trusts.snapshot,
  enqueue = trusts.enqueue,
  set_sent = trusts.set_sent,
  enabled = trusts.builder_active,
  queued = trusts.queued,
  player_sets = bridge.player_sets,
  on_built = function(name, from_cache)
    trusts.trust_built(name, from_cache)
  end,
}

local SHARE = 0.0015
local bag_scan_active = false

local function paced_bags_refresh()
  if bag_scan_active then
    bags.due = true
    return
  end
  bag_scan_active = true
  timer.after(0, function()
    local t0 = clock()
    local prev = pick.pace
    pick.pace = function()
      if clock() - t0 > SHARE then
        sleep_frames(1)
        t0 = clock()
      end
    end
    bags.refresh()
    pick.pace = prev
    bag_scan_active = false
    if bags.due then
      bags.due = false
      paced_bags_refresh()
    end
  end)
end

timer.after(0, function()
  if trusts.builder_active() and not bags.ready() then paced_bags_refresh() end
end)

timer.after(0, function()
  local t0 = clock()
  pick.pace = function()
    if clock() - t0 > SHARE then
      sleep_frames(1)
      t0 = clock()
    end
  end
  while true do
    t0 = clock()
    local more = trusts.builder_active() and engine.step()
    sleep_frames(more and 1 or 10)
  end
end)

local scan_due = 0
timer.every(0.4, function()
  trusts.tick()
  if trusts.builder_active() and (bags.due or (scan_due > 0 and clock() >= scan_due)) then
    scan_due, bags.due = 0, false
    paced_bags_refresh()
  end
end)

timer.every(5.0, function()
  if trusts.builder_active() and #trusts.called() > 0 then
    bags.due = true
    paced_bags_refresh()
  end
end)

events.on("item_change", function()
  if trusts.builder_active() then scan_due = clock() + 0.75 end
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
