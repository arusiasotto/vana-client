-- FFXII-style gambit lists (list1 protocol, !trustlist).
-- Server keeps the list and decides everything (contracts/trustlist.json).

local M = {}

local WHO = {
  { 1, "Ally", "Any ally" },
  { 14, "Ally, lowest HP", "The ally with the lowest HP" },
  { 11, "3+ allies", "3 or more allies at once" },
  { 3, "You", "You" },
  { 8, "Ally with hate", "The ally with hate" },
  { 4, "Tank", "The tank" },
  { 5, "Melee ally", "Melee allies" },
  { 6, "Ranged ally", "Ranged allies" },
  { 7, "Caster ally", "Caster allies" },
  { 10, "KO'd ally", "A KO'd player" },
  { 0, "Self", "This Trust" },
  { 2, "Foe", "The enemy" },
}
local GROUPS = { { "Ally", 1 }, { "Self", 0 }, { "Foe", 2 } }

local AILMENTS = {
  { 3, "Poison" }, { 4, "Paralyze" }, { 5, "Blind" }, { 6, "Silence" }, { 7, "Petrify" },
  { 8, "Disease" }, { 31, "Plague" }, { 9, "Curse" }, { 13, "Slow" }, { 2, "Sleep" },
  { 11, "Bind" }, { 12, "Gravity" }, { 15, "Doom" }, { 16, "Amnesia" }, { 21, "Addle" },
  { 194, "Elegy" }, { 134, "Dia" }, { 135, "Bio" }, { 147, "Attack Down" }, { 149, "Defense Down" },
  { 156, "Flash" }, { 10, "Stun" },
}
local BUFFS = {
  { 33, "Haste" }, { 40, "Protect" }, { 41, "Shell" },
  { 42, "Regen" }, { 43, "Refresh" }, { 37, "Stoneskin" }, { 116, "Phalanx" }, { 36, "Blink" },
  { 66, "Utsusemi shadows" }, { 39, "Aquaveil" }, { 113, "Reraise" }, { 214, "March" }, { 198, "Minuet" },
  { 199, "Madrigal" }, { 196, "Ballad" }, { 56, "Berserk" }, { 57, "Defender" }, { 68, "Warcry" },
  { 62, "Sentinel" }, { 353, "Hasso" }, { 354, "Seigan" }, { 67, "Third Eye" }, { 419, "Composure" },
}
local ELEMENTS = {
  { 1, "fire" }, { 2, "ice" }, { 3, "wind" }, { 4, "earth" },
  { 5, "lightning" }, { 6, "water" }, { 7, "light" }, { 8, "dark" },
}
local JOBS = {
  { 1, "Warrior" }, { 2, "Monk" }, { 3, "White Mage" }, { 4, "Black Mage" }, { 5, "Red Mage" },
  { 6, "Thief" }, { 7, "Paladin" }, { 8, "Dark Knight" }, { 9, "Beastmaster" }, { 10, "Bard" },
  { 11, "Ranger" }, { 12, "Samurai" }, { 13, "Ninja" }, { 14, "Dragoon" }, { 15, "Summoner" },
  { 16, "Blue Mage" }, { 17, "Corsair" }, { 18, "Puppetmaster" }, { 19, "Dancer" },
  { 20, "Scholar" }, { 21, "Geomancer" }, { 22, "Rune Fencer" },
}
local FAMILIES = {
  { 18, "undead" }, { 1, "an amorph" }, { 2, "an aquan" }, { 3, "an arcana" }, { 5, "a beast" },
  { 6, "a beastman" }, { 7, "a bird" }, { 8, "a demon" }, { 9, "a dragon" }, { 10, "an elemental" },
  { 13, "a lizard" }, { 16, "a plantoid" }, { 19, "vermin" },
}

