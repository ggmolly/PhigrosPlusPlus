-- a project in the official chart format (version 3), the same as web/src/editor/ease.ts and bake.ts: the game and
-- the browser must get the same chart. every line comes out as json text, what phigrospp.tophc and the game read

local model = require("model")
local TPB, BLANK, round, secOf, tempo = model.TPB, model.BLANK, model.round, model.secOf, model.tempo

local M = {}

-- easings --------------------------------------------------------------------------------------------------------

-- powers are written as products so the bits match the browser's, only cos, sin and 2^x may differ
local function outBounce(t)
  if t < 1 / 2.75 then return 7.5625 * t * t end
  if t < 2 / 2.75 then return 7.5625 * (t - 1.5 / 2.75) * (t - 1.5 / 2.75) + 0.75 end
  if t < 2.5 / 2.75 then return 7.5625 * (t - 2.25 / 2.75) * (t - 2.25 / 2.75) + 0.9375 end
  return 7.5625 * (t - 2.625 / 2.75) * (t - 2.625 / 2.75) + 0.984375
end

local IN = {
  sine = function(t) return 1 - math.cos(t * math.pi / 2) end,
  quad = function(t) return t * t end,
  cubic = function(t) return t * t * t end,
  quart = function(t) return t * t * t * t end,
  quint = function(t) return t * t * t * t * t end,
  expo = function(t) return t == 0 and 0 or 2 ^ (10 * t - 10) end,
  circ = function(t) return 1 - math.sqrt(math.max(0, 1 - t * t)) end,
  back = function(t) return 2.70158 * t * t * t - 1.70158 * t * t end,
  elastic = function(t)
    if t == 0 or t == 1 then return t end
    return -(2 ^ (10 * t - 10)) * math.sin((10 * t - 10.75) * 2 * math.pi / 3)
  end,
  bounce = function(t) return 1 - outBounce(1 - t) end,
}

