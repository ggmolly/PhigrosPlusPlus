-- what a .phc carries past an official chart (chart-codec/README.md): notes that are never judged, how notes look,
-- and lines drawn as an image, a text, a colour, a size or a part of the screen. the game knows none of it

local UE = CS.UnityEngine
-- by the class of a note on the field: NoteUpdateManager's list of them and what draws one
local NOTES = {
  ClickControl = { "clickControls", "_spriteRenderer" },
  DragControl = { "dragControls", "_spriteRenderer" },
  FlickControl = { "flickControls", "_spriteRenderer" },
  HoldControl = { "holdControls", "_holdHeadSpriteRenderer", "_holdSpriteRenderer", "_holdEndSpriteRenderer1" },
}
-- LevelUICont's objects by the part of the screen a line stands for
local UI = { pause = "pause", combonumber = "combo", combo = "comboText", score = "score", bar = "progressBar",
  name = "songsName", level = "songsLevel" }
local CANVAS = 1350 -- how wide Re:PhiEdit's screen is, in the pixels its images are measured in

local loaded -- the chart being played's extras: { lines, folder }, from its load to its level's end
local looks = {} -- by ChartNote: how it looks, with `fake` for one that's never judged
local level, drawn, hooks, made = nil, {}, {}, {}

-- charts.lua gives a chart it just loaded with its extras' json (nil without any) and the folder of its images. a
-- look names its note by its place in the file, which the game is about to sort
function phigrospp.extras(chart, json, folder)
  looks, loaded = {}, json and { lines = phigrospp.json.decode(json).lines, folder = folder, ui = {} }
  for i, line in ipairs(loaded and loaded.lines or {}) do
    local real = chart.judgeLineList._items[i - 1]
    for _, look in ipairs(line.looks or {}) do
      looks[(look.above == 1 and real.notesAbove or real.notesBelow)._items[look.i]] = look
    end
    if line.hide then line.hide.bpm, loaded.hides = real.bpm, true end
    if line.ui then loaded.ui[line.ui] = i end
  end
end

-- fakes join their lines once the real notes have their codes, which replays and phigros.tools' judge go by
hook(CS.LevelControl, "SetCodeForNote", {
  after = function(control)
    if not loaded then return end
    level = control
    local lines = control.levelInformation.judgeLineList
    local flip = CS.GameInformation.main.levelStartInfo.mirror and -1 or 1
    for i, line in ipairs(loaded.lines) do
      for above, side in pairs({ [0] = "fakeBelow", [1] = "fakeAbove" }) do
        for _, fake in ipairs(line[side] or {}) do
          local note = CS.ChartNote()
          note.type, note.time, note.holdTime, note.speed = fake.type, fake.time, fake.holdTime, fake.speed
          note.positionX, note.floorPosition, note.noteCode = fake.positionX * flip, fake.floorPosition, -1
          lines._items[i - 1][above == 1 and "notesAbove" or "notesBelow"]:Add(note)
          fake.fake, fake.above, looks[note], loaded.fakes = true, above, fake, true
        end
      end
    end
  end,
})

-- touches are judged against the notes sorted by time: the real ones only, sorted by the game as it does without
-- fakes. the level's list becomes the judge's right after this sort
hook(CS.LevelControl, "SortForAllNoteWithTime", {
  before = function(control)
    if not (loaded and loaded.fakes) then return end
    local sorted = control.levelInformation.chartNoteSortByTime
    for i = sorted._size - 1, 0, -1 do
      if sorted._items[i].noteCode < 0 then sorted:RemoveAt(i) end
    end
  end,
})

