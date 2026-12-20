-- Per-job saved builds in storage.character.built_sets (migrated once from built_sets.json if present).
-- A save matches job + the gear you carry (owned_sig).

local pick = require("src.build.pick")

local M = {}

local FILE = "built_sets.json"
-- Empty augment extdata on disk (nil extdata scans as no suffix).
local EMPTY_EXT = "000000000000000000000000"

local function norm_ext_hex(h)
  if not h or h == "" then return EMPTY_EXT end
  if #h > 24 then h = h:sub(1, 24) end
  return h .. string.rep("0", 24 - #h)
end

local function normalize_owned_sig(sig)
  if not sig or sig == "" then return "" end
  local parts = {}
  for piece in sig:gmatch("[^,]+") do
    local slash = piece:find("/", 1, true)
    if slash then
      parts[#parts + 1] = piece:sub(1, slash - 1) .. "/" .. norm_ext_hex(piece:sub(slash + 1))
    else
      parts[#parts + 1] = piece
    end
  end
  return table.concat(parts, ",")
end

function M.sigs_match(a, b)
  return normalize_owned_sig(a) == normalize_owned_sig(b)
end

local migrated = false

local function load_db()
  if storage and storage.character then
    if type(storage.character.built_sets) ~= "table" then
      local jobs = {}
      if not migrated and fs and fs.read then
        migrated = true
        local text = fs.read(FILE)
        if text and text ~= "" then
          local ok, data = pcall(json.decode, text)
          if ok and type(data) == "table" and type(data.jobs) == "table" then
            jobs = data.jobs
          end
        end
      end
      storage.character.built_sets = { jobs = jobs }
      if next(jobs) and storage.save then storage.save() end
    end
    storage.character.built_sets.jobs = storage.character.built_sets.jobs or {}
    return storage.character.built_sets
  end
  local text = fs.read(FILE)
  if not text or text == "" then return { jobs = {} } end
  local ok, data = pcall(json.decode, text)
  if not ok or type(data) ~= "table" then return { jobs = {} } end
  data.jobs = data.jobs or {}
  return data
end

local function save_db(data)
  if storage and storage.save and storage.character then
    storage.character.built_sets = data
    storage.save()
  else
    fs.write(FILE, json.encode(data))
  end
end

function M.saved_sig(job)
  local e = job and load_db().jobs[job]
  return e and e.owned_sig
end

-- Identity for a save: job, bags, and support job (Vanadreams: which extra pieces count).
function M.gear_key(state)
  return table.concat({ state.job or "", state.owned_sig or "", tostring(state.sub or 0) }, "|")
end

function M.export(built)
  local sets = {}
  for name, r in pairs(built or {}) do
    local slots = {}
    for slot, o in pairs(r.slots or {}) do
      local id = o.pick and o.pick.id
      if id then slots[tostring(slot)] = id end
    end
    if next(slots) then
      sets[name] = { slots = slots, score = r.score or 0, engine = r.engine == true }
    end
  end
  return sets
end

function M.import(sets, level)
  local built = {}
  for name, entry in pairs(sets or {}) do
    local r = { slots = {}, score = entry.score or 0, engine = entry.engine, at = level }
    for slot_s, id in pairs(entry.slots or {}) do
      local slot = tonumber(slot_s)
      local rec = pick.item(id)
      if slot and rec then
        r.slots[slot] = {
          pick = { id = id, key = id, rec = rec, s = pick.stats_of(id) },
          how = "cache",
        }
      end
    end
    built[name] = r
  end
  return built
end

function M.read_job(state)
  local job = state.job
  local sig = state.owned_sig
  if not job or not sig or sig == "" then return nil end
  local e = load_db().jobs[job]
  if not e or not e.sets then return nil end
  if not M.sigs_match(e.owned_sig, sig) then return nil end
  return e.sets
end

function M.write_job(state, built)
  local job = state.job
  if not job or not next(built or {}) then return end
  local db = load_db()
  db.jobs[job] = {
    owned_sig = state.owned_sig,
    saved_at = os.time(),
    sets = M.export(built),
  }
  save_db(db)
end

function M.has_job(state)
  return M.read_job(state) ~= nil
end

return M