-- Vanadreams trust gear (!trustgear): scores the sets here, in this mod's own VM (vc-vanagear's sets, when it runs,
-- are kept out of the trusts' pool).

local trusts = require("src.trusts")
local control = require("src.control")
local trust_window = require("src.trust_window")
local lineups = require("src.lineups")
local bridge = require("src.bridge")
local engine = require("src.engine")
local bags = require("src.bags")
local pick = require("src.build.pick")

trusts.window = trust_window.toggle
trusts.install()
lineups.install()
trust_window.install()
trusts.bind_slots(pick.SLOT_NAMES)

engine.client = {
  snapshot = trusts.snapshot,
  enqueue = trusts.enqueue,
  set_sent = trusts.set_sent,
  enabled = trusts.enabled,
  queued = trusts.queued,
  player_sets = bridge.player_sets,
  on_built = function(name, from_cache)
    trusts.trust_built(name, from_cache)
  end,
}

-- The worker: score.Build paces itself by sleeping, which only a coroutine can do.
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
  if not bags.ready() then paced_bags_refresh() end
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
    local more = trusts.enabled() and engine.step()
    sleep_frames(more and 1 or 10)
  end
end)

local scan_due = 0
timer.every(0.4, function()
  trusts.tick()
  if bags.due or (scan_due > 0 and clock() >= scan_due) then
    scan_due, bags.due = 0, false
    paced_bags_refresh()
  end
end)
timer.every(5.0, function()
  if trusts.enabled() and #trusts.called() > 0 then
    bags.due = true
    paced_bags_refresh()
  end
end)
events.on("item_change", function() scan_due = clock() + 0.75 end)
events.on("party_change", function()
  if ui.is_open(trust_window.WIN) then trust_window.redraw() end
end)
events.on("settings_changed", function(key)
  if key == "grid_scale" and ui.is_open(trust_window.WIN) then trust_window.redraw() end
end)
-- Gear tab: send queue, set builds, lineup Call. Lineups tab: only while calling trusts (not every 0.5s).
timer.every(0.25, function()
  if ui.is_open(trust_window.WIN) then trust_window.poll_tick() end
end)

commands.register("vanatrust", function(...) trusts.command({ ... }) end)
commands.register("vt", function(...) trusts.command({ ... }) end)
commands.register("pull", function(...) control.pull({ ... }) end)
commands.register("defend", function(...) control.defend({ ... }) end)
commands.register("trustengage", function(...) control.trustengage({ ... }) end)
commands.register("trustlead", function(...) control.trustlead({ ... }) end)
commands.register("alliance", function(...) control.alliance({ ... }) end)
