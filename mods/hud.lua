-- provisional grade and accuracy under the score, judgement counts under COMBO, osu! style hit error bar at the bottom

local UE = CS.UnityEngine

-- same colours as phigros.tools (web/src/components/primitives.tsx)

local function hex(h)
  return { tonumber(h:sub(2, 3), 16) / 255, tonumber(h:sub(4, 5), 16) / 255, tonumber(h:sub(6, 7), 16) / 255, 1 }
end

local PHI, FC, WHITE, GREY = hex("#f5f25b"), hex("#4f8df5"), { 1, 1, 1, 1 }, hex("#a0a0a0")

-- windows in ms, read from the game when a song starts and again when they change (a practice's challenge timing)
local JUDGE = {
  perfect = { colour = hex("#ffeca0") },
  good = { colour = hex("#a2eeff") },
  bad = { colour = hex("#e2696d") },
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

-- a copy of the score text next to it, so it keeps the score's font and rect
local function cloneText(score, name, fontSize, pos, parent)
  local text = UE.Object.Instantiate(score, parent or score.transform.parent, false)
  text.gameObject.name = name
  text.fontSize = fontSize
  text.horizontalOverflow = 1 -- Overflow
  text.verticalOverflow = 1
  text.raycastTarget = false
  text.transform.anchoredPosition = pos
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
  local line = cloneText(label, "phigrospp-counts", size, { 0, 0 }, label.transform)
  line.alignment = column -- TextAnchor: same column, upper row
  line.text = "0"
  local height = line.preferredHeight
  local rect = label.transform.rect
  -- the label's glyph line is anchored at the top, middle or bottom of its rect, ours starts right below it
  local top = ({ rect.m_Height, (rect.m_Height + height) / 2, height })[label.alignment // 3 + 1]
  place(line, { column / 2, 0 }, { 0, top - height * 2 }, { math.max(rect.m_Width, 400), height })
  return line
end

local showGrade = setting("Grade preview", true)
local showAccuracy = setting("Accuracy", true)
local showBar = setting("Timing bar", true)
local showCounts = setting("Judgement counts", false)
local hud
local pending = {}
local judged = true -- a judgement since the last frame, so the accuracy and grade can change
-- reused for every tick, every frame: the bridge copies their values into the game
local tickColour, tickSize = { 0, 0, 0, 0 }, { LAYOUT.tickThickness, 0 }

local function readWindows()
  local judge = CS.JudgeControl
  JUDGE.perfect.window, JUDGE.good.window = judge.PerfectTimeRange * 1000, judge.GoodTimeRange * 1000
  JUDGE.bad.window = judge.BadTimeRange * 1000
end

-- the parts are picked when a song starts, settings can't change during one
local function buildHud(owner, score)
  readWindows()
  local layer, size, alignment = score.gameObject.layer, score.fontSize, score.alignment
  local scorePos = score.transform.anchoredPosition
  -- TextAnchor is row * 3 + column, the line goes under the score whatever its vertical anchor
  local scoreMid = ({ -size / 2, 0, size / 2 })[alignment // 3 + 1]
  local infoSize = math.floor(size * LAYOUT.infoSize + 0.5)
  local infoY = scorePos.y + scoreMid - size / 2 - size * LAYOUT.infoGap - infoSize / 2
  local h = { owner = owner, scoreRight = scorePos.x, infoY = infoY, infoSize = infoSize }

  if showAccuracy() then h.acc = cloneText(score, "phigrospp-acc", infoSize, { scorePos.x, infoY }) end
  if showGrade() then
    h.grade = cloneText(score, "phigrospp-grade", infoSize, { scorePos.x, infoY })
    h.grade.text = ""
  end
  if showCounts() then h.counts, h.shown = countsLine(owner.comboText), {} end
  if not showBar() then return h end

  -- the bar sits as far from the bottom as the score is from the top, on the song title's line
  local canvas = canvasOf(score)
  local barY = -canvas:InverseTransformPoint(score.transform.position).y
  local function x(ms) return math.max(-1, math.min(1, ms / JUDGE.bad.window)) * LAYOUT.barLength / 2 end
  local bands = {}
  for _, kind in ipairs({ "bad", "good", "perfect" }) do
    _, bands[kind] = rectangle(canvas, layer, "phigrospp-bar-" .. kind, JUDGE[kind].colour, { 0, barY },
      { x(JUDGE[kind].window) * 2, LAYOUT.barThickness })
  end
  h.bands, h.bad = bands, math.floor(JUDGE.bad.window + 0.5)
  rectangle(canvas, layer, "phigrospp-bar-centre", WHITE, { 0, barY }, { 2, LAYOUT.tickLength * 0.6 })
  local ticks = {}
  for i = 1, LAYOUT.ticks do
    local image, rect = rectangle(canvas, layer, "phigrospp-bar-tick", { 1, 1, 1, 0 }, { 0, barY },
      { LAYOUT.tickThickness, 0 })
    ticks[i] = { image = image, rect = rect, born = 0, live = false }
  end
  local arrowY = barY - LAYOUT.tickLength * 0.75
  local _, arrow = rectangle(canvas, layer, "phigrospp-bar-average", WHITE, { 0, arrowY }, { 7, 7 })
  arrow.localEulerAngles = { 0, 0, 45 }
  h.ticks, h.next, h.x, h.barY = ticks, 1, x, barY
  h.arrow, h.arrowY, h.arrowX, h.average, h.lastFrame = arrow, arrowY, 0, 0, now() * 1000
  return h
end

local function outQuint(t) return 1 - (1 - t) ^ 5 end

-- osu! BarHitErrorMeter: ticks fade in over 100 ms, then fade and shrink over 5 s. a tick is only redrawn when the
-- change shows (a step of alpha, half a pixel), most frames of the slow fade change nothing
local function updateBar(time)
  -- whole ms, so challenge mode's windows moving with the frame times don't redraw the bar every frame
  local bad = math.floor(CS.JudgeControl.BadTimeRange * 1000 + 0.5)
  if bad ~= hud.bad then
    hud.bad = bad
    readWindows()
    for kind, rect in pairs(hud.bands) do rect.sizeDelta = { hud.x(JUDGE[kind].window) * 2, LAYOUT.barThickness } end
  end
  if #pending > 0 then
    for _, event in ipairs(pending) do
      local tick = hud.ticks[hud.next]
      hud.next = hud.next % #hud.ticks + 1
      tick.born, tick.colour, tick.live, tick.alpha, tick.length = time, JUDGE[event.kind].colour, true, nil, nil
      tick.rect.anchoredPosition = { hud.x(event.ms), hud.barY }
      hud.average = hud.average * 0.9 + event.ms * 0.1
    end
    pending = {}
  end
  for _, tick in ipairs(hud.ticks) do
    if tick.live then
      local age, alpha, length = time - tick.born, 0, 0
      if age < 100 then
        alpha, length = 0.6 * outQuint(age / 100), outQuint(age / 100)
      elseif age < 5100 then
        local t = (age - 100) / 5000
        alpha, length = 0.6 * (1 - t), 1 - t ^ 5
      else
        tick.live = false
      end
      alpha, length = math.floor(alpha * 255 + 0.5), math.floor(LAYOUT.tickLength * length * 2 + 0.5) / 2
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
  end
  -- frame rate independent easing towards the average
  hud.arrowX = hud.arrowX + (hud.x(hud.average) - hud.arrowX) * (1 - math.exp(-(time - hud.lastFrame) / 160))
  hud.lastFrame = time
  local shown = math.floor(hud.arrowX * 10 + 0.5)
  if shown ~= hud.arrowShown then
    hud.arrowShown = shown
    hud.arrow.anchoredPosition = { hud.arrowX, hud.arrowY }
  end
end

-- tags replace the text colour, so the label's fade goes into them
local function tag(colour, alpha, count)
  return ("<color=#%02X%02X%02X%02X>%d</color>"):format((colour[1] * 255 + 0.5) // 1, (colour[2] * 255 + 0.5) // 1,
    (colour[3] * 255 + 0.5) // 1, alpha, count)
end

local function updateCounts(self)
  local shown, p, g, bad = hud.shown, self.perfect, self.good, self.bad + self.miss
  local alpha = math.floor(self.comboText.color.a * 255 + 0.5)
  if p == shown.p and g == shown.g and bad == shown.bad and alpha == shown.alpha then return end
  shown.p, shown.g, shown.bad, shown.alpha = p, g, bad, alpha
  hud.counts.text = ("%s  %s  %s"):format(tag(JUDGE.perfect.colour, alpha, p), tag(JUDGE.good.colour, alpha, g),
    tag(GREY, alpha, bad))
end

local function refresh(self)
  if not playing() then return end -- the song's windows are set once it's loaded
  if not hud or hud.owner ~= self then
    pending, judged = {}, true
    hud = buildHud(self, self.score)
  end
  if hud.ticks then updateBar(now() * 1000) end
  if hud.counts then updateCounts(self) end
  if not judged then return end
  judged = false

  local p, g, b, m = self.perfect, self.good, self.bad, self.miss
  local count, fc = p + g + b + m, b + m == 0
  local exact = count > 0 and (p + 0.65 * g) / count or 1
  local accuracy = math.floor(exact * 10000) -- in hundredths of a percent, as shown
  -- the grade if the rest of the chart goes like it went so far
  local pace = 900000 * exact + (fc and 100000 or 100000 * self.maxcombo / count)
  local rank = count > 0 and grade(math.floor(pace + 0.5), fc) or ""

  if accuracy ~= hud.accuracy or rank ~= hud.rank then
    hud.accuracy, hud.rank = accuracy, rank
    if hud.acc then hud.acc.text = ("%.2f%%"):format(accuracy / 100) end
    if hud.grade then
      local lift = rank == "φ" and hud.infoSize * LAYOUT.phiLift or 0
      local right = hud.acc and hud.scoreRight - hud.acc.preferredWidth - hud.infoSize * 0.35 or hud.scoreRight
      hud.grade.text = rank
      hud.grade.color = rank == "φ" and PHI or fc and FC or WHITE
      hud.grade.transform.anchoredPosition = { right, hud.infoY + lift }
    end
  end
end

hook(CS.ScoreControl, "Update", { after = refresh })

-- judgeTime is the signed hit offset in seconds, 0 for drags and flicks. a miss has no tick
for method, kind in pairs({ Perfect = "perfect", Good = "good", Bad = "bad", Miss = false }) do
  hook(CS.ScoreControl, method, {
    before = function(_, _, judgeTime)
      judged = true
      if kind and hud and hud.ticks and judgeTime ~= 0 then
        pending[#pending + 1] = { kind = kind, ms = judgeTime * 1000 }
      end
    end,
  })
end

-- a jump of the song can come with another score (a replay going back)
on("jump", function() judged = true end)
