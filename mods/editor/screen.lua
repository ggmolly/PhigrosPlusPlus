-- the editing screen, over the level phigrospp.preview holds: the stage in the top left, a top bar, the song's timeline
-- and the tools under the stage, the lines and the lane of the one edited on the right. time goes up the lane past a
-- fixed playhead. every gesture is one step of the session, each step bakes the lines it changed for the stage

local UE = CS.UnityEngine
local kit = phigrospp.ui
local model, bake, edit = require("model"), require("bake"), require("edit")
local session, Pair = require("session"), require("pair")
local TPB, tempo, secOf, tickOf, snap, gridOf = model.TPB, model.tempo, model.secOf, model.tickOf, model.snap, model.gridOf

local afterTest = setting("After a test play", "start", { "start", "where it stopped" }, "Editor")

local DIVISORS = { 1, 2, 3, 4, 6, 8, 12, 16 }
local RATES = { 1, 0.75, 0.5, 0.25 }
local TOOLS = { "Pointer", "Tap", "Drag", "Flick", "Hold", "Erase" }
local TYPE = { Tap = 1, Drag = 2, Hold = 3, Flick = 4 }
local TOP = 96 -- the top bar's height
local SPAN = 10.5 -- the lane shows x from -SPAN to SPAN line units, the playfield's edges at EDGE
local EDGE = 0.5 / 0.05625
local NOTE_W = 989 / 8080 / 0.05625 -- a note's width in line units, as the game draws it
local X_STEP = 0.5 -- new and moved notes land on multiples of it
local HEAD = 0.2 -- where the playhead stays on the lane, from its bottom
local REACH = 34 -- how far from a note a finger still reaches it, in canvas units
local DRAG = 12 -- how far a finger goes before it drags

local WHITE, DIM, FAINT, DARK = kit.colours.white, kit.colours.dim, kit.colours.faint, kit.colours.dark
local BAR, PANEL = { 0.04, 0.05, 0.07, 0.96 }, { 0, 0, 0, 0.8 }
local LIT = { 0.56, 0.86, 1, 1 } -- the browser's selection colour
local NOTES = { { 0.04, 0.76, 1, 1 }, { 0.94, 0.93, 0.41, 1 }, { 0.04, 0.76, 1, 1 }, { 0.99, 0.33, 0.38, 1 } }
local GRID = { [1] = { 1, 1, 1, 0.9 }, [2] = { 0.89, 0.27, 0.24, 0.8 }, [3] = { 0.7, 0.36, 0.88, 0.8 },
  [4] = { 0.31, 0.55, 0.96, 0.8 }, [6] = { 0.72, 0.6, 0.18, 0.8 }, [8] = { 0.96, 0.84, 0.24, 0.8 },
  [12] = { 0.54, 0.45, 0.13, 0.8 }, [16] = { 0.42, 0.23, 0.56, 0.8 }, [0] = { 0.47, 0.47, 0.47, 0.6 } }

-- lucide's undo-2, redo-2, chevrons, plus and minus
local ICONS = {
  undo = [[<path d="M9 14 4 9l5-5"/><path d="M4 9h10.5a5.5 5.5 0 0 1 5.5 5.5a5.5 5.5 0 0 1-5.5 5.5H11"/>]],
  redo = [[<path d="m15 14 5-5-5-5"/><path d="M20 9H9.5A5.5 5.5 0 0 0 4 14.5A5.5 5.5 0 0 0 9.5 20H13"/>]],
  up = [[<path d="m18 15-6-6-6 6"/>]], down = [[<path d="m6 9 6 6 6-6"/>]],
  left = [[<path d="m15 18-6-6 6-6"/>]], right = [[<path d="m9 18 6-6-6-6"/>]],
  plus = [[<path d="M5 12h14"/><path d="M12 5v14"/>]], minus = [[<path d="M5 12h14"/>]],
  copy = [[<rect width="14" height="14" x="8" y="8" rx="2" ry="2"/><path d="M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2"/>]],
  cut = [[<circle cx="6" cy="6" r="3"/><path d="M8.12 8.12 12 12"/><path d="M20 4 8.12 15.88"/><circle cx="6" cy="18" r="3"/><path d="M14.8 14.8 20 20"/>]],
}

