-- a Re:PhiEdit chart as an official chart (version 3) and its extras, the same as web/src/fan/rpe.ts: eased events,
-- event layers and parent lines are baked into linear events, what the official format can't say (fake notes, how
-- notes look, lines drawn as a texture, a text or a part of the screen) goes to the extras chart-codec/README.md lists

local editor = require("editor/bake") -- by its path: the bundle's searcher takes no dotted name
local ease, f32, FIRST, LAST, NOTE, LINE = editor.ease, editor.f32, editor.FIRST, editor.LAST, editor.NOTE, editor.LINE

local W, H = 1350, 900 -- RPE canvas
-- the most a baked event is off by: px, degrees, alpha, a colour's 0 to 255 and a scale
local TOL = { x = 0.5, y = 0.5, r = 0.1, a = 0.004, c = 1, s = 0.005 }
local TYPES = { 1, 3, 4, 2 } -- RPE tap, hold, flick, drag
local abs = math.abs

local SPEED = '{"startTime":%.9g,"endTime":%.9g,"value":%.9g}'
local MOVE = '{"startTime":%.9g,"endTime":%.9g,"start":%.9g,"end":%.9g,"start2":%.9g,"end2":%.9g}'
local SEGMENT = '{"startTime":%.9g,"endTime":%.9g,"start":%.9g,"end":%.9g}'
local TINT = '{"startTime":%.9g,"endTime":%.9g,"start":[%.9g,%.9g,%.9g],"end":[%.9g,%.9g,%.9g]}'
local SPAN = '{"startTime":%.9g,"endTime":%.9g}'
local ZERO = { { a = 0, b = 1, va = { 0 }, vb = { 0 } } }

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

-- one event list sorted by start, events of the same start in the chart's order. `eased` says it runs back past its
-- first event, see at()
local function channel(events, clock, scale, eased)
  local ev = { eased = eased }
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

