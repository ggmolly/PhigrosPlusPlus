-- timers, the current scene and images for mods

local UE = CS.UnityEngine
local SceneManager, Scene = UE.SceneManagement.SceneManager, UE.SceneManagement.Scene

local timers = {}

local function schedule(delay, fn, period)
  local timer = { at = now() + delay, fn = fn, period = period, sandboxed = phigrospp.samuelle.is(fn) }
  timers[#timers + 1] = timer
  return function() timer.cancelled = true end
end

-- both return a function cancelling the timer
function after(seconds, fn) return schedule(seconds, fn) end

function every(seconds, fn) return schedule(seconds, fn, seconds) end

local function runTimers()
  local t = now()
  for i = #timers, 1, -1 do
    local timer = timers[i]
    if not timer.cancelled and t >= timer.at and not (timer.sandboxed and phigrospp.samuelle.held) then
      local ok, err = xpcall(timer.fn, phigrospp.fault)
      if not ok then print("timer failed: " .. err) end
      if ok and timer.period then timer.at = t + timer.period else timer.cancelled = true end
    end
    if timer.cancelled then table.remove(timers, i) end
  end
end

-- on a developer's device, phigros++/eval.lua (what `mod.mjs eval` sends) runs once in the live state and is removed: its
-- value or returns are printed, one level deep for tables, then "eval done" for the script to stop reading the log
local EVAL = phigrospp.root .. "/eval.lua"

local function dump(value)
  if type(value) ~= "table" then return tostring(value) end
  local lines, keyed = {}, {}
  for _, v in ipairs(value) do lines[#lines + 1] = tostring(v) end
  for k, v in pairs(value) do
    if math.type(k) ~= "integer" or k < 1 or k > #lines then keyed[#keyed + 1] = ("%s = %s"):format(tostring(k), tostring(v)) end
  end
  table.sort(keyed)
  table.move(keyed, 1, #keyed, #lines + 1, lines)
  return table.concat(lines, "\n")
end

-- the traceback stops where the eval's chunk was called from, the core's frames under it say nothing
local function traceback(err) return (debug.traceback(err, 2):gsub("\n%s*%[C%]: in function 'xpcall'.*", "")) end

every(1, function()
  local file = phigrospp.dev() and io.open(EVAL, "rb")
  if not file then return end
  local source = file:read("a")
  file:close()
  os.remove(EVAL)
  phigrospp.evaluated = true -- the plays after it are unranked (replay.lua)
  local chunk, why = load("return " .. source, "=eval", "t")
  if not chunk then chunk, why = load(source, "=eval", "t") end
  local result = chunk and table.pack(xpcall(chunk, traceback)) or { n = 2, false, why }
  -- a line at a time: android cuts a log line at about 4 KB
  for i = 2, result.n do
    for line in dump(result[i]):gmatch("[^\n]+") do print(line) end
  end
  print("eval done")
end)

-- scenes are told apart by handle, their name is the file name of their path
local handle, current

local function nameOf(scene) return Scene.GetPathInternal(scene.m_Handle):match("([^/]+)%.unity$") end

function scene() return current end

-- counts the frames, for what is worth reading once a frame only
phigrospp.frame = 0

on("update", function()
  phigrospp.frame = phigrospp.frame + 1
  runTimers()
  local active = SceneManager.GetActiveScene()
  if active.m_Handle ~= handle then
    handle, current = active.m_Handle, nameOf(active)
    -- a reload destroys our chapters' cards, which the chapter screen only makes as it starts: it's opened again, and
    -- its event comes then
    if current == "ChapterSelector" and phigrospp.reloaded and phigrospp.frame == 1 then
      return SceneManager.LoadScene(current)
    end
    phigrospp.emit("scene", current)
  end
end)

-- the game's Button calls listeners we can't make from lua, so clicks on buttons we made are caught here. a button's
-- function runs in a coroutine, so it can wait for a choice in a dialog (phigrospp.ui.confirm)
local clicks = {} -- by button: { fn =, sound = }
local running = {} -- the coroutine each button's function last ran in
local holds = {} -- what phigrospp.hold waits on

-- a mod can't give another to a button of the core. sound is one of ui.sound's, "tap" when left out, false for a
-- button of the game that still does (and sounds) as it did
function phigrospp.click(button, fn, sound)
  local samuelle, old = phigrospp.samuelle, clicks[button]
  if old and samuelle.is(fn) and not samuelle.is(old.fn) then error("the button is Phigros++'s own", 2) end
  clicks[button] = { fn = fn, sound = sound == nil and "tap" or sound }
end

-- fn runs, like a click's, once a finger stayed `seconds` where on(x, y) says a point of the screen (pixels) is
function phigrospp.hold(on, seconds, fn) holds[#holds + 1] = { on = on, seconds = seconds, fn = fn } end

local resume = phigrospp.resume

-- Input.touchCount, read once a frame for the holds and the touch areas
local counted, touching
local function touchCount()
  if counted ~= phigrospp.frame then counted, touching = phigrospp.frame, UE.Input.touchCount end
  return touching
end

-- the game checks interactable after this hook runs
hook(UE.UI.Button, "OnPointerClick", {
  before = function(clicked)
    local click, co = clicks[clicked], running[clicked]
    -- a function still waiting (for an answer, a dialog) isn't started again by a second tap
    if not click or not clicked:IsInteractable() or co and coroutine.status(co) == "suspended" then return end
    if click.sound then phigrospp.ui.sound(click.sound) end
    running[clicked] = coroutine.create(click.fn)
    resume(running[clicked])
  end,
})

on("update", function()
  if #holds == 0 or phigrospp.samuelle.held or touchCount() == 0 then return end
  local fingers = touches()
  for _, held in ipairs(holds) do
    local still
    for _, t in ipairs(fingers) do
      if t.id == held.id and t.phase ~= 3 and t.phase ~= 4 then still = true end -- not Ended or Canceled
      if t.phase == 0 and held.on(t.x, t.y) then held.id, held.since, still = t.id, now(), true end -- Began
    end
    if not still then held.id = nil end
    if held.id and now() - held.since >= held.seconds then
      held.id = nil
      resume(coroutine.create(held.fn))
    end
  end
end)

-- buttons that died with their scene are forgotten, and so is what still waits: a dialog gone with it never answers
on("scene", function()
  running = {}
  for button in pairs(clicks) do
    if not il2cpp.alive(button) then clicks[button] = nil end
  end
end)

-- a path relative to the file of the mod calling an api function `level` frames up
function phigrospp.resolve(path, level)
  if path:sub(1, 1) == "/" then return path end
  return debug.getinfo(level + 1, "S").source:match("^@(.*/)") .. path
end

-- unity destroys textures and sprites nothing in a scene uses when scenes change, assets made by the api are kept
-- until the next reload instead
local assets = {}

function phigrospp.asset(object)
  object.hideFlags = 32 -- DontUnloadUnusedAsset
  assets[#assets + 1] = object
  return object
end

on("unload", function()
  for _, asset in ipairs(assets) do UE.Object.Destroy(asset) end
end)

-- image("logo.png") is a Sprite of a png or jpg next to the calling mod's file
local images = {}

-- a Texture2D of a png's or jpg's bytes
function phigrospp.texture(bytes)
  local texture = phigrospp.asset(UE.Texture2D(2, 2))
  UE.ImageConversion.LoadImage(texture, il2cpp.bytes(bytes))
  return texture
end

-- a Texture2D of RGBA bytes, from its bottom left. whoever asks for it destroys it
function phigrospp.raster(width, height, pixels)
  local texture = UE.Texture2D(width, height, 4, false) -- RGBA32, without mipmaps
  texture:LoadRawTextureData(il2cpp.bytes(pixels))
  texture:Apply(false, true) -- its pixels on the gpu only
  return texture
end

-- a jpg of an image (a png's or jpg's bytes) width by height: scaled to cover them and cut around its middle. the
-- gpu scales it, and softens it for `blur` by drawing it small first, then larger step by step
function phigrospp.jpg(bytes, width, height, blur)
  local source, RT = UE.Texture2D(2, 2), UE.RenderTexture
  UE.ImageConversion.LoadImage(source, il2cpp.bytes(bytes))
  local cover = math.max(width / source.width, height / source.height)
  local drawn = source
  for _, size in ipairs(blur and { 1 / 8, 1 / 16, 1 / 8, 1 / 4, 1 / 2, 1 } or { 1 }) do
    local target = RT.GetTemporary(math.ceil(source.width * cover * size), math.ceil(source.height * cover * size))
    UE.Graphics.Blit(drawn, target)
    if drawn ~= source then RT.ReleaseTemporary(drawn) end
    drawn = target
  end
  local out = UE.Texture2D(width, height)
  RT.active = drawn
  out:ReadPixels({ (drawn.width - width) // 2, (drawn.height - height) // 2, width, height }, 0, 0)
  RT.active = nil
  RT.ReleaseTemporary(drawn)
  local jpg = il2cpp.unbytes(UE.ImageConversion.EncodeToJPG(out, 85))
  UE.Object.Destroy(source)
  UE.Object.Destroy(out)
  return jpg
end

function image(path)
  path = phigrospp.resolve(path, 2)
  if not images[path] then
    local texture = phigrospp.texture(phigrospp.read(path))
    images[path] = phigrospp.asset(UE.Sprite.Create(texture, { 0, 0, texture.width, texture.height }, { 0.5, 0.5 }))
  end
  return images[path]
end

-- a white n by n sprite drawn from shape(x, y), the signed distance in pixels from the pixel to the shape's edge
-- (negative inside) with the centre at 0, 0. it's tinted by the Image showing it
function phigrospp.sprite(n, shape, border)
  local pixels, c = {}, (n - 1) / 2
  for y = 0, n - 1 do
    for x = 0, n - 1 do
      local alpha = math.max(0, math.min(1, 0.5 - shape(x - c, y - c)))
      pixels[y * n + x + 1] = { r = 255, g = 255, b = 255, a = math.floor(alpha * 255) }
    end
  end
  local texture = phigrospp.asset(UE.Texture2D(n, n))
  texture.wrapMode = 1 -- Clamp, so a stretched sprite's edges don't blend with the opposite ones
  texture:SetPixels32(pixels)
  texture:Apply()
  if not border then return phigrospp.asset(UE.Sprite.Create(texture, { 0, 0, n, n }, { 0.5, 0.5 })) end
  -- a sliced sprite needs a FullRect mesh
  return phigrospp.asset(UE.Sprite.Create(texture, { 0, 0, n, n }, { 0.5, 0.5 }, 100, 0, 0, { border, border, border, border }))
end

-- the open dialogs, only the last one shown: { transform =, draw = what it redraws every frame (its bar, its
-- tiles), close = what closes it }
local dialogs = {}
local asked = {} -- the options of the dialogs asked for outside of a coroutine, shown one at a time in a menu
local MENUS = { ChapterSelector = true, SongSelector = true }

-- a tile of a dialog's grid: a slanted plate to tap, an icon over a label and a note. returns what repaints it, lit in
-- its colour while cell.on() says so. without an icon, the label (and its note) is centered and takes the colour
local function tile(parent, font, cell, pos, size)
  local ui, lean = phigrospp.ui, size[2] * CS.SettingItemsManager.InverseSlope
  local plate = ui.bar(parent, "phigrospp-dialog-tile", { pos[1] + lean / 2, pos[2] + size[2] }, size, { 1, 1, 1, 1 })
  ui.tappable(plate, cell.tap)
  local middle = (size[1] - lean) / 2
  local block, icon = cell.note and 82 or 36, nil -- block: the label with the note under it
  local low = (size[2] - block) / 2
  if cell.icon then
    icon = ui.rect(plate.transform, "Icon", { middle, size[2] - 14 }, { 76, 76 }, cell.colour, { 0.5, 1 })
    icon.sprite, low, block = cell.icon, 0, 82
  end
  local label = ui.text(plate.transform, "Label", font, { middle, low + block - 36 }, { size[1], 36 }, 30, 4,
    { 0.5, 0 })
  local note = cell.note and ui.text(plate.transform, "Note", font, { middle, low + 12 }, { size[1], 30 }, 24, 4,
    { 0.5, 0 })
  label.text = cell.label
  return function()
    local lit = cell.on()
    local dark = ui.colours.dark -- what's drawn on a lit tile
    plate.color = lit and cell.colour or { 1, 1, 1, 0.08 }
    if icon then icon.color = lit and dark or cell.colour end
    label.color = lit and dark or icon and { 1, 1, 1, 1 } or cell.colour
    if note then note.color, note.text = lit and dark or { 1, 1, 1, 0.6 }, cell.note() end
  end
end

-- grid.about's card under a dialog's message and grid, `height` high: an icon, a label with its note and a text,
-- centered on the icon in the space left of yes. it goes left with the panel's edges, as the grid's rows do
local function about(parent, font, describe, height, slope)
  local ui = phigrospp.ui
  local MIDDLE, WIDE, ICON, INDENT, LABEL = -109, 820, 80, 104, 44 -- MIDDLE: under the grid, from the popup's layout
  local x = (MIDDLE - height) * slope
  local icon = ui.rect(parent, "phigrospp-dialog-about-icon", { x, MIDDLE }, { ICON, ICON }, { 1, 1, 1, 1 }, { 0, 0.5 })
  local label = ui.text(parent, "phigrospp-dialog-about-label", font, { 0, 0 }, { WIDE - INDENT, LABEL }, 32, 0, { 0, 1 })
  local text = ui.text(parent, "phigrospp-dialog-about-text", font, { 0, 0 }, { WIDE - INDENT, 70 }, 26, 0, { 0, 1 })
  label.horizontalOverflow, text.horizontalOverflow, text.color = 0, 0, { 1, 1, 1, 0.6 } -- Wrap
  local shown
  return function()
    local a = describe() or {}
    local key = ("%s\0%s\0%s\0%s"):format(a.label, a.note, a.text, a.icon)
    if key == shown then return end
    shown = key
    icon.enabled = a.icon ~= nil
    icon.sprite, icon.color = a.icon, a.colour or { 1, 1, 1, 1 }
    label.text = a.label and (a.note and a.note ~= "" and ("%s <color=#ffffff99>%s</color>"):format(a.label, a.note)
      or a.label) or ""
    text.text = a.text or ""
    -- the label and the text's lines are centered on the icon, however many lines the text wraps to
    local top = MIDDLE + (LABEL + text.preferredHeight) / 2
    label.rectTransform.anchoredPosition = { x + INDENT, top }
    text.rectTransform.anchoredPosition = { x + INDENT, top - LABEL }
  end
end

-- calls each(item) for the ones whose object lives, an item whose object died with its scene or each() says is done
-- (true) is forgotten
local function live(items, each)
  for i = #items, 1, -1 do
    if not il2cpp.alive(items[i].transform) or each(items[i]) then table.remove(items, i) end
  end
end
-- the game's own confirmation popup, loaded in every menu
local function popup()
  local prefab = UE.Resources.FindObjectsOfTypeAll(il2cpp.typeof(CS.ConfirmationPopup))[0]
  assert(prefab, "the game's confirmation popup isn't loaded")
  return prefab
end

-- what android's back closes when no dialog is open, the last one shown first: { transform =, leave = }
local screens = {}

-- the panels, lists, videos, touch areas, spinners and text boxes of phigrospp.ui that are on screen
local panels, lists, videos, areas, spinners, fields = {}, {}, {}, {}, {}, {}
local fingers, asking = {}, nil -- the area each finger landed on, and the keyboard ui.ask waits on

-- whether the player is typing, in the keyboard of ui.ask or a text box
function phigrospp.samuelle.typing()
  local events = UE.EventSystems.EventSystem.current
  local picked = events and events.currentSelectedGameObject
  local box = il2cpp.alive(picked) and picked:GetComponent(UE.UI.InputField) or nil
  return asking ~= nil or box ~= nil and box.isFocused
end

-- buttons and dialogs take taps through an EventSystem, which a level has none of
local function events()
  if UE.EventSystems.EventSystem.current then return end
  UE.GameObject("phigrospp-events"):AddComponent(UE.EventSystems.EventSystem).gameObject
    :AddComponent(UE.EventSystems.StandaloneInputModule)
end

local function keep() return false end

-- a finger's point in an area's units from its bottom left, the area being on an overlay canvas (world is pixels)
local function inside(t, x, y)
  local at, scale, r = t.position, t.lossyScale, t.rect
  x, y = (x - at.x) / scale.x - r.m_XMin, (y - at.y) / scale.y - r.m_YMin
  return x, y, x >= 0 and y >= 0 and x <= r.m_Width and y <= r.m_Height
end

-- each finger goes to the last made area it lands on, and stays with it until it lifts
on("update", function()
  if asking and asking.keyboard.status ~= 0 then -- not Visible
    local done = asking
    asking = nil
    done.back(done.keyboard.status == 1 and done.keyboard.text or nil) -- Done
  end
  -- dead areas are only forgotten while a finger is down, which is all they're looked at for
  if #areas == 0 or touchCount() == 0 then return end
  live(areas, keep)
  if #areas == 0 then return end
  local all, dialog = UE.Input.touches, il2cpp.alive(phigrospp.ui.dialog) and phigrospp.ui.dialog.transform
  for i = 0, #all - 1 do
    local touch = all[i]
    local id, phase, px, py = touch.m_FingerId, touch.m_Phase, touch.m_Position.x, touch.m_Position.y
    if phase == 0 then -- Began
      fingers[id] = nil
      for a = #areas, 1, -1 do
        local area = areas[a]
        local x, y, hit = inside(area.transform, px, py)
        if hit and area.transform.gameObject.activeInHierarchy and not phigrospp.ui.toasted(px, py)
          and (not dialog or area.transform:IsChildOf(dialog)) then
          fingers[id] = area
          if area.on.began then resume(coroutine.create(area.on.began), x, y, id) end
          break
        end
      end
    elseif fingers[id] and il2cpp.alive(fingers[id].transform) then
      local area = fingers[id]
      local x, y = inside(area.transform, px, py)
      local over = phase == 3 or phase == 4 -- Ended, Canceled
      if over then fingers[id] = nil end
      local fn = over and area.on.ended or phase == 1 and area.on.moved -- Moved
      if fn then resume(coroutine.create(fn), x, y, id) end
    end
  end
end)
local SLIDE = 0.35 -- seconds a panel or page takes to come and go
local SPIN = 360 -- degrees a spinner turns in a second
local SCROLLBAR = 4 -- an upright list's scroll bar, wide
local COVER = 2048 / 1080 -- how wide the game's illustrations are for their height
local SLOPE = CS.SettingItemsManager.InverseSlope
local turned = { 0, 0, 0 } -- the spinners' angles this frame

local function drawDialog(d)
  if d.draw then d.draw() end
end

local function slidePanel(p)
  if p.shown == 1 and not p.closing then return false end -- in place
  local f = phigrospp.ui.slide(p.start)
  local shown = p.closing and 1 - f or f
  if shown ~= p.shown or p.closing then
    p.shown = shown
    p.group.alpha, p.group.blocksRaycasts = shown, not p.closing
    p.transform.anchoredPosition = { 160 * (1 - shown), 0 }
  end
  if not p.closing or f < 1 then return false end
  UE.Object.Destroy(p.transform.gameObject)
  if p.closed then p.closed() end
  return true
end

-- the rows slide sideways as they scroll, along the slant, like the game's lists. they're centred on the middle of the
-- list: rows above it lean right and below it left
local function scrollList(l)
  -- what's written only changes with the view's size and the content's height and scroll
  local view, y = l.transform.rect, l.content.anchoredPosition.y
  if not l.width then
    -- an upright one stays where it is, with a bar on its right while what it holds is taller than it
    local high, tall = view.m_Height, l.content.sizeDelta.y
    if high == l.high and tall == l.tall and y == l.y and view.m_Width == l.wide then return end
    l.high, l.tall, l.y, l.wide = high, tall, y, view.m_Width
    l.bar.enabled = tall > high + 1
    if tall <= high + 1 then return end
    local length = high * high / tall
    local scrolled = math.max(0, math.min(1, y / (tall - high)))
    l.bar.transform.sizeDelta = { SCROLLBAR, length }
    l.bar.transform.anchoredPosition = { view.m_Width - SCROLLBAR, (high - length) * (1 - scrolled) }
    return
  end
  local x = (view.m_Width - l.width) / 2 + (view.m_Height / 2 + y) * SLOPE
  if x ~= l.x then
    l.x = x
    l.rows.anchoredPosition = { x, -16 }
  end
end

local function turnSpinner(s) s.transform.localEulerAngles = turned end

-- the keyboard closed: what it put in the box is told, unless it was closed with back
local function readField(f)
  local typing = f.field.isFocused
  if f.typing and not typing and not f.field.wasCanceled then resume(coroutine.create(f.done), f.field.text) end
  f.typing = typing
end

local function playVideo(v)
  if not v.player.isPrepared then return false end
  v.view.color = { 1, 1, 1, 1 }
  phigrospp.ui.fit(v.view, v.player.texture)
  v.player:Play()
  return true
end

on("update", function()
  live(dialogs, drawDialog)
  local at -- the next one, Phigros++'s before those of mods
  for i, o in ipairs(asked) do
    if not phigrospp.ui.occupied(o.sandboxed) and (not at or asked[at].sandboxed and not o.sandboxed) then at = i end
  end
  if at and MENUS[scene()] and not CS.Loading.IsActive then
    local options = table.remove(asked, at)
    resume(coroutine.create(function()
      local yes, input = phigrospp.ui.confirm(options)
      if options.done then options.done(yes, input) end
    end))
  end
  live(panels, slidePanel)
  live(lists, scrollList)
  if spinners[1] then
    turned[3] = -now() * SPIN % 360
    live(spinners, turnSpinner)
  end
  live(videos, playVideo)
  live(fields, readField)
  -- a song has no back: a finger playing near the edge makes the gesture
  if (dialogs[1] or screens[1]) and scene() ~= "Level" and not phigrospp.samuelle.held and UE.Input.GetKeyDown(27) then -- Escape
    live(screens, keep)
    local top = dialogs[#dialogs] or screens[#screens]
    if top then
      phigrospp.ui.sound("back")
      resume(coroutine.create(top.leave))
    end
  end
end)

-- SEPlayer's, as the game's own buttons, its song list and a note hit play them
local SOUNDS = { tap = 0, back = 1, tick = 4, hit = 7 }

-- the Phigros++ screens (replay player and picker): canvases over everything, pieces placed in screen pixels from the
-- bottom left, and icons (icons.lua)
-- EZ, HD, IN and AT are what a level's plate is drawn in, perfect, good and bad their windows and what hit them
phigrospp.ui = {
  colours = { white = { 1, 1, 1, 1 }, dim = { 1, 1, 1, 0.5 }, faint = { 1, 1, 1, 0.08 }, dark = { 0.02, 0.13, 0.17, 1 },
    gold = { 1, 0.82, 0.3, 1 }, green = { 0.6, 0.92, 0.55, 1 }, red = { 1, 0.5, 0.5, 1 }, EZ = { 0.29, 0.66, 0.29, 1 },
    HD = { 0.23, 0.47, 0.75, 1 }, IN = { 0.77, 0.23, 0.2, 1 }, AT = { 0.38, 0.38, 0.44, 1 },
    SP = { 0.45, 0.45, 0.45, 1 }, perfect = { 1, 0.925, 0.627, 1 }, good = { 0.635, 0.933, 1, 1 },
    bad = { 0.886, 0.412, 0.427, 1 } },
  -- "#rrggbb" or "#rrggbbaa" as a colour
  colour = function(hex)
    local colour = { 0, 0, 0, 1 }
    for i = 2, #hex, 2 do colour[i // 2] = tonumber(hex:sub(i, i + 1), 16) / 255 end
    return colour
  end,
  -- how far a move begun at start and lasting seconds (a panel's when left out) went, from 0 to 1, slow at both ends
  slide = function(start, seconds)
    local f = math.min(1, (now() - start) / (seconds or SLIDE))
    return f * f * (3 - 2 * f)
  end,
  overlay = function(name, order)
    local go = UE.GameObject(name)
    local canvas = go:AddComponent(UE.Canvas)
    canvas.renderMode, canvas.sortingOrder = 0, order -- ScreenSpaceOverlay
    return go
  end,
  -- a canvas over everything in any scene, 1080 units high like the game's menus, whose buttons take taps: its
  -- transform and its width. it gets its size on its first frame, so pieces go from its bottom left corner
  screen = function(name, order)
    local go = phigrospp.ui.overlay(name, order)
    local scaler = go:AddComponent(UE.UI.CanvasScaler)
    scaler.uiScaleMode, scaler.referenceResolution, scaler.matchWidthOrHeight = 1, { 1920, 1080 }, 1 -- ScaleWithScreenSize
    go:AddComponent(UE.UI.GraphicRaycaster)
    events()
    return go.transform, 1080 * UE.Screen.width / UE.Screen.height
  end,
  -- a component on a new object under parent, from its bottom left corner
  place = function(parent, name, kind, pos, size, pivot)
    local component = UE.GameObject(name):AddComponent(kind)
    local t = component.transform
    t:SetParent(parent, false)
    t.anchorMin, t.anchorMax, t.pivot = { 0, 0 }, { 0, 0 }, pivot or { 0, 0.5 }
    t.anchoredPosition, t.sizeDelta = pos, size
    component.raycastTarget = false
    return component
  end,
  -- an empty object at its parent's bottom left, to hold others
  group = function(parent, name)
    local t = UE.GameObject(name):AddComponent(UE.RectTransform)
    t:SetParent(parent, false)
    t.anchorMin, t.anchorMax, t.sizeDelta = { 0, 0 }, { 0, 0 }, { 0, 0 }
    return t
  end,
  -- a song keeps its own sounds only
  sound = function(name)
    if scene() ~= "Level" then CS.SEPlayer.Play:Invoke(SOUNDS[name]) end
  end,
  -- android's back runs leave as long as transform lives and nothing opened over it
  onBack = function(transform, leave)
    live(screens, keep)
    screens[#screens + 1] = { transform = transform, leave = leave }
  end,
  -- makes a graphic a button running fn
  tappable = function(shape, fn, sound)
    shape.raycastTarget = true
    phigrospp.click(shape.gameObject:AddComponent(UE.UI.Button), fn, sound)
  end,
  rect = function(parent, name, pos, size, colour, pivot)
    local image = phigrospp.ui.place(parent, name, UE.UI.Image, pos, size, pivot)
    image.color = colour
    return image
  end,
  -- a loading circle turning around its middle, at pos, until it's destroyed
  spinner = function(parent, name, pos, size, colour)
    local image = phigrospp.ui.rect(parent, name, pos, { size, size }, colour or { 1, 1, 1, 1 }, { 0.5, 0.5 })
    image.sprite = phigrospp.ui.icon("loader-circle")
    spinners[#spinners + 1] = { transform = image.transform }
    return image
  end,
  -- the font of the score, in a song
  scoreFont = function() return UE.Object.FindObjectOfType(CS.ScoreControl).score.font end,
  -- the font of the menus, in any of them
  menuFont = function()
    return phigrospp.find(popup().transform, "ContentCanvas/Box/SubTitle"):GetComponent(UE.UI.Text).font
  end,
  -- alignment is a TextAnchor, text overflows its box
  text = function(parent, name, font, pos, size, fontSize, alignment, pivot)
    local text = phigrospp.ui.place(parent, name, UE.UI.Text, pos, size, pivot)
    text.font, text.fontSize, text.alignment = font, math.floor(fontSize), alignment
    text.horizontalOverflow, text.verticalOverflow, text.color = 1, 1, { 1, 1, 1, 1 } -- Overflow
    return text
  end,
  -- a text box, the game opens its keyboard when it's tapped: its options are in api.lua. returns its InputField, whose
  -- text is what's in it
  field = function(parent, name, font, pos, size, options)
    local area = phigrospp.ui.rect(parent, name, pos, size, { 1, 1, 1, 0.1 })
    area.raycastTarget = true
    area.gameObject:AddComponent(UE.UI.RectMask2D)
    local tall = options.wrap or options.lines
    local function line(child, tint)
      local text = phigrospp.ui.text(area.transform, child, font, { 24, size[2] / 2 },
        { size[1] - 48, size[2] - (tall and 40 or 0) }, options.size or 28, tall and 0 or 3) -- UpperLeft, MiddleLeft
      text.horizontalOverflow, text.verticalOverflow, text.supportRichText, text.color = 0, 0, false, tint -- Wrap, Truncate
      return text
    end
    local field = area.gameObject:AddComponent(UE.UI.InputField)
    field.textComponent, field.placeholder = line("Text", { 1, 1, 1, 1 }), line("Placeholder", { 1, 1, 1, 0.4 })
    field.lineType = options.lines and 2 or options.wrap and 1 or 0 -- MultiLineNewline, MultiLineSubmit, SingleLine
    field.characterLimit = options.limit or 0
    field.placeholder.text, field.text = options.hint, options.value or ""
    if options.done then fields[#fields + 1] = { transform = area.transform, field = field, done = options.done } end
    return field
  end,
  -- a copy of a button of the game beside it, moved by offset ({ x, y }), running fn instead of what the original does
  clone = function(original, offset, fn, sound)
    local t = original.transform
    local clone = UE.Object.Instantiate(t.gameObject, t.parent, false)
    clone.name = "phigrospp-" .. t.name
    clone.transform.anchoredPosition = { t.anchoredPosition.x + offset[1], t.anchoredPosition.y + offset[2] }
    local button = clone:GetComponent(UE.UI.Button)
    button.onClick = UE.UI.Button.ButtonClickedEvent()
    phigrospp.click(button, fn, sound)
    return clone
  end,
  danger = { 0.9, 0.27, 0.33, 1 }, -- the red of buttons that delete
  -- a bar slanted like the game's, its bottom further left, placed from its top left corner
  bar = function(parent, name, pos, size, colour)
    local shape = phigrospp.ui.place(parent, name, CS.Lean.Gui.LeanPolygon, pos, size, { 0, 1 })
    local lean = -size[2] * CS.SettingItemsManager.InverseSlope
    for _, point in ipairs({ { 0, 0, 0, 1 }, { 0, 0, 1, 1 }, { lean, 0, 1, 0 }, { lean, 0, 0, 0 } }) do
      shape.Points:Add(point) -- offset x, y from the anchor x, y in the shape
    end
    shape.Blur, shape.color = 0.5, colour
    shape:SetVerticesDirty()
    return shape
  end,
  -- a song's illustration (the game's small one) cut to fill a bar slanted and placed like kit.bar's, the level's own
  -- when it has one. sharp shows the game's full one, for a big bar
  cover = function(parent, name, pos, size, id, level, sharp)
    local s = song(id) -- nil for a song no list has yet, whose loader reads its cover all the same
    local own = s and level and s.charts[level]
    level = own and own.cover and level or s and s.cover or ""
    local shape = phigrospp.ui.bar(parent, name, pos, size, phigrospp.ui.colours.dark)
    shape.gameObject:AddComponent(UE.UI.Mask)
    local lean = size[2] * CS.SettingItemsManager.InverseSlope
    local wide = math.max(size[1] + lean, size[2] * COVER)
    local art = phigrospp.ui.place(shape.transform, name .. "-art", UE.UI.Image, { (size[1] - lean) / 2, size[2] / 2 },
      { wide, wide / COVER }, { 0.5, 0.5 })
    local ids = CS.IdBuilder
    local loader = art.gameObject:AddComponent(CS.AddressableImageLoader)
    loader.disappearBeforeLoaded = true -- it would be white until then
    loader.Code = sharp and ids.BuildCoverImageId(id, level) or ids.BuildLowResImageId(id, level)
    art.color = { 1, 1, 1, 0 }
    local loaded
    phigrospp.ui.everyFrame({ transform = art.transform, frame = function()
      if not loader.ImageLoaded then return end
      loaded = loaded or now()
      local f = math.min(1, (now() - loaded) / 0.25)
      art.color = { 1, 1, 1, f }
      return f == 1
    end })
    return shape
  end,
  -- a screen over a canvas, sliding in over a shade that catches the taps: { transform =, close = }. closed() runs
  -- once it slid out and is gone. shade is how dark it is, for a screen whose texts go over what's under
  panel = function(canvas, name, closed, shade)
    local root = UE.GameObject(name):AddComponent(UE.RectTransform)
    root:SetParent(canvas, false)
    root.anchorMin, root.anchorMax, root.sizeDelta = { 0, 0 }, { 1, 1 }, { 0, 0 }
    local p = { transform = root, group = root.gameObject:AddComponent(UE.CanvasGroup), start = now(), closed = closed }
    local dark = phigrospp.ui.rect(root, name .. "-shade", { 0, 0 }, { 0, 0 }, { 0, 0, 0, shade or 0.85 }, { 0, 0 })
    dark.transform.anchorMax, dark.raycastTarget = { 1, 1 }, true
    function p.close()
      if not p.closing then p.closing, p.start = true, now() end
    end
    panels[#panels + 1] = p
    return p
  end,
  -- a list scrolling like the game's: { transform = its view, content =, rows = }. rows `width` wide go in rows from
  -- its top (a bar at { -y * slope, -y }), and content.sizeDelta's y is the height they take. without a width it's
  -- upright: what's put in rows scrolls straight up and down, with a thin bar on its right
  list = function(parent, name, pos, size, width)
    local view = phigrospp.ui.rect(parent, name, pos, size, { 0, 0, 0, 0 }, { 0, 0 })
    view.raycastTarget = true -- drags between rows scroll too
    view.gameObject:AddComponent(UE.UI.RectMask2D)
    local function stretched(child, under)
      local t = UE.GameObject(child):AddComponent(UE.RectTransform)
      t:SetParent(under, false)
      t.anchorMin, t.anchorMax, t.pivot, t.sizeDelta = { 0, 1 }, { 1, 1 }, { 0, 1 }, { 0, 0 }
      return t
    end
    local l = { transform = view.transform, width = width }
    l.content = stretched("Content", l.transform)
    l.rows = stretched("Rows", l.content)
    if not width then
      l.bar = phigrospp.ui.rect(view.transform, name .. "-bar", { 0, 0 }, { SCROLLBAR, 0 }, { 1, 1, 1, 0.3 }, { 0, 0 })
      l.bar.enabled = false
    end
    local scroll = view.gameObject:AddComponent(UE.UI.ScrollRect)
    scroll.viewport, scroll.content, scroll.horizontal = l.transform, l.content, false
    lists[#lists + 1] = l
    return l
  end,
  -- shows a texture in a RawImage, which shrinks to the texture's shape inside the box it had
  fit = function(view, texture)
    local box = view.transform.sizeDelta
    local scale = math.min(box.x / texture.width, box.y / texture.height)
    view.texture, view.transform.sizeDelta = texture, { texture.width * scale, texture.height * scale }
  end,
  -- a video of a url or a file, looping without sound in a RawImage that shows poster (a Texture, if any) until it
  -- plays. it keeps its shape inside size
  video = function(parent, name, pos, size, url, poster, pivot)
    local view = phigrospp.ui.place(parent, name, UE.UI.RawImage, pos, size, pivot)
    view.color = { 1, 1, 1, poster and 1 or 0.08 }
    if poster then phigrospp.ui.fit(view, poster) end
    local player = view.gameObject:AddComponent(UE.Video.VideoPlayer)
    -- APIOnly: the frames are only drawn to player.texture
    player.playOnAwake, player.renderMode, player.isLooping, player.url = false, 4, true, url
    player:Prepare()
    videos[#videos + 1] = { transform = view.transform, view = view, player = player }
    return view
  end,
  -- a dialog made from the game's own confirmation popup (the cloud save one): { title =, message =, yes =,
  -- danger = true for a red yes, no = false for yes alone (yes = false for no alone), grid = { cells =, columns = }
  -- texts in aligned columns under the message (one column centered), a cell being false for none or a tile to tap
  -- { icon = a Sprite, label =, colour =, tap = what a tap runs, on = whether it's lit and note = the text under
  -- its label, both functions asked every frame } in rows grid.height high, grid.about = a function asked every frame
  -- for the card under the grid { icon =, colour =, label =, note =, text = } (no = false only, it's where no would
  -- be), body = a function(root, font, width) drawing pieces between the message and the grid, up from root's bottom
  -- left, and returning how high they are,
  -- input = a text box's placeholder, its text returned after the choice (value = its text to start from),
  -- progress = a function returning how much is done (0 to 1) and the message, a bar redrawn every frame }. called
  -- from a coroutine (a button's function is one), it waits for the loading screen and a dialog with a progress to go
  -- and returns whether yes was picked. called from anywhere else, it waits for a menu without another dialog, then
  -- runs options.done(yes, input) if given. options.close(yes, ...) is then this dialog's own, for what ends by itself
  confirm = function(options)
    local samuelle = phigrospp.samuelle
    local _, main = coroutine.running()
    if main then
      asked[#asked + 1] = options
      return
    end
    local go
    local dialog = { progress = options.progress, sandboxed = options.sandboxed }
    -- answers for the player, once. it's gone at the end of the frame only, its buttons can be tapped until then
    function dialog.close(...)
      if dialog.answer then return end
      dialog.answer = table.pack(...)
      if go then UE.Object.Destroy(go) end
      for i, d in ipairs(dialogs) do
        if d == dialog then table.remove(dialogs, i) end
      end
      local top = dialogs[#dialogs]
      phigrospp.ui.dialog = top and top.transform.gameObject
      if top then phigrospp.ui.dialog:SetActive(true) end
      if dialog.back then dialog.back() end
    end
    options.close = dialog.close
    -- a mod's with a progress may never end: it only keeps those of mods waiting
    local function busy(top) return top and top.progress and (options.sandboxed or not top.sandboxed) end
    while CS.Loading.IsActive or samuelle.held or busy(dialogs[#dialogs]) do
      phigrospp.wait(function(back) after(0, back) end)
    end
    if dialog.answer then return table.unpack(dialog.answer, 1, dialog.answer.n) end
    if options.safe then return samuelle.ask(options, phigrospp.find(popup().transform, "ContentCanvas/Box")) end
    go = UE.Object.Instantiate(popup().gameObject)
    UE.Object.Destroy(go:GetComponent(CS.ConfirmationPopup))
    dialog.transform = go.transform
    local canvas = phigrospp.find(go.transform, "ContentCanvas")
    local c = canvas:GetComponent(UE.Canvas)
    c.renderMode, c.sortingOrder = 0, 32767 -- over everything, pages included
    local shade = phigrospp.ui.rect(canvas, "phigrospp-dialog-shade", { 0, 0 }, { 0, 0 }, { 0, 0, 0, 0.75 }, { 0, 0 })
    shade.transform.anchorMax, shade.raycastTarget = { 1, 1 }, true -- and catches the taps meant for what's under
    shade.transform:SetAsFirstSibling()
    local panel = phigrospp.find(canvas, "Box")
    for _, name in ipairs({ "Contents", "ContentCover", "Warning" }) do
      UE.Object.Destroy(phigrospp.find(panel, name).gameObject)
    end
    local back = panel:GetComponent(CS.Lean.Gui.LeanPolygon)
    local colour = back.color
    back.color = { colour.r, colour.g, colour.b, 0.95 } -- the game blurs what's under it, a page can't be
    phigrospp.find(panel, "Title"):GetComponent(UE.UI.Text).text = options.title
    -- the message wraps, the grid's cells go under it in aligned columns, and the panel grows to fit all of them (430
    -- high with a line)
    local LINE, ROW, GAP, INPUT, BAR = 44, 64, 24, 3 * 44 + 40, 12
    local AROUND = 430 - LINE -- the panel's height without what's between its title and its buttons
    local subtitle = phigrospp.find(panel, "SubTitle")
    local message = subtitle:GetComponent(UE.UI.Text)
    message.text, message.horizontalOverflow = options.message, 0 -- Wrap
    -- without a message its line is only kept for the one a progress bar writes
    local height = (options.message or options.progress) and math.max(LINE, message.preferredHeight) or 0
    local body, under
    if options.body then
      message.alignment = 0 -- UpperLeft
      body = phigrospp.ui.group(subtitle, "phigrospp-dialog-body")
      -- a mod's body that failed gives no height, its dialog can still be closed
      height = height + GAP + (options.body(body, message.font, subtitle.rect.m_Width - 150) or 0)
      under = height
    end
    if options.grid then
      local cells, columns, high = options.grid.cells, options.grid.columns, options.grid.height or ROW
      local rows, width = math.ceil(#cells / columns), subtitle.rect.m_Width / columns
      local first = height + GAP + high / 2 -- how far down the first row's middle is
      height = height + GAP + rows * high
      -- the panel's bottom is as far left of its top however high it is, and what's in it goes left with its edges
      local slope = back.Points:get_Item(0).x / (AROUND + height)
      local paints = {}
      -- the message keeps the top of the subtitle, the cells fill the space added under it
      message.alignment = 0 -- UpperLeft
      for i, cell in ipairs(cells) do
        local row = (i - 1) // columns
        local pos = { (i - 1) % columns * width, (rows - 1 - row) * high }
        if type(cell) == "table" then
          pos[1] = pos[1] - (first + row * high) * slope
          paints[#paints + 1] = tile(subtitle, message.font, cell, pos, { width - GAP / 2, high - GAP / 2 })
        elseif cell then
          -- one column has nothing to line up with, so it's centered
          local text = phigrospp.ui.text(subtitle, "phigrospp-dialog-cell", message.font, pos, { width, high }, 44,
            columns == 1 and 4 or 3, { 0, 0 }) -- MiddleCenter, MiddleLeft
          text.text, text.fontStyle = cell, 1 -- Bold
        end
      end
      if options.grid.about then
        assert(options.no == false, "ui.confirm: a grid's about shows where no would be, set no = false")
        paints[#paints + 1] = about(subtitle, message.font, options.grid.about, height, slope)
      end
      if #paints > 0 then
        dialog.draw = function()
          for _, paint in ipairs(paints) do paint() end
        end
      end
    end
    local field
    if options.input then
      message.alignment = 0 -- UpperLeft
      -- three lines of text, a longer one scrolls inside the box. it ends with the yes button's label, before the
      -- panel's slanted edge
      field = phigrospp.ui.field(subtitle, "phigrospp-dialog-input", message.font, { 0, INPUT / 2 },
        { subtitle.rect.m_Width - 150, INPUT }, { hint = options.input, value = options.value, size = message.fontSize,
          wrap = true, lines = options.lines })
      height = height + GAP + INPUT
    end
    if options.progress then
      message.alignment = 0 -- UpperLeft
      local width = subtitle.rect.m_Width - 150
      phigrospp.ui.rect(subtitle, "phigrospp-dialog-track", { 0, 0 }, { width, BAR }, { 1, 1, 1, 0.15 }, { 0, 0 })
      local fill = phigrospp.ui.rect(subtitle, "phigrospp-dialog-fill", { 0, 0 }, { 0, BAR }, { 1, 1, 1, 1 }, { 0, 0 })
      dialog.draw = function()
        local done, text = options.progress()
        fill.transform.sizeDelta = { width * math.max(0, math.min(1, tonumber(done) or 0)), BAR }
        message.text = tostring(text or "")
      end
      height = height + GAP + BAR
    end
    if body then body.anchoredPosition = { 0, height - under } end
    subtitle.sizeDelta = { subtitle.sizeDelta.x, height }
    panel.sizeDelta = { panel.sizeDelta.x, AROUND + height }
    local function answered(answer) dialog.close(answer, field and field.text) end
    -- back is no, or yes when it's the only way out
    function dialog.leave() answered(options.no == false) end
    local function choice(name, label, answer)
      local t = phigrospp.find(panel, "Operations/" .. name)
      local text = phigrospp.find(t, "Text"):GetComponent(UE.UI.Text)
      text.text, text.color = label, { 1, 1, 1, 1 } -- the popup greys its yes until its own checks pass
      local button = t:GetComponent(UE.UI.Button)
      button.onClick, button.interactable = UE.UI.Button.ButtonClickedEvent(), true -- the popup can start it disabled
      phigrospp.click(button, function() answered(answer) end, answer and "tap" or "back")
      return t
    end
    local yes = choice("OkButton", options.yes or "", true)
    if options.yes == false then yes.gameObject:SetActive(false) end
    if options.danger then phigrospp.find(yes, "Text"):GetComponent(UE.UI.Text).color = phigrospp.ui.danger end
    local no = choice("CancelButton", options.no or "Cancel", false)
    if options.no == false then no.gameObject:SetActive(false) end
    events()
    go:SetActive(true)
    -- the game draws the first of two popups on top: the ones open wait hidden until this one closes
    live(dialogs, function(d) d.transform.gameObject:SetActive(false) end)
    dialogs[#dialogs + 1] = dialog
    phigrospp.ui.dialog = go -- what reads touches itself leaves them alone while it's open
    phigrospp.wait(function(resumed) dialog.back = resumed end)
    return table.unpack(dialog.answer, 1, dialog.answer.n)
  end,
  -- a confirm no mod reads, covers nor answers: for a secret, or what only the player may choose. of the options it has
  -- title, message, yes, no, danger, input, done and a grid of texts
  safeDialog = function(options)
    options.safe = true
    return phigrospp.ui.confirm(options)
  end,
  -- whether a dialog is open that another waits for: a mod's may never end, so only those of mods do
  occupied = function(sandboxed)
    local top = dialogs[#dialogs]
    return top ~= nil and (sandboxed or not top.sandboxed)
  end,
  -- closes the dialog shown, its confirm returning what's given
  close = function(...)
    local top = dialogs[#dialogs]
    if top then top.close(...) end
  end,
  -- a mod's close: only of its own dialog, the last, so none answers another's for the player
  closeOwn = function(mod, ...)
    for i = #dialogs, 1, -1 do
      if dialogs[i].sandboxed == mod then return dialogs[i].close(...) end
    end
  end,
  -- fingers on a shape of an overlay canvas: on.began(x, y, finger) as one lands on it, then on.moved and on.ended
  -- with it, x and y in the shape's units from its bottom left. a finger goes to the shape made last under it
  touch = function(shape, on)
    areas[#areas + 1] = { transform = shape.transform, on = on }
  end,
  -- the system keyboard holding value, from a coroutine: what was typed, a number when value is one, nil when the
  -- player backs out (or types no number)
  ask = function(hint, value)
    local _, main = coroutine.running()
    assert(not main, "phigrospp.ui.ask waits for the player: call it from a button's function or a coroutine")
    local number = type(value) == "number"
    local text = number and ("%.14g"):format(value) or value or ""
    local keyboard = UE.TouchScreenKeyboard.Open(text, number and 2 or 0, not number, false, false, false, hint, 0)
    -- 2 is NumbersAndPunctuation, the last 0 no length limit
    text = phigrospp.wait(function(back) asking = { back = back, keyboard = keyboard } end)
    if number then return tonumber(text) end
    return text
  end,
}

-- the lines of ui.hud on each side, { label = its Text, shown = } in the order they were asked for, and their canvas.
-- they go when the song is left
local LINES = { left = {}, right = {} }
local over, paused

-- the lines showing go down from under the pause button on the left, from under what mods/hud.lua draws on the right
local function stack(side, u)
  local x, y = side == "left" and 36 * u or UE.Screen.width - 40 * u, 920 * u
  for _, line in ipairs(LINES[side]) do
    if line.shown then
      line.label.transform.anchoredPosition = { x, y }
      y = y - 38 * u
    end
  end
end

-- a line of text over the song on a side ("left" or "right"): say(text, colour) shows it, say() clears it
function phigrospp.ui.hud(side)
  local ui, line = phigrospp.ui, {}
  table.insert(LINES[side], line)
  return function(text, colour)
    if not playing() then return end
    local u, shown = UE.Screen.height / 1080, text ~= nil
    if not over then
      over = ui.overlay("phigrospp-hud", 32000)
      over:SetActive(not paused)
    end
    line.label = line.label or ui.text(over.transform, "phigrospp-hud-line", ui.scoreFont(), { 0, 0 }, { 0, 0 }, 28 * u,
      side == "left" and 3 or 5) -- MiddleLeft, MiddleRight
    line.label.text, line.label.color = text or "", colour or ui.colours.white
    if line.shown == shown then return end
    line.shown = shown
    stack(side, u)
  end
end

-- the pause menu blurs the game's own texts, these would stay sharp over it
on("pause", function()
  paused = true
  if over then over:SetActive(false) end
end)
on("resume", function()
  paused = false
  if over then over:SetActive(true) end
end)

on("leave", function()
  over, paused = nil, false
  for _, lines in pairs(LINES) do
    for _, line in ipairs(lines) do line.label, line.shown = nil, nil end
  end
end)
