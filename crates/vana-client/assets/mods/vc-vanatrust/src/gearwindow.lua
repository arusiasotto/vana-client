-- Server-driven Trust Gear window (gear1 protocol, !trustwear).
-- The server decides what is worn and what can be (contracts/trustwear.json).
-- Names, descriptions, augments and bags come from pieces.lua.

local pieces = require("src.pieces")

local M = {}

local SLOTS = {
  [0] = "Main", "Sub", "Range", "Ammo", "Head", "Body", "Hands", "Legs",
  "Feet", "Neck", "Waist", "Ear 1", "Ear 2", "Ring 1", "Ring 2", "Back",
}
local SETS = {
  engaged = { "Fighting", "Worn for the whole fight. The other sets go on over it for a moment." },
  weaponskill = { "Weapon skills", "Goes on for each weapon skill, then comes off." },
  ability = { "Abilities", "Goes on for each ability, then comes off." },
  cure = { "Cures", "Goes on for each cure, then comes off." },
  nuke = { "Nukes", "Goes on for each attack spell, then comes off." },
  enfeebling = { "Enfeebling", "Goes on for each enfeebling spell, then comes off." },
  enhancing = { "Enhancing", "Goes on for each enhancing spell, then comes off." },
  song = { "Songs", "Goes on for each song, then comes off." },
  dark = { "Dark magic", "Goes on for each dark spell, then comes off." },
  divine = { "Divine magic", "Goes on for each divine spell, then comes off." },
  precast = { "Start of a spell", "Goes on while a spell begins, to cast it faster." },
}
local AGAIN = 30
local TAGS = { p = "Your pick", k = "Your pick", h = "Saved by you", a = "Automatic", ["?"] = "Automatic" }

local function set_words(key)
  local known = SETS[key]
  if known then return known[1], known[2] end
  local name = key:gsub("_", " "):gsub("^%l", string.upper):gsub(" i+v?$", string.upper):gsub(" vi*$", string.upper)
  return name, "Goes on only for " .. name .. ", then comes off."
end