local WHEN = {
  { 0, "Any" },
  { 1, "HP < %s%%", "percent" }, { 2, "HP >= %s%%", "percent" }, { 28, "Missing %s HP", "hp" },
  { 3, "MP < %s%%", "percent" }, { 4, "MP >= %s%%", "percent" },
  { 5, "TP < %s", "tp" }, { 6, "TP >= %s", "tp" },
  { 9, "Status = %s", "effect" }, { 10, "No %s", "effect" }, { 11, "Has an effect to be %s", "flag" },
  { 12, "This Trust has hate" }, { 13, "This Trust has no hate" },
  { 20, "Casting a spell" }, { 18, "Readying a move" }, { 17, "Readying a weapon skill" },
  { 49, "Weak to %s", "element" }, { 59, "Resists %s", "element" }, { 60, "Absorbs or annuls %s", "element" },
  { 27, "Is %s", "family" },
  { 56, "Has %s HP or more", "hundreds" }, { 57, "Has less than %s HP", "hundreds" },
  { 8, "Level %s or higher", "level" }, { 7, "Below level %s", "level" }, { 58, "%s+ levels above this Trust", "level" },
  { 61, "High %s", "stat" }, { 62, "Low %s", "stat" },
  { 40, "Takes %s less weapon damage", "resist" },
  { 14, "Skillchain can be closed" }, { 15, "No skillchain open" }, { 16, "Magic burst open" },
  { 50, "%s+ enemies on us", "count" },
  { 51, "This Trust HP < %s%%", "percent" }, { 52, "This Trust MP < %s%%", "percent" },
  { 53, "This Trust MP >= %s%%", "percent" }, { 45, "This Trust TP >= %s", "tp" },
  { 54, "Is %s", "trust" }, { 55, "Is a %s", "job" },
  { 41, "Party has a %s", "job" }, { 42, "Party has no %s", "job" },
  { 25, "Party has a tank" }, { 26, "Party has no tank" },
  { 43, "This Trust is behind it" }, { 44, "Facing this Trust" },
  { 39, "Once every %s seconds", "seconds" }, { 22, "%s%% of the time", "percent" },
}

