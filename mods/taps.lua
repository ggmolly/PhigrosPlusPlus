-- a diamond under every finger of the replay being watched, outlined so it shows on any background. a lifted finger
-- fades out where it ended, and a finger leaves a trail that fades behind it

local UE = CS.UnityEngine
-- of the screen's height, of the screen's height, squares, seconds, seconds
local SIZE, OUTLINE, COUNT, FADE, TRAIL = 0.05, 0.0065, 10, 0.35, 0.2
-- by TouchPhase: began, moved, stationary, ended, canceled
local COLOURS = { [0] = { 1, 0.85, 0.3 }, { 1, 1, 1 }, { 1, 1, 1 }, { 1, 1, 1 }, { 1, 1, 1 } }
local SHADOW = { 0, 0, 0, 0.55 }
local HIDDEN, NONE, MIDDLE, UPRIGHT = { 0, 0, 0, 0 }, {}, { 0.5, 0.5 }, { 0, 0, 0 }

local canvas, squares, size = nil, nil, nil
local lit = 0 -- the squares shown last frame, hidden again once unused
local free = {} -- the segments no point draws
local fading = {}
-- the points of each finger's path by id, oldest first: { x, y, at }. a point after the first draws the segment
-- from the one before it (s), placed once and only faded after
local trails = {}
-- reused for every square and segment, every frame: the bridge copies their values into the game
local colour, at, extent, turn = { 0, 0, 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0, 0 }
local drawn = {} -- the points of this frame's touches, in their order

local function square(parent, side)
  local image = UE.GameObject("phigrospp-tap"):AddComponent(UE.UI.Image)
  local t = image.transform
  t:SetParent(parent, false)
  image.raycastTarget = false
  image.color = HIDDEN
  t.anchorMin, t.anchorMax, t.sizeDelta, t.localEulerAngles = { 0, 0 }, { 0, 0 }, { side, side }, { 0, 0, 45 }
  return { image = image, rect = t }
end

-- an overlay canvas with no scaler, so positions are screen pixels
local function build()
  local go = UE.GameObject("phigrospp-taps")
  canvas = go:AddComponent(UE.Canvas)
  canvas.renderMode = 0 -- ScreenSpaceOverlay
  canvas.sortingOrder = 32767
  squares, size = {}, UE.Screen.height * SIZE
  local outline = UE.Screen.height * OUTLINE
  -- the fill is a child of its outline, so moving the outline moves both
  for i = 1, COUNT do
    local shadow = square(go.transform, size + outline)
    local fill = square(shadow.rect, size)
    fill.rect.anchorMin, fill.rect.anchorMax, fill.rect.localEulerAngles = MIDDLE, MIDDLE, UPRIGHT
    squares[i] = { shadow = shadow, fill = fill }
  end
end

-- the canvas went with its scene, and everything drawn on it
local function forget()
  canvas, lit, free = nil, 0, {}
  for _, points in pairs(trails) do
    for _, point in ipairs(points) do point.s = nil end
  end
end

-- the segments are drawn under the squares, a new one goes to the back
local function place(a, b)
  local s = table.remove(free)
  if not s then
    s = square(canvas.transform, 1)
    s.rect:SetAsFirstSibling()
  end
  local dx, dy = b.x - a.x, b.y - a.y
  b.s, b.length = s, math.sqrt(dx * dx + dy * dy)
  at[1], at[2], turn[3] = (a.x + b.x) / 2, (a.y + b.y) / 2, math.deg(math.atan(dy, dx))
  s.rect.anchoredPosition = at
  s.rect.localEulerAngles = turn
end

local function drop(point)
  if not point.s then return end
  point.s.image.color = HIDDEN
  free[#free + 1], point.s = point.s, nil
end

local function show(s, x, y, c, alpha)
  if s.c ~= c or s.alpha ~= alpha then
    s.c, s.alpha = c, alpha
    colour[1], colour[2], colour[3], colour[4] = SHADOW[1], SHADOW[2], SHADOW[3], SHADOW[4] * alpha
    s.shadow.image.color = colour
    colour[1], colour[2], colour[3], colour[4] = c[1], c[2], c[3], 0.9 * alpha
    s.fill.image.color = colour
  end
  if s.x ~= x or s.y ~= y then
    s.x, s.y, at[1], at[2] = x, y, x, y
    s.shadow.rect.anchoredPosition = at
  end
end

local function hide(s)
  s.c = nil
  s.shadow.image.color, s.fill.image.color = HIDDEN, HIDDEN
end

on("update", function()
  local touched = replaying() and touches() or NONE
  if not touched[1] and not fading[1] and not next(trails) and lit == 0 then return end
  if canvas and not il2cpp.alive(canvas) then forget() end
  local t = now()
  -- where they meet the stage, which a replay of a wider screen draws smaller. a lifted finger's point fades there
  for i, touch in ipairs(touched) do
    local x, y = phigrospp.drawn(touch.x, touch.y)
    local point = { x = x, y = y, at = t }
    drawn[i] = point
    if touch.phase == 3 or touch.phase == 4 then fading[#fading + 1] = point end
  end
  for i = #touched + 1, #drawn do drawn[i] = nil end
  for i = #fading, 1, -1 do
    if t - fading[i].at > FADE then table.remove(fading, i) end
  end
  for i, touch in ipairs(touched) do
    local points = trails[touch.id]
    if touch.phase == 0 or not points then
      for _, point in ipairs(points or NONE) do drop(point) end
      points = {}
      trails[touch.id] = points
    end
    points[#points + 1] = drawn[i]
  end
  for id, points in pairs(trails) do
    while points[1] and t - points[1].at > TRAIL do
      table.remove(points, 1)
      if points[1] then drop(points[1]) end
    end
    if not points[1] then trails[id] = nil end
  end
  if not canvas then
    if #drawn == 0 and #fading == 0 and not next(trails) then return end
    build()
  end
  for _, points in pairs(trails) do
    for i = 2, #points do
      local a, b = points[i - 1], points[i]
      -- a finger standing still draws no segment, it would have no length
      if b.x ~= a.x or b.y ~= a.y then
        if not b.s then place(a, b) end
        local fade = 1 - (t - b.at) / TRAIL
        colour[1], colour[2], colour[3], colour[4] = 1, 1, 1, 0.5 * fade
        extent[1], extent[2] = b.length, size * 0.5 * fade
        b.s.image.color = colour
        b.s.rect.sizeDelta = extent
      end
    end
  end
  local used = 0
  for i, touch in ipairs(touched) do
    if touch.phase ~= 3 and touch.phase ~= 4 and used < COUNT then
      used = used + 1
      show(squares[used], drawn[i].x, drawn[i].y, COLOURS[touch.phase], 1)
    end
  end
  for _, lifted in ipairs(fading) do
    if used < COUNT then
      used = used + 1
      show(squares[used], lifted.x, lifted.y, COLOURS[3], 1 - (t - lifted.at) / FADE)
    end
  end
  for i = used + 1, lit do hide(squares[i]) end
  lit = used
end)
