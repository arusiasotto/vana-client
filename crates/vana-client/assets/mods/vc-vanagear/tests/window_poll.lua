-- //vg poll: redraw only when warmup or build status changes; slower interval while rebuilding.

local run = require("src.build.run")
local window = require("src.build.window")

run.state.job = "WHM"
run.state.ready, run.state.cands_ready = true, true
run.state.queue, run.state.build_track = {}, nil
run.state.plan_refresh = nil
assert(not window.needs_poll(), "stable window needs no poll")

run.state.ready = false
assert(window.needs_poll(), "index warmup polls")
local a = window.poll_stamp()
run.state.next_id = 5000
local b = window.poll_stamp()
assert(a ~= b, "index progress changes stamp")

run.state.ready, run.state.cands_ready = true, false
run.state.cands_slot = 2
local c = window.poll_stamp()
run.state.cands_slot = 3
assert(c ~= window.poll_stamp(), "slot matching progress changes stamp")

run.state.cands_ready = true
run.state.build_track = { active = true, done = {}, total = 5 }
run.state.current_build = "Idle"
assert(window.poll_interval() >= 0.9, "rebuild uses a slower poll interval")
local d = window.poll_stamp()
run.state.build_track.done.Idle = true
assert(d ~= window.poll_stamp(), "finished set changes stamp")

window.reset_poll()