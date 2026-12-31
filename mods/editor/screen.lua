-- the editing screen, over the level phigrospp.preview holds: the stage in the top left, a top bar, the song's timeline
-- and the tools under the stage, the lines and the lane of the one edited on the right. time goes up the lane past a
-- fixed playhead, its notes or the events of a layer (events.lua). every gesture is one step of the session, each step
-- bakes the lines it changed for the stage

local UE = CS.UnityEngine
local kit = phigrospp.ui
local editor, Pair, P = phigrospp.editor, require("pair"), require("projects")
local W, Sh, Fx, Ev = require("widgets"), require("sheets"), require("effects"), require("events")
local check = require("check")
local TPB, tempo, secOf, tickOf, snap, gridOf = editor.TPB, editor.tempo, editor.secOf, editor.tickOf, editor.snap,
  editor.gridOf

local afterTest = setting("After a test play", "start", { "start", "where it stopped", tab = "Editor" })

local RATES = { 1, 0.75, 0.5, 0.25 }
local TOOLS = { "Pointer", "Tap", "Drag", "Flick", "Hold", "Erase" }
local TYPE = { Tap = 1, Drag = 2, Hold = 3, Flick = 4 }
-- the steps across a line new and moved notes land on, by editor.X_GRIDS
local X_NAMES = { "X 1", "X 0.5", "X 0.25", "W/10", "W/20", "W/40" }
local TOP = 96 -- the top bar's height
local SONG = 30 -- the height of the whole song's bar, over the timeline
local SPAN = 10.5 -- the lane shows x from -SPAN to SPAN line units, the playfield's edges at EDGE
local EDGE = 0.5 / 0.05625
local NOTE_W = 989 / 8080 / 0.05625 -- a note's width in line units, as the game draws it
local HEAD = 0.2 -- where the playhead stays on the lane, from its bottom
local REACH = 34 -- how far from a note a finger still reaches it, in canvas units
local DRAG = 12 -- how far a finger goes before it drags

local WHITE, DIM, LIT = W.WHITE, W.DIM, W.LIT
local BAR, PANEL = { 0.04, 0.05, 0.07, 0.96 }, { 0, 0, 0, 0.8 }
local NOTES = { { 0.04, 0.76, 1, 1 }, { 0.94, 0.93, 0.41, 1 }, { 0.04, 0.76, 1, 1 }, { 0.99, 0.33, 0.38, 1 } }
local GRID = { [1] = { 1, 1, 1, 0.9 }, [2] = { 0.89, 0.27, 0.24, 0.8 }, [3] = { 0.7, 0.36, 0.88, 0.8 },
  [4] = { 0.31, 0.55, 0.96, 0.8 }, [6] = { 0.72, 0.6, 0.18, 0.8 }, [8] = { 0.96, 0.84, 0.24, 0.8 },
  [12] = { 0.54, 0.45, 0.13, 0.8 }, [16] = { 0.42, 0.23, 0.56, 0.8 }, [0] = { 0.47, 0.47, 0.47, 0.6 } }

local ed -- the screen open, nil outside of it

local S = {}

-- the line being edited, an empty one for a project without lines
local NONE = { notes = {} }
local function active()
  for i, line in ipairs(ed.doc.lines) do
    if line.id == ed.s.line then return line, i end
  end
  return NONE
end

-- the notes and events of the line edited by id, made again once the document or the line changed
local function index()
  local line = active()
  local key = ed.version .. " " .. (line.id or "")
  if ed.indexed == key then return end
  ed.indexed, ed.notes = key, {}
  for _, n in ipairs(line.notes) do ed.notes[n.id] = n end
  ed.events = Ev.index(line)
end