local ed -- the screen open, nil outside of it

-- the notes of a line from tick `from` to `to`, holds started up to `longest` before included
local function visible(notes, from, to, longest, each)
  local lo, hi = 1, #notes + 1
  while lo < hi do
    local mid = (lo + hi) // 2
    if notes[mid].beat < from - longest then lo = mid + 1 else hi = mid end
  end
  for i = lo, #notes do
    local n = notes[i]
    if n.beat > to then break end
    if n.beat + n.hold >= from then each(n) end
  end
end

-- an empty object at its parent's bottom left, to hold others
local function group(parent, name)
  local t = UE.GameObject(name):AddComponent(UE.RectTransform)
  t:SetParent(parent, false)
  t.anchorMin, t.anchorMax, t.sizeDelta = { 0, 0 }, { 0, 0 }, { 0, 0 }
  return t
end

-- rects made once and placed again each frame, only those placed showing: { put(x, y, w, h, colour), done() }. a
-- pool draws over the ones made before it
local function pool(parent, name)
  local p, items, used = {}, {}, 0
  parent = group(parent, name)
  function p.put(x, y, w, h, colour)
    used = used + 1
    local it = items[used]
    if not it then
      it = { image = kit.rect(parent, name, { x, y }, { w, h }, colour, { 0.5, 0.5 }), on = true }
      items[used] = it
    end
    if not it.on then it.image.enabled, it.on = true, true end
    local t = it.image.transform
    if it.x ~= x or it.y ~= y then t.anchoredPosition, it.x, it.y = { x, y }, x, y end
    if it.w ~= w or it.h ~= h then t.sizeDelta, it.w, it.h = { w, h }, w, h end
    if it.colour ~= colour then it.image.color, it.colour = colour, colour end
  end
  function p.done()
    for i = used + 1, #items do
      if items[i].on then items[i].image.enabled, items[i].on = false, false end
    end
    used = 0
  end
  return p
end

local S = {}

