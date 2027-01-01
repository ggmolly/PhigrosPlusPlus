-- Phigros++'s own screens over the menus and the result screen (the rooms, the friends). phigrospp.ui.view(name) is
-- one: a canvas made again in each of them with its font, showing one panel at a time whose parts are drawn again
-- only when what they show changed. pieces are placed in the canvas's units from its bottom left corner: 1080 high
-- and view.width wide

local UE = CS.UnityEngine
local kit = phigrospp.ui
local C = kit.colours
local WHITE, DIM, FAINT, DARK = C.white, C.dim, C.faint, C.dark
local SLOPE = CS.SettingItemsManager.InverseSlope

-- where a slanted bar of a size goes for its middle to be at x, y
local function around(x, y, size) return { x + (size[2] * SLOPE - size[1]) / 2, y + size[2] / 2 } end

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

-- a section's header, y down a slanted list as wide as given
function kit.heading(parent, y, width, font, label, icon, note)
  local area = kit.rect(parent, "phigrospp-heading", { -y * CS.SettingItemsManager.InverseSlope, -y }, { width, kit.HEADER },
    { 0, 0, 0, 0 }, { 0, 1 })
  kit.header(area.transform, font, label, icon, note)
  return area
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

local THUMB, TRACK, EDGE, REACH = { 44, 44 }, 32, { 7, 44 }, 80 -- EDGE: a track's ends, REACH: how high it takes fingers
local INSET = EDGE[1] + 10 + THUMB[1] / 2 -- from a track's end to a thumb's middle
local BUTTON, VALUE, OVER = { 62, 46 }, 120, 90 -- the - and + of a value, the room between them, and their middle over the track

