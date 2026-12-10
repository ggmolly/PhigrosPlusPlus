-- what a .phc carries past an official chart (chart-codec/README.md): how its notes and lines look, sound and are
-- judged, and its background, videos, play area and shader effects. the game knows none of it

local UE = CS.UnityEngine
-- by the class of a note on the field: NoteUpdateManager's list of them and what draws one
local NOTES = {
  ClickControl = { "clickControls", "_spriteRenderer" },
  DragControl = { "dragControls", "_spriteRenderer" },
  FlickControl = { "flickControls", "_spriteRenderer" },
  HoldControl = { "holdControls", "_holdHeadSpriteRenderer", "_holdSpriteRenderer", "_holdEndSpriteRenderer1" },
}
local LISTS = { "clickControls", "dragControls", "holdControls", "flickControls" } -- by a chart note's type
-- SEPlayer plays its sound 7 for taps and holds, 8 for drags and 9 for flicks
local SOUNDS = { tap = 7, drag = 8, flick = 9 }
local HIT = { ClickControl = 7, DragControl = 8, FlickControl = 9, HoldControl = 7 }
-- LevelUICont's objects by the part of the screen a line stands for, with the point Phira turns it about (from its
-- bottom left, in its sizes)
local UI = { pause = { "pause", 0, 1 }, combonumber = { "combo", 0.5, 0.5 }, combo = { "comboText", 0.5, 0.5 },
  score = { "score", 1, 1 }, bar = { "progressBar", 0, 0.5 }, name = { "songsName", 0, 0 }, level = { "songsLevel", 1, 0 } }
local CANVAS = 1350 -- how wide Re:PhiEdit's screen is, in the pixels its images are measured in
local FAR = 20 -- world units from its line past which NoteUpdateManager hides a note
local JUMPED = 0.5 -- seconds a video may be away from the song before it's moved there
local WHITE = { 1, 1, 1 }
local BRUSH = 30 -- the layer of the discs a brush stamps, which only its own camera draws
-- a chart's effects past these are left out: more effects and uniforms than the corpus' largest (678 and 22), and its
-- shader files as many and as large as phigros.tools keeps them (web/server/fancharts.ts)
local EFFECTS, UNIFORMS, FILES, SHADER = 1024, 32, 32, 64 << 10
local FLOATS = { float = 1, vec2 = 2, vec4 = 4 } -- by the type of a uniform with a default
local ZERO = { 0, 0, 0, 0 } -- what a uniform an effect doesn't set is, as long as its floats

-- charts' shader effects, which slow phones and players sensitive to flashing lights turn off
local shaded = setting("Chart effects", true)

-- the chart being played's extras (the json's keys, its folder and what's worked out of them), from its load to its
-- level's end
local loaded
local looks = {} -- by ChartNote: how it looks, with `fake` for one that's never judged
local level, drawn, hooks, made = nil, {}, {}, {}

-- charts.lua gives a chart it just loaded with its extras' json (nil without any) and the folder of its files. a
-- look names its note by its place in the file, which the game is about to sort
function phigrospp.extras(chart, json, folder)
  looks, loaded = {}, json and phigrospp.json.decode(json)
  if not loaded then return end
  loaded.folder, loaded.ui, loaded.lineControls, loaded.behind, loaded.sprites = folder, {}, {}, {}, {}
  for i, line in ipairs(loaded.lines) do
    local real = chart.judgeLineList._items[i - 1]
    line.bpm = real.bpm
    for _, look in ipairs(line.looks or {}) do
      looks[(look.above == 1 and real.notesAbove or real.notesBelow)._items[look.i]] = look
      look.line = i - 1
      if look.hitTint then look.fx = table.concat(look.hitTint, " ") end
      loaded.reaching = loaded.reaching or look.reach
      -- a built-in sound is the one SEPlayer has, a file is decoded once
      loaded.sounds = loaded.sounds or look.sound and {}
      if look.sound and not SOUNDS[look.sound] and not loaded.sounds[look.sound] then
        loaded.sounds[look.sound], loaded.decoding = { job = phigrospp.decode(folder .. "/" .. look.sound) }, true
      end
    end
    -- a line drawing its notes otherwise than the game
    line.notes = line.hide or line.below or line.control or line.incline
    loaded.notes = loaded.notes or line.notes
    if line.below then loaded.behind[i - 1] = { notes = {} } end
    if line.ui then loaded.ui[line.ui] = i end
  end
  -- the notes are spread over the play area from the size GameInformation keeps, read after this (see SetCodeForNote)
  if loaded.aspect then
    local info = CS.GameInformation.main
    local boxed = phigrospp.box({ width = info.screenW, height = info.screenH })
    if boxed then loaded.screenW, info.screenW = info.screenW, boxed.width end
  end
end

