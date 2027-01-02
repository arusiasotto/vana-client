-- Snapshot listing, summary parsing, and HTTP upload/import for VanaDreams
-- (ported from vanadreams-launcher Services/CaptureUpload.cs).

local M = {}

M.DEFAULT_URL = "https://vanadreams.org/api/public/vanadreams/capture"
M.MAX_BYTES = 2 * 1024 * 1024
M.SNAPSHOT_DIR = "shared/charcapture"

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.trim(s)
  return trim(s)
end

function M.url_encode(s)
  return (tostring(s or ""):gsub("([^A-Za-z0-9%-_%.~])", function(c)
    return string.format("%%%02X", c:byte())
  end))
end

function M.is_character_name(name)
  if type(name) ~= "string" then return false end
  if #name < 3 or #name > 15 then return false end
  return name:match("^[A-Za-z]+$") ~= nil
end

function M.route_url(base_url, route)
  local url = trim(base_url)
  if url == "" then url = M.DEFAULT_URL end
  local prefix = url:match("^(.*)/[^/]*$")
  if prefix and prefix ~= "" then
    return prefix .. "/" .. route
  end
  return url .. "/" .. route
end

function M.parse_summary(path, text)
  if type(text) ~= "string" or text == "" then return nil end
  local ok, d = pcall(json.decode, text)
  if not ok or type(d) ~= "table" then return nil end
  local ch = type(d.character) == "table" and d.character or {}
  local jobs = type(d.jobs) == "table" and d.jobs or {}
  local inv = type(d.inventory) == "table" and d.inventory or {}
  local items = 0
  for _, list in pairs(inv) do
    if type(list) == "table" then items = items + #list end
  end
  local fallback = path:match("([^/\\]+)%.json$") or path
  return {
    path = path,
    name = (type(ch.name) == "string" and ch.name ~= "") and ch.name or fallback,
    captured_on = type(d.captured_on) == "string" and d.captured_on or "",
    captured_at = type(d.captured_at) == "string" and d.captured_at or "",
    main_job = tonumber(jobs.main) or 0,
    main_level = tonumber(jobs.main_level) or 0,
    items = items,
    gil = tonumber(d.gil) or 0,
    spells = type(d.spells) == "table" and #d.spells or 0,
    key_items = type(d.key_items) == "table" and #d.key_items or 0,
    bytes = #text,
    body = text,
  }
end

