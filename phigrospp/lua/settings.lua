-- setting(label, default, options), button(label, fn, options), link(label, fn, options), progress(fn, options) and
-- row(height, draw, options) for mods, in a tab of the game settings. a setting is a toggle, a slider with a { min, max }
-- range or a choice with a list, its value saved in settings.lua under its mod's name and label. options.tab is the tab
-- of a row, options.category the header it goes under, options.hint a line under its label, options.shown shows it only
-- while shown() is true, as tab(name, shown) does for a tab. tab(name, shown, draw) is a tab drawing its page itself.
-- options.was is the label a renamed setting had, whose value it takes
-- a tab named like one of the game's own pages (PAGES) puts its rows into that page

local UE = CS.UnityEngine
local PATH = phigrospp.root .. "/settings.lua"
local TAG = "phigrospp:" -- prefix of the objects we add to the settings screen
local REOPEN = TAG .. "tab" -- the value keeping the tab that was open through a reload
local INSET = 72 -- how far right of where the game puts a list a tab's rows go, to sit in the middle of the panel
local PAGE_INSET = 52 -- how far in from both ends rows put in a game's page go, to line up with what's above them
local LANGUAGES = { "chinese", "chineseTraditional", "english", "japanese", "korean" }
local LONGEST = 1000 -- the bytes of a value, as the file is written whole
local MAIN, OTHERS = "Phigros++", "Mods" -- the tab of rows naming none, and the category there of those naming none

local chunk = loadfile(PATH, "t", {})
local values, tabs, taken = chunk and chunk() or {}, {}, {}

