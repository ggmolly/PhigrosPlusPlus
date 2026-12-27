-- Phigros++'s own screens over the menus and the result screen (the rooms, the friends). phigrospp.ui.view(name) is
-- one: a canvas made again in each of them with its font, showing one panel at a time whose parts are drawn again
-- only when what they show changed. pieces are placed in the canvas's units from its bottom left corner: 1080 high
-- and view.width wide

local UE = CS.UnityEngine
local kit = phigrospp.ui
local C = kit.colours
local WHITE, DIM, FAINT, DARK = C.white, C.dim, C.faint, C.dark

-- the song list reads the touches itself: it's off under a view's panel or a dialog (a page turns it off for
-- itself), and back on once none shows
local views, covered = {}
on("update", function()
  local showing = il2cpp.alive(kit.dialog)
  for _, view in ipairs(views) do showing = showing or view.shown() ~= nil end
  if not (showing or covered) then return end
  -- the song list dies with its scene, maybe while covered
  if not il2cpp.alive(covered) then
    covered = showing and scene() == "SongSelector" and UE.Object.FindObjectOfType(CS.SongSelector) or nil
  end
  if covered and not kit.paging() then covered.enabled = not showing end
  if not showing then covered = nil end
end)

-- a reload destroys the panel, the song list comes back at once
on("unload", function()
  if il2cpp.alive(covered) then covered.enabled = true end
end)

-- the header of a section of slanted rows, filling area (as wide as them and kit.HEADER high): its icon on a plate, its
-- name and a line up to the note or the end of the rows
kit.HEADER = 130
local PLATE, PLATE_GAP = { 84, 56 }, 24
local LINE = 100 - PLATE[2] / 2 -- the height of its middle: the room above the plate parts the sections

function kit.header(area, font, label, icon, note)
  local slope = CS.SettingItemsManager.InverseSlope
  local left = (LINE - kit.HEADER) * slope -- where the slant of the rows is at the line
  local x, right = left, left
  if icon then
    local lean = PLATE[2] * slope
    local plate = kit.bar(area, "phigrospp-header-plate", { left + lean / 2, LINE + PLATE[2] / 2 }, PLATE, WHITE)
    kit.rect(plate.transform, "icon", { (PLATE[1] - lean) / 2, PLATE[2] / 2 }, { 36, 36 }, { 0, 0, 0, 1 },
      { 0.5, 0.5 }).sprite = kit.icon(icon)
    x = x + PLATE[1] + PLATE_GAP
  end
  local name = kit.text(area, "phigrospp-header", font, { x, LINE }, { 0, 0 }, 44, 3) -- MiddleLeft
  name.text = label
  x = x + name.preferredWidth + PLATE_GAP
  if note then
    local text = kit.text(area, "phigrospp-header-note", font, { 0, 0 }, { 0, 0 }, 28, 5, { 1, 0.5 }) -- MiddleRight
    text.text, text.color = note, DIM
    local t = text.transform
    t.anchorMin, t.anchorMax, t.anchoredPosition = { 1, 0 }, { 1, 0 }, { right, LINE }
    right = right - text.preferredWidth - PLATE_GAP
  end
  local line = kit.rect(area, "phigrospp-header-line", { 0, 0 }, { 0, 0 }, { 1, 1, 1, 0.25 }).transform
  line.anchorMin, line.anchorMax, line.anchoredPosition, line.sizeDelta = { 0, 0 }, { 1, 0 }, { x, LINE }, { right - x, 3 }
end

-- a checkbox ending at pos, its box before its label, both `size` high: fn runs when either is tapped. returns what
-- ticks it or not, and how wide it is
function kit.checkbox(parent, name, font, pos, size, label, checked, fn)
  local text = kit.text(parent, name, font, pos, { 0, 0 }, size, 5, { 1, 0.5 }) -- MiddleRight
  text.text = label
  local wide = text.preferredWidth
  local box = kit.rect(parent, name .. "-box", { pos[1] - wide - size / 2, pos[2] }, { size * 1.2, size * 1.2 }, WHITE,
    { 1, 0.5 })
  local function tick(on) box.sprite = kit.icon(on and "square-check" or "square") end
  tick(checked)
  local area = kit.rect(parent, name .. "-area", { pos[1] + size * 0.8, pos[2] }, { wide + size * 3.4, size * 2.8 },
    { 0, 0, 0, 0 }, { 1, 0.5 })
  kit.tappable(area, fn)
  return tick, wide + size * 1.7
end