-- a track with a thumb per value, so two of them are a range (api.lua has the options). pos is its bottom left corner
function kit.slider(parent, name, font, pos, width, options)
  local min, max, step, colour = options.min, options.max, options.step or 1, options.colour or WHITE
  local values, thumbs, labels = table.move(options.values, 1, #options.values, 1, {}), {}, {}
  local root = kit.group(parent, name)
  root.anchoredPosition = pos
  local middle, long = REACH / 2, width - 2 * INSET
  kit.bar(root, name .. "-track", around(width / 2, middle, { width, TRACK }), { width, TRACK }, { 1, 1, 1, 0.1 })
  local fill = kit.bar(root, name .. "-fill", { 0, 0 }, { 0, TRACK }, { colour[1], colour[2], colour[3], 0.3 })
  for _, x in ipairs({ EDGE[1] / 2, width - EDGE[1] / 2 }) do
    kit.bar(root, name .. "-edge", around(x, middle, EDGE), EDGE, WHITE)
  end

  local function draw()
    local x = {}
    for i, value in ipairs(values) do
      x[i] = INSET + (value - min) / (max - min) * long
      local thumb, label = thumbs[i].transform, labels[i]
      thumb.anchoredPosition = around(x[i], middle, THUMB)
      if label then label.text = options.text(value) end
    end
    local from = #x > 1 and x[1] or 0 -- one value fills from the start, several between them
    local size = { x[#x] - from, TRACK }
    fill.transform.anchoredPosition, fill.transform.sizeDelta = around((from + x[#x]) / 2, middle, size), size
  end

  local function move(i, value)
    value = math.max(values[i - 1] or min, math.min(values[i + 1] or max, value))
    if value == values[i] then return end
    values[i] = value
    draw()
    options.change(table.unpack(values))
  end

  local wide = 2 * BUTTON[1] + VALUE
  for i = 1, #values do
    thumbs[i] = kit.bar(root, name .. "-thumb", { 0, 0 }, THUMB, colour)
    if options.text then
      local left = #values > 1 and (i - 1) * (width - wide) / (#values - 1) or (width - wide) / 2
      local y = middle + OVER
      labels[i] = kit.text(root, name .. "-value", font, { left + wide / 2, y }, { 0, 0 }, 40, 4, { 0.5, 0.5 })
      for sign, x in pairs({ [-1] = left + BUTTON[1] / 2, [1] = left + 1.5 * BUTTON[1] + VALUE }) do
        local plate = kit.bar(root, name .. "-step", around(x, y, BUTTON), BUTTON, WHITE)
        kit.rect(plate.transform, name .. "-icon", { (BUTTON[1] - BUTTON[2] * SLOPE) / 2, BUTTON[2] / 2 }, { 28, 28 }, DARK,
          { 0.5, 0.5 }).sprite = kit.icon(sign < 0 and "minus" or "plus")
        kit.tappable(plate, function() move(i, values[i] + sign * step) end)
      end
    end
  end
  draw()

  local list = root:GetComponentInParent(CS.UnityEngine.UI.ScrollRect, true) -- stays still under a drag, when it's in one
  local finger, held -- the finger dragging, and the thumb it holds
  local function drag(x, _, id)
    if id ~= finger then return end
    local value = min + math.floor((x - INSET) / long * (max - min) / step + 0.5) * step
    if not held then
      local nearest = math.huge
      for i, at in ipairs(values) do
        local away = math.abs(value - at)
        if away < nearest or away == nearest and value > at then nearest, held = away, i end
      end
      -- thumbs on each other: the way the finger goes will say which one it holds
      if value == values[held] and value == values[held + 1] then held = nil end
    end
    if held then move(held, value) end
  end
  kit.touch(kit.rect(root, name .. "-area", { 0, middle }, { width, REACH }, { 0, 0, 0, 0 }), {
    began = function(x, y, id)
      if finger then return end
      finger, held = id, nil
      if list then list.enabled = false end
      drag(x, y, id)
    end,
    moved = drag,
    ended = function(_, _, id)
      if id ~= finger then return end
      finger = nil
      if list then list.enabled = true end
    end,
  })
  return { height = options.text and middle + OVER + BUTTON[2] / 2 or REACH, set = function(...)
    values = { ... }
    draw()
  end }
end

-- slanted plates side by side filling size, the one picked lit: options.choices are { label =, value = }, and
-- options.change(value) runs as another is tapped. pos is its bottom left corner. returns what picks a value from code
function kit.segments(parent, name, font, pos, size, options)
  local count, colour, high = #options.choices, options.colour or WHITE, size[2]
  local lean, between = high * CS.SettingItemsManager.InverseSlope, 16
  local wide = (size[1] - lean - (count - 1) * between) / count
  local picked, plates = options.value, {}

  local function pick(value)
    picked = value
    for i, choice in ipairs(options.choices) do
      local plate, lit = plates[i], choice.value == value
      plate.shape.color, plate.label.color = lit and colour or FAINT, lit and DARK or WHITE
    end
  end

  for i, choice in ipairs(options.choices) do
    local shape = kit.bar(parent, name, { pos[1] + lean + (i - 1) * (wide + between), pos[2] + high }, { wide, high }, FAINT)
    local label = kit.text(shape.transform, name .. "-label", font, { (wide - lean) / 2, high / 2 }, { 0, 0 },
      options.size or 32, 4, { 0.5, 0.5 }) -- MiddleCenter
    label.text = choice.label
    plates[i] = { shape = shape, label = label }
    kit.tappable(shape, function()
      if choice.value == picked then return end
      pick(choice.value)
      options.change(choice.value)
    end)
  end
  pick(picked)
  return pick
end

local QUARTER, DAY = 15 * 60, 24 * 60 * 60 -- seconds
local WEEK = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
local MONTH, NAMES, CELL, APART = 64, 36, 64, 48 -- a calendar's heights, and the room between its days and hours
local CLEAR, CLOSED = { 0, 0, 0, 0 }, { 1, 1, 1, 0.2 }

-- count labels to tap in rows of columns, from their top left corner, pos. returns what draws them: picked is the one
-- lit, look(i) gives a label, whether it can be picked and its color
local function board(parent, name, font, pos, size, columns, count, pick)
  local lit, lean = kit.bar(parent, name .. "-lit", pos, { size[1], CELL }, WHITE), CELL * CS.SettingItemsManager.InverseSlope
  local labels = {}
  local function place(i) return pos[1] + (i - 1) % columns * size[1], pos[2] - ((i - 1) // columns + 0.5) * size[2] end
  for i = 1, count do
    labels[i] = kit.text(parent, name, font, { place(i) }, size, 32, 4) -- MiddleCenter
    kit.tappable(labels[i], function() pick(i) end)
  end
  return function(picked, look)
    lit.gameObject:SetActive(picked ~= nil)
    if picked then
      local x, y = place(picked)
      lit.transform.anchoredPosition = { x + lean / 2, y + CELL / 2 }
    end
    for i, label in ipairs(labels) do
      local value, open, colour = look(i)
      label.text, label.raycastTarget = value or "", open == true
      label.color = i == picked and DARK or open and (colour or WHITE) or CLOSED
    end
  end
end

-- os.time fails on Android for an hour the clocks skip, which noon never is: counted from there, what they changed by is
-- put back, and a skipped hour is the next one. months and days past the end go on in the next one
local function timeOf(year, month, day, hour, min)
  local wanted = hour * 60 + min
  local time = os.time({ year = year, month = month, day = day }) + (wanted - 720) * 60
  local got = os.date("*t", time)
  return time + ((wanted - got.hour * 60 - got.min + 720) % 1440 - 720) * 60
end

-- a month's days beside the hours of the day picked (api.lua has the options). pos is its bottom left corner. returns
-- how high it is
function kit.moment(parent, name, font, pos, width, options)
  local root = kit.group(parent, name)
  root.anchoredPosition = pos
  local high, wide = MONTH + NAMES + 6 * CELL, (width - APART) / 13 -- 7 days and 6 hours are side by side
  local right, soonest = 7 * wide + APART, math.ceil(os.time() / QUARTER) * QUARTER
  local last = soonest + (options.days or 365) * DAY
  local picked = os.date("*t", math.max(soonest, options.value or 0))
  local shown = picked -- any time of the month shown
  local pick

  local function at(month, day, hour, min) return timeOf(shown.year, month, day, hour, min or 0) end
  local function ofDay(hour, min) return timeOf(picked.year, picked.month, picked.day, hour, min) end

  local function label(x, y, size)
    return kit.text(root, name .. "-label", font, { x, y }, { 0, 0 }, size, 4, { 0.5, 0.5 }) -- MiddleCenter
  end
  local month, chosen = label(3.5 * wide, high - MONTH / 2, 38), label(right + 3 * wide, high - MONTH / 2, 38)
  for i, day in ipairs(WEEK) do
    local said = label((i - 0.5) * wide, high - MONTH - NAMES / 2, 24)
    said.text, said.color = day, DIM
  end

  local before -- how many cells come before the month's first day
  local drawDays = board(root, name .. "-day", font, { 0, 6 * CELL }, { wide, CELL }, 7, 42, function(i)
    pick(at(shown.month, i - before, picked.hour, picked.min))
  end)
  local minutes = { 6 * wide / 4, CELL }
  local drawMinutes = board(root, name .. "-minute", font, { right, CELL }, minutes, 4, 4, function(i)
    pick(ofDay(picked.hour, (i - 1) * 15))
  end)
  local drawHours = board(root, name .. "-hour", font, { right, high - MONTH }, { wide, (high - MONTH - 1.3 * CELL) / 4 },
    6, 24, function(i) pick(ofDay(i - 1, picked.min)) end)

  local turns = {}
  local function drawMonth()
    before = (os.date("*t", at(shown.month, 1, 12)).wday + 5) % 7
    local days, today = os.date("*t", at(shown.month + 1, 0, 12)).day, os.date("%x")
    month.text = os.date("%B %Y", at(shown.month, 1, 12))
    local here = picked.year == shown.year and picked.month == shown.month
    drawDays(here and before + picked.day or nil, function(i)
      local day = i - before
      if day < 1 or day > days then return end
      return tostring(day), at(shown.month, day, 23, 45) >= soonest and at(shown.month, day, 0) <= last,
        os.date("%x", at(shown.month, day, 12)) == today and C.gold
    end)
    turns[-1](at(shown.month, 1, 0) > soonest)
    turns[1](at(shown.month + 1, 1, 0) <= last)
  end
  for way, x in pairs({ [-1] = wide / 2, [1] = 6.5 * wide }) do
    local area = kit.rect(root, name .. "-turn", { x, high - MONTH / 2 }, { 1.5 * wide, MONTH }, CLEAR, { 0.5, 0.5 })
    local icon = kit.rect(root, name .. "-icon", { x, high - MONTH / 2 }, { 40, 40 }, WHITE, { 0.5, 0.5 })
    icon.sprite = kit.icon(way < 0 and "chevron-left" or "chevron-right")
    kit.tappable(area, function()
      shown = os.date("*t", at(shown.month + way, 1, 12))
      drawMonth()
    end)
    turns[way] = function(open) area.raycastTarget, icon.color = open, open and WHITE or CLOSED end
  end

  function pick(time)
    time = math.max(soonest, time)
    picked = os.date("*t", time)
    chosen.text = os.date("%a %b %d, %H:%M", time)
    drawMonth()
    drawHours(picked.hour + 1, function(i) return ("%02d"):format(i - 1), ofDay(i - 1, 45) >= soonest end)
    drawMinutes(picked.min // 15 + 1, function(i)
      return (":%02d"):format((i - 1) * 15), ofDay(picked.hour, (i - 1) * 15) >= soonest
    end)
    options.change(time)
  end
  pick(os.time(picked))
  return high
end

-- a popup of tiles to pick one of, each { icon = one of kit.icon's, label =, colour =, value = }: called like confirm,
-- it returns the value of the tile tapped, nothing when the player backs out. outside of a coroutine, done(value)
-- gets it
function kit.choose(title, choices, done, sandboxed)
  local cells = {}
  local box = { title = title, yes = false, grid = { columns = #choices, height = 190, cells = cells }, sandboxed = sandboxed,
    done = done and function(value) done(value or nil) end }
  for i, choice in ipairs(choices) do
    cells[i] = { icon = kit.icon(choice.icon), label = choice.label, colour = choice.colour or WHITE,
      tap = function() box.close(choice.value) end, on = function() return false end, note = function() return "" end }
  end
  return kit.confirm(box) or nil
end

-- the carousels, rows, chips and documents on screen: { transform =, frame = }, frame() runs every frame until it
-- returns true or fails
local framed = {}
function kit.everyFrame(item) framed[#framed + 1] = item end
on("update", function()
  for i = #framed, 1, -1 do
    local item = framed[i]
    if item.stopped or not il2cpp.alive(item.transform) then
      table.remove(framed, i)
    else
      item.stopped = true -- stays so when frame() raises
      item.stopped = item.frame()
    end
  end
end)

local ART = 2048 / 1080 -- how wide the game's illustrations are for their height
local LIT, FADE = 0.27, 0.5 -- how bright a backdrop is, and the seconds from one to the next

-- the blurred illustration behind the menu
local function behindMenu()
  local ids, menu = CS.IdBuilder, UE.Object.FindObjectOfType(CS.ChapterSelector)
  if menu then return menu.background[menu._nowBackgroundIndex].Code end
  local id = phigrospp.selected()
  return id and ids.BuildBlurImageId(id, song(id).cover or "") or ids.BuildBlurBackgroundImageId(CS.GameInformation.nowChapterCode)
end

-- a song's blurred illustration over all of parent, or a texture, the menu's own without any. returns what fades it to
-- another
function kit.backdrop(parent, name, id)
  local root = kit.group(parent, name)
  root.anchorMin, root.anchorMax = { 0.5, 0.5 }, { 0.5, 0.5 }
  -- a canvas of the game's can be higher than ours, which has no size yet on its first frame
  local wide = math.max(ART, UE.Screen.width / UE.Screen.height) * math.max(1080, parent.rect.m_Height)
  local images, code = {}, nil -- the one showing last, after those it takes the place of

  local function show(of)
    local texture = type(of) ~= "string" and of or nil
    local s = not texture and of and song(of)
    local wanted = texture or of and CS.IdBuilder.BuildBlurImageId(of, s and s.cover or "") or behindMenu()
    if wanted == code then return end
    code = wanted
    local image = kit.place(root, name .. "-image", texture and UE.UI.RawImage or UE.UI.Image, { 0, 0 }, { wide, wide / ART },
      { 0.5, 0.5 })
    image.color = { 1, 1, 1, 0 }
    local loader = { ImageLoaded = true }
    if texture then image.texture = texture
    else
      loader = image.gameObject:AddComponent(CS.AddressableImageLoader)
      loader.Code = code
    end
    images[#images + 1] = { image = image, loader = loader, alpha = 0 }
  end

  show(id)
  kit.everyFrame({ transform = root, frame = function()
    local last = images[#images]
    if last.alpha == LIT and #images == 1 or not last.loader.ImageLoaded then return end
    local step = UE.Time.unscaledDeltaTime * LIT / FADE
    for i = #images, 1, -1 do
      local each = images[i]
      each.alpha = each == last and math.min(LIT, each.alpha + step) or math.max(0, each.alpha - step)
      each.image.color = { 1, 1, 1, each.alpha }
      if each.alpha == 0 then
        UE.Object.Destroy(each.image.gameObject)
        table.remove(images, i)
      end
    end
  end })
  return show
end

-- how far a move went by how much of its time is gone
local EASES = {
  out = function(f) return 1 - (1 - f) ^ 3 end,
  ["in"] = function(f) return f ^ 3 end,
  both = function(f) return f * f * (3 - 2 * f) end,
  back = function(f) return 1 + 2.7 * (f - 1) ^ 3 + 1.7 * (f - 1) ^ 2 end,
  linear = function(f) return f end,
}

-- moves, scales, turns or fades a piece (api.lua has the options), a graphic or a transform with what's in it: from a
-- pose to where it is, or from there to a pose. a scale or an angle is around its middle, whatever its pivot
function kit.animate(piece, options)
  local t, ease = piece.transform, EASES[options.ease or "out"]
  if not ease then error(("no ease is named %s"):format(options.ease), 2) end
  local from, to = options.from or {}, options.to or {}
  local start, seconds = now() + (options.delay or 0), options.seconds or 0.4
  local function has(key) return from[key] or to[key] end
  local moved, turned = has("x") or has("y"), has("scale") or has("angle")
  local group = has("alpha") and (t:GetComponent(UE.CanvasGroup) or t.gameObject:AddComponent(UE.CanvasGroup))
  local rest -- how it is without the move
  local function look()
    local place, rect, pivot = t.anchoredPosition, t.rect, t.pivot
    rest = { x = 0, y = 0, scale = t.localScale.x, angle = t.localEulerAngles.z, alpha = group and group.alpha,
      left = place.x, up = place.y, right = (0.5 - pivot.x) * rect.m_Width, over = (0.5 - pivot.y) * rect.m_Height }
  end
  -- where the middle is from the pivot at a scale and an angle
  local function middle(scale, angle)
    local cos, sin = math.cos(math.rad(angle)) * scale, math.sin(math.rad(angle)) * scale
    return rest.right * cos - rest.over * sin, rest.right * sin + rest.over * cos
  end
  local function pose(f)
    local function value(key)
      local a, b = from[key] or rest[key], to[key] or rest[key]
      return a + (b - a) * f
    end
    if moved or turned then
      local scale, angle = value("scale"), value("angle")
      local x, y = middle(rest.scale, rest.angle)
      local right, over = middle(scale, angle)
      t.anchoredPosition = { rest.left + value("x") + x - right, rest.up + value("y") + y - over }
      if turned then t.localScale, t.localEulerAngles = { scale, scale, 1 }, { 0, 0, angle } end
    end
    if group then group.alpha = math.max(0, math.min(1, value("alpha"))) end
    if options.draw then options.draw(f) end
  end
  -- what it comes from shows at once, what it goes to starts from how it is once the delay is over
  if options.from then
    look()
    pose(0)
  end
  kit.everyFrame({ transform = t, frame = function()
    local f = math.min(1, (now() - start) / seconds)
    if f < 0 then return end
    if not rest then look() end
    pose(f < 1 and ease(f) or 1)
    if f == 1 and options.done then options.done() end
    return f == 1
  end })
end

-- drawn again as the game's own are only loaded in a level, in a group gone with them
function kit.sparks(parent, pos, options)
  options = options or {}
  local count, reach, seconds = options.count or 12, options.reach or 300, options.seconds or 0.5
  local group = kit.group(parent, "phigrospp-sparks")
  group.anchoredPosition = pos
  for i = 1, count do
    local angle, far = (i + math.random()) / count * 2 * math.pi, reach * (0.4 + 0.6 * math.random())
    local spark = kit.rect(group, "phigrospp-spark", { 0, 0 }, { 30, 30 }, options.colour or C.perfect, { 0.5, 0.5 })
    kit.animate(spark, { from = { scale = 0.5 }, to = { x = math.cos(angle) * far, y = math.sin(angle) * far },
      seconds = seconds })
    kit.animate(spark, { to = { alpha = 0 }, seconds = seconds, ease = "in" })
  end
  kit.animate(group, { seconds = seconds, done = function() UE.Object.Destroy(group.gameObject) end })
  return group
end

local GAP = 24 -- between a carousel's cards
local PACE = 12 -- how fast its cards settle, more is faster
local TAP = 12 -- units a finger may move and still tap
local FLICK = 0.15 -- seconds a lifted finger's speed carries the cards on for
local SHADE = 0.55 -- how dark a closed card is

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
    if picked then kit.sound("tick") end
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
          if not options.tap then return end
          kit.sound("tap")
          return options.tap(i)
        end
      end
    end,
  })
  kit.everyFrame(carousel)
  carousel.frame()
  return carousel
end

-- a slanted bar from its top left corner with a text in its middle, which is left of its box's: its bottom leans
local function plate(parent, name, font, pos, size, colour, fontSize, label, ink)
  local shape = kit.bar(parent, name .. "-plate", pos, size, colour)
  local text = kit.text(shape.transform, name .. "-text", font, { (size[1] - size[2] * SLOPE) / 2, size[2] / 2 }, { 0, 0 },
    fontSize, 4, { 0.5, 0.5 }) -- MiddleCenter
  text.supportRichText, text.text, text.color = false, label, ink or WHITE
  return shape
end

local BETWEEN, PAD = 16, 16 -- between two rows, and over the first one (kit.list's)
local CASCADE = 12 -- how many rows come in one after the other, those a screen shows

-- a list of slanted rows alike, one per options.items or a page at a time from options.more. what the options are and
-- what more returns is in api.lua
function kit.rows(parent, name, font, pos, size, options)
  local width, high, step = options.width, options.height, options.height + BETWEEN
  local columns = options.columns or 1
  local cell = (width - (columns - 1) * BETWEEN) / columns
  local list = kit.list(parent, name, pos, size, width)
  local rows = { transform = list.transform }
  local held = kit.group(list.rows, name .. "-held") -- all that scrolls, made again by a reload
  local count, follow, told = 0, false, nil
  local centre = size[2] / 2 - PAD -- of the list, from the top of its first row

  -- the middle of the rows' width, `down` from the top of the first
  local function middle(down) return { width / 2 - down * SLOPE, -down } end

  local function lines() return math.ceil(count / columns) end -- those the items take

  local function bar(line, column, shape)
    return kit.bar(held, name .. "-row", { column * (cell + BETWEEN) - line * step * SLOPE, -line * step }, shape, FAINT)
  end

  local function write(at, fontSize, value, colour)
    local text = kit.text(held, name .. "-text", font, at, { 0, 0 }, fontSize, 4, { 0.5, 0.5 }) -- MiddleCenter
    text.text, text.color = value, colour
    return text
  end

  local function spin()
    if count == 0 then return kit.spinner(held, name .. "-spinner", middle(centre), 96) end
    return kit.spinner(held, name .. "-spinner", middle(lines() * step + high / 2), 64)
  end

  -- the list is as high as its rows and the one place kept under them, if any
  local function fit(kept) list.content.sizeDelta = { 0, (lines() + kept) * step + 2 * PAD } end

  local function add(items)
    local cascade = count == 0 and not options.still and CASCADE or 0
    for i, item in ipairs(items) do
      local shape = bar(count // columns, count % columns, { cell, high })
      count = count + 1
      options.row(shape.transform, item, cell, shape)
      if options.tap then kit.tappable(shape, function() options.tap(item) end) end
      if i <= cascade then
        kit.animate(shape, { from = { x = 120, alpha = 0 }, delay = (i - 1) * 0.04, seconds = 0.35 })
      end
    end
    fit(0)
  end

  -- what a list without any row says, under its icon and over what to do about it
  local function blank(says)
    write(middle(centre), 40, says, DIM)
    if options.icon then
      kit.rect(held, name .. "-icon", middle(centre - 120), { 120, 120 }, { 1, 1, 1, 0.25 }, { 0.5, 0.5 }).sprite =
        kit.icon(options.icon)
    end
    local action = options.action
    if not action then return end
    local at, area = middle(centre + 110), { 120 + #action.label * 17, 76 }
    kit.tappable(plate(held, name, font, around(at[1], at[2], area), area, WHITE, 32, action.label, DARK), action.tap)
  end

  local function load(tapped)
    local mine, spinner = held, spin()
    follow = false
    fit(1)
    coroutine.wrap(function()
      local items, others, why = options.more(count, tapped)
      if mine ~= held or not il2cpp.alive(mine) then return end -- reloaded or gone meanwhile
      UE.Object.Destroy(spinner.gameObject)
      add(items)
      follow = others == true
      if type(others) == "string" then
        local low = math.min(high, 96) -- a tall item's height is too much for a line of text
        local shape = bar(lines(), 0, { width, low })
        local label = write(middle(lines() * step + low / 2), 32, others, WHITE)
        fit(1)
        kit.tappable(shape, function()
          UE.Object.Destroy(shape.gameObject)
          UE.Object.Destroy(label.gameObject)
          load(true)
        end)
      end
      if count == 0 and not others then blank(why or options.empty)
      elseif why and why ~= told then toast(why) end
      told = why
    end)()
  end

  function rows.reload()
    UE.Object.Destroy(held.gameObject)
    held, count, told = kit.group(list.rows, name .. "-held"), 0, nil
    list.content.anchoredPosition = { 0, 0 }
    load()
  end

  -- the next ones are asked for a screen of rows before the end
  function rows.frame()
    if follow and lines() * step - list.content.anchoredPosition.y < 2 * size[2] then load() end
  end

  if options.more then
    kit.everyFrame(rows)
    load()
  elseif options.items then
    add(options.items)
    if count == 0 then blank(options.empty) end
  else
    spin()
  end
  return rows
end

local CHIP, CHIP_INK, CHIP_IN = { 0.05, 0.05, 0.07, 0.6 }, { 1, 0.84, 0.5, 1 }, 0.45 -- seconds it drops in for

-- a dark slanted chip dropping in under a text of the player's bar (its RKS), their right ends together, below `row`
-- others. returns its text. TextAnchor is row * 3 + column
function kit.chip(under, name, value, row)
  local size, column, anchored = under.fontSize, under.alignment % 3, under.alignment // 3
  local label = UE.Object.Instantiate(under, under.transform, false) -- the game's own font and look
  label.gameObject.name = name .. "-text"
  label.fontSize, label.alignment, label.raycastTarget = math.floor(size * 0.6 + 0.5), 4, false -- MiddleCenter
  label.text, label.color = value, CHIP_INK
  local high = size * 0.8
  local wide = label.preferredWidth + high
  local t = kit.bar(under.transform, name, { 0, 0 }, { wide, high }, CHIP).transform
  t.anchorMin = { column / 2, 1 - anchored / 2 }
  t.anchorMax = t.anchorMin
  -- the digits end preferredWidth right of the rect's left, half of it right of its middle, or at its right
  t.anchoredPosition = { under.preferredWidth * (2 - column) / 2 - wide,
    -size * (2 - anchored) / 2 - size * 0.15 - high * 1.15 * row }
  label.transform:SetParent(t, false)
  label.transform.anchorMin, label.transform.anchorMax, label.transform.pivot = { 0.5, 0.5 }, { 0.5, 0.5 }, { 0.5, 0.5 }
  label.transform.anchoredPosition, label.transform.sizeDelta = { -high * SLOPE / 2, 0 }, { wide, high }
  t:SetParent(under.transform.parent.parent, true) -- the bar's last child, over its avatar where they meet
  local group, start, place = t.gameObject:AddComponent(UE.CanvasGroup), now(), t.anchoredPosition
  local x, y = place.x, place.y
  local function frame()
    local shown = kit.slide(start, CHIP_IN)
    group.alpha, t.anchoredPosition = shown, { x, y + size * 0.25 * (1 - shown) }
    return shown == 1
  end
  frame()
  kit.everyFrame({ transform = t, frame = frame })
  return label
end

-- writes a value in a text on one line, cut and ending with "..." when it's wider than box
function kit.cut(text, value, box)
  text.text = value
  -- preferredWidth is the text's width on one line, whatever its box
  while text.preferredWidth > box and #value > 0 do
    value = value:sub(1, utf8.offset(value, -1) - 1)
    text.text = value:gsub("%s+$", "") .. "..."
  end
end

function kit.view(name)
  local V = { height = 1080, left = 60, top = 1080 - 66 } -- where the columns start, and the middle of the top bar
  local canvas, font, panel, parts, behind
  local listed -- a list of the panel showed its items, which only come in one after the other once

  -- a text from the middle of its left side. given a width (box), what goes past it is cut and ends with "..."
  function V.text(parent, pos, size, value, colour, alignment, pivot, box)
    local t = kit.text(parent, name .. "-text", font, pos, { box or 0, box and size * 1.5 or 0 }, size, alignment or 3, pivot)
    t.text, t.color, t.supportRichText = value, colour or WHITE, false
    if box then
      t.horizontalOverflow, t.verticalOverflow = 0, 0 -- Wrap, Truncate
      kit.cut(t, value, box)
    end
    return t
  end

  function V.icon(parent, pos, size, icon, colour)
    local image = kit.rect(parent, name .. "-icon", pos, { size, size }, colour or WHITE)
    image.sprite = kit.icon(icon)
    return image
  end

  V.tappable = kit.tappable

  function V.plate(parent, pos, size, colour, fontSize, label, ink)
    return plate(parent, name, font, pos, size, colour, fontSize, label, ink)
  end

  -- an icon on the left end of a slanted row, as wide and high as a cover would be there
  function V.badge(row, size, icon, colour)
    local shape = kit.bar(row, name .. "-badge", { 0, size[2] }, size, FAINT)
    kit.rect(shape.transform, name .. "-icon", { (size[1] - size[2] * SLOPE) / 2, size[2] / 2 }, { 44, 44 }, colour or WHITE,
      { 0.5, 0.5 }).sprite = kit.icon(icon)
    return shape
  end

  -- a row of slanted tiles as wide together as `wide`, each { value, label, how wide next to the others }, from their
  -- top left
  function V.tiles(parent, pos, wide, tiles)
    local high, gap, whole, x = 84, 16, 0, pos[1]
    for _, tile in ipairs(tiles) do whole = whole + (tile[3] or 1) end
    for _, tile in ipairs(tiles) do
      local each = (wide - (#tiles - 1) * gap) * (tile[3] or 1) / whole
      local middle = (each - high * SLOPE) / 2
      local t = kit.bar(parent, name .. "-tile", { x, pos[2] }, { each, high }, FAINT).transform
      V.text(t, { middle, 54 }, 34, tile[1], WHITE, 4, { 0.5, 0.5 }, each - high * SLOPE - 12) -- MiddleCenter
      V.text(t, { middle, 20 }, 20, tile[2], DIM, 4, { 0.5, 0.5 })
      x = x + each + gap
    end
  end

  -- a button, lit in a color when given one. without fn it's only a label
  function V.action(parent, pos, size, label, fn, lit)
    local shape = V.plate(parent, pos, { size, 76 }, lit or FAINT, 32, label, lit and DARK or fn and WHITE or DIM)
    if fn then V.tappable(shape, fn) end
    return shape
  end

  function V.checkbox(parent, pos, label, checked, fn)
    return kit.checkbox(parent, name .. "-checkbox", font, pos, 36, label, checked, fn)
  end

  function V.player(parent, pos, size, player, ink, above, box)
    return kit.player(parent, name .. "-player", font, pos, size, player, ink, above, box)
  end

  function V.field(parent, pos, size, options) return kit.field(parent, name .. "-field", font, pos, size, options) end

  -- kit.rows under the top bar, down to options.bottom (30 when left out), as wide as 70% of the screen
  function V.rows(root, options)
    local bottom = options.bottom or 30
    options.width = options.width or math.floor(V.width * 0.7)
    options.still = listed and options.items ~= nil
    listed = listed or options.items ~= nil
    return kit.rows(root, name .. "-rows", font, { 0, bottom }, { V.width, V.top - 84 - bottom }, options)
  end

  -- the back arrow of the top bar on the game's black tab, in a square easier to tap than itself
  function V.back(root, fn)
    kit.bar(root, name .. "-tab", { -40, 1070 }, { 192, 103 }, { 0, 0, 0, 1 })
    kit.bar(root, name .. "-edge", { 152, 1070 }, { 11, 103 }, WHITE)
    V.tappable(kit.rect(root, name .. "-back", { 20, V.top }, { 130, 110 }, { 0, 0, 0, 0 }), fn, "back")
    kit.onBack(root, fn)
    V.icon(root, { 37, V.top }, 56, "arrow-left")
  end

  -- the top bar's title, after the back arrow. several are tabs as the game's settings have, for screens that go
  -- together: the screen's own is lit, and pick(title) runs when another one is tapped
  function V.titles(root, titles, own, pick)
    if #titles == 1 then return V.text(root, { 220, V.top }, 56, own) end
    local x, high = 220, 72
    for _, title in ipairs(titles) do
      local lit = title == own
      local shape = V.plate(root, { x, V.top + high / 2 }, { 0, high }, lit and WHITE or { 0, 0, 0, 0.45 }, 34, title,
        lit and DARK or WHITE)
      local label = shape.transform:GetChild(0)
      local wide = label:GetComponent(UE.UI.Text).preferredWidth + 90
      shape.transform.sizeDelta, label.anchoredPosition = { wide, high }, { (wide - high * SLOPE) / 2, high / 2 }
      if not lit then V.tappable(shape, function() pick(title) end) end
      x = x + wide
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

  -- the canvas, made again in each scene
  function V.stage()
    if not il2cpp.alive(canvas) then
      canvas, V.width = kit.screen(name, 32000)
      font = kit.menuFont()
    end
    return canvas
  end

  -- the panel shown slides out
  function V.hide()
    if panel and il2cpp.alive(panel.transform) then panel.close() end
    panel = nil
  end

  -- the panel of a screen (any name), made when it isn't the one shown: another one's slides out, or with still is
  -- emptied for it
  function V.show(screen, still)
    if still and V.shown() and panel.screen ~= screen then
      for _, p in pairs(parts) do UE.Object.Destroy(p.root.gameObject) end
      panel.screen, parts, listed = screen, {}, false
    end
    if panel and (panel.screen ~= screen or not il2cpp.alive(panel.transform)) then V.hide() end
    if panel then return end
    panel = kit.panel(V.stage(), name, nil, 1)
    behind = kit.backdrop(panel.transform, name .. "-backdrop")
    panel.screen, parts, listed = screen, {}, false
  end

  -- fades what's behind the panel to a song's illustration or a texture, or back to the menu's without any
  function V.backdrop(of) behind(of) end

  -- the screen whose panel shows, nil for none
  function V.shown() return panel and il2cpp.alive(panel.transform) and panel.screen or nil end

  views[#views + 1] = V
  return V
end
