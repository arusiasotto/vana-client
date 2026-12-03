-- The trust engine as the window and commands see it: all in this VM. vc-vanagear is asked only for the player's own
-- sets (so a trust never takes a piece they use), and is optional.

local engine = require("src.engine")
local bags = require("src.bags")
local pick = require("src.build.pick")

local M = {}

local function trust(id)
  for _, t in ipairs(engine.called()) do
    if t.id == id then return t end
  end
end

-- vc-vanagear's sets: set name -> slot -> item name. Slot keys come back as text across mods.call; only the names
-- matter here.
function M.player_sets()
  local ok, sets = pcall(mods.call, "vc-vanagear", "player_sets")
  return ok and type(sets) == "table" and sets or {}
end

function M.ready() return bags.ready() end
-- Callable from the chat filter, where the bags cannot be read: the timer scans.
function M.refresh_scan() bags.due = true end
function M.rebuild() engine.rebuild() end
function M.verify_reply(text) return engine.verify_reply(text) end
function M.note_pick() engine.note_pick() end
function M.forget_trust(id) engine.forget_trust(id) end
function M.send_all() engine.send_all() end
function M.send(id, all) engine.send_id(id, all) end
function M.plan_of(id) return engine.plan_of(id) end
function M.plan_count(id)
  local n = #engine.plan_of(id)
  return n > 0 and n or nil
end
function M.final_of(id, key) return engine.final_of_set(id, key) end
function M.uses_of(id)
  local t = trust(id)
  return t and engine.uses_of(t) or {}
end
function M.alternatives(t, set, slot) return engine.alternatives(t, set, slot) end
function M.slot_name(slot) return pick.SLOT_NAMES[slot] end
function M.slot_labels() return { names = pick.SLOT_NAMES } end
function M.want_set(id, key) engine.want_set(id, key) end
function M.progress(id)
  local done, total = engine.progress(id)
  return { done = done, total = total }
end
function M.scan_status() return { index_ready = bags.ready(), bags_scanned = bags.ready() } end

-- Item ids by name, from what we carry (the window's icons).
function M.item_ids(name)
  local out = {}
  for _, o in ipairs(bags.owned()) do
    if o.name == name then out[#out + 1] = o.id end
  end
  return #out > 0 and out or nil
end

return M
