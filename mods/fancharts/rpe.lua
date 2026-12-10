-- a Re:PhiEdit chart as an official chart (version 3) and its extras, the same as web/src/fan/rpe.ts: eased events,
-- event layers and parent lines are baked into linear events, what the official format can't say (fake notes, how
-- notes look and sound, lines drawn as a texture, a GIF, a text or a part of the screen, tilted or changing notes by
-- their distance, and the package's effects, videos and play area) goes to the extras chart-codec/README.md lists

local editor = require("editor/bake") -- by its path: the bundle's searcher takes no dotted name
local ease, f32, FIRST, LAST, NOTE, LINE = editor.ease, editor.f32, editor.FIRST, editor.LAST, editor.NOTE, editor.LINE
local json = phigrospp.json

local W, H = 1350, 900 -- RPE canvas
-- the most a baked event is off by: px, degrees, alpha, a colour's 0 to 255 and a scale
local TOL = { x = 0.5, y = 0.5, r = 0.1, a = 0.004, c = 1, s = 0.005 }
local TYPES = { 1, 3, 4, 2 } -- RPE tap, hold, flick, drag
local SPEED = 2 / 9 -- RPE speed is px/s, 1 official is 0.6 screens/s
local EPS = 1e-5 -- Phira's
local abs = math.abs

local SPEEDS = '{"startTime":%.9g,"endTime":%.9g,"value":%.9g}'
local MOVE = '{"startTime":%.9g,"endTime":%.9g,"start":%.9g,"end":%.9g,"start2":%.9g,"end2":%.9g}'
local SEGMENT = '{"startTime":%.9g,"endTime":%.9g,"start":%.9g,"end":%.9g}'
local TINT = '{"startTime":%.9g,"endTime":%.9g,"start":[%.9g,%.9g,%.9g],"end":[%.9g,%.9g,%.9g]}'
local SPAN = '{"startTime":%.9g,"endTime":%.9g}'
local LISTS = '{"startTime":%.9g,"endTime":%.9g,"start":%s,"end":%s}'
local ZERO = { { a = 0, b = 1, va = { 0 }, vb = { 0 } } }
-- Phira's own hit sounds, and the one each RPE note type has
local BUILTIN = { ["tap.mp3"] = "tap", ["drag.mp3"] = "drag", ["flick.mp3"] = "flick" }
local OWN = { "tap", "tap", "flick", "drag" }
local PRESETS = {}
for name in ("chromatic circleBlur fisheye glitch grayscale noise pixel radialBlur shockwave vignette"):gmatch("%S+") do
  PRESETS[name] = true
end
-- a line's control lists (posControl...) as { list, value key, extras key, tol, relative }
local CONTROLS = { { "alphaControl", "alpha", "alpha", TOL.a }, { "sizeControl", "size", "size", TOL.s, true },
  { "posControl", "pos", "x", TOL.s, true }, { "yControl", "y", "speed", TOL.s, true } }

-- to the nearest integer, a half to the even one as Python does
local function round(x)
  local f = math.floor(x)
  local d = x - f
  return (d > 0.5 or d == 0.5 and f % 2 == 1) and f + 1 or f
end

local function beat(t) return t[1] + t[2] / t[3] end

-- Phira plays an easing it doesn't know (0, negative, past 29) as linear
local function easing(n) return n and n >= 1 and n <= 29 and n or 1 end

-- a manifest's value as Phira reads it, whether the manifest gave a string (a line of info.yml) or not (json)
local function number(v) return v and tonumber(v) end
local function yes(v) return tostring(v):lower() == "true" end
-- META.RPEVersion as Phira reads it: a whole number, or a string of one, within an int32, else 160
local function version(v)
  if type(v) == "string" then v = v:find("^[-+]?%d+$") and tonumber(v) end
  return type(v) == "number" and v % 1 == 0 and v >= -2 ^ 31 and v < 2 ^ 31 and v or 160
end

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

-- the easings as y(x), x from 0 to 1, by RPE number
local CURVE = {}
for n in ipairs(editor.EASES) do CURVE[n] = function(x) return ease(n, x) end end
local LINEAR = CURVE[1]

