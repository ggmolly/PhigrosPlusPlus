-- the replay player: a seek bar and restart, -5 s, play/pause, +5 s, speed, judgment colors and next mistake buttons
-- over a shade at the bottom. it reads the real touches, the game only sees the recorded ones. a tap shows it, another
-- one away from it hides it, and it hides by itself 3 s after the last touch unless paused

local UE = CS.UnityEngine
local Input, Screen = UE.Input, UE.Screen
local replay = phigrospp.replay
local SPEEDS = { 0.25, 0.5, 1, 2, 4, 16 }
local SHOWN_FOR, JUMP = 3, 5 -- seconds
local LEAD = 1 -- seconds a stop is before its mistake, and those between two mistakes under which they share one

local kit = phigrospp.ui
local rect, icon = kit.rect, kit.icon

local ui -- the player of the current song, rebuilt with each song scene
local shownUntil, dragging = 0, nil
-- the goods (blue, like in the game), bads and misses of each replay watched and each play recorded, by path:
-- { t, judgment } marked on the seek bar where they happened. they stay for the next time
local RED = { 1, 0.36, 0.36, 1 }
local MARK = { good = { 0.63, 0.88, 1, 1 }, bad = RED, miss = RED }
local marks = {}
local live -- those of the song being played, { marks =, judgements = }, until its replay has a path
local extras = {} -- the buttons mods add after the player's own: { icon, press }

-- a note a replay doesn't hit perfect glows in its judgment's color from the start, as on phigros.tools
-- (web/src/player/render.ts): judgements[path][note id] = "good", "bad" or "miss"
local coloured = setting("Judgment colors in replays", false, { category = "Replays", was = "Judgement colours in replays",
  hint = "Notes take the color of how they were hit" })
