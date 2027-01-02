-- Builds scored sets from plan.For (weapons/ammo excluded unless hand-picked).

local vplan = require("src.vg.plan")
local vdata = require("src.vg.data")
local score = require("src.vg.score")
local pieces_of = require("src.vg.pieces")
local pick = require("src.build.pick")
local core = require("src.core")

local M = {}

M.H = {
  zone = function()
    local ok, info = pcall(function() return game.info() end)
    return ok and info and info.zone or 0
  end,
  job_points = function(job_id)
    local ok, t = pcall(function() return game.job_points() end)
    local j = ok and t and t[job_id]
    return j and j.spent or 0
  end,
}

-- The plan for the player right now: list of { Name, Mode, Slots, ... }, cached until the signature changes.
local cache = { sig = nil, list = nil, by = nil }

local function equipment()
  local worn = core.worn()
  local out = {}
  for slot, name in pairs({ [0] = "Main", [1] = "Sub", [2] = "Range", [3] = "Ammo" }) do
    local w = worn[slot]
    if w and w.id then out[name] = { Id = w.id } end
  end
  return out
end

local function who_of(ctx)
  local p = ctx.player or {}
  return {
    Job = ctx.job_id, JobName = ctx.job, Level = ctx.level,
    Sub = ctx.sub_id or 0, SubName = (ctx.sub_id and ctx.sub_id > 0 and (res.job(ctx.sub_id) or "")) or "",
    SubLevel = p.sub_level or 0, Race = ctx.race or 0,
    JobPoints = M.H.job_points(ctx.job_id), Zone = M.H.zone(),
  }
end

