-- points: the player's points on phigros.tools and their rank by them, heard through the friends socket
-- (mods/friends). a play raising them counts up in a chip under the RKS on the result screen (below rksgain's), or
-- in a toast once it's left.
-- the settings' profile shows them under the RKS

local UE = CS.UnityEngine
local ui = phigrospp.ui
-- seconds: the chip's fade in, the count, and the glow fading once it landed
local FADE, ROLL, GLOW = 0.45, 1.2, 0.6
-- rksgain's chip and gold, with amber for the glow
local CHIP, GOLD, AMBER = { 0.05, 0.05, 0.07, 0.6 }, { 1, 0.84, 0.5 }, { 1, 0.62, 0.18 }

local had -- { points =, rank = } as last heard, nil until the server said
local gained -- the rise heard and not shown yet
local shown -- the result screen's chip while it counts: { bar =, label =, from = the rise, at = when it started }
local frame, line -- the settings' profile and the line added under its RKS

local function thousands(n)
  return (tostring(math.floor(n + 0.5)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

local function standing(points, rank)
  return rank and ("%s · #%d"):format(thousands(points), rank) or thousands(points)
end

local function rise(g, points)
  return ("+%s points%s"):format(thousands(points), not g.rank and ""
    or g.was and g.rank < g.was and (" · #%d → #%d"):format(g.was, g.rank) or (" · #%d"):format(g.rank))
end

local function easeOut(t)
  t = math.max(0, math.min(1, t))
  return 1 - (1 - t) ^ 3
end

-- a slanted chip right-aligned on the player bar's RKS digits, a row under rksgain's. TextAnchor is row * 3 + column
local function roll()
  local rank = UE.Object.FindObjectOfType(CS.PlayerBarControl).rank
  local size, column, row = rank.fontSize, rank.alignment % 3, rank.alignment // 3
  local label = UE.Object.Instantiate(rank, rank.transform, false) -- the rank's own font and look
  label.gameObject.name = "phigrospp-points-text"
  label.fontSize, label.alignment, label.raycastTarget = math.floor(size * 0.6 + 0.5), 4, false -- MiddleCenter
  label.text = rise(gained, gained.points) -- widest once counted
  local h = size * 0.8
  local w, lean = label.preferredWidth + h, h * CS.SettingItemsManager.InverseSlope
  local bar = ui.bar(rank.transform, "phigrospp-points", { 0, 0 }, { w, h }, { 0, 0, 0, 0 })
  local t = bar.transform
  t.anchorMin = { column / 2, 1 - row / 2 }
  t.anchorMax = t.anchorMin
  t.anchoredPosition = { rank.preferredWidth * (2 - column) / 2 - w, -size * (2 - row) / 2 - size * 0.15 - h * 1.15 }
  label.transform:SetParent(t, false)
  label.transform.anchorMin, label.transform.anchorMax, label.transform.pivot = { 0.5, 0.5 }, { 0.5, 0.5 }, { 0.5, 0.5 }
  label.transform.anchoredPosition, label.transform.sizeDelta = { -lean / 2, 0 }, { w, h }
  shown = { bar = bar, label = label, from = gained, at = now() }
  gained = nil
end

-- the chip fades in as the count eases out, then glows amber and cools back to gold
local function draw()
  local t = now() - shown.at
  local a, counted = easeOut(t / FADE), easeOut(t / ROLL)
  local glow = t < ROLL and counted or 1 - easeOut((t - ROLL) / GLOW)
  shown.bar.color = { CHIP[1], CHIP[2], CHIP[3], CHIP[4] * a }
  shown.label.color = { GOLD[1] + (AMBER[1] - GOLD[1]) * glow, GOLD[2] + (AMBER[2] - GOLD[2]) * glow,
    GOLD[3] + (AMBER[3] - GOLD[3]) * glow, a }
  shown.label.text = rise(shown.from, shown.from.points * counted)
  local scale = 1 + 0.12 * math.sin(math.pi * math.max(0, math.min(1, (t - ROLL) / GLOW))) -- a pop once it landed
  shown.label.transform.localScale = { scale, scale, 1 }
  if t >= ROLL + GLOW then shown = nil end -- the chip stays until the screen goes
end

-- a rise heard in a menu, or after its result screen was left: a climb is cheered louder than a rise
local function tell()
  local g, by = gained, thousands(gained.points)
  gained = nil
  if g.rank == 1 and g.was ~= 1 then
    return toast(("+%s points, you're #1 on phigros.tools now!"):format(by), { icon = "crown", seconds = 6 })
  end
  if g.rank and g.was and g.rank < g.was then
    return toast(("+%s points, you climbed from #%d to #%d!"):format(by, g.was, g.rank), { icon = "trophy",
      seconds = 6 })
  end
  toast(("Nice play, that's +%s points for %s in all!"):format(by, thousands(had.points)), { icon = "star",
    seconds = 5 })
end

-- one heard during a song or on the way to its result screen waits for it
on("points", function(points, rank, fresh)
  if fresh and had and points > had.points then
    gained = { points = points - had.points + (gained and gained.points or 0), rank = rank,
      was = gained and gained.was or had.rank }
  end
  had = { points = points, rank = rank }
  if gained then
    if scene() == "LevelOver" then roll() elseif not playing() then tell() end
  end
  if line and il2cpp.alive(line) then line.text = "Points " .. standing(points, rank) end
end)

on("scene", function(name)
  if name == "LevelOver" and gained then return roll() end
  shown = nil
  if gained and not playing() then tell() end
end)

local function keep(self) frame, line = self, nil end
hook(CS.StatsFrameController, "Start", { after = keep })
on("load", function() keep(UE.Object.FindObjectOfType(CS.StatsFrameController)) end)

on("update", function()
  if shown then
    if il2cpp.alive(shown.label) then draw() else shown = nil end
  end
  if not (frame and had) then return end
  if not il2cpp.alive(frame) then
    frame = nil
    return
  end
  if line or not frame.isActiveAndEnabled then return end
  local rks = frame.rks
  line = ui.text(rks.transform, "phigrospp-points", rks.font, { rks.rectTransform.rect.m_Width, -6 }, { 0, 0 },
    24, 2, { 1, 1 }) -- UpperRight, under the RKS
  line.color = { 1, 1, 1, 0.75 }
  line.text = "Points " .. standing(had.points, had.rank)
end)