-- the screen a chart of a narrower play area is laid out on in place of `screen` (Screen or a replay's), nil when
-- it's that one: replay.lua asks as the game lays a chart out. the game never lays out wider, so forceAspect does nothing
function phigrospp.box(screen)
  if not (loaded and (loaded.aspect or not loaded.wide)) then return nil end
  local aspect, width, height = loaded.aspect, screen.width, screen.height
  if aspect and aspect < width / height and aspect < 16 / 9 then width = math.floor(height * aspect + 0.5) end
  loaded.wide = math.min(width / height, 16 / 9) * 10
  if width ~= screen.width then return { width = width, height = height, dpi = screen.dpi } end
end

-- fakes join their lines once the real notes have their codes, which replays and phigros.tools' judge go by
hook(CS.LevelControl, "SetCodeForNote", {
  after = function(control)
    if not loaded then return end
    level = control
    if loaded.screenW then CS.GameInformation.main.screenW, loaded.screenW = loaded.screenW, nil end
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

-- a GIF's frames as sprites of one texture (its first only when `still`), each as large as the GIF at 100 pixels a
-- unit, with their delays in ms and their sum. none for a file the decoder can't read
local function animation(bytes, still)
  local texture
  local width, w, h, delays = phigrospp.gif(bytes, still, function(pixels, size, wide, high)
    texture = UE.Texture2D(wide, high, 4, false) -- RGBA32, without mipmaps
    texture:LoadRawTextureData(pixels, size)
    texture:Apply(false, true) -- its pixels on the gpu only
  end)
  local frames = { delays = delays, length = 0 }
  if not width then return frames end
  made[#made + 1] = texture
  local columns = texture.width // w
  for i, delay in ipairs(delays) do
    local rect = { (i - 1) % columns * w, (i - 1) // columns * h, w, h }
    frames[i] = UE.Sprite.Create(texture, rect, { 0.5, 0.5 }, 100 * w / width)
    made[#made + 1], frames.length = frames[i], frames.length + delay
  end
  return frames
end

-- a file's sprites, made once for all the lines showing it: a GIF's frames (as Phira, told by its bytes) or the image.
-- a GIF that plays is kept apart from its still: no file's name ends in a slash
local function sprites(name, still)
  local key = still and name or name .. "/"
  local frames = loaded.sprites[key]
  if frames then return frames end
  local bytes = phigrospp.read(loaded.folder .. "/" .. name)
  if bytes:find("^GIF8") then
    frames = animation(bytes, still)
  else
    local texture = UE.Texture2D(2, 2)
    UE.ImageConversion.LoadImage(texture, il2cpp.bytes(bytes))
    frames = { UE.Sprite.Create(texture, { 0, 0, texture.width, texture.height }, { 0.5, 0.5 }) }
    made[#made + 1], made[#made + 2] = texture, frames[1]
  end
  loaded.sprites[key] = frames
  return frames
end

-- a white disc a unit wide, which brushes stamp
local function disc()
  if loaded.disc then return loaded.disc end
  local n, pixels = 64, {}
  for y = 0, n - 1 do
    for x = 0, n - 1 do
      local edge = n / 2 - math.sqrt((x + 0.5 - n / 2) ^ 2 + (y + 0.5 - n / 2) ^ 2)
      pixels[#pixels + 1] = string.char(255, 255, 255, math.floor(255 * math.min(1, math.max(0, edge)) + 0.5))
    end
  end
  local texture = UE.Texture2D(n, n, 4, false) -- RGBA32, without mipmaps
  texture:LoadRawTextureData(il2cpp.bytes(table.concat(pixels)))
  texture:Apply(false, true)
  loaded.disc = UE.Sprite.Create(texture, { 0, 0, n, n }, { 0.5, 0.5 }, n)
  made[#made + 1], made[#made + 2] = texture, loaded.disc
  return loaded.disc
end

-- a brush's trail is drawn to a texture of the screen's size by a camera of its own, shown over the screen where its
-- line is drawn
local function trail(d, line, own)
  local main = UE.Camera.main
  d.texture = UE.RenderTexture(main.pixelWidth, main.pixelHeight, 0, 0) -- DefaultFormat.LDR
  made[#made + 1] = d.texture
  d.camera = UE.GameObject("phigrospp-brush"):AddComponent(UE.Camera)
  d.camera:CopyFrom(main)
  d.camera.rect, d.camera.aspect, d.camera.targetTexture = { 0, 0, 1, 1 }, main.aspect, d.texture
  d.camera.clearFlags, d.camera.cullingMask, d.camera.enabled = 4, 1 << BRUSH, false -- Nothing
  local canvas = UE.GameObject("phigrospp-line"):AddComponent(UE.Canvas)
  canvas.renderMode, canvas.sortingLayerID, canvas.sortingOrder = 2, own.sortingLayerID, own.sortingOrder -- WorldSpace
  local z = line.transform.position.z
  local lo = main:ViewportToWorldPoint({ 0, 0, z - main.transform.position.z })
  local hi = main:ViewportToWorldPoint({ 1, 1, z - main.transform.position.z })
  local size = { hi.x - lo.x, hi.y - lo.y }
  canvas.transform.position, canvas.transform.sizeDelta = { (lo.x + hi.x) / 2, (lo.y + hi.y) / 2, z }, size
  d.view = phigrospp.ui.place(canvas.transform, "phigrospp-trail", UE.UI.RawImage, { 0, 0 }, size, { 0, 0 })
  d.view.texture, d.t = d.texture, -math.huge
  d.paint = UE.GameObject("phigrospp-brush"):AddComponent(UE.SpriteRenderer)
  d.paint.sprite, d.paint.enabled, d.paint.gameObject.layer = disc(), false, BRUSH
  d.transform = d.paint.transform
  d.transform:SetParent(line.transform, false)
end

-- the texture holds nothing until a disc is stamped
local function wipe(d)
  UE.RenderTexture.active = d.texture
  UE.GL.Clear(false, true, { 0, 0, 0, 0 })
  UE.RenderTexture.active = nil
  d.view.enabled = false
end

-- what draws a line the extras say more about: the game's own is hidden by the chart (its alpha is 0 there)
local function draw(line)
  local extra, own = loaded.lines[line.index + 1], line._judgeLineSpriteRenderer
  if extra.z then own.sortingOrder = own.sortingOrder + extra.z end
  if not extra.alpha then return end
  -- as in Phira, a part of the screen moves with the last line naming it, the others aren't drawn
  if extra.ui and loaded.ui[extra.ui] ~= line.index + 1 then return end
  local d = { extra = extra, own = own, x = 1, y = 1 }
  local scale = line.transform.lossyScale
  if extra.ui then
    local part = UI[extra.ui]
    local object = level.levelUICont[part[1]]
    d.transform, d.line = object.transform, line.transform
    d.group, d.at = object:AddComponent(UE.CanvasGroup), d.transform.position
    -- Phira turns a part about a point of it and scales it about its middle, or about that point with uiFix (the
    -- bar always)
    local rect, size = d.transform.rect, d.transform.lossyScale
    local x, y, w, h = d.at.x + size.x * rect.m_XMin, d.at.y + size.y * rect.m_YMin, size.x * rect.m_Width, size.y * rect.m_Height
    d.turn = { x + part[2] * w, y + part[3] * h }
    d.grow = (loaded.uiFix or extra.ui == "bar") and d.turn or { x + w / 2, y + h / 2 }
    if extra.color and extra.ui ~= "bar" then d.graphics = object:GetComponentsInChildren(UE.UI.Graphic) end
  elseif extra.brush then
    trail(d, line, own)
    wipe(d)
    -- the disc is a unit wide and its radius in Re:PhiEdit's pixels
    d.x, d.y = 2 * loaded.wide / CANVAS / scale.x, 2 * loaded.wide / CANVAS / scale.y
  elseif extra.text then
    local canvas = UE.GameObject("phigrospp-line"):AddComponent(UE.Canvas)
    canvas.renderMode, canvas.sortingLayerID, canvas.sortingOrder = 2, own.sortingLayerID, own.sortingOrder -- WorldSpace
    d.transform = canvas.transform
    d.transform:SetParent(line.transform, false)
    d.transform.sizeDelta = { 0, 0 }
    d.paint = phigrospp.ui.text(d.transform, "text", level.songsName.font, { 0, 0 }, { 0, 0 }, 64, 4, { 0.5, 0.5 })
    -- Phira's letters are 4% of the play area's width high
    d.x, d.y = 0.04 * loaded.wide / 64 / scale.x, 0.04 * loaded.wide / 64 / scale.y
  else
    d.paint = UE.GameObject("phigrospp-line"):AddComponent(UE.SpriteRenderer)
    d.paint.sortingLayerID, d.paint.sortingOrder, d.paint.sprite = own.sortingLayerID, own.sortingOrder, own.sprite
    d.transform = d.paint.transform
    d.transform:SetParent(line.transform, false)
    if extra.texture then
      d.frames = sprites(extra.texture, not extra.gif)
      d.paint.sprite = d.frames[1]
      -- a sprite is 100 pixels a unit, the image as large as on Re:PhiEdit's screen
      d.x, d.y = loaded.wide / CANVAS * 100 / scale.x, loaded.wide / CANVAS * 100 / scale.y
    else
      -- as long as Phira draws a line (4000 pixels of Re:PhiEdit's screen) and as thick as the game's own
      d.x = loaded.wide * 4000 / CANVAS / (own.sprite.bounds.m_Extents.x * 2) / scale.x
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
    loaded.lineControls[line.index] = line -- the judge's fingers are measured on it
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

-- a chart-wide value at t: a number, official events, or its default when absent
local function number(v, default, t)
  if type(v) == "table" then return value(v, t) end
  return v or default
end

local function colour(events, t)
  local from, to, p = during(events, t)
  return from[1] + (to[1] - from[1]) * p, from[2] + (to[2] - from[2]) * p, from[3] + (to[3] - from[3]) * p
end

-- what a line's text says at t: its last step that came, nothing before the first
local function said(steps, t)
  local i = steps.i or 0
  while steps[i + 1] and steps[i + 1].time <= t do i = i + 1 end
  while i > 0 and steps[i].time > t do i = i - 1 end
  steps.i = i
  return i > 0 and steps[i].text or ""
end

-- the level's parts, from its song on. LevelInformation's floorPositions are where each line is
local progress, manager, speed, information

-- Phira's brush stamps a disc of its radius in the line's colour, at its alpha times 2.55, each frame it's above 0,
-- and a radius of 0 or below wipes them. a seek back starts over
local function stamp(d, t, alpha, sx, sy)
  local r = value(d.extra.brush, t)
  if (r <= 0 or t < d.t) and d.view.enabled then wipe(d) end
  d.t = t
  if r <= 0 then return end
  local red, green, blue = 1, 1, 1
  if d.extra.color then red, green, blue = colour(d.extra.color, t) end
  d.paint.color = { red, green, blue, math.min(1, alpha * 2.55) }
  d.transform.localScale = { d.x * sx * r, d.y * sy * r, 1 }
  d.paint.enabled = true
  d.camera:Render()
  d.paint.enabled, d.view.enabled = false, true
end

local function paint(d, t)
  local extra = d.extra
  local alpha, sx, sy = value(extra.alpha, t), value(extra.scaleX, t), value(extra.scaleY, t)
  if extra.brush then return stamp(d, t, alpha, sx, sy) end
  d.transform.localScale = { d.x * sx, d.y * sy, 1 }
  if d.group then
    -- the part of the screen is scaled and turned about its points, then moved as its line is from the screen's
    -- middle, in the line's colour
    local at, turn, grow, line = d.at, d.turn, d.grow, d.line.position
    local angle = math.rad(d.line.eulerAngles.z)
    local c, s = math.cos(angle), math.sin(angle)
    local x, y = grow[1] + (at.x - grow[1]) * sx - turn[1], grow[2] + (at.y - grow[2]) * sy - turn[2]
    d.group.alpha, d.transform.rotation = alpha, d.line.rotation
    d.transform.position = { line.x + turn[1] + c * x - s * y, line.y + turn[2] + s * x + c * y, at.z }
    if d.graphics then
      local r, g, b = colour(extra.color, t)
      for i = 0, #d.graphics - 1 do
        local graphic = d.graphics[i]
        graphic.color = { r, g, b, graphic.color.a }
      end
    end
    return
  end
  -- a plain line keeps the game's colour (white, or a full combo's or an all perfect's)
  local r, g, b = 1, 1, 1
  if extra.color then
    r, g, b = colour(extra.color, t)
  elseif d.plain then
    local c = d.own.color
    r, g, b = c.r, c.g, c.b
  end
  d.paint.color = { r, g, b, alpha }
  if extra.text then
    local text = said(extra.text, t)
    if text ~= d.said then d.paint.text, d.said = text, text end
  end
  -- a GIF shows the frame at its loops played times its length, modulo it (Phira's get_prog_frame)
  local frames = d.frames
  if frames and frames[2] and frames.length > 0 then
    local ms, i = math.floor(math.max(0, value(extra.gif, t)) * frames.length) % frames.length, 1
    while ms >= frames.delays[i] do ms, i = ms - frames.delays[i], i + 1 end
    if i ~= d.frame then d.paint.sprite, d.frame = frames[i], i end
  end
end

-- the chart's background is darker or lighter than the player's setting as much as Phira's default (0.6) is, once
-- LevelInformation has set it
local function dim()
  if not information.judgeLineColorSetOver then return end
  loaded.dimmed = true
  information.backgroundBlack.color = { 0, 0, 0, math.min(1, CS.GameInformation.main.backgroundAlpha * loaded.dim / 0.6) }
end

-- Phira draws nothing outside the play area: black on both sides, under the HUD, which keeps the screen's edges.
-- `area` is its share of the screen's width, by the stage's aspect (phigrospp.zoom): effects not global draw there
local function bars()
  loaded.barred = true
  local f = loaded.wide / 10 * phigrospp.band() / (UE.Screen.width / UE.Screen.height)
  if f > 0.999 then return end
  loaded.area = f
  local canvas = level.levelUICont.score.transform:GetComponentInParent(UE.Canvas, true).rootCanvas.transform
  for _, side in ipairs({ { 0, (1 - f) / 2 }, { (1 + f) / 2, 1 } }) do
    local bar = phigrospp.ui.rect(canvas, "phigrospp-bar", { 0, 0 }, { 0, 0 }, { 0, 0, 0, 1 }, { 0, 0 })
    bar.transform.anchorMin, bar.transform.anchorMax = { side[1], 0 }, { side[2], 1 }
    bar.transform:SetAsFirstSibling()
    made[#made + 1] = bar.gameObject
  end
end

-- a video fills the play area cropped, fits inside it ("inside") or is stretched to it ("fit")
local function frame(v)
  local texture, wide = v.player.texture, loaded.wide / 10
  local r = texture.width / texture.height / wide -- above 1 when the video is wider than the play area
  local w, h, uv = wide / (UE.Screen.width / UE.Screen.height), 1, { 0, 0, 1, 1 }
  if v.scale == "inside" then
    if r > 1 then h = 1 / r else w = w * r end
  elseif v.scale ~= "fit" then
    uv = r > 1 and { (1 - 1 / r) / 2, 0, 1 / r, 1 } or { 0, (1 - r) / 2, 1, r }
  end
  local t = v.view.transform
  t.anchorMin, t.anchorMax, t.sizeDelta = { 0.5 - w / 2, 0.5 - h / 2 }, { 0.5 + w / 2, 0.5 + h / 2 }, { 0, 0 }
  v.view.texture, v.view.uvRect = texture, uv
end

-- a video shows from its time to its end, following the song's clock, speed and pauses
local function film(v, now, t)
  local player = v.player
  local e = now - v.time * 1.875 / loaded.lines[1].bpm
  local on = player.isPrepared and e >= 0 and e < player.length
  if on ~= v.on then
    v.on, v.view.enabled = on, on
    if on then frame(v) end
  end
  local playing = on and progress.isPlaying
  if playing ~= player.isPlaying then
    if playing then player:Play() else player:Pause() end
  end
  if not on then return end
  if math.abs(player.time - e) > JUMPED then player.time = e end
  player.externalReferenceTime, player.playbackSpeed = e, progress.audioSource.audioSource.pitch
  local light = 1 - number(v.dim, 0, t)
  v.view.color = { light, light, light, number(v.alpha, 1, t) }
end

-- a note's own hit sounds, decoded once from the chart's folder. poll raises for a file that can't be: its job is
-- given up before, so its notes keep their kind's sound
local function listen()
  local left = false
  for file, s in pairs(loaded.sounds) do
    local job = s.job
    if job then
      s.job = nil
      local samples, channels, rate = job:poll()
      if samples then
        s.clip = UE.AudioClip.Create(file, #samples // channels, channels, rate, false)
        s.clip:SetData(samples, 0)
        s.pointer, made[#made + 1] = CS.E7.Native.NativeAudio.Load(s.clip), s.clip
      else
        s.job, left = job, true
      end
    end
  end
  loaded.decoding = left
end

-- the uniforms a shader gives a default in a comment after them (`uniform float power; // %0.01%`, as Phira reads
-- them) as { name, floats, value = }, nil when one can't be read: Phira refuses such a shader
local function defaults(source)
  local found = {}
  for kind, name, text in source:gmatch("uniform%s+([%w_]+)%s+([%w_]+);%s+//%s+%%([^%%]+)%%") do
    local numbers = {}
    for x in (text .. ","):gmatch("([^,]*),") do
      local n = tonumber(x)
      if not n then return nil end
      numbers[#numbers + 1] = n
    end
    if #numbers ~= FLOATS[kind] then return nil end
    found[#found + 1] = { name, #numbers, value = numbers }
  end
  return found
end

-- a var of an effect as a uniform: { name, floats, value = } or, when it changes, { name, floats, events = }
local function uniform(name, v)
  if type(v) ~= "table" then return { name, 1, value = { v } } end
  if type(v[1]) ~= "table" then return { name, #v, value = v } end
  return { name, type(v[1].start) == "table" and #v[1].start or 1, events = v }
end

-- a chart's shader file, nil when it's larger than SHADER
local function read(path)
  local file = assert(io.open(path, "rb"))
  local text = file:read(SHADER + 1) or ""
  file:close()
  return #text <= SHADER and text or nil
end

-- the chart's effects and shaders handed to effects.c, nil when none can be drawn. an effect's uniforms: its shader's
-- defaults, its vars (one replaces a default as large), then zero for the vars its shader's other effects set
local function shading()
  local sources, shaders, list, files = {}, {}, {}, 0
  -- an effect's shader as { its place in sources, its defaults, the vars (no default) its effects set by name = floats
  -- and how many }, false for one left out
  local function shader(e)
    local key = e.shader or "/" .. e.file
    if shaders[key] == nil then
      local text
      if e.shader then
        text = phigrospp.bundle["shaders/" .. e.shader .. ".glsl"]
      elseif files < FILES then
        files, text = files + 1, read(loaded.folder .. "/" .. e.file)
      end
      local found = text and defaults(text)
      if found then sources[#sources + 1] = text end
      shaders[key] = found and { #sources, found, {}, 0 } or false
    end
    return shaders[key]
  end
  for _, e in ipairs(loaded.effects) do
    local s = #list < EFFECTS and shader(e)
    if s then
      local uniforms, at = {}, {}
      for i, u in ipairs(s[2]) do uniforms[i], at[u[1]] = u, i end
      for name, v in pairs(e.vars or {}) do
        local u, i = uniform(name, v), at[name]
        if not i then
          uniforms[#uniforms + 1] = u
          at[name] = #uniforms
        elseif uniforms[i][2] == u[2] then
          uniforms[i] = u
        end
      end
      if #uniforms <= UNIFORMS then
        for i = #s[2] + 1, #uniforms do
          local name, floats = uniforms[i][1], uniforms[i][2]
          if not s[3][name] then s[3][name], s[4] = floats, s[4] + 1 end
        end
        list[#list + 1] = { source = s[1], global = e.global == 1, uniforms = uniforms, set = at, shader = s,
          start = e.start, ["end"] = e["end"] }
      end
    end
  end
  -- a program is shared by its effects and keeps what the last was given, where Phira gives each effect its own, zero
  -- for what it doesn't set. an effect is left out when its shader has more vars than a uniform list may hold
  local kept = {}
  for _, e in ipairs(list) do
    local s = e.shader
    if #s[2] + s[4] <= UNIFORMS then
      for name, floats in pairs(s[3]) do
        if not e.set[name] then e.uniforms[#e.uniforms + 1] = { name, floats, value = ZERO } end
      end
      kept[#kept + 1] = e
    end
  end
  local handle = kept[1] and phigrospp.effects(sources, kept)
  return handle and { handle = handle, list = kept, values = {} }
end

-- the effects on at t (the lines' time) and their uniforms' values, drawn over the next frames. as Phira, they keep
-- the song's time: paused, they stay as they are, and a replay seeking or played faster moves them along
local function shade(now, t)
  local s, n = loaded.shading, 0
  local values = s.values
  for i, e in ipairs(s.list) do
    if e.start <= t and t < e["end"] then
      n = n + 1
      values[n] = i
      for _, u in ipairs(e.uniforms) do
        local floats, events = u[2], u.events
        if not events then
          for k = 1, floats do values[n + k] = u.value[k] end
        elseif floats == 1 then
          values[n + 1] = value(events, t)
        else
          local a, b, p = during(events, t)
          for k = 1, floats do values[n + k] = a[k] + (b[k] - a[k]) * p end
        end
        n = n + floats
      end
    end
  end
  s.handle:frame(now, values, n, loaded.area or 1, phigrospp.band())
end

on("update", function()
  if not loaded then return end
  if loaded.dim and loaded.listed and not loaded.dimmed then dim() end
  if loaded.decoding then listen() end
  if loaded.aspect and loaded.listed and not loaded.barred then bars() end
  if not (drawn[1] or loaded.listed and (loaded.videos or loaded.shading)) then return end
  local now = level.progressControl.nowTime
  for _, d in ipairs(drawn) do paint(d, now * d.extra.bpm / 1.875) end
  if not loaded.listed then return end
  local t = now * loaded.lines[1].bpm / 1.875 -- the lines' time, which every line with chart-wide keys shares
  if loaded.videos then
    for _, v in ipairs(loaded.videos) do film(v, now, t) end
  end
  if loaded.shading then shade(now, t) end
end)

local PLAIN = {} -- the look of a note without one
local widths = {} -- by note control: its width before its look and line changed it

-- a line's control curve at distance d: linear between its points, held past both ends
local function curve(points, d)
  if not points then return 1 end
  local lo, hi = 1, #points
  if d <= points[lo][1] then return points[lo][2] end
  if d >= points[hi][1] then return points[hi][2] end
  while hi - lo > 1 do
    local mid = (lo + hi) // 2
    if points[mid][1] <= d then lo = mid else hi = mid end
  end
  local a, b = points[lo], points[hi]
  return a[2] + (b[2] - a[2]) * (d - a[1]) / (b[1] - a[1])
end

-- the game copies a hit effect from its prefab: a note with a hit tint gets it from a copy in that colour, kept
-- behind the camera and from ending as skin.lua's are (a skin's copy is copied too)
local copies = {}
local function tinted(prefab, look)
  local mine = copies[prefab] or {}
  copies[prefab] = mine
  if not mine[look.fx] then
    local copy = UE.Object.Instantiate(prefab)
    local renderer, c = copy:GetComponent(UE.SpriteRenderer), look.hitTint
    renderer.color = { c[1], c[2], c[3], renderer.color.a }
    copy:GetComponent(CS.DestroyThis).i = -math.huge
    copy.transform.position = { 0, 0, -1e6 }
    mine[look.fx], made[#made + 1] = copy, copy
  end
  return mine[look.fx]
end

-- a hold's head and end keep their height when its body is stretched
local function unstretch(part, k)
  local s = part.localScale
  part.localScale = { s.x, s.y / k, s.z }
end

-- a note drawn as its look and its line say, after the game placed it: `names` are what draws it. the game writes
-- the colour of a note whose time is past (it fades) every frame, and of a missed hold
local function show(control, names)
  local note, index = control.noteInfor, control.judgeLine.index
  local look, extra = looks[note] or PLAIN, loaded.lines[index + 1]
  if look == PLAIN and not extra.notes then return end
  local t, now, hold, curves = control.transform, progress.nowTime, names[3], extra.control
  -- Phira's control curves and incline go by the note's distance to its line in floor units
  local k, x, size, fade = 1, 1, 1, 1
  if curves or extra.incline then
    local d = note.floorPosition - information.floorPositions[index]
    local at = d + (not hold and look.yOffset and look.yOffset / note.speed or 0)
    if curves then
      k, size, fade = curve(curves.speed, at), curve(curves.size, at), curve(curves.alpha, at)
      if not hold then x = curve(curves.x, at) end
    end
    if extra.incline and not hold then
      if extra.at ~= now then extra.at, extra.tilt = now, math.sin(math.rad(value(extra.incline, now * extra.bpm / 1.875))) end
      x = x * (1 - 1.5 * extra.tilt * (d * note.speed * k + (look.yOffset or 0)))
    end
  end
  if look.yOffset or k ~= 1 or x ~= 1 then
    local p = t.localPosition
    t.localPosition = { p.x * x, p.y * k + (look.above == 1 and 1 or -1) * (look.yOffset or 0) * speed, p.z }
  end
  local stretched = hold and k ~= 1 and k ~= 0
  if look.size or size ~= 1 or stretched then
    local s = t.localScale
    widths[control] = widths[control] or s.x
    t.localScale = { widths[control] * (look.size or 1) * size, stretched and s.y * k or s.y, s.z }
    if stretched then
      unstretch(control.holdHead.transform, k)
      unstretch(control.holdEnd.transform, k)
    end
  end
  if look.hitTint and hold and look.dressed ~= control then
    look.dressed, control.perfect, control.good = control, tinted(control.perfect, look), tinted(control.good, look)
  end
  local hide, hidden = extra.hide, false
  if hide then
    local at = now * extra.bpm / 1.875
    local span = find(hide, at)
    hidden = span.startTime <= at and at < span.endTime
  end
  -- a line Phira draws its notes behind doesn't fade them past their time
  local kept = extra.below and not hold and now > note.realTime
  if not (look.tint or look.alpha or look.visibleTime or hide or curves and curves.alpha or kept) then return end
  local missed = hold and control.missed and not hidden
  if missed and not look.tint then return end
  local alpha = hidden and 0 or (look.alpha or 1) * fade
  if look.visibleTime and note.realTime - now > look.visibleTime then alpha = 0 end
  local c, fading = look.tint or WHITE, not (hold or extra.below) and now > note.realTime
  for i = 2, #names do
    local renderer = control[names[i]]
    local a = missed and renderer.color.a or fading and renderer.color.a * alpha or alpha
    renderer.color = { c[1], c[2], c[3], a }
  end
end

-- a fake is never judged: past its time it leaves the field the way NoteUpdateManager, which calls Judge, takes a
-- judged note away (its `i` counts it). on a line drawn behind, one that isn't a hold goes on until the game's cull
local function pass(control, names)
  local note = control.noteInfor
  if note.noteCode >= 0 then return false end
  if note.realTime + note.holdTime > progress.nowTime then return true end
  local index = control.judgeLine.index
  if names[3] or not loaded.lines[index + 1].below
      or math.abs((note.floorPosition - information.floorPositions[index]) * note.speed) * speed > FAR then
    UE.Object.Destroy(control.gameObject)
    manager[names[1]]:RemoveAt(manager.i)
    manager.i = manager.i - 1
  end
  return true
end

-- what a test of the judge changed, by threes (what has it, its key, what it was), put back after the test
local swapped = {}
local function swap(holder, key, to)
  local n = #swapped
  swapped[n + 1], swapped[n + 2], swapped[n + 3] = holder, key, holder[key]
  holder[key] = to
end

local function unswap()
  for i = #swapped - 2, 1, -3 do
    swapped[i][swapped[i + 1]] = swapped[i + 2]
    swapped[i], swapped[i + 1], swapped[i + 2] = nil, nil, nil
  end
end

-- Phira's judge area divides a touch's distance along the line to a note by its reach: taps, holds starting and
-- flicks within a second are moved toward the finger for its test, the same sums as web/src/judge.ts
local function near(_, finger)
  local list, now = loaded.reaches, progress.nowTime
  local i = list.i or 1
  while list[i] and list[i].t < now - 1 do i = i + 1 end
  while i > 1 and list[i - 1].t >= now - 1 do i = i - 1 end
  list.i = i
  while list[i] and list[i].t <= now + 1 do
    local r = list[i]
    local x, fx = r.note.positionX, loaded.lineControls[r.line].fingerPositionX[finger]
    swap(r.note, "positionX", fx + (x - fx) / r.k)
    i = i + 1
  end
end

-- drags and holds being held test every finger against the note: those fingers are moved toward a note with a
-- reach. a note with its own hit sound has it put where its kind's is
local function judging(control, index, fingers)
  local look = looks[control.noteInfor]
  if not look then return end
  if look.sound then
    local pointers = CS.SEPlayer.pointers
    local pointer = SOUNDS[look.sound] and pointers[SOUNDS[look.sound]] or loaded.sounds[look.sound].pointer
    if pointer then swap(pointers, index, pointer) end
  end
  if fingers and look.reach then
    local line, x = control.judgeLine, control.noteInfor.positionX
    local xs = line.fingerPositionX
    for i = 0, line.numOfFingers - 1 do swap(xs, i, x + (xs[i] - x) / look.reach) end
  end
end

-- the game hides a note behind its line before its time: on a line Phira draws them behind it's shown again and
-- placed (a hold's NoteMove doesn't there). notes go by floor position, from the farthest that can be on screen
local function behind()
  for index, b in pairs(loaded.behind) do
    if b.dirty then
      local alive, slowest = {}, math.huge
      for _, n in ipairs(b.notes) do
        if il2cpp.alive(n.control) then
          alive[#alive + 1], slowest = n, math.min(slowest, math.abs(n.speed))
        end
      end
      table.sort(alive, function(p, q) return p.fp < q.fp end)
      b.notes, b.reach, b.dirty = alive, FAR / (slowest * speed), false
    end
    local floor, notes = information.floorPositions[index], b.notes
    local lo, hi = 1, #notes + 1
    while lo < hi do
      local mid = (lo + hi) // 2
      if notes[mid].fp < floor - b.reach then lo = mid + 1 else hi = mid end
    end
    for i = lo, #notes do
      local n = notes[i]
      local d = n.fp - floor
      if d >= 0 then break end
      local c = n.control
      if il2cpp.alive(c) and not c.isVisible and math.abs(d * n.speed) * speed <= FAR then
        c.isVisible = true
        if n.hold then c.transform.localPosition = { n.x, n.side * d * n.speed * speed, 0 } end
        c:NoteMove()
      end
    end
  end
end

-- the notes of such a line, as the game makes their controls (at the song's start, and again going back in it)
local function created(line, i, above)
  local b = loaded.behind[line.index]
  if not b then return end
  local note = (above and line.notesAbove or line.notesBelow)._items[i]
  local list = manager[LISTS[note.type]]
  -- the game places a hold by its distance alone, the other notes by theirs times their speed
  b.notes[#b.notes + 1] = { control = list._items[list._size - 1], fp = note.floorPosition,
    speed = note.type == 3 and 1 or note.speed, x = note.positionX, side = above and 1 or -1, hold = note.type == 3 }
  b.dirty = true
end

-- a video under the lines and over the background's dim, decoded by the system, without its sound
local function videos()
  local black = information.backgroundBlack
  for _, v in ipairs(loaded.videos) do
    v.view = phigrospp.ui.place(black.transform, "phigrospp-video", UE.UI.RawImage, { 0, 0 }, { 0, 0 }, { 0.5, 0.5 })
    v.view.enabled = false
    v.player = v.view.gameObject:AddComponent(UE.Video.VideoPlayer)
    -- APIOnly: the frames are only drawn to player.texture. ExternalTime: it follows externalReferenceTime
    v.player.playOnAwake, v.player.renderMode, v.player.audioOutputMode = false, 4, 0
    v.player.timeReference, v.player.url = 2, loaded.folder .. "/" .. v.file
    v.player:Prepare()
    made[#made + 1] = v.view.gameObject
  end
end

on("song", function()
  if not loaded then return end
  progress, manager, speed = level.progressControl, level.judgeControl.noteUpdateManager, CS.LevelInformation.Speed
  information = level.levelInformation
  local reaches, tints = {}, {}
  for note, look in pairs(looks) do
    if look.reach then reaches[#reaches + 1] = { note = note, k = look.reach, line = look.line, t = note.realTime } end
    if look.hitTint and not look.fake then tints[note.noteCode] = look end
  end
  table.sort(reaches, function(a, b) return a.t < b.t end)
  loaded.reaches = reaches
  for class, names in pairs(NOTES) do
    if next(looks) or loaded.notes then
      hooks[#hooks + 1] = hook(CS[class], "NoteMove", { after = function(control) show(control, names) end })
    end
    if loaded.fakes then
      hooks[#hooks + 1] = hook(CS[class], "Judge", { skip = function(control) return pass(control, names) end })
    end
    local fingers = loaded.reaching and (class == "DragControl" or class == "HoldControl")
    if loaded.sounds or fingers then
      hooks[#hooks + 1] = hook(CS[class], "Judge", {
        before = function(control) judging(control, HIT[class], fingers) end,
        after = unswap,
      })
    end
  end
  if reaches[1] then
    for _, method in ipairs({ "CheckNote", "CheckFlick" }) do
      hooks[#hooks + 1] = hook(CS.JudgeControl, method, { before = near, after = unswap })
    end
  end
  if next(tints) then
    for method, field in pairs({ Perfect = "perfectJudge", Good = "goodJudge" }) do
      local kept
      hooks[#hooks + 1] = hook(CS.ScoreControl, method, {
        before = function(score, code)
          local look = tints[code]
          if look then kept, score[field] = score[field], tinted(score[field], look) end
        end,
        after = function(score)
          if kept then score[field], kept = kept, nil end
        end,
      })
    end
  end
  if next(loaded.behind) then
    hooks[#hooks + 1] = hook(CS.JudgeLineControl, "CreateNote", { after = created })
    hooks[#hooks + 1] = hook(CS.NoteUpdateManager, "Update", { after = behind })
  end
  if loaded.videos then videos() end
  if loaded.effects and shaded() then loaded.shading = shading() end
end)

on("leave", function()
  for _, id in ipairs(hooks) do unhook(id) end
  -- the level's objects die with it, the textures and clips don't
  for _, object in ipairs(made) do
    if il2cpp.alive(object) then UE.Object.Destroy(object) end
  end
  if loaded then
    for _, s in pairs(loaded.sounds or {}) do
      if s.job then s.job:cancel() elseif s.pointer then s.pointer:Unload() end
    end
    if loaded.shading then loaded.shading.handle:close() end
  end
  loaded, looks, level, drawn, hooks, made, widths, copies = nil, {}, nil, {}, {}, {}, {}, {}
end)
