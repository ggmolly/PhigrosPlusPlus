-- the editing screen's sheets: popups of tiles that show what a note, an event, a line, the stage or the tempo is and
-- change it in one step once done. `ed` is the screen's, with commit(label, fn, ids) for a step of its session

local kit = phigrospp.ui
local editor, P = phigrospp.editor, require("projects")
local TPB = editor.TPB

local Sh = {}

local TYPES = { { "Tap", 1 }, { "Drag", 2 }, { "Hold", 3 }, { "Flick", 4 } }
-- lucide's circle and circle-dot, a choice and the one chosen
-- the parts of the screen a line can carry, as Phira names them
local UI = { { "None", "" }, { "Pause", "pause" }, { "Combo number", "combonumber" }, { "Combo", "combo" },
  { "Score", "score" }, { "Progress bar", "bar" }, { "Song name", "name" }, { "Level", "level" } }
-- what an optional field is when the document leaves it out
Sh.DEFAULTS = { fake = false, alpha = 1, size = 1, visible = 999999, yOffset = 0, tint = 0xFFFFFF, hitTint = -1,
  reach = 1, sound = "", layer = 0, left = 0, right = 1, x1 = 0, y1 = 0, x2 = 1, y2 = 1, parent = "", turns = false,
  texture = "", ui = "", covers = true, name = "", global = false, scale = 0 }

function Sh.value(o, key)
  local v = o[key]
  if v == nil then return Sh.DEFAULTS[key] end
  return v
end

function Sh.easeName(n) return n == 0 and "Bezier" or editor.EASES[n] or tostring(n) end