-- the line being edited and its place among the lines
local function active()
  for i, line in ipairs(ed.doc.lines) do
    if line.id == ed.s.line then return line, i end
  end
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
-- reads of the project changed (the lines, the bpm list, the offset)
local function shapeOf(doc)
  local parts = { doc.offset, bake.baseBpm(doc) }
  for _, b in ipairs(doc.bpm) do parts[#parts + 1] = b.beat .. ":" .. b.bpm end
  for _, line in ipairs(doc.lines) do parts[#parts + 1] = line.id end
  return table.concat(parts, " ")
end

local function rechart()
  if ed.s.busy() or next(ed.stale) == nil then return end
  -- a new shape, or a document replaced (no shape), bakes every line
  local doc, shape = ed.doc, shapeOf(ed.doc)
  if shape ~= ed.shape then
    ed.shape, ed.stale = shape, {}
    return phigrospp.rechart(bake.bake(doc))
  end
  local id = next(ed.stale)
  ed.stale[id] = nil
  for i, line in ipairs(doc.lines) do
    if line.id == id then return phigrospp.rechart(bake.bakeLine(line, doc.bpm, bake.baseBpm(doc)), i - 1) end
  end
end

-- buttons --------------------------------------------------------------------------------------------------------

-- a plate running fn when tapped, with a text or one of ICONS (or kit.icon's): { plate, text or icon, light(on) }
local function button(parent, x, y, w, h, label, fn)
  local b = { plate = kit.rect(parent, "editor-button", { x, y }, { w, h }, FAINT, { 0, 0.5 }) }
  b.plate.raycastTarget = true
  phigrospp.click(b.plate.gameObject:AddComponent(UE.UI.Button), fn)
  if label.icon then
    local size = math.min(w, h) * 0.6
    b.icon = kit.rect(b.plate.transform, "editor-icon", { w / 2, h / 2 }, { size, size }, WHITE, { 0.5, 0.5 })
    b.icon.sprite = kit.icon(ICONS[label.icon] or label.icon)
  else
    -- a long label gets smaller to fit its plate. 4 is MiddleCenter
    local size = math.min(30, h * 0.4, w * 1.6 / #label)
    b.text = kit.text(b.plate.transform, "editor-label", ed.font, { w / 2, h / 2 }, { 0, 0 }, size, 4, { 0.5, 0.5 })
    b.text.text = label
  end
  -- lit, or dim when it does nothing now
  function b.light(on, off)
    if b.on == on and b.off == off then return end
    b.on, b.off = on, off
    b.plate.color = on and LIT or FAINT
    local ink = on and DARK or off and DIM or WHITE
    if b.icon then b.icon.color = ink else b.text.color = ink end
  end
  return b
end

-- a row of buttons filling w from x, `labels` and `fns` in order
local function row(parent, x, y, w, h, labels, fns)
  local gap, list = 8, {}
  local each = (w - gap * (#labels - 1)) / #labels
  for i, label in ipairs(labels) do
    list[i] = button(parent, x + (i - 1) * (each + gap), y, each, h, label, fns[i])
  end
  return list
end

-- what the bars do ---------------------------------------------------------------------------------------------------

local function commit(ops, ids)
  ed.s.commit(ops)
  if ids then ed.s.select(ids) end
end

local function selected() return ed.s.selected() end

local function first()
  local line = active()
  for _, n in ipairs(line.notes) do
    if ed.s.selection[n.id] then return n end
  end
end

local ACTIONS = {
  { { icon = "trash-2" }, function() commit(function(d) return edit.remove(d, selected()) end, {}) end },
  { { icon = "copy" }, function() ed.clip = edit.copy(ed.doc, selected()) end },
  { { icon = "cut" }, function()
    ed.clip = edit.copy(ed.doc, selected())
    commit(function(d) return edit.remove(d, selected()) end, {})
  end },
  { "Flip", function() commit(function(d) return edit.flipSide(d, selected()) end) end },
  { "Mirror", function() commit(function(d) return edit.mirror(d, selected()) end) end },
  { "Type", function() commit(function(d) return edit.setType(d, selected(), first().type % 4 + 1) end) end },
  { "Slower", function()
    commit(function(d) return edit.setSpeed(d, selected(), math.max(0.25, first().speed - 0.25)) end)
  end },
  { "Faster", function() commit(function(d) return edit.setSpeed(d, selected(), first().speed + 0.25) end) end },
  { { icon = "left" }, function() commit(function(d) return edit.move(d, selected(), 0, -X_STEP) end) end },
  { { icon = "right" }, function() commit(function(d) return edit.move(d, selected(), 0, X_STEP) end) end },
  { { icon = "down" }, function() commit(function(d) return edit.move(d, selected(), -TPB // ed.divisor, 0) end) end },
  { { icon = "up" }, function() commit(function(d) return edit.move(d, selected(), TPB // ed.divisor, 0) end) end },
}

local function cycle(list, value)
  for i, v in ipairs(list) do
    if v == value then return list[i % #list + 1] end
  end
  return list[1]
end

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
local function xAt(x) return math.floor(x / X_STEP + 0.5) * X_STEP end

-- the longest hold of a line, until the document changes
local function longest(line)
  local cached = ed.longest[line]
  if cached and cached.version == ed.version then return cached.most end
  local most = 0
  for _, n in ipairs(line.notes) do most = math.max(most, n.hold) end
  ed.longest[line] = { version = ed.version, most = most }
  return most
end

-- the note of the edited line under a point, and whether it's the end of the one hold selected alone
local function pick(x, y)
  local a, line, best, near = axes(), active(), nil, math.huge
  local half, lone = NOTE_W * ed.lane.ux / 2, #selected() == 1
  visible(line.notes, tickOf(ed.marks, a.sec(y - REACH)), tickOf(ed.marks, a.sec(y + REACH)), longest(line), function(n)
    local nx, ny = a.x(n.x), a.y(secOf(ed.marks, n.beat))
    local top = n.type == 3 and a.y(secOf(ed.marks, n.beat + n.hold)) or ny
    local dx = math.abs(x - nx) - half
    local dy = y < ny and ny - y or y > top and y - top or 0
    if dx > REACH or dy > REACH or dy + math.max(0, dx) >= near then return end
    near = dy + math.max(0, dx)
    best = { n = n, ["end"] = lone and n.type == 3 and ed.s.selection[n.id] and y > (top + ny) / 2 }
  end)
  return best
end

local function far(g, x, y) return math.abs(x - g.x) > DRAG or math.abs(y - g.y) > DRAG end

-- a new note of the tool at a point, a hold drawn from where it started
local function placing(g, x, y)
  local a, beat = axes(), tickAt(axes().sec(y))
  local at = { id = g.id, type = g.type, beat = beat, x = xAt(a.unit(x)), above = ed.above }
  if g.type == 3 then
    at.beat, at.x = g.beat, g.at
    at.hold = beat > g.beat and beat - g.beat or TPB // ed.divisor
  end
  ed.s.preview(function(d) return edit.placeNote(d, ed.s.line, at) end)
end

local function erasing(g, x, y)
  local hit = pick(x, y)
  if not hit or g.gone[hit.n.id] then return end
  g.gone[hit.n.id], g.ids[#g.ids + 1] = true, hit.n.id
  ed.s.preview(function(d) return edit.remove(d, g.ids) end)
end

local gestures = {}

function gestures.began(x, y, finger)
  if ed.gesture or ed.testing then return end
  if want.run then ed.link.transport({ playing = false }) end
  local a, tool = axes(), ed.tool
  local g = { finger = finger, x = x, y = y, sec = a.sec(y), unit = a.unit(x), at0 = now() }
  ed.gesture = g
  if tool == "Erase" then
    g.kind, g.ids, g.gone = "erase", {}, {}
    return erasing(g, x, y)
  end
  if TYPE[tool] then
    g.kind, g.id, g.type = "place", model.newId(), TYPE[tool]
    g.beat, g.at = tickAt(g.sec), xAt(g.unit)
    return placing(g, x, y)
  end
  local hit = pick(x, y)
  if not hit then
    g.kind = "box"
    return
  end
  local ids = ed.s.selection[hit.n.id] and selected() or { hit.n.id }
  ed.s.select(ids)
  -- the note as it was: previews change the document's own in place
  g.kind, g.note, g.ids = hit["end"] and "end" or "move", { id = hit.n.id, beat = hit.n.beat, x = hit.n.x }, ids
end

function gestures.moved(x, y, finger)
  local g = ed.gesture
  if not g or g.finger ~= finger then return end
  local a = axes()
  g.moved = g.moved or far(g, x, y)
  if g.kind == "erase" then return erasing(g, x, y) end
  if g.kind == "place" then return placing(g, x, y) end
  if g.kind == "end" then
    local tick = tickAt(a.sec(y))
    return ed.s.preview(function(d) return edit.setHold(d, g.note.id, tick - g.note.beat) end)
  end
  if not g.moved then return end
  if g.kind == "move" then
    local beat = tickAt(secOf(ed.marks, g.note.beat) + a.sec(y) - g.sec)
    local dx = xAt(g.note.x + a.unit(x) - g.unit) - g.note.x
    return ed.s.preview(function(d) return edit.move(d, g.ids, beat - g.note.beat, dx) end)
  end
  local t0, t1 = tickOf(ed.marks, math.min(g.sec, a.sec(y))), tickOf(ed.marks, math.max(g.sec, a.sec(y)))
  local x0, x1 = math.min(g.unit, a.unit(x)), math.max(g.unit, a.unit(x))
  ed.s.select(edit.notesIn(active(), t0, t1, x0, x1))
  g.box = { x = math.min(g.x, x), y = math.min(g.y, y), w = math.abs(x - g.x), h = math.abs(y - g.y) }
end

function gestures.ended(x, y, finger)
  local g = ed.gesture
  if not g or g.finger ~= finger then return end
  gestures.moved(x, y, finger)
  ed.gesture = nil
  if g.kind == "move" and not g.moved then ed.s.select({ g.note.id })
  elseif g.kind == "box" then
    if not g.moved and not g.pasted then ed.s.select({}) end
  else ed.s.commit() end
end

-- a long press on empty space pastes there
local function pressing()
  local g = ed.gesture
  if not g or g.kind ~= "box" or g.moved or g.pasted or not ed.clip or now() - g.at0 < 0.5 then return end
  g.pasted = true
  local ops, ids = edit.paste(ed.doc, ed.clip, tickAt(g.sec), ed.s.line)
  commit(ops, ids)
end

local function drawLane()
  local l, a, line = ed.lane, axes(), active()
  local from, to = tickOf(ed.marks, a.sec(-20)), tickOf(ed.marks, a.sec(l.h + 20))
  -- the grid's lines, beats only when they'd be closer than 8 units
  local step = TPB // ed.divisor
  if secOf(ed.marks, from + step) - secOf(ed.marks, from) < 8 / ed.zoom then step = TPB end
  for tick = math.max(0, (from // step + 1) * step), to, step do
    local grid = gridOf(tick)
    l.grid.put(l.w / 2, a.y(secOf(ed.marks, tick)), l.w, grid == 1 and 3 or 1.5, GRID[grid] or GRID[0])
  end
  l.grid.done()
  local w, lone = NOTE_W * l.ux, #selected() == 1
  visible(line.notes, from, to, longest(line), function(n)
    local x, y = a.x(n.x), a.y(secOf(ed.marks, n.beat))
    local colour, chosen = NOTES[n.type], ed.s.selection[n.id]
    if not n.above then colour = { colour[1], colour[2], colour[3], 0.45 } end
    if n.type == 3 then
      local top = a.y(secOf(ed.marks, n.beat + n.hold))
      if chosen then l.marks.put(x, (y + top) / 2, w * 0.8 + 8, top - y + 8, LIT) end
      l.bodies.put(x, (y + top) / 2, w * 0.8, top - y, { colour[1], colour[2], colour[3], colour[4] * 0.5 })
      if chosen and lone then l.marks.put(x, top, w * 0.6, 10, WHITE) end -- its end, to drag
    end
    if chosen then l.marks.put(x, y, w + 10, 22, LIT) end
    l.heads.put(x, y, w, 12, colour)
  end)
  l.marks.done()
  l.bodies.done()
  l.heads.done()
  local box = ed.gesture and ed.gesture.box
  if box then l.box.put(box.x + box.w / 2, box.y + box.h / 2, box.w, box.h, { LIT[1], LIT[2], LIT[3], 0.2 }) end
  l.box.done()
end

-- the timeline: beats across, the playhead in the middle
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
end

-- building ---------------------------------------------------------------------------------------------------------

local function chips()
  local key = ed.s.line .. #ed.doc.lines
  if ed.chipsKey == key then return end
  ed.chipsKey = key
  if ed.chips then UE.Object.Destroy(ed.chips.gameObject) end
  local c = ed.column
  ed.chips = group(ed.canvas, "editor-chips")
  local size, x = 76, c.x + 8
  for i, line in ipairs(ed.doc.lines) do
    button(ed.chips, x, c.top - size / 2 - 8, size, size, tostring(i), function()
      ed.s.select({}, line.id)
    end).light(line.id == ed.s.line)
    x = x + size + 8
  end
  button(ed.chips, x, c.top - size / 2 - 8, size, size, { icon = "plus" }, function()
    local ops, id = edit.addLine(ed.doc)
    commit(ops)
    ed.s.select({}, id)
  end)
end

local function build()
  local canvas, W = kit.screen("editor", 100)
  local H = 1080
  local s = W / H > 1.8 and 0.55 or 0.62 -- a phone's stage is smaller, it's wider than high
  local stageW, stageH = W * s, H * s
  local low = H - TOP - stageH -- the strip under the stage
  ed.canvas, ed.viewport = canvas, { 0, low / H, s, s }
  ed.font = UE.Object.FindObjectOfType(CS.ScoreControl).score.font
  phigrospp.viewport(ed.viewport)

  -- the top bar
  kit.rect(canvas, "editor-top", { 0, H - TOP }, { W, TOP }, BAR, { 0, 0 })
  local y, h = H - TOP / 2, TOP - 16
  button(canvas, 8, y, 110, h, { icon = "arrow-left" }, function() S.leave() end)
  ed.title = kit.text(canvas, "editor-title", ed.font, { 140, y }, { 0, 0 }, 36, 3, { 0, 0.5 }) -- MiddleLeft
  ed.dot = kit.rect(canvas, "editor-dot", { 0, y }, { 14, 14 }, WHITE, { 0, 0.5 })
  ed.clock = kit.text(canvas, "editor-clock", ed.font, { 0, y }, { 0, 0 }, 30, 3, { 0, 0.5 }) -- MiddleLeft
  ed.clock.color = DIM
  local right = W - 8
  local function top(w, label, fn)
    right = right - w
    local b = button(canvas, right, y, w, h, label, fn)
    right = right - 8
    return b
  end
  ed.snap = top(110, "1/4", function() ed.divisor = cycle(DIVISORS, ed.divisor) end)
  top(140, "Test", test)
  ed.rateButton = top(130, "100%", function() ed.link.transport({ rate = cycle(RATES, want.rate) }) end)
  ed.play = top(110, { icon = "play" }, play)
  ed.redo = top(110, { icon = "redo" }, function() ed.s.redo() end)
  ed.undo = top(110, { icon = "undo" }, function() ed.s.undo() end)
  ed.pair = top(260, "Pair", function() Pair.open(canvas, W, ed.font, ed.link) end)

  -- under the stage: the timeline and the zoom, the tools, the selection's actions
  kit.rect(canvas, "editor-low", { 0, 0 }, { stageW, low }, BAR, { 0, 0 })
  local rh, gap = math.min(96, (low - 40) / 3), 10
  local ty = low - 10 - rh / 2
  local zoomW = 100
  local tl = { w = stageW - 2 * zoomW - 3 * gap - 10, h = rh }
  local area = kit.rect(canvas, "editor-timeline", { 10, ty }, { tl.w, tl.h }, PANEL, { 0, 0.5 })
  area.gameObject:AddComponent(UE.UI.RectMask2D)
  tl.ticks = pool(area.transform, "editor-tick")
  kit.rect(area.transform, "editor-timeline-head", { tl.w / 2, tl.h / 2 }, { 3, tl.h }, LIT, { 0.5, 0.5 })
  ed.timeline = tl
  -- a drag scrubs: the lane follows the finger, the stage (slower to lay out) five times a second
  kit.touch(area, {
    began = function(x)
      tl.from, tl.t0 = x, clock.now()
      ed.link.transport({ playing = false })
    end,
    moved = function(x)
      ed.scrub = math.max(0, math.min(tl.t0 - (x - tl.from) / ed.zoom, ed.length))
      if now() - (tl.at or 0) < 0.2 then return end
      tl.at = now()
      ed.link.transport({ at = ed.scrub })
    end,
    ended = function()
      if ed.scrub then ed.link.transport({ at = ed.scrub }) end
      ed.scrub = nil
    end,
  })
  row(canvas, 20 + tl.w, ty, 2 * zoomW + gap, rh, { { icon = "minus" }, { icon = "plus" } }, {
    function() ed.zoom = math.max(60, ed.zoom / 1.25) end,
    function() ed.zoom = math.min(2000, ed.zoom * 1.25) end,
  })
  local labels, fns = {}, {}
  for i, tool in ipairs(TOOLS) do
    labels[i], fns[i] = tool, function() ed.tool = tool end
  end
  labels[#labels + 1], fns[#fns + 1] = "Above", function() ed.above = not ed.above end
  ed.tools = row(canvas, 10, ty - rh - gap, stageW - 20, rh, labels, fns)
  local actions = group(canvas, "editor-actions")
  labels, fns = {}, {}
  for i, a in ipairs(ACTIONS) do labels[i], fns[i] = a[1], a[2] end
  row(actions, 10, ty - 2 * (rh + gap), stageW - 20, rh, labels, fns)
  ed.actions = actions.gameObject

  -- the column of the lines, the lane under their chips
  local c = { x = stageW, w = W - stageW, top = H - TOP }
  ed.column = c
  kit.rect(canvas, "editor-column", { c.x, 0 }, { c.w, c.top }, BAR, { 0, 0 })
  local l = { w = c.w - 16, h = c.top - 108 }
  l.ux = l.w / (2 * SPAN)
  local lane = kit.rect(canvas, "editor-lane", { c.x + 8, 8 }, { l.w, l.h }, PANEL, { 0, 0 })
  lane.gameObject:AddComponent(UE.UI.RectMask2D)
  local t = lane.transform
  kit.rect(t, "editor-lane-middle", { l.w / 2, l.h / 2 }, { 1.5, l.h }, { 1, 1, 1, 0.12 }, { 0.5, 0.5 })
  for _, side in ipairs({ -1, 1 }) do
    local x = l.w / 2 + side * EDGE * l.ux
    kit.rect(t, "editor-lane-edge", { x, l.h / 2 }, { 1.5, l.h }, { 1, 1, 1, 0.35 }, { 0.5, 0.5 })
  end
  l.grid, l.bodies, l.marks, l.heads, l.box = pool(t, "editor-grid"), pool(t, "editor-body"), pool(t, "editor-mark"),
    pool(t, "editor-note"), pool(t, "editor-box")
  kit.rect(t, "editor-lane-head", { l.w / 2, l.h * HEAD }, { l.w, 3 }, LIT, { 0.5, 0.5 })
  ed.lane = l
  kit.touch(lane, gestures)
end

-- each frame ---------------------------------------------------------------------------------------------------------

-- everything is drawn again only when something it shows changed
local function draw()
  local t, length = phigrospp.preview()
  t = ed.scrub or t
  local box = ed.gesture and ed.gesture.box
  local pair = Pair.label(ed.link.state())
  local key = ("%.5f %s %g %d %g %d %s %s %s %s %s"):format(t, want.run, want.rate, ed.divisor, ed.zoom, ed.version,
    ed.tool, ed.above, ed.o.unsaved, box and box.w .. box.h or "", pair)
  chips()
  pressing()
  if key == ed.key then return end
  ed.key, ed.t, ed.length = key, t, length
  ed.marks = tempo(ed.doc.bpm)
  local m = ed.doc.meta
  ed.title.text = m.title ~= "" and m.title or "Untitled"
  local after = 140 + ed.title.preferredWidth + 16
  ed.dot.transform.anchoredPosition = { after, ed.dot.transform.anchoredPosition.y }
  ed.dot.enabled = ed.o.unsaved == true
  ed.clock.transform.anchoredPosition = { after + 30, ed.clock.transform.anchoredPosition.y }
  ed.clock.text = seconds(t) .. " / " .. seconds(length)
  ed.play.icon.sprite = kit.icon(want.run and "pause" or "play")
  ed.rateButton.text.text = ("%d%%"):format(want.rate * 100)
  ed.pair.text.text = pair
  ed.snap.text.text = "1/" .. ed.divisor
  ed.undo.light(false, not ed.s.canUndo())
  ed.redo.light(false, not ed.s.canRedo())
  for i, tool in ipairs(TOOLS) do ed.tools[i].light(ed.tool == tool) end
  ed.tools[#TOOLS + 1].text.text = ed.above and "Above" or "Under"
  ed.actions:SetActive(next(ed.s.selection) ~= nil)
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
  -- the selection keeps the notes still on the line edited
  local function changed(dirty)
    ed.version = ed.version + 1
    bake.forget(dirty)
    for id in pairs(dirty) do ed.stale[id] = true end
    local here = {}
    for _, n in ipairs(active().notes) do here[n.id] = true end
    for id in pairs(ed.s.selection) do
      if not here[id] then ed.s.selection[id] = nil end
    end
  end
  ed = { o = o, doc = doc, stale = {}, shape = shapeOf(doc), t = 0, length = 0, divisor = 4, zoom = 300,
    tool = "Pointer", above = true, left = left, version = 0, longest = setmetatable({}, { __mode = "k" }),
    link = e.link, flush = e.flush, changed = changed, heard = e.committed }
  ed.s = session(doc, changed, e.committed)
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
  ed.s = session(doc, ed.changed, ed.heard)
  bake.forget()
  ed.shape, ed.stale, ed.chipsKey = nil, { [""] = true }, nil
  ed.version = ed.version + 1
end

on("leave", function()
  if ed then ed.flush() end
  ed = nil
end)

return S
