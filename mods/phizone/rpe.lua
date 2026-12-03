-- a Re:PhiEdit chart as an official chart (version 3), the same as phira-converter/rpe.py: eased events, event layers
-- and parent lines are baked into linear events, fake notes and decorations (textures, texts, UI anchors) are dropped

local ease = require("editor/bake").ease -- by its path: the bundle's searcher takes no dotted name

local W, H = 1350, 900 -- RPE canvas
local TOL = { x = 0.5, y = 0.5, r = 0.1, a = 0.004 } -- the most a baked event is off by, in px, degrees and alpha
local TYPES = { 1, 3, 4, 2 } -- RPE tap, hold, flick, drag
local FIRST, LAST = -999999, 1000000000 -- every official event list runs from one to the other
local abs = math.abs

local NOTE = '{"type":%d,"time":%d,"positionX":%.9g,"holdTime":%d,"speed":%.9g,"floorPosition":%.9g}'
local SPEED = '{"startTime":%.9g,"endTime":%.9g,"value":%.9g}'
local MOVE = '{"startTime":%.9g,"endTime":%.9g,"start":%.9g,"end":%.9g,"start2":%.9g,"end2":%.9g}'
local SEGMENT = '{"startTime":%.9g,"endTime":%.9g,"start":%.9g,"end":%.9g}'
local LINE = '{"bpm":%.9g,"notesAbove":[%s],"notesBelow":[%s],"speedEvents":[%s],"judgeLineMoveEvents":[%s],'
  .. '"judgeLineRotateEvents":[%s],"judgeLineDisappearEvents":[%s]}'

-- to the nearest integer, a half to the even one as Python does
local function round(x)
  local f = math.floor(x)
  local d = x - f
  return (d > 0.5 or d == 0.5 and f % 2 == 1) and f + 1 or f
end

local function beat(t) return t[1] + t[2] / t[3] end

-- the bpm list's marks, and beats ([bar, num, den]) to seconds through them
local function newClock(bpms)
  local marks = {}
  for i, b in ipairs(bpms) do
    local at, prev = beat(b.startTime), marks[i - 1]
    marks[i] = { beat = at, sec = prev and prev.sec + (at - prev.beat) * 60 / prev.bpm or 0.0, bpm = b.bpm }
  end
  return marks, function(t)
    local at, mark = beat(t), marks[1]
    for _, m in ipairs(marks) do
      if m.beat <= at then mark = m end
    end
    return mark.sec + (at - mark.beat) * 60 / mark.bpm
  end
end

-- one event list sorted by start, events of the same start in the chart's order
local function channel(events, clock, scale, eased)
  local ev = {}
  for i, e in ipairs(events) do
    ev[i] = { i = i, s = clock(e.startTime), e = clock(e.endTime), a = e.start * scale, b = e["end"] * scale,
      kind = eased and e.easingType or 1, l = e.easingLeft or 0.0, r = e.easingRight or 1.0 }
  end
  table.sort(ev, function(x, y)
    if x.s ~= y.s then return x.s < y.s end
    return x.i < y.i
  end)
  return ev
end

-- a channel at t: its last event started by then says, before the first it holds the first start. with `left` an
-- event starting at t hasn't started, unless it has no length
local function at(ev, t, left)
  local lo, hi = 0, #ev
  while lo < hi do
    local mid = (lo + hi + 1) // 2
    local s = ev[mid].s
    if s < t or s == t and not left then lo = mid else hi = mid - 1 end
  end
  while left and lo < #ev and ev[lo + 1].s == t and ev[lo + 1].e == t do lo = lo + 1 end
  local v = ev[lo]
  if not v then return ev[1].a end
  if t >= v.e then return v.b end
  local from, to = ease(v.kind, v.l), ease(v.kind, v.r)
  if from == to then return v.a end
  return v.a + (v.b - v.a) * ((ease(v.kind, v.l + (v.r - v.l) * (t - v.s) / (v.e - v.s)) - from) / (to - from))
end

local function total(channels, t, left)
  local sum = 0
  for _, ev in ipairs(channels) do sum = sum + at(ev, t, left) end
  return sum
end