-- a popup of tiles to pick one of, each { icon = one of kit.icon's, label =, colour =, value = }: called like confirm,
-- it returns the value of the tile tapped, nothing when the player backs out. outside of a coroutine, done(value)
-- gets it
function kit.choose(title, choices, done)
  local cells = {}
  for i, choice in ipairs(choices) do
    cells[i] = { icon = kit.icon(choice.icon), label = choice.label, colour = choice.colour,
      tap = function() kit.close(choice.value) end, on = function() return false end, note = function() return "" end }
  end
  return kit.confirm({ title = title, yes = false, grid = { columns = #cells, height = 190, cells = cells },
    done = done and function(value) done(value or nil) end }) or nil
end

local GAP = 24 -- between a carousel's cards
local PACE = 12 -- how fast its cards settle, more is faster
local TAP = 12 -- units a finger may move and still tap
local FLICK = 0.15 -- seconds a lifted finger's speed carries the cards on for
local SHADE = 0.55 -- how dark a closed card is
local SLOPE = CS.SettingItemsManager.InverseSlope
local carousels = {} -- the one on each area, moved every frame

-- slanted cards side by side like the chapters', the one in the middle open and the others narrow: they follow a
-- finger, settle on one, and a tap opens a card or, on the open one, runs options.tap(i). options.card(root, i) fills
-- a card, `width` by the carousel's height, once it comes into sight. options.select(i) runs as another one opens
function kit.carousel(parent, name, pos, size, options)
  local count, high = options.count, size[2]
  local wide, narrow = options.width or high * 1.3, options.narrow or high * 0.25
  local step, extra = narrow + GAP, wide - narrow
  local area = kit.rect(parent, name, pos, size, { 0, 0, 0, 0 })
  local cards, picked, drawn = {}, nil, nil
  local at = options.at or 1 -- the card in the middle, between two while they move
  local target, drag, last = at, nil, now()

  -- the middle and the width of a card. the two around the middle share what an open one has more than a narrow one
  local function span(i)
    local d = i - at
    return size[1] / 2 + d * step + extra * math.max(-1, math.min(1, d)) / 2, narrow + extra * math.max(0, 1 - math.abs(d))
  end

  local function make(i)
    local shape = kit.bar(area.transform, name .. "-card", { 0, high }, { wide, high }, DARK)
    shape.gameObject:AddComponent(UE.UI.Mask)
    local root = kit.group(shape.transform, name .. "-content")
    options.card(root, i)
    local shade = kit.rect(root, name .. "-shade", { -high * SLOPE, high / 2 }, { wide + high * SLOPE, high }, { 0, 0, 0, 0 })
    return { shape = shape.transform, root = root, shade = shade, on = true }
  end

  local function draw()
    for i = 1, count do
      local x, width = span(i)
      -- two cards more than what shows, a hidden one lets go of its cover and has to load it again
      local on = math.abs(x - size[1] / 2) < (size[1] + width + high * SLOPE) / 2 + 2 * step
      local card = cards[i]
      if on and not card then
        card = make(i)
        cards[i] = card
      end
      if card and card.on ~= on then
        card.on = on
        card.shape.gameObject:SetActive(on)
      end
      if on then
        card.shape.anchoredPosition, card.shape.sizeDelta = { x - width / 2 + high * SLOPE / 2, high }, { width, high }
        card.root.anchoredPosition = { (width - wide) / 2, 0 }
        card.shade.color = { 0, 0, 0, SHADE * (wide - width) / extra }
      end
    end
  end

  local carousel = { transform = area.transform }
  function carousel.go(i) target = math.max(1, math.min(count, i)) end
  function carousel.at() return picked end

  function carousel.frame()
    local time = now()
    if not drag and at ~= target then
      at = target + (at - target) * math.exp(-PACE * (time - last))
      if math.abs(at - target) < 0.001 then at = target end
    end
    last = time
    if at == drawn then return end
    drawn = at
    draw()
    local nearest = math.max(1, math.min(count, math.floor(at + 0.5)))
    if nearest == picked then return end
    picked = nearest
    if options.select then options.select(picked) end
  end

  kit.touch(area, {
    began = function(x, _, finger)
      drag = drag or { finger = finger, from = x, at = at, x = x, time = now(), speed = 0 }
    end,
    moved = function(x, _, finger)
      if not drag or drag.finger ~= finger then return end
      drag.moved = drag.moved or math.abs(x - drag.from) > TAP
      if not drag.moved then return end
      local time = now()
      drag.speed = (x - drag.x) / math.max(time - drag.time, 0.001)
      drag.x, drag.time = x, time
      at = math.max(0.7, math.min(count + 0.3, drag.at - (x - drag.from) / (step + extra / 2)))
    end,
    ended = function(x, y, finger)
      if not drag or drag.finger ~= finger then return end
      local lifted = drag
      drag = nil
      if lifted.moved then
        -- a finger that stopped before lifting carries nothing on
        local flick = now() - lifted.time < 0.1 and -lifted.speed * FLICK / (step + extra / 2) or 0
        return carousel.go(math.floor(at + math.max(-1, math.min(1, flick)) + 0.5))
      end
      x = x + (high / 2 - y) * SLOPE -- where the slant through the finger crosses the cards' middle
      for i = 1, count do
        local middle, width = span(i)
        if math.abs(x - middle) < width / 2 then
          if i ~= picked then return carousel.go(i) end
          return options.tap and options.tap(i)
        end
      end
    end,
  })
  carousels[#carousels + 1] = carousel
  carousel.frame()
  return carousel
end

on("update", function()
  for i = #carousels, 1, -1 do
    if il2cpp.alive(carousels[i].transform) then carousels[i].frame() else table.remove(carousels, i) end
  end
end)

function kit.view(name)
  local V = { height = 1080, left = 60, top = 1080 - 66 } -- where the columns start, and the middle of the top bar
  local canvas, font, panel, parts

  -- a text from the middle of its left side. given a width (box), what goes past it is cut and ends with "..."
  function V.text(parent, pos, size, value, colour, alignment, pivot, box)
    local t = kit.text(parent, name .. "-text", font, pos, { box or 0, box and size * 1.5 or 0 }, size, alignment or 3, pivot)
    t.text, t.color, t.supportRichText = value, colour or WHITE, false
    if box then
      t.horizontalOverflow, t.verticalOverflow = 0, 0 -- Wrap, Truncate
      -- preferredWidth is the text's width on one line, whatever the box
      while t.preferredWidth > box and #value > 0 do
        value = value:sub(1, utf8.offset(value, -1) - 1)
        t.text = value:gsub("%s+$", "") .. "..."
      end
    end
    return t
  end

  function V.icon(parent, pos, size, icon, colour)
    local image = kit.rect(parent, name .. "-icon", pos, { size, size }, colour or WHITE)
    image.sprite = kit.icon(icon)
    return image
  end

  V.tappable = kit.tappable

  -- a slanted bar from its top left corner with a text in its middle, which is left of its box's: its bottom leans
  function V.plate(parent, pos, size, colour, fontSize, label, ink)
    local shape = kit.bar(parent, name .. "-plate", pos, size, colour)
    V.text(shape.transform, { (size[1] - size[2] * CS.SettingItemsManager.InverseSlope) / 2, size[2] / 2 }, fontSize,
      label, ink, 4, { 0.5, 0.5 }) -- MiddleCenter
    return shape
  end

  -- a button, lit in a colour when given one. without fn it's only a label
  function V.action(parent, pos, size, label, fn, lit)
    local shape = V.plate(parent, pos, { size, 76 }, lit or FAINT, 32, label, lit and DARK or fn and WHITE or DIM)
    if fn then V.tappable(shape, fn) end
    return shape
  end

  function V.checkbox(parent, pos, label, checked, fn)
    return kit.checkbox(parent, name .. "-checkbox", font, pos, 36, label, checked, fn)
  end

  -- the back arrow of the top bar, in a square easier to tap than itself. it covers the menu's own top left button,
  -- which shows through the panel
  function V.back(root, fn)
    V.tappable(kit.rect(root, name .. "-back", { 20, V.top }, { 130, 110 }, { 0, 0, 0, 0 }), fn)
    V.icon(root, { 37, V.top }, 56, "arrow-left")
  end

  -- the top bar's titles, after the back arrow: the screen's own in white, the others dim, and pick(title) runs when
  -- one of those is tapped. for screens that go together, like tabs
  function V.titles(root, titles, own, pick)
    local x = 220
    for _, title in ipairs(titles) do
      local wide = V.text(root, { x, V.top }, 56, title, title == own and WHITE or DIM).preferredWidth
      if title ~= own then
        V.tappable(kit.rect(root, name .. "-title", { x - 24, V.top }, { wide + 48, 110 }, { 0, 0, 0, 0 }),
          function() pick(title) end)
      end
      x = x + wide + 56
    end
  end

  -- a part of the panel shown, drawn again only when what it shows (its key) changed: draw(root) fills it
  function V.part(part, key, draw)
    local p = parts[part]
    if p and p.key == key then return end
    if p then UE.Object.Destroy(p.root.gameObject) end
    local root = kit.group(panel.transform, ("%s-%s"):format(name, part))
    parts[part] = { key = key, root = root }
    draw(root)
  end

  -- the canvas, made again in each scene, with the font of a text of that scene
  function V.stage()
    if not il2cpp.alive(canvas) then
      canvas, V.width = kit.screen(name, 32000)
      local chapters, songs = UE.Object.FindObjectOfType(CS.ChapterSelector), UE.Object.FindObjectOfType(CS.SongSelector)
      font = chapters and chapters.nowLevel.font or songs and songs.songName.font
        or UE.Object.FindObjectOfType(CS.LevelOverControl).songsName.font
    end
    return canvas
  end

  -- the panel shown slides out
  function V.hide()
    if panel and il2cpp.alive(panel.transform) then panel.close() end
    panel = nil
  end

  -- the panel of a screen (any name), made when it isn't the one shown: another one's slides out
  function V.show(screen)
    if panel and (panel.screen ~= screen or not il2cpp.alive(panel.transform)) then V.hide() end
    if panel then return end
    panel = kit.panel(V.stage(), name, nil, 0.93)
    panel.screen, parts = screen, {}
  end

  -- the screen whose panel shows, nil for none
  function V.shown() return panel and il2cpp.alive(panel.transform) and panel.screen or nil end

  views[#views + 1] = V
  return V
end