-- a channel at t: its last event started by then says. before the first, an eased list runs that event's easing back
-- from its start as Phira does (a line shrinking to a scale at beat 300 is that much larger before), others hold its
-- start. with `left` an event starting at t hasn't started, unless it has no length
local function at(ev, t, left)
  local lo, hi = 0, #ev
  while lo < hi do
    local mid = (lo + hi + 1) // 2
    local s = ev[mid].s
    if s < t or s == t and not left then lo = mid else hi = mid - 1 end
  end
  while left and lo < #ev and ev[lo + 1].s == t and ev[lo + 1].e == t do lo = lo + 1 end
  local v = ev[lo]
  if not v then
    v = ev[1]
    if not ev.eased or v.e == v.s then return v.a end
  elseif t >= v.e then
    return v.b
  end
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
      segs[#segs + 1] = { a = a, b = b, va = va, vb = vb, lo = { -far, -far, -far }, hi = { far, far, far } }
    end
  end
  for i = 2, #times do
    local a, b = times[i - 1], times[i]
    if a < b then split(a, b, f(a), f(b, true)) end
  end
  return segs[1] and segs or { { a = 0, b = 1, va = f(0), vb = f(0) } }
end

local function flat(g)
  for i, x in ipairs(g.va) do
    if x ~= g.vb[i] then return false end
  end
  return true
end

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

-- the times a line's notes aren't drawn, from its alpha baked in 0 to 255: Phira draws none while it's below 0
local function hidden(segs, tick)
  local spans = {}
  for i, g in ipairs(segs) do
    local va, vb = g.va[1], g.vb[1]
    if va < 0 or vb < 0 then
      local cut = g.a + (g.b - g.a) * va / (va - vb)
      local s = va < 0 and (i == 1 and -math.huge or g.a) or cut
      local e = vb < 0 and (i == #segs and math.huge or g.b) or cut
      local p = spans[#spans]
      if p and p.e == s then p.e = e else spans[#spans + 1] = { s = s, e = e } end
    end
  end
  for k, p in ipairs(spans) do
    spans[k] = SPAN:format(p.s == -math.huge and FIRST or p.s / tick, p.e == math.huge and LAST or p.e / tick)
  end
  return spans
end

local function pair(va, vb) return va[1], vb[1] end
local function rgb(va, vb) return va[1] / 255, va[2] / 255, va[3] / 255, vb[1] / 255, vb[2] / 255, vb[3] / 255 end
local function position(va, vb) return va[1] / W + 0.5, vb[1] / W + 0.5, va[2] / H + 0.5, vb[2] / H + 0.5 end

local function byTime(x, y)
  if x.time ~= y.time then return x.time < y.time end
  return x.i < y.i
end

-- the notes' json in time order, a real note that looks its own way added to looks by its place in it
local function texts(notes, looks, above)
  table.sort(notes, byTime)
  local out = {}
  for i, n in ipairs(notes) do
    out[i] = n.text
    if looks and n.look ~= "" then looks[#looks + 1] = ('{"above":%d,"i":%d%s}'):format(above, i - 1, n.look) end
  end
  return table.concat(out, ",")
end

local function quote(s)
  return '"' .. s:gsub('[%c"\\]', function(c) return ("\\u%04x"):format(c:byte()) end) .. '"'
end

-- how a note at sec looks when it isn't the default, as the keys that follow its own. RPE's alpha is 0 to 255, its
-- yOffset pixels of a 900 high screen at the note's speed, which an official floor unit crosses 540 of
local function look(n, sec)
  local out = {}
  if (n.alpha or 255) < 255 then out[#out + 1] = (',"alpha":%.9g'):format(math.max(0, n.alpha) / 255) end
  if (n.size or 1) ~= 1 then out[#out + 1] = (',"size":%.9g'):format(n.size) end
  if (n.visibleTime or sec) < sec then out[#out + 1] = (',"visibleTime":%.9g'):format(n.visibleTime) end
  if (n.yOffset or 0) ~= 0 then out[#out + 1] = (',"yOffset":%.9g'):format(n.yOffset * n.speed / 540) end
  return table.concat(out)
end

local function chars(s, n) return s:sub(1, (utf8.offset(s, n + 1) or #s + 1) - 1) end

-- the text between x and y at p (0 to 1) as Phira writes it: numbers marked %P% count, a text grows from or
-- shrinks to its start, anything else stays x
local function typed(x, y, p)
  local nx, ny = x:gsub("%%P%%", ""), y:gsub("%%P%%", "")
  if nx ~= x and ny ~= y then
    if p >= 1 then return ny end
    if p <= 0 then return nx end
    local a, b = tonumber(nx) or 0, tonumber(ny) or 0
    return (a % 1 == 0 and b % 1 == 0 and "%.0f" or "%.3f"):format(a + p * (b - a))
  end
  p = math.min(1, math.max(0, p))
  if y == "" then x, y, p = y, nx, 1 - p end
  local lx, ly = utf8.len(x), utf8.len(y)
  if x == "" then return chars(y, math.floor(p * ly + 0.5)) end
  if y:sub(1, #x) == x then return chars(y, lx + math.floor((ly - lx) * p)) end
  if x:sub(1, #y) == y then return chars(x, ly + math.floor((lx - ly) * (1 - p) + 0.5)) end
  return nx
end

-- text events as the steps of what the line says, one a tick at most while an event runs
local function says(events, clock, tick)
  local out, last = {}, ""
  local function say(t, text)
    if text ~= last then out[#out + 1], last = ('{"time":%.9g,"text":%s}'):format(t / tick, quote(text)), text end
  end
  for _, e in ipairs(events) do
    local s, to, kind = clock(e.startTime), clock(e.endTime), e.easingType or 1
    local l, r = e.easingLeft or 0.0, e.easingRight or 1.0
    local from, till = ease(kind, l), ease(kind, r)
    local still = e.start == e["end"] or to == s or from == till
    for k = 0, still and 0 or math.ceil((to - s) / tick) - 1 do
      local t = s + k * tick
      say(t, typed(e.start, e["end"], still and 0 or (ease(kind, l + (r - l) * (t - s) / (to - s)) - from) / (till - from)))
    end
    say(to, typed(e.start, e["end"], 1))
  end
  return table.concat(out, ",")
end

local M = {}

-- the chart (RPE json, decoded) as official chart json and its extras' json (nil without any), what
-- phigrospp.tophc takes. yields between lines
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

  -- a line's angle, its parent's added when it turns with it
  local function turn(i, t, left)
    local own, father = total(rot[i], t, left), lines[i].father + 1
    return lines[i].rotateWithFather and father >= 1 and own + turn(father, t, left) or own
  end

  -- a line's place in RPE pixels: a child moves in its parent's rotated frame
  local function place(i, t, left)
    local x, y = total(xs[i], t, left), total(ys[i], t, left)
    local father = lines[i].father + 1
    if father < 1 then return x, y end
    local fx, fy = place(father, t, left)
    local r = math.rad(turn(father, t, left))
    return fx + x * math.cos(r) - y * math.sin(r), fy + x * math.sin(r) + y * math.cos(r)
  end

  -- when a line or one above it starts or ends a move or a turn
  local function lineage(i, times)
    stamps(xs[i], stamps(ys[i], stamps(rot[i], times)))
    return lines[i].father >= 0 and lineage(lines[i].father + 1, times) or times
  end

  -- an extended event list as baked segments, nil when it never leaves `rest`: a scale (rest 1), or a colour's
  -- three values (rest 255, which it also holds before its first event)
  local function extended(events, tol, rest)
    local list = {}
    for c = 1, events and events[1] and (rest == 255 and 3 or 1) or 0 do
      local part = events
      if rest == 255 then
        part = { { startTime = { 0, 0, 1 }, endTime = { 0, 0, 1 }, start = rest, ["end"] = rest } }
        for k, e in ipairs(events) do
          part[k + 1] = setmetatable({ start = e.start[c], ["end"] = e["end"][c] }, { __index = e })
        end
      end
      list[c] = channel(part, clock, 1, true)
    end
    if not list[1] then return end
    local segs = bake(function(t, left)
      local v = {}
      for c, ev in ipairs(list) do v[c] = at(ev, t, left) end
      return v
    end, stamps(list, { 0 }), { tol, tol, tol })
    for _, g in ipairs(segs) do
      for c, x in ipairs(g.va) do
        if x ~= rest or g.vb[c] ~= rest then return segs end
      end
    end
  end

  local out, extras, any = {}, {}, false
  for i, l in ipairs(lines) do
    if coroutine.isyieldable() then coroutine.yield() end
    local ext = l.extended or {}
    local texture = l.Texture ~= "line.png" and l.Texture or nil
    local words = ext.textEvents and ext.textEvents[1] and ext.textEvents
    local tint, wide, tall = extended(ext.colorEvents, TOL.c, 255), extended(ext.scaleXEvents, TOL.s, 1),
      extended(ext.scaleYEvents, TOL.s, 1)
    -- the game can only draw a plain line, so such a line is hidden there and the extras say how it shows
    local drawn = texture or words or l.attachUI or tint or wide or tall
    local alpha = channels(l, "alphaEvents", 1 / 255, true)
    local fades = bake(function(t, left)
      return { math.min(1, math.max(0, total(alpha, t, left))) }
    end, stamps(alpha, { 0 }), { TOL.a })
    local hide = hidden(bake(function(t, left) return { total(alpha, t, left) * 255 } end,
      stamps(alpha, { 0 }), { 0.5 }), tick)
    local shown, above, below, fakeAbove, fakeBelow = false, {}, {}, {}, {}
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
    -- the game reads an event's ticks and speed as floats and sums the line's scroll from them: notes are placed on
    -- the same sums, or one resting on its line sits below it by the rounding and isn't drawn
    local fp, speeds = 0, {}
    for k, g in ipairs(sp) do
      local s, e = f32(g.a / tick), f32(g.b / tick)
      g.a, g.b, g.v = s * tick, e * tick, f32(g.v)
      g.fp, fp = fp, fp + (g.b - g.a) * g.v
      speeds[k] = SPEED:format(s, k == #sp and LAST or e, g.v)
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
      local t0, t1 = round(clock(n.startTime) / tick), round(clock(n.endTime) / tick)
      local kind, from = TYPES[n.type], floor(t0 * tick)
      local hold = kind == 3 and t1 - t0 or 0
      -- an official hold's speed is its body's length per second: the line's mean speed over it
      local rate = hold ~= 0 and (floor(t1 * tick) - from) / (hold * tick) * n.speed or n.speed
      local text, seen = NOTE:format(kind, t0, n.positionX / (W * 0.05625), hold, rate, from), look(n, clock(n.startTime))
      local fake = n.isFake == 1
      local list = n.above == 1 and (fake and fakeAbove or above) or fake and fakeBelow or below
      list[#list + 1] = { time = t0, i = k, look = seen, text = fake and text:sub(1, -2) .. seen .. "}" or text }
    end

    if above[1] or below[1] or fakeAbove[1] or fakeBelow[1] or shown or l.attachUI then
      local times = lineage(i, { 0 })
      local moves = bake(function(t, left) return { place(i, t, left) } end, times, { TOL.x, TOL.y })
      local turns = bake(function(t, left) return { turn(i, t, left) } end, times, { TOL.r })
      local looks, more = {}, {}
      local function add(key, value) more[#more + 1] = ('"%s":%s'):format(key, value) end
      local notesAbove, notesBelow = texts(above, looks, 1), texts(below, looks, 0)
      if fakeAbove[1] then add("fakeAbove", "[" .. texts(fakeAbove) .. "]") end
      if fakeBelow[1] then add("fakeBelow", "[" .. texts(fakeBelow) .. "]") end
      if looks[1] then add("looks", "[" .. table.concat(looks, ",") .. "]") end
      if texture then add("texture", quote(texture)) end
      if words then add("text", "[" .. says(words, clock, tick) .. "]") end
      if l.attachUI then add("ui", quote(l.attachUI)) end
      if (l.zOrder or 0) ~= 0 then add("z", ("%.9g"):format(l.zOrder)) end
      if tint then add("color", "[" .. official(tint, tick, TINT, rgb) .. "]") end
      if wide then add("scaleX", "[" .. official(wide, tick, SEGMENT, pair) .. "]") end
      if tall then add("scaleY", "[" .. official(tall, tick, SEGMENT, pair) .. "]") end
      if drawn then add("alpha", "[" .. official(fades, tick, SEGMENT, pair) .. "]") end
      if hide[1] then add("hide", "[" .. table.concat(hide, ",") .. "]") end
      out[#out + 1] = LINE:format(bpm, notesAbove, notesBelow, table.concat(speeds, ","),
        official(moves, tick, MOVE, position), official(turns, tick, SEGMENT, pair),
        official(drawn and ZERO or fades, tick, SEGMENT, pair))
      extras[#out], any = "{" .. table.concat(more, ",") .. "}", any or more[1]
    end
  end
  return ('{"formatVersion":3,"offset":%.9g,"judgeLineList":[%s]}'):format(chart.META.offset / 1000,
    table.concat(out, ",")), any and '{"lines":[' .. table.concat(extras, ",") .. "]}" or nil
end

return M