local function item_hover(id)
  if not id then return nil end
  local lines = {}
  local place = pieces.place(id)
  lines[#lines + 1] = place and ("In your " .. place) or "Not in your bags"
  local text = pieces.text(id)
  if text then lines[#lines + 1] = text end
  local copies = pieces.copies(id)
  for _, c in ipairs(copies) do
    if c.augments and #c.augments > 0 then
      local head = #copies > 1 and ("Augments (" .. c.bag .. "):") or "Augments:"
      lines[#lines + 1] = head .. " " .. table.concat(c.augments, ", ")
    end
  end
  return { title = pieces.name(id), text = table.concat(lines, "\n"), icon = { kind = "item", id = id } }
end

function M.new(send, now_fn)
  local now = now_fn or function() return clock and clock() or os.clock() end
  local obj = {}
  local trusts, sequence = {}, 0
  local view = { set = "engaged", slot = nil }

  local function state(id)
    trusts[id] = trusts[id] or { todo = {}, undo = {}, worn = {}, off = {}, can = {}, fresh = {} }
    return trusts[id]
  end

  local function ask(id, s, request, changes)
    sequence = sequence + 1
    s.waiting = {
      nonce = tostring(sequence), expires = now() + 20,
      request = request, changes = changes,
      worn = {}, off = {}, list = {},
    }
    send(string.format("!trustwear %d %d %d %s", id, s.spell, sequence, request))
  end

  local function send_next(id, s)
    if not s.waiting and #s.todo > 0 then
      ask(id, s, table.remove(s.todo, 1), true)
    end
  end

  local function stale()
    for _, s in pairs(trusts) do s.fresh = {} end
  end

  local function kept(s, set)
    local out = {}
    for slot, e in pairs(s.worn[set] or {}) do
      if e.from == "p" or e.from == "h" then out[slot] = e.item end
    end
    for slot, e in pairs(s.off[set] or {}) do
      out[slot] = e.item
    end
    return out
  end

  local function change(id, s, set, requests, before)
    if before then
      s.undo[#s.undo + 1] = { set = set, kept = before }
      if #s.undo > 50 then table.remove(s.undo, 1) end
    end
    s.notice = nil
    for _, req in ipairs(requests) do s.todo[#s.todo + 1] = req end
    send_next(id, s)
  end

  local function show(s, set, slot, entry)
    s.worn[set] = s.worn[set] or {}
    s.off[set] = s.off[set] or {}
    s.worn[set][slot], s.off[set][slot] = entry, nil
  end

  local function choose(id, s, set, slot, item)
    if kept(s, set)[slot] == item then return end
    change(id, s, set, { string.format("pick %s %d %d", set, slot, item) }, kept(s, set))
    show(s, set, slot, { from = "p", item = item })
  end

  local function give_back(id, s, set, slot)
    if not kept(s, set)[slot] then return end
    change(id, s, set, { string.format("auto %s %d", set, slot) }, kept(s, set))
    show(s, set, slot, { from = "?" })
  end

  local function all_automatic(id, s, set)
    local before = kept(s, set)
    if next(before) == nil then return end
    change(id, s, set, { "auto " .. set }, before)
    for slot in pairs(before) do show(s, set, slot, { from = "?" }) end
  end

  local function do_undo(id, s)
    local back = table.remove(s.undo)
    if not back or not s.worn[back.set] then return end
    local cur, requests = kept(s, back.set), {}
    for slot = 0, 15 do
      if cur[slot] and not back.kept[slot] then
        requests[#requests + 1] = string.format("auto %s %d", back.set, slot)
        show(s, back.set, slot, { from = "?" })
      end
    end
    for slot = 0, 15 do
      local item = back.kept[slot]
      if item and item ~= cur[slot] then
        requests[#requests + 1] = string.format("pick %s %d %d", back.set, slot, item)
        show(s, back.set, slot, { from = "p", item = item })
      end
    end
    view.set = back.set
    change(id, s, back.set, requests)
  end

  function obj.reset() trusts, view = {}, { set = "engaged", slot = nil } end
  function obj.forget(id) trusts[id] = nil end

  function obj.refresh(id)
    local s = trusts[id]
    if s and not s.waiting and #s.todo == 0 then
      s.error, s.notice, s.fresh = nil, nil, {}
    end
  end

  function obj.state_of(id) return trusts[id] end

  local function failed(s, words)
    local w = s.waiting
    s.waiting = nil
    if w.changes then
      s.todo, s.undo, s.notice = {}, {}, words
      stale()
    elseif w.known then
      s.fresh[w.request] = now() + AGAIN
    else
      s.error = words
    end
  end

  function obj.tick()
    for id, s in pairs(trusts) do
      if s.waiting and now() >= s.waiting.expires then
        failed(s, s.waiting.changes and "The server did not answer, so the last change may not be saved." or "The server did not answer.")
      end
      send_next(id, s)
    end
  end

  local function answer(nonce, id, spell)
    local s = trusts[tonumber(id)]
    if s and s.waiting and s.waiting.nonce == nonce and s.spell == tonumber(spell) then
      return s.waiting, s
    end
  end

  local function finish(id, s)
    local w = s.waiting
    local verb, set, slot = w.request:match("^(%a+) ?([%w_]*) ?(%d*)")
    if verb == "sets" then
      s.sets = w.list
    elseif verb == "can" then
      s.can[set .. slot] = w.list
    else
      for n = 0, 15 do if not w.worn[n] then return failed(s, "The server did not answer.") end end
      for n = 0, 15 do if w.worn[n].from == "n" then w.worn[n] = nil end end
      if w.changes then stale() end
      if #s.todo == 0 then s.worn[set], s.off[set] = w.worn, w.off end
    end
    s.waiting = nil
    s.fresh[w.changes and ("show " .. set) or w.request] = now() + AGAIN
    send_next(id, s)
  end

  function obj.read(text)
    if not text:find("[VT W", 1, true) then return false end
    local tag, nonce, id, spell, rest = text:match("%[VT W ?(%a*)%] (%d+)|(%d+)|(%d+)|?([^\r\n]*)")
    if not tag then return true end
    local w, s = answer(nonce, id, spell)
    if not w then return true end
    if tag == "" then
      local first, entries = rest:match("^[%w_]+|(%d+)|(.*)$")
      local slot = tonumber(first)
      for from, item in (entries or ""):gmatch("(%a)(%d*)") do
        w.worn[slot] = { from = from, item = tonumber(item) }
        slot = slot + 1
      end
    elseif tag == "x" then
      local slot, item, reason, holder = rest:match("^[%w_]+|(%d+)|(%d+)|(%d+)|(%d+)")
      if slot then
        w.off[tonumber(slot)] = { item = tonumber(item), reason = tonumber(reason), holder = tonumber(holder) }
      end
    elseif tag == "s" then
      for key in rest:gmatch("[%w_]+") do w.list[#w.list + 1] = key end
    elseif tag == "c" then
      for item, reason, holder in (rest:match("^[%w_]+|%d+|(.*)$") or ""):gmatch("(%d+):(%d+):(%d+)") do
        w.list[#w.list + 1] = { item = tonumber(item), reason = tonumber(reason), holder = tonumber(holder) }
      end
    elseif tag == "end" then
      finish(tonumber(id), s)
    elseif tag == "error" then
      w.known = false
      failed(s, rest)
    end
    return true
  end

  local function ensure_loaded(id, s)
    if s.waiting or s.error or #s.todo > 0 then return end
    local function need(request, known)
      if known and now() < (s.fresh[request] or 0) then return false end
      ask(id, s, request)
      s.waiting.known = known ~= nil
      return true
    end
    if need("sets", s.sets) or need("show engaged", s.worn.engaged) then return end
    if view.set ~= "engaged" and need("show " .. view.set, s.worn[view.set]) then return end
    if view.slot then need(string.format("can %s %d", view.set, view.slot), s.can[view.set .. view.slot]) end
  end

  local function holder_name(holder, roster)
    for _, t in pairs(roster or {}) do
      if t.spell == holder then return t.name end
    end
    return "Another Trust"
  end

  local function why(e, roster, name)
    if e.reason == 1 then return "You are wearing it" end
    if e.reason == 2 then return holder_name(e.holder, roster) .. " has it" end
    if e.reason == 3 then return pieces.place(e.item) and "It is in another slot" or "Not in your bags" end
    if e.reason == 4 then return name .. "'s level is too low" end
    if e.reason == 5 then return "Can't go with a two-handed weapon" end
    return "Not for " .. name .. "'s jobs"
  end

  local function wearing(s, set, slot)
    local e = s.worn[set] and s.worn[set][slot]
    if e or set == "engaged" then return e, not e end
    e = s.worn.engaged and s.worn.engaged[slot]
    local copies = e and e.item and #pieces.copies(e.item) or 0
    for _, other in pairs((copies > 0 and s.worn[set]) or {}) do
      if other.item == e.item then copies = copies - 1 end
    end
    if e and e.item and copies < 1 and #pieces.copies(e.item) > 0 then return nil, true end
    return e, true
  end

  function obj.append_elements(els, id, roster, auto, page_num)
    local function pg(el) el.page = page_num; return el end
    local t = roster[id]
    if not t then
      els[#els + 1] = pg({ type = "text", id = "gw_none", text = "Select a summoned Trust first.", dim = true })
      return
    end
    local s = state(id)
    s.spell = t.spell
    local has = false
    for _, key in ipairs(s.sets or {}) do has = has or key == view.set end
    if s.sets and not has then view.set = "engaged" end
    ensure_loaded(id, s)

    if s.error then
      els[#els + 1] = pg({ type = "text", id = "gw_err", text = s.error, colour = { 230, 120, 90, 255 } })
      els[#els + 1] = pg({ type = "buttons", id = "gw_retry", items = { "Try again" } })
      return
    end
    if not s.sets or not s.worn.engaged then
      els[#els + 1] = pg({ type = "text", id = "gw_wait", text = "Asking the server what " .. t.name .. " wears...", dim = true })
      return
    end

    local set_label, set_desc = set_words(view.set)
    els[#els + 1] = pg({
      type = "buttons", id = "gw_top",
      items = {
        "Set: " .. set_label,
        "Undo" .. (#s.undo > 0 and (" (" .. #s.undo .. ")") or ""),
        "All automatic again",
        "Refresh",
      },
    })
    els[#els + 1] = pg({ type = "text", id = "gw_desc", text = set_desc, dim = true })
    if s.notice then
      els[#els + 1] = pg({ type = "text", id = "gw_notice", text = s.notice, colour = { 240, 170, 60, 255 } })
    end
    if not s.worn[view.set] then
      els[#els + 1] = pg({ type = "text", id = "gw_wait_set", text = "Asking the server...", dim = true })
      return
    end

    local slot_rows = {}
    for slot = 0, 15 do
      local e, stays = wearing(s, view.set, slot)
      local off = s.off[view.set] and s.off[view.set][slot]
      local item_name = (e and e.item and pieces.name(e.item)) or (e and e.from == "?" and "...") or "Empty"
      local status_txt, colour = "", nil
      if off then
        status_txt = "Waiting: " .. why(off, roster, t.name)
        colour = { 240, 170, 60, 255 }
      elseif e and stays then
        status_txt = "Fighting"
        colour = { 140, 140, 140, 255 }
      elseif e and (e.from == "p" or e.from == "k") then
        status_txt = TAGS[e.from]
        colour = { 240, 170, 60, 255 }
      elseif e then
        status_txt = TAGS[e.from] or ""
      elseif item_name == "Empty" then
        colour = { 140, 140, 140, 255 }
      end
      slot_rows[#slot_rows + 1] = {
        SLOTS[slot], item_name, status_txt,
        icon = (e and e.item) and { kind = "item", id = e.item } or nil,
        hover = (e and e.item) and item_hover(e.item) or nil,
        colour = colour,
      }
    end
    els[#els + 1] = pg({
      type = "list", id = "gw_slots", height = 9, at = view.slot and (view.slot + 1) or nil,
      columns = {
        { title = "Slot", width = 64 },
        { title = "Piece", width = 220 },
        { title = "Source", width = 180 },
      },
      rows = slot_rows,
    })

    if view.slot ~= nil then
      local slot = view.slot
      local e, stays = wearing(s, view.set, slot)
      local off, mine = s.off[view.set] and s.off[view.set][slot], kept(s, view.set)[slot]
      els[#els + 1] = pg({
        type = "text", id = "gw_pick_head",
        text = string.format("Choose %s's %s piece:", t.name, SLOTS[slot]:lower()),
      })
      if off then
        els[#els + 1] = pg({
          type = "text", id = "gw_off",
          text = string.format("Picked %s (not on now): %s.", pieces.name(off.item), why(off, roster, t.name)),
          colour = { 240, 170, 60, 255 },
        })
      end
      local list = s.can[view.set .. slot]
      if not list then
        els[#els + 1] = pg({ type = "text", id = "gw_can_wait", text = "Looking in your bags...", dim = true })
      else
        local server_txt = "Server picks the best piece you carry."
        if auto == false then server_txt = "Automatic gear is off."
        elseif e and not stays and e.from == "a" then server_txt = "Server picks: " .. pieces.name(e.item)
        elseif not mine and stays then server_txt = view.set == "engaged" and "Nothing you carry helps here." or "Fighting piece stays on." end
        local cand_rows = {
          { "Automatic", server_txt, colour = (not mine) and { 240, 170, 60, 255 } or nil },
        }
        for _, c in ipairs(list) do
          local place = pieces.place(c.item) or "Not in your bags"
          local words = place
          if c.reason ~= 0 then words = why(c, roster, t.name) .. ". " .. place
          elseif c.holder ~= 0 then words = place .. ". " .. holder_name(c.holder, roster) .. " gives it up" end
          local col = nil
          if mine == c.item then col = { 240, 170, 60, 255 }
          elseif c.reason ~= 0 then col = { 140, 140, 140, 255 } end
          cand_rows[#cand_rows + 1] = {
            pieces.name(c.item), words,
            icon = { kind = "item", id = c.item },
            hover = item_hover(c.item),
            colour = col,
          }
        end
        els[#els + 1] = pg({
          type = "list", id = "gw_cands", height = 6,
          columns = { { title = "Piece", width = 200 }, { title = "Details", width = 280 } },
          rows = cand_rows,
        })
      end
    end

    local status_str = (#s.todo > 0 or (s.waiting and s.waiting.changes)) and "Saving..." or "Saved"
    els[#els + 1] = pg({ type = "text", id = "gw_saved", text = status_str, dim = true })
  end

  function obj.handle_event(ev, id, roster, redraw)
    local t = roster[id]
    if not t then return false end
    local s = state(id)
    s.spell = t.spell

    if ev.id == "gw_retry" then
      obj.refresh(id)
      redraw()
      return true
    end
    if ev.id == "gw_top" and ev.kind == "press" then
      if ev.index == 1 then
        local keys = s.sets or {}
        local labels = {}
        for i, k in ipairs(keys) do labels[i] = (set_words(k)) end
        ui.menu(labels, function(idx)
          if idx and keys[idx] ~= view.set then
            view.set, view.slot = keys[idx], nil
            redraw()
          end
        end)
      elseif ev.index == 2 then
        do_undo(id, s)
        redraw()
      elseif ev.index == 3 then
        all_automatic(id, s, view.set)
        redraw()
      elseif ev.index == 4 then
        obj.refresh(id)
        redraw()
      end
      return true
    end
    if ev.id == "gw_slots" and (ev.kind == "set" or ev.kind == "press") then
      local idx = ev.index or ev.at
      if idx then
        view.slot = idx - 1
        redraw()
      end
      return true
    end
    if ev.id == "gw_cands" and (ev.kind == "set" or ev.kind == "press") then
      local idx = ev.index or ev.at
      local slot = view.slot
      if not idx or slot == nil then return true end
      if idx == 1 then
        give_back(id, s, view.set, slot)
        redraw()
      else
        local list = s.can[view.set .. slot]
        local c = list and list[idx - 1]
        if c and c.reason == 0 then
          choose(id, s, view.set, slot, c.item)
          redraw()
        end
      end
      return true
    end
    return false
  end

  return obj
end

return M