local judgements = {}
local MISSED = { 1, 0.25, 0.25 }
local GLOWS = { good = { 0.25, 0.5, 1 }, bad = MISSED, miss = MISSED }
-- what glows of each kind of note: a hold's head only, its body is stretched
local GLOWING = {
  clickControls = "_spriteRenderer",
  dragControls = "_spriteRenderer",
  flickControls = "_spriteRenderer",
  holdControls = "_holdHeadSpriteRenderer",
}
-- the glow sprite's soft border in pixels, then in note widths how far a glow reaches past the note's bar and how
-- thick that bar is (a note's sprite is far taller than its bar)
local SOFT, REACH, BAR = 31, 0.14, 0.04
local manager, glowSprite
local glows = {} -- note id -> its glow, a child of its note
local function eye() return coloured() and "eye" or "eye-off" end

-- the marks of the replay watched, or else of the play going on or just ended, in the order they happened:
-- { t = song time, judgement = "good", "bad" or "miss" }
function replay.marks()
  local state = replay.state()
  return state and (marks[state.path] or {}) or live.marks
end

-- one more button in the player's row: name is an icon's or svg paths (see phigrospp.ui.icon), a tap runs press()
function replay.button(name, press) extras[#extras + 1] = { icon = name, press = press } end

local function frameAt(t)
  local frames = replay.state().frames
  local low, high = 1, #frames
  while low < high do
    local mid = (low + high) // 2
    if frames[mid].t < t then low = mid + 1 else high = mid end
  end
  return low
end

-- the frames the next mistake button stops at, in order: before the bads and misses, or the goods without any
local function mistakes()
  local times, goods, stops = {}, {}, {}
  for _, m in ipairs(replay.marks()) do
    local list = m.judgement == "good" and goods or times
    list[#list + 1] = m.t
  end
  if #times == 0 then times = goods end
  for i, t in ipairs(times) do
    if i == 1 or t - times[i - 1] > LEAD then stops[#stops + 1] = frameAt(t - LEAD) end
  end
  return stops
end

-- text in the score's font
local function label(parent, name, pos, size, fontSize, alignment, pivot)
  return kit.text(parent, name, kit.scoreFont(), pos, size, fontSize, alignment, pivot)
end

-- a screen space canvas over the song, under the taps
local function overlay(name) return kit.overlay(name, 32766) end

-- "Replay", with whose it is when known
local function title()
  local by, state = replay.by(), replay.state()
  if state and state.stream then return ("Live (%s)"):format(by) end
  return by and ("Replay (%s)"):format(by) or "Replay"
end

-- the "Replay" mark stays right of the cross (in the game's UI, it moves with it), the controls fade in and out
local function build()
  local u, width = Screen.height / 1080, Screen.width
  local cross = replay.cross()
  local mark = label(cross, "phigrospp-replay-text", { cross.rect.m_Width + 24, cross.rect.m_Height / 2 }, { 0, 0 }, 40, 3,
    { 0, 0.5 }) -- MiddleLeft
  mark.text = title()
  local go = overlay("phigrospp-player")
  local p = { group = go:AddComponent(UE.CanvasGroup), go = go, mark = mark.gameObject, buttons = {}, alpha = 0,
    stops = mistakes() }
  p.group.alpha = 0
  local parent = go.transform

  -- black at the bottom of the screen, fading out above the seek bar
  rect(parent, "phigrospp-shade", { 0, 170 * u }, { width, 340 * u }, { 0, 0, 0, 0.6 }).sprite =
    phigrospp.sprite(32, function(_, y) return y / 31 end)

  local barWidth, barY = width * 0.5, 230 * u
  p.bar = { x = (width - barWidth) / 2, y = barY, width = barWidth, reach = 50 * u }
  rect(parent, "phigrospp-seek", { p.bar.x, barY }, { barWidth, 8 * u }, { 1, 1, 1, 0.3 })
  p.fill = rect(parent, "phigrospp-seek-fill", { p.bar.x, barY }, { 0, 8 * u }, { 1, 1, 1, 0.9 }).transform
  p.fillSize = { 0, 8 * u } -- reused, the bridge copies it
  for _, m in ipairs(replay.marks()) do
    local x = p.bar.x + p.bar.width * frameAt(m.t) / #replay.state().frames
    rect(parent, "phigrospp-seek-mark", { x - u, barY }, { 2 * u, 24 * u }, MARK[m.judgement])
  end

  local size, gap, rowY = 72 * u, 150 * u, 120 * u
  local names = { "skip-back", "rewind", "play", "fast-forward", "speed", "judgements", p.stops[1] and "skip-forward" }
  local count = #names + #extras
  for i = 1, count do
    local name, extra = names[i], extras[i - #names]
    local x = width / 2 + (i - (count + 1) / 2) * gap
    local button = { name = name, press = extra and extra.press, x = x, y = rowY, reach = gap / 2 }
    if name == "speed" then
      button.text = label(parent, "phigrospp-speed", { x, rowY }, { gap, size }, 48 * u, 4, { 0.5, 0.5 }) -- MiddleCenter
    else
      button.image = rect(parent, "phigrospp-" .. (name or "extra"), { x - size / 2, rowY }, { size, size }, { 1, 1, 1, 1 })
      button.image.sprite = icon(extra and extra.icon or name == "judgements" and eye() or name)
    end
    p.buttons[#p.buttons + 1] = button
  end
  return p
end

local function press(name)
  local state = replay.state()
  local now = state.frames[math.max(state.cursor, 1)].t
  if name == "play" then return replay.pause(not state.paused) end
  if name == "skip-back" then return replay.seek(1) end
  if name == "rewind" then return replay.seek(frameAt(now - JUMP)) end
  if name == "fast-forward" then return replay.seek(frameAt(now + JUMP)) end
  if name == "skip-forward" then
    for _, frame in ipairs(ui.stops) do
      if frame > (state.target or state.cursor) then return replay.seek(frame) end
    end
    return replay.seek(ui.stops[1])
  end
  if name == "judgements" then
    coloured(not coloured())
    ui.buttons[6].image.sprite = icon(eye())
    return
  end
  for i, speed in ipairs(SPEEDS) do
    if speed == state.speed then return replay.speed(SPEEDS[i % #SPEEDS + 1]) end
  end
end

local function seekFraction(x)
  local bar = ui.bar
  return math.max(0, math.min(1, (x - bar.x) / bar.width))
end

-- paused, the player stays until a tap hides it
local function show() shownUntil = replay.state().paused and math.huge or now() + SHOWN_FOR end

-- a touch starting on the bar drags the seek, which happens when it's lifted. while hidden a tap only shows the player,
-- while shown a tap away from it hides it
local function handle(touch)
  local x, y, phase = touch.m_Position.x, touch.m_Position.y, touch.m_Phase
  if touch.m_FingerId == dragging then
    if phase == 3 or phase == 4 then -- Ended, Canceled
      dragging = nil
      local frames = replay.state().frames
      replay.seek(math.floor(seekFraction(x) * (#frames - 1)) + 1)
    end
    ui.preview = seekFraction(x)
    return
  end
  if phase ~= 0 then return end -- Began
  local visible = now() < shownUntil
  show()
  if not visible then return end
  local bar = ui.bar
  if math.abs(y - bar.y) < bar.reach and x > bar.x - bar.reach and x < bar.x + bar.width + bar.reach then
    dragging, ui.preview = touch.m_FingerId, seekFraction(x)
    return
  end
  for _, button in ipairs(ui.buttons) do
    if math.abs(x - button.x) < button.reach and math.abs(y - button.y) < button.reach then
      if button.press then button.press() else press(button.name) end
      return show()
    end
  end
  shownUntil = 0
end

-- while the replay is judged before it plays (see replay.lua), the song's background covers it, dimmed. the game
-- loads that background in the meantime, the cover stays dark until then
local cover, art, drawn, progress
local function judging(state)
  local width, height, u = Screen.width, Screen.height, Screen.height / 1080
  if not il2cpp.alive(cover) then
    cover, drawn = overlay("phigrospp-judging"), false
    art = rect(cover.transform, "phigrospp-judging-background", { width / 2, height / 2 }, { width, height },
      { 0.08, 0.08, 0.08, 1 }, { 0.5, 0.5 })
    label(cover.transform, "phigrospp-judging-text", { width / 2, height / 2 }, { 0, 0 }, 56 * u, 4,
      { 0.5, 0.5 }).text = "Preparing..." -- MiddleCenter
    local left, y = width * 0.35, height / 2 - 70 * u
    rect(cover.transform, "phigrospp-judging-bar", { left, y }, { width * 0.3, 8 * u }, { 1, 1, 1, 0.3 })
    progress = rect(cover.transform, "phigrospp-judging-fill", { left, y }, { 0, 8 * u }, { 1, 1, 1, 0.9 }).transform
  end
  progress.sizeDelta = { width * 0.3 * state.cursor / state.target, 8 * u }
  if drawn then return end
  local sprite = UE.Object.FindObjectOfType(CS.LevelControl).background:GetComponent(UE.SpriteRenderer).sprite
  if not sprite then return end
  local size = sprite.rect
  local scale = math.max(width / size.m_Width, height / size.m_Height) -- fills the screen, cropped like the game's
  art.sprite, art.color, drawn = sprite, { 0.4, 0.4, 0.4, 1 }, true
  art.transform.sizeDelta = { size.m_Width * scale, size.m_Height * scale }
end

-- a soft sprite drawn sliced behind the note: it fades over REACH of the note's width past each edge of its bar
local function glow(renderer)
  glowSprite = glowSprite or phigrospp.sprite(2 * SOFT + 2, function(x, y)
    local dx, dy = math.max(0, math.abs(x) - 1), math.max(0, math.abs(y) - 1)
    return 0.5 - (1 - math.min(1, math.sqrt(dx * dx + dy * dy) / SOFT)) ^ 1.5
  end, SOFT)
  local go = UE.GameObject("phigrospp-glow")
  local t, g = go.transform, go:AddComponent(UE.SpriteRenderer)
  t:SetParent(renderer.transform, false)
  local bounds = renderer.sprite.bounds
  local w = bounds.m_Extents.x * 2
  local reach = w * REACH
  -- the glow sprite has 100 pixels per unit: scaled so its border is `reach` long
  local s = reach * 100 / SOFT
  t.localPosition, t.localScale = bounds.m_Center, { s, s, 1 }
  g.sprite, g.drawMode = glowSprite, 1 -- Sliced
  g.size = { (w + 2 * reach) / s, (w * BAR + 2 * reach) / s }
  g.sortingLayerID, g.sortingOrder = renderer.sortingLayerID, renderer.sortingOrder - 1
  return g
end

-- a glow fades with its note, whose color the game writes as it passes its time. a note made this frame has no
-- renderer before its Start, it glows from the next one
local function paint(judged, on)
  if not on then
    for _, g in pairs(glows) do
      if il2cpp.alive(g) then UE.Object.Destroy(g.gameObject) end
    end
    glows = {}
    return
  end
  if not il2cpp.alive(manager) then manager = UE.Object.FindObjectOfType(CS.NoteUpdateManager) end
  for list, field in pairs(GLOWING) do
    local controls = manager[list]
    for i = 0, controls._size - 1 do
      local control = controls._items[i]
      local id = math.floor(control.noteInfor.noteCode)
      local judgement = judged[id]
      local renderer = judgement and control[field]
      if il2cpp.alive(renderer) then
        local g = glows[id]
        if not il2cpp.alive(g) then
          g = glow(renderer)
          glows[id] = g
        end
        local c = GLOWS[judgement]
        g.color = { c[1], c[2], c[3], renderer.color.a }
      end
    end
  end
end

on("update", function()
  local state = replay.state()
  if state and state.judging then return judging(state) end
  if cover then
    if il2cpp.alive(cover) then UE.Object.Destroy(cover) end
    cover = nil
  end
  if not state or state.ended then
    if ui and (ui.on ~= false or ui.marked ~= false) and il2cpp.alive(ui.go) then
      ui.go:SetActive(false)
      ui.mark:SetActive(false)
      ui.on, ui.marked = false, false
    end
    return
  end
  if not ui or not il2cpp.alive(ui.go) then ui, dragging = build(), nil end
  local judged, colour = judgements[state.path], coloured()
  if judged and (colour or next(glows)) then paint(judged, colour) end
  -- set only when they change, nothing else shows or hides them
  if not ui.marked then ui.mark:SetActive(true) end
  local halted = replay.halted()
  -- the game's pause menu takes the taps while it's open
  local on = not halted and not state.stream -- a stream plays as it comes, there's nothing to control
  if on ~= ui.on then ui.go:SetActive(on) end
  ui.marked, ui.on = true, on
  if halted then
    shownUntil, dragging = 0, nil
    return
  end
  for i = 0, Input.touchCount - 1 do handle(Input.GetTouch(i)) end
  local shown = (now() < shownUntil or dragging ~= nil) and 1 or 0
  -- the last step to it is too small to see, the easing would only get there after seconds of writes
  local alpha = math.abs(shown - ui.alpha) < 0.002 and shown or ui.alpha + (shown - ui.alpha) * 0.25
  if alpha ~= ui.alpha then ui.group.alpha, ui.alpha = alpha, alpha end
  -- hidden, the seek bar waits until it shows again
  local width = alpha > 0 and ui.bar.width * (dragging and ui.preview or (state.target or state.cursor) / #state.frames)
  if width and width ~= ui.width then
    ui.fillSize[1], ui.width = width, width
    ui.fill.sizeDelta = ui.fillSize
  end
  if ui.paused ~= state.paused then
    ui.paused = state.paused
    ui.buttons[3].image.sprite = icon(state.paused and "play" or "pause")
  end
  if ui.speed ~= state.speed then
    ui.speed = state.speed
    ui.buttons[5].text.text = ("%g×"):format(state.speed)
  end
end)

-- the result screen of a replay says it's one, right of its retry button
on("scene", function(name)
  if name ~= "LevelOver" or replay.by() == nil then return end
  local over = UE.Object.FindObjectOfType(CS.LevelOverControl)
  local retry = over.retryButton:GetComponent(UE.RectTransform)
  local text = kit.text(retry, "phigrospp-replay-text", over.songsName.font, { 0, retry.rect.m_Height / 2 }, { 0, 0 }, 40, 3)
  text.text = title() -- MiddleLeft
  text.transform.anchoredPosition = { kit.besideRetry(retry, text.preferredWidth), retry.rect.m_Height / 2 }
end)

local function fresh() live = { marks = {}, judgements = {} } end
fresh()
on("restart", fresh)

-- a replay judged before it plays gets its marks then, again from none when it was left meanwhile
on("song", function()
  fresh()
  local state = replay.state()
  if state and state.judging and state.path then
    marks[state.path], judgements[state.path] = live.marks, live.judgements
  end
end)

-- the play just recorded opens without being judged first. a replay deleted from the page is told too
on("replays", function(path)
  if playing() then marks[path], judgements[path] = live.marks, live.judgements end
end)

-- a replay has all of its marks once it plays, whatever is judged again by going back in it
on("hit", function(hit)
  local state = replay.state()
  if hit.judgement == "perfect" or state and not state.judging then return end
  live.judgements[hit.id] = hit.judgement
  live.marks[#live.marks + 1] = { t = phigrospp.time(), judgement = hit.judgement }
end)
