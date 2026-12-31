-- the result screen's timing: a strip under the judgements with the offsets' histogram, and a Stats page with where notes
-- were hit, when it went wrong and the numbers of numbers.lua. they're of the play, or the replay, that just ended

local UE = CS.UnityEngine
local kit, numbers, fancharts = phigrospp.ui, require("numbers"), require("fancharts")
local C, V = kit.colours, kit.view("phigrospp-results")
local SLOPE = CS.SettingItemsManager.InverseSlope
local WINDOWS = { "bad", "good", "perfect" }
local KINDS = { { "tap", "taps" }, { "drag", "drags" }, { "hold", "holds" }, { "flick", "flicks" } }
local OFF, SURE = 8, 50 -- the mean offset in ms worth moving a chart by, and the hits it takes to trust it
local SPEEDS = 512 | 256 -- Half Time and Nightcore, whose offsets aren't the device's
local SLAB = 155 -- from a slab of the result screen to the next one down
local CLEAR = "\255\255\255\0"

local hits, play = {}, nil
local width, height = UE.Screen.width, UE.Screen.height -- of the screen hits are placed on
local windows -- the last hit's, in ms: at the song's end the game put back those without modifiers

on("song", function()
  hits, play, width, height = {}, nil, UE.Screen.width, UE.Screen.height
end)
on("restart", function() hits = {} end)

