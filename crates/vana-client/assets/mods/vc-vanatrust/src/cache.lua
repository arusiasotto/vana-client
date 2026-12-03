-- Built trust sets in trust_sets.json, by trust name: a save is used while its signature (the server's answer for the
-- trust, the gear we carry, what our sets and our picks hold) is the same, so a reload scores nothing again.

local M = {}

M.FILE = "trust_sets.json"
M.H = {
  read = function(name) return fs.read(name) end,
  write = function(name, text) fs.write(name, text) end,
}

local db

local function load()
  if db then return db end
  local ok, data = pcall(function() return json.decode(M.H.read(M.FILE) or "") end)
  db = ok and type(data) == "table" and type(data.trusts) == "table" and data or { trusts = {} }
  return db
end

-- { final = {key -> {slot 0..15 -> name}}, ids = {key -> "..."} } when the save matches sig and has every key.
function M.get(name, sig, keys)
  local e = load().trusts[name]
  if not e or e.sig ~= sig then return nil end
  local final = {}
  for _, key in ipairs(keys) do
    local names, ids = e.final and e.final[key], e.ids and e.ids[key]
    if type(names) ~= "table" or type(ids) ~= "string" then return nil end
    -- saved as a list of 16 ("" for an empty slot): JSON keeps no sparse or zero-based keys
    local f = {}
    for slot = 0, 15 do
      local n = names[slot + 1]
      if type(n) == "string" and n ~= "" then f[slot] = n end
    end
    final[key] = f
  end
  return { final = final, ids = e.ids }
end

function M.put(name, sig, final, ids)
  local out = {}
  for key, f in pairs(final) do
    local list = {}
    for slot = 0, 15 do list[slot + 1] = f[slot] or "" end
    out[key] = list
  end
  load().trusts[name] = { sig = sig, final = out, ids = ids }
  pcall(M.H.write, M.FILE, json.encode(db))
end

-- Reads the file again on next use.
function M.unload() db = nil end

function M.forget_all()
  db = { trusts = {} }
  pcall(M.H.write, M.FILE, json.encode(db))
end

return M
