-- Performance frame: measures FPS/frame times from `frame` events and renders an edge window.

local cfg = { on = true, detail = "Summary" }
local H, T, CMD = {}, nil, nil
local win_spec, is_open = nil, false
local msgs = {}

settings = {
  get = function(k) return cfg[k] end,
}
events = { on = function(n, f) H[n] = f end }
timer = { every = function(_, f) T = f end }
commands = { register = function(_, f) CMD = f end }
chat = { add = function(s) msgs[#msgs + 1] = s end }
ui = {
  window = function(_, s) win_spec = s end,
  open = function() is_open = true end,
  close = function() is_open = false end,
}
game = { entities = function() return { [1] = {}, [2] = {}, [3] = {} } end }
client = { window = function() return { w = 1920, h = 1080, focused = true } end }
mods = { list = function() return { { id = "performance" }, { id = "clock" } } end }

load(TEST.source("init.lua"), "@init.lua")()

-- Feed 121 frames over ~2 seconds (~60 fps) so the 2 s window completes.
for _ = 1, 121 do
  H.frame(1 / 60)
end
T()
assert(is_open and win_spec.edge and win_spec.resize, "opens as resizable edge window")
assert(win_spec.heading:find("60.0 fps"), win_spec.heading)
assert(#win_spec.elements == 2, "summary mode has 2 lines")

CMD("detailed")
assert(is_open)
assert(#win_spec.elements == 6, "detailed mode adds separator, entities, window, and lua lines")

CMD("off")
assert(not is_open, "closes when turned off")

CMD("badarg")
assert(#msgs == 1 and msgs[1]:find("summary|detailed"), "prints usage on unknown subcommand")
