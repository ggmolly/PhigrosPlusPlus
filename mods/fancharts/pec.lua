-- PhiEditor's text chart (.pec) as the Re:PhiEdit table rpe.lua converts, with the units and rules Phira reads it by

local newClock = require("rpe").newClock

local TYPES = { n1 = 1, n2 = 2, n3 = 3, n4 = 4 }
-- what a line command sets, as { channel, scale, shift }: PEC's canvas is 2048x1400 from its bottom left corner
local MOVE = { { "moveXEvents", 1350 / 2048, -675 }, { "moveYEvents", 900 / 1400, -450 } }
local ROTATE, ALPHA = { { "rotateEvents", 1, 0 } }, { { "alphaEvents", 1, 0 } }
local SETS = {
  cp = MOVE, cd = ROTATE, ca = ALPHA, cv = { { "speedEvents", 4.5 * 0.83175 / 5.85, 0 } },
  cm = MOVE, cr = ROTATE, cf = ALPHA,
}
local LASTS = { cm = true, cr = true, cf = true } -- these have an end beat, the others set their value at once

local function beat(b) return { b, 0, 1 } end

-- sorted by end then start as Phira does, an event starting inside the one before it waits for its end.
-- `value` is what the channel holds before its first event (its first value when nil)
local function events(list, value)
  table.sort(list, function(a, b)
    if a.to ~= b.to then return a.to < b.to end
    if a.from ~= b.from then return a.from < b.from end
    return a.n < b.n
  end)
  local last = -math.huge
  for i, e in ipairs(list) do
    list[i] = {
      startTime = beat(math.max(e.from, last)), endTime = beat(e.to),
      start = value or e.value, ["end"] = e.value, easingType = e.ease,
    }
    last, value = e.to, e.value
  end
end

local pec = {}

function pec.parse(text)
  local lines, bpms, note = {}, {}
  -- line ids start at 0 and a chart may skip some
  local function line(id)
    for i = #lines + 1, id + 1 do
      lines[i] = { father = -1, Texture = "line.png", notes = {}, eventLayers = { {
        moveXEvents = {}, moveYEvents = {}, rotateEvents = {}, alphaEvents = {}, speedEvents = {},
      } } }
    end
    return lines[id + 1]
  end
  for l in text:gmatch("[^\r\n]+") do
    local t = {}
    for w in l:gmatch("%S+") do t[#t + 1] = tonumber(w) or w end
    local cmd = t[1]
    if cmd == "bp" then
      bpms[#bpms + 1] = { startTime = beat(t[2]), bpm = t[3] }
    elseif TYPES[cmd] then
      local i = cmd == "n2" and 5 or 4 -- a hold has its end beat before its x
      note = {
        type = TYPES[cmd], startTime = beat(t[3]), endTime = beat(t[i - 1]), positionX = t[i] * 675 / 1024,
        above = t[i + 1], isFake = t[i + 2], speed = 1,
      }
      table.insert(line(t[2]).notes, note)
    elseif SETS[cmd] then
      local layer, i = line(t[2]).eventLayers[1], LASTS[cmd] and 5 or 4
      local ease = t[i + #SETS[cmd]] -- cf has none
      for k, set in ipairs(SETS[cmd]) do
        local list, value = layer[set[1]], t[i + k - 1] * set[2] + set[3]
        list[#list + 1] = { n = #list, from = t[3], to = t[i - 1], value = value, ease = ease }
      end
    end
    -- the last note's speed and size, on its line or the next one
    local speed, size = l:match("#%s*(%S+)"), l:match("&%s*(%S+)")
    if speed then note.speed = tonumber(speed) end
    if size then note.size = tonumber(size) end
  end
  local _, clock = newClock(bpms)
  -- Phira shows a line's notes only from (-alpha - 100) / 10 beats before theirs while its alpha is -100 to -999:
  -- as each note's visibleTime, by the alpha when it would show (a change after that isn't followed)
  local function before(alphas, at)
    -- alphas are sorted by end: the last one ended at `at`
    local lo, hi = 0, #alphas
    while lo < hi do
      local mid = (lo + hi + 1) // 2
      if alphas[mid].endTime[1] <= at then lo = mid else hi = mid - 1 end
    end
    local value = alphas[lo] and alphas[lo]["end"]
    local w = value and value < 0 and math.floor(-value)
    return w and w >= 100 and w < 1000 and (w - 100) / 10 or nil
  end
  for _, l in ipairs(lines) do
    local layer, first = l.eventLayers[1], math.huge
    for _, s in ipairs(layer.speedEvents) do first = math.min(first, s.from) end
    -- Phira holds a line at 0 until its first speed rather than running that one back
    if first > 0 then layer.speedEvents[#layer.speedEvents + 1] = { n = -1, from = 0, to = 0, value = 0 } end
    for key, list in pairs(layer) do events(list, key == "speedEvents" and 0 or nil) end
    for _, n in ipairs(l.notes) do
      local at = n.startTime[1]
      local ahead = before(layer.alphaEvents, at)
      ahead = ahead and (before(layer.alphaEvents, at - ahead) or ahead)
      if ahead then n.visibleTime = clock(n.startTime) - clock(beat(at - ahead)) end
    end
    -- Phira hides a line's notes at an alpha from -1 to -2, its other negative ones set what isn't drawn
    for _, e in ipairs(layer.alphaEvents) do
      if e.start < 0 and math.floor(-e.start) ~= 1 then e.start = 0 end
      if e["end"] < 0 and math.floor(-e["end"]) ~= 1 then e["end"] = 0 end
    end
  end
  -- Phira takes 150 ms off a PEC offset
  return { BPMList = bpms, META = { offset = tonumber(text:match("[-%d.]+")) - 150 }, judgeLineList = lines }
end

return pec