on("hit", function(hit)
  local Judge = CS.JudgeControl
  windows = { perfect = Judge.PerfectTimeRange * 1000, good = Judge.GoodTimeRange * 1000, bad = Judge.BadTimeRange * 1000 }
  hits[#hits + 1] = hit
end)

on("finish", function(result)
  if #hits == 0 then return end
  for _, hit in ipairs(hits) do
    hit.timing = phigrospp.replay.timing(hit)
    if hit.timing then hit.offset = hit.offset or 0 end
    if hit.x then hit.x, hit.y = hit.x / width, hit.y / height end
  end
  local _, length = phigrospp.time()
  play = { chart = playing(), result = result, hits = hits, numbers = numbers(hits), length = length,
    own = not replaying() and phigrospp.modifiers.play() & SPEEDS == 0, windows = windows }
  hits = {}
end)

local function percent(x) return x and ("%.2f%%"):format(math.floor(x * 10000 + 1e-6) / 100) or "-" end
local function signed(x) return x and ("%+.1f ms"):format(x) or "-" end
local function clock(t) return ("%d:%02d"):format(t // 60, t // 1 % 60) end

-- the histogram of the offsets up to the goods', or 180 ms of the bads', each bar in the colours of its hits as the
-- windows of challenge mode and Hard Rock move. returns what holds its bars and where an offset is across it
local function histogram(parent, x, y, wide, high)
  local n = play.numbers
  local span = math.min(play.windows.bad, math.max(180, play.windows.good))
  local function at(ms) return x + (ms / span + 1) * wide / 2 end
  for _, window in ipairs(WINDOWS) do
    local reach, c = math.min(span, play.windows[window]), C[window]
    kit.rect(parent, "phigrospp-window", { at(-reach), y }, { at(reach) - at(-reach), high }, { c[1], c[2], c[3], 0.12 }, { 0, 0 })
  end
  local most, bars = 1, kit.group(parent, "phigrospp-bars")
  bars.anchoredPosition = { 0, y }
  for _, bin in pairs(n.bins) do most = math.max(most, bin.perfect + bin.good + bin.bad) end
  for i, bin in pairs(n.bins) do
    local left, right = at(math.max(i * n.STEP, -span)), at(math.min((i + 1) * n.STEP, span))
    local up = 0
    for _, window in ipairs(right > left and WINDOWS or {}) do
      local tall = high * 0.94 * bin[window] / most
      if tall > 0 then
        kit.rect(bars, "phigrospp-bar", { left, up }, { right - left, tall }, C[window], { 0, 0 })
      end
      up = up + tall
    end
  end
  kit.rect(parent, "phigrospp-zero", { at(0), y }, { 2, high }, C.dim, { 0.5, 0 })
  if n.mean then
    kit.rect(parent, "phigrospp-mean", { at(math.max(-span, math.min(span, n.mean))), y }, { 3, high }, C.gold, { 0.5, 0 })
  end
  return bars, at
end

-- the strip goes on under the slab of the judgements, slides in with it and leans as it does
local function strip(over)
  local n, font = play.numbers, over.earlyText.font
  if n.timed == 0 then return end
  local slab = over.earlyText.transform.parent.parent
  local wide, high = slab.rect.m_Width, slab.rect.m_Height
  -- the game's slabs lean inside of their box, kit.bar's out of it
  local bar = kit.bar(slab, "phigrospp-timing", { (high - SLAB) * SLOPE, high - SLAB }, { wide - high * SLOPE, high },
    { 0, 0, 0, 0.5 }).transform
  histogram(bar, 30, 16, 290, high - 32)
  for _, stat in ipairs({ { 342, "Mean", signed(n.mean) }, { 505, "Timing accuracy", percent(n.timing) } }) do
    kit.text(bar, "phigrospp-timing-name", font, { stat[1], 80 }, { 0, 0 }, 20, 3).text = stat[2] -- MiddleLeft
    kit.text(bar, "phigrospp-timing-value", font, { stat[1], 40 }, { 0, 0 }, 30, 3).text = stat[3]
  end
  -- the camera of this canvas only draws its layer
  local parts, layer = bar.gameObject:GetComponentsInChildren(il2cpp.typeof(UE.Transform), true), slab.gameObject.layer
  for i = 0, #parts - 1 do parts[i].gameObject.layer = layer end
end

local function bytes(colour, a)
  return string.char(colour[1] * 255 // 1, colour[2] * 255 // 1, colour[3] * 255 // 1, a * 255 // 1)
end
local INK = { perfect = bytes(C.perfect, 0.55), good = bytes(C.good, 1), bad = bytes(C.bad, 1), miss = bytes(C.white, 0.8) }
local ORDER = { "perfect", "good", "bad", "miss" } -- the later ones are drawn over the others

-- a picture of the hits place(hit) gives an x (and a y) from 0 to 1 for: a diamond each, a tick from the bottom
-- without y. a chart has too many for an Image each
local function scatter(parent, pos, size, radius, place)
  local wide, high, rows = size[1], size[2], {}
  for y = 0, high - 1 do rows[y] = {} end
  local function run(y, from, to, ink)
    for x = math.max(0, from), rows[y] and math.min(wide - 1, to) or -1 do rows[y][x] = ink end
  end
  for _, judgement in ipairs(ORDER) do
    for _, hit in ipairs(play.hits) do
      local x, y
      if hit.judgement == judgement then x, y = place(hit) end
      if x then
        x = math.floor(x * wide)
        if y then
          y = math.floor(y * high)
          for d = -radius, radius do run(y + d, x - radius + math.abs(d), x + radius - math.abs(d), INK[judgement]) end
        else
          for row = 0, high // 6 do run(row, x, x + 1, INK[judgement]) end
        end
      end
    end
  end
  local pixels, line = {}, {}
  for y = 0, high - 1 do
    local row = rows[y]
    for x = 0, wide - 1 do line[x + 1] = row[x] or CLEAR end
    pixels[y + 1] = table.concat(line)
  end
  local texture = phigrospp.raster(wide, high, table.concat(pixels))
  kit.place(parent, "phigrospp-hits", UE.UI.RawImage, pos, size, { 0, 0 }).texture = texture
  return texture
end

local pictures = {} -- the page's textures, which nothing else frees when it's opened many times

local function title(root, x, y, text) V.text(root, { x, y }, 26, text, C.dim) end

-- texts from right to left, each { text, colour }
local function legend(root, right, y, texts)
  for i = #texts, 1, -1 do
    right = right - V.text(root, { right, y }, 26, texts[i][1], texts[i][2], 5, { 1, 0.5 }).preferredWidth - 28 -- MiddleRight
  end
end

local function hitMap(root, x, y, wide, high)
  title(root, x, y + high + 26, "Where notes were hit")
  kit.rect(root, "phigrospp-map", { x, y }, { wide, high }, C.faint, { 0, 0 })
  kit.rect(root, "phigrospp-half", { x + wide / 2, y }, { 2, high }, C.faint, { 0.5, 0 })
  pictures[1] = scatter(root, { x, y }, { wide, high }, 4, function(hit) return hit.x, hit.y end)
end

local function offsets(root, x, y, wide, high)
  title(root, x, y + high + 26, "Offsets")
  legend(root, x + wide, y + high + 26, { { "Early " .. play.result.early, C.white }, { "Late " .. play.result.late, C.white } })
  local bars, at = histogram(root, x, y + 40, wide, high - 40)
  local good, perfect = play.windows.good, play.windows.perfect
  for _, ms in ipairs({ -good, -perfect, 0, perfect, good }) do
    V.text(root, { at(ms), y + 16 }, 22, ("%.0f"):format(ms), C.dim, 4, { 0.5, 0.5 }) -- MiddleCenter
  end
  local start = now()
  local function grow()
    local grown = kit.slide(start, 0.8)
    bars.localScale = { 1, grown, 1 }
    return grown == 1
  end
  grow()
  kit.everyFrame({ transform = bars, frame = grow })
end

-- every offset at its time in the song, late ones up, with a tick for each miss
local function timeline(root, x, y, wide, high)
  local n, r, length = play.numbers, play.result, play.length
  title(root, x, y + high + 26, n.worst and ("The %d seconds from %s cost the most, %s of accuracy"):format(n.SECTION,
    clock(n.worst.from), percent(n.worst.lost)) or "Every note was perfect")
  legend(root, x + wide, y + high + 26, { { "Perfect " .. r.perfect, C.perfect }, { "Good " .. r.good, C.good },
    { "Bad " .. r.bad, C.bad }, { "Miss " .. r.miss, C.white } })
  kit.rect(root, "phigrospp-song", { x, y }, { wide, high }, C.faint, { 0, 0 })
  if n.worst then
    local from, to = n.worst.from / length, math.min(1, (n.worst.from + n.SECTION) / length)
    kit.rect(root, "phigrospp-worst", { x + from * wide, y }, { (to - from) * wide, high }, C.faint, { 0, 0 })
  end
  kit.rect(root, "phigrospp-zero", { x, y + high / 2 }, { wide, 2 }, C.faint)
  pictures[2] = scatter(root, { x, y }, { wide, high }, 3, function(hit)
    if hit.timing then return hit.t / length, 0.5 + hit.offset / play.windows.bad / 2 end
    if hit.judgement == "miss" then return hit.t / length end
  end)
  V.text(root, { x + 10, y + high - 16 }, 20, "Late", C.dim)
  V.text(root, { x + 10, y + 16 }, 20, "Early", C.dim)
  for t = 0, length, length > 240 and 60 or 30 do
    V.text(root, { x + t / length * wide, y - 18 }, 22, clock(t), C.dim, t == 0 and 3 or 4, { t == 0 and 0 or 0.5, 0.5 })
  end
end

-- a row of slanted tiles as wide together as `wide`, each { value, label }, from their top left
local function tiles(root, x, y, wide, list)
  local high, gap = 84, 16
  local each = (wide + gap) / #list - gap
  for i, tile in ipairs(list) do
    local middle = (each - high * SLOPE) / 2
    local shape = kit.bar(root, "phigrospp-tile", { x + (i - 1) * (each + gap), y }, { each, high }, C.faint).transform
    V.text(shape, { middle, 54 }, 34, tile[1], C.white, 4, { 0.5, 0.5 }) -- MiddleCenter
    V.text(shape, { middle, 20 }, 20, tile[2], C.dim, 4, { 0.5, 0.5 })
  end
end

-- the mean offset when it's clearly off, for the player's own play
local function advised()
  local n = play.numbers
  local ms = n.mean and math.floor(n.mean + 0.5) or 0
  return play.own and n.timed >= SURE and math.abs(ms) >= OFF and ms or nil
end

-- the song's name, and what to do of an offset that's clearly off, which only a fan chart keeps for itself. the game's
-- setting goes 5 ms at a time
local function top(root)
  local chart, ms, wide = play.chart, not play.moved and advised(), 0
  local fan = fancharts.chart(chart.id)
  if ms and fan then
    wide = 480
    V.action(root, { V.width - V.left - wide, V.top + 38 }, wide, ("Add %+d ms to its offset"):format(ms), function()
      play.moved = true
      fancharts.retime(fan, fan.offset + ms)
      toast(("%s now plays with an offset of %g ms"):format(chart.name, fan.offset))
      V.part("top", "moved", top)
    end)
  elseif ms then
    wide = V.text(root, { V.width - V.left, V.top }, 28, ("A Chart Offset %d ms %s would centre your hits"):format(
      (math.abs(ms) + 2) // 5 * 5, ms > 0 and "higher" or "lower"), C.gold, 5, { 1, 0.5 }).preferredWidth -- MiddleRight
  end
  V.back(root, V.hide)
  local x = 170 + V.text(root, { 170, V.top }, 56, "Stats").preferredWidth + 32
  V.text(root, { x, V.top }, 32, ("%s  %s %s"):format(chart.name, chart.difficulty, chart.level), C.dim, 3, nil,
    V.width - V.left - wide - 40 - x)
end

local function body(root)
  local n, left, wide = play.numbers, V.left, V.width - 2 * V.left
  local across = math.floor(420 * width / height)
  hitMap(root, left, 510, across, 420)
  offsets(root, left + across + 50, 510, wide - across - 50, 420)
  timeline(root, left, 262, math.floor(wide), 180)
  local lean = 100 * SLOPE -- the second row is that much further left, as the tiles go down
  tiles(root, left + lean, 214, wide - lean, {
    { signed(n.mean), "Mean" },
    { n.deviation and ("%.1f ms"):format(n.deviation) or "-", "Standard deviation" },
    { n.deviation and ("%.1f"):format(n.deviation * 10) or "-", "Unstable rate" },
    { percent(n.timing), "Timing accuracy" },
    { ("%d"):format(n.streak), "Perfects in a row" },
    { ("%.1f"):format(n.held), "Best notes/s held" },
  })
  local second = {}
  for i, kind in ipairs(KINDS) do
    local g = n.kinds[kind[1]]
    second[i] = { percent(g.accuracy), ("%d %s"):format(g.n, kind[2]) }
  end
  for _, half in ipairs({ { n.left, "Left half" }, { n.right, "Right half" } }) do
    second[#second + 1] = { percent(half[1].accuracy), half[1].mean and ("%s, %s"):format(half[2], signed(half[1].mean)) or half[2] }
  end
  tiles(root, left, 114, wide - lean, second)
end

local function open()
  V.show("stats")
  -- darker than other screens: the result screen's own numbers would show between ours
  V.part("shade", "", function(root) kit.rect(root, "phigrospp-shade", { 0, 0 }, { V.width, V.height }, { 0, 0, 0, 0.92 }, { 0, 0 }) end)
  for _, picture in pairs(pictures) do UE.Object.Destroy(picture) end
  pictures = {}
  V.part("top", play.moved, top)
  V.part("body", "", body)
end

on("scene", function(name)
  if name ~= "LevelOver" or not play then return end
  strip(UE.Object.FindObjectOfType(CS.LevelOverControl))
  kit.resultButton("Stats", open)
end)