local function stamps(channels, times)
  for _, ev in ipairs(channels) do
    for _, e in ipairs(ev) do times[#times + 1], times[#times + 2] = e.s, e.e end
  end
  return times
end

-- if f leaves the line from va at a to vb at b by more than tol
local function bends(f, a, b, va, vb, tol)
  for k = 1, b - a > 0.002 and 3 or 0 do
    local m = a + (b - a) * k / 4
    local vm = f(m)
    for i, x in ipairs(va) do
      if abs(vm[i] - (x + (vb[i] - x) * (m - a) / (b - a))) > tol[i] then return true end
    end
  end
end

-- linear segments { a, b, va, vb } following f(t, left) (a list of values) within tol, merged when collinear
local function bake(f, times, tol)
  table.sort(times)
  local segs = {}
  local function split(a, b, va, vb)
    if bends(f, a, b, va, vb, tol) then
      local m = (a + b) / 2
      local vm = f(m)
      split(a, m, va, vm)
      return split(m, b, vm, vb)
    end
    local p, fits = segs[#segs], true
    for i, x in ipairs(p and p.va or {}) do
      -- the slopes from x passing within tol / 4 of every point the run has merged, so a long run can't drift
      p.lo[i] = math.max(p.lo[i], (p.vb[i] - tol[i] / 4 - x) / (p.b - p.a))
      p.hi[i] = math.min(p.hi[i], (p.vb[i] + tol[i] / 4 - x) / (p.b - p.a))
      local slope = (vb[i] - x) / (b - p.a)
      fits = fits and abs(p.vb[i] - va[i]) <= tol[i] / 4 and p.lo[i] <= slope and slope <= p.hi[i]
    end
    if p and fits then
      p.b, p.vb = b, vb
    else
      local far = math.huge
      segs[#segs + 1] = { a = a, b = b, va = va, vb = vb, lo = { -far, -far }, hi = { far, far } }
    end
  end
  for i = 2, #times do
    local a, b = times[i - 1], times[i]
    if a < b then split(a, b, f(a), f(b, true)) end
  end
  return segs[1] and segs or { { a = 0, b = 1, va = f(0), vb = f(0) } }
end

local function flat(g) return g.va[1] == g.vb[1] and g.va[2] == g.vb[2] end

-- segments as official events, in ticks, their values through pack. a list runs from FIRST to LAST: a flat end is
-- stretched there, a sloped one gets a flat event to stretch
local function official(segs, tick, form, pack)
  local first, last = segs[1], segs[#segs]
  if not flat(first) then table.insert(segs, 1, { a = first.a, b = first.a, va = first.va, vb = first.va }) end
  if not flat(last) then segs[#segs + 1] = { a = last.b, b = last.b, va = last.vb, vb = last.vb } end
  local out = {}
  for i, g in ipairs(segs) do
    out[i] = form:format(i == 1 and FIRST or g.a / tick, i == #segs and LAST or g.b / tick, pack(g.va, g.vb))
  end
  return table.concat(out, ",")
end

local function pair(va, vb) return va[1], vb[1] end
local function position(va, vb) return va[1] / W + 0.5, vb[1] / W + 0.5, va[2] / H + 0.5, vb[2] / H + 0.5 end

local function byTime(x, y)
  if x.time ~= y.time then return x.time < y.time end
  return x.i < y.i
end

local function texts(notes)
  table.sort(notes, byTime)
  for i, n in ipairs(notes) do notes[i] = n.text end
  return table.concat(notes, ",")
end

local M = {}

-- the chart (RPE json, decoded) as official chart json, what phigrospp.tophc takes. yields between lines
function M.convert(chart)
  local marks, clock = newClock(chart.BPMList)
  local lines, finish, real = chart.judgeLineList, 0, false
  for _, l in ipairs(lines) do
    for _, n in ipairs(l.notes or {}) do
      finish, real = math.max(finish, clock(n.endTime)), real or n.isFake ~= 1
    end
  end
  if not real then error("This chart has no notes", 0) end
  -- the game bursts a held note every half beat of its line's bpm, so lines get the song's longest-lasting bpm,
  -- which also sets the time unit notes are rounded to (1/32 beat)
  local spent, bpm = {}, marks[1].bpm
  for i, m in ipairs(marks) do
    spent[m.bpm] = (spent[m.bpm] or 0) + math.max(0, (marks[i + 1] and marks[i + 1].sec or finish) - m.sec)
  end
  for _, m in ipairs(marks) do
    if spent[m.bpm] > spent[bpm] then bpm = m.bpm end
  end
  local tick = 1.875 / bpm

  -- a line's event lists of one kind, one per layer that has some. a null layer is a hole in the list
  local function channels(l, key, scale, eased)
    local out, layers, n = {}, l.eventLayers or {}, 0
    for k in pairs(layers) do n = math.max(n, k) end
    for k = 1, n do
      local events = layers[k] and layers[k][key]
      if events and events[1] then out[#out + 1] = channel(events, clock, scale, eased) end
    end
    return out
  end

  local xs, ys, rot = {}, {}, {}
  for i, l in ipairs(lines) do
    xs[i], ys[i] = channels(l, "moveXEvents", 1, true), channels(l, "moveYEvents", 1, true)
    rot[i] = channels(l, "rotateEvents", -1, true) -- RPE turns clockwise, the official format counterclockwise
  end

  -- a line's place in RPE pixels: a child moves in its parent's rotated frame
  local function place(i, t, left)
    local x, y = total(xs[i], t, left), total(ys[i], t, left)
    local father = lines[i].father + 1
    if father < 1 then return x, y end
    local fx, fy = place(father, t, left)
    local r = math.rad(total(rot[father], t, left))
    return fx + x * math.cos(r) - y * math.sin(r), fy + x * math.sin(r) + y * math.cos(r)
  end

  -- when a line or one above it starts or ends a move or a turn
  local function lineage(i, times)
    stamps(xs[i], stamps(ys[i], stamps(rot[i], times)))
    return lines[i].father >= 0 and lineage(lines[i].father + 1, times) or times
  end

  local out = {}
  for i, l in ipairs(lines) do
    if coroutine.isyieldable() then coroutine.yield() end
    local ext = l.extended or {}
    local decor = l.Texture ~= "line.png" or l.attachUI ~= nil or ext.textEvents and ext.textEvents[1]
    local alpha = channels(l, "alphaEvents", 1 / 255, true)
    local fades = bake(function(t, left)
      return { decor and 0 or math.min(1, math.max(0, total(alpha, t, left))) }
    end, stamps(alpha, { 0 }), { TOL.a })
    local shown, above, below = false, {}, {}
    for _, g in ipairs(fades) do shown = shown or g.va[1] ~= 0 or g.vb[1] ~= 0 end

    local speed = channels(l, "speedEvents", 2 / 9, false) -- RPE speed is px/s, 1 official is 0.6 screens/s
    local bounds, sp = stamps(speed, { 0 }), {}
    table.sort(bounds)
    local function step(a, b)
      local v, p = total(speed, (a + b) / 2), sp[#sp]
      if p and p.v == v then p.b = b else sp[#sp + 1] = { a = a, b = b, v = v } end
    end
    for k = 2, #bounds do
      local a, b = bounds[k - 1], bounds[k]
      -- steps of 50 ms: a linear ramp's mean over a step is its midpoint value, so the floor stays exact
      local n = math.max(1, math.ceil((b - a) / 0.05))
      for j = 0, a < b and n - 1 or -1 do step(a + (b - a) * j / n, a + (b - a) * (j + 1) / n) end
    end
    step(bounds[#bounds], bounds[#bounds] + 1000)
    local fp, speeds = 0, {}
    for k, g in ipairs(sp) do
      g.fp, fp = fp, fp + (g.b - g.a) * g.v
      speeds[k] = SPEED:format(g.a / tick, k == #sp and LAST or g.b / tick, g.v)
    end
    -- how far the line has scrolled at t: the steps before t's summed, then what its own adds
    local function floor(t)
      local lo, hi = 1, #sp
      while lo < hi do
        local mid = (lo + hi) // 2
        if t <= sp[mid].b then hi = mid else lo = mid + 1 end
      end
      local g = sp[lo]
      return g.fp + (math.min(t, g.b) - g.a) * g.v
    end

    for k, n in ipairs(l.notes or {}) do
      if n.isFake ~= 1 then
        local t0, t1 = round(clock(n.startTime) / tick), round(clock(n.endTime) / tick)
        local kind, from = TYPES[n.type], floor(t0 * tick)
        local hold = kind == 3 and t1 - t0 or 0
        -- an official hold's speed is its body's length per second: the line's mean speed over it
        local rate = hold ~= 0 and (floor(t1 * tick) - from) / (hold * tick) * n.speed or n.speed
        local list = n.above == 1 and above or below
        list[#list + 1] = { time = t0, i = k,
          text = NOTE:format(kind, t0, n.positionX / (W * 0.05625), hold, rate, from) }
      end
    end

    if above[1] or below[1] or shown then
      local times = lineage(i, { 0 })
      local moves = bake(function(t, left) return { place(i, t, left) } end, times, { TOL.x, TOL.y })
      local turns = bake(function(t, left) return { total(rot[i], t, left) } end, times, { TOL.r })
      out[#out + 1] = LINE:format(bpm, texts(above), texts(below), table.concat(speeds, ","),
        official(moves, tick, MOVE, position), official(turns, tick, SEGMENT, pair),
        official(fades, tick, SEGMENT, pair))
    end
  end
  return ('{"formatVersion":3,"offset":%.9g,"judgeLineList":[%s]}'):format(chart.META.offset / 1000,
    table.concat(out, ","))
end

return M
