-- Vanadreams trust AI: chat shortcuts for !trustaggro, !trustengage, !trustlead, !alliance.

local party_lib = require("src.party")

local M = {}

M.H = {
  say = function(line) commands.run(line) end,
  print = function(text) chat.add(text) end,
  party = function() return game.party() end,
  player = function() return game.player() end,
}

local PREFIX = "Trust: "

local function send_server(text)
  M.H.say("/say " .. text)
  M.H.print(PREFIX .. text)
end

local PULL = { low = true, farm = true, high = true, nm = true }

function M.pull(args)
  local mode = (args[1] or ""):lower()
  if not PULL[mode] then
    M.H.print(PREFIX .. "/pull low|farm|high|nm  (sends !trustaggro)")
    return
  end
  send_server("!trustaggro " .. mode)
end

-- Human party member in our party list at a UI slot (1 = you, 2..6 allies).
local function human_at_slot(slot)
  local me = M.H.player()
  if slot == 1 and me and me.id then return { id = me.id, name = me.name or "You" } end
  for _, m in ipairs(M.H.party() or {}) do
    if m.party == 0 and m.slot == slot and m.id and m.id < party_lib.TRUST_ID then
      return { id = m.id, name = m.name or ("#" .. slot) }
    end
  end
end

function M.defend_me()
  send_server("!trustaggro defend")
end

function M.defend_slot(slot)
  local m = human_at_slot(slot)
  if m then
    send_server("!trustaggro defend " .. m.id)
    return
  end
  send_server("!trustaggro defend p" .. slot)
end

function M.defend(args)
  local who = (args[1] or ""):lower()
  if who == "" or who == "me" then
    M.defend_me()
    return
  end
  local slot = who:match("^p(%d)$")
  if slot then
    M.defend_slot(tonumber(slot))
    return
  end
  if who:match("^%d+$") then
    send_server("!trustaggro defend " .. who)
    return
  end
  M.H.print(PREFIX .. "/defend [me|p2|p3|p4|<id>]  (!trustaggro defend; id protects that player)")
end

-- Labels for the window's Defend buttons: Me plus party slots 2–4.
function M.defend_button_items()
  local items = { "Me" }
  for slot = 2, 4 do
    local m = human_at_slot(slot)
    items[#items + 1] = m and m.name or ("P" .. slot)
  end
  return items
end

function M.defend_button(index)
  if index == 1 then M.defend_me() else M.defend_slot(index) end
end

function M.trustengage(args)
  local arg = (args[1] or ""):lower()
  if arg == "" then
    send_server("!trustengage")
  elseif arg == "on" or arg == "off" then
    send_server("!trustengage " .. arg)
  else
    M.H.print(PREFIX .. "/trustengage [on|off]  (empty: ask the server for the current mode)")
  end
end

function M.trustlead(args)
  local name = table.concat(args, " ")
  if name == "" then
    M.H.print(PREFIX .. "/trustlead <name|first>  (sends !trustlead)")
    return
  end
  send_server("!trustlead " .. name)
end

function M.trustlead_id(id)
  if not id then return end
  send_server("!trustlead " .. tostring(id))
end

function M.auto_gear(on)
  send_server("!trustgear auto " .. (on and "on" or "off"))
end

M.ORDERS = { "follow", "assist", "defend", "hunt", "camp", "hold", "retreat", "reset" }
local ORDER = {}
for _, o in ipairs(M.ORDERS) do ORDER[o] = true end

function M.order(args)
  local mode = (args[1] or ""):lower()
  if not ORDER[mode] then
    M.H.print(PREFIX .. "/trustorder " .. table.concat(M.ORDERS, "|") .. "  (sends !trustorder)")
    return
  end
  send_server("!trustorder " .. mode)
end

function M.coord(args)
  local mode = (args[1] or ""):lower()
  if mode ~= "on" and mode ~= "off" then
    M.H.print(PREFIX .. "/trustcoord on|off  (skillchain / magic burst coordination)")
    return
  end
  send_server("!trustcoord " .. mode)
end

function M.status(args)
  local who = table.concat(args or {}, " "):gsub("^%s*(.-)%s*$", "%1")
  if who == "" then
    send_server("!truststatus")
  else
    send_server("!truststatus " .. who)
  end
end

function M.alliance(args)
  local arg = table.concat(args, " ")
  if arg == "" then
    M.H.print(PREFIX .. "/alliance <player>|off  (main party leader: link or dissolve)")
    return
  end
  send_server("!alliance " .. arg)
end

M.LINES = {
  { "/trustorder <mode>", "!trustorder — follow, assist, defend, hunt, camp, hold, retreat, reset" },
  { "/pull low|farm|high|nm", "!trustaggro — low, farm, high, nm (what the leader pulls)" },
  { "/defend [me|p2|p3|p4|<id>]", "!trustaggro defend — stop pulling; optional player id to protect" },
  { "/trustengage [on|off]", "!trustengage — trusts fight on their own (off: normal)" },
  { "/trustlead <name|first>", "!trustlead — who sets the party target" },
  { "/trustcoord on|off", "!trustcoord — optional skillchain / magic burst coordination" },
  { "/truststatus [on|off|<trust>]", "!truststatus — enable diagnostics or inspect trust decisions" },
  { "/alliance <player>|off", "!alliance — link parties (leader only; off to split)" },
  { "/vt auto on|off", "!trustgear auto — server picks trust gear from what you carry and are not wearing" },
}

return M