-- easing n from l to r played as a whole (Phira's ClampedTween), nil when it doesn't move: Phira divides by 0 there
local function slice(n, l, r)
  local from, to = ease(n, l), ease(n, r)
  if from == to then return nil end
  return function(x) return (ease(n, l + (r - l) * x) - from) / (to - from) end
end

-- the bezier easing from (0, 0) to (1, 1) through { x1, y1, x2, y2 }, solved for x as Phira's BezierTween does
local function bezier(p)
  local x1, y1, x2, y2 = p[1], p[2], p[3], p[4]
  local function sample(a1, a2, t) return ((((a1 - a2) * 3 + 1) * t + (a2 * 3 - a1 * 6)) * t + a1 * 3) * t end
  local function slope(a1, a2, t) return (((a1 - a2) * 3 + 1) * 3 * t + (a2 * 3 - a1 * 6) * 2) * t + a1 * 3 end
  local samples = {}
  for i = 0, 20 do samples[i] = sample(x1, x2, i * 0.05) end
  return function(x)
    if x == 0 or x == 1 then return x end
    local id = math.min(x > 0 and math.floor(x / 0.05) or 0, 19)
    local t = 0.05 * (id + (x - samples[id]) / (samples[id + 1] - samples[id]))
    local s = slope(x1, x2, t)
    if s >= 1e-3 then
      for _ = 1, 4 do
        local d = slope(x1, x2, t)
        if d <= 1e-7 then break end
        t = t - (sample(x1, x2, t) - x) / d
      end
    elseif s > 1e-7 then
      local lo, hi = 0.05 * id, 0.05 * (id + 1)
      t = (lo + hi) / 2
      for _ = 1, 10 do
        local d = sample(x1, x2, t) - x
        if abs(d) <= 1e-7 then break end
        if d > 0 then hi = t else lo = t end
        t = (lo + hi) / 2
      end
    end
    return sample(y1, y2, t)
  end
end

-- Phira's key of bezier points (bezier_key): each to 2 decimals, the first two folded into one 16 bit number, so
-- points that differ a little or fold the same share a key
local function bezierKey(p)
  local function int(v)
    local x = f32(f32(v) * 100)
    return math.max(-32768, math.min(32767, x < 0 and -math.floor(0.5 - x) or math.floor(x + 0.5)))
  end
  return ("%d %d %d"):format((int(p[1]) * 100 + int(p[2])) % 65536, int(p[3]), int(p[4]))
end

-- a line's event layers in order, a null one left out
local function layersOf(l)
  local layers, n, out = l.eventLayers or {}, 0, {}
  for k in pairs(layers) do n = math.max(n, k) end
  for k = 1, n do out[#out + 1] = layers[k] end
  return out
end

-- the event lists of a layer or of a line's extended events
local TIMED = { "alphaEvents", "moveXEvents", "moveYEvents", "rotateEvents", "speedEvents", "scaleXEvents",
  "scaleYEvents", "colorEvents", "textEvents", "inclineEvents", "gifEvents", "paintEvents" }

-- a time of no beat (n / 0) is NaN or never to Phira, so what is at one is left out
local function timed(list)
  local out = {}
  for _, e in ipairs(list) do
    if e.startTime[3] ~= 0 and (e.endTime or e.startTime)[3] ~= 0 then out[#out + 1] = e end
  end
  return out
end

-- the chart's bezier easings by key, the first event of a key giving its curve to every other (get_bezier_map)
local function beziers(chart)
  local curves = {}
  local function add(events)
    for _, e in ipairs(events or {}) do
      if (e.bezier or 0) ~= 0 then
        local p = e.bezierPoints or { 0, 0, 0, 0 }
        local key = bezierKey(p)
        curves[key] = curves[key] or bezier(p)
      end
    end
  end
  for _, l in ipairs(chart.judgeLineList) do
    for _, layer in ipairs(layersOf(l)) do
      for _, key in ipairs { "alphaEvents", "moveXEvents", "moveYEvents", "rotateEvents" } do add(layer[key]) end
    end
    local ext = l.extended or {}
    for _, key in ipairs { "paintEvents", "scaleXEvents", "scaleYEvents", "gifEvents", "inclineEvents", "textEvents",
      "colorEvents" } do
      add(ext[key])
    end
  end
  return curves
end

-- an event's easing as Phira picks it (RPEEvent::tween): its bezier from the chart's curves, else its RPE number
-- whole or from easingLeft to easingRight. y(x) (nil holds the start), then the number and the part it came from
local function tween(e, curves)
  if (e.bezier or 0) ~= 0 then
    local p = e.bezierPoints or { 0, 0, 0, 0 }
    return curves[bezierKey(p)] or bezier(p) -- a speed event's own: Phira has none for it and fails
  end
  local n = easing(e.easingType)
  local l, r = math.min(1, math.max(0, e.easingLeft or 0)), math.min(1, math.max(0, e.easingRight or 1))
  if n == 1 or l < EPS and abs(r - 1) < EPS or l >= r then return CURVE[n], n end
  return slice(n, l, r), n, l, r
end

-- a line run back far before its first event overflows (or is 0 times infinity: NaN), which Phira draws off any
-- screen as it does one at a million, and that keeps its baking short
local FAR = 1e6
local function bound(v) return v ~= v and FAR or math.min(FAR, math.max(-FAR, v)) end

-- a value written past a float's range is infinite to Phira, which draws it nowhere: this far is as much nowhere,
-- and what is made of it stays a float
local LIMIT = 1e30
local function limited(v) return math.min(LIMIT, math.max(-LIMIT, v)) end

-- the parts a bake may add, and the steps texts or speeds may take, for each of their keys: real charts use a third
-- of it at most, and however wild its curves, a chart gives as much as its keys
local SPLITS = 4096

-- `top` of each key: the latest time up to it, see cursor()
local function tops(ev)
  local top = -math.huge
  for _, k in ipairs(ev) do
    top = math.max(top, k.t)
    k.top = top
  end
  return ev
end

-- an event list as Phira keys it (parse_events): each event's start then its end, in the chart's order, after
-- `lead` held from 0 when the first starts later. a key { t, v, y } eases to the next by y, or holds without
local function channel(events, clock, scale, curves, lead)
  local ev = {}
  if lead and beat(events[1].startTime) > 0 then ev[1] = { t = 0, v = lead } end
  for _, e in ipairs(events) do
    ev[#ev + 1] = { t = clock(e.startTime), v = scale and limited(e.start * scale) or e.start, y = tween(e, curves) }
    ev[#ev + 1] = { t = clock(e.endTime), v = scale and limited(e["end"] * scale) or e["end"] }
  end
  return tops(ev)
end

-- an event list of extra.json as Phira keys it (ExtAnim), part c of a list value: no bezier there, easingLeft and
-- easingRight aren't clamped, and `lead` is held from 0 when the first starts at another beat
local function extraChannel(events, clock, c, lead)
  local ev = {}
  if lead and beat(events[1].startTime) ~= 0 then ev[1] = { t = 0, v = lead } end
  for _, e in ipairs(events) do
    local n, l, r = easing(e.easingType), e.easingLeft or 0, e.easingRight or 1
    local y = abs(l) < EPS and abs(r - 1) < EPS and CURVE[n] or slice(n, l, r)
    ev[#ev + 1] = { t = clock(e.startTime), v = c and e.start[c] or e.start, y = y }
    ev[#ev + 1] = { t = clock(e.endTime), v = c and e["end"][c] or e["end"] }
  end
  return tops(ev)
end

-- the key Phira's cursor rests on at t as the song plays (Anim::set_time): the last one that no key up to it is
-- later than t, the first when none. with `left`, as t is neared from before
local function cursor(ev, t, left)
  local lo, hi, h = 1, #ev, ev.hint or 1
  -- the key of the last call is most often the one again, or the next
  local top = ev[h].top
  if top < t or top == t and not left then
    local n = ev[h + 1]
    if not n or n.top > t or n.top == t and left then return h end
    lo = h + 1
  else
    hi = h - 1
  end
  while lo < hi do
    local mid = (lo + hi + 1) // 2
    top = ev[mid].top
    if top < t or top == t and not left then lo = mid else hi = mid - 1 end
  end
  ev.hint = lo
  return lo
end

-- keys at t: from the one the cursor rests on to the next. before the first, its easing runs back (a line shrinking
-- to a scale at beat 300 is that much larger before)
local function at(ev, t, left)
  local i = cursor(ev, t, left)
  local k, n = ev[i], ev[i + 1]
  if not n or not k.y or n.t == k.t then return k.v end
  return k.v + (n.v - k.v) * k.y((t - k.t) / (n.t - k.t))
end

-- at(), the run back before the first key bounded
local function bounded(ev, t, left)
  local v = at(ev, t, left)
  return t < ev[1].t and bound(v) or v
end

local function total(channels, t, left)
  local sum = 0
  for _, ev in ipairs(channels) do sum = sum + bounded(ev, t, left) end
  return sum
end

local function stamps(channels, times)
  for _, ev in ipairs(channels) do
    for _, k in ipairs(ev) do times[#times + 1] = k.t end
  end
  return times
end

-- the height a span adds while its speed runs straight from s to e (Phira's speed_linear_tween)
local function straight(s, e)
  if abs(s - e) < EPS then return LINEAR end
  if abs(s) > abs(e) then return slice(4, 0, 1 - e / s) end
  return slice(5, s / e, 1)
end

-- the integrals of the in easings from 0 (Phira's INT_TWEEN_FUNCTIONS)
local function elastic(x)
  local a, b = math.log(2), 2 * math.pi / 3
  local v = (x * 10 - 10.75) * b
  return -(2 ^ (10 * x - 10) / (10 * (a * a + b * b))) * (a * math.sin(v) - b * math.cos(v))
end

local function bounce(u)
  local function h(c, s, x) return 7.5625 / 3 * (x - c) * (x - c) * (x - c) + s * x end
  local e1, e2, e3 = 1 / 2.75, 2 / 2.75, 2.5 / 2.75
  local c2 = h(0, 0, e1) - h(1.5 / 2.75, 0.75, e1)
  local c3 = h(1.5 / 2.75, 0.75, e2) + c2 - h(2.25 / 2.75, 0.9375, e2)
  local c4 = h(2.25 / 2.75, 0.9375, e3) + c3 - h(2.625 / 2.75, 0.984375, e3)
  if u < e1 then return h(0, 0, u) end
  if u < e2 then return h(1.5 / 2.75, 0.75, u) + c2 end
  if u < e3 then return h(2.25 / 2.75, 0.9375, u) + c3 end
  return h(2.625 / 2.75, 0.984375, u) + c4
end

local AREAS = {
  sine = function(x) return x - math.sin(x * math.pi / 2) * (2 / math.pi) end,
  quad = function(x) return x * x * x / 3 end,
  cubic = function(x) return x * x * x * x / 4 end,
  quart = function(x) return x * x * x * x * x / 5 end,
  quint = function(x) return x * x * x * x * x * x / 6 end,
  expo = function(x) return (2 ^ (10 * x - 10) - 2 ^ -10) / (10 * math.log(2)) end,
  circ = function(x) return x - 0.5 * (x * math.sqrt(1 - x * x) + math.asin(x)) end,
  back = function(x) return (2.70158 * x / 4 - 1.70158 / 3) * x * x * x end,
  elastic = function(x) return elastic(x) - elastic(0) end,
  bounce = function(x) return x - bounce(1) + bounce(1 - x) end,
}

-- the integrals of the easings from 0 by RPE number
local AREA = {}
for n, name in ipairs(editor.EASES) do
  local kind, curve = name:match("(%a+)-(%a+)")
  local f = AREAS[curve]
  AREA[n] = not f and function(x) return x * x / 2 end
    or kind == "in" and f
    or kind == "out" and function(x) return x + f(1 - x) - f(1) end
    or function(x) return x < 0.5 and f(2 * x) / 4 or x - 0.5 + f(2 - 2 * x) / 4 end
end

-- the integral from 0 of easing n from l to r played as a whole (Phira's IntClampedTween)
local function sliceArea(n, l, r)
  local from, to, base = ease(n, l), ease(n, r), AREA[n](l)
  if abs(to - from) < 1e-8 then return function(x) return x * x / 2 end end
  return function(x)
    local u = l + (r - l) * x
    return (AREA[n](u) - base - from * (u - l)) / ((r - l) * (to - from))
  end
end

-- the integral from 0 of any easing, by Gauss-Legendre at 3 points (Phira's GeneralIntTween)
local function gauss(y)
  return function(x)
    local h = x / 2
    return h * (5 / 9 * y(h * (1 - 0.7745967)) + 8 / 9 * y(h) + 5 / 9 * y(h * (0.7745967 + 1)))
  end
end

-- Phira's numeric derivative of an easing (TweenFunction::derivative)
local function derivative(y, x)
  local l, r = math.max(x - 1e-6, 1e-7), math.min(x + 1e-6, 1 - 1e-7)
  return r <= l and 0 or (y(r) - y(l)) / (r - l)
end

-- the height over a span as f(x) * k + c * x scaled to reach 1, and the mean speed it gives (SpeedIntegralTween).
-- nothing when that mean is no number Phira divides by
local function integral(f, k, c)
  local mean = f(1) * k + c
  if not (abs(mean) >= EPS and abs(mean) < math.huge) then return nil end
  return function(x)
    if x <= 0 then return 0 end
    if x >= 1 then return 1 end
    local v = (f(x) * k + c * x) / mean
    return abs(v) < math.huge and v or x
  end, mean
end

-- the height an eased speed event adds and its mean speed (speed_segment_tween), from its speeds a to b and its
-- tween(). from RPE 1.7 (`modern`) the speed eases, before it the height does, scaled to the speeds at both ends
local function eased(a, b, modern, y, n, l, r)
  local h, mean
  if y and not modern then
    local d0 = derivative(y, 0)
    local d = derivative(y, 1) - d0
    if abs(d) >= 1e-8 and abs(d) < math.huge then
      local k = (b - a) / d
      h, mean = integral(y, k, a - k * d0)
    end
  elseif y then
    h, mean = integral(not n and gauss(y) or l and sliceArea(n, l, r) or AREA[n], b - a, a)
  end
  if h then return h, mean end
  return straight(a, b), (a + b) / 2
end

-- Phira's Anim as it plays: set_time moves its cursor on from where the last call left it, now() reads there
local function seek(anim, t)
  if t ~= anim.time then
    local c = anim.cursor
    while anim[c + 1] and anim[c + 1].t <= t do c = c + 1 end
    while c > 1 and anim[c].t > t do c = c - 1 end
    anim.cursor, anim.time = c, t
  end
  local k, n = anim[anim.cursor], anim[anim.cursor + 1]
  if not n or not k.y then return k.v end
  return k.v + (n.v - k.v) * k.y((t - k.t) / (n.t - k.t))
end

-- how far a line's notes have scrolled, as Phira makes it for most charts (parse_speed_events_legacy): each event's
-- speed runs straight from start to end, the layers summed, sampled at every key and where the speed turns back
local function legacyHeights(layers, clock, maxTime)
  local anims, pts = {}, { maxTime }
  for i, events in ipairs(layers) do
    anims[i] = { cursor = 1, time = 0 }
    for _, e in ipairs(events) do
      local a = anims[i]
      a[#a + 1] = { t = clock(e.startTime), v = limited(e.start * SPEED), y = LINEAR }
      a[#a + 1] = { t = clock(e.endTime), v = limited(e["end"] * SPEED) }
      pts[#pts + 1], pts[#pts + 2] = a[#a - 1].t, a[#a].t
    end
  end
  if not anims[1] then return {} end
  local function speed(t)
    local sum = 0
    for _, a in ipairs(anims) do sum = sum + seek(a, t) end
    return sum
  end
  local function sorted()
    table.sort(pts)
    local out = {}
    for _, t in ipairs(pts) do
      if t ~= out[#out] then out[#out + 1] = t end
    end
    return out
  end
  pts = sorted()
  for i = 1, #pts - 1 do
    local a, b = pts[i], pts[i + 1]
    local s, e = speed(a), speed(b - 1e-4)
    if s * e < 0 then pts[#pts + 1] = a + (b - a) * (s / (s - e)) end
  end
  pts = sorted()
  local keys, height = {}, 0
  for i = 1, #pts - 1 do
    local a, b = pts[i], pts[i + 1]
    local s, e = speed(a), speed(b - 1e-4) -- Phira's: the end itself would read the next event
    keys[i] = { t = a, v = f32(height), y = straight(s, e) }
    height = height + (s + e) * (b - a) / 2
  end
  if not keys[1] then return {} end
  keys[#keys + 1] = { t = maxTime, v = f32(height) }
  return { tops(keys) }
end

-- the same when the package asks for RPE 1.7's speeds (parse_speed_events): a layer's events in start order, one
-- starting before the last's end waits for it, the speed holds between them and is 0 before the first
local function easedHeights(layers, clock, maxTime, curves, modern)
  local out = {}
  for i, events in ipairs(layers) do
    local order = {}
    for k, e in ipairs(events) do order[k] = { e = e, k = k, at = beat(e.startTime) } end
    table.sort(order, function(x, y)
      if x.at ~= y.at then return x.at < y.at end
      return x.k < y.k
    end)
    local keys, height, from, last = { { t = 0, v = 0, y = LINEAR } }, 0, 0, 0
    local function push(s, e, y, mean)
      if e - s <= EPS then return end
      local p = keys[#keys]
      if abs(p.t - s) < EPS then p.v, p.y = f32(height), y else keys[#keys + 1] = { t = s, v = f32(height), y = y } end
      height = height + mean * (e - s)
    end
    for _, o in ipairs(order) do
      local e = o.e
      local s = math.max(clock(e.startTime), from)
      local to = math.max(clock(e.endTime), s)
      local a, b = limited(e.start * SPEED), limited(e["end"] * SPEED)
      push(from, s, LINEAR, last)
      if to > s + EPS then
        local n = e.easingType or 1
        if n == 0 then
          push(s, to, LINEAR, a)
        elseif n > 1 then
          push(s, to, eased(a, b, modern, tween(e, curves)))
        elseif a * b < 0 then
          local mid = s + (to - s) * (a / (a - b))
          push(s, mid, straight(a, 0), a / 2)
          push(mid, to, straight(0, b), b / 2)
        else
          push(s, to, straight(a, b), (a + b) / 2)
        end
      end
      from, last = to, b
    end
    push(from, maxTime, LINEAR, last)
    if abs(keys[#keys].t - maxTime) > EPS then keys[#keys + 1] = { t = maxTime, v = f32(height) } end
    out[i] = tops(keys)
  end
  return out
end

-- linear segments { a, b, va, vb } following f(t, left) (a list of values) within tol, merged when collinear.
-- a `relative` tol grows with values past 1: a scale of billions is baked within its size, not 0.005
local function bake(f, times, tol, relative)
  local function room(i, v) return relative and tol[i] * math.max(1, abs(v)) or tol[i] end
  -- if f's values vt at t leave the line from va at a to vb at b by more than room allows
  local function off(a, b, va, vb, t, vt)
    for i, x in ipairs(va) do
      local v = x + (vb[i] - x) * (t - a) / (b - a)
      if abs(vt[i] - v) > room(i, v) then return true end
    end
  end
  table.sort(times)
  local segs, budget = {}, SPLITS * #times
  local function add(a, b, va, vb)
    local p, fits = segs[#segs], true
    for i, x in ipairs(p and p.va or {}) do
      -- the slopes from x passing within room / 4 of every point the run has merged, so a long run can't drift
      local near = room(i, p.vb[i]) / 4
      p.lo[i] = math.max(p.lo[i], (p.vb[i] - near - x) / (p.b - p.a))
      p.hi[i] = math.min(p.hi[i], (p.vb[i] + near - x) / (p.b - p.a))
      local slope = (vb[i] - x) / (b - p.a)
      fits = fits and abs(p.vb[i] - va[i]) <= near and p.lo[i] <= slope and slope <= p.hi[i]
    end
    if p and fits then
      p.b, p.vb = b, vb
    else
      local lo, hi = {}, {}
      for i in ipairs(va) do lo[i], hi[i] = -math.huge, math.huge end
      segs[#segs + 1] = { a = a, b = b, va = va, vb = vb, lo = lo, hi = hi }
    end
  end
  -- [a, b] with f's values at its ends and at m, its middle, halved until each part follows f. a part's middle is
  -- one of its whole's quarters, so each part costs f two calls
  local function split(a, m, b, va, vm, vb)
    if b - a > 0.002 and budget > 0 then
      local p, q = (a + m) / 2, (m + b) / 2
      local vp, vq = f(p), f(q)
      if off(a, b, va, vb, p, vp) or off(a, b, va, vb, m, vm) or off(a, b, va, vb, q, vq) then
        budget = budget - 1
        split(a, p, m, va, vp, vm)
        return split(m, q, b, vm, vq, vb)
      end
    end
    add(a, b, va, vb)
  end
  for i = 2, #times do
    local a, b = times[i - 1], times[i]
    if a < b then split(a, (a + b) / 2, b, f(a), f((a + b) / 2), f(b, true)) end
  end
  -- everything holds after the last key: one with no length there jumps to its value
  local last, p = times[#times], segs[#segs]
  local v = f(last)
  if not p then return { { a = 0, b = 1, va = v, vb = v } } end
  for i, x in ipairs(v) do
    if abs(x - p.vb[i]) > room(i, x) then
      segs[#segs + 1] = { a = last, b = last, va = v, vb = v }
      break
    end
  end
  return segs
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
-- numbers as a json list, each divided by d
local function numbers(v, d)
  local out = {}
  for i, x in ipairs(v) do out[i] = ("%.9g"):format(x / d) end
  return "[" .. table.concat(out, ",") .. "]"
end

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
-- yOffset pixels of a 900 high screen at the note's speed, which an official floor unit crosses 540 of. a fake's
-- hits are none, so it has no hit tint, reach or sound. a sound the package lacks leaves the note its own
local function look(n, sec, fake, has)
  local out = {}
  if (n.alpha or 255) < 255 then out[#out + 1] = (',"alpha":%.9g'):format(math.max(0, n.alpha) / 255) end
  if (n.size or 1) ~= 1 then out[#out + 1] = (',"size":%.9g'):format(n.size) end
  if (n.visibleTime or sec) < sec then out[#out + 1] = (',"visibleTime":%.9g'):format(n.visibleTime) end
  if (n.yOffset or 0) ~= 0 then out[#out + 1] = (',"yOffset":%.9g'):format(n.yOffset * n.speed / 540) end
  local tint = n.tint
  if tint and (tint[1] ~= 255 or tint[2] ~= 255 or tint[3] ~= 255) then
    out[#out + 1] = ',"tint":' .. numbers(tint, 255)
  end
  if fake then return table.concat(out) end
  if n.tintHitEffects then out[#out + 1] = ',"hitTint":' .. numbers(n.tintHitEffects, 255) end
  if (n.judgeArea or 1) ~= 1 then out[#out + 1] = (',"reach":%.9g'):format(n.judgeArea) end
  local sound = n.hitsound and (BUILTIN[n.hitsound] or has(n.hitsound) and n.hitsound)
  if sound and sound ~= OWN[n.type] then out[#out + 1] = ',"sound":' .. quote(sound) end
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

-- text events as the steps of what the line says, keyed as the others ("" before the first), one a tick at most
-- while an event runs (fewer past SPLITS a key). the last key's text is shown as written
local function says(events, clock, tick, curves)
  local ev, times, out, last = channel(events, clock, nil, curves, ""), {}, {}, ""
  local function say(t)
    local i = cursor(ev, t)
    local k, n = ev[i], ev[i + 1]
    local text = n and typed(k.v, n.v, k.y and n.t ~= k.t and k.y((t - k.t) / (n.t - k.t)) or 0) or k.v
    if text ~= last then out[#out + 1], last = ('{"time":%.9g,"text":%s}'):format(t / tick, quote(text)), text end
  end
  table.sort(stamps({ ev }, times))
  local budget = SPLITS * #times
  for j, a in ipairs(times) do
    local i, gap = cursor(ev, a), (times[j + 1] or a) - a
    local n = ev[i + 1] and ev[i].y and ev[i].v ~= ev[i + 1].v and math.ceil(gap / tick) or 1
    local m = math.min(n, math.max(1, budget))
    budget = budget - m
    for k = 0, m - 1 do say(a + k * (m < n and gap / m or tick)) end
  end
  return table.concat(out, ",")
end

-- a GIF's length in ms, the sum of its frames' delays (hundredths of a second), read without its pixels
local function length(gif)
  local function byte(i) return gif:byte(i) or 0 end
  local function colors(packed) return packed >= 128 and 3 << (packed % 8 + 1) or 0 end
  local function blocks(i)
    while byte(i) ~= 0 do i = i + byte(i) + 1 end
    return i + 1
  end
  local i, delay, sum = 14 + colors(byte(11)), 0, 0
  while true do
    local b = byte(i)
    if b == 0x21 then
      if byte(i + 1) == 0xF9 then delay = (byte(i + 4) + byte(i + 5) * 256) * 10 end
      i = blocks(i + 2)
    elseif b == 0x2C then
      sum, delay = sum + delay, 0
      i = blocks(i + 11 + colors(byte(i + 9)))
    else
      return sum
    end
  end
end

-- how many times a GIF `long` ms long has played, as keys (parse_gif_events): from 0 it plays on, an event sets
-- where it is and from its end it plays on from there. Phira wraps it to 0 at each loop's end, these count on (the
-- same frame), and it holds after its loops up to 2000 s
local function played(events, clock, curves, long)
  local ev, rep = { { t = 0, v = 0, y = LINEAR } }, 0
  -- the loops ending before t from rep on: a key where the first ends, rep past them, and how many. the count is
  -- guessed then set to what testing one loop at a time gives
  local function loops(t)
    local n = math.max(0, math.ceil((t * 1000 - rep) / long))
    while n > 0 and t <= (rep + (n - 1) * long) / 1000 do n = n - 1 end
    while t > (rep + n * long) / 1000 do n = n + 1 end
    if n > 0 then ev[#ev + 1] = { t = rep / 1000, v = 1, y = LINEAR } end
    rep = rep + n * long
    return n
  end
  for _, e in ipairs(events) do
    local s, f = clock(e.startTime), clock(e.endTime)
    local n = loops(s)
    ev[#ev + 1] = { t = s, v = 1 - (rep - s * 1000) / long + n }
    ev[#ev + 1] = { t = s, v = e.start, y = tween(e, curves) }
    ev[#ev + 1] = { t = f, v = e["end"], y = LINEAR }
    -- Phira's next loop in whole ms, 0 when before it (an unsigned cast)
    local x = f * 1000 + long * (1 - e["end"])
    rep = x > 0 and math.floor(x + 0.5) or 0
  end
  local n = loops(2000)
  if n > 1 then ev[#ev + 1] = { t = (rep - long) / 1000, v = n } end
  return tops(ev)
end

-- a control list (posControl...) as points [distance, value] in floor units, nil at Phira's default: each point
-- eases to the next by the next one's easing (parse_ctrl_events), the first run back 2 floor units before it
local function control(list, key, tol, relative)
  if not list or not list[1] or #list == 2 and list[1].easing == 1 and abs(list[1][key] - 1) < 1e-4 then return end
  local ev = {}
  for i, e in ipairs(list) do
    local n = list[i + 1]
    ev[i] = { t = e.x / 540, v = e[key], y = n and CURVE[easing(n.easing)] }
  end
  tops(ev)
  local segs = bake(function(d, left) return { bounded(ev, d, left) } end, stamps({ ev }, { ev[1].t - 2 }), { tol },
    relative)
  local out = {}
  for i, g in ipairs(segs) do
    if i == 1 or g.va[1] ~= segs[i - 1].vb[1] then out[#out + 1] = ("[%.9g,%.9g]"):format(g.a, g.va[1]) end
    if g.b > g.a then out[#out + 1] = ("[%.9g,%.9g]"):format(g.b, g.vb[1]) end
  end
  return "[" .. table.concat(out, ",") .. "]"
end

-- what a value of extra.json is to Phira, tried in its order: 1 a number, 2 a vec2, 4 a colour (0 to 255 each)
local function shape(v)
  if type(v) == "number" then return 1 end
  if type(v) ~= "table" then return end
  for _, x in ipairs(v) do
    if type(x) ~= "number" then return end
  end
  if #v == 2 then return 2 end
  for _, x in ipairs(v) do
    if x % 1 ~= 0 or x < 0 or x > 255 then return end
  end
  return #v == 4 and 4 or nil
end

-- extra.json's effects and videos as the chart's keys, failing where Phira does. its times are beats of its own bpm,
-- in ticks here, baked up to maxTime. an effect or a video whose file the package lacks (has(name)) is left out
local function extraKeys(text, tick, has, maxTime)
  local ok, extra = pcall(json.decode, text)
  local function invalid() error("its extra.json is invalid", 0) end
  if not ok or type(extra) ~= "table" or type(extra.bpm) ~= "number" and type(extra.bpm) ~= "table"
    or extra.effects ~= nil and type(extra.effects) ~= "table"
    or extra.videos ~= nil and type(extra.videos) ~= "table" then
    invalid()
  end
  -- a time as Phira takes it: three whole numbers, the last two not below 0
  local function triple(t)
    if type(t) ~= "table" or #t ~= 3 then invalid() end
    for i = 1, 3 do
      local x = t[i]
      if type(x) ~= "number" or x % 1 ~= 0 or i > 1 and x < 0 then invalid() end
    end
    return t
  end
  -- a time Phira makes NaN of (0 / 0)
  local function none(t) return t[2] == 0 and t[3] == 0 end
  local bpms = { { startTime = { 0, 0, 1 }, bpm = extra.bpm } }
  if type(extra.bpm) == "table" then
    bpms = {}
    for i, b in ipairs(extra.bpm) do
      if type(b) ~= "table" or type(b.bpm) ~= "number" or triple(b.time)[3] == 0 then invalid() end
      bpms[i] = { startTime = b.time, bpm = b.bpm }
    end
    if not bpms[1] then invalid() end
  end
  local _, clock = newClock(bpms)
  -- events of values of kind k, which Phira takes only whole. false when one is at no time: Phira's value is NaN
  -- around it, so the value is left out
  local function checked(list, k)
    local fine = true
    for _, e in ipairs(list) do
      if type(e) ~= "table" or shape(e.start) ~= k or shape(e["end"]) ~= k or type(e.easingType) ~= "number" then
        invalid()
      end
      fine = fine and not none(triple(e.startTime)) and not none(triple(e.endTime))
    end
    return fine
  end
  -- the times to bake a channel at from s to f, the chart's end at most
  local function within(ev, s, f)
    f = math.max(s, math.min(f, maxTime))
    local times = { s, f }
    for _, key in ipairs(ev) do
      if key.t > s and key.t < f then times[#times + 1] = key.t end
    end
    return times
  end

  -- an effect's var from s to f: a fixed value or official events, nil for none
  local function var(v, s, f)
    local k = shape(v)
    if k then return k == 1 and ("%.9g"):format(v) or numbers(v, k == 4 and 255 or 1) end
    if v == nil then return end
    if type(v) ~= "table" then invalid() end
    if not v[1] then return end
    if type(v[1]) ~= "table" then invalid() end
    k = shape(v[1].start)
    if not k then invalid() end
    -- an effect that never shows has its vars checked only
    if not (checked(v, k) and s < f) then return end
    local list = {}
    for c = 1, k do list[c] = extraChannel(v, clock, k > 1 and c or nil) end
    local tol = k == 4 and 1 or 0.001
    local segs = bake(function(t, left)
      local x = {}
      for c, ev in ipairs(list) do x[c] = bounded(ev, t, left) end
      return x
    end, within(list[1], s, f), { tol, tol, tol, tol }, k ~= 4)
    if k == 1 then return "[" .. official(segs, tick, SEGMENT, pair) .. "]" end
    local d = k == 4 and 255 or 1
    return "[" .. official(segs, tick, LISTS, function(va, vb) return numbers(va, d), numbers(vb, d) end) .. "]"
  end

  -- the alpha or dim of a video playing from s: a number or official events, nil at `rest`, which is held before them
  local function level(v, rest, s)
    if v == nil or v == rest then return end
    if type(v) == "number" then return ("%.9g"):format(v) end
    if type(v) ~= "table" then invalid() end
    if not (checked(v, 1) and v[1] and s < math.huge) then return end
    local ev = extraChannel(v, clock, nil, rest)
    local segs = bake(function(t, left) return { bounded(ev, t, left) } end, within(ev, s, maxTime), { TOL.a })
    for _, g in ipairs(segs) do
      if g.va[1] ~= rest or g.vb[1] ~= rest then return "[" .. official(segs, tick, SEGMENT, pair) .. "]" end
    end
  end

  local effects, videos = {}, {}
  for _, e in ipairs(extra.effects or {}) do
    if type(e) ~= "table" or type(e.shader) ~= "string" then invalid() end
    local s, f, shader = clock(triple(e.start)), clock(triple(e["end"])), e.shader
    local parts, file = { '"shader":' .. quote(shader) }, shader:sub(1, 1) == "/" and shader:sub(2)
    if file then
      parts[1] = '"file":' .. quote(file)
    elseif not PRESETS[shader] then
      error(("it uses the unknown shader %s"):format(shader), 0)
    end
    -- an end at no time (n / 0) is never reached
    parts[2], parts[3] = ('"start":%.9g'):format(s / tick), ('"end":%.9g'):format(math.min(f / tick, LAST))
    if e.global == true then parts[#parts + 1] = '"global":1' end
    local names, vars = {}, {}
    for name in pairs(type(e.vars) == "table" and e.vars or {}) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
      local v = var(e.vars[name], s, f)
      if v then vars[#vars + 1] = quote(name) .. ":" .. v end
    end
    if vars[1] then parts[#parts + 1] = '"vars":{' .. table.concat(vars, ",") .. "}" end
    -- Phira shows an effect from its start until its end: one ending first or at NaN never shows
    if s < f and (not file or has(file)) then effects[#effects + 1] = "{" .. table.concat(parts, ",") .. "}" end
  end
  for _, v in ipairs(extra.videos or {}) do
    local scale = type(v) == "table" and (v.scale or "cropCenter")
    if not scale or type(v.path) ~= "string" or scale ~= "cropCenter" and scale ~= "inside" and scale ~= "fit" then
      invalid()
    end
    -- a path from the root is the same file, as Phira reads a shader's
    local path = v.path:gsub("^/", "")
    local from = clock(triple(v.time or { 0, 0, 1 }))
    local parts = { '"file":' .. quote(path), ('"time":%.9g'):format(from / tick) }
    if scale ~= "cropCenter" then parts[#parts + 1] = '"scale":' .. quote(scale) end
    local alpha, dim = level(v.alpha, 1, from), level(v.dim, 0, from)
    if alpha then parts[#parts + 1] = '"alpha":' .. alpha end
    if dim then parts[#parts + 1] = '"dim":' .. dim end
    -- one starting at NaN or never doesn't play
    if from < math.huge and has(path) then videos[#videos + 1] = "{" .. table.concat(parts, ",") .. "}" end
  end
  return effects, videos
end

local M = { newClock = newClock }

-- the chart (RPE json, decoded) as official chart json and its extras' json (nil without any), what
-- phigrospp.tophc takes. `pkg` is the .pez it came in, nil for none: `info` its manifest, `extra` its extra.json,
-- file(name) a file of it, has(name) whether it has one, `pec` for a PEC chart. yields between lines
function M.convert(chart, pkg)
  chart.BPMList = timed(chart.BPMList)
  for _, l in ipairs(chart.judgeLineList) do
    l.notes = l.notes and timed(l.notes)
    local holders = layersOf(l)
    holders[#holders + 1] = l.extended or {}
    for _, holder in ipairs(holders) do
      for _, key in ipairs(TIMED) do holder[key] = holder[key] and timed(holder[key]) end
    end
  end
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

  -- whether the package has a file the chart names, which isn't shown without it
  local function has(name) return not (pkg and pkg.has) or pkg.has(name) end

  local curves = beziers(chart)
  -- Phira eases an RPE chart's speed events only when the package asks, the speed itself from RPE 1.7 on and the
  -- height before
  local info = pkg and pkg.info or {}
  local easedSpeed = yes(info.useRpe170Speed) and not pkg.pec
  local modern = version(chart.META.RPEVersion) >= 170
  -- Phira's end of the chart (max_time): a second past the last note, move, turn, fade, scale or text
  local maxTime = finish
  local function upto(events)
    for _, e in ipairs(events or {}) do maxTime = math.max(maxTime, clock(e.endTime)) end
  end
  for _, l in ipairs(lines) do
    for _, layer in ipairs(layersOf(l)) do
      for _, key in ipairs { "alphaEvents", "moveXEvents", "moveYEvents", "rotateEvents" } do upto(layer[key]) end
    end
    local ext = l.extended or {}
    upto(ext.scaleXEvents)
    upto(ext.scaleYEvents)
    upto(ext.textEvents)
  end
  maxTime = maxTime + 1
  local effects, videos = {}, {}
  if pkg and pkg.extra then effects, videos = extraKeys(pkg.extra, tick, has, maxTime) end

  -- a line's event lists of one kind, one per layer that has some
  local function channels(l, key, scale)
    local out = {}
    for _, layer in ipairs(layersOf(l)) do
      local events = layer[key]
      if events and events[1] then out[#out + 1] = channel(events, clock, scale, curves) end
    end
    return out
  end

  local xs, ys, rot, fathers = {}, {}, {}, {}
  for i, l in ipairs(lines) do
    xs[i], ys[i] = channels(l, "moveXEvents", 1), channels(l, "moveYEvents", 1)
    rot[i] = channels(l, "rotateEvents", -1) -- RPE turns clockwise, the official format counterclockwise
    fathers[i] = (l.father or -1) + 1 -- as Phira, a line without one has none
  end
  -- as Phira, a parent must be a line and no line may be its own parent's parent
  for i in ipairs(lines) do
    local seen, f = { [i] = true }, fathers[i]
    while f ~= 0 do
      if not lines[f] then error("a line's parent isn't one of its lines", 0) end
      if seen[f] then error("its lines are their own parents", 0) end
      seen[f], f = true, fathers[f]
    end
  end

  -- a line's angle, its parent's added when it turns with it
  local function turn(i, t, left)
    local own, father = total(rot[i], t, left), fathers[i]
    return lines[i].rotateWithFather and father >= 1 and own + turn(father, t, left) or own
  end

  -- a line's place in RPE pixels: a child moves in its parent's rotated frame
  local function place(i, t, left)
    local x, y = total(xs[i], t, left), total(ys[i], t, left)
    local father = fathers[i]
    if father < 1 then return x, y end
    local fx, fy = place(father, t, left)
    local r = math.rad(turn(father, t, left))
    return fx + x * math.cos(r) - y * math.sin(r), fy + x * math.sin(r) + y * math.cos(r)
  end

  -- when a line or one above it starts or ends a move or a turn
  local function lineage(i, times)
    stamps(xs[i], stamps(ys[i], stamps(rot[i], times)))
    return fathers[i] >= 1 and lineage(fathers[i], times) or times
  end

  -- an extended event list as baked segments, nil when it never leaves `rest`: a scale (rest 1), an angle (0) or a
  -- colour's three values (255). `lead` is held from 0 to the first event
  local function extended(events, tol, rest, lead)
    local list, parts = {}, events and events[1] and (type(events[1].start) == "table" and 3 or 1) or 0
    for c = 1, parts do
      local part = events
      if parts == 3 then
        part = {}
        for k, e in ipairs(events) do
          part[k] = setmetatable({ start = e.start[c], ["end"] = e["end"][c] }, { __index = e })
        end
      end
      list[c] = channel(part, clock, 1, curves, lead)
    end
    if not list[1] then return end
    local segs = bake(function(t, left)
      local v = {}
      for c, ev in ipairs(list) do v[c] = bounded(ev, t, left) end
      return v
    end, stamps(list, { 0 }), { tol, tol, tol }, rest == 1)
    for _, g in ipairs(segs) do
      for c, x in ipairs(g.va) do
        if x ~= rest or g.vb[c] ~= rest then return segs end
      end
    end
  end

  local out, extras, any, ui = {}, {}, false, false
  for i, l in ipairs(lines) do
    if coroutine.isyieldable() then coroutine.yield() end
    local ext = l.extended or {}
    -- an image the package lacks or an empty text draws nothing, a text is only on a plain line, and a paint line
    -- (Phira's brush) only stamps while its radius is above 0
    local texture = l.Texture ~= "line.png" and l.Texture or nil
    local lost = texture and not has(texture)
    if lost then texture = nil end
    local paints = not texture and not lost and ext.paintEvents
    local brush = paints and extended(paints, TOL.x, -1, -1)
    local positive = false
    for _, g in ipairs(brush or {}) do positive = positive or g.va[1] > 0 or g.vb[1] > 0 end
    if not positive then brush = nil end
    local blank = lost or paints and not brush or not texture and not paints and ext.textEvents and not ext.textEvents[1]
    local words = not texture and not blank and not paints and ext.textEvents
    local tint, wide, tall
    if not blank then
      tint, wide, tall = extended(ext.colorEvents, TOL.c, 255, 255), extended(ext.scaleXEvents, TOL.s, 1),
        extended(ext.scaleYEvents, TOL.s, 1)
    end
    -- a GIF's frames are read where it is drawn, its length here
    local gif = texture and ext.gifEvents and pkg and pkg.file and length(pkg.file(texture))
    -- the game can only draw a plain line, so such a line is hidden there and the extras say how it shows
    local drawn = texture or words or brush or l.attachUI or tint or wide or tall
    local alpha = channels(l, "alphaEvents", 1 / 255)
    local fades = bake(function(t, left)
      return { math.min(1, math.max(0, total(alpha, t, left))) }
    end, stamps(alpha, { 0 }), { TOL.a })
    local hide = hidden(bake(function(t, left) return { total(alpha, t, left) * 255 } end,
      stamps(alpha, { 0 }), { 0.5 }), tick)
    local shown, above, below, fakeAbove, fakeBelow = false, {}, {}, {}, {}
    for _, g in ipairs(fades) do shown = shown or not blank and (g.va[1] ~= 0 or g.vb[1] ~= 0) end

    -- the line's speed as steps whose value is Phira's height gained over them by their length, so notes are where
    -- it puts them: one step where the speed holds, else 50 ms ones. past the end nothing moves
    local layers = {}
    for _, layer in ipairs(layersOf(l)) do
      if layer.speedEvents and layer.speedEvents[1] then layers[#layers + 1] = layer.speedEvents end
    end
    local heights = easedSpeed and easedHeights(layers, clock, maxTime, curves, modern)
      or legacyHeights(layers, clock, maxTime)
    local function height(t, left)
      local sum = 0
      for _, ev in ipairs(heights) do sum = sum + at(ev, t, left) end
      return sum
    end
    local bounds, sp = { 0, maxTime }, {}
    for _, ev in ipairs(heights) do
      for _, k in ipairs(ev) do
        if k.t < maxTime then bounds[#bounds + 1] = k.t end
      end
    end
    table.sort(bounds)
    local function step(a, b)
      local v, p = (height(b, true) - height(a)) / (b - a), sp[#sp]
      if p and p.v == v then p.b = b else sp[#sp + 1] = { a = a, b = b, v = v } end
    end
    local budget = SPLITS * #bounds
    for k = 2, #bounds do
      local a, b = bounds[k - 1], bounds[k]
      local steady = true
      for _, ev in ipairs(heights) do
        local j = cursor(ev, (a + b) / 2)
        steady = steady and (not ev[j + 1] or not ev[j].y or ev[j].y == LINEAR)
      end
      local n = steady and 1 or math.min(math.ceil((b - a) / 0.05), math.max(1, budget))
      budget = budget - n
      for j = 0, a < b and n - 1 or -1 do step(a + (b - a) * j / n, a + (b - a) * (j + 1) / n) end
    end
    step(maxTime, maxTime + 1000)
    -- the game reads an event's ticks and speed as floats and sums the line's scroll from them: notes are placed on
    -- the same sums, or one resting on its line sits below it by the rounding and isn't drawn
    local fp, speeds = 0, {}
    for k, g in ipairs(sp) do
      local s, e = f32(g.a / tick), f32(g.b / tick)
      g.a, g.b, g.v = s * tick, e * tick, f32(g.v)
      g.fp, fp = fp, fp + (g.b - g.a) * g.v
      speeds[k] = SPEEDS:format(s, k == #sp and LAST or e, g.v)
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
      local fake = n.isFake == 1
      local text, seen = NOTE:format(kind, t0, n.positionX / (W * 0.05625), hold, rate, from),
        look(n, clock(n.startTime), fake, has)
      local list = n.above == 1 and (fake and fakeAbove or above) or fake and fakeBelow or below
      list[#list + 1] = { time = t0, i = k, look = seen, text = fake and text:sub(1, -2) .. seen .. "}" or text }
    end

    local notes = above[1] or below[1] or fakeAbove[1] or fakeBelow[1]
    if notes or shown or l.attachUI then
      local times = lineage(i, { 0 })
      local moves = bake(function(t, left) return { place(i, t, left) } end, times, { TOL.x, TOL.y })
      local turns = bake(function(t, left) return { turn(i, t, left) } end, times, { TOL.r })
      local incline = extended(ext.inclineEvents, TOL.r, 0, 0)
      local looks, more, controls = {}, {}, {}
      local function add(key, value) more[#more + 1] = ('"%s":%s'):format(key, value) end
      local notesAbove, notesBelow = texts(above, looks, 1), texts(below, looks, 0)
      -- Phira draws no note of a line standing for a part of the screen
      if l.attachUI and notes then hide = { SPAN:format(FIRST, LAST) } end
      if fakeAbove[1] then add("fakeAbove", "[" .. texts(fakeAbove) .. "]") end
      if fakeBelow[1] then add("fakeBelow", "[" .. texts(fakeBelow) .. "]") end
      if looks[1] then add("looks", "[" .. table.concat(looks, ",") .. "]") end
      if texture then add("texture", quote(texture)) end
      if words then add("text", "[" .. says(words, clock, tick, curves) .. "]") end
      if brush then add("brush", "[" .. official(brush, tick, SEGMENT, pair) .. "]") end
      if l.attachUI then add("ui", quote(l.attachUI)) end
      if (l.zOrder or 0) ~= 0 then add("z", ("%.9g"):format(l.zOrder)) end
      if tint then add("color", "[" .. official(tint, tick, TINT, rgb) .. "]") end
      if wide then add("scaleX", "[" .. official(wide, tick, SEGMENT, pair) .. "]") end
      if tall then add("scaleY", "[" .. official(tall, tick, SEGMENT, pair) .. "]") end
      if drawn then add("alpha", "[" .. official(fades, tick, SEGMENT, pair) .. "]") end
      if hide[1] then add("hide", "[" .. table.concat(hide, ",") .. "]") end
      if notes and (l.isCover or 1) ~= 1 then add("below", "1") end
      if gif and gif > 0 then
        local ev = played(ext.gifEvents, clock, curves, gif)
        local segs = bake(function(t, left) return { at(ev, t, left) } end, stamps({ ev }, { 0 }), { 0.001 })
        add("gif", "[" .. official(segs, tick, SEGMENT, pair) .. "]")
      end
      if incline then add("incline", "[" .. official(incline, tick, SEGMENT, pair) .. "]") end
      for _, c in ipairs(CONTROLS) do
        local points = control(l[c[1]], c[2], c[4], c[5])
        if points then controls[#controls + 1] = ('"%s":%s'):format(c[3], points) end
      end
      if controls[1] then add("control", "{" .. table.concat(controls, ",") .. "}") end
      out[#out + 1] = LINE:format(bpm, notesAbove, notesBelow, table.concat(speeds, ","),
        official(moves, tick, MOVE, position), official(turns, tick, SEGMENT, pair),
        official((drawn or blank) and ZERO or fades, tick, SEGMENT, pair))
      extras[#out], any, ui = "{" .. table.concat(more, ",") .. "}", any or more[1], ui or l.attachUI
    end
  end

  -- the chart's own keys: its extra.json's, then its manifest's when they aren't Phira's defaults
  local top = {}
  if effects[1] then top[#top + 1] = '"effects":[' .. table.concat(effects, ",") .. "]" end
  if videos[1] then top[#top + 1] = '"videos":[' .. table.concat(videos, ",") .. "]" end
  local dim = number(info.backgroundDim) or 0.6
  if dim ~= 0.6 then top[#top + 1] = ('"dim":%.9g'):format(dim) end
  local aspect, forced = number(info.aspectRatio) or 16 / 9, yes(info.forceAspectRatio)
  if forced or aspect < 16 / 9 - 1e-4 then top[#top + 1] = ('"aspect":%.9g'):format(aspect) end
  if forced then top[#top + 1] = '"forceAspect":1' end
  if ui and yes(info.useAttachUiFix) then top[#top + 1] = '"uiFix":1' end
  return ('{"formatVersion":3,"offset":%.9g,"judgeLineList":[%s]}'):format(chart.META.offset / 1000,
    table.concat(out, ",")), (any or top[1]) and '{"lines":[' .. table.concat(extras, ",") .. "]"
    .. (top[1] and "," .. table.concat(top, ",") or "") .. "}" or nil
end

return M
