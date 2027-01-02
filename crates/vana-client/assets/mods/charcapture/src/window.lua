-- GUI window for Character Capture: list snapshots, capture, send, request import, check status.

local importer = require("src.importer")

local M = {}

local WIN = "charcapture"
local JOB_NAMES = {
  "WAR", "MNK", "WHM", "BLM", "RDM", "THF", "PLD", "DRK", "BST", "BRD", "RNG",
  "SAM", "NIN", "DRG", "SMN", "BLU", "COR", "PUP", "DNC", "SCH", "GEO", "RUN",
}

local COLOUR_OK = { 120, 220, 140 }
local COLOUR_ERR = { 240, 110, 110 }
local COLOUR_INFO = { 180, 205, 235 }
local COLOUR_WARN = { 240, 200, 110 }

local state = {
  snapshots = {},
  selected = 1,
  busy = false,
  receipt = nil,
  capture_fn = nil,
  status_text = "",
  status_colour = COLOUR_INFO,
}

local function job_label(id, lv)
  local name = JOB_NAMES[id]
  if not name or lv <= 0 then return "-" end
  return name .. tostring(lv)
end

local function format_commas(n)
  local s = tostring(math.floor(tonumber(n) or 0))
  while true do
    local next_s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
    s = next_s
    if k == 0 then break end
  end
  return s
end

function M.get_login()
  local saved = storage and storage.account and storage.account.vanadreams_user
  if type(saved) == "string" and importer.trim(saved) ~= "" then
    return importer.trim(saved)
  end
  local ok, cfg = pcall(settings.get, "vanadreams_user")
  if ok and type(cfg) == "string" and importer.trim(cfg) ~= "" then
    return importer.trim(cfg)
  end
  return ""
end

function M.set_login(login)
  local trimmed = importer.trim(login)
  if storage and storage.account then
    storage.account.vanadreams_user = trimmed
    storage.save()
  end
end

function M.get_url()
  local ok, url = pcall(settings.get, "capture_url")
  if ok and type(url) == "string" and importer.trim(url) ~= "" then
    return importer.trim(url)
  end
  return importer.DEFAULT_URL
end

local function can_import(snap, login, url)
  local r = state.receipt
  if not r or not snap then return false end
  return r.user == login and r.name == snap.name and r.bytes == snap.bytes and r.url == url
end

local function set_status(msg, colour)
  state.status_text = msg or ""
  state.status_colour = colour or COLOUR_INFO
  if ui.is_open(WIN) then
    ui.update(WIN, "status", { text = state.status_text, colour = state.status_colour })
  end
end

local function build_rows()
  local rows = {}
  for _, s in ipairs(state.snapshots) do
    local when = (s.captured_on or "") .. (s.captured_at ~= "" and (" " .. s.captured_at) or "")
    rows[#rows + 1] = {
      s.name or "?",
      job_label(s.main_job, s.main_level),
      when ~= "" and when or "-",
      format_commas(s.items),
    }
  end
  return rows
end

local function update_selection_view()
  if not ui.is_open(WIN) then return end
  local snap = state.snapshots[state.selected]
  local login = M.get_login()
  local url = M.get_url()
  if not snap then
    ui.update(WIN, "detail", { text = "No snapshots found in mod-data/.shared/charcapture/." })
    ui.update(WIN, "hint", { text = "Press Capture Now (or run //capture) in game first." })
    return
  end
  local kb = math.max(1, math.floor((snap.bytes or 0) / 1024))
  ui.update(WIN, "detail", {
    text = ("%s (%s) · %d KB · %s items · %s gil · %d spells · %d KI"):format(
      snap.name,
      job_label(snap.main_job, snap.main_level),
      kb,
      format_commas(snap.items),
      format_commas(snap.gil),
      snap.spells or 0,
      snap.key_items or 0
    ),
  })
  if login == "" then
    ui.update(WIN, "hint", { text = "Enter your VanaDreams login above before sending.", colour = COLOUR_WARN })
  elseif can_import(snap, login, url) then
    ui.update(WIN, "hint", { text = "Ready: Request Import uses the last upload for " .. snap.name .. ".", colour = COLOUR_OK })
  else
    ui.update(WIN, "hint", { text = "Send this snapshot before requesting import.", colour = COLOUR_INFO })
  end
end

function M.refresh(select_name)
  state.snapshots = importer.list_snapshots()
  if #state.snapshots == 0 then
    state.selected = 1
  elseif select_name then
    state.selected = 1
    for i, s in ipairs(state.snapshots) do
      if s.name == select_name then
        state.selected = i
        break
      end
    end
  elseif state.selected > #state.snapshots then
    state.selected = #state.snapshots
  end
  if ui.is_open(WIN) then
    ui.update(WIN, "snapshots", { rows = build_rows(), at = state.selected })
    update_selection_view()
  end
end

local function current_snapshot()
  if ui.is_open(WIN) then
    local list_state = ui.get(WIN, "snapshots")
    if list_state and list_state.at and state.snapshots[list_state.at] then
      state.selected = list_state.at
    end
  end
  return state.snapshots[state.selected]
end

