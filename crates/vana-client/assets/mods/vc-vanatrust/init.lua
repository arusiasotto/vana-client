-- Vanadreams trust gear (!trustgear): scores the sets here, in this mod's own VM (vc-vanagear's sets, when it runs,
-- are kept out of the trusts' pool).

local trusts = require("src.trusts")
local trust_window = require("src.trust_window")
local bridge = require("src.bridge")
local engine = require("src.engine")
local bags = require("src.bags")
local pick = require("src.build.pick")

trusts.window = trust_window.toggle
trusts.install()
trust_window.install()
trusts.bind_slots(pick.SLOT_NAMES)

engine.client = {
  snapshot = trusts.snapshot,
  enqueue = trusts.enqueue,
  set_sent = trusts.set_sent,
  enabled = trusts.enabled,
  queued = trusts.queued,
  player_sets = bridge.player_sets,
}

-- The worker: score.Build paces itself by sleeping, which only a coroutine can do.
local SHARE = 0.0015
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
    bags.refresh()
  end
end)
timer.every(5.0, function()
  if trusts.enabled() and #trusts.called() > 0 then bags.refresh() end
end)
events.on("item_change", function() scan_due = clock() + 0.75 end)
timer.every(0.5, function()
  if ui.is_open(trust_window.WIN) then trust_window.redraw() end
end)

commands.register("vanatrust", function(...) trusts.command({ ... }) end)
commands.register("vt", function(...) trusts.command({ ... }) end)
