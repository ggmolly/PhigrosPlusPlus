-- the events view, in place of the lane's notes: a column a track of the layer edited, time going up as on the lane.
-- a tap makes an event of a beat (a drag makes it as long), an event is moved by its middle and lengthened by its
-- ends, and a tap on the one selected opens its sheet. `H` is what the screen shares with it

local UE = CS.UnityEngine
local kit = phigrospp.ui
local editor, W, Sh = phigrospp.editor, require("widgets"), require("sheets")
local TPB, secOf, tickOf = editor.TPB, editor.secOf, editor.tickOf

-- what layer 0 shows: the layered tracks and those of one layer that have a way to be edited here
local FIRST = { "x", "y", "rotate", "alpha", "speed", "scaleX", "scaleY", "color", "text" }
local NAMES = { x = "X", y = "Y", rotate = "Angle", alpha = "Opacity", speed = "Speed", scaleX = "Scale X",
  scaleY = "Scale Y", color = "Colour", text = "Text" }
local COLOURS = { x = { 0.94, 0.42, 0.42, 1 }, y = { 0.42, 0.85, 0.52, 1 }, rotate = { 0.98, 0.78, 0.33, 1 },
  alpha = { 0.85, 0.85, 0.85, 1 }, speed = { 0.45, 0.65, 0.98, 1 }, scaleX = { 0.82, 0.5, 0.95, 1 },
  scaleY = { 0.62, 0.45, 0.9, 1 }, color = { 1, 0.55, 0.8, 1 }, text = { 0.4, 0.9, 0.9, 1 } }

local Ev = {}

function Ev.tracks(layer) return layer == 0 and FIRST or editor.LAYERED end

-- the view's parts in the lane `l` (its transform t), hidden until shown
function Ev.build(ed, t, l)
  local group = kit.group(t, "editor-events")
  ed.ev = { group = group.gameObject, columns = W.pool(group, "editor-event-column"),
    marks = W.pool(group, "editor-event-mark"), bodies = W.pool(group, "editor-event"), parent = group, l = l }
end

-- the column names of the layer shown, made again when it changes
local function names(ed, tracks)
  local v = ed.ev
  if v.layer == ed.layer then return end
  v.layer = ed.layer
  if v.names then UE.Object.Destroy(v.names.gameObject) end
  v.names = kit.group(v.parent, "editor-event-names")
  local w = v.l.w / #tracks
  for i, track in ipairs(tracks) do
    local text = kit.text(v.names, "editor-event-name", W.font, { (i - 0.5) * w, v.l.h - 20 }, { 0, 0 },
      math.min(24, w / 4), 4, { 0.5, 0.5 }) -- MiddleCenter
    text.text, text.color = NAMES[track], W.DIM
  end
end

-- by id, the events of the line edited with their track, made again when the document changes
function Ev.index(line)
  local index = {}
  for _, track in ipairs(FIRST) do
    for _, e in ipairs(line[track] or {}) do index[e.id] = { e = e, track = track } end
  end
  return index
end

-- the events of the layer from tick `from` to `to`, in their columns
function Ev.draw(ed, a, line, from, to)
  local v, l, tracks = ed.ev, ed.ev.l, Ev.tracks(ed.layer)
  local w, column = l.w / #tracks, {}
  names(ed, tracks)
  for i, track in ipairs(tracks) do
    column[track] = i
    if i > 1 then v.columns.put((i - 1) * w, l.h / 2, 1.5, l.h, { 1, 1, 1, 0.12 }) end
  end
  v.columns.done()
  for _, id in ipairs(line.id and editor.eventsIn(ed.doc, line.id, from, to) or {}) do
    local found = ed.events[id]
    local i = found and column[found.track]
    if i and Sh.value(found.e, "layer") == ed.layer then
      local e = found.e
      local y0, y1 = a.y(secOf(ed.marks, e.start)), a.y(secOf(ed.marks, e["end"]))
      local x, h = (i - 0.5) * w, math.max(8, y1 - y0)
      if ed.s.selection[id] then v.marks.put(x, y0 + h / 2, w * 0.8 + 8, h + 8, W.LIT) end
      local c = COLOURS[found.track]
      v.bodies.put(x, y0 + h / 2, w * 0.8, h, { c[1], c[2], c[3], 0.7 })
    end
  end
  v.marks.done()
  v.bodies.done()