-- every value, also those of mods not loaded this time, so a disabled or broken mod keeps its settings
local function save()
  local labels = {}
  for label in pairs(values) do labels[#labels + 1] = label end
  table.sort(labels)
  local lines = { "return {" }
  for _, label in ipairs(labels) do
    lines[#lines + 1] = ("  [%q] = %q,"):format(label, values[label])
  end
  lines[#lines + 1] = "}\n"
  phigrospp.write(PATH, table.concat(lines, "\n"))
end

-- a slider changes every frame while dragged, it's saved once it rests
local saving

local function saveSoon()
  if saving then saving() end
  saving = after(0.5, function()
    saving = nil
    save()
  end)
end

on("unload", function()
  if saving then save() end
end)

local added -- what we added to the settings screen, to keep it in sync and remove it on reload
local built -- what was shown when it was last built: each tab's name and the place of each of its rows shown

local function newTab(name)
  if type(name) ~= "string" then error("a tab is named by a text", 3) end
  if not tabs[name] then
    tabs[name] = { categories = {} }
    table.insert(tabs, name)
  end
  return tabs[name]
end

-- a header of a tab, over the rows naming it wherever they were made. headers go in the order they're declared, one
-- only named by its rows comes when the first of them does. options.note is written at its right end
function category(name, icon, options)
  options = options or {}
  local categories = newTab(options.tab or MAIN).categories
  for _, c in ipairs(categories) do
    if c.name == name then return end
  end
  categories[#categories + 1] = { name = name, icon = icon, note = options.note }
end

category("Updates", "badge-check", { note = phigrospp.version })
category("During a song", "play")
category("Between songs", "fast-forward")
category("Replays", "rewind")
category("Friends", "users")
category("Performance", "clock")
category(OTHERS, "star")

local made = {} -- the file that made each setting or button and the tab it's in, to find a mod's tab

-- the mod a chunk is from: "owner/name" once installed, its name in mods/ or the bundle, "core" for the core
local function owner(source)
  return phigrospp.repo(source) or source:match("mods/([^/]+)/") or source:match("mods/([^/]+)%.lua$") or "core"
end

-- a function of a mod the screen calls later, when an error would stop the tabs
local function callable(fn, what)
  if fn ~= nil and type(fn) ~= "function" then error(("%s is a function, not a %s"):format(what, type(fn)), 4) end
  return fn
end

-- a row of a tab: its label (a function for one that changes) and kind, with key naming a string label in its mod and
-- was the label it had before
local function register(label, options, entry)
  local source = debug.getinfo(3, "S").source
  entry.label, entry.shown, entry.hint = label, callable(options.shown, "shown"), options.hint
  if type(label) == "string" then
    local mod = owner(source)
    -- a folder of mods/ named as a github owner would have the keys of the owner's mods
    local escaped = phigrospp.samuelle.owns(source) and not mod:find("/")
    local function key(text) return mod .. "/" .. (escaped and text:gsub("/", "\\") or text) end
    entry.key, entry.was = key(label), options.was and key(options.was)
    if taken[entry.key] then error(("%q is already a setting or button"):format(label), 3) end
    taken[entry.key] = true
  elseif not callable(label, "what it shows") then
    error("it shows nothing", 3)
  end
  local tab = options.tab or MAIN
  entry.category = options.category or tab == MAIN and OTHERS or nil
  if entry.category then category(entry.category, nil, { tab = tab }) end
  made[#made + 1] = { source = source, tab = tab }
  table.insert(newTab(tab), entry)
  return entry
end

-- the tab holding what the files under dir (a mod's folder) put in the settings, if they put anything
function phigrospp.tabOf(dir)
  for _, m in ipairs(made) do
    if m.source:sub(2, #dir + 1) == dir then return m.tab end
  end
end

-- the getter sets the value too when given one, as if the player had
function setting(label, default, options)
  local held = type(default)
  if held ~= "boolean" and held ~= "number" and held ~= "string" then
    error(("the default of %q is a %s"):format(tostring(label), held), 2)
  end
  options = options or {}
  local kind = type(options[1]) == "number" and "slider" or options[1] and "choice" or "toggle"
  if kind == "toggle" and held ~= "boolean" then error(("%q needs a range or a list"):format(label), 2) end
  local entry = register(label, options, { type = kind, options = options, default = default })
  local key = entry.key
  -- values were once saved by their label alone, then those of installed mods without their owner: the first mod asking
  -- for one takes it. with a slash in its label, either would be another mod's key, as when mods/ has one of its name
  local name = not label:find("/", 1, true) and key:match("^[^/]+/([^/]+)/")
  local at = name and phigrospp.root .. "/mods/" .. name
  local other = name and (phigrospp.bundle["mods/" .. name .. ".lua"] or phigrospp.bundle["mods/" .. name .. "/init.lua"]
    or CS.System.IO.File.Exists(at .. ".lua") or CS.System.IO.Directory.Exists(at))
  local olds = label:find("/", 1, true) and {} or { label, name and not other and name .. "/" .. label or nil }
  if entry.was then table.insert(olds, 1, entry.was) end
  for _, old in ipairs(olds) do
    if values[key] == nil and values[old] ~= nil and not taken[old] then
      values[key], values[old] = values[old], nil
      saveSoon()
    end
  end
  if type(values[key]) ~= held then values[key] = default end
  return function(value)
    if value ~= nil and value ~= values[key] then
      if type(value) ~= held then error(("%q is a %s, not a %s"):format(label, held, type(value)), 2) end
      if held == "string" and #value > LONGEST then error(("%q is too long to save"):format(label), 2) end
      values[key] = value
      local item = added and added.items[entry]
      if item then item.Value = value end
      save()
    end
    return values[key]
  end
end

-- a label can be a function, for a button showing something that changes. options.danger makes its label red, for
-- what can't be undone
function button(label, fn, options)
  options = options or {}
  register(label, options, { type = "button", fn = fn, danger = options.danger })
end

-- a label with the game's arrow button, for a row that opens something
function link(label, fn, options) register(label, options or {}, { type = "link", fn = fn }) end

-- fn returns how far along it is, from 0 to 1, and what to write on the bar if anything: a text in its middle, or
-- { left =, center =, right = }
function progress(fn, options) register(fn, options or {}, { type = "progress" }) end

-- an empty row `height` high that draw(row, font) fills each time the settings are built: row is its RectTransform,
-- as wide as the tab's rows, font the game's. for what no other row shows, like a preview
function row(height, draw, options) register(draw, options or {}, { type = "row", height = height }) end

-- draw(view, font) fills the tab's page in place of rows, each time the settings screen is built: view is a
-- RectTransform as high as the game's list and centered on the screen, font the game's
function tab(name, shown, draw)
  local t = newTab(name)
  t.shown, t.draw = callable(shown, "shown"), callable(draw, "draw")
  made[#made + 1] = { source = debug.getinfo(2, "S").source, tab = name }
end

-- whether Phigros++ has something in a tab, which a mod can't hide or draw then
function phigrospp.samuelle.ownTab(name)
  for _, m in ipairs(made) do
    if m.tab == name and not phigrospp.samuelle.owns(m.source) then return true end
  end
  return false
end

local function shownTabs()
  local list = {}
  for _, name in ipairs(tabs) do
    if not tabs[name].shown or tabs[name].shown() then list[#list + 1] = name end
  end
  return list
end

-- rows a mod adds once the screen is built (in its on("load")) build it again too
local function layout()
  local list = {}
  for _, name in ipairs(shownTabs()) do list[#list + 1], list[#list + 2] = name, #tabs[name] end
  return list
end

-- whether layout() is still what was built, without making it every frame
local function same()
  local n = 0
  for _, name in ipairs(tabs) do
    local t = tabs[name]
    if not t.shown or t.shown() then
      if built[n + 1] ~= name or built[n + 2] ~= #t then return false end
      n = n + 2
    end
  end
  return n == #built
end

local function text(s)
  local t = CS.Phigros2.Utils.MultiLanguageText.MultiLanguageTextString()
  for _, language in ipairs(LANGUAGES) do t[language] = s end
  return t
end

-- the game's sliders show no value, so it goes in the title
local function title(entry)
  local label, value = entry.label, values[entry.key]
  if type(label) == "function" then return text(tostring(label())) end
  if entry.type ~= "slider" then return text(label) end
  return text(("%s: %s"):format(label, math.type(value) == "integer" and value or ("%.2f"):format(value)))
end

-- a button row turned into a bar: its shape is the track, and a copy of it is the fill. each text is written twice,
-- white on the track and black on the fill, which clips its copy to what it covers
local SIDES = { left = 3, center = 4, right = 5 } -- TextAnchor.MiddleLeft, MiddleCenter, MiddleRight
local BAR_PADDING = 48 -- keeps the side texts clear of the slanted ends
local SELECT_GAP, SELECT_WIDTH = 32, 600 -- a choice's box, left of its arrow
local DROP_ROW, DROP_GAP, DROP_PADDING = 84, 8, 56 -- a dropdown's rows: their height, the gap between, room each side
local DROP_BACK = { 0.08, 0.08, 0.08, 1 }

local function progressRow(manager)
  local item = manager:AddButton(text(""), {})
  local track = item.button.transform
  local shape = track:GetComponent(CS.Lean.Gui.LeanPolygon)
  shape.color, shape.raycastTarget = { 1, 1, 1, 0.15 }, false
  local centre = track:Find("Text")
  centre:GetComponent(UE.UI.Text).color = { 1, 1, 1, 1 }
  centre.offsetMin, centre.offsetMax = { BAR_PADDING, 0 }, { -BAR_PADDING, 0 }
  for side, anchor in pairs(SIDES) do
    local t = side == "center" and centre or UE.Object.Instantiate(centre.gameObject, track, false).transform
    t.name = side
    t:GetComponent(UE.UI.Text).alignment = anchor
  end
  local fill = UE.Object.Instantiate(track.gameObject, track, false)
  UE.Object.Destroy(fill:GetComponent(UE.UI.Button))
  fill:AddComponent(UE.UI.RectMask2D)
  fill:GetComponent(CS.Lean.Gui.LeanPolygon).color = { 1, 1, 1, 1 }
  local f = fill.transform
  f.anchorMin, f.anchorMax, f.pivot, f.sizeDelta, f.anchoredPosition = { 0, 0 }, { 0, 1 }, { 0, 0.5 }, { 0, 0 }, { 0, 0 }
  local texts = {}
  for side in pairs(SIDES) do
    local light, dark = track:Find(side):GetComponent(UE.UI.Text), f:Find(side):GetComponent(UE.UI.Text)
    dark.color = { 0, 0, 0, 1 }
    -- as wide as the track, so the fill only uncovers it
    local t = dark.transform
    t.anchorMin, t.anchorMax, t.pivot, t.anchoredPosition = { 0, 0 }, { 0, 1 }, { 0, 0.5 }, { BAR_PADDING, 0 }
    texts[side] = { light, dark }
  end
  return item, { track = track, fill = f, texts = texts }
end

-- redrawn every frame, it only writes what changed
local function drawBar(fn, b)
  local done, label = fn()
  done = math.max(0, math.min(1, tonumber(done) or 0))
  if done ~= b.done then
    b.done = done
    b.fill.anchorMax = { done, 1 }
    b.fill.gameObject:SetActive(done > 0)
  end
  local width = b.track.rect.m_Width - 2 * BAR_PADDING
  for side, pair in pairs(b.texts) do
    local s
    if type(label) == "table" then s = label[side] else s = side == "center" and label or nil end
    s = tostring(s or "")
    if s ~= pair.shown then pair[1].text, pair[2].text, pair.shown = s, s, s end
    if width ~= b.width then pair[2].transform.sizeDelta = { width, 0 } end
  end
  b.width = width
end

local HINT, HINT_DROP = 28, 4 -- a hint's font size, and how far under the label's box it starts

-- a toggle row, its hint in the room the game leaves under it
local function toggleRow(manager, entry, value)
  local item = manager:AddToggle(title(entry), value, {})
  if entry.hint then
    local name = item.title
    local hint = phigrospp.ui.text(name.transform, TAG .. "hint", name.font, { 0, -HINT_DROP }, { 0, 0 }, HINT, 0,
      { 0, 1 }) -- UpperLeft
    hint.text, hint.color = entry.hint, phigrospp.ui.colours.dim
  end
  return item
end

-- a toggle row with the arrow button of the game's Misc page in place of its toggle
local function linkRow(manager, entry, fn)
  local item = toggleRow(manager, entry, false)
  local toggle = item.toggle.transform
  local arrow = UE.Object.Instantiate(added.screen.audioFixText.transform.parent:Find("Button").gameObject,
    item.transform, false).transform
  arrow.anchorMin, arrow.anchorMax, arrow.pivot = toggle.anchorMin, toggle.anchorMax, toggle.pivot
  arrow.anchoredPosition = toggle.anchoredPosition
  toggle.gameObject:SetActive(false)
  -- the copy still opens what the original does
  local click = arrow:GetComponent(UE.UI.Button).onClick
  click.m_PersistentCalls.m_Calls:Clear()
  click.m_CallsDirty = true
  phigrospp.click(arrow:GetComponent(UE.UI.Button), fn)
  return item, false, arrow
end

-- a select's choices dropped under its arrow, over the rows below: their own canvas draws them above those and
-- outside the list's mask. a tap anywhere else closes them
local function dropdown(arrow, font, fontSize, options, current, pick)
  local ui, slope = phigrospp.ui, CS.SettingItemsManager.InverseSlope
  local canvas = UE.GameObject(TAG .. "dropdown"):AddComponent(UE.Canvas)
  local t = canvas.transform
  t:SetParent(arrow, false)
  t.anchorMin, t.anchorMax, t.pivot, t.anchoredPosition, t.sizeDelta = { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 }
  canvas.overrideSorting = true -- before its order, which it resets
  canvas.sortingOrder = 30000
  canvas.gameObject:AddComponent(UE.UI.GraphicRaycaster)
  canvas.gameObject:AddComponent(UE.CanvasGroup).ignoreParentGroups = true -- the page is see-through
  local icon = arrow:Find("Image")
  local function close()
    UE.Object.Destroy(canvas.gameObject)
    icon.localEulerAngles = { 0, 0, -90 }
  end
  ui.onBack(t, close)
  icon.localEulerAngles = { 0, 0, 90 }
  local outside = ui.rect(t, "outside", { 0, 0 }, { 20000, 20000 }, { 0, 0, 0, 0 }, { 0.5, 0.5 })
  ui.tappable(outside, close, "back")
  local width, bars = 0, {}
  for i, option in ipairs(options) do
    local lit = option == current
    local bar = ui.bar(t, option, { 0, 0 }, { 0, DROP_ROW }, lit and { 1, 1, 1, 1 } or DROP_BACK)
    ui.tappable(bar, function()
      close()
      pick(option)
    end)
    local name = ui.text(bar.transform, "Text", font, { 0, DROP_ROW / 2 }, { 0, 0 }, fontSize, 4, -- MiddleCenter
      { 0.5, 0.5 })
    name.text, name.color = option, lit and { 0, 0, 0, 1 } or { 1, 1, 1, 1 }
    width = math.max(width, name.preferredWidth + 2 * DROP_PADDING)
    bars[i] = { bar = bar.transform, text = name.transform }
  end
  -- stacked down the slant, the first one's right end under the arrow's
  for i, b in ipairs(bars) do
    local y = DROP_GAP + (i - 1) * (DROP_ROW + DROP_GAP)
    b.bar.anchoredPosition, b.bar.sizeDelta = { arrow.rect.m_Width - width - y * slope, -y }, { width, DROP_ROW }
    b.text.anchoredPosition = { (width - DROP_ROW * slope) / 2, DROP_ROW / 2 }
  end
end

-- a link row writing the choice left of its arrow, which points down and drops the choices. it stands for a toggle
-- item: Value is the choice shown
local function selectRow(manager, entry, options)
  local item, value, arrow
  local current = values[entry.key] -- what value shows, kept here so it's never read back from the game
  local row, _, found = linkRow(manager, entry, function()
    dropdown(arrow, value.font, value.fontSize, options, current, function(option) item.Value = option end)
  end)
  arrow = found
  arrow:Find("Image").localEulerAngles = { 0, 0, -90 }
  local name = row.title
  value = phigrospp.ui.text(arrow, TAG .. "value", name.font, { -SELECT_GAP, arrow.rect.m_Height / 2 },
    { SELECT_WIDTH, arrow.rect.m_Height }, name.fontSize, 5, { 1, 0.5 }) -- MiddleRight
  value.color, value.text, value.raycastTarget = name.color, current, true -- a tap on it is the arrow's
  item = setmetatable({ gameObject = row.gameObject }, {
    __newindex = function(_, _, v) current, value.text = v, v end,
  })
  return item, function() return current end
end

-- a plain Text where the game has a MultiLanguageText, which writes its own translation back each time it's enabled
local function plainText(multi, s)
  local go, font, size, alignment, colour = multi.gameObject, multi.font, multi.fontSize, multi.alignment, multi.color
  local overflow = { multi.horizontalOverflow, multi.verticalOverflow }
  UE.Object.DestroyImmediate(multi)
  local t = go:AddComponent(UE.UI.Text)
  t.font, t.fontSize, t.alignment, t.color, t.text, t.raycastTarget = font, size, alignment, colour, s, false
  t.horizontalOverflow, t.verticalOverflow = overflow[1], overflow[2]
  return t
end

-- the copies would still change the game's own chart offset
local function unhooked(event)
  event.m_PersistentCalls.m_Calls:Clear()
  event.m_CallsDirty = true
end

-- a slider with - and + buttons moving it by its step, and its value on the right, made from the game's Chart Offset
-- row. it stands for a slider item: Value is the setting's, SetTitle shows it
local function stepperRow(manager, entry, options)
  local label, key = entry.label, entry.key
  local row = UE.Object.Instantiate(added.screen.offsetSlider.transform.parent.parent.gameObject, manager.itemsHolder,
    false).transform
  row.name = TAG .. label
  local find = function(path) return phigrospp.find(row, path) end
  -- one line however long, the game's box only fits "Chart Offset"
  plainText(find("OffsetSettingText"):GetComponent(UE.UI.MultiLanguageText), label).horizontalOverflow = 1
  UE.Object.DestroyImmediate(find("OffsetSettingTipText (1)").gameObject)
  local hint = find("OffsetSettingTipText (0)")
  if options.hint then
    plainText(hint:GetComponent(UE.UI.MultiLanguageText), options.hint)
  else
    UE.Object.DestroyImmediate(hint.gameObject)
    row.sizeDelta = { row.sizeDelta.x, manager.sliderPrefab.transform.sizeDelta.y } -- spaced like a slider
  end
  local value = find("OffsetText"):GetComponent(UE.UI.Text)
  local slider = find("OffsetSetting/OffsetSettingSlider"):GetComponent(UE.UI.Slider)
  unhooked(slider.onValueChanged)
  local min, max, step = options[1], options[2], options.step
  -- the copy keeps the game's whole milliseconds otherwise
  slider.wholeNumbers = math.type(values[key]) == "integer"
  slider.minValue, slider.maxValue, slider.value = min, max, values[key]
  local function stepped() return math.floor(slider.value / step + 0.5) * step end
  local item = setmetatable({
    gameObject = row.gameObject,
    SetTitle = function()
      local v = values[key]
      value.text = (math.type(v) == "integer" and "%d%s" or "%.2f%s"):format(v, options.unit or "")
    end,
  }, {
    __index = stepped, -- Value, on the step
    __newindex = function(_, _, v) slider.value = math.max(min, math.min(max, v)) end,
  })
  for name, sign in pairs({ AddButton = 1, SubButton = -1 }) do
    local button = find("OffsetSetting/" .. name):GetComponent(UE.UI.Button)
    unhooked(button.onClick)
    phigrospp.click(button, function() item.Value = item.Value + sign * step end)
  end
  item.SetTitle()
  return item, stepped
end

-- returns the item and, when its Value follows the setting, a function reading the value it shows. the game's toggles
-- and sliders are read from their field: their Value only returns it
local function addItem(manager, kind)
  local value = values[kind.key]
  if kind.type == "progress" then return progressRow(manager) end
  if kind.type == "row" then
    -- a button row without its shape, as high as asked
    local item = manager:AddButton(text(""), {})
    local shape = item.button:GetComponent(CS.Lean.Gui.LeanPolygon)
    shape.color, shape.raycastTarget = { 0, 0, 0, 0 }, false
    item.transform.sizeDelta = { item.transform.sizeDelta.x, kind.height }
    kind.label(item.transform, item.title.font)
    return item, false
  end
  if kind.type == "link" then return linkRow(manager, kind, kind.fn) end
  if kind.type == "toggle" then
    local item = toggleRow(manager, kind, value)
    local toggle = item.toggle
    return item, function() return toggle.m_IsOn end
  end
  if kind.type == "slider" and kind.options.step then return stepperRow(manager, kind, kind.options) end
  if kind.type == "slider" then
    local min, max = kind.options[1], kind.options[2]
    local item = manager:AddSlider(title(kind), value, min, max, math.type(value) == "integer", {})
    local slider = item.slider
    return item, function() return slider.m_Value end
  end
  if kind.type == "choice" then return selectRow(manager, kind, kind.options) end
  local item = manager:AddButton(title(kind), {})
  if kind.danger then item.title.color = phigrospp.ui.danger end
  phigrospp.click(item.button, kind.fn)
  return item, false
end

-- a tab's rows by category, each one's under its header, which shows while any of them does
local function ordered(t)
  local sorted = {}
  local function gather(name)
    local rows, always = {}, false
    for _, entry in ipairs(t) do
      if entry.category == name then
        rows[#rows + 1], always = entry, always or not entry.shown
      end
    end
    return rows, always
  end
  local function append(rows) table.move(rows, 1, #rows, #sorted + 1, sorted) end
  append((gather(nil)))
  for _, c in ipairs(t.categories) do
    local rows, always = gather(c.name)
    if #rows > 0 then
      sorted[#sorted + 1] = { type = "row", height = phigrospp.ui.HEADER,
        label = function(area, font) phigrospp.ui.header(area, font, c.name, c.icon, c.note) end,
        shown = not always and function()
          for _, entry in ipairs(rows) do
            if entry.shown() then return true end
          end
        end or nil }
      append(rows)
    end
  end
  return sorted
end

-- whether two values of a setting are the same: the game's sliders give theirs back in single precision
local function alike(a, b)
  return a == b or math.type(a) == "float" and string.pack("f", a) == string.pack("f", b)
end

-- the last row of a tab, while one of its settings isn't what it was made with: items has them
local function defaultsRow(tabName, items)
  return { type = "link", label = "Back to defaults", shown = function()
    for entry in pairs(items) do
      if not alike(values[entry.key], entry.default) then return true end
    end
  end, fn = function()
    if not phigrospp.ui.confirm({ title = "Back to defaults", yes = "Reset", danger = true,
      message = ("Every setting of the %s tab goes back to what it was when you first saw it."):format(tabName) }) then return end
    -- given to the rows rather than saved: they're then read as if the player had changed them
    for entry in pairs(items) do added.items[entry].Value = entry.default end
  end }
end

-- the game's own settings pages a tab name puts its rows into: the page's index, and the block the rows go above
local PAGES = { Profile = { index = 1, above = "Account" } } -- above the cloud save login

-- the first n entries of a C# array followed by `extra`, as a lua list (which becomes a new array when set)
local function entries(array, n, extra)
  local list = {}
  for i = 0, n - 1 do list[i + 1] = array[i] end
  for i, value in ipairs(extra or {}) do list[n + i] = value end
  return list
end

local function copy(original, name)
  local object = UE.Object.Instantiate(original.gameObject, original.transform.parent, false)
  object.name = TAG .. name
  return object
end

-- the game's list of setting rows, made of its own items, with the tab's rows shown. index is the screen's tab it's on
local function list(screen, viewport, content, holder, name, index)
  local gameplay = screen.settingItemsManager
  local manager = content.gameObject:AddComponent(CS.SettingItemsManager)
  manager.viewport, manager.content, manager.itemsHolder = viewport, content, holder
  manager.buttonPrefab, manager.sliderPrefab, manager.togglePrefab = gameplay.buttonPrefab, gameplay.sliderPrefab,
      gameplay.togglePrefab
  local rows, items, sorted = {}, {}, ordered(tabs[name])
  -- the profile's uploads and sync aren't to change all at once
  if not PAGES[name] then sorted[#sorted + 1] = defaultsRow(name, items) end
  for _, entry in ipairs(sorted) do
    -- a row that can't be made, as a mod can give anything, isn't there: the others are
    local ok, item, follows = xpcall(addItem, phigrospp.fault, manager, entry)
    if not ok then print("a row of the settings failed: " .. item) else
      local row = entry.shown and { item = item.gameObject, shown = entry.shown, on = entry.shown() and true or false }
      if row then
        rows[#rows + 1] = row
        item.gameObject:SetActive(row.on)
      end
      if type(follows) == "function" then added.items[entry], items[entry] = item, follows
      elseif type(follows) == "table" then added.bars[entry.label] = follows
      elseif type(entry.label) == "function" and entry.type ~= "row" then
        added.titles[entry.label] = { item = item, shown = tostring(entry.label()), row = row } -- a label that changes
      end
    end
  end
  added.lists[#added.lists + 1] = { manager = manager, rows = rows, items = items, index = index }
  return manager, added.lists[#added.lists]
end

local PAGE_GAP = 50 -- the space the Profile page leaves between its blocks

-- puts a block of a page below its home (where the game has it), on the page's slant
local function lower(block, home, by)
  block.anchoredPosition = { home.x - by * CS.SettingItemsManager.InverseSlope, home.y - by }
end

-- lays a page's rows out as the game does (which places their holder anew each time), then brings both their ends in
local function arrange(manager, holder)
  manager.offset = 0
  manager:RefreshItems()
  manager:RefreshPosition()
  local min, max = holder.offsetMin, holder.offsetMax
  holder.offsetMin, holder.offsetMax = { min.x + PAGE_INSET, min.y }, { max.x - PAGE_INSET, max.y }
end

-- the rows take the place of the block they go above, which moves down with the ones after it. the list follows the
-- slant on its own (SettingItemsManager.RefreshPosition), and the page grows by the rows. the game turns the page's
-- scrolling off as it fits the screen, it's on while the rows are there
local function addPage(screen, name)
  local page = PAGES[name]
  local view = phigrospp.find(screen.frameAnimators[page.index].transform, "Scroll View")
  local scroll, content = view:GetComponent(UE.UI.ScrollRect), phigrospp.find(view, "Viewport/Content")
  local blocks = phigrospp.find(content, "Items")
  local above = phigrospp.find(blocks, page.above)
  local box = UE.GameObject(TAG .. name):AddComponent(UE.RectTransform)
  box:SetParent(blocks, false)
  box.anchorMin, box.anchorMax, box.pivot = above.anchorMin, above.anchorMax, above.pivot
  box.sizeDelta, box.anchoredPosition = { above.sizeDelta.x, 0 }, { 0, above.anchoredPosition.y }
  local holder = UE.GameObject("Items"):AddComponent(UE.RectTransform)
  holder:SetParent(box, false)
  holder.anchorMin, holder.anchorMax, holder.pivot, holder.sizeDelta = { 0, 1 }, { 1, 1 }, { 0.5, 1 }, { 0, 0 }
  local manager, rows = list(screen, box, box, holder, name, page.index)
  arrange(manager, holder)
  local grown = box.sizeDelta.y + PAGE_GAP
  local moved, homes = {}, {}
  for i = above:GetSiblingIndex(), blocks.childCount - 2 do -- the box is the last child
    local block = blocks:GetChild(i)
    moved[#moved + 1], homes[#homes + 1] = block, block.anchoredPosition
    lower(block, homes[#homes], grown)
  end
  content.sizeDelta = { content.sizeDelta.x, content.sizeDelta.y + grown }
  added.pages[#added.pages + 1] = { box = box, content = content, blocks = blocks, grown = grown, moved = moved,
    scroll = scroll, scrolled = scroll.enabled, manager = manager, homes = homes, holder = holder, index = page.index,
    group = screen.frameAnimators[page.index]:GetComponent(UE.CanvasGroup), slope = CS.SettingItemsManager.InverseSlope }
  rows.page = added.pages[#added.pages]
  scroll.enabled = true
end

-- rows shown or hidden by their condition, and the list closing or opening the gap. a page's blocks below move along
local function refresh(rows)
  local changed
  for _, row in ipairs(rows.rows) do
    local shown = row.shown() and true or false
    if shown ~= row.on then
      row.item:SetActive(shown)
      row.on, changed = shown, true
    end
  end
  if not changed then return end
  local page = rows.page
  if not page then
    -- the game's refresh also refits the viewport (the mask) and moves the rows to its own pages, cutting and shifting
    -- ours: they keep what the page opened with, the content its width
    local viewport, content, holder = rows.manager.viewport, rows.manager.content, rows.manager.itemsHolder
    local mask, width, at = viewport.sizeDelta, content.sizeDelta.x, holder.anchoredPosition
    rows.manager:RefreshItems()
    viewport.sizeDelta, content.sizeDelta, holder.anchoredPosition = mask, { width, content.sizeDelta.y }, at
    return
  end
  arrange(page.manager, page.holder)
  local grown = page.box.sizeDelta.y + PAGE_GAP
  for i, block in ipairs(page.moved) do lower(block, page.homes[i], grown) end
  page.content.sizeDelta = { page.content.sizeDelta.x, page.content.sizeDelta.y + grown - page.grown }
  page.grown = grown
end

-- a copy of the last tab and page, emptied and filled with one toggle per setting
local function addTab(screen, name, index)
  -- the button comes from a closed tab. the page comes from the last one, which may be open: its animator keeps
  -- writing the opacity it saw when created, so it's copied while wearing a closed page's for an instant
  local button = copy(screen.tabAnimators[added.closed], name)
  local source = screen.frameAnimators[added.first - 1]:GetComponent(UE.CanvasGroup)
  local closed = screen.frameAnimators[added.closed]:GetComponent(UE.CanvasGroup)
  local open = { source.alpha, source.interactable, source.blocksRaycasts }
  source.alpha, source.interactable, source.blocksRaycasts = closed.alpha, closed.interactable, closed.blocksRaycasts
  local page = copy(source, name)
  source.alpha, source.interactable, source.blocksRaycasts = table.unpack(open)
  button:GetComponent(UE.UI.Text).text = name
  -- the copied button still calls Setting.ChangeTab with the copied tab's index
  local click = button:GetComponentInChildren(UE.UI.Button).onClick
  click.m_PersistentCalls.m_Calls._items[0].m_Arguments.m_IntArgument = index
  click.m_CallsDirty = true

  local content = page.transform:Find("Scroll View/Viewport/Content")
  local items = content:Find("Items")
  for i = items.childCount - 1, 0, -1 do UE.Object.Destroy(items:GetChild(i).gameObject) end
  for i = page.transform.childCount - 1, 0, -1 do
    local child = page.transform:GetChild(i)
    if child.name ~= "Scroll View" then UE.Object.Destroy(child.gameObject) end
  end

  if tabs[name].draw then
    local view = content.parent.parent
    -- the tab scrolls what it draws itself
    UE.Object.DestroyImmediate(view:GetComponent(CS.SettingFrameScrollControl))
    UE.Object.DestroyImmediate(view:GetComponent(UE.UI.ScrollRect))
    -- what holds the pages sits right of the screen's middle, clear of the back button. what's drawn gets an area as
    -- high as the game's list but centered on the screen, like the panel behind the pages: it grows left by how much
    -- further that holder is from the left edge than from the right one. drawn a frame later: a screen that just
    -- started has no sizes yet
    added.drawn[#added.drawn + 1] = function()
      local frames = page.transform.parent
      local area = UE.GameObject(TAG .. name .. " area"):AddComponent(UE.RectTransform)
      area:SetParent(view, false)
      area.anchorMin, area.anchorMax, area.pivot = { 0, 0 }, { 1, 1 }, { 1, 0.5 }
      area.sizeDelta = { frames.offsetMin.x + frames.offsetMax.x, 0 }
      tabs[name].draw(area, button:GetComponent(UE.UI.Text).font)
    end
  else
    local manager = list(screen, content.parent, content, items, name, index)
    manager.offset = screen.settingItemsManager.offset
    manager:RefreshItems()
    -- the game lays a list out from the panel's left edge, and again whenever it changes: the whole scroll view
    -- moves instead, which the game leaves where it is
    local view = content.parent.parent
    view.anchoredPosition = { view.anchoredPosition.x + INSET, view.anchoredPosition.y }
  end
  return { button = button, page = page, content = content, index = index, name = name }
end

local function stretched(name, parent)
  local go = UE.GameObject(TAG .. name)
  go.layer = parent.gameObject.layer
  local t = go:AddComponent(UE.RectTransform)
  t:SetParent(parent, false)
  t.anchorMin, t.anchorMax, t.pivot, t.sizeDelta, t.anchoredPosition = { 0, 0 }, { 1, 1 }, { 0, 0.5 }, { 0, 0 }, { 0, 0 }
  return t
end

-- a chevron just outside one side of the tab bar, shown while more tabs are hidden that way
local function arrow(view, glyph, side)
  local tab = added.bar.transform:GetChild(0):GetComponent(UE.UI.Text)
  local t = stretched(glyph, view.parent)
  t.anchorMin, t.anchorMax, t.pivot, t.sizeDelta = { side, 0 }, { side, 1 }, { 1 - side, 0.5 }, { tab.fontSize, 0 }
  local label = t.gameObject:AddComponent(UE.UI.Text)
  label.font, label.fontSize, label.color, label.text = tab.font, tab.fontSize, { 1, 1, 1, 1 }, glyph
  label.alignment, label.raycastTarget = 4, false -- MiddleCenter, drags go to the scroll view
  return label
end

-- the game's tab bar only fits a few tabs, so its tabs and their highlight go in a horizontal scroll view
local function scrollable(bar)
  local strip = bar.transform
  local root, slider = strip.parent, UE.Object.FindObjectOfType(CS.SettingTabSliderController).transform
  local view = stretched("Scroll", root)
  local content = stretched("Content", view)
  view:SetSiblingIndex(slider:GetSiblingIndex())
  content.anchorMax = { 0, 1 }
  slider:SetParent(content, false)
  strip:SetParent(content, false)
  view.gameObject:AddComponent(UE.UI.RectMask2D)
  view.gameObject:AddComponent(UE.UI.Image).color = { 0, 0, 0, 0 } -- so drags between tabs scroll too
  local scroll = view.gameObject:AddComponent(UE.UI.ScrollRect)
  scroll.viewport, scroll.content, scroll.horizontal, scroll.vertical = view, content, true, false
  scroll.movementType = 2 -- Clamped
  -- the tabs are all there once the bar is refreshed, the last one is kept to fit the view to
  added.scroll = { view = view, content = content, slider = slider, left = arrow(view, "<", 0), right = arrow(view, ">", 1),
    strip = strip, last = strip:GetChild(strip.childCount - 1), padding = bar.paddingLeft, scroll = scroll }
end

local function unscrollable(s, strip)
  local root, index = s.view.parent, s.view:GetSiblingIndex()
  s.slider:SetParent(root, false)
  s.slider:SetSiblingIndex(index)
  strip:SetParent(root, false)
  strip:SetSiblingIndex(index + 1)
  for _, object in ipairs({ s.view, s.left, s.right }) do UE.Object.DestroyImmediate(object.gameObject) end
end

-- fits the scroll view to the tabs, and brings a newly selected tab into view. the strip only moves while dragged,
-- gliding after that or when this moves it: its arrows are only looked at then
local function follow(open)
  local s = added.scroll
  local strip, last, viewWidth = s.strip, s.last, s.view.rect.m_Width
  local width = math.max(viewWidth, last.anchoredPosition.x + last.rect.m_Width / 2 + s.padding)
  local changed = viewWidth ~= s.viewWidth
  s.viewWidth = viewWidth
  if width ~= s.width then
    s.width, changed = width, true
    s.content.sizeDelta = { width, 0 }
  end
  if open ~= s.tab then
    s.tab, changed = open, true
    local x = strip:GetChild(open).anchoredPosition.x
    s.content.anchoredPosition = { math.max(viewWidth - width, math.min(0, viewWidth / 2 - x)), 0 }
  end
  local dragging = s.scroll.m_Dragging
  if not (changed or dragging or s.moving) then return end
  local x = s.content.anchoredPosition.x
  s.moving, s.x = changed or dragging or x ~= s.x, x
  local left, right = x < -1, x > viewWidth - width + 1
  if left ~= s.leftShown then s.left.enabled, s.leftShown = left, left end
  if right ~= s.rightShown then s.right.enabled, s.rightShown = right, right end
end

local function inject(screen)
  built = layout()
  added = { screen = screen, tabs = {}, pages = {}, items = {}, titles = {}, bars = {}, lists = {}, drawn = {} }
  local shown = {}
  for _, name in ipairs(shownTabs()) do
    if PAGES[name] then addPage(screen, name) else shown[#shown + 1] = name end
  end
  if #shown == 0 then return end
  local bar = UE.Object.FindObjectOfType(CS.SettingTabController)
  local first = #screen.tabAnimators
  added.bar, added.first = bar, first
  added.closed = screen.currentTab == first - 1 and first - 2 or first - 1
  added.original = {
    entries(screen.tabAnimators, first), entries(screen.frameAnimators, first),
    entries(screen.tabScrollContents, first), entries(bar.tabTitles, first),
  }
  local buttons, pages, contents, titles = {}, {}, {}, {}
  for i, name in ipairs(shown) do
    local tab = addTab(screen, name, first + i - 1)
    added.tabs[i] = tab
    buttons[i], pages[i], contents[i] = tab.button:GetComponent(UE.Animator), tab.page:GetComponent(UE.Animator),
        tab.content
    titles[i] = text(name)
  end
  screen.tabAnimators = entries(screen.tabAnimators, first, buttons)
  screen.frameAnimators = entries(screen.frameAnimators, first, pages)
  screen.tabScrollContents = entries(screen.tabScrollContents, first, contents)
  bar.tabTitles = entries(bar.tabTitles, first, titles)
  bar:Refresh()
  scrollable(bar)
end

-- the copies start in the state of the tab they come from, which may be the open one, and their animators
-- only take parameters once they ran a frame
local function hide()
  added.hidden = true
  for _, tab in ipairs(added.tabs) do
    if added.screen.currentTab ~= tab.index then
      tab.page:GetComponent(UE.Animator):SetBool("Hide", true)
      tab.button:GetComponent(UE.Animator):SetBool("Selected", false)
    end
  end
end

local function remove()
  for _, page in ipairs(added.pages) do
    UE.Object.DestroyImmediate(page.box.gameObject)
    -- a closed page's may be home already, put back by its animator
    for i, block in ipairs(page.moved) do block.anchoredPosition = page.homes[i] end
    page.content.sizeDelta = { page.content.sizeDelta.x, page.content.sizeDelta.y - page.grown }
    page.content.anchoredPosition, page.blocks.anchoredPosition = { 0, 0 }, { 0, 0 }
    page.scroll.enabled = page.scrolled
  end
  local screen, bar = added.screen, added.bar
  if bar then
    if screen.currentTab >= added.first then screen:ChangeTab(added.first - 1) end
    screen.tabAnimators, screen.frameAnimators, screen.tabScrollContents, bar.tabTitles = table.unpack(added.original)
    for _, tab in ipairs(added.tabs) do
      UE.Object.DestroyImmediate(tab.button) -- Destroy waits for the end of the frame, after Refresh
      UE.Object.DestroyImmediate(tab.page)
    end
    unscrollable(added.scroll, bar.transform)
    bar:Refresh()
  end
  added = nil
end

-- a scrolled page slides sideways along the slant, like the game's lists (SettingItemsManager.RefreshPosition)
local function slant(page)
  page.blocks.anchoredPosition = { page.content.anchoredPosition.y * page.slope, 0 }
  -- the page's animator puts its blocks back where the game has them as it opens, they go below the rows again
  -- and the rows take the place of the block they go above. a position read back is the written one rounded
  for i, block in ipairs(page.moved) do
    local at = block.anchoredPosition
    if math.abs(at.y - (page.homes[i].y - page.grown)) > 1 then
      if i == 1 then page.box.anchoredPosition = { 0, at.y } end
      page.homes[i] = at
      lower(block, at, page.grown)
    end
  end
end

on("update", function()
  if added and not il2cpp.alive(added.screen) then added = nil end
  -- the screen is only built in its own scene
  if not added and scene() ~= "Setting" then return end
  -- a tab or row shown or hidden while the screen is open: it's built again
  if not (built and same()) then
    built = layout()
    local screen = added and added.screen or UE.Object.FindObjectOfType(CS.Setting)
    local open = added and added.reopen or screen and screen.currentTab
    if added then remove() end
    if screen then
      inject(screen)
      -- the tab that was open, once the copies ran a frame (see hide)
      if added and open < #screen.tabAnimators then added.reopen = open end
    end
  end
  if added then
    if not added.hidden then
      hide()
      for _, draw in ipairs(added.drawn) do draw() end
    elseif added.reopen then
      added.screen:ChangeTab(added.reopen)
      added.reopen = nil
    end
    local open = added.screen.currentTab
    if added.scroll then follow(open) end
    -- a closed page is left as it is while it can't be seen
    for _, page in ipairs(added.pages) do
      if page.index == open or page.group.alpha > 0 then slant(page) end
    end
    -- the player only changes the rows of the open tab
    for _, rows in ipairs(added.lists) do
      if rows.index == open then
        for entry, read in pairs(rows.items) do
          local key, value = entry.key, read()
          if value ~= values[key] then
            values[key] = math.type(values[key]) == "integer" and math.floor(value + 0.5) or value
            if entry.type == "slider" then added.items[entry]:SetTitle(title(entry)) end
            saveSoon()
            phigrospp.emit("setting", entry.label, values[key], key)
          end
        end
      end
    end
    for _, rows in ipairs(added.lists) do refresh(rows) end
    for fn, b in pairs(added.bars) do drawBar(fn, b) end
    -- a hidden row's label is only looked at once it shows
    for label, t in pairs(added.titles) do
      if not t.row or t.row.on then
        local shown = tostring(label())
        if shown ~= t.shown then
          t.shown = shown
          t.item:SetTitle(text(shown))
        end
      end
    end
  end
end)

local function indexOf(name)
  if PAGES[name] then return PAGES[name].index end
  for _, t in ipairs(added.tabs) do
    if t.name == name then return t.index end
  end
end

local wanted -- the tab the settings screen opens on

-- opens a tab of ours, from the settings screen or the chapter screen
function phigrospp.openTab(name)
  if added then
    local index = indexOf(name)
    if index then added.screen:ChangeTab(index) end
    return
  end
  wanted = name
  UE.Object.FindObjectOfType(CS.ChapterSelector):Setting()
end

-- the settings screen builds its own tabs in Start, ours go after them
hook(CS.Setting, "Start", { after = function(screen)
  inject(screen)
  if not wanted then return end
  added.reopen, wanted = indexOf(wanted), nil
  -- the bar's highlight jumps there two frames later, over the tab changed meanwhile
  screen.sliderController.defaultTarget = screen.tabAnimators[added.reopen].transform
end })

-- or right away when mods load while it's open, back on the tab that was open before the reload
on("load", function()
  local screen, reopen = UE.Object.FindObjectOfType(CS.Setting), values[REOPEN]
  values[REOPEN] = nil
  if not screen then return end
  inject(screen)
  if reopen then added.reopen = indexOf(reopen) end
end)

on("unload", function()
  if not added then return end
  for _, t in ipairs(added.tabs) do
    if t.index == added.screen.currentTab then
      values[REOPEN] = t.name
      save()
    end
  end
  remove()
end)


