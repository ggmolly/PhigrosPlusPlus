-- PhiEditor's text chart (.pec) as the Re:PhiEdit table rpe.lua converts, with the units and rules Phira reads it by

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
      local ease = t[i + #SETS[cmd]] -- cf has none, and Phira reads 0 or an unknown one as linear
      for k, set in ipairs(SETS[cmd]) do
        local list, value = layer[set[1]], t[i + k - 1] * set[2] + set[3]
        -- Phira hides a line's notes at an alpha from -1 to -2, its other negative ones set what isn't converted
        if set[1] == "alphaEvents" and value < 0 and math.floor(-value) ~= 1 then value = 0 end
        list[#list + 1] = {
          n = #list, from = t[3], to = t[i - 1], value = value,
          ease = ease and ease >= 1 and ease <= 29 and ease or 1,
        }
      end
    end
    -- the last note's speed, on its line or the next one
    local speed = l:match("#%s*(%S+)")
    if speed then note.speed = tonumber(speed) end
  end
  for _, l in ipairs(lines) do
    for key, list in pairs(l.eventLayers[1]) do events(list, key == "speedEvents" and 0 or nil) end
  end
  -- Phira takes 150 ms off a PEC offset
  return { BPMList = bpms, META = { offset = tonumber(text:match("[-%d.]+")) - 150 }, judgeLineList = lines }
end

return pec