-- a note being made is looked for in the level's sorted notes (it's lit when another comes with it): fakes go back
-- in a list of the level's own, the judge keeps the one without them
local function relist(info)
  local real, fakes, k = info.chartNoteSortByTime, {}, 1
  local all = il2cpp.classof(real)()
  for note, look in pairs(looks) do
    if look.fake then fakes[#fakes + 1] = { note = note, t = note.realTime } end
  end
  table.sort(fakes, function(a, b) return a.t < b.t end)
  for i = 0, real._size - 1 do
    local note = real._items[i]
    local t = note.realTime
    while fakes[k] and fakes[k].t <= t do
      all:Add(fakes[k].note)
      k = k + 1
    end
    all:Add(note)
  end
  for j = k, #fakes do all:Add(fakes[j].note) end
  info.chartNoteSortByTime = all
end

-- how wide the chart's screen is in the level's units: the screen's 10 units of height at 16:9, or less on a
-- narrower screen
local function width() return math.min(UE.Screen.width / UE.Screen.height, 16 / 9) * 10 end

-- what draws a line the extras say more about: the game's own is hidden by the chart (its alpha is 0 there)
local function draw(line)
  local extra, own = loaded.lines[line.index + 1], line._judgeLineSpriteRenderer
  if extra.z then own.sortingOrder = own.sortingOrder + extra.z end
  if not extra.alpha then return end
  -- as in Phira, a part of the screen moves with the last line naming it, the others aren't drawn
  if extra.ui and loaded.ui[extra.ui] ~= line.index + 1 then return end
  local d = { extra = extra, own = own, bpm = line.levelInformation.judgeLineList._items[line.index].bpm, x = 1, y = 1 }
  local scale = line.transform.lossyScale
  if extra.ui then
    d.transform, d.line = level.levelUICont[UI[extra.ui]].transform, line.transform
    d.group, d.at = d.transform.gameObject:AddComponent(UE.CanvasGroup), d.transform.position
  elseif extra.text then
    local canvas = UE.GameObject("phigrospp-line"):AddComponent(UE.Canvas)
    canvas.renderMode, canvas.sortingLayerID, canvas.sortingOrder = 2, own.sortingLayerID, own.sortingOrder -- WorldSpace
    d.transform = canvas.transform
    d.transform:SetParent(line.transform, false)
    d.transform.sizeDelta = { 0, 0 }
    d.paint = phigrospp.ui.text(d.transform, "text", level.songsName.font, { 0, 0 }, { 0, 0 }, 64, 4, { 0.5, 0.5 })
    -- Phira's letters are 4% of the screen's width high
    d.x, d.y = 0.04 * width() / 64 / scale.x, 0.04 * width() / 64 / scale.y
  else
    d.paint = UE.GameObject("phigrospp-line"):AddComponent(UE.SpriteRenderer)
    d.paint.sortingLayerID, d.paint.sortingOrder, d.paint.sprite = own.sortingLayerID, own.sortingOrder, own.sprite
    d.transform = d.paint.transform
    d.transform:SetParent(line.transform, false)
    if extra.texture then
      local texture = UE.Texture2D(2, 2)
      UE.ImageConversion.LoadImage(texture, il2cpp.bytes(phigrospp.read(loaded.folder .. "/" .. extra.texture)))
      d.paint.sprite = UE.Sprite.Create(texture, { 0, 0, texture.width, texture.height }, { 0.5, 0.5 })
      made[#made + 1], made[#made + 2] = texture, d.paint.sprite
      -- a sprite is 100 pixels a unit, the image as large as on Re:PhiEdit's screen
      d.x, d.y = width() / CANVAS * 100 / scale.x, width() / CANVAS * 100 / scale.y
    else
      -- as long as Phira draws a line (4000 pixels of Re:PhiEdit's screen) and as thick as the game's own
      d.x = width() * 4000 / CANVAS / (own.sprite.bounds.m_Extents.x * 2) / scale.x
      d.y = own.transform.localScale.y
    end
  end
  d.plain = not (extra.ui or extra.text or extra.texture)
  drawn[#drawn + 1] = d
end

hook(CS.JudgeLineControl, "Start", {
  after = function(line)
    if not loaded then return end
    if loaded.fakes and not loaded.listed then relist(line.levelInformation) end
    loaded.listed = true
    draw(line)
  end,
})

-- the event of a list t (its line's time) is in, looked for from the one found last time
local function find(events, t)
  local i = events.i or 1
  while events[i + 1] and events[i].endTime <= t do i = i + 1 end
  while i > 1 and events[i - 1].endTime > t do i = i - 1 end
  events.i = i
  return events[i]
end

-- an event's values and how far into it t is
local function during(events, t)
  local e = find(events, t)
  return e.start, e["end"], math.min(1, math.max(0, (t - e.startTime) / (e.endTime - e.startTime)))
end

local function value(events, t)
  if not events then return 1 end
  local a, b, p = during(events, t)
  return a + (b - a) * p
end

-- what a line's text says at t: its last step that came, nothing before the first
local function said(steps, t)
  local i = steps.i or 0
  while steps[i + 1] and steps[i + 1].time <= t do i = i + 1 end
  while i > 0 and steps[i].time > t do i = i - 1 end
  steps.i = i
  return i > 0 and steps[i].text or ""
end

on("update", function()
  if not drawn[1] then return end
  local now = level.progressControl.nowTime
  for _, d in ipairs(drawn) do
    local extra, t = d.extra, now * d.bpm / 1.875
    local alpha = value(extra.alpha, t)
    d.transform.localScale = { d.x * value(extra.scaleX, t), d.y * value(extra.scaleY, t), 1 }
    if d.group then
      -- the part of the screen moves, turns and fades as its line does from the screen's middle
      local at, line = d.at, d.line.position
      d.group.alpha, d.transform.position = alpha, { at.x + line.x, at.y + line.y, at.z }
      d.transform.rotation = d.line.rotation
    else
      -- a plain line keeps the game's colour (white, or a full combo's or an all perfect's)
      local r, g, b = 1, 1, 1
      if extra.color then
        local from, to, p = during(extra.color, t)
        r, g, b = from[1] + (to[1] - from[1]) * p, from[2] + (to[2] - from[2]) * p, from[3] + (to[3] - from[3]) * p
      elseif d.plain then
        local c = d.own.color
        r, g, b = c.r, c.g, c.b
      end
      d.paint.color = { r, g, b, alpha }
      if extra.text then
        local text = said(extra.text, t)
        if text ~= d.said then d.paint.text, d.said = text, text end
      end
    end
  end
end)

local progress, manager, speed
local PLAIN = {} -- the look of a note without one

-- a note drawn as its look and its line's hidden times say, after the game placed it: `names` are what draws it.
-- the game writes the colour of a note whose time is past (it fades) every frame, and of a missed hold
local function show(control, names)
  local note = control.noteInfor
  local look, hide = looks[note] or PLAIN, loaded.lines[control.judgeLine.index + 1].hide
  if look == PLAIN and not hide then return end
  local t = control.transform
  if look.yOffset then
    local p = t.localPosition
    t.localPosition = { p.x, p.y + (look.above == 1 and 1 or -1) * look.yOffset * speed, p.z }
  end
  if look.size then
    local s = t.localScale
    if look.on ~= control then look.on, look.width = control, s.x * look.size end
    t.localScale = { look.width, s.y, s.z }
  end
  local now, hidden = progress.nowTime, false
  if hide then
    local at = now * hide.bpm / 1.875
    local span = find(hide, at)
    hidden = span.startTime <= at and at < span.endTime
  end
  if not (look.alpha or look.visibleTime or hide) or names[3] and control.missed and not hidden then return end
  local alpha = hidden and 0 or look.alpha or 1
  if look.visibleTime and note.realTime - now > look.visibleTime then alpha = 0 end
  for i = 2, #names do
    local renderer = control[names[i]]
    renderer.color = { 1, 1, 1, not names[3] and now > note.realTime and renderer.color.a * alpha or alpha }
  end
end

-- a fake is never judged: once its time is past it leaves the field the way NoteUpdateManager takes a judged
-- note away, which is the one calling Judge, on the note its `i` counts
local function pass(control, names)
  local note = control.noteInfor
  if note.noteCode >= 0 then return false end
  if note.realTime + note.holdTime <= progress.nowTime then
    UE.Object.Destroy(control.gameObject)
    manager[names[1]]:RemoveAt(manager.i)
    manager.i = manager.i - 1
  end
  return true
end

on("song", function()
  if not loaded then return end
  progress, manager, speed = level.progressControl, level.judgeControl.noteUpdateManager, CS.LevelInformation.Speed
  for class, names in pairs(NOTES) do
    if next(looks) or loaded.hides then
      hooks[#hooks + 1] = hook(CS[class], "NoteMove", { after = function(control) show(control, names) end })
    end
    if loaded.fakes then
      hooks[#hooks + 1] = hook(CS[class], "Judge", { skip = function(control) return pass(control, names) end })
    end
  end
end)

on("leave", function()
  for _, id in ipairs(hooks) do unhook(id) end
  for _, object in ipairs(made) do UE.Object.Destroy(object) end
  loaded, looks, level, drawn, hooks, made = nil, {}, nil, {}, {}, {}
end)
