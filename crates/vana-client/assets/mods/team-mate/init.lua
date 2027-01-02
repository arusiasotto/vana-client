local warp

local function say(t) chat.add("Team-mate: " .. t) end

local NA = {
  { 15, 20 }, { 7, 18 }, { 6, 17 }, { 4, 15 }, { 9, 20 }, { 20, 20 }, { 31, 19 }, { 8, 19 }, { 5, 16 }, { 3, 14 },
}
local ERASE = 143
local ERASABLE = {}
for _, s in ipairs({ 11, 12, 13, 21, 134, 135, 136, 137, 138, 139, 140, 141, 142, 144, 145, 146, 147, 148, 149, 167,
  168, 174, 175, 186, 192, 194 }) do ERASABLE[s] = true end

local SLEEP = { [2] = true, [19] = true }
local RAISES = { 494, 140, 13, 12 }
local CURES_STRONG = { 6, 5, 4, 3, 2, 1 }
local CURES_CHEAP = { 1, 2, 3, 4, 5, 6 }

local running = false
local rest_on = false
local following = false
local follow_name
local leading = false
local heard
local buffs = {}
local detail = "Idle"
local panel_on = false
local panel_mode

local function me() return game.player() end

local function me_name()
  local p = me()
  return p and p.name or ""
end

local function zone()
  if game.zone then
    local z = game.zone()
    if z then return z end
  end
  local p = me()
  return p and p.zone
end

local function usable(id)
  return (game.usable("spell", id)) == true
end

local function best(ids)
  for _, id in ipairs(ids) do
    if usable(id) then return id end
  end
end

local function asleep(m)
  for _, b in ipairs(m.buffs or {}) do
    if SLEEP[b] then return true end
  end
end

local function member(who)
  local w = (who or ""):lower()
  if w == "me" or w == "<me>" then
    for _, m in ipairs(game.party()) do
      if m.slot == 0 then return m end
    end
    return nil
  end
  local slot = w:match("^p([0-5])$")
  for _, m in ipairs(game.party()) do
    if (slot and m.slot == tonumber(slot)) or m.name:lower() == w then return m end
  end
end

local function known_name(name)
  for _, m in ipairs(game.party()) do
    if m.name:lower() == name:lower() then return true end
  end
end

