-- What staggers a Dynamis monster. Beastmen and Kindred go by their main job; the Nightmare monsters of the Dreamlands
-- zones by their family's group and the Vana'diel hour; the Dreamlands' notorious monsters by anything.

local M = {}

M.JA, M.WS, M.MAGIC, M.ANY = "ja", "ws", "magic", "any"

local BY_JOB = {
  rng = M.JA, nin = M.JA, bst = M.JA, mnk = M.JA, thf = M.JA,
  blm = M.MAGIC, whm = M.MAGIC, rdm = M.MAGIC, smn = M.MAGIC, brd = M.MAGIC,
  pld = M.WS, drk = M.WS, sam = M.WS, war = M.WS, drg = M.WS,
}

-- The Nightmare families by group, and each group's type for 0:00~8:00, 8:00~16:00 and 16:00~0:00.
local GROUPS = {
  shells = { M.WS, M.MAGIC, M.JA },
  bynes = { M.JA, M.WS, M.MAGIC },
  bronze = { M.MAGIC, M.JA, M.WS },
}
local FAMILY = {}
for g, names in pairs({
  shells = { "crab", "dhalmel", "scorpion", "diremite", "raptor", "tiger", "goobbue", "manticore", "treant", "leech",
    "worm" },
  bynes = { "crawler", "raven", "uragnite", "gaylas", "kraken", "roc", "fly", "flytrap", "funguar", "bugard", "hornet" },
  bronze = { "bunny", "eft", "mandragora", "snoll", "stirge", "weapon", "hippogryph", "sabotender", "sheep", "cluster",
    "makara" },
}) do
  for _, n in ipairs(names) do FAMILY[n] = g end
end

local DREAMLANDS = { [39] = true, [40] = true, [41] = true, [42] = true }

--- A name as the data keys it: letters, digits and single spaces, lower case (no apostrophes).
function M.key(name)
  local k = (name or ""):lower():gsub("[^%w ]", ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
  return k
end

--- The stagger type for a monster named `name` in `zone` at Vana'diel `hour` (nil when no rule is known), and for a
--- Nightmare monster the hour its type next changes.
--- `info`: the zone's data ({jobs, nms}), its keys already passed through M.key (M.index).
function M.of(zone, name, hour, info)
  if not info or not name then return nil end
  -- A beastman's pet ("Djokvukk's Wyvern") goes by no job.
  if name:find("'s ") then return nil end
  local k = M.key(name)
  if DREAMLANDS[zone] then
    local fam = k:match("^nightmare (%a+)")
    local g = fam and FAMILY[fam]
    if g then
      local part = math.floor((hour or 0) / 8) % 3 + 1
      return GROUPS[g][part], part * 8 % 24
    end
    if info.nm_names[k] then return M.ANY end
    return nil
  end
  local job = info.job_of[k]
  return job and BY_JOB[job] or nil
end

--- Adds name keys to a zone's data (job_of, nm_names), once.
function M.index(info)
  if not info or info.job_of then return info end
  info.job_of, info.nm_names = {}, {}
  for n, j in pairs(info.jobs or {}) do info.job_of[M.key(n)] = j end
  for _, nm in ipairs(info.nms or {}) do info.nm_names[M.key(nm.name)] = true end
  return info
end

M.LABEL = { ja = "Job Ability", ws = "Weapon Skill", magic = "Magic", any = "Any Action" }

return M
