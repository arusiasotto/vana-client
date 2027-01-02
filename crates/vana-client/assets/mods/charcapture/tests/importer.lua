-- Tests for Character Capture's HTTP importer and GUI window.

local importer = require("src.importer")
local window = require("src.window")

-- 1. route_url swaps the last segment
assert(importer.route_url("https://vanadreams.org/api/public/vanadreams/capture", "import")
  == "https://vanadreams.org/api/public/vanadreams/import")
assert(importer.route_url("https://vanadreams.org/api/public/vanadreams/capture", "import-status")
  == "https://vanadreams.org/api/public/vanadreams/import-status")
assert(importer.route_url("", "import") == "https://vanadreams.org/api/public/vanadreams/import")

-- 2. is_character_name
assert(importer.is_character_name("Tyr") == true)
assert(importer.is_character_name("FifteenLettersX") == true)
assert(importer.is_character_name("Ab") == false)
assert(importer.is_character_name("SixteenLettersXX") == false)
assert(importer.is_character_name("Tyr1") == false)

-- 3. interpret_send / interpret_import / interpret_status
local s_ok = importer.interpret_send(200, '{"ok":true,"reference":"ref-123","queued":2}')
assert(s_ok.ok == true and s_ok.reference == "ref-123")
assert(s_ok.message:find("2 of yours are waiting", 1, true) ~= nil)

local s_429 = importer.interpret_send(429, "")
assert(s_429.ok == false and s_429.message:find("Too many", 1, true) ~= nil)

local i_ok = importer.interpret_import(200, '{"ok":true,"state":"requested","message":"Asked for."}')
assert(i_ok.ok == true and i_ok.state == "requested" and i_ok.message == "Asked for.")

local i_none = importer.interpret_import(404, '{"ok":false,"error":"No capture of Tyr has been sent from your login yet. Send it first."}')
assert(i_none.ok == false and i_none.message:find("Send it first", 1, true) ~= nil)
assert(importer.interpret_import(429, "").ok == false)

local st_done = importer.interpret_status(200, '{"ok":true,"state":"done","message":"Tyr is imported. Log in on it."}')
assert(st_done.ok == true and st_done.state == "done")

local st_refused = importer.interpret_status(200, '{"ok":true,"state":"refused","message":"Tyr was in the game."}')
assert(st_refused.ok == false and st_refused.state == "refused")

local st_none = importer.interpret_status(200, '{"ok":true,"state":"none"}')
assert(st_none.ok == false and st_none.state == "none")

-- 4. parse_summary
local sample_json = json.encode({
  character = { name = "Tyr" },
  captured_on = "2027-01-01",
  captured_at = "12:34:56",
  jobs = { main = 5, main_level = 75 },
  gil = 12345,
  inventory = { ["0"] = { { id = 1 }, { id = 2 } }, ["8"] = { { id = 3 } } },
  spells = { 1, 2, 3, 4 },
  key_items = { 10, 20 },
})
local sum = importer.parse_summary("shared/charcapture/Tyr.json", sample_json)
assert(sum ~= nil)
assert(sum.name == "Tyr")
assert(sum.main_job == 5 and sum.main_level == 75)
assert(sum.items == 3 and sum.gil == 12345)
assert(sum.spells == 4 and sum.key_items == 2)

-- 5. GUI flow with mocked fs / ui / net
fs.list = function() return { "Tyr.json" } end
fs.read = function() return sample_json end
storage = { account = {}, character = {}, save = function() end }

local open = false
local windows = {}
local handlers = {}
local elements = {}
ui.window = function(id, spec)
  windows[id] = spec
  elements[id] = {}
  for _, el in ipairs(spec.elements) do
    if el.id then elements[id][el.id] = el end
  end
end
ui.on = function(id, fn) handlers[id] = fn end
ui.open = function(id) open = true end
ui.close = function(id) open = false end
ui.is_open = function(id) return open end
ui.update = function(id, el_id, fields)
  local el = elements[id][el_id]
  for k, v in pairs(fields) do el[k] = v end
end
ui.get = function(id, el_id) return elements[id][el_id] end

local last_req = nil
net.request = function(spec, cb)
  last_req = spec
  if spec.url:find("/capture$", 1) then
    cb({ status = 200, body = '{"ok":true,"reference":"abc-9","queued":1}' })
  elseif spec.url:find("/import$", 1) then
    cb({ status = 200, body = '{"ok":true,"state":"requested","message":"Asked for."}' })
  end
end

window.open()
assert(open == true)
assert(#elements["charcapture"]["snapshots"].rows == 1)
assert(elements["charcapture"]["snapshots"].rows[1][1] == "Tyr")

-- Import before Send is blocked
handlers["charcapture"]("charcapture", { kind = "edit", id = "login", text = "myuser" })
handlers["charcapture"]("charcapture", { kind = "press", id = "primary", index = 3 })
assert(last_req == nil)
assert(elements["charcapture"]["status"].text:find("Send this snapshot", 1, true) ~= nil)

-- Send succeeds and records receipt, then Import succeeds
handlers["charcapture"]("charcapture", { kind = "press", id = "primary", index = 2 })
assert(last_req ~= nil and last_req.headers["X-Vanadreams-User"] == "myuser")
assert(elements["charcapture"]["status"].text:find("abc-9", 1, true) ~= nil)

handlers["charcapture"]("charcapture", { kind = "press", id = "primary", index = 3 })
assert(last_req.url == "https://vanadreams.org/api/public/vanadreams/import")
assert(elements["charcapture"]["status"].text == "Asked for.")
