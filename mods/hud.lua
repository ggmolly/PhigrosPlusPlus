-- provisional grade and accuracy under the score, judgment counts under COMBO, osu! style hit error bar at the bottom

local UE = CS.UnityEngine

-- same colors as phigros.tools (web/src/components/primitives.tsx)
local hex, colours = phigrospp.ui.colour, phigrospp.ui.colours

local PHI, FC, WHITE, GREY = hex("#f5f25b"), hex("#4f8df5"), { 1, 1, 1, 1 }, hex("#a0a0a0")

-- windows in ms, read from the game when a song starts and again when they change (a practice's challenge timing)
local JUDGE = {
  perfect = { colour = colours.perfect },
  good = { colour = colours.good },
  bad = { colour = colours.bad },
}

-- sizes are in canvas units (the score font is 50) or relative to the score font size
local LAYOUT = {
  infoSize = 0.55,
  infoGap = 0.12,
  phiLift = 0.12, -- φ sits low in this font
  barLength = 420,
  barThickness = 3,
  tickLength = 16,
  tickThickness = 3,
  ticks = 50, -- osu! max_concurrent_judgements
}

local function place(component, anchor, pos, size)
  local t = component.transform
  t.anchorMin = anchor
  t.anchorMax = anchor
  t.pivot = anchor
  t.anchoredPosition = pos
  t.sizeDelta = size
  return t
end

-- a plain rectangle: an Image without sprite
local function rectangle(parent, layer, name, colour, pos, size)
  local go = UE.GameObject(name)
  go.layer = layer
  local image = go:AddComponent(UE.UI.Image)
  image.transform:SetParent(parent, false)
  image.raycastTarget = false
  image.color = colour
  return image, place(image, { 0.5, 0.5 }, pos, size)
end

-- a text in the font of another, as its child so it follows it when a chart moves it (attachUI). pos is from the
-- bottom left of its rect
local function textOn(source, name, fontSize, pos, size, alignment, pivot)
  local text = phigrospp.ui.text(source.transform, name, source.font, pos, size, fontSize, alignment, pivot)
  text.gameObject.layer, text.color = source.gameObject.layer, source.color
  return text
end

-- the biggest RectTransform above the score is the whole HUD area
local function canvasOf(score)
  local best, bestArea = nil, -1
  local t = score.transform.parent
  while t and il2cpp.classof(t) == UE.RectTransform do
    local rect = t.rect
    if rect.m_Width * rect.m_Height > bestArea then best, bestArea = t, rect.m_Width * rect.m_Height end
    t = t.parent
  end
  return best
end

-- a line under the COMBO label, as its child so it follows the label's slide in and size
local function countsLine(label)
  local size, column = label.fontSize, label.alignment % 3
  -- TextAnchor: same column, upper row
  local line = textOn(label, "phigrospp-counts", size, { 0, 0 }, { 0, 0 }, column, { column / 2, 0 })
  line.text = "0"
  local height = line.preferredHeight
  local rect = label.transform.rect
  -- the label's glyph line is anchored at the top, middle or bottom of its rect, ours starts right below it
  local top = ({ rect.m_Height, (rect.m_Height + height) / 2, height })[label.alignment // 3 + 1]
  line.transform.anchoredPosition = { column / 2 * rect.m_Width, top - height * 2 }
  line.transform.sizeDelta = { math.max(rect.m_Width, 400), height }
  return line
end

local PLAYING = "During a song"
local showGrade = setting("Grade preview", true, { category = PLAYING, hint = "The grade your score is heading to" })
local showAccuracy = setting("Accuracy", true, { category = PLAYING })
local showCounts = setting("Judgment counts", false, { category = PLAYING, was = "Judgement counts",
  hint = "Your Perfect, your Good, then Bad and Miss together" })
local showBar = setting("Timing bar", true, { category = PLAYING, hint = "How early or late each of your taps is" })
local barSize = setting("Timing bar size", 1.0, { 0.5, 2, step = 0.25, unit = "x", shown = showBar, category = PLAYING })
local hud
local pending = {} -- the hits since the last frame, by pairs: kind, ms
local judged = true -- a judgment since the last frame, so the accuracy and grade can change
-- reused for every tick, every frame: the bridge copies their values into the game
local tickColour, tickSize, spot = { 0, 0, 0, 0 }, { 0, 0 }, { 0, 0 }
local Judge = CS.JudgeControl

local function readWindows()
  JUDGE.perfect.window, JUDGE.good.window = Judge.PerfectTimeRange * 1000, Judge.GoodTimeRange * 1000
  JUDGE.bad.window = Judge.BadTimeRange * 1000
end

-- the parts are picked when a song starts, settings can't change during one
local function buildHud(owner, score)
  readWindows()
  local layer, size, alignment = score.gameObject.layer, score.fontSize, score.alignment
  -- our texts have the score's rect and pivot, over it
  local area, pivot = score.transform.rect, score.transform.pivot
  local box, right = { area.m_Width, area.m_Height }, pivot.x * area.m_Width
  -- TextAnchor is row * 3 + column, the line goes under the score whatever its vertical anchor
  local scoreMid = ({ -size / 2, 0, size / 2 })[alignment // 3 + 1]
  local infoSize = math.floor(size * LAYOUT.infoSize + 0.5)
  local infoY = pivot.y * area.m_Height + scoreMid - size / 2 - size * LAYOUT.infoGap - infoSize / 2
  local h = { owner = owner, scoreRight = right, infoY = infoY, infoSize = infoSize }
  local function info(name) return textOn(score, name, infoSize, { right, infoY }, box, alignment, pivot) end

  if showAccuracy() then h.acc = info("phigrospp-acc") end
  if showGrade() then h.grade = info("phigrospp-grade") end
  if showCounts() then h.label, h.counts, h.shown = owner.comboText, countsLine(owner.comboText), {} end
  if not showBar() then return h end

  -- the bar sits as far from the bottom as the score is from the top, on the song title's line
  local canvas = canvasOf(score)
  local barY = -canvas:InverseTransformPoint(score.transform.position).y
  local scale = barSize()
  local thickness, tickLength = LAYOUT.barThickness * scale, LAYOUT.tickLength * scale
  local function x(ms) return math.max(-1, math.min(1, ms / JUDGE.bad.window)) * LAYOUT.barLength * scale / 2 end
  local bands = {}
  for _, kind in ipairs({ "bad", "good", "perfect" }) do
    _, bands[kind] = rectangle(canvas, layer, "phigrospp-bar-" .. kind, JUDGE[kind].colour, { 0, barY },
      { x(JUDGE[kind].window) * 2, thickness })
  end
  h.bands, h.bad = bands, math.floor(JUDGE.bad.window + 0.5)
  rectangle(canvas, layer, "phigrospp-bar-centre", WHITE, { 0, barY }, { 2 * scale, tickLength * 0.6 })
  tickSize[1] = LAYOUT.tickThickness * scale
  local ticks = {}
  for i = 1, LAYOUT.ticks do
    local image, rect = rectangle(canvas, layer, "phigrospp-bar-tick", { 1, 1, 1, 0 }, { 0, barY },
      { tickSize[1], 0 })
    ticks[i] = { image = image, rect = rect, born = 0 }
  end
  local arrowY = barY - tickLength * 0.75
  local _, arrow = rectangle(canvas, layer, "phigrospp-bar-average", WHITE, { 0, arrowY }, { 7 * scale, 7 * scale })
  arrow.localEulerAngles = { 0, 0, 45 }
  h.ticks, h.next, h.live, h.x, h.barY = ticks, 1, 0, x, barY
  h.thickness, h.tickLength = thickness, tickLength
  h.arrow, h.arrowY, h.arrowX, h.average, h.lastFrame = arrow, arrowY, 0, 0, now() * 1000
  return h
end

local function outQuint(t) return 1 - (1 - t) ^ 5 end

-- osu! BarHitErrorMeter: ticks fade in over 100 ms, then fade and shrink over 5 s. a tick is only redrawn when the
-- change shows (a step of alpha, half a pixel), most frames of the slow fade change nothing. ticks are taken in turn
-- and all live as long, so the live ones are the last `live` taken, oldest first
local function updateBar(time)
  -- whole ms, so challenge mode's windows moving with the frame times don't redraw the bar every frame
  local bad = math.floor(Judge.BadTimeRange * 1000 + 0.5)
  if bad ~= hud.bad then
    hud.bad = bad
    readWindows()
    for kind, rect in pairs(hud.bands) do rect.sizeDelta = { hud.x(JUDGE[kind].window) * 2, hud.thickness } end
  end
  local ticks, n = hud.ticks, #pending
  local count = #ticks
  for i = 1, n, 2 do
    local kind, ms = pending[i], pending[i + 1]
    -- a hit whose tick a later one of this batch takes again is never seen
    if i > n - 2 * count then
      local tick = ticks[hud.next]
      tick.born, tick.colour, tick.alpha, tick.length = time, JUDGE[kind].colour, nil, nil
      spot[1], spot[2] = hud.x(ms), hud.barY
      tick.rect.anchoredPosition = spot
    end
    hud.next = hud.next % count + 1
    hud.average = hud.average * 0.9 + ms * 0.1
    pending[i], pending[i + 1] = nil, nil
  end
  local live, died = math.min(hud.live + n // 2, count), 0
  for k = hud.next - live, hud.next - 1 do
    local tick = ticks[(k - 1) % count + 1]
    local age, alpha, length = time - tick.born, 0, 0
    if age < 100 then
      alpha, length = 0.6 * outQuint(age / 100), outQuint(age / 100)
    elseif age < 5100 then
      local t = (age - 100) / 5000
      alpha, length = 0.6 * (1 - t), 1 - t ^ 5
    else
      died = died + 1
    end
    alpha, length = math.floor(alpha * 255 + 0.5), math.floor(hud.tickLength * length * 2 + 0.5) / 2
    if alpha ~= tick.alpha then
      tick.alpha = alpha
      tickColour[1], tickColour[2], tickColour[3], tickColour[4] = tick.colour[1], tick.colour[2], tick.colour[3], alpha / 255
      tick.image.color = tickColour
    end
    if length ~= tick.length then
      tick.length, tickSize[2] = length, length
      tick.rect.sizeDelta = tickSize
    end
  end
  hud.live = live - died
  -- frame rate independent easing toward the average
  hud.arrowX = hud.arrowX + (hud.x(hud.average) - hud.arrowX) * (1 - math.exp(-(time - hud.lastFrame) / 160))
  hud.lastFrame = time
  local shown = math.floor(hud.arrowX * 10 + 0.5)
  if shown ~= hud.arrowShown then
    hud.arrowShown = shown
    spot[1], spot[2] = hud.arrowX, hud.arrowY
    hud.arrow.anchoredPosition = spot
  end
end

-- tags replace the text color, so the label's fade goes into them
local function tag(colour, alpha, value)
  return ("<color=#%02X%02X%02X%02X>%s</color>"):format((colour[1] * 255 + 0.5) // 1, (colour[2] * 255 + 0.5) // 1,
    (colour[3] * 255 + 0.5) // 1, alpha, value)
end

local function updateCounts(self)
  local shown, p, g, bad = hud.shown, self.perfect, self.good, self.bad + self.miss
  local alpha = math.floor(hud.label.color.a * 255 + 0.5)
  if p == shown.p and g == shown.g and bad == shown.bad and alpha == shown.alpha then return end
  shown.p, shown.g, shown.bad, shown.alpha = p, g, bad, alpha
  hud.counts.text = ("%s  %s  %s"):format(tag(JUDGE.perfect.colour, alpha, p), tag(JUDGE.good.colour, alpha, g),
    tag(GREY, alpha, bad))
end

-- drawn once a frame: a replay being sought or judged runs the game's update many times in one frame, the hits after
-- the first of them show at the next frame
local drawn
local function refresh(self)
  if not playing() then return end -- the song's windows are set once it's loaded
  if not hud or hud.owner ~= self then
    pending, judged = {}, true
    hud = buildHud(self, self.score)
  elseif drawn == phigrospp.frame then
    return
  end
  drawn = phigrospp.frame
  if hud.ticks then updateBar(now() * 1000) end
  if hud.counts then updateCounts(self) end
  if not judged then return end
  judged = false

  local p, g, b, m = self.perfect, self.good, self.bad, self.miss
  local count, fc = p + g + b + m, b + m == 0
  local exact = count > 0 and (p + 0.65 * g) / count or 1
  local accuracy = math.floor(exact * 10000) -- in hundredths of a percent, as shown
  -- the grade if the rest of the chart goes like it went so far
  local rank = count > 0 and grade(phigrospp.score(p, g, fc and count or self.maxcombo, count), fc) or ""

  if accuracy == hud.accuracy and rank == hud.rank then return end
  local moved, renamed = accuracy ~= hud.accuracy, rank ~= hud.rank
  hud.accuracy, hud.rank = accuracy, rank
  if hud.acc and moved then hud.acc.text = ("%.2f%%"):format(accuracy / 100) end
  if not hud.grade then return end
  -- the grade sits left of the accuracy, whose width only changes with its text
  if moved then
    hud.right = hud.acc and hud.scoreRight - hud.acc.preferredWidth - hud.infoSize * 0.35 or hud.scoreRight
  end
  -- a tag, so a white grade keeps the score's color, which a chart may change
  local colour = rank == "φ" and PHI or fc and FC
  local y = hud.infoY + (rank == "φ" and hud.infoSize * LAYOUT.phiLift or 0)
  if renamed or colour ~= hud.colour then
    hud.colour = colour
    hud.grade.text = colour and tag(colour, 255, rank) or rank
  end
  if hud.right ~= hud.gradeX or y ~= hud.gradeY then
    hud.gradeX, hud.gradeY, spot[1], spot[2] = hud.right, y, hud.right, y
    hud.grade.transform.anchoredPosition = spot
  end
end

hook(CS.ScoreControl, "Update", { after = refresh })

-- the offset is nil for a miss and for drags and flicks, which have no tick
on("hit", function(hit)
  judged = true
  if hit.offset and hud and hud.ticks then
    local n = #pending
    pending[n + 1], pending[n + 2] = hit.judgement, hit.offset
  end
end)

-- a jump of the song can come with another score (a replay going back)
on("jump", function() judged = true end)

-- the arrow of the timing bar starts again from the middle
on("restart", function()
  if hud then hud.average = 0 end
end)
