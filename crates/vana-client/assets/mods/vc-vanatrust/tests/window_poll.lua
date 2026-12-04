-- //vt poll: redraw when build or queue state changes, not every tick.

local window = require("src.trust_window")

assert(not window.needs_poll(), "idle window needs no poll")
assert(window.poll_interval() <= 0.6, "default poll interval")
assert(window.poll_stamp() == nil, "idle stamp is nil")