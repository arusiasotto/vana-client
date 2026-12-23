-- Dynamis GPS stagger rules: beastmen by job, their pets never, the Nightmare families by group and hour (with the
-- hour of the next change), the Dreamlands' notorious monsters by anything, unknown monsters nothing.

local stagger = require("src.stagger")
local DATA = require("src.data")

local bastok = stagger.index(DATA[186])
local any_job = {}
for name, job in pairs(DATA[186].jobs) do any_job[job] = any_job[job] or name end
assert(any_job.blm and stagger.of(186, any_job.blm, 3, bastok) == stagger.MAGIC)
assert(any_job.pld and stagger.of(186, any_job.pld, 3, bastok) == stagger.WS)
assert(any_job.thf and stagger.of(186, any_job.thf, 3, bastok) == stagger.JA)
assert(stagger.of(186, "Nobody Here", 3, bastok) == nil)

-- Names as the game shows them, apostrophes and all.
local sandy = stagger.index(DATA[185])
assert(stagger.of(185, "Battlechoir Gitchfotch", 3, sandy) == stagger.MAGIC)
assert(stagger.of(185, "Djokvukk's Wyvern", 3, sandy) == nil, "a pet staggered")

local valkurm = stagger.index(DATA[39])
local k, change = stagger.of(39, "Nightmare Crab", 3, valkurm)
assert(k == stagger.WS and change == 8)
k, change = stagger.of(39, "Nightmare Crab", 9, valkurm)
assert(k == stagger.MAGIC and change == 16)
k, change = stagger.of(39, "Nightmare Crab", 23, valkurm)
assert(k == stagger.JA and change == 0)
assert(stagger.of(39, "Nightmare Raven", 3, valkurm) == stagger.JA)
assert(stagger.of(39, "Nightmare Bunny", 3, valkurm) == stagger.MAGIC)
assert(stagger.of(39, "Nightmare Bunny", 12, valkurm) == stagger.JA)
assert(stagger.of(39, "Nightmare Bunny", 20, valkurm) == stagger.WS)
assert(stagger.of(39, DATA[39].nms[1].name, 3, valkurm) == stagger.ANY)
assert(stagger.of(39, "Nightmare Taurus", 3, valkurm) == nil)

-- Every zone's data is well formed: five extensions where there are any, each with a key item and spots.
for z, info in pairs(DATA) do
  for _, te in ipairs(info.extensions) do
    assert(te.key_item >= 1545 and te.key_item <= 1549 and #te.spots > 0, "zone " .. z)
  end
  assert(#info.extensions == 0 or #info.extensions == 5, "zone " .. z .. " has " .. #info.extensions)
end