local function signature(ctx)
  local eq = equipment()
  local locks = {}
  for slot in pairs(ctx.locked or {}) do locks[#locks + 1] = slot end
  table.sort(locks)
  return table.concat({
    ctx.job or "", ctx.job_id or 0, ctx.level or 0, ctx.sub_id or 0, (ctx.player and ctx.player.sub_level) or 0,
    eq.Main and eq.Main.Id or 0, eq.Sub and eq.Sub.Id or 0, eq.Range and eq.Range.Id or 0,
    table.concat(locks, ","),
  }, "|")
end

-- When this matches the last plan.For, the set list from engine.names has not changed.
function M.plan_key(ctx)
  return signature(ctx)
end

-- The sets plan.For builds for you right now, and a lookup by name.
function M.plan(ctx)
  local sig = signature(ctx)
  if cache.sig == sig and cache.list then return cache.list, cache.by end
  local locked = {}
  for slot in pairs(ctx.locked or {}) do locked[slot + 1] = true end   -- plan.For uses 1..16
  local list = vplan.For(who_of(ctx), equipment(), { Locked = locked })
  local by = {}
  for _, o in ipairs(list) do by[o.Name] = o end
  cache = { sig = sig, list = list, by = by }
  return list, by
end

local build_cache = { sig = nil, pieces = nil, wearable = nil, same = nil }

local function build_sig(ctx)
  return table.concat({
    ctx.job or "", ctx.job_id or 0, ctx.level or 0, ctx.sub_id or 0,
    (ctx.player and ctx.player.sub_level) or 0, ctx.race or 0, ctx.cap or 0,
    tostring(ctx.owned),
  }, "|")
end

local function ensure_build_cache(ctx)
  local s = build_sig(ctx)
  if build_cache.sig == s and build_cache.pieces then return build_cache end
  local pieces = {}
  for _, o in ipairs(ctx.owned) do
    pick.pace()
    local piece = pieces_of.of(o)
    if piece then pieces[#pieces + 1] = piece end
  end
  build_cache = { sig = s, pieces = pieces, wearable = {}, same = {} }
  return build_cache
end

local rated = {}
function M.forget()
  cache = { sig = nil, list = nil, by = nil }
  build_cache = { sig = nil, pieces = nil, wearable = nil, same = nil }
  rated = {}
end

-- The names of the sets to build, in plan.For's order.
function M.names(ctx)
  local list = M.plan(ctx)
  local out = {}
  for _, o in ipairs(list) do out[#out + 1] = o.Name end
  return out
end

function M.has(name, ctx)
  local _, by = M.plan(ctx)
  return by[name] ~= nil
end

-- Builds one set. Returns the builder's result shape: {slots, score, engine, mode}, or nil when plan.For has no set
-- by that name (or the set is empty-by-design).
function M.build(name, ctx)
  local _, by = M.plan(ctx)
  local entry = by[name]
  if not entry or not entry.Mode or entry.Empty then return nil end
  if not entry.Mode.Stats or next(entry.Mode.Stats) == nil then
    -- A scored set needs weights; an empty Stats table means nothing to dress for.
    if not entry.Mode.Pet then return { slots = {}, score = 0, engine = true, mode = entry.Mode } end
  end
  local bc = ensure_build_cache(ctx)
  local same_key = entry.SameAs
  if same_key and entry.Spell and vdata.Enfeeble(entry.Spell) then same_key = nil end
  local cached = same_key and bc.same[same_key]
  local set, total
  if cached then
    set, total = cached.set, cached.total
  else
    local compiled = score.Compile(entry.Mode)
    set, _, total = score.Build(compiled, bc.pieces, who_of(ctx), entry.Slots, { 0 }, true, bc.wearable)
    if same_key then bc.same[same_key] = { set = set, total = total } end
  end
  local out = { slots = {}, score = total, engine = true, mode = entry.Mode }
  for slot = 0, 15 do
    local piece = set[slot + 1]
    if piece then
      local o = piece.Owned
      out.slots[slot] = { how = "engine", pick = { id = piece.Id, key = piece.Key, rec = pick.item(piece.Id),
        s = pick.stats_of(piece.Id, o and o.augments), owned = o } }
    else
      out.slots[slot] = {}
    end
  end
  return out
end

-- What one piece is worth in a slot of a set (0 to 15) by the engine's weights.
function M.rate(name, ctx, o, slot)
  local key = table.concat({ name, signature(ctx) }, "|")
  local compiled = rated[key]
  if compiled == nil then
    local _, by = M.plan(ctx)
    local entry = by[name]
    compiled = entry and entry.Mode and score.Compile(entry.Mode) or false
    if compiled then compiled.Who = who_of(ctx) end
    rated = { [key] = compiled }
  end
  if not compiled then return nil end
  local piece = pieces_of.of(o)
  if not piece then return 0 end
  local rate = 0
  for k, v in pairs(score.Vector(piece, slot + 1, compiled, { 0 })) do rate = rate + (compiled.w[k] or 0) * v end
  return rate
end

local TP_WHEN = {
  Interim = "while casting — safety gear (spell interruption, damage taken)",
  Precast = "as a spell starts — fast cast and casting gear",
  Tp_Default = "while fighting — your melee TP set (pick Main/Sub in the grid)",
  Tp_Hybrid = "melee with a little damage taken",
  Tp_Acc = "melee when you need more accuracy",
  Ws_Default = "any weaponskill when no named WS set exists",
  Tp_Proc = "not auto-worn: optional proc pieces you assign by hand",
  Ws_Proc = "not auto-worn: optional proc pieces you assign by hand",
}

-- A catalogue-shaped def for the window (label / when), from a plan entry.
-- no_plan: read only the cached plan (for packet hooks and UI draws that must not trigger vplan.For synchronously).
function M.def(name, ctx, no_plan)
  local by = cache.by
  if not by or (not no_plan and cache.sig ~= signature(ctx)) then
    if no_plan then return nil end
    _, by = M.plan(ctx)
  end
  local entry = by[name]
  if not entry then return nil end
  local when = TP_WHEN[name]
    or entry.Ability and ("ability: " .. entry.Ability)
    or entry.Weaponskill and ("weapon skill: " .. entry.Weaponskill)
    or entry.Spell and ("spell: " .. entry.Spell)
    or entry.Empty and "yours to fill"
    or "Vanagear's " .. name
  return { label = name, when = when, weights = {}, engine = true }
end

return M