local function seconds(t) return ("%d:%04.1f"):format(t // 60, t % 60) end

-- the stage as the link's clock (web/src/player/clock.ts), which the screen's buttons move through the link. what it's
-- told runs at the frame's end in one preview(), which makes the notes again. without a stage it counts by itself, and
-- a test play is left to the game
local want = { at = 0, since = now(), run = false, rate = 1, silent = false }
local clock = {}
S.clock = clock

function clock.now()
  if ed and not want.dirty then return (phigrospp.preview()) end
  return want.run and want.at + (now() - want.since) * want.rate or want.at
end
function clock.playing() return want.run end
function clock.rate() return want.rate end

local function set(t, run, rate, silent)
  if ed and ed.testing then return end
  if ed then t = math.min(t, (select(2, phigrospp.preview()))) end
  want.at, want.since, want.run, want.rate, want.silent, want.dirty = math.max(0, t), now(), run, rate, silent, true
end
function clock.seek(t) set(t, want.run, want.rate, want.silent) end
function clock.play() set(clock.now(), true, want.rate, want.silent) end
function clock.pause() set(clock.now(), false, want.rate, want.silent) end
function clock.setRate(rate) set(clock.now(), want.run, rate, want.silent) end
function clock.setVolume(volume)
  if want.silent ~= (volume == 0) then set(clock.now(), want.run, want.rate, volume == 0) end
end

-- the stage takes what the clock was told, and the music's end stops it as a pause said there
local function stage()
  if want.dirty then
    want.dirty = false
    if want.run then phigrospp.preview(want.at, want.rate, want.silent) else phigrospp.preview(want.at) end
  elseif want.run and not select(3, phigrospp.preview()) then
    ed.link.transport({ playing = false })
  end
end

-- the stage gets lines baked again: the ones a step changed, one a frame, or all of them when what each line's bake
-- reads of the project changed (the lines, the bpm list). a chart with extras (Phira's features) is laid out whole
-- with them, as they're about the whole chart. the offset moves without any of it
local function shapeOf(doc)
  local parts = { editor.baseBpm(doc) }
  for _, b in ipairs(doc.bpm) do parts[#parts + 1] = b.beat .. ":" .. b.bpm end
  for _, line in ipairs(doc.lines) do parts[#parts + 1] = line.id end
  return table.concat(parts, " ")
end

local function rechart()
  if ed.offset ~= ed.doc.offset then
    ed.offset = ed.doc.offset
    phigrospp.offset(ed.offset)
  end
  if ed.s.busy() or next(ed.stale) == nil then return end
  local doc = ed.doc
  local json, extras = phigrospp.phc(editor.phc(doc))
  if extras or ed.extras or ed.stale.root then
    ed.shape, ed.stale, ed.extras = shapeOf(doc), {}, extras
    return phigrospp.rechart(json, nil, extras, ed.folder)
  end
  local id = next(ed.stale)
  ed.stale[id] = nil
  for i, line in ipairs(doc.lines) do
    if line.id == id then return phigrospp.rechart(editor.bake(doc, id), i - 1) end
  end
end

-- steps -------------------------------------------------------------------------------------------------------------

-- a step of fn(doc) -> ops, more, named in the history: returns what fn gave after its ops
local function commit(label, fn)
  local more
  ed.label = label
  ed.s.commit(function(d)
    local ops, made = fn(d)
    more = made
    return ops
  end)
  ed.label = nil
  return more
end

-- undoes (n below 0) or redoes n steps
local function step(n)
  for _ = 1, math.abs(n) do
    ed.stepping = n < 0 and -1 or 1
    if n < 0 then ed.s.undo() else ed.s.redo() end
  end
  ed.stepping = nil
end

local function selected() return ed.s.selected() end

-- the first selected note, or event with its track
local function first()
  index()
  for _, id in ipairs(selected()) do
    if ed.mode == "notes" and ed.notes[id] then return ed.notes[id] end
    if ed.mode == "events" and ed.events[id] then return ed.events[id].e, ed.events[id].track end
  end
end

-- the snapped tick of the playhead
local function playhead() return math.max(0, snap(tickOf(tempo(ed.doc.bpm), clock.now()), ed.divisor)) end

local function xGrid() return editor.X_GRIDS[ed.xgrid] end

local function onSelection(label, fn)
  return function()
    if #selected() == 0 then return end
    local ids = commit(label, function(d) return fn(d, selected()) end)
    if ids then ed.s.select(ids) end
  end
end

-- the selection a grid step earlier or later, from where its first note or event is
local function shift(dir)
  return function()
    local o = first()
    if not o then return end
    local from = o.beat or o.start
    local by = editor.step(from, ed.divisor, dir) - from
    commit("Move", function(d) return editor.move(d, selected(), by, 0) end)
  end
end

local function across(dir)
  return onSelection("Move", function(d, ids) return editor.move(d, ids, 0, dir * xGrid()) end)
end

local function remove() commit("Delete", function(d) return editor.remove(d, selected()) end) end

local function paste()
  if not (ed.clip and ed.s.line) then return toast("Copy notes or events first") end
  local tick, line = playhead(), ed.s.line
  local ids = commit("Paste", function(d) return editor.paste(d, ed.clip, tick, line) end)
  if ids then ed.s.select(ids) end
end

-- notes between two selected ones, of the first's type every grid step
local function fill()
  local ids = selected()
  if #ids ~= 2 then return toast("Fill goes between two notes: select two") end
  local n, divisor = first(), ed.divisor
  local made = commit("Fill", function(d) return editor.fill(d, ids[1], ids[2], divisor, n.type, 1) end)
  ed.s.select(made)
end

local function edit()
  local o, track = first()
  if not o then return end
  if track then return Sh.event(ed, o, track, selected()) end
  Sh.note(ed, o, selected())
end

local function selectAll()
  if not ed.s.line then return end
  index()
  local ids = {}
  for _, id in ipairs(editor.selectAll(ed.doc, ed.s.line)) do
    local e = ed.events[id]
    if ed.mode == "notes" and ed.notes[id] or ed.mode == "events" and e and Sh.value(e.e, "layer") == ed.layer then
      ids[#ids + 1] = id
    end
  end
  ed.s.select(ids)
end

local function copy() ed.clip = editor.copy(ed.doc, selected()) end

-- what the row under the tools does, by mode and whether there's a selection
local ACTIONS = {
  notes = {
    { { icon = "trash-2" }, remove },
    { { icon = "copy" }, copy },
    { { icon = "scissors" }, function() copy() remove() end },
    { "Flip", onSelection("Flip", editor.flipSide) },
    { "Mirror", onSelection("Mirror", editor.mirror) },
    { "Twin", onSelection("Twin", editor.twin) },
    { "Fill", fill },
    { "Snap", onSelection("Snap", function(d, ids) return editor.quantize(d, ids, ed.divisor) end) },
    { "Edit", edit },
    { { icon = "chevron-left" }, across(-1) },
    { { icon = "chevron-right" }, across(1) },
    { { icon = "chevron-down" }, shift(-1) },
    { { icon = "chevron-up" }, shift(1) },
  },
  events = {
    { { icon = "trash-2" }, remove },
    { { icon = "copy" }, copy },
    { { icon = "scissors" }, function() copy() remove() end },
    { "Snap", onSelection("Snap", function(d, ids) return editor.quantize(d, ids, ed.divisor) end) },
    { "Edit", edit },
    { { icon = "chevron-down" }, shift(-1) },
    { { icon = "chevron-up" }, shift(1) },
  },
}

local function selectType(type)
  return function()
    if ed.s.line then ed.s.select(editor.selectType(ed.doc, ed.s.line, type)) end
  end
end

local IDLE = {
  notes = {
    { "Select all", selectAll },
    { "Taps", selectType(1) },
    { "Drags", selectType(2) },
    { "Holds", selectType(3) },
    { "Flicks", selectType(4) },
    { "Paste", paste },
    { X_NAMES[2], function() ed.xgrid = ed.xgrid % #editor.X_GRIDS + 1 end },
  },
  events = {
    { "Select all", selectAll },
    { "Paste", paste },
  },
}

-- played from the start once it's at its end
local function play()
  local t, length = phigrospp.preview()
  ed.link.transport({ playing = not want.run, at = not want.run and t >= length - 0.05 and 0 or nil })
end

-- a real play from two seconds before the playhead at the rate of the song, the editor back when it's paused or the
-- music ends. the browser follows it
local function test()
  ed.flush()
  local t = clock.now()
  ed.testing, want.dirty = { from = t, rate = want.rate }, false
  ed.canvas.gameObject:SetActive(false)
  phigrospp.viewport()
  phigrospp.preview(math.max(0, t - 2))
  phigrospp.preview(false)
  ed.link.transport({ playing = true, rate = 1, test = true })
end

local function untest()
  local t = afterTest() == "start" and ed.testing.from or clock.now()
  local rate = ed.testing.rate
  ed.testing = nil
  ed.canvas.gameObject:SetActive(true)
  phigrospp.viewport(ed.viewport)
  ed.link.transport({ playing = false, at = t, rate = rate, test = false })
end

-- lines --------------------------------------------------------------------------------------------------------------

local function addLine(like)
  local tick = playhead()
  local id = commit("Add a line", function(d) return editor.addLine(d, like, tick) end)
  ed.s.select({}, id)
end

local function lineMenu()
  local line, i = active()
  if not line.id then return addLine() end
  local options = { { "Edit it", "edit" } }
  if i > 1 then options[#options + 1] = { "Move it earlier", "earlier" } end
  if i < #ed.doc.lines then options[#options + 1] = { "Move it later", "later" } end
  options[#options + 1] = { "New line where it is", "like" }
  options[#options + 1] = { "New line", "new" }
  options[#options + 1] = { "Delete it", "delete" }
  local chosen = Sh.pick((line.name or "") ~= "" and line.name or ("Line %d"):format(i), options)
  if chosen == "edit" then
    Sh.line(ed, line, i)
  elseif chosen == "earlier" or chosen == "later" then
    local to = chosen == "earlier" and i - 1 or i + 1
    commit("Move a line", function(d) return editor.reorder(d, line.id, to) end)
  elseif chosen == "like" then
    addLine(line.id)
  elseif chosen == "new" then
    addLine()
  elseif chosen == "delete" and kit.confirm({ title = ("Delete line %d"):format(i), yes = "Delete", danger = true,
    message = "Its notes and events go with it." }) then
    commit("Delete a line", function(d) return editor.removeLine(d, line.id) end)
  end
end

local function nextLine(by)
  return function()
    local _, i = active()
    local lines = ed.doc.lines
    if not i then return end
    local to = lines[(i - 1 + by) % #lines + 1]
    ed.s.select({}, to.id)
  end
end

-- the menu of the top bar
local function menu()
  local chosen = Sh.pick("Editor", { { "Tempo", Sh.tempo }, { "Stage", Sh.stage }, { "Effects and videos", Fx.open },
    { "History", Sh.history }, { "Check", check }, { "Export a .pez", "export" } })
  if chosen == "export" then
    ed.flush()
    return toast(("%s is in the exports folder of phigros++"):format(P.exportPez(ed.doc)))
  end
  if chosen then chosen(ed) end
end

-- the lane -----------------------------------------------------------------------------------------------------------

-- the lane's axes this frame: y of a time and time of a y, x of a line unit and back
local function axes()
  local l = ed.lane
  local head = l.h * HEAD
  return {
    y = function(sec) return head + (sec - ed.t) * ed.zoom end,
    sec = function(y) return ed.t + (y - head) / ed.zoom end,
    x = function(x) return l.w / 2 + x * l.ux end,
    unit = function(x) return (x - l.w / 2) / l.ux end,
  }
end

local function tickAt(sec) return math.max(0, snap(tickOf(ed.marks, sec), ed.divisor)) end
local function xAt(x) return editor.snapX(x, xGrid()) end

-- the note of the edited line under a point, and whether it's the end of the one hold selected alone
local function pick(x, y)
  local a, line = axes(), active()
  if not line.id then return end
  index()
  local tick = tickOf(ed.marks, a.sec(y))
  local reach = math.max(1, tickOf(ed.marks, a.sec(y + REACH)) - tick)
  local id = editor.pick(line, tick, a.unit(x), reach, REACH / ed.lane.ux + NOTE_W / 2)
  local n = id and ed.notes[id]
  if not n then return end
  local ny = a.y(secOf(ed.marks, n.beat))
  local top = n.type == 3 and a.y(secOf(ed.marks, n.beat + n.hold)) or ny
  return { n = n, ["end"] = #selected() == 1 and n.type == 3 and ed.s.selection[n.id] and y > (top + ny) / 2 }
end

local function far(g, x, y) return math.abs(x - g.x) > DRAG or math.abs(y - g.y) > DRAG end

-- what the events view is given of the screen
local H = { axes = axes, tickAt = tickAt, active = active, selected = selected, far = far, REACH = REACH }

-- a new note of the tool at a point, a hold drawn from where it started
local function placing(g, x, y)
  local a, beat = axes(), tickAt(axes().sec(y))
  local at = { id = g.id, type = g.type, beat = beat, x = xAt(a.unit(x)), above = ed.above }
  if g.type == 3 then
    at.beat, at.x = g.beat, g.at
    at.hold = beat > g.beat and beat - g.beat or editor.HOLD
  end
  ed.s.preview(function(d) return editor.placeNote(d, ed.s.line, at) end)
end

local function erasing(g, x, y)
  local hit = pick(x, y)
  if not hit or g.gone[hit.n.id] then return end
  g.gone[hit.n.id], g.ids[#g.ids + 1] = true, hit.n.id
  ed.s.preview(function(d) return editor.remove(d, g.ids) end)
end

-- a finger on the notes
local notes = {}

function notes.began(x, y)
  local a, tool = axes(), ed.tool
  local g = { x = x, y = y, sec = a.sec(y), unit = a.unit(x), at0 = now() }
  if tool == "Erase" then
    g.kind, g.ids, g.gone = "erase", {}, {}
    erasing(g, x, y)
    return g
  end
  if TYPE[tool] then
    g.kind, g.id, g.type = "place", editor.newId(), TYPE[tool]
    g.beat, g.at = tickAt(g.sec), xAt(g.unit)
    placing(g, x, y)
    return g
  end
  local hit = pick(x, y)
  if not hit then
    g.kind = "box"
    return g
  end
  local ids = ed.s.selection[hit.n.id] and selected() or { hit.n.id }
  ed.s.select(ids)
  -- the note as it was: previews change the document's own in place
  g.kind, g.note, g.ids = hit["end"] and "end" or "move", { id = hit.n.id, beat = hit.n.beat, x = hit.n.x }, ids
  return g
end

function notes.moved(x, y, g)
  local a = axes()
  g.moved = g.moved or far(g, x, y)
  if g.kind == "erase" then return erasing(g, x, y) end
  if g.kind == "place" then return placing(g, x, y) end
  if g.kind == "end" then
    local tick = tickAt(a.sec(y))
    return ed.s.preview(function(d) return editor.setHold(d, g.note.id, tick - g.note.beat) end)
  end
  if not g.moved then return end
  if g.kind == "move" then
    local beat = tickAt(secOf(ed.marks, g.note.beat) + a.sec(y) - g.sec)
    local dx = xAt(g.note.x + a.unit(x) - g.unit) - g.note.x
    return ed.s.preview(function(d) return editor.move(d, g.ids, beat - g.note.beat, dx) end)
  end
  local t0, t1 = tickOf(ed.marks, math.min(g.sec, a.sec(y))), tickOf(ed.marks, math.max(g.sec, a.sec(y)))
  local x0, x1 = math.min(g.unit, a.unit(x)), math.max(g.unit, a.unit(x))
  ed.s.select(editor.notesIn(active(), t0, t1, x0, x1))
  g.box = { x = math.min(g.x, x), y = math.min(g.y, y), w = math.abs(x - g.x), h = math.abs(y - g.y) }
end

function notes.ended(x, y, g)
  notes.moved(x, y, g)
  if g.kind == "move" and not g.moved then return ed.s.select({ g.note.id }) end
  if g.kind == "box" then
    if not g.moved and not g.pasted then ed.s.select({}) end
    return
  end
  ed.label = ({ erase = "Erase notes", place = "Add a note", ["end"] = "Change a hold's length", move = "Move" })[g.kind]
  ed.s.commit()
  ed.label = nil
end

-- a long press on empty space pastes there
local function pressing()
  local g = ed.gesture
  if not g or g.kind ~= "box" or g.moved or g.pasted or not ed.clip or now() - g.at0 < 0.5 then return end
  g.pasted = true
  local tick, line = tickAt(g.sec), ed.s.line
  ed.s.select(commit("Paste", function(d) return editor.paste(d, ed.clip, tick, line) end) or {})
end

-- the playhead dragged to `at` seconds: the lane follows at once, the stage (slower to lay out) five times a second
local function scrub(at)
  ed.scrub = math.max(0, math.min(at, ed.length))
  if now() - (ed.scrubbed or 0) < 0.2 then return end
  ed.scrubbed = now()
  ed.link.transport({ at = ed.scrub })
end

local function scrubbed()
  if ed.scrub then ed.link.transport({ at = ed.scrub }) end
  ed.scrub = nil
end

-- the two fingers on the lane, when there are two
local function two()
  local p, q = nil, nil
  for _, f in pairs(ed.fingers) do
    if p then q = f break end
    p = f
  end
  return p, q
end

local function apart(p, q) return math.max(1, math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2)) end

-- fingers on the lane: one edits the notes or the events, a second pinches it, which zooms around the time between
-- them and moves it with them
local lane = {}

function lane.began(x, y, finger)
  ed.fingers[finger] = { x = x, y = y }
  if ed.pinch or ed.testing or not ed.s.line then return end
  local p, q = two()
  if q then
    if ed.gesture and ed.s.busy() then ed.s.cancel() end
    ed.gesture = nil
    ed.pinch = { d = apart(p, q), zoom = ed.zoom, t = ed.t, mid = (p.y + q.y) / 2 }
    return
  end
  if want.run then ed.link.transport({ playing = false }) end
  local view = ed.mode == "events" and Ev.began(ed, H, x, y) or notes.began(x, y)
  view.finger, ed.gesture = finger, view
end

function lane.moved(x, y, finger)
  local f = ed.fingers[finger]
  f.x, f.y = x, y
  local pinch = ed.pinch
  if pinch then
    local p, q = two()
    if not q then return end
    local head = ed.lane.h * HEAD
    ed.zoom = math.max(60, math.min(2000, pinch.zoom * apart(p, q) / pinch.d))
    return scrub(pinch.t + (pinch.mid - head) / pinch.zoom - ((p.y + q.y) / 2 - head) / ed.zoom)
  end
  local g = ed.gesture
  if not g or g.finger ~= finger then return end
  if ed.mode == "events" then Ev.moved(ed, H, x, y, g) else notes.moved(x, y, g) end
end

function lane.ended(x, y, finger)
  ed.fingers[finger] = nil
  if ed.pinch then
    if next(ed.fingers) then return end
    ed.pinch = nil
    return scrubbed()
  end
  local g = ed.gesture
  if not g or g.finger ~= finger then return end
  ed.gesture = nil
  if ed.mode == "events" then Ev.ended(ed, H, x, y, g) else notes.ended(x, y, g) end
end

local function drawNotes(a, line, from, to)
  local l = ed.lane
  local w, lone = NOTE_W * l.ux, #selected() == 1
  for _, id in ipairs(line.id and editor.notesIn(line, from, to, -math.huge, math.huge) or {}) do
    local n = ed.notes[id]
    local x, y = a.x(n.x), a.y(secOf(ed.marks, n.beat))
    local colour, chosen = NOTES[n.type], ed.s.selection[n.id]
    if not n.above or n.fake then colour = { colour[1], colour[2], colour[3], 0.45 } end
    if n.type == 3 then
      local top = a.y(secOf(ed.marks, n.beat + n.hold))
      if chosen then l.marks.put(x, (y + top) / 2, w * 0.8 + 8, top - y + 8, LIT) end
      l.bodies.put(x, (y + top) / 2, w * 0.8, top - y, { colour[1], colour[2], colour[3], colour[4] * 0.5 })
      if chosen and lone then l.marks.put(x, top, w * 0.6, 10, WHITE) end -- its end, to drag
    end
    if chosen then l.marks.put(x, y, w + 10, 22, LIT) end
    l.heads.put(x, y, w, 12, colour)
  end
  l.marks.done()
  l.bodies.done()
  l.heads.done()
end

local function drawLane()
  local l, a, line = ed.lane, axes(), active()
  index()
  local from, to = tickOf(ed.marks, a.sec(-20)), tickOf(ed.marks, a.sec(l.h + 20))
  -- the grid's lines, beats only when they'd be closer than 8 units
  local size = TPB // ed.divisor
  if secOf(ed.marks, from + size) - secOf(ed.marks, from) < 8 / ed.zoom then size = TPB end
  for tick = math.max(0, (from // size + 1) * size), to, size do
    local grid = gridOf(tick)
    l.grid.put(l.w / 2, a.y(secOf(ed.marks, tick)), l.w, grid == 1 and 3 or 1.5, GRID[grid] or GRID[0])
  end
  l.grid.done()
  local events = ed.mode == "events"
  l.notes:SetActive(not events)
  ed.ev.group:SetActive(events)
  if events then Ev.draw(ed, a, line, from, to) else drawNotes(a, line, from, to) end
  local box = ed.gesture and ed.gesture.box
  if box then l.box.put(box.x + box.w / 2, box.y + box.h / 2, box.w, box.h, { LIT[1], LIT[2], LIT[3], 0.2 }) end
  l.box.done()
end

-- moves the playhead to a beat typed, from the clock
local function askBeat()
  local beat = kit.ask("Beat", tonumber(("%.3f"):format(tickOf(ed.marks, ed.t) / TPB)))
  if beat then ed.link.transport({ at = secOf(ed.marks, beat * TPB) }) end
end

-- the timeline: beats across, the playhead in the middle, and over them the whole song with its bpm points
local function drawTimeline()
  local tl = ed.timeline
  local half = tl.w / 2 / ed.zoom
  local from, to = math.max(0, tickOf(ed.marks, ed.t - half)), tickOf(ed.marks, ed.t + half)
  for beat = math.ceil(from / TPB), to // TPB do
    local bar = beat % ed.doc.meta.bar == 0
    tl.ticks.put(tl.w / 2 + (secOf(ed.marks, beat * TPB) - ed.t) * ed.zoom, tl.h / 2, bar and 3 or 2,
      bar and tl.h * 0.7 or tl.h * 0.35, bar and WHITE or DIM)
  end
  tl.ticks.done()
  for _, mark in ipairs(ed.marks) do tl.song.put(mark.sec / ed.length * tl.w, tl.h + SONG / 2, 3, SONG, LIT) end
  tl.song.put(ed.t / ed.length * tl.w, tl.h + SONG / 2, 6, SONG, WHITE)
  tl.song.done()
end

-- building ---------------------------------------------------------------------------------------------------------

-- rows of buttons under the tools, one shown at a time: { group, buttons } by name
local function rows(canvas, y, w, h)
  local made = {}
  for _, kind in ipairs({ { "notes", ACTIONS.notes }, { "events", ACTIONS.events }, { "notes-idle", IDLE.notes },
    { "events-idle", IDLE.events } }) do
    local group = kit.group(canvas, "editor-actions")
    made[kind[1]] = { group = group.gameObject, buttons = W.row(group, 10, y, w, h, kind[2]) }
  end
  return made
end

local function build()
  local canvas, width = kit.screen("editor", 100)
  local height = 1080
  local s = width / height > 1.8 and 0.55 or 0.62 -- a phone's stage is smaller, it's wider than high
  local stageW, stageH = width * s, height * s
  local low = height - TOP - stageH -- the strip under the stage
  ed.canvas, ed.viewport = canvas, { 0, low / height, s, s }
  ed.font = kit.scoreFont()
  W.font = ed.font
  phigrospp.viewport(ed.viewport)

  -- the top bar
  kit.rect(canvas, "editor-top", { 0, height - TOP }, { width, TOP }, BAR, { 0, 0 })
  local y, h = height - TOP / 2, TOP - 16
  W.button(canvas, 8, y, 110, h, { icon = "arrow-left" }, function() S.leave() end)
  ed.title = kit.text(canvas, "editor-title", ed.font, { 140, y }, { 0, 0 }, 36, 3, { 0, 0.5 }) -- MiddleLeft
  ed.dot = kit.rect(canvas, "editor-dot", { 0, y }, { 14, 14 }, WHITE, { 0, 0.5 })
  local right = width - 8
  local function top(w, label, fn)
    right = right - w
    local b = W.button(canvas, right, y, w, h, label, fn)
    right = right - 8
    return b
  end
  ed.snap = top(110, "1/4", function() ed.divisor = W.cycle(editor.DIVISORS, ed.divisor) end)
  top(140, "Test", test)
  ed.rateButton = top(130, "100%", function() ed.link.transport({ rate = W.cycle(RATES, want.rate) }) end)
  ed.play = top(110, { icon = "play" }, play)
  ed.redo = top(110, { icon = "redo-2" }, function() step(1) end)
  ed.undo = top(110, { icon = "undo-2" }, function() step(-1) end)
  ed.pair = top(240, "Pair", function() Pair.open(canvas, width, ed.font, ed.link) end)
  top(110, { icon = "menu" }, menu)
  ed.modeButton = top(150, "Events", function()
    ed.mode = ed.mode == "notes" and "events" or "notes"
    ed.tool = "Pointer"
    ed.s.select({})
  end)
  -- the title takes what the buttons leave, a long one is cut
  ed.room = right - 140 - 30
  ed.title.transform.sizeDelta, ed.title.horizontalOverflow, ed.title.verticalOverflow = { ed.room, 44 }, 0, 0

  -- under the stage: the timeline and the zoom, the tools, the selection's actions
  kit.rect(canvas, "editor-low", { 0, 0 }, { stageW, low }, BAR, { 0, 0 })
  local rh, gap = math.min(96, (low - 40) / 3), 10
  local ty = low - 10 - rh / 2
  local zoomW = 100
  local tl = { w = stageW - 2 * zoomW - 3 * gap - 10, h = rh - SONG }
  local area = kit.rect(canvas, "editor-timeline", { 10, ty }, { tl.w, rh }, PANEL, { 0, 0.5 })
  area.gameObject:AddComponent(UE.UI.RectMask2D)
  tl.ticks = W.pool(area.transform, "editor-tick")
  kit.rect(area.transform, "editor-timeline-head", { tl.w / 2, tl.h / 2 }, { 3, tl.h }, LIT, { 0.5, 0.5 })
  local plate = kit.rect(area.transform, "editor-clock-plate", { 0, tl.h / 2 }, { 210, tl.h }, { 0, 0, 0, 1 }, { 0, 0.5 })
  ed.clock = kit.text(area.transform, "editor-clock", ed.font, { 12, tl.h / 2 }, { 0, 0 }, 26, 3, { 0, 0.5 })
  ed.clock.color = DIM
  local song = kit.rect(area.transform, "editor-song", { 0, tl.h }, { tl.w, SONG }, W.FAINT, { 0, 0 })
  tl.song = W.pool(area.transform, "editor-song-mark")
  ed.timeline = tl
  kit.touch(area, {
    began = function(x)
      tl.from, tl.t0 = x, clock.now()
      ed.link.transport({ playing = false })
    end,
    moved = function(x) scrub(tl.t0 - (x - tl.from) / ed.zoom) end,
    ended = scrubbed,
  })
  local function seek(x) scrub(x / tl.w * ed.length) end
  kit.touch(song, {
    began = function(x)
      ed.link.transport({ playing = false })
      seek(x)
    end,
    moved = seek,
    ended = scrubbed,
  })
  kit.touch(plate, {}) -- its fingers don't drag the timeline
  kit.tappable(plate, askBeat)
  W.row(canvas, 20 + tl.w, ty, 2 * zoomW + gap, rh, {
    { { icon = "minus" }, function() ed.zoom = math.max(60, ed.zoom / 1.25) end },
    { { icon = "plus" }, function() ed.zoom = math.min(2000, ed.zoom * 1.25) end },
  })
  local tools = {}
  for i, tool in ipairs(TOOLS) do tools[i] = { tool, function() ed.tool = tool end } end
  tools[#tools + 1] = { "Above", function() ed.above = not ed.above end }
  local group = kit.group(canvas, "editor-tools")
  ed.tools = { group = group.gameObject, buttons = W.row(group, 10, ty - rh - gap, stageW - 20, rh, tools) }
  local layers = { { "Pointer", function() ed.tool = "Pointer" end }, { "Erase", function() ed.tool = "Erase" end } }
  for layer = 0, editor.LAYERS - 1 do
    layers[#layers + 1] = { "Layer " .. layer, function() ed.layer = layer end }
  end
  group = kit.group(canvas, "editor-layers")
  ed.layers = { group = group.gameObject, buttons = W.row(group, 10, ty - rh - gap, stageW - 20, rh, layers) }
  ed.actions = rows(canvas, ty - 2 * (rh + gap), stageW - 20, rh)

  -- the column of the lines, the lane under the line's bar
  local c = { x = stageW, w = width - stageW, top = height - TOP }
  kit.rect(canvas, "editor-column", { c.x, 0 }, { c.w, c.top }, BAR, { 0, 0 })
  local size = 76
  local by = c.top - size / 2 - 8
  W.button(canvas, c.x + 8, by, size, size, { icon = "chevron-left" }, nextLine(-1))
  ed.lineButton = W.button(canvas, c.x + size + 16, by, c.w - 2 * size - 40, size, "Line", lineMenu)
  W.button(canvas, c.x + c.w - size - 8, by, size, size, { icon = "chevron-right" }, nextLine(1))
  local l = { w = c.w - 16, h = c.top - 108 }
  l.ux = l.w / (2 * SPAN)
  local box = kit.rect(canvas, "editor-lane", { c.x + 8, 8 }, { l.w, l.h }, PANEL, { 0, 0 })
  box.gameObject:AddComponent(UE.UI.RectMask2D)
  local t = box.transform
  l.grid = W.pool(t, "editor-grid")
  local notesGroup = kit.group(t, "editor-notes")
  l.notes = notesGroup.gameObject
  kit.rect(notesGroup, "editor-lane-middle", { l.w / 2, l.h / 2 }, { 1.5, l.h }, { 1, 1, 1, 0.12 }, { 0.5, 0.5 })
  for _, side in ipairs({ -1, 1 }) do
    local x = l.w / 2 + side * EDGE * l.ux
    kit.rect(notesGroup, "editor-lane-edge", { x, l.h / 2 }, { 1.5, l.h }, { 1, 1, 1, 0.35 }, { 0.5, 0.5 })
  end
  l.bodies, l.marks, l.heads = W.pool(notesGroup, "editor-body"), W.pool(notesGroup, "editor-mark"),
    W.pool(notesGroup, "editor-note")
  ed.lane = l
  Ev.build(ed, t, l)
  l.box = W.pool(t, "editor-box")
  kit.rect(t, "editor-lane-head", { l.w / 2, l.h * HEAD }, { l.w, 3 }, LIT, { 0.5, 0.5 })
  kit.touch(box, lane)
end

-- each frame ---------------------------------------------------------------------------------------------------------

local function light(row, lit)
  for i, b in ipairs(row.buttons) do b.light(lit(i)) end
end

-- everything is drawn again only when something it shows changed
local function draw()
  local t, length = phigrospp.preview()
  t = ed.scrub or t
  local box = ed.gesture and ed.gesture.box
  local pair = Pair.label(ed.link.state())
  local line, i = active()
  local name = line.id and ((line.name or "") ~= "" and line.name or ("Line %d"):format(i)) .. (" (%d of %d)"):format(i,
    #ed.doc.lines) or "New line"
  local key = ("%.5f %s %g %d %g %d %s %s %s %s %s %s %d %d %s %d"):format(t, want.run, want.rate, ed.divisor, ed.zoom,
    ed.version, ed.tool, ed.above, ed.o.unsaved, box and box.w .. box.h or "", pair, ed.mode, ed.layer, ed.xgrid, name,
    ed.history.at)
  pressing()
  if key == ed.key then return end
  ed.key, ed.t, ed.length = key, t, length
  ed.marks = tempo(ed.doc.bpm)
  local m = ed.doc.meta
  ed.title.text = m.title ~= "" and m.title or "Untitled"
  local after = 140 + math.min(ed.title.preferredWidth, ed.room) + 16
  ed.dot.transform.anchoredPosition = { after, ed.dot.transform.anchoredPosition.y }
  ed.dot.enabled = ed.o.unsaved == true
  ed.clock.text = seconds(t) .. " / " .. seconds(length)
  ed.play.icon.sprite = kit.icon(want.run and "pause" or "play")
  ed.rateButton.text.text = ("%d%%"):format(want.rate * 100)
  ed.pair.text.text = pair
  ed.snap.text.text = "1/" .. ed.divisor
  ed.lineButton.text.text = name
  ed.modeButton.text.text = ed.mode == "notes" and "Events" or "Notes"
  ed.undo.light(false, not ed.s.canUndo())
  ed.redo.light(false, not ed.s.canRedo())
  local events = ed.mode == "events"
  ed.tools.group:SetActive(not events)
  ed.layers.group:SetActive(events)
  light(ed.tools, function(k) return TOOLS[k] == ed.tool end)
  ed.tools.buttons[#TOOLS + 1].text.text = ed.above and "Above" or "Under"
  light(ed.layers, function(k)
    return k == 1 and ed.tool == "Pointer" or k == 2 and ed.tool == "Erase" or k - 3 == ed.layer
  end)
  local shown = ed.mode .. (next(ed.s.selection) and "" or "-idle")
  for kind, row in pairs(ed.actions) do row.group:SetActive(kind == shown) end
  ed.actions["notes-idle"].buttons[#IDLE.notes].text.text = X_NAMES[ed.xgrid]
  drawTimeline()
  drawLane()
end

on("update", function()
  if not ed or scene() ~= "Level" then return end
  if ed.testing then
    local t, length = phigrospp.preview()
    if t >= length - 0.1 then untest() end
    return
  end
  stage()
  rechart()
  draw()
end)

-- the game pauses a test play from its button, and a preview when the app goes away
on("pause", function()
  if not ed then return end
  after(0, function()
    if ed and ed.testing then untest() elseif ed then ed.link.transport({ playing = false }) end
  end)
end)

-- opening and leaving ------------------------------------------------------------------------------------------------

-- the level of the open project started (o of init.lua): the screen comes over it. e has its link, flush() to save it
-- and committed(ops) for each step
function S.open(o, left, e)
  local doc = o.doc
  -- the selection keeps the notes and events still on the line edited
  local function changed(dirty)
    ed.version = ed.version + 1
    for id in pairs(dirty) do ed.stale[id] = true end
    -- the document's root, which its effects and stage make stale too, stands for every line
    if shapeOf(ed.doc) ~= ed.shape then ed.stale.root = true end
    -- the browser deleted the last line under a finger
    if not ed.s.line and ed.gesture then
      ed.gesture = nil
      ed.s.cancel()
    end
    local here = {}
    for _, id in ipairs(ed.s.line and editor.selectAll(ed.doc, ed.s.line) or {}) do here[id] = true end
    for id in pairs(ed.s.selection) do
      if not here[id] then ed.s.selection[id] = nil end
    end
  end
  -- each step named in the history, undone and redone as the session does it
  local function heard(ops)
    local h = ed.history
    if ed.stepping then
      h.at = h.at + ed.stepping
    else
      for k = #h, h.at + 1, -1 do h[k] = nil end
      h.at = h.at + 1
      h[h.at] = ed.label or "Edit"
    end
    e.committed(ops)
  end
  ed = { o = o, doc = doc, stale = {}, shape = shapeOf(doc), t = 0, length = 0, divisor = 4, zoom = 300,
    tool = "Pointer", above = true, left = left, version = 0, mode = "notes", layer = 0, xgrid = 2, fingers = {},
    history = { at = 0 }, link = e.link, flush = e.flush, changed = changed, heard = heard,
    folder = P.dir(doc.id):sub(1, -2), commit = commit, tick = playhead, step = step, marks = tempo(doc.bpm),
    song = clock, toggle = play }
  ed.s = editor.session(doc, changed, heard)
  build()
  -- a linked stage takes the playback as it is, an unlinked one starts paused at 0
  want.dirty = true
  if ed.link.state().sync == "idle" then ed.link.transport({ playing = false, at = 0 }) end
end

-- back to the list of projects, saved
function S.leave()
  if want.run then ed.link.transport({ playing = false }) end
  ed.flush()
  ed.canvas.gameObject:SetActive(false) -- no tap reaches it while the level breaks
  phigrospp.viewport()
  ed.left()
  ed = nil
  phigrospp.leave("ChapterSelector")
end

function S.doc() return ed and ed.doc end
function S.busy() return ed ~= nil and ed.s.busy() end
function S.remote(ops) ed.s.remote(ops) end

-- the document the link replaced, outside the history
function S.replace(doc)
  ed.doc = doc
  ed.s = editor.session(doc, ed.changed, ed.heard)
  ed.stale, ed.history = { root = true }, { at = 0 }
  ed.version = ed.version + 1
end

-- a file of the project came through the link: the stage shows it once laid out again
function S.filed()
  if ed then ed.stale.root = true end
end

on("leave", function()
  if ed then ed.flush() end
  ed = nil
end)

return S
