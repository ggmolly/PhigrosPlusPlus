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
-- a soft blip per step of the count, rising in pitch, and a two-note chime once it lands: { seconds, sample at t }
local RATE, TICK = 44100, 0.045 -- seconds between two ticks at least, so a fast count doesn't buzz
local function note(t, hz, decay) return t < 0 and 0 or math.sin(2 * math.pi * hz * t) * math.exp(-t / decay) end
local SOUNDS = {
  tick = { 0.04, function(t) return 0.5 * note(t, 2400, 0.007) end },
  chime = { 0.6, function(t) return 0.3 * note(t, 1318.5, 0.14) + 0.3 * note(t - 0.08, 1975.5, 0.18) end },
}
local clips -- made once they're first needed

local had -- { points =, rank = } as last heard, nil until the server said
local gained -- the rise heard and not shown yet
-- the result screen's chip while it counts: { bar =, label =, from = the rise, at = when it started, sound = its
-- AudioSource, ticked = the number and time of the last tick, landed = once the chime played }
local shown
local frame, line -- the settings' profile and the line added under its RKS
-- the song list's points bar, a twin of its data bar (Money): { money =, bar =, text =, room = the text's width,
-- shown = the data bar's CanvasGroup }
local badge = {}

local function thousands(n)
  return (tostring(math.floor(n + 0.5)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

local function standing(points, rank)
  return rank and ("%s · #%d"):format(thousands(points), rank) or thousands(points)
end

-- the bar grows left as far as its text needs, the data bar's width being the least
local function badgeText(points, rank)
  local text, bar = badge.text, badge.bar
  text.text = standing(points, rank)
  local grow = math.max(0, text.preferredWidth - badge.room)
  bar.sizeDelta = { badge.money.sizeDelta.x + grow, bar.sizeDelta.y }
  text.rectTransform.sizeDelta = { badge.room + grow, text.rectTransform.sizeDelta.y }
end

local function rise(g, points)
  return ("+%s points%s"):format(thousands(points), not g.rank and ""
    or g.was and g.rank < g.was and (" · #%d → #%d"):format(g.was, g.rank) or (" · #%d"):format(g.rank))
end

local function clip(name)
  local seconds, sample = table.unpack(SOUNDS[name])
  local samples = {}
  for i = 0, math.floor(seconds * RATE) - 1 do samples[i + 1] = sample(i / RATE) end
  local made = phigrospp.asset(UE.AudioClip.Create("phigrospp-points-" .. name, #samples, 1, RATE, false))
  made:SetData(samples, 0)
  return made
end

local function easeOut(t)
  t = math.max(0, math.min(1, t))
  return 1 - (1 - t) ^ 3
end

-- a slanted chip right-aligned on the player bar's RKS digits, `row` rows under them (rksgain's is row 0), as wide as
-- text. TextAnchor is row * 3 + column
local function chip(rank, text, row)
  local size, column, anchored = rank.fontSize, rank.alignment % 3, rank.alignment // 3
  local label = UE.Object.Instantiate(rank, rank.transform, false) -- the rank's own font and look
  label.gameObject.name = "phigrospp-points-text"
  label.fontSize, label.alignment, label.raycastTarget = math.floor(size * 0.6 + 0.5), 4, false -- MiddleCenter
  label.text = text
  local h = size * 0.8
  local w, lean = label.preferredWidth + h, h * CS.SettingItemsManager.InverseSlope
  local bar = ui.bar(rank.transform, "phigrospp-points", { 0, 0 }, { w, h }, { 0, 0, 0, 0 })
  local t = bar.transform
  t.anchorMin = { column / 2, 1 - anchored / 2 }
  t.anchorMax = t.anchorMin
  t.anchoredPosition = { rank.preferredWidth * (2 - column) / 2 - w,
    -size * (2 - anchored) / 2 - size * 0.15 - h * 1.15 * row }
  label.transform:SetParent(t, false)
  label.transform.anchorMin, label.transform.anchorMax, label.transform.pivot = { 0.5, 0.5 }, { 0.5, 0.5 }, { 0.5, 0.5 }
  label.transform.anchoredPosition, label.transform.sizeDelta = { -lean / 2, 0 }, { w, h }
  t:SetParent(rank.transform.parent.parent, true) -- the bar's last child, over its avatar where they meet
  return bar, label
end

local function roll()
  local bar, label = chip(UE.Object.FindObjectOfType(CS.PlayerBarControl).rank, rise(gained, gained.points), 1)
  clips = clips or { tick = clip("tick"), chime = clip("chime") }
  -- as loud as the result screen's music, so muting it mutes them too
  local sound = bar.gameObject:AddComponent(UE.AudioSource)
  sound.playOnAwake, sound.volume = false, UE.Object.FindObjectOfType(CS.LevelOverControl).audioSource.audioSource.volume
  shown = { bar = bar, label = label, from = gained, at = now(), sound = sound, ticked = { 0, 0 } }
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
  local points = math.floor(shown.from.points * counted + 0.5)
  shown.label.text = rise(shown.from, points)
  if t < ROLL and points ~= shown.ticked[1] and now() - shown.ticked[2] >= TICK then
    shown.ticked = { points, now() }
    shown.sound.pitch = 1 + 0.5 * counted
    shown.sound:PlayOneShot(clips.tick)
  elseif t >= ROLL and not shown.landed then
    shown.landed, shown.sound.pitch = true, 1
    shown.sound:PlayOneShot(clips.chime)
  end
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
  if il2cpp.alive(badge.text) then badgeText(points, rank) end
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
  -- the song list shows the points in a bar like its data's, right under it, or in its place while a song needs no
  -- data and it's hidden
  if had and not il2cpp.alive(badge.text) and scene() == "SongSelector" then
    local money = UE.GameObject.Find("Canvas (1)/Money").transform
    local t = UE.Object.Instantiate(money.gameObject, money.parent, false).transform
    t.name = "phigrospp-points"
    -- the data bar's Animator slides it in and out, the twin always shows
    UE.Object.Destroy(t:GetComponent(UE.Animator))
    t:GetComponent(UE.CanvasGroup).alpha = 1
    local icon = t:Find("Image"):GetComponent(UE.UI.Image)
    icon.sprite, icon.rectTransform.sizeDelta = ui.icon("trophy"), { 26, 26 }
    local text = t:Find("Text"):GetComponent(UE.UI.Text)
    badge = { money = money, bar = t, text = text, room = text.rectTransform.sizeDelta.x,
      shown = money:GetComponent(UE.CanvasGroup) }
    badgeText(had.points, had.rank)
  end
  if il2cpp.alive(badge.text) then
    local money = badge.money
    badge.bar.anchoredPosition = { 0, money.anchoredPosition.y - (money.rect.m_Height + 12) * badge.shown.alpha }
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
