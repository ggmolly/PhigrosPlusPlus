-- PhiZone (phi.zone): its community charts searched from the game, downloaded and converted on the device, then played
-- as the songs of the private chapter "PhiZone" after Legacy. the chapter shows even when empty, it then opens the
-- browser, as does a tab of the chapter screen and a button of its song list

local UE = CS.UnityEngine
local kit, Z = phigrospp.ui, require("zone")
local C = kit.colours
local SLOPE = CS.SettingItemsManager.InverseSlope
local ROW, STEP, MORE = 96, 112, 6 -- a row's height, from a row to the next, rows left when the next page loads
local THUMB = { 180, 180 * 190 / 360 } -- PhiZone's thumbnails are 360 by 190
local CODE = "PhiZone"
local COVER = Z.DIR .. "cover.jpg" -- the mod's, copied out of the bundle, whose paths File.Exists can't see
-- lucide's search, download and refresh-cw
local SEARCH = [[<circle cx="11" cy="11" r="8" /><path d="m21 21-4.34-4.34" />]]
local DOWNLOAD = [[<path d="M12 15V3" /><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" /><path d="m7 10 5 5 5-5" />]]
local UPDATE = [[<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8" /><path d="M21 3v5h-5" />
  <path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16" /><path d="M8 16H3v5" />]]

if not CS.System.IO.File.Exists(COVER) then phigrospp.write(COVER, phigrospp.read(phigrospp.dir() .. "cover.jpg")) end

local V = kit.view("phigrospp-phizone")
local have = Z.downloaded()
local function defaults() return { title = "", charter = "", levels = {}, ranked = false, sort = 1, show = 1 } end
local filters = defaults()
local asked = 0 -- goes up as the filters change: a page asked before is dropped
local shown -- the list on screen: { list =, rows = { { chart =, mark = } }, page =, more =, loading = }
local changed -- a chart downloaded or deleted while the browser is over the song list, which can't add it
local playing -- the chart to play once the song list is made again with it
local browse

local function register()
  local songs = {}
  for _, chart in pairs(have) do songs[#songs + 1] = Z.song(chart) end
  table.sort(songs, function(a, b) return a.title:lower() < b.title:lower() end)
  chapter{ code = CODE, title = "PhiZone", subtitle = "Community charts", cover = COVER, after = "MainStoryLegacy",
    private = true, empty = function() browse() end, songs = songs }
end

register()

local function plate(chart)
  return ("%s %s"):format(Z.level(chart), Z.level(chart) == "SP" and "?" or ("%g"):format(chart.difficulty))
end

-- what the filters let through, in a line
local function summary()
  local f, parts = filters, {}
  if f.title ~= "" then parts[#parts + 1] = ('"%s"'):format(f.title) end
  if f.charter ~= "" then parts[#parts + 1] = "by " .. f.charter end
  local levels = {}
  for _, name in ipairs(Z.LEVELS) do levels[#levels + 1] = f.levels[name] and name or nil end
  if #levels > 0 then parts[#parts + 1] = table.concat(levels, " ") end
  if f.min and f.max then parts[#parts + 1] = ("%g to %g"):format(f.min, f.max)
  elseif f.min then parts[#parts + 1] = ("%g and above"):format(f.min)
  elseif f.max then parts[#parts + 1] = ("up to %g"):format(f.max) end
  if f.ranked then parts[#parts + 1] = "Ranked" end
  parts[#parts + 1] = Z.SORTS[f.sort][1]
  if f.show ~= 1 then parts[#parts + 1] = Z.SHOWS[f.show] end
  return table.concat(parts, " · ")
end

-- rows ------------------------------------------------------------------------------------------------------------

local textures = {} -- url -> Texture

-- a chart's thumbnail cut to the row's slant, once it's downloaded
local function thumbnail(parent, chart)
  local shape = kit.bar(parent, "phigrospp-phizone-thumb", { 0, ROW }, { THUMB[1], ROW }, C.faint)
  shape.gameObject:AddComponent(UE.UI.Mask)
  local lean = ROW * SLOPE
  local art = kit.place(shape.transform, "phigrospp-phizone-art", UE.UI.RawImage, { (THUMB[1] - lean) / 2, ROW / 2 },
    { THUMB[1] + lean, (THUMB[1] + lean) * THUMB[2] / THUMB[1] }, { 0.5, 0.5 })
  art.color = { 1, 1, 1, 0 }
  local url = Z.thumbnail(chart)
  local function show()
    if not il2cpp.alive(art) then return end
    art.texture, art.color = textures[url], C.white
  end
  if not url then return end
  if textures[url] then return show() end
  phigrospp.fetch("GET", url, nil, function(status, body)
    if status ~= 200 then return end
    textures[url] = textures[url] or phigrospp.texture(body)
    show()
  end)
end

-- a check on a downloaded chart, Update when PhiZone has a newer file of it
local function mark(row, width)
  if row.mark then UE.Object.Destroy(row.mark.gameObject) end
  row.mark = UE.GameObject("phigrospp-phizone-mark"):AddComponent(UE.RectTransform)
  row.mark:SetParent(row.shape.transform, false)
  row.mark.anchorMin, row.mark.anchorMax, row.mark.pivot, row.mark.sizeDelta = { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 }
  local mine = have[row.chart.id]
  if not mine then return end
  if mine.fileChecksum == row.chart.fileChecksum then
    V.icon(row.mark, { width - 300, ROW / 2 }, 48, "check", C.green)
  else
    V.plate(row.mark, { width - 400, ROW / 2 + 20 }, { 150, 40 }, C.gold, 24, "Update", C.dark)
  end
end

local function marks()
  for _, row in ipairs(shown and shown.rows or {}) do
    if il2cpp.alive(row.shape) then mark(row, shown.list.width) end
  end
end

-- the chart from PhiZone into its folder behind a progress bar, the chapter made again with it
local function download(chart)
  local job, why = Z.download(chart, function(why) kit.close(why == nil, why) end)
  if not job then return toast(why) end
  local done, failed = kit.confirm({ title = chart.song.title, yes = false, no = "Cancel", progress = job.progress })
  if not done then
    if failed then return toast(failed) end
    return job.cancel()
  end
  have = Z.downloaded()
  changed = changed or scene() == "SongSelector"
  register()
  marks()
  toast(("%s is in the PhiZone chapter"):format(chart.song.title))
end

local function remove(chart)
  if not kit.confirm({ title = "Delete " .. chart.song.title, yes = "Delete", danger = true,
    message = "Its chart, song and cover are deleted from this device. Its records are kept." }) then return end
  Z.delete(chart.id)
  have = Z.downloaded()
  changed = changed or scene() == "SongSelector"
  register()
  marks()
end

local function play(chart)
  local id, level = "phizone-" .. chart.id, Z.level(have[chart.id])
  V.hide()
  if not changed then return phigrospp.play(id, level) end
  -- the open song list was made without the chart
  changed, playing = false, { id, level }
  UE.SceneManagement.SceneManager.LoadScene("SongSelector")
end

local function tapped(chart)
  local mine, choices = have[chart.id], {}
  if not mine or mine.fileChecksum ~= chart.fileChecksum then
    choices[1] = { icon = mine and UPDATE or DOWNLOAD, label = mine and "Update" or "Download", colour = C.green,
      value = download }
  end
  if mine then
    choices[#choices + 1] = { icon = "play", label = "Play", colour = C.green, value = play }
    choices[#choices + 1] = { icon = "trash-2", label = "Delete", colour = C.red, value = remove }
  end
  local chosen = kit.choose(chart.song.title, choices)
  if chosen then chosen(chart) end
end

local function row(l, chart)
  local y, width = #l.rows * STEP, l.list.width
  local shape = kit.bar(l.list.rows, "phigrospp-phizone-row", { -y * SLOPE, -y }, { width, ROW }, C.faint)
  thumbnail(shape.transform, chart)
  V.text(shape.transform, { 200, ROW / 2 + 14 }, 38, chart.song.title, C.white, 3, nil, width - 640)
  V.text(shape.transform, { 200, ROW / 2 - 24 }, 26, ("%s · %s"):format(Z.names(chart.song.authorName),
    Z.names(chart.authorName)), C.dim, 3, nil, width - 640)
  V.plate(shape.transform, { width - 230, ROW / 2 + 20 }, { 140, 40 }, C[Z.level(chart)] or C.AT, 24, plate(chart))
  V.tappable(shape, function() tapped(chart) end)
  local r = { chart = chart, shape = shape }
  mark(r, width)
  l.rows[#l.rows + 1] = r
end

-- the next page of the list, unless the filters changed meanwhile
local function load(l)
  local mine, y = asked, #l.rows * STEP
  l.loading = true
  -- in the middle while the list is empty, under its last row after
  local spinner = #l.rows == 0
    and kit.spinner(l.message.transform.parent, "phigrospp-phizone-spinner", { V.width / 2, V.height / 2 }, 96)
    or kit.spinner(l.list.rows, "phigrospp-phizone-spinner", { (l.list.width - y * SLOPE) / 2, -y - ROW / 2 }, 64)
  l.list.content.sizeDelta = { 0, y + STEP + 32 }
  coroutine.wrap(function()
    local answer = Z.list(filters, l.page + 1, have)
    if mine ~= asked or not il2cpp.alive(l.list.transform) then return end
    UE.Object.Destroy(spinner.gameObject)
    l.loading = false
    if not answer then
      l.list.content.sizeDelta = { 0, #l.rows * STEP + 32 }
      l.more = false -- nothing more is asked until the list starts again
      if #l.rows == 0 then l.message.text = "PhiZone can't be reached" else toast("PhiZone can't be reached") end
      return
    end
    l.page, l.more = l.page + 1, answer.more
    for _, chart in ipairs(answer.charts) do row(l, chart) end
    l.list.content.sizeDelta = { 0, #l.rows * STEP + 32 }
    l.message.text = #l.rows == 0 and not l.more and "No chart matches these filters" or ""
  end)()
end

-- the browser ------------------------------------------------------------------------------------------------------

local function close()
  V.hide()
  if changed then
    changed = false
    UE.SceneManagement.SceneManager.LoadScene("ChapterSelector")
  end
end

-- a tile of the filters asking for a text or a number
local function asking(icon, label, key, number)
  return { icon = kit.icon(icon), label = label, colour = C.white, on = function() return false end,
    note = function() return (filters[key] or "") ~= "" and tostring(filters[key]) or "Any" end,
    tap = function()
      local value = kit.ask(label, filters[key] or (number and 0 or ""))
      -- a number left at 0 or not a number is any
      if number then filters[key] = value ~= 0 and value or nil else filters[key] = value or filters[key] end
    end }
end

local function cycling(icon, label, key, names)
  return { icon = kit.icon(icon), label = label, colour = C.white, on = function() return false end,
    note = function() return names[filters[key]] end,
    tap = function() filters[key] = filters[key] % #names + 1 end }
end

local function edit()
  local before = summary()
  local cells = { asking(SEARCH, "Title", "title"), asking("users", "Charter", "charter"),
    asking("pencil", "Min difficulty", "min", true), asking("pencil", "Max difficulty", "max", true),
    { icon = kit.icon("badge-check"), label = "Ranked only", colour = C.gold, on = function() return filters.ranked end,
      note = function() return "" end, tap = function() filters.ranked = not filters.ranked end } }
  for _, name in ipairs(Z.LEVELS) do
    cells[#cells + 1] = { icon = kit.icon("check"), label = name, colour = C[name] or C.white,
      on = function() return filters.levels[name] == true end, note = function() return "" end,
      tap = function() filters.levels[name] = not filters.levels[name] or nil end }
  end
  local sorts = {}
  for i, sort in ipairs(Z.SORTS) do sorts[i] = sort[1] end
  cells[#cells + 1] = cycling("star", "Sort", "sort", sorts)
  cells[#cells + 1] = cycling("eye", "Show", "show", Z.SHOWS)
  cells[#cells + 1] = { icon = kit.icon("x"), label = "Reset", colour = C.white, on = function() return false end,
    note = function() return "" end, tap = function() filters = defaults() end }
  kit.confirm({ title = "Filters", yes = "Done", no = false, grid = { columns = 5, height = 190, cells = cells } })
  if summary() ~= before then
    asked = asked + 1
    browse()
  end
end

local function top()
  local line = summary()
  V.part("top", line, function(root)
    V.back(root, close)
    local wide = V.text(root, { 220, V.top }, 56, "PhiZone").preferredWidth
    V.text(root, { 260 + wide, V.top }, 32, line, C.dim, 3, nil, V.width - 680 - wide)
    V.action(root, { V.width - 360, V.top + 38 }, 300, "Filters", edit)
  end)
end

function browse()
  V.show("browse")
  top()
  V.part("list", asked, function(root)
    local l = { rows = {}, page = 0, more = true }
    l.list = kit.list(root, "phigrospp-phizone-list", { 0, 30 }, { V.width, V.top - 114 }, math.floor(V.width * 0.7))
    l.message = V.text(root, { V.width / 2, V.height / 2 }, 44, "", C.dim, 4, { 0.5, 0.5 }) -- MiddleCenter
    shown = l
    load(l)
  end)
end

on("update", function()
  local l = shown
  if V.shown() ~= "browse" or not l or l.loading or not l.more then return end
  if l.list.content.anchoredPosition.y > (#l.rows - MORE) * STEP - l.list.transform.rect.m_Height then load(l) end
end)

on("scene", function(name)
  if name == "ChapterSelector" then kit.shortcut(SEARCH, browse) end
  if name ~= "SongSelector" or CS.GameInformation.nowChapterCode ~= CODE then return end
  kit.sideButton(UE.Object.FindObjectOfType(CS.SongSelector).startButton, 2, kit.icon(SEARCH), browse)
  if playing then
    phigrospp.play(playing[1], playing[2])
    playing = nil
  end
end)
