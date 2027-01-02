-- Budget safety & 0.3.1 engine features: chunked item load, coroutine-scoped pacing, UnityRank, MinGain, idle plain.

local pick = require("src.build.pick")
local server = require("src.build.server")
local score = require("src.vg.score")
local vdata = require("src.vg.data")

-- 1. Coroutine-scoped pacer never fires in a different coroutine (e.g. mods.call or timer).
local yielded = false
local co1 = coroutine.create(function()
  local prev = pick.set_pacer(function() yielded = true end)
  local co2 = coroutine.create(function() pick.pace() end)
  assert(coroutine.resume(co2))
  assert(not yielded, "pacer must not fire from another coroutine")
  pick.pace()
  assert(yielded, "pacer fires in its owning coroutine")
  pick.restore_pacer(prev)
end)
assert(coroutine.resume(co1))
-- Outside any coroutine, set_pacer is a no-op so main/filter paths never yield.
local prev_main = pick.set_pacer(function() error("should not register on unyieldable thread") end)
pick.pace()
pick.restore_pacer(prev_main)

-- 2. Chunked items.lua loading via server.prepare_step().
local steps = 0
while not server.ready() do
  steps = steps + 1
  server.prepare_step(0.0001)
  assert(steps < 200, "prepare_step did not finish")
end
assert(steps > 1, "items.lua loaded incrementally across " .. steps .. " steps")
assert(server.item(10250) ~= nil, "server item record decoded after prepare_step")

-- 3. UnityRank bonus is applied (item 10768 has UnityRank player HP+35).
local unity = vdata.UnityRank()
local uid, uval = next(unity)
assert(uid and uval and uval.player, "unity_rank.lua loaded")
local mod_id, mod_v = next(uval.player)
local mod_name = vdata.ModName(mod_id)
local u_piece = { Id = uid, Name = "unity_test", Server = { slots = 0x7fff, jobs = 0xffffffff, level = 1, mods = {} },
  Equippable = true }
local u_set = score.Build(score.Compile({ Stats = { [mod_name] = 1 } }), { u_piece },
  { Job = 1, Sub = 0, Level = 99, Race = 0 }, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16 }, { 0 }, true)
local found_unity = false
for _, p in pairs(u_set) do
  if p.Id == uid then found_unity = true end
end
assert(found_unity, "UnityRank bonus scored for " .. mod_name .. "=" .. mod_v)

-- 4. MinGain drops token swaps in Idle sets.
local token_ring = { Id = 99999, Name = "token", Server = { slots = 0x6000, jobs = 0xffffffff, level = 1, mods = { [2] = 3 } },
  Equippable = true }
local idle_m = score.Compile({ Name = "Idle", Stats = { HP = 0.01 } })
local idle_set = score.Build(idle_m, { token_ring }, { Job = 1, Sub = 0, Level = 99, Race = 0 }, { 14 }, { 0 }, true)
assert(idle_set[14] == nil, "MinGain skips negligible idle swap")