-- the easings by RPE number: EASES[n]
M.EASES = {}
for name in ([[linear out-sine in-sine out-quad in-quad io-sine io-quad out-cubic in-cubic out-quart in-quart io-cubic
  io-quart out-quint in-quint out-expo in-expo out-circ in-circ out-back in-back io-circ io-back out-elastic in-elastic
  out-bounce in-bounce io-bounce io-elastic]]):gmatch("%S+") do
  M.EASES[#M.EASES + 1] = name
end

local CURVES = {}
for i, name in ipairs(M.EASES) do
  local kind, curve = name:match("(%a+)-(%a+)")
  local f = IN[curve]
  CURVES[i] = not f and function(t) return t end
    or kind == "in" and f
    or kind == "out" and function(t) return 1 - f(1 - t) end
    or function(t) return t < 0.5 and f(2 * t) / 2 or 1 - f(2 - 2 * t) / 2 end
end

-- easing n (RPE number) at progress t, 0 to 1
function M.ease(n, t) return CURVES[n](t) end

-- the lists ---------------------------------------------------------------------------------------------------------

local function f32(x) return (string.unpack("f", string.pack("f", x))) end
M.f32 = f32

-- every list runs from FIRST to LAST: the game crashes on an empty list or past the last end
local FIRST, LAST = -999999, 1000000000
M.FIRST, M.LAST = FIRST, LAST

-- a knot is an event in official ticks: { s, e, from, to, ease }
local function value(p, k)
  if k >= p.e then return p.to end
  return p.from + (p.to - p.from) * CURVES[p.ease]((k - p.s) / (p.e - p.s))
end

local function same(x, y)
  for j, v in ipairs(x) do
    if v ~= y[j] then return false end
  end
  return true
end

-- cuts [first, LAST] at every event start and end of the tracks, and every tick where one bends (eases, or changes
-- at all with `steps`). a span { s, e, a, b } holds the values at its ends, or at its middle with `steps`
local function spans(tracks, steps, first)
  first = first or FIRST
  local bounds, seen = { first, LAST }, {}
  for _, t in ipairs(tracks) do
    for _, p in ipairs(t) do
      for _, k in ipairs { p.s, p.e } do
        if k > first and k < LAST and not seen[k] then
          seen[k] = true
          bounds[#bounds + 1] = k
        end
      end
    end
  end
  table.sort(bounds)
  local at, out = {}, {}
  for j in ipairs(tracks) do at[j] = 1 end
  for i = 1, #bounds - 1 do
    local k0, k1 = bounds[i], bounds[i + 1]
    -- each track's event: the last started at or before k0 (later wins)
    local ps, bends = {}, false
    for j, t in ipairs(tracks) do
      while at[j] < #t and t[at[j] + 1].s <= k0 do at[j] = at[j] + 1 end
      local p = t[at[j]]
      ps[j] = p
      bends = bends or p.e > k0 and p.from ~= p.to and (steps or p.ease ~= 1)
    end
    local s = k0
    while s < k1 do
      local e = bends and math.min(s + 1, k1) or k1
      local a, b = {}, {}
      for j, p in ipairs(ps) do
        a[j] = f32(value(p, steps and (s + e) / 2 or s))
        b[j] = steps and a[j] or f32(value(p, e))
      end
      local prev = out[#out]
      if prev and same(prev.a, prev.b) and same(prev.b, a) and same(a, b) then
        prev.e = e
      else
        out[#out + 1] = { s = s, e = e, a = a, b = b }
      end
      s = e
    end
  end
  return out
end

-- the line ----------------------------------------------------------------------------------------------------------

-- the bpm lasting longest between tick 0 and the last note's end
function M.baseBpm(project)
  local marks = tempo(project.bpm)
  if #marks == 1 then return marks[1].bpm end
  local last = 0
  for _, line in ipairs(project.lines) do
    for _, n in ipairs(line.notes) do last = math.max(last, n.beat + n.hold) end
  end
  local spent = {}
  for i, k in ipairs(marks) do
    local span = math.min(last, marks[i + 1] and marks[i + 1].tick or last) - math.max(0, k.tick)
    if span > 0 then spent[k.bpm] = (spent[k.bpm] or 0) + (span * 60) / (TPB * k.bpm) end
  end
  local best = marks[1].bpm
  for _, k in ipairs(marks) do
    if (spent[k.bpm] or 0) > (spent[best] or 0) then best = k.bpm end
  end
  return best
end

local NOTE = '{"type":%d,"time":%d,"positionX":%.9g,"holdTime":%d,"speed":%.9g,"floorPosition":%.9g}'
local SPEED = '{"startTime":%d,"endTime":%d,"value":%.9g}'
local MOVE = '{"startTime":%d,"endTime":%d,"start":%.9g,"end":%.9g,"start2":%.9g,"end2":%.9g}'
local SEGMENT = '{"startTime":%d,"endTime":%d,"start":%.9g,"end":%.9g}'
local LINE = '{"bpm":%.9g,"notesAbove":[%s],"notesBelow":[%s],"speedEvents":[%s],"judgeLineMoveEvents":[%s],'
  .. '"judgeLineRotateEvents":[%s],"judgeLineDisappearEvents":[%s]}'
M.NOTE, M.LINE = NOTE, LINE

-- a line's json text by its table, kept until forget(): it changes with the line, the bpm list and the base bpm
local cache = setmetatable({}, { __mode = "k" })

-- forgets the lines of a set of ids (what model.apply returns), all of them without one
function M.forget(dirty)
  for line in pairs(cache) do
    if not dirty or dirty[line.id] then cache[line] = nil end
  end
end

-- the bpm list as what the bake reads of it
local function bpmKey(bpm)
  local parts = {}
  for i, b in ipairs(bpm) do parts[i] = ("%.17g:%.17g"):format(b.beat, b.bpm) end
  return table.concat(parts, ",")
end

-- a tick in official time, the nearest 1/32 beat at `base` bpm. every line takes that bpm: the game bursts a held
-- note every half beat of its line's, so a faster one for a finer grid would shower its holds with bursts
function M.officialClock(bpm, base)
  local marks = tempo(bpm)
  return function(tick)
    return round(#marks == 1 and tick / 315 or secOf(marks, tick) * base / 1.875)
  end
end

-- one line in the official format, at `base` bpm
function M.bakeLine(line, bpm, base)
  local key, hit = bpmKey(bpm), cache[line]
  if hit and hit.key == key and hit.base == base then return hit.text end
  local ot = M.officialClock(bpm, base)
  local function knots(track)
    local evs = line[track]
    local lead = evs[1] and evs[1].from or BLANK[track]
    local list = { { s = -math.huge, e = -math.huge, from = lead, to = lead, ease = 1 } }
    for i, ev in ipairs(evs) do
      list[i + 1] = { s = ot(ev.start), e = ot(ev["end"]), from = ev.from, to = ev.to, ease = ev.ease }
    end
    return list
  end
  local function segments(names)
    local tracks, out = {}, {}
    for j, name in ipairs(names) do tracks[j] = knots(name) end
    for i, g in ipairs(spans(tracks, false)) do
      out[i] = #names > 1 and MOVE:format(g.s, g.e, g.a[1], g.b[1], g.a[2], g.b[2])
        or SEGMENT:format(g.s, g.e, g.a[1], g.b[1])
    end
    return table.concat(out, ",")
  end
  -- the game sums the scroll from the first speed event's start, which official charts put at 0
  local speeds, speedText = spans({ knots("speed") }, true, 0), {}
  for i, g in ipairs(speeds) do speedText[i] = SPEED:format(g.s, g.e, g.a[1]) end
  local lineBpm = f32(base)

  -- phc.ts speedFloor, its sums kept so each note costs a lookup
  local function sec(time) return time * 1.875 / lineBpm end
  local floors, fp = {}, 0
  for i, g in ipairs(speeds) do
    local s = math.max(0, sec(g.s))
    if i > 1 then fp = fp + (s - math.max(0, sec(speeds[i - 1].s))) * speeds[i - 1].a[1] end
    floors[i] = { s = s, e = sec(g.e), v = g.a[1], fp = fp }
  end
  local notes = {}
  for i, n in ipairs(line.notes) do
    local time = ot(n.beat)
    notes[i] = { n = n, time = time, hold = n.type == 3 and math.max(1, ot(n.beat + n.hold) - time) or 0 }
  end
  table.sort(notes, function(a, b)
    if a.time ~= b.time then return a.time < b.time end
    return a.n.id < b.n.id
  end)
  local above, below, j, k = {}, {}, 1, 1
  for _, e in ipairs(notes) do
    local n = e.n
    -- the line's speed right after time scales a hold, the one up to it gives the floor position
    while j < #speeds and speeds[j + 1].s <= e.time do j = j + 1 end
    local t = sec(e.time)
    while k < #floors and floors[k].e < t do k = k + 1 end
    local g = floors[k]
    local speed = n.type == 3 and n.speed * speeds[j].a[1] or n.speed
    local list = n.above and above or below
    list[#list + 1] = NOTE:format(n.type, e.time, f32(n.x), e.hold, f32(speed), f32(g.fp + (t - g.s) * g.v))
  end
  local text = LINE:format(lineBpm, table.concat(above, ","), table.concat(below, ","),
    table.concat(speedText, ","), segments { "x", "y" }, segments { "rotate" }, segments { "alpha" })
  cache[line] = { key = key, base = base, text = text }
  return text
end

-- the block areas as json, per table: a set of root replaces the table, nothing changes one in place
local areaText = setmetatable({}, { __mode = "k" })

local function areas(list)
  areaText[list] = areaText[list] or ',"blockAreaList":' .. phigrospp.json.encode(list)
  return areaText[list]
end

-- the project as a chart json text, its block areas (if any) written by phigrospp.json.encode
function M.bake(project)
  local base, lines = M.baseBpm(project), {}
  for i, line in ipairs(project.lines) do lines[i] = M.bakeLine(line, project.bpm, base) end
  return ('{"formatVersion":3,"offset":%.9g,"judgeLineList":[%s]%s}'):format(f32(project.offset),
    table.concat(lines, ","), project.blocks and areas(project.blocks) or "")
end

return M
