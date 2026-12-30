-- pages over the song list, made of copies of its own parts so they look and move like the game. phigrospp.ui.page()
-- slides the song list out to the left and an empty page in from the right, page:close() slides back

local UE = CS.UnityEngine
local Input, Screen = UE.Input, UE.Screen
local kit, find = phigrospp.ui, phigrospp.find
local STAY = { PlayerBar = true, Money = true } -- the player's bar and data stay over both pages
-- the song list's parts by name: where they are under its content canvas, or its buttons canvas
local PARTS = {
  topbar = "TopBar", shadows = "Shadows", background = "Background", info = "SongCoverPanel", up = "upSideMask",
  down = "downSideMask", selected = "StartInfos/SelectedSong", cover = "StartInfos/SongsCover",
}
local BUTTONS = { back = "Back", play = "Play" }
-- what the record panel shows of an unlocked song
local UNLOCKED = { RecordInfo = true, SelectedLevel = true, UnlockInfo = false, ShopInfo = false }
-- the list: rows step down and left along the song list's slant, the selected one is a bigger row between the halves
local STEP, SLANT = 100, 26.8
local UP, DOWN = { -796.5, 128.9 }, { -809.0, 84.9 } -- where the selected row's copies sit, hidden by the masks
local TICK = 4 -- the sound (SEPlayer's) the song list plays for each row reaching the middle
local SIDE_GAP = 12 -- as wide as the stripe between the chapter screen's tabs
-- kit.switch's: from a switch's text to the next one's, how far its background goes past its text, from a line to
-- the next
local SWITCH_STEP, SWITCH_PAD, SWITCH_LINE = 92, 40, 50 + SIDE_GAP
local SLOPE = CS.SettingItemsManager.InverseSlope

-- the song screens: the song list, and chapter 8's own, whose Mirror and Play sit where the song list's do
local SCREENS = {
  SongSelector = function()
    local s = UE.Object.FindObjectOfType(CS.SongSelector)
    return { play = s.startButton, mirror = s.mirrorTextSize.transform, locked = function() return s.locked.activeSelf end }
  end,
  Chapter8SelectMusic = function()
    local c = UE.Object.FindObjectOfType(CS.Chapter8SelectMusicControl)
    return { play = c.playButton, mirror = c.mirrorTextDisplay.transform.parent,
      locked = function() return c.lockedSongEffect.activeSelf end }
  end,
}

local selector, screen, told, page
local switches, wanted = {}, {} -- the ones kit.switch made on this song screen, and asked for
local laid -- the room the switches were laid out in
local ends -- Mirror's and Play's transforms, which room() reads every frame
local faded = {} -- kit.sideButton's copies of a Play fading in and out (chapter 8's, with its song), and that Play
local sides = {} -- kit.sideButton's copies by the play button they're beside, in the order of their slots

on("scene", function(name)
  selector = name == "SongSelector" and UE.Object.FindObjectOfType(CS.SongSelector) or nil
  screen = SCREENS[name] and SCREENS[name]()
  told, page, switches, wanted, laid, ends, faded, sides = false, nil, {}, {}, nil, nil, {}, {}
end)

-- the chart picked on a song screen: its id and level, nothing elsewhere, while the song list is empty or while
-- chapter 8's shows no song. the screen is looked for itself, as hooks of its Start come before the scene is told
local songs, eight, songItems, lookedAt -- the song list or chapter 8's screen, and its items, found once a frame
local pickedSong, pickedLevel, pickedId, pickedName -- the last answer and the indices it was for

function phigrospp.selected()
  if lookedAt ~= phigrospp.frame then
    lookedAt, pickedSong = phigrospp.frame, nil
    songs = il2cpp.alive(songs) and songs or UE.Object.FindObjectOfType(CS.SongSelector)
    eight = not songs and (il2cpp.alive(eight) and eight or UE.Object.FindObjectOfType(CS.Chapter8SelectMusicControl))
      or nil
    songItems = songs and songs.SongItems or eight and eight.selectedSong >= 0 and eight.songs or nil
    if songItems and songItems._size == 0 then songItems = nil end
  end
  if not songItems then return end
  local song, level
  if songs then song, level = songs.nowSong, songs.nowLevel else song, level = eight.selectedSong, eight.nowLevel end
  if song ~= pickedSong or level ~= pickedLevel then
    local info = songItems._items[song].songInfo
    pickedSong, pickedLevel, pickedId, pickedName = song, level, info.songsId, info.levels[level]
  end
  return pickedId, pickedName
