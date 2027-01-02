-- //vt poll: redraw when lineup call, queue, or pending trust info changes, not every tick.

local window = require("src.trust_window")

assert(not window.needs_poll(), "idle window needs no poll")
assert(window.poll_interval() <= 0.6, "default poll interval")
assert(window.poll_stamp() == nil, "idle stamp is nil")

-- Smoke test drawing all 3 tabs (Lineups, Trusts with cached set + grid, Gambits).
storage = { character = { trustgear = { sent = { Ayame = { tachigekko = "21960 18801 0 21345 0 0 0 0 0 0 0 0 0 0 0 0" } } } } }
settings = { get = function(k) return k == "on" end }
game = {
  player = function() return { id = 670, name = "Arusiasotto" } end,
  zone = function() return 130 end,
  party = function() return { { party = 0, slot = 2, index = 2, id = 0x01000200, name = "Ayame", main_job = 12, main_level = 99, sub_job = 1 } } end,
  spells = function() return {} end,
  key_items = function() return {} end,
  items = function(bag) return bag == 0 and { { id = 21960 }, { id = 26961 } } or {} end,
}
res = {
  job = function(id) return id == 12 and "SAM" or "WAR" end,
  item = function(id)
    if id == 21960 then return { id = id, name = "Ashijiro no Tachi", description = "Test", slots = 1, jobs = 1 << 12, level = 99 } end
    if id == 26961 then return { id = id, name = "Makora Meikogai", description = "Body", slots = 1 << 5, jobs = 1 << 12, level = 99 } end
    return nil
  end,
}
commands = { run = function() end }
filters = { chat = function() end }
chat = { add = function() end }
local last_win
local handler
local last_menu, last_menu_cb
local is_open = false
ui = {
  is_open = function() return is_open end,
  open = function() is_open = true end,
  close = function() is_open = false end,
  window = function(_, w) last_win = w end,
  on = function(_, cb) handler = cb end,
  get = function() return nil end,
  menu = function(items, cb) last_menu, last_menu_cb = items, cb end,
}
window.install()
window.toggle()
assert(is_open and last_win and #last_win.elements > 10, "toggle opens and draws window")
window.toggle()
assert(not is_open, "second toggle closes window")
window.toggle()
handler(nil, { kind = "set", id = "tabs", index = 2 })
window.draw()
local has_grid
for _, el in ipairs(last_win.elements) do
  if el.id == "t_body" and el.type == "canvas" then has_grid = (#el.draw > 16) end
end
assert(has_grid, "Trusts tab drew equip_grid canvas")
-- Click body slot (row 3, col 1 -> x=10, y=85) to open candidate menu and pick Makora Meikogai.
handler(nil, { kind = "click", id = "t_body", button = "left", x = 10, y = 85 })
assert(last_menu and last_menu[2] and last_menu[2]:find("Makora Meikogai", 1, true), "slot click lists candidates")
last_menu_cb(2)
handler(nil, { kind = "press", id = "t_gear", index = 3 })
handler(nil, { kind = "set", id = "tabs", index = 3 })
window.draw()