function M.list_snapshots()
  local ok, entries = pcall(fs.list, M.SNAPSHOT_DIR)
  if not ok or type(entries) ~= "table" then return {} end
  local out = {}
  for _, entry in ipairs(entries) do
    if entry:sub(-5):lower() == ".json" then
      local path = M.SNAPSHOT_DIR .. "/" .. entry
      local rok, text = pcall(fs.read, path)
      if rok and type(text) == "string" then
        local summary = M.parse_summary(path, text)
        if summary then out[#out + 1] = summary end
      end
    end
  end
  table.sort(out, function(a, b)
    local ka = (a.captured_on or "") .. " " .. (a.captured_at or "")
    local kb = (b.captured_on or "") .. " " .. (b.captured_at or "")
    if ka ~= kb then return ka > kb end
    return (a.name or "") < (b.name or "")
  end)
  return out
end

local function decode_obj(text)
  if type(text) ~= "string" or text == "" then return nil end
  local ok, d = pcall(json.decode, text)
  if ok and type(d) == "table" then return d end
  return nil
end

function M.interpret_send(status, body)
  local d = decode_obj(body)
  if status >= 200 and status < 300 and d and d.ok then
    local ref = type(d.reference) == "string" and d.reference or ""
    local queued = tonumber(d.queued) or 0
    local msg = "Queued for import, reference " .. (ref ~= "" and ref or "?") .. "."
    if queued > 1 then
      msg = msg .. " " .. tostring(queued) .. " of yours are waiting."
    end
    return { ok = true, reference = ref, message = msg }
  end
  if status == 404 then
    return { ok = false, message = "The site has no capture route yet. Keep the file; it can be sent later." }
  end
  if status == 429 then
    return { ok = false, message = "Too many sends this hour. Try again later." }
  end
  local reason = d and (d.error or d.message)
  return {
    ok = false,
    message = (type(reason) == "string" and reason ~= "") and reason or ("The site refused it (" .. tostring(status) .. ")."),
  }
end

function M.interpret_import(status, body)
  local d = decode_obj(body)
  if status >= 200 and status < 300 and d and d.ok then
    local state = type(d.state) == "string" and d.state or "requested"
    local msg = (type(d.message) == "string" and d.message ~= "")
      and d.message
      or "Asked for. Imports run once a day at 12:00 noon Mountain Time."
    return { ok = true, state = state, message = msg }
  end
  if status == 429 then
    return { ok = false, message = "Too many tries this hour. Try again later." }
  end
  local reason = d and (d.error or d.message)
  if status == 404 and (type(reason) ~= "string" or reason == "") then
    return { ok = false, message = "The site has no import route yet." }
  end
  return {
    ok = false,
    message = (type(reason) == "string" and reason ~= "") and reason or ("The site refused it (" .. tostring(status) .. ")."),
  }
end

function M.interpret_status(status, body)
  local d = decode_obj(body)
  if status >= 200 and status < 300 and d and d.ok then
    local state = (type(d.state) == "string" and d.state ~= "") and d.state or "none"
    local msg = type(d.message) == "string" and d.message or ""
    if msg == "" then
      msg = state == "none" and "No import has been tried yet." or state
    end
    return { ok = state == "done", state = state, message = msg }
  end
  local reason = d and (d.error or d.message)
  return {
    ok = false,
    message = (type(reason) == "string" and reason ~= "") and reason or ("The site could not say (" .. tostring(status) .. ")."),
  }
end

function M.send(base_url, snap, username, cb)
  local user = trim(username)
  if user == "" then
    cb({ ok = false, message = "Enter your VanaDreams login first; the snapshot is filed under it." })
    return
  end
  if not snap or type(snap.body) ~= "string" then
    cb({ ok = false, message = "No snapshot selected." })
    return
  end
  if #snap.body > M.MAX_BYTES then
    cb({ ok = false, message = "That snapshot is over 2 MB, which the site refuses." })
    return
  end
  local url = trim(base_url)
  if url == "" then url = M.DEFAULT_URL end
  net.request({
    url = url,
    method = "POST",
    headers = {
      ["X-Vanadreams-User"] = user,
      ["Content-Type"] = "application/json",
    },
    body = snap.body,
  }, function(res)
    if res.error then
      cb({ ok = false, message = "Couldn't reach vanadreams.org: " .. tostring(res.error) })
      return
    end
    cb(M.interpret_send(res.status or 0, res.body or ""))
  end)
end

function M.request_import(base_url, name, username, cb)
  local user = trim(username)
  if user == "" then
    cb({ ok = false, message = "Enter your VanaDreams login first." })
    return
  end
  if not M.is_character_name(name) then
    cb({ ok = false, message = "That is not a character name." })
    return
  end
  net.request({
    url = M.route_url(base_url, "import"),
    method = "POST",
    headers = {
      ["X-Vanadreams-User"] = user,
      ["Content-Type"] = "application/json",
    },
    body = json.encode({ name = name }),
  }, function(res)
    if res.error then
      cb({ ok = false, message = "Couldn't reach the site: " .. tostring(res.error) })
      return
    end
    cb(M.interpret_import(res.status or 0, res.body or ""))
  end)
end

function M.status(base_url, name, username, cb)
  local user = trim(username)
  if user == "" then
    cb({ ok = false, message = "Enter your VanaDreams login first." })
    return
  end
  if not M.is_character_name(name) then
    cb({ ok = false, message = "That is not a character name." })
    return
  end
  local url = M.route_url(base_url, "import-status")
    .. "?login=" .. M.url_encode(user:lower())
    .. "&name=" .. M.url_encode(name)
  net.request({
    url = url,
    method = "GET",
  }, function(res)
    if res.error then
      cb({ ok = false, message = "Couldn't reach the site: " .. tostring(res.error) })
      return
    end
    cb(M.interpret_status(res.status or 0, res.body or ""))
  end)
end

return M