local RANGE = {
  percent = { 1, 100, 5 }, tp = { 100, 3000, 100 }, hp = { 1, 9999, 100 },
  count = { 1, 30, 1 }, seconds = { 1, 3600, 5 }, level = { 1, 200, 5 },
  hundreds = { 1, 16000, 10 },
}
local EFFECTS = {}
for _, part in ipairs({ AILMENTS, BUFFS }) do
  for _, e in ipairs(part) do EFFECTS[#EFFECTS + 1] = e end
end
local CHOICES = {
  effect = EFFECTS,
  element = ELEMENTS,
  job = JOBS,
  family = FAMILIES,
  flag = { { 1, "dispelled" }, { 2, "erased" } },
  stat = { { 1, "attack" }, { 2, "defense" }, { 3, "evasion" }, { 4, "magic defense" }, { 5, "accuracy" } },
  resist = { { 1250, "12.5%" }, { 2500, "25%" }, { 5000, "50%" }, { 7500, "75%" } },
}

local KINDS = {
  cure = "Healing", nuke = "Nukes", enfeebling = "Enfeebling", enhancing = "Enhancing",
  dark = "Dark magic", divine = "Divine magic", song = "Songs", ninjutsu = "Ninjutsu",
  bluemagic = "Blue magic", geomancy = "Geomancy", summoning = "Summoning",
  magic = "Other magic", ability = "Abilities", weaponskill = "Weapon skills",
}
local KIND_ORDER = {
  "cure", "enhancing", "enfeebling", "nuke", "dark", "divine",
  "song", "ninjutsu", "bluemagic", "geomancy", "summoning", "magic",
  "ability", "weaponskill",
}

local SHOW = {
  { "common", "Most used" },
  { "hp", "HP", { { 1, { 90, 75, 60, 50, 33, 25, 10 } }, { 2, { 90, 75, 50, 25 } }, { 28, { 500, 1000, 2000 } } } },
  { "mp", "MP and TP", { { 3, { 75, 50, 25, 10 } }, { 4, { 75, 50, 25 } }, { 6, { 1000, 2000, 3000 } }, { 5, { 1000, 2000, 3000 } } } },
  { "ailments", "Ailments", { { 9, AILMENTS }, { 11, { 2 }, never = 2 }, { 10, AILMENTS, only = 2 } } },
  { "buffs", "Buffs", { { 10, BUFFS }, { 9, BUFFS }, { 11, { 1 } } } },
  { "weak", "Strengths and weaknesses", { { 49 }, { 59 }, { 60 }, { 62 }, { 61 }, { 40 } }, only = 2 },
  { "kind", "What it is", {
    { 27 }, { 58, { 1, 3, 5, 10 } }, { 8, { 50, 75, 99, 110, 119 } },
    { 7, { 50, 75, 99 } }, { 56, { 50, 100, 500, 1000 } }, { 57, { 50, 100, 500 } },
  }, only = 2 },
  { "person", "Job or name", { { 54 }, { 55 } }, only = 1 },
  { "fight", "During the fight", {
    { 20, never = 0 }, { 18, never = 0 }, { 17, never = 0 }, { 16 }, { 14 }, { 15 },
    { 50, { 2, 3, 4, 5 } }, { 43 }, { 44 }, { 39, { 30, 60, 180, 300 } }, { 22, { 75, 50, 25 } },
  } },
  { "self", "This Trust", {
    { 12 }, { 13 }, { 51, { 75, 50, 25 } }, { 52, { 50, 25 } }, { 53, { 75, 50, 25 } }, { 45, { 1000, 2000, 3000 } },
  }, never = 0 },
  { "party", "The party", { { 25 }, { 26 }, { 41 }, { 42 } } },
}

local COMMON = {
  [1] = { { 0, 0 }, { 1, 75 }, { 1, 50 }, { 1, 33 }, { 1, 25 }, { 9, 3 }, { 9, 4 }, { 9, 6 }, { 9, 9 }, { 10, 33 }, { 10, 40 }, { 10, 41 } },
  [0] = { { 0, 0 }, { 1, 50 }, { 1, 25 }, { 3, 50 }, { 3, 25 }, { 6, 1000 }, { 13, 0 }, { 12, 0 }, { 50, 3 } },
  [2] = { { 0, 0 }, { 20, 0 }, { 18, 0 }, { 16, 0 }, { 14, 0 }, { 2, 50 }, { 1, 50 }, { 1, 25 }, { 49, 1 }, { 49, 2 }, { 49, 5 }, { 27, 18 } },
}

local PLANS = {
  { "normal", "Normal behavior" },
  { "plan healer", "Healer" },
  { "plan tank", "Tank" },
  { "plan fighter", "Fighter" },
  { "plan nuker", "Nuker" },
  { "plan burst", "Magic burst" },
  { "clear", "Empty list" },
}
local SETS = { "Normal", "Boss", "Farming", "Set 4", "Set 5", "Set 6", "Set 7", "Set 8" }
local ALLY, KO = 0, 3

M.WHEN, M.SHOW, M.COMMON, M.PLANS, M.SETS = WHEN, SHOW, COMMON, PLANS, SETS

local function find_opt(options, value)
  for _, o in ipairs(options) do if o[1] == value then return o end end
end

local function pretty(name)
  return (name:gsub("_", " "):gsub("^%l", string.upper):gsub(" i+v?$", string.upper):gsub(" vi*$", string.upper))
end
M.pretty = pretty

local function group_of(who)
  return (who == 0 or who == 2) and who or 1
end

local function when_words(condition, who, roster)
  local when = find_opt(WHEN, condition[1])
  if not when then return "Special condition" end
  if not when[3] then
    if who == 0 and when[1] == 12 then return "Has hate" end
    if who == 0 and when[1] == 13 then return "No hate" end
    return when[2]
  end
  local value = tostring(condition[2])
  if CHOICES[when[3]] then
    local choice = find_opt(CHOICES[when[3]], condition[2])
    value = choice and choice[2] or ("#" .. value)
  elseif when[3] == "hundreds" then
    value = tostring(condition[2] * 100)
  elseif when[3] == "trust" then
    value = "another Trust"
    for _, t in pairs(roster or {}) do
      if t.spell == condition[2] then value = t.name break end
    end
  end
  return (when[2]:gsub("%%s", (value:gsub("%%", "%%%%"))):gsub("%%%%", "%%"))
end
M.when_words = when_words

local function target_words(rule, roster, short)
  if rule.who == 10 then return "KO'd ally" end
  local who, parts = find_opt(WHO, rule.who), {}
  for i, condition in ipairs(rule.when) do
    parts[i] = when_words(condition, rule.who, roster)
  end
  return (who and who[2] or "Someone") .. ": " .. (short and parts[1] or table.concat(parts, " and "))
end
M.target_words = target_words

local function fits(side, who)
  if side == KO or who == 10 then return side == KO and who == 10 end
  return not (side == ALLY and who == 2)
end
M.fits = fits

-- Rules shadowed by an earlier cure rule that already covers every case.
local function hidden(rules)
  local out = {}
  local allies = { [14] = true, [3] = true, [8] = true, [4] = true, [5] = true, [6] = true, [7] = true, [0] = true }
  for j, rule in ipairs(rules) do
    for i = 1, (rule.on and not rule.builtin and j - 1) or 0 do
      local above = rules[i]
      if above.on and not above.builtin and above.usable and #above.when == 1 and above.kind == "cure" and rule.kind == "cure"
        and above.name:find("cur", 1, true) and rule.name:find("cur", 1, true)
        and not (above.name .. rule.name):find("cursna", 1, true)
        and (above.who == rule.who or (above.who == 1 and allies[rule.who]))
      then
        local top = above.when[1]
        local covered = top[1] == 0
        for _, condition in ipairs(rule.when) do
          covered = covered or (top[1] == 1 and condition[1] == 1 and top[2] >= condition[2])
        end
        if covered then out[j] = i break end
      end
    end
  end
  return out
end
M.hidden = hidden

local function copy_rule(rule)
  local out = {}
  for k, v in pairs(rule) do out[k] = v end
  if rule.when then
    out.when = {}
    for i, c in ipairs(rule.when) do out.when[i] = { c[1], c[2] } end
  end
  return out
end

local function rule_args(rule)
  local r, sel, act = rule.action:match("(%d+)%.(%d+)%.(%d+)")
  local words = { rule.on and 1 or 0, rule.who, r, sel, act }
  for _, c in ipairs(rule.when) do
    words[#words + 1] = c[1]
    words[#words + 1] = c[2]
  end
  return table.concat(words, " ")
end

function M.new(send, now_fn)
  local now = now_fn or function() return clock and clock() or os.clock() end
  local obj = {}
  local lists, sequence = {}, 0
  local pick = { row = nil, cond_idx = 1 }
  local draft = nil

  local function state(id)
    lists[id] = lists[id] or { todo = {}, undo = {} }
    return lists[id]
  end

  local function ask(id, s, request)
    sequence = sequence + 1
    s.waiting = { nonce = tostring(sequence), expires = now() + 20, rules = {}, actions = {}, kind = request }
    send(string.format("!trustlist %d %d %d %s", id, s.spell, sequence, request))
  end

  local function send_next(id, s)
    if not s.waiting and #s.todo > 0 then ask(id, s, table.remove(s.todo, 1)) end
  end

  local function stop(s)
    s.waiting, s.loading, s.todo, s.undo = nil, false, {}, {}
    draft = nil
  end

  local function refused(s, request, reason)
    stop(s)
    if request == "get" or request == "actions" then s.error = reason
    else s.notice, s.rules = reason, nil end
  end

  local function change(id, s, request, apply, back)
    if s.loading or s.error then return end
    if back then
      s.undo[#s.undo + 1] = back
      if #s.undo > 50 then table.remove(s.undo, 1) end
    end
    s.notice = nil
    if apply then apply(s) else s.loading, draft = true, nil end
    s.todo[#s.todo + 1] = request
    send_next(id, s)
  end

  local function edit(id, s, request, apply, back_req, back_apply)
    local back = s.changed and { back_req, back_apply } or { "normal" }
    change(id, s, request, function() apply(s); s.changed = true end, back)
  end

  local function put(id, s, row, rule)
    local before = s.rules[row]
    edit(id, s, string.format("put %d %s", row, rule_args(rule)),
      function(st) st.rules[row] = rule end,
      string.format("put %d %s", row, rule_args(before)),
      function(st) st.rules[row] = before end)
  end

  local function insert(id, s, row, rule)
    edit(id, s, string.format("add %d %s", row, rule_args(rule)),
      function(st) table.insert(st.rules, row, rule) end,
      "del " .. row,
      function(st) table.remove(st.rules, row) end)
  end

  local function remove_rule(id, s, row)
    local before = s.rules[row]
    edit(id, s, "del " .. row,
      function(st) table.remove(st.rules, row) end,
      string.format("add %d %s", row, rule_args(before)),
      function(st) table.insert(st.rules, row, before) end)
  end

  local function move_rule(id, s, from, to)
    local function apply(a, b) return function(st) table.insert(st.rules, b, table.remove(st.rules, a)) end end
    edit(id, s, string.format("move %d %d", from, to), apply(from, to),
      string.format("move %d %d", to, from), apply(to, from))
  end

  local function switch_rule(id, s, row)
    local on = not s.rules[row].on
    local function apply(val) return function(st) st.rules[row].on = val end end
    edit(id, s, string.format("on %d %d", row, on and 1 or 0), apply(on),
      string.format("on %d %d", row, on and 0 or 1), apply(not on))
  end

  local function power(id, s)
    local off = not s.off
    local function apply(val) return function(st) st.off = val end end
    change(id, s, "power " .. (off and 0 or 1), apply(off), { "power " .. (off and 1 or 0), apply(not off) })
  end

  local function replace(id, s, request)
    if s.changed then s.undo = {} end
    pick.row = nil
    change(id, s, request, nil, not s.changed and { "normal" } or nil)
  end

  local function do_undo(id, s)
    local back = table.remove(s.undo)
    if not back then return end
    change(id, s, back[1], back[2])
  end

  function obj.reset()
    lists, draft, pick = {}, nil, { row = nil, cond_idx = 1 }
  end

  function obj.forget(id)
    lists[id] = nil
    if draft and draft.id == id then draft = nil end
  end

  function obj.refresh(id)
    local s = lists[id]
    if s and not s.waiting then
      stop(s)
      s.error, s.notice, s.rules, s.actions = nil, nil, nil, nil
    end
  end

  function obj.tick()
    for _, s in pairs(lists) do
      if s.waiting and now() >= s.waiting.expires then
        stop(s)
        s.error = "The server did not answer, so the last change may not be saved."
      end
    end
  end

  function obj.state_of(id) return lists[id] end

  local function answer(nonce, id)
    local s = lists[tonumber(id)]
    if s and s.waiting and s.waiting.nonce == nonce then return s.waiting, s end
  end

  function obj.read(text)
    if not text:find("[VT L", 1, true) then return false end
    local nonce, id, _, set, off, changed = text:match("%[VT L%] (%d+)|(%d+)|(%d+)|(%d+)|([01])|([01])|%d+")
    if nonce then
      local w = answer(nonce, id)
      if w then w.set, w.off, w.changed = tonumber(set), off == "1", changed == "1" end
      return true
    end
    local rn, rid, _, row, on, who, r, sel, act, usable, when, name =
      text:match("%[VT Lr%] (%d+)|(%d+)|(%d+)|(%d+)|([01])|(%d+)|(%d+)%.(%d+)%.(%d+)|([01])|([%d%.;]*)|([^\r\n|]*)")
    if rn then
      local w = answer(rn, rid)
      if w then
        local rule = {
          on = on == "1", who = tonumber(who),
          action = r .. "." .. sel .. "." .. act,
          usable = usable == "1", name = name, when = {},
        }
        for c, a in when:gmatch("(%d+)%.(%d+)") do
          rule.when[#rule.when + 1] = { tonumber(c), tonumber(a) }
        end
        w.rules[tonumber(row)] = rule
      end
      return true
    end
    local bn, bid, _, brow, bon, busable, words = text:match("%[VT Lb%] (%d+)|(%d+)|(%d+)|(%d+)|([01])|([01])|([^\r\n]*)")
    if bn then
      local w = answer(bn, bid)
      if w then w.rules[tonumber(brow)] = { builtin = words, on = bon == "1", usable = busable == "1" } end
      return true
    end
    local an, aid, _, side, kind, entries = text:match("%[VT La%] (%d+)|(%d+)|(%d+)|(%d)|(%w+)|([^\r\n]*)")
    if an then
      local w = answer(an, aid)
      if w then
        for key, action in entries:gmatch("([%d%.]+)=([^,]+)") do
          w.actions[#w.actions + 1] = { key = key, name = action, side = tonumber(side), kind = kind }
        end
      end
      return true
    end
    local en, eid = text:match("%[VT L end%] (%d+)|(%d+)|")
    if en then
      local w, s = answer(en, eid)
      if w then
        if w.kind == "actions" then
          s.actions, s.by_key = w.actions, {}
          for _, action in ipairs(w.actions) do s.by_key[action.key] = action end
        elseif #s.todo == 0 then
          s.rules, s.set, s.off, s.changed, s.loading = w.rules, w.set, w.off, w.changed, false
        end
        s.waiting = nil
        send_next(tonumber(eid), s)
      end
      return true
    end
    local fn, fid, reason = text:match("%[VT L error%] (%d+)|(%d+)|%d+|([^\r\n]*)")
    if fn then
      local w, s = answer(fn, fid)
      if w then refused(s, w.kind, reason) end
    end
    return true
  end

  function obj.ensure_loaded(id, spell)
    local s = state(id)
    s.spell = spell
    if not s.waiting and not s.error and #s.todo == 0 then
      if not s.actions then ask(id, s, "actions")
      elseif not s.rules then ask(id, s, "get") end
    end
    return s
  end

  local function allowed(entry, group)
    return (entry.only == nil or entry.only == group) and entry.never ~= group
  end

  local function choices_for(show_entry, who, roster)
    local group, out = group_of(who), {}
    if show_entry[1] == "common" then
      for _, c in ipairs(COMMON[group]) do out[#out + 1] = c end
      return out
    end
    for _, item in ipairs(show_entry[3]) do
      if allowed(item, group) then
        local w = find_opt(WHEN, item[1])
        local kind = w and w[3]
        if item[2] then
          for _, v in ipairs(item[2]) do
            out[#out + 1] = { item[1], type(v) == "table" and v[1] or v }
          end
        elseif kind and CHOICES[kind] then
          for _, v in ipairs(CHOICES[kind]) do out[#out + 1] = { item[1], v[1] } end
        elseif kind == "trust" then
          for _, t in pairs(roster or {}) do
            if t.spell then out[#out + 1] = { item[1], t.spell } end
          end
        else
          out[#out + 1] = { item[1], 0 }
        end
      end
    end
    return out
  end

  -- Menu helpers for target & action picking via ui.menu / ui.prompt.
  local function commit_rule(id, s, row, rule, is_new, redraw)
    if is_new then
      draft = nil
      insert(id, s, row, rule)
      pick.row = row
    else
      put(id, s, row, rule)
    end
    redraw()
  end

  local function open_action_menu(id, s, row, rule, is_new, redraw)
    local by_kind = {}
    for _, a in ipairs(s.actions or {}) do
      if fits(a.side, rule.who) then
        by_kind[a.kind] = by_kind[a.kind] or {}
        table.insert(by_kind[a.kind], a)
      end
    end
    local kinds = {}
    for _, k in ipairs(KIND_ORDER) do
      if by_kind[k] then kinds[#kinds + 1] = k end
    end
    if #kinds == 0 then
      s.notice = "No actions fit that target."
      redraw()
      return
    end
    local klabels = {}
    for _, k in ipairs(kinds) do klabels[#klabels + 1] = KINDS[k] or k end
    ui.menu(klabels, function(ki)
      if not ki then redraw(); return end
      local acts = by_kind[kinds[ki]]
      local alabels = {}
      for _, a in ipairs(acts) do alabels[#alabels + 1] = pretty(a.name) end
      ui.menu(alabels, function(ai)
        if not ai then redraw(); return end
        local chosen = acts[ai]
        local updated = copy_rule(rule)
        updated.action = chosen.key
        updated.name = chosen.name
        updated.usable = true
        updated.kind = chosen.kind
        commit_rule(id, s, row, updated, is_new, redraw)
      end)
    end)
  end

  local function open_condition_menu(id, s, row, rule, cond_idx, is_new, roster, redraw)
    local group = group_of(rule.who)
    local shows = {}
    for _, sh in ipairs(SHOW) do
      if allowed(sh, group) then shows[#shows + 1] = sh end
    end
    local slabels = {}
    for _, sh in ipairs(shows) do slabels[#slabels + 1] = sh[2] end
    ui.menu(slabels, function(si)
      if not si then redraw(); return end
      local list = choices_for(shows[si], rule.who, roster)
      local clabels = {}
      for _, c in ipairs(list) do clabels[#clabels + 1] = when_words(c, rule.who, roster) end
      ui.menu(clabels, function(ci)
        if not ci then redraw(); return end
        local cond = list[ci]
        local updated = copy_rule(rule)
        updated.when[cond_idx] = { cond[1], cond[2] }
        if is_new and not updated.action then
          draft = { id = id, row = row, rule = updated }
          open_action_menu(id, s, row, updated, true, redraw)
        else
          commit_rule(id, s, row, updated, is_new, redraw)
        end
      end)
    end)
  end

  local function open_who_menu(id, s, row, rule, is_new, roster, redraw)
    local glabels = {}
    for _, g in ipairs(GROUPS) do glabels[#glabels + 1] = g[1] end
    ui.menu(glabels, function(gi)
      if not gi then redraw(); return end
      local gval = GROUPS[gi][2]
      local whos = {}
      for _, w in ipairs(WHO) do
        if group_of(w[1]) == gval then whos[#whos + 1] = w end
      end
      local wlabels = {}
      for _, w in ipairs(whos) do wlabels[#wlabels + 1] = w[3] end
      ui.menu(wlabels, function(wi)
        if not wi then redraw(); return end
        local chosen_who = whos[wi][1]
        local updated = copy_rule(rule)
        updated.who = chosen_who
        if chosen_who == 10 then
          updated.when = { { 0, 0 } }
          if is_new then
            draft = { id = id, row = row, rule = updated }
            open_action_menu(id, s, row, updated, true, redraw)
          else
            commit_rule(id, s, row, updated, false, redraw)
          end
        else
          if #updated.when == 0 then updated.when = { { 0, 0 } } end
          open_condition_menu(id, s, row, updated, 1, is_new, roster, redraw)
        end
      end)
    end)
  end

  function obj.append_elements(els, id, roster, page_num)
    local function pg(el) el.page = page_num; return el end
    local t = roster[id]
    if not t then
      els[#els + 1] = pg({ type = "text", id = "gl_none", text = "Select a summoned Trust first.", dim = true })
      return
    end
    local s = obj.ensure_loaded(id, t.spell)
    if s.error then
      els[#els + 1] = pg({ type = "text", id = "gl_err", text = s.error, colour = { 230, 120, 90, 255 } })
      els[#els + 1] = pg({ type = "buttons", id = "gl_retry", items = { "Try again" } })
      return
    end
    if s.notice then
      els[#els + 1] = pg({ type = "text", id = "gl_notice", text = s.notice, colour = { 240, 170, 60, 255 } })
    end
    if not s.rules or not s.actions or s.loading then
      els[#els + 1] = pg({ type = "text", id = "gl_wait", text = "Asking the server for " .. t.name .. "'s gambits...", dim = true })
      return
    end

    local set_label = SETS[s.set or 1] or ("Set " .. tostring(s.set or 1))
    els[#els + 1] = pg({
      type = "buttons", id = "gl_top",
      items = {
        "Set: " .. set_label,
        s.off and "Gambits: Off" or "Gambits: On",
        "Start from...",
        "Undo" .. (#s.undo > 0 and (" (" .. #s.undo .. ")") or ""),
        "Refresh",
      },
      marked = (not s.off) and 2 or nil,
    })

    for _, rule in ipairs(s.rules) do
      if rule.action and s.by_key and s.by_key[rule.action] then
        rule.kind = s.by_key[rule.action].kind
      end
    end
    local shadowed = hidden(s.rules)
    local rows = {}
    for i, rule in ipairs(s.rules) do
      local num = shadowed[i] and (i .. "!") or tostring(i)
      local on_txt = rule.on and "On" or "Off"
      local tgt_txt = rule.builtin and "Trust rule" or target_words(rule, roster)
      local act_txt = rule.builtin or pretty(rule.name or "")
      local colour = nil
      if shadowed[i] then colour = { 240, 170, 60, 255 }
      elseif not rule.on or not rule.usable then colour = { 140, 140, 140, 255 } end
      rows[#rows + 1] = { num, on_txt, tgt_txt, act_txt, colour = colour }
    end
    rows[#rows + 1] = { "+", "", "Add a target...", "", colour = { 150, 210, 150, 255 } }

    local sel = pick.row
    if sel and sel > #rows then sel = nil; pick.row = nil end
    els[#els + 1] = pg({
      type = "list", id = "gl_list", height = 10, at = sel,
      columns = {
        { title = "#", width = 36 },
        { title = "On", width = 36 },
        { title = "Target", width = 230 },
        { title = "Action", width = 180 },
      },
      rows = rows,
    })

    if sel and sel <= #s.rules then
      local rule = s.rules[sel]
      local items = { rule.on and "Switch Off" or "Switch On", "Move Up", "Move Down" }
      if not rule.builtin then
        items[#items + 1] = "Edit Target"
        if #rule.when < 4 and rule.who ~= 10 then items[#items + 1] = "Add Condition" end
        items[#items + 1] = "Edit Action"
        items[#items + 1] = "Remove"
      end
      els[#els + 1] = pg({ type = "buttons", id = "gl_row_ops", items = items })
      if shadowed[sel] then
        els[#els + 1] = pg({
          type = "text", id = "gl_shadow",
          text = string.format("Rule %d covers every case of rule %d, so this rule will rarely run.", shadowed[sel], sel),
          colour = { 240, 170, 60, 255 },
        })
      end
    end
  end

  function obj.handle_event(ev, id, roster, redraw)
    local t = roster[id]
    if not t then return false end
    local s = state(id)
    s.spell = t.spell

    if ev.id == "gl_retry" then
      obj.refresh(id)
      redraw()
      return true
    end
    if ev.id == "gl_top" and ev.kind == "press" then
      if ev.index == 1 then
        ui.menu(SETS, function(idx)
          if idx and idx ~= s.set then
            pick.row = nil
            replace(id, s, "set " .. idx)
            redraw()
          end
        end)
      elseif ev.index == 2 then
        power(id, s)
        redraw()
      elseif ev.index == 3 then
        local labels = {}
        for _, p in ipairs(PLANS) do labels[#labels + 1] = p[2] end
        ui.menu(labels, function(idx)
          if not idx then return end
          local plan = PLANS[idx]
          if s.changed then
            ui.prompt("Replace your custom gambit list with '" .. plan[2] .. "'? This cannot be undone.", { "Replace", "Cancel" }, function(ans)
              if ans == 1 then replace(id, s, plan[1]); redraw() end
            end)
          else
            replace(id, s, plan[1])
            redraw()
          end
        end)
      elseif ev.index == 4 then
        do_undo(id, s)
        redraw()
      elseif ev.index == 5 then
        obj.refresh(id)
        redraw()
      end
      return true
    end

    if ev.id == "gl_list" and (ev.kind == "set" or ev.kind == "press") then
      local idx = ev.index or ev.at
      if not idx then return true end
      if s.rules and idx == #s.rules + 1 then
        local new_rule = { on = true, who = 1, when = { { 0, 0 } }, usable = true }
        open_who_menu(id, s, #s.rules + 1, new_rule, true, roster, redraw)
      else
        pick.row = idx
        redraw()
      end
      return true
    end

    if ev.id == "gl_row_ops" and ev.kind == "press" then
      local row = pick.row
      local rule = s.rules and row and s.rules[row]
      if not rule then return true end
      local label = ev.item
      if label == "Switch On" or label == "Switch Off" then
        switch_rule(id, s, row)
        redraw()
      elseif label == "Move Up" then
        if row > 1 then move_rule(id, s, row, row - 1); pick.row = row - 1; redraw() end
      elseif label == "Move Down" then
        if row < #s.rules then move_rule(id, s, row, row + 1); pick.row = row + 1; redraw() end
      elseif label == "Edit Target" then
        open_who_menu(id, s, row, rule, false, roster, redraw)
      elseif label == "Add Condition" then
        open_condition_menu(id, s, row, rule, #rule.when + 1, false, roster, redraw)
      elseif label == "Edit Action" then
        open_action_menu(id, s, row, rule, false, redraw)
      elseif label == "Remove" then
        remove_rule(id, s, row)
        if pick.row > #s.rules then pick.row = #s.rules > 0 and #s.rules or nil end
        redraw()
      end
      return true
    end
    return false
  end

  return obj
end

return M