end

-- the switch hanging on another (or on the game's Mirror one), if any: its copy placed after it
local function hanging(switch)
  for i = 0, switch.childCount - 1 do
    local child = switch:GetChild(i)
    if child:Find("Button") then return child end
  end
end

-- a switch like the song list's Mirror one, after it and those already there, moving and hiding with them. its
-- label is a text or a function giving it, it's lit while lit() says so, and tap runs when it's tapped
function kit.switch(label, lit, tap)
  if not screen then error("ui.switch: only a song screen has switches, ask for them in on(\"songs\")", 2) end
  local text = type(label) == "function" and label or function() return label end
  wanted[#wanted + 1] = { label = text, lit = lit, tap = tap, frame = UE.Time.frameCount }
end

local function makeSwitch(w)
  local mirror = screen.mirror
  local switch = UE.Object.Instantiate(mirror.gameObject, mirror.parent, false).transform
  -- the copy came with the switches hanging on Mirror, and goes after the last of them. they go at once: Destroy
  -- waits for the end of the frame, and the next switch made this frame would hang on one of them
  local extra, last = hanging(switch), mirror
  if extra then UE.Object.DestroyImmediate(extra.gameObject) end
  while hanging(last) do last = hanging(last) end
  switch.name = "phigrospp-switch"
  switch:SetParent(last, false)
  switch.anchorMin, switch.anchorMax, switch.pivot = { 1, 0.5 }, { 1, 0.5 }, { 0, 0.5 }
  local back = find(switch, "Button")
  local button = back:GetComponent(UE.UI.Button)
  button.onClick = UE.UI.Button.ButtonClickedEvent()
  phigrospp.click(button, w.tap)
  switches[#switches + 1] = { switch = switch, back = back:GetComponent(CS.Lean.Gui.LeanPolygon),
    sizer = switch:GetComponent(UE.UI.Text), text = find(switch, "Text"):GetComponent(UE.UI.Text), label = w.label,
    lit = w.lit }
end

-- where a text may end on Mirror's line, from Mirror's left: before the top corner of the button kit.sideButton puts
-- left of Play, whose left edge leans like the song list
local function room()
  ends = ends or { screen.mirror, screen.play.transform }
  local mirror, play = ends[1], ends[2]
  -- unity sets hasChanged when a transform or a parent moves, scales or turns, and only this clears it: the room laid
  -- out in stays until then
  if laid and not (mirror.hasChanged or play.hasChanged) then return laid end
  mirror.hasChanged, play.hasChanged = false, false
  local r = play.rect
  local corner = play:TransformPoint({ r.m_XMin - r.m_Width - SIDE_GAP + r.m_Height * SLOPE, 0, 0 })
  return mirror:InverseTransformPoint(corner).x - SIDE_GAP - SWITCH_PAD
end

-- each switch after the one before it, or at the start of a line under Mirror when it would pass the room. lines
-- step left along the song list's slant, as does the room
local function layout(limit)
  local right, line = screen.mirror.sizeDelta.x, 0 -- where the last text ends, and its line
  for _, s in ipairs(switches) do
    local left, width = right + SWITCH_STEP, s.sizer.preferredWidth
    if left + width > limit - SWITCH_LINE * line * SLOPE then
      line = line + 1
      s.switch.anchoredPosition = { -SWITCH_LINE * line * SLOPE - right, -SWITCH_LINE }
      left = -SWITCH_LINE * line * SLOPE
    else
      s.switch.anchoredPosition = { SWITCH_STEP, 0 }
    end
    right = left + width
  end
end

on("update", function()
  -- told once every handler of the scene ran, which would undo what a mod sets up on the song screen
  if screen and not told then
    told = true
    phigrospp.emit("songs", screen)
  end
  for i = #faded, 1, -1 do
    local f = faded[i]
    if il2cpp.alive(f.copy) then
      f.copy.alpha, f.copy.blocksRaycasts = f.play.alpha, f.play.blocksRaycasts
    else
      table.remove(faded, i)
    end
  end
  -- a switch is made the frame after it's asked for: what a reload destroys is still there until then, and a copy
  -- of Mirror would take it along
  local moved = false
  while wanted[1] and wanted[1].frame < UE.Time.frameCount do
    makeSwitch(table.remove(wanted, 1))
    moved = true
  end
  for _, s in ipairs(switches) do
    local label, lit = s.label(), s.lit()
    if label ~= s.shown then
      s.sizer.text, s.text.text, s.shown, moved = label, label, label, true -- the sizer sizes the switch to its text
    end
    -- coloured like Mirror is on and off
    lit = lit and true or false
    if lit ~= s.on then
      s.back.color, s.text.color = lit and { 1, 1, 1, 0.75 } or { 0, 0, 0, 0.5 }, lit and { 0, 0, 0, 1 } or { 1, 1, 1, 0.7 }
      s.on = lit
    end
  end
  -- the song list slides in: what was laid out before it's in place is laid out again
  local limit = switches[1] and room()
  if moved or limit ~= laid then
    layout(limit)
    laid = limit
  end
end)

-- a button like Random in the song list's bar, left of it behind a stripe like theirs: the bar has room for one
local BAR = "phigrospp-bar-button"

function kit.barButton(icon, label, fn)
  local random = find(selector.topBar, "Random")
  local made = UE.Object.Instantiate(random.gameObject, selector.topBar, false).transform
  made.name, made.anchoredPosition = BAR, { random.anchoredPosition.x - random.rect.m_Width, 0 }
  UE.Object.Instantiate(find(selector.topBar, "Image").gameObject, made, false).transform.anchoredPosition = { 0, 0 }
  local text, image = find(made, "Text"), find(made, "Icon")
  UE.Object.Destroy(text:GetComponent(UE.UI.MultiLanguageFromTextBase)) -- it would translate the text back
  text:GetComponent(UE.UI.Text).text = label
  image.sizeDelta, image:GetComponent(UE.UI.Image).sprite = { 34, 34 }, kit.icon(icon)
  local button = made:GetComponent(UE.UI.Button)
  button.onClick = UE.UI.Button.ButtonClickedEvent()
  phigrospp.click(button, fn)
end

-- a canvas set up like the song list's one, and a container that slides in it
local function mirror(original)
  local go = UE.GameObject("phigrospp-page")
  local canvas, from = go:AddComponent(UE.Canvas), original:GetComponent(UE.Canvas)
  canvas.renderMode, canvas.worldCamera, canvas.planeDistance = from.renderMode, from.worldCamera, from.planeDistance
  canvas.sortingLayerID, canvas.sortingOrder = from.sortingLayerID, from.sortingOrder
  local scaler, fromScaler = go:AddComponent(UE.UI.CanvasScaler), original:GetComponent(UE.UI.CanvasScaler)
  scaler.uiScaleMode, scaler.referenceResolution = fromScaler.uiScaleMode, fromScaler.referenceResolution
  scaler.screenMatchMode, scaler.matchWidthOrHeight = fromScaler.screenMatchMode, fromScaler.matchWidthOrHeight
  go:AddComponent(UE.UI.GraphicRaycaster)
  -- a new canvas gets its size and scale on its first update, the copies are made before
  local t = go.transform
  t.position, t.rotation, t.localScale, t.sizeDelta = original.position, original.rotation, original.localScale,
    original.sizeDelta
  local container = UE.GameObject("phigrospp-page-content"):AddComponent(UE.RectTransform)
  container:SetParent(t, false)
  container.sizeDelta = original.sizeDelta
  return { go = go, root = original, container = container, width = original.sizeDelta.x, keys = {} }
end

-- what slides: the song list canvases' children but the ones staying, and the page's containers
local function sliding(p)
  local list = {}
  for _, canvas in ipairs({ p.content, p.buttons }) do
    for i = 0, canvas.root.childCount - 1 do
      local child = canvas.root:GetChild(i)
      if not STAY[child.name] then list[#list + 1] = { t = child, x = child.anchoredPosition.x, width = canvas.width } end
    end
  end
  return list
end

local function slide(p, f)
  for _, r in ipairs(p.moving) do r.t.anchoredPosition = { r.x - r.width * f, r.t.anchoredPosition.y } end
  for _, canvas in ipairs({ p.content, p.buttons }) do
    canvas.container.anchoredPosition = { canvas.width * (1 - f), 0 }
  end
end

-- a copy of a game object where it is on the song list, wherever the page's container is, its buttons cleared so they
-- don't do what the song list's do
-- where a part is in the song list's drawing order: its sibling indices from the canvas down
local function order(original, root)
  local key, t = {}, original
  while t ~= root do
    table.insert(key, 1, t:GetSiblingIndex())
    t = t.parent
  end
  return key
end

local function before(a, b)
  for i = 1, math.min(#a, #b) do
    if a[i] ~= b[i] then return a[i] < b[i] end
  end
  return #a < #b
end

-- a copy shows the grade its RatingDisplayController showed, but not its private rating, the grade SetRating hides
-- before showing another: it's found again from the grade shown
local function graded(clone)
  local controllers = clone:GetComponentsInChildren(il2cpp.typeof(CS.RatingDisplayController), false)
  for i = 0, #controllers - 1 do
    local c = controllers[i]
    for j = 0, #c.ratingObjects - 1 do
      if c.ratingObjects[j].activeSelf then c.rating = j end
    end
  end
  return clone
end

local function copy(original, canvas)
  local clone = graded(UE.Object.Instantiate(original.gameObject, canvas.container, false))
  local scale, root = original.lossyScale, canvas.root.lossyScale
  clone.transform.localPosition = canvas.root:InverseTransformPoint(original.position)
  clone.transform.localScale = { scale.x / root.x, scale.y / root.y, scale.z / root.z }
  -- drawn, and touched, in the song list's order: a part made later can't cover one that was on top of it
  local key = order(original, canvas.root)
  canvas.keys[#canvas.keys + 1] = { t = clone.transform, key = key }
  table.sort(canvas.keys, function(a, b) return before(a.key, b.key) end)
  for i, entry in ipairs(canvas.keys) do entry.t:SetSiblingIndex(i - 1) end
  local buttons = clone:GetComponentsInChildren(il2cpp.typeof(UE.UI.Button), true)
  for i = 0, #buttons - 1 do buttons[i].onClick = UE.UI.Button.ButtonClickedEvent() end
  return clone
end

-- a copy of a play button left of it, showing a sprite instead of the triangle. the copies line up in the order of
-- their slots, closing up those no button took (chapter 8 has no replays). the play button's right edge is the
-- screen's, a copy's leans like its left one. it shows and hides as the play button fades
function kit.sideButton(play, slot, sprite, fn)
  local clone = kit.clone(play, { 0, 0 }, fn)
  local line = sides[play] or {}
  sides[play] = line
  for i = #line, 1, -1 do
    if not il2cpp.alive(line[i].t) then table.remove(line, i) end
  end
  line[#line + 1] = { slot = slot, t = clone.transform }
  table.sort(line, function(a, b) return a.slot < b.slot end)
  local t = play.transform
  for i, side in ipairs(line) do
    side.t.anchoredPosition = { t.anchoredPosition.x - (t.sizeDelta.x + SIDE_GAP) * i, t.anchoredPosition.y }
  end
  clone:GetComponent(UE.UI.Button).interactable = true -- chapter 8's Play is off on a locked song
  local group = play:GetComponent(UE.CanvasGroup)
  if group then faded[#faded + 1] = { play = group, copy = clone:GetComponent(UE.CanvasGroup) } end
  local shape = clone:GetComponent(CS.Lean.Gui.LeanPolygon)
  shape.Points:set_Item(1, { shape.Points:get_Item(0).x, 0, 1, 1 }) -- the top right corner moves like the top left one
  shape:SetVerticesDirty()
  local triangle = find(clone.transform, "LeanPolygon")
  local at, colour = triangle.anchoredPosition, triangle:GetComponent(CS.Lean.Gui.LeanPolygon).color
  -- the copy keeps none of the play button's children: its triangle, the modifiers shown over it
  for i = 0, clone.transform.childCount - 1 do UE.Object.Destroy(clone.transform:GetChild(i).gameObject) end
  local icon = UE.GameObject("phigrospp-icon"):AddComponent(UE.UI.Image)
  icon.transform:SetParent(clone.transform, false)
  icon.transform.anchoredPosition, icon.transform.sizeDelta = at, { 84, 84 }
  icon.sprite, icon.raycastTarget, icon.color = sprite, false, colour
  return clone
end

local Page = { __metatable = false } -- a mod gets pages, their functions aren't its to replace
Page.__index = Page

-- a copy of a part of the song list (see PARTS and BUTTONS) where it is on the song list, as the game made it: without
-- what Phigros++ put in it (kit.barButton's button, the modifiers over Play), and as for an unlocked song when the
-- selected one is locked
function Page:part(name)
  local part = BUTTONS[name] and copy(find(self.buttons.root, BUTTONS[name]), self.buttons)
    or copy(find(self.content.root, PARTS[name]), self.content)
  for i = 0, part.transform.childCount - 1 do
    local child = part.transform:GetChild(i)
    if child.name:find("^phigrospp%-") then UE.Object.Destroy(child.gameObject) end
  end
  if name == "play" then part:GetComponent(UE.UI.Button).interactable = true end
  if name == "info" then
    for child, shown in pairs(UNLOCKED) do find(part.transform, child).gameObject:SetActive(shown) end
    graded(part) -- only grades what is shown, which the record wasn't on a locked song
  end
  return part
end

-- the back button closing the page, the play button running fn
function Page:back() phigrospp.click(self:part("back"):GetComponent(UE.UI.Button), function() self:close() end) end

function Page:play(fn)
  local play = self:part("play")
  phigrospp.click(play:GetComponent(UE.UI.Button), fn)
  return play
end

function Page:close()
  if self.closing then return end
  self.closing, self.start = true, now()
  selector.enabled = true
end

-- gone at once, the song list back as it was: for a song started from the page, the game's transition plays from there
function Page:remove()
  slide(self, 0)
  UE.Object.Destroy(self.content.go)
  UE.Object.Destroy(self.buttons.go)
  selector.enabled = true
  page = nil
end

local function placeRows(p)
  local l = p.listed
  for _, r in ipairs(l.rows) do
    local k = r.i - 1 - l.value
    r.item.transform.position = p.content.container:TransformPoint({ r.at[1] - SLANT * k, r.at[2] - STEP * k, 0 })
  end
  local shown = math.max(1, math.min(l.count, math.floor(l.value + 0.5) + 1))
  if shown ~= l.shown then
    if l.shown then CS.SEPlayer.Play:Invoke(TICK) end
    l.shown = shown
    l.options.selected(l.selected, shown)
    l.options.select(shown)
  end
end

local function fillRows(l)
  for _, r in ipairs(l.rows) do l.options.row(r.item, r.i) end
end

-- the song list's list: { count =, row = function(row, i), selected = function(selected, i), select = function(i) }.
-- row sets a SongListItem's songName, difficulty, rating and locked, selected the middle row's songName, artist, level,
-- levelText (its box) and locked, both unlocked unless set. select runs when the middle row changes. called again, it
-- shows a new order or count
function Page:list(options)
  local l = self.listed
  if not l then
    l = { halves = {}, rows = {}, value = 0, target = 0 }
    for _, half in ipairs({ { "up", UP }, { "down", DOWN } }) do
      local mask = self:part(half[1]).transform
      for i = mask.childCount - 1, 0, -1 do UE.Object.Destroy(mask:GetChild(i).gameObject) end
      l.halves[#l.halves + 1] = { mask = mask, at = half[2] }
    end
    local selected = self:part("selected").transform
    local function text(path) return find(selected, path):GetComponent(UE.UI.Text) end
    l.selected = { songName = text("SongName"), artist = text("Artist"), level = text("Level/Difficulty"),
      levelText = text("Level/LevelText"), locked = find(selected, "Level/Locked").gameObject }
    l.selected.locked:SetActive(false)
    self.listed = l
  end
  l.options, l.shown = options, nil
  if options.count ~= l.count then
    for _, r in ipairs(l.rows) do UE.Object.Destroy(r.item.gameObject) end
    l.rows, l.count = {}, options.count
    local original = find(self.content.root, PARTS.up):GetComponentInChildren(il2cpp.typeof(CS.SongListItem), true)
    for _, half in ipairs(l.halves) do
      for i = 1, l.count do
        local row = graded(UE.Object.Instantiate(original.gameObject, half.mask, false)):GetComponent(CS.SongListItem)
        row.locked:SetActive(false)
        l.rows[#l.rows + 1] = { item = row, i = i, at = half.at }
      end
    end
  end
  fillRows(l)
  l.target = math.max(0, math.min(l.target, l.count - 1))
  l.value = l.target
  placeRows(self)
  return l
end

-- a drag on the left half scrolls the list, a tap picks a row, both settle on a row. at rest nothing moves
local function touchList(p, dt)
  local l = p.listed
  if il2cpp.alive(kit.dialog) then
    l.finger = nil
    return
  end
  local scale = Screen.height / p.content.root.sizeDelta.y -- screen pixels per canvas unit
  local resting = not l.finger and l.value == l.target
  for i = 0, Input.touchCount - 1 do
    local touch = Input.GetTouch(i)
    local x, y, phase = touch.m_Position.x, touch.m_Position.y, touch.m_Phase
    if phase == 0 and x < Screen.width * 0.45 and not l.finger and not kit.toasted(x, y) then -- Began
      l.finger, l.y0, l.value0, l.moved, resting = touch.m_FingerId, y, l.value, false, false
    elseif touch.m_FingerId == l.finger then
      local dy = (y - l.y0) / scale
      l.moved = l.moved or math.abs(dy) > 10
      if l.moved then l.value = math.max(-0.4, math.min(l.count - 0.6, l.value0 + dy / STEP)) end
      if phase == 3 or phase == 4 then -- Ended, Canceled
        l.finger = nil
        local row = l.moved and l.value or l.value + (Screen.height / 2 + 107 * scale - y) / scale / STEP
        l.target = math.max(0, math.min(l.count - 1, math.floor(row + 0.5)))
      end
    end
  end
  if resting then return end
  if not l.finger then
    l.value = l.value + (l.target - l.value) * (1 - 0.75 ^ (dt * 60)) -- a quarter of the way per 60 Hz frame
    if math.abs(l.target - l.value) < 0.001 then l.value = l.target end
  end
  placeRows(p)
end

function kit.page()
  assert(not page, "a page is open already")
  local content, buttons = mirror(selector.topBar.parent), mirror(selector.startButton.transform.parent)
  page = setmetatable({ content = content, buttons = buttons, start = now(), last = now() }, Page)
  page.moving = sliding(page)
  copy(find(buttons.root, "Translucent Image"), buttons) -- the blurred backdrop, under the page's buttons
  selector.enabled = false -- its update moves the list and reads touches
  slide(page, 0)
  return page
end

function kit.paging() return page ~= nil end

on("update", function()
  if not page then return end
  local t = now()
  local dt = t - page.last
  page.last = t
  local f = kit.slide(page.start)
  if page.closing or not page.open then
    slide(page, page.closing and 1 - f or f)
    page.open = f == 1
  end
  if page.closing and f == 1 then return page:remove() end
  if page.listed and not page.closing then touchList(page, dt) end
end)

-- a reload destroys the page, the song list comes back at once
on("unload", function()
  if not page then return end
  slide(page, 0)
  selector.enabled = true
end)