-- The party member and spell for the worst ailment this job can remove now.
local function pick_na()
  local best_na
  for _, m in ipairs(game.party()) do
    if m.slot < 6 and m.in_zone and m.hp > 0 then
      local has = {}
      for _, b in ipairs(m.buffs or {}) do has[b] = true end
      for rank, na in ipairs(NA) do
        if has[na[1]] and usable(na[2]) and (not best_na or rank < best_na.rank) then
          best_na = { rank = rank, name = m.name, spell = na[2] }
        end
      end
      if not best_na then
        for b in pairs(has) do
          if ERASABLE[b] and usable(ERASE) then
            best_na = { rank = #NA + 1, name = m.name, spell = ERASE }
            break
          end
        end
      end
    end
  end
  return best_na
end

-- One thing to cast, in order: raise, wake, ailment, cure, then a named buff. nil when nothing is due.
local function pick()
  local raise = best(RAISES)
  if raise then
    for _, m in ipairs(game.party()) do
      if m.slot < 6 and m.slot ~= 0 and m.in_zone and m.hp == 0 then
        return raise, m.name, "Raise " .. m.name
      end
    end
  end
  local wake = best(CURES_CHEAP)
  if wake then
    for _, m in ipairs(game.party()) do
      if m.slot < 6 and m.in_zone and m.hp > 0 and asleep(m) then
        return wake, m.name, "Wake " .. m.name
      end
    end
  end
  local na = pick_na()
  if na then
    local s = res.spell(na.spell)
    return na.spell, na.name, ((s and s.name) or "Remove") .. " " .. na.name
  end
  local cure = best(CURES_STRONG)
  if cure then
    local at = settings.get("cure_at") or 75
    local worst
    for _, m in ipairs(game.party()) do
      if m.slot < 6 and m.in_zone and m.hp > 0 and (m.hpp or 100) < at and (not worst or m.hpp < worst.hpp) then
        worst = m
      end
    end
    if worst then return cure, worst.name, "Cure " .. worst.name end
  end
  for _, b in ipairs(buffs) do
    if usable(b.spell) then
      local m = member(b.who)
      if m and m.in_zone ~= false and (m.hp or 1) > 0 then
        local s = res.spell(b.spell)
        return b.spell, m.name, ((s and s.name) or "Buff") .. " " .. m.name
      end
    end
  end
end

local function leader_id()
  if not follow_name then return nil end
  for _, m in ipairs(game.party()) do
    if m.name:lower() == follow_name:lower() and m.in_zone then return m.id end
  end
  if heard and heard.zone == zone() then return heard.id end
end

-- Follow while the leader is in range. A cast, a zone or a lost entity clears it, and the next tick starts it again.
local function follow_tick()
  if not following then return end
  local id = leader_id()
  local e = id and game.entity(id)
  if not e then return end
  local cap = settings.get("follow_max") or 40
  if (e.distance or (cap + 1)) > cap then
    if game.info().follow == id then actions.stop() end
    return
  end
  if game.info().follow ~= id then actions.follow(id) end
end

local WIN = "team"

local function current_target()
  if type(game.target) ~= "function" then return nil end
  local ok, t = pcall(game.target)
  if ok then return t end
end

local function paint()
  if not settings.get("on") then
    if panel_on then ui.close(WIN) panel_on = false end
    panel_mode = nil
    return
  end
  local mode = running and "Running" or "Stopped"
  local who = following and follow_name and ("Follow " .. follow_name) or "Not following"
  local t = current_target()
  local mark = t and t.name and ("Target " .. t.name) or "No target"
  local items = { "Follow me", "Target", running and "Stop" or "Start", "Unfollow" }
  if not panel_on or panel_mode ~= mode then
    ui.window(WIN, {
      edge = true, width = 280, title = "Team", heading = mode,
      elements = {
        { type = "text", id = "do", text = detail },
        { type = "text", id = "who", text = who },
        { type = "text", id = "mark", text = mark },
        { type = "buttons", id = "go", items = items },
      },
    })
    if not panel_on then ui.open(WIN) panel_on = true end
    panel_mode = mode
  elseif ui.is_open(WIN) then
    ui.update(WIN, "do", { text = detail })
    ui.update(WIN, "who", { text = who })
    ui.update(WIN, "mark", { text = mark })
  end
end

local function show(text)
  detail = text
  paint()
end

local function act()
  if not settings.get("on") then paint() return end
  if game.cast() then show("Casting") return end
  if running then
    local p = me()
    if p and p.status == 33 then
      local spell = pick()
      if spell or (p.mpp or 0) >= (settings.get("rest_full") or 90) then actions.heal(false) end
      show(spell and "Standing" or "Resting")
      return
    end
    local spell, who, label = pick()
    if spell then
      actions.cast(spell, who)
      show(label)
      return
    end
    if rest_on and p and p.status == 0 and p.mpp and p.mpp < (settings.get("rest_mp") or 40) then
      actions.stop()
      actions.heal(true)
      show("Resting")
      return
    end
  end
  follow_tick()
  show("Idle")
end

local function beat()
  if not settings.get("on") then return end
  if not (following or leading or running) then return end
  local p = me()
  if not p or not p.name or not p.id then return end
  ipc.send(json.encode({ op = "beat", name = p.name, zone = p.zone, id = p.id, leader = leading }))
end

local function apply(op)
  if op == "start" then running = true say("automation on.")
  elseif op == "stop" then running = false say("automation off.") end
end

local function send_op(who, op)
  local msg = json.encode({ op = op })
  local w = (who or ""):lower()
  local mine = me_name():lower()
  if w == "" or w == mine then
    apply(op)
  elseif w == "all" then
    ipc.send(msg)
    apply(op)
  else
    ipc.send(msg, who)
  end
end

local function spell_id(words)
  local n = tonumber(words)
  if n then return n end
  local want = words:lower()
  for _, id in ipairs(game.spells()) do
    local s = res.spell(id)
    if s and s.name and s.name:lower() == want then return id end
  end
end

local function drop_buff(id)
  local i = 1
  while buffs[i] do
    if buffs[i].spell == id then table.remove(buffs, i) else i = i + 1 end
  end
end

local function buff_cmd(...)
  local w = { ... }
  if #w == 0 then say("//tm buff <spell> <me | p1 | name | off>") return end
  if w[1]:lower() == "off" and #w == 1 then buffs = {} say("buffs off.") return end
  if w[#w]:lower() == "off" then
    local name = table.concat(w, " ", 1, #w - 1)
    local id = spell_id(name)
    if not id then say("no such spell learned: " .. name .. ".") return end
    drop_buff(id)
    say(name .. " off.")
    return
  end
  if #w < 2 then say("//tm buff <spell> <me | p1 | name | off>") return end
  local who = w[#w]
  local name = table.concat(w, " ", 1, #w - 1)
  local id = spell_id(name)
  if not id then say("no such spell learned: " .. name .. ".") return end
  drop_buff(id)
  buffs[#buffs + 1] = { spell = id, who = who }
  say("keeping " .. name .. " on " .. who .. ".")
end

local function set_follow(name)
  if name:lower() == me_name():lower() and me_name() ~= "" then say("follow someone else.") return end
  follow_name = name
  following = true
  if not known_name(name) then
    say(name .. " is not in your party or alliance yet; following when they are here.")
  end
  if name:lower() ~= me_name():lower() then ipc.send(json.encode({ op = "lead" }), name) end
  say("following " .. name .. ".")
end

local function follow_me()
  local name = me_name()
  if name == "" then say("//tm follow <name>") return end
  leading = true
  ipc.send(json.encode({ op = "follow", name = name }))
  say("the other windows are following you.")
end

local function follow_off()
  following = false
  actions.stop()
  say("follow off.")
end

local function send_target()
  local t = current_target()
  if not t or not t.id then say("target something first.") return end
  ipc.send(json.encode({ op = "target", id = t.id }))
  say("targeting " .. (t.name or "that") .. " on the other windows.")
end

local function usage()
  chat.add("Team-mate:")
  for _, line in ipairs(commands.usage("tm")) do chat.add("  " .. line) end
end

commands.register("tm", function(cmd, ...)
  if not settings.get("on") then return end
  cmd = (cmd or ""):lower()
  if cmd == "" then usage() return end
  if cmd == "follow" then
    local a = ...
    a = a and a:lower() or ""
    if a == "" then
      if following then follow_off()
      elseif follow_name then following = true say("following " .. follow_name .. ".")
      else say("//tm follow <name>") end
    elseif a == "off" then
      follow_off()
    elseif a == "on" then
      if not follow_name then say("//tm follow <name>") return end
      following = true
      say("following " .. follow_name .. ".")
    elseif a == "me" or a == "<me>" then
      follow_me()
    else
      set_follow(...)
    end
    return
  end
  if cmd == "start" or cmd == "stop" then
    local who = ...
    send_op(who, cmd)
    return
  end
  if cmd == "rest" then
    local a = (... or ""):lower()
    if a == "on" then rest_on = true
    elseif a == "off" then rest_on = false
    elseif a == "" then rest_on = not rest_on
    else say("//tm rest [on | off]") return end
    say(rest_on and "rest on." or "rest off.")
    return
  end
  if cmd == "buff" then buff_cmd(...) return end
  if cmd == "target" then send_target() return end
  if cmd == "warp" then warp.command(...) return end
  say("//tm follow, start, stop, rest, buff, target or warp.")
end)

events.on("ipc_message", function(text)
  if not settings.get("on") then return end
  local ok, msg = pcall(json.decode, text)
  if not ok or type(msg) ~= "table" then return end
  if msg.op == "warp" then warp.receive(msg.args) return end
  if msg.op == "start" or msg.op == "stop" then apply(msg.op) end
  if msg.op == "follow" and type(msg.name) == "string" then set_follow(msg.name) return end
  if msg.op == "target" and type(msg.id) == "number" then actions.target(msg.id) return end
  if msg.op == "lead" then leading = true end
  if msg.op == "beat" and msg.leader and follow_name and type(msg.name) == "string"
      and msg.name:lower() == follow_name:lower() then
    heard = { zone = msg.zone, id = msg.id }
  end
end)

events.on("zone_change", function()
  if game.info().follow then actions.stop() end
end)

ui.on(WIN, function(_, e)
  if e.kind ~= "press" or e.id ~= "go" then return end
  if e.index == 1 then follow_me()
  elseif e.index == 2 then send_target()
  elseif e.index == 3 then apply(running and "stop" or "start")
  else follow_off() end
  paint()
end)

timer.every(0.25, act)
timer.every(1, beat)
warp = require("src.warp")
paint()