-- a popup of `options` ({ label, value }) in columns, under a message if given: the value of the one tapped, nil when
-- the player backs out
function Sh.pick(title, options, columns, message)
  local cells = {}
  for i, o in ipairs(options) do
    cells[i] = { label = o[1], colour = kit.colours.white,
      tap = function() kit.close(o[2]) end,
      on = function() return o.now == true end, note = o.note and function() return o.note end }
  end
  return kit.confirm({ title = title, message = message, yes = false,
    grid = { columns = columns or math.min(#cells, 3), height = 110, cells = cells } }) or nil
end

local function shown(f, v)
  if f.kind == "bool" then return v and "On" or "Off" end
  if f.kind == "colour" then return v < 0 and "None" or ("#%06X"):format(v) end
  if f.kind == "choice" then
    for _, o in ipairs(f.options) do
      if o[2] == v then return o[1] end
    end
  end
  if f.kind == "ease" then return Sh.easeName(v) end
  if type(v) == "number" then return ("%g"):format(v) end
  return v ~= "" and tostring(v) or "None"
end

local function colour(label, v)
  local text = kit.ask(label .. ", as RRGGBB", v < 0 and "" or ("%06X"):format(v))
  if text == nil then return v end
  local hex = text:match("^#?(%x%x%x%x%x%x)$")
  return hex and tonumber(hex, 16) or text == "" and -1 or v
end

-- the ease of an event: the favourites first, any other by its name
local function ease(v)
  local options = {}
  for _, n in ipairs(editor.QUICK_EASES) do options[#options + 1] = { Sh.easeName(n), n, now = n == v } end
  options[#options + 1] = { "Bezier", 0, now = v == 0 }
  options[#options + 1] = { "Every ease", "all" }
  local chosen = Sh.pick("Ease", options, 4)
  if chosen ~= "all" then return chosen or v end
  options = {}
  for n, name in ipairs(editor.EASES) do options[n] = { name, n, now = n == v } end
  return Sh.pick("Ease", options, 5) or v
end

-- tiles of fields ({ key, label, value, kind = "number", "text", "bool", "colour", "ease" or "choice" with options },
-- or { label, tap, note(), colour } running at once): the values that changed once done, by key
function Sh.form(title, fields)
  local values, cells = {}, {}
  for i, f in ipairs(fields) do
    if f.key then values[f.key] = f.value end
    cells[i] = { label = f.label,
      colour = f.colour or kit.colours.white, on = function() return false end,
      note = f.key and function() return shown(f, values[f.key]) end or f.note,
      tap = function()
        if not f.key then return f.tap() end
        local v = values[f.key]
        if f.kind == "bool" then
          v = not v
        elseif f.kind == "colour" then
          v = colour(f.label, v)
        elseif f.kind == "choice" then
          local options = {}
          for k, o in ipairs(f.options) do options[k] = { o[1], o[2], now = o[2] == v } end
          local chosen = Sh.pick(f.label, options)
          if chosen ~= nil then v = chosen end
        elseif f.kind == "ease" then
          v = ease(v)
        else
          local typed = kit.ask(f.label, v)
          if typed ~= nil then v = typed end
        end
        values[f.key] = v
      end }
  end
  kit.confirm({ title = title, yes = "Done", no = false,
    grid = { columns = 3, height = 150, cells = cells } })
  local changed = {}
  for _, f in ipairs(fields) do
    if f.key and values[f.key] ~= f.value then changed[f.key] = values[f.key] end
  end
  return changed
end

-- every field changed of the objects of ids, set together in one step. events' edges (`edges`) stop at their other
-- one
function Sh.apply(ed, label, ids, changed, edges)
  if next(changed) == nil then return end
  ed.commit(label, function(d)
    local ops = {}
    local function add(more) table.move(more, 1, #more, #ops + 1, ops) end
    for k, v in pairs(changed) do
      if k == "type" then
        add(editor.setType(d, ids, v))
      elseif edges and (k == "start" or k == "end") then
        for _, id in ipairs(ids) do add(editor.moveEdge(d, id, k, v)) end
      else
        add(editor.setFields(d, ids, k, v))
      end
    end
    return ops
  end)
end

-- the names of the project's files of a type ("image/", "audio/", "video/" or "text/")
function Sh.files(doc, kind)
  local options = { { "None", "" } }
  for _, f in ipairs(doc.files) do
    if f.mime:sub(1, #kind) == kind then options[#options + 1] = { f.id, f.id } end
  end
  return options
end

-- a file picked on the device put in the project under its own name: its name, nil when none was
function Sh.addFile(ed, ...)
  local data, name = phigrospp.pick(...)
  if not data then return nil, name and toast(name) end
  name = name:match("[^/]+$")
  if not P.safe(name) then return nil, toast(name .. " is a name the project keeps for itself") end
  if #data > P.MUSIC then return nil, toast("A file of the project can be 8 MB at most") end
  P.write(ed.doc.id, name, data)
  ed.commit("Add " .. name, function(d) return editor.putFile(d, name, P.hash(data), #data, P.mime(name)) end)
  return name
end

local DEVICE = {} -- a file to pick on the device

-- the project's files of a kind to choose from, or one more from the device
local function files(doc, kind)
  local options = Sh.files(doc, kind)
  options[#options + 1] = { "From this device", DEVICE }
  return options
end

-- the selected notes, as the first of them is
function Sh.note(ed, n, ids)
  local v = function(k) return Sh.value(n, k) end
  local changed = Sh.form(#ids == 1 and "Note" or ("%d notes"):format(#ids), {
    { key = "type", label = "Type", value = n.type, kind = "choice", options = TYPES },
    { key = "x", label = "X", value = n.x, kind = "number" },
    { key = "speed", label = "Speed", value = n.speed, kind = "number" },
    { key = "above", label = "Above the line", value = n.above, kind = "bool" },
    { key = "fake", label = "Fake", value = v("fake"), kind = "bool" },
    { key = "alpha", label = "Opacity", value = v("alpha"), kind = "number" },
    { key = "size", label = "Size", value = v("size"), kind = "number" },
    { key = "visible", label = "Shows seconds before", value = v("visible"), kind = "number" },
    { key = "yOffset", label = "Y offset", value = v("yOffset"), kind = "number" },
    { key = "tint", label = "Tint", value = v("tint"), kind = "colour" },
    { key = "hitTint", label = "Hit tint", value = v("hitTint"), kind = "colour" },
    { key = "reach", label = "Judge width", value = v("reach"), kind = "number" },
    { key = "sound", label = "Hit sound", value = v("sound"), kind = "choice", options = files(ed.doc, "audio/") },
  })
  if changed.sound == DEVICE then changed.sound = Sh.addFile(ed, "audio/*") end
  Sh.apply(ed, "Edit notes", ids, changed)
end

-- the selected events, as `e` (of `track`) is
function Sh.event(ed, e, track, ids)
  local v = function(k) return Sh.value(e, k) end
  local kind = track == "color" and "colour" or track == "text" and "text" or "number"
  local fields = {
    { key = "from", label = "From", value = e.from, kind = kind },
    { key = "to", label = "To", value = e.to, kind = kind },
    { key = "ease", label = "Ease", value = e.ease, kind = "ease" },
    { key = "left", label = "Ease starts at", value = v("left"), kind = "number" },
    { key = "right", label = "Ease ends at", value = v("right"), kind = "number" },
    { key = "start", label = "Start beat", value = e.start / TPB, kind = "number" },
    { key = "end", label = "End beat", value = e["end"] / TPB, kind = "number" },
  }
  if e.ease == 0 then
    for _, k in ipairs({ "x1", "y1", "x2", "y2" }) do
      fields[#fields + 1] = { key = k, label = "Bezier " .. k, value = v(k), kind = "number" }
    end
  end
  local changed = Sh.form(#ids == 1 and "Event" or ("%d events"):format(#ids), fields)
  for _, k in ipairs({ "start", "end" }) do
    if changed[k] then changed[k] = editor.round(changed[k] * TPB) end
  end
  Sh.apply(ed, "Edit events", ids, changed, true)
end

-- the lines a line can follow: none of those following it, which would make a loop
local function parents(doc, line)
  local byId = {}
  for _, l in ipairs(doc.lines) do byId[l.id] = l end
  local options = { { "None", "" } }
  for i, l in ipairs(doc.lines) do
    local up = l
    while up and up.id ~= line.id do up = byId[up.parent or ""] end
    if not up then options[#options + 1] = { (l.name or "") ~= "" and l.name or ("Line %d"):format(i), l.id } end
  end
  return options
end

function Sh.line(ed, line, index)
  local v = function(k) return Sh.value(line, k) end
  local changed = Sh.form(("Line %d"):format(index), {
    { key = "name", label = "Name", value = v("name"), kind = "text" },
    { key = "parent", label = "Moves with", value = v("parent"), kind = "choice", options = parents(ed.doc, line) },
    { key = "turns", label = "Turns with it", value = v("turns"), kind = "bool" },
    { key = "texture", label = "Image", value = v("texture"), kind = "choice", options = files(ed.doc, "image/") },
    { key = "ui", label = "Carries", value = v("ui"), kind = "choice", options = UI },
    { key = "covers", label = "Hides notes under it", value = v("covers"), kind = "bool" },
  })
  if changed.texture == DEVICE then changed.texture = Sh.addFile(ed, "image/png", "image/jpeg", "image/gif") end
  Sh.apply(ed, "Edit the line", { line.id }, changed)
end

function Sh.stage(ed)
  local v = function(k) return ed.doc[k] end
  local changed = Sh.form("Stage", {
    { key = "dim", label = "Background dim", value = v("dim"), kind = "number" },
    { key = "aspect", label = "Aspect ratio", value = v("aspect"), kind = "number" },
    { key = "forceAspect", label = "Forced aspect", value = v("forceAspect"), kind = "bool" },
    { key = "uiFix", label = "Phira's UI fix", value = v("uiFix"), kind = "bool" },
    { key = "legacy", label = "Speed before RPE 1.7", value = v("legacy"), kind = "bool" },
    { key = "rpe", label = "RPE version", value = v("rpe"), kind = "number" },
  })
  if next(changed) == nil then return end
  ed.commit("Edit the stage", function(d)
    local ops = {}
    for k, value in pairs(changed) do
      local more = editor.setStage(d, k, value)
      table.move(more, 1, #more, #ops + 1, ops)
    end
    return ops
  end)
end

local TAP_GAP = 2 -- seconds without a tap after which the next one starts over

-- the bpm of the player's taps along the song, given to the point the playhead is in
local function tapTempo(ed)
  local taps, found = {}, nil
  local function point()
    local tick, last = editor.tickOf(ed.marks, ed.song.now()), ed.doc.bpm[1]
    for _, b in ipairs(ed.doc.bpm) do
      if b.beat <= tick then last = b end
    end
    return last
  end
  local function reset() taps, found = {}, nil end
  Sh.form("Tap along with the music", {
    { label = "Tap", colour = kit.colours.green, note = function()
      return found and ("%.2f BPM"):format(found) or #taps > 0 and ("%d more"):format(4 - #taps) or "on each beat"
    end, tap = function()
      if not ed.song.playing() then ed.toggle() end
      local at = now() * 1000
      if #taps > 0 and at - taps[#taps] > TAP_GAP * 1000 then reset() end
      taps[#taps + 1] = at
      -- a slowed song is tapped slower
      local bpm = editor.tapBpm(taps)
      found = bpm and editor.round(bpm / ed.song.rate() * 100) / 100
    end },
    { label = "Use it", note = function()
      local b = point()
      return ("for %g BPM, beat %g"):format(b.bpm, b.beat / TPB)
    end, tap = function()
      if not found then return end
      local id, bpm = point().id, found
      ed.commit("Change a BPM", function(d) return editor.setBpm(d, id, bpm, "beat") end)
      reset()
    end },
    { label = "Start over", tap = reset },
  })
end

-- the offset typed or nudged, each tap a step heard at once while the song plays
local function offset(ed)
  local function set(ms)
    ed.commit("Change the offset", function(d) return editor.setOffset(d, editor.round(ms * 1000) / 1e6) end)
  end
  local function nudge(ms)
    return { label = ("%+d ms"):format(ms), tap = function() set(ed.doc.offset * 1000 + ms) end }
  end
  Sh.form("Offset", {
    { label = "Offset", note = function() return ("%g ms"):format(ed.doc.offset * 1000) end, tap = function()
      local ms = kit.ask("Offset in ms", ed.doc.offset * 1000)
      if ms then set(ms) end
    end },
    nudge(-5), nudge(-1),
    { label = "Song", note = function() return ed.song.playing() and "playing" or "paused" end, tap = ed.toggle },
    nudge(5), nudge(1),
  })
end

-- the bpm list and the offset: a point changes, moves to the playhead or goes, the notes keeping their beats
function Sh.tempo(ed)
  local doc, options = ed.doc, {}
  for i, b in ipairs(doc.bpm) do options[i] = { ("%g BPM"):format(b.bpm), b, note = ("beat %g"):format(b.beat / TPB) } end
  options[#options + 1] = { "New BPM here", "add" }
  options[#options + 1] = { "Tap the tempo", tapTempo }
  options[#options + 1] = { "Offset", offset, note = ("%g ms"):format(doc.offset * 1000) }
  local chosen = Sh.pick("Tempo", options)
  if chosen == tapTempo or chosen == offset then
    chosen(ed)
  elseif chosen == "add" then
    local tick = ed.tick()
    if not editor.bpmFits(doc, tick) then return toast("A BPM change can't go there") end
    local bpm = kit.ask("BPM", editor.baseBpm(doc))
    if bpm and bpm > 0 then ed.commit("Add a BPM change", function(d) return editor.addBpm(d, tick, bpm, "beat") end) end
  elseif chosen then
    -- the first point stays at the start
    local actions = { { "Change it", "set" } }
    if chosen ~= doc.bpm[1] then
      actions[2], actions[3] = { "Move it to the playhead", "move" }, { "Delete it", "remove" }
    end
    local action = Sh.pick(("%g BPM"):format(chosen.bpm), actions)
    if action == "set" then
      local bpm = kit.ask("BPM", chosen.bpm)
      if bpm and bpm > 0 then ed.commit("Change a BPM", function(d) return editor.setBpm(d, chosen.id, bpm, "beat") end) end
    elseif action == "move" then
      local tick = ed.tick()
      if not editor.bpmFits(doc, tick, chosen.id) then return toast("A BPM change can't go there") end
      ed.commit("Move a BPM change", function(d) return editor.moveBpm(d, chosen.id, tick, "beat") end)
    elseif action == "remove" then
      ed.commit("Delete a BPM change", function(d) return editor.removeBpm(d, chosen.id, "beat") end)
    end
  end
end

-- the steps of the history: picking one undoes or redoes up to it
function Sh.history(ed)
  local h, options = ed.history, { { "Opened", 0, now = ed.history.at == 0 } }
  for i = math.max(1, #h - 13), #h do options[#options + 1] = { h[i], i, now = i == h.at } end
  local chosen = Sh.pick("History", options)
  if chosen then ed.step(chosen - h.at) end
end

return Sh
