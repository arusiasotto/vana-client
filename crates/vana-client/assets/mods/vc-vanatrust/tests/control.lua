local lines, chat_lines = {}, {}
commands = { run = function(line) lines[#lines + 1] = line end }
chat = { add = function(t) chat_lines[#chat_lines + 1] = t end }
game = {
  player = function() return { id = 100, name = "You" } end,
  party = function()
    return {
      { party = 0, slot = 2, id = 200, name = "Alice" },
      { party = 0, slot = 3, id = 0x01000001, name = "Trust" },
    }
  end,
}

local control = require("src.control")

control.pull({ "low" })
assert(lines[#lines] == "/say !trustaggro low")
control.defend({ "me" })
assert(lines[#lines] == "/say !trustaggro defend")
control.defend({ "p2" })
assert(lines[#lines] == "/say !trustaggro defend 200")
control.defend({ "p3" })
assert(lines[#lines] == "/say !trustaggro defend p3")
control.defend({ "999" })
assert(lines[#lines] == "/say !trustaggro defend 999")
control.trustengage({ "off" })
assert(lines[#lines] == "/say !trustengage off")
control.trustengage({})
assert(lines[#lines] == "/say !trustengage")
control.trustlead({ "Zeid" })
assert(lines[#lines] == "/say !trustlead Zeid")
control.trustlead_id(16777217)
assert(lines[#lines] == "/say !trustlead 16777217")
control.auto_gear(true)
assert(lines[#lines] == "/say !trustgear auto on")
control.auto_gear(false)
assert(lines[#lines] == "/say !trustgear auto off")
control.order({ "hunt" })
assert(lines[#lines] == "/say !trustorder hunt")
control.order({ "reset" })
assert(lines[#lines] == "/say !trustorder reset")
control.coord({ "on" })
assert(lines[#lines] == "/say !trustcoord on")
control.status({})
assert(lines[#lines] == "/say !truststatus")
control.status({ "Ayame" })
assert(lines[#lines] == "/say !truststatus Ayame")
control.alliance({ "Arusiasotto" })
assert(lines[#lines] == "/say !alliance Arusiasotto")