local function do_send()
  if state.busy then return end
  local snap = current_snapshot()
  local login = M.get_login()
  local url = M.get_url()
  if not snap then
    set_status("No snapshot selected.", COLOUR_ERR)
    return
  end
  if login == "" then
    set_status("Enter your VanaDreams login first.", COLOUR_WARN)
    return
  end
  state.busy = true
  state.receipt = nil
  set_status("Sending " .. snap.name .. "...", COLOUR_INFO)
  importer.send(url, snap, login, function(res)
    state.busy = false
    if res.ok then
      state.receipt = { user = login, name = snap.name, bytes = snap.bytes, url = url }
      set_status(res.message, COLOUR_OK)
      update_selection_view()
    else
      set_status(res.message, COLOUR_ERR)
    end
  end)
end

local function do_import()
  if state.busy then return end
  local snap = current_snapshot()
  local login = M.get_login()
  local url = M.get_url()
  if not snap then
    set_status("No snapshot selected.", COLOUR_ERR)
    return
  end
  if login == "" then
    set_status("Enter your VanaDreams login first.", COLOUR_WARN)
    return
  end
  if not can_import(snap, login, url) then
    set_status("Send this snapshot before requesting import.", COLOUR_WARN)
    return
  end
  state.busy = true
  set_status("Requesting import for " .. snap.name .. "...", COLOUR_INFO)
  importer.request_import(url, snap.name, login, function(res)
    state.busy = false
    set_status(res.message, res.ok and COLOUR_OK or COLOUR_ERR)
  end)
end

local function do_status()
  if state.busy then return end
  local snap = current_snapshot()
  local login = M.get_login()
  local url = M.get_url()
  if not snap then
    set_status("No snapshot selected.", COLOUR_ERR)
    return
  end
  if login == "" then
    set_status("Enter your VanaDreams login first.", COLOUR_WARN)
    return
  end
  state.busy = true
  set_status("Checking import status for " .. snap.name .. "...", COLOUR_INFO)
  importer.status(url, snap.name, login, function(res)
    state.busy = false
    local colour = res.ok and COLOUR_OK or COLOUR_ERR
    if not res.ok and res.state and res.state ~= "refused" and res.state ~= "failed" then
      colour = COLOUR_INFO
    end
    set_status(res.message, colour)
  end)
end

local function ensure_window()
  ui.window(WIN, {
    title = "Character Capture",
    width = 440,
    help = "Capture a snapshot in game, then send it to VanaDreams and request import.",
    elements = {
      {
        type = "input",
        id = "login",
        label = "VanaDreams Login",
        text = M.get_login(),
        max = 64,
        tip = "Your VanaDreams account username; snapshots are filed under it.",
      },
      { type = "separator" },
      {
        type = "list",
        id = "snapshots",
        height = 6,
        columns = {
          { title = "Character", width = 115 },
          { title = "Job", width = 65 },
          { title = "Captured", width = 155 },
          { title = "Items", width = 60, align = "right" },
        },
        rows = build_rows(),
        at = state.selected,
        tip = "Snapshots in mod-data/.shared/charcapture/. Enter or click to select.",
      },
      { type = "text", id = "detail", text = "" },
      { type = "text", id = "hint", text = "", dim = true },
      { type = "text", id = "status", text = state.status_text, colour = state.status_colour },
      { type = "separator" },
      { type = "buttons", id = "primary", items = { "Capture Now", "Send", "Request Import" } },
      { type = "buttons", id = "secondary", items = { "Check Status", "Refresh", "Close" } },
    },
  })

  ui.on(WIN, function(_, e)
    if e.kind == "edit" and e.id == "login" then
      M.set_login(e.text)
      update_selection_view()
    elseif e.kind == "change" and e.id == "login" then
      M.set_login(e.text)
      update_selection_view()
    elseif e.kind == "select" and e.id == "snapshots" then
      state.selected = e.index or 1
      update_selection_view()
    elseif e.kind == "press" and e.id == "primary" then
      if e.index == 1 then
        if state.capture_fn then
          local path = state.capture_fn()
          local me = game.player()
          M.refresh(me and me.name or nil)
          if path then
            set_status("Captured snapshot to " .. path, COLOUR_OK)
          else
            set_status("Could not capture yet (not logged in?).", COLOUR_ERR)
          end
        end
      elseif e.index == 2 then
        do_send()
      elseif e.index == 3 then
        do_import()
      end
    elseif e.kind == "press" and e.id == "secondary" then
      if e.index == 1 then
        do_status()
      elseif e.index == 2 then
        M.refresh()
        set_status("Snapshot list refreshed.", COLOUR_INFO)
      elseif e.index == 3 then
        ui.close(WIN)
      end
    end
  end)
end

function M.init(capture_fn)
  state.capture_fn = capture_fn
end

function M.open()
  if ui.is_open(WIN) then
    ui.close(WIN)
    return
  end
  M.refresh()
  ensure_window()
  ui.open(WIN)
  update_selection_view()
end

function M.on_settings_changed(key, value)
  if key == "vanadreams_user" and type(value) == "string" then
    M.set_login(value)
    if ui.is_open(WIN) then
      ui.update(WIN, "login", { text = M.get_login() })
      update_selection_view()
    end
  end
end

return M