end

-- the event of the layer under a point and its track, nil when there's none
local function hit(ed, H, x, y)
  local a, line, tracks = H.axes(), H.active(), Ev.tracks(ed.layer)
  local track = tracks[math.max(1, math.min(#tracks, math.floor(x / (ed.ev.l.w / #tracks)) + 1))]
  for _, dy in ipairs({ 0, -H.REACH, H.REACH }) do
    local id = editor.eventAt(line, track, ed.layer, tickOf(ed.marks, a.sec(y + dy)))
    if id then return id, track end
  end
  return nil, track
end

function Ev.began(ed, H, x, y)
  local a = H.axes()
  local g = { x = x, y = y, sec = a.sec(y) }
  local id, track = hit(ed, H, x, y)
  g.track = track
  if ed.tool == "Erase" then
    g.kind, g.ids = "erase", {}
    return Ev.moved(ed, H, x, y, g)
  end
  if not id then
    g.kind, g.id, g.start = "make", editor.newId(), H.tickAt(g.sec)
    local line = ed.s.line
    ed.s.preview(function(d) return editor.makeEvent(d, line, track, ed.layer, g.start, g.start + TPB, g.id) end)
    return g
  end
  local e, lone = ed.events[id].e, ed.s.selection[id] and #H.selected() == 1
  local y0, y1 = a.y(secOf(ed.marks, e.start)), a.y(secOf(ed.marks, e["end"]))
  g.event, g.lone = { id = id, start = e.start, ["end"] = e["end"] }, lone
  if lone and y1 - y0 > 2 * H.REACH and math.abs(y - y1) < H.REACH then
    g.kind = "end"
  elseif lone and y1 - y0 > 2 * H.REACH and math.abs(y - y0) < H.REACH then
    g.kind = "start"
  else
    g.kind, g.ids = "move", ed.s.selection[id] and H.selected() or { id }
    ed.s.select(g.ids)
  end
  return g
end

function Ev.moved(ed, H, x, y, g)
  local a = H.axes()
  g.moved = g.moved or H.far(g, x, y)
  if g.kind == "erase" then
    local id = hit(ed, H, x, y)
    if not id or g.gone and g.gone[id] then return g end
    g.gone = g.gone or {}
    g.gone[id], g.ids[#g.ids + 1] = true, id
    ed.s.preview(function(d) return editor.remove(d, g.ids) end)
    return g
  end
  if not g.moved then return g end
  local tick = H.tickAt(a.sec(y))
  if g.kind == "make" then
    local line = ed.s.line
    ed.s.preview(function(d) return editor.makeEvent(d, line, g.track, ed.layer, g.start, tick, g.id) end)
  elseif g.kind == "start" or g.kind == "end" then
    ed.s.preview(function(d) return editor.moveEdge(d, g.event.id, g.kind, tick) end)
  else
    local start = H.tickAt(secOf(ed.marks, g.event.start) + a.sec(y) - g.sec)
    ed.s.preview(function(d) return editor.move(d, g.ids, start - g.event.start, 0) end)
  end
  return g
end

function Ev.ended(ed, H, x, y, g)
  Ev.moved(ed, H, x, y, g)
  if g.kind == "move" and not g.moved then
    if not g.lone then return end
    local found = ed.events[g.event.id]
    return Sh.event(ed, found.e, found.track, H.selected())
  end
  ed.label = g.kind == "make" and "Add an event" or g.kind == "erase" and "Erase events" or g.kind == "move"
    and "Move events" or "Change an event's length"
  ed.s.commit()
  ed.label = nil
  if g.kind == "make" then ed.s.select({ g.id }) end
end

return Ev
