-- fan charts: the community charts of PhiZone (phi.zone) and Phira (phira.moe) searched from the game as one list,
-- downloaded and converted on the device, then played as the songs of the chapter "Fan charts" after Legacy.
-- the chapter shows even when empty, it then opens the browser, as does a tab of the chapter screen and a button of
-- its song list. what a site is lives in phizone.lua and phira.lua only. a chart another player names by its file
-- (a room's, a friend's, a challenge's) and that the device lacks is offered from its site. the song list's Offset
-- shifts the chart picked in it, on top of the game's Chart Offset

local UE = CS.UnityEngine
local kit, S, L = phigrospp.ui, require("search"), require("library")
local C = kit.colours
local SLOPE = CS.SettingItemsManager.InverseSlope
local ROW, STEP, MORE = 96, 112, 6 -- a row's height, from a row to the next, rows left when the next page loads
local THUMB = 180 -- how wide a row's thumbnail is
local CODE = "FanCharts"
local PHIRA = 3 -- in S.SOURCES
local COVER = L.dir("phizone") .. "cover.jpg" -- the mod's, copied out of the bundle, whose paths File.Exists can't see
-- lucide's search, download, refresh-cw, globe and layers
local SEARCH = [[<circle cx="11" cy="11" r="8" /><path d="m21 21-4.34-4.34" />]]
local DOWNLOAD = [[<path d="M12 15V3" /><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" /><path d="m7 10 5 5 5-5" />]]
local UPDATE = [[<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8" /><path d="M21 3v5h-5" />
  <path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16" /><path d="M8 16H3v5" />]]
local GLOBE = [[<circle cx="12" cy="12" r="10" /><path d="M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20" />
  <path d="M2 12h20" />]]
local LAYERS = [[<path d="M12.83 2.18a2 2 0 0 0-1.66 0L2.6 6.08a1 1 0 0 0 0 1.83l8.58 3.91a2 2 0 0 0 1.66 0l8.58-3.9a1 1 0 0 0 0-1.83z" />
  <path d="M2 12a1 1 0 0 0 .58.91l8.6 3.91a2 2 0 0 0 1.65 0l8.58-3.9A1 1 0 0 0 22 12" />
  <path d="M2 17a1 1 0 0 0 .58.91l8.6 3.91a2 2 0 0 0 1.65 0l8.58-3.9A1 1 0 0 0 22 17" />]]

if not CS.System.IO.File.Exists(COVER) then phigrospp.write(COVER, phigrospp.read(phigrospp.dir() .. "cover.jpg")) end

local V = kit.view("phigrospp-fancharts")
local have = L.downloaded()
local function defaults()
  return { title = "", charter = "", levels = {}, ranked = false, sort = 1, show = 1, source = 1, division = 1 }
end
local filters = defaults()
local asked = 0 -- goes up as the filters change: a page asked before is dropped
local shown -- the list on screen: { list =, rows = { { chart =, mark = } }, feed =, loading = }
local changed -- a chart downloaded or deleted while the browser is over the song list, which can't add it
local browse

local function register()
  local songs = {}
  for _, chart in pairs(have) do songs[#songs + 1] = L.song(chart) end
  table.sort(songs, function(a, b) return a.title:lower() < b.title:lower() end)
  chapter{ code = CODE, title = "Fan charts", subtitle = "PhiZone and Phira", cover = COVER, after = "MainStoryLegacy",
    empty = function() browse() end, songs = songs }
end

register()

local function plate(chart)
  return ("%s %s"):format(chart.level, chart.difficulty == 0 and "?" or ("%g"):format(chart.difficulty))
end

-- what the filters let through, in a line
local function summary()
  local f, parts = filters, {}
  if f.title ~= "" then parts[#parts + 1] = ('"%s"'):format(f.title) end
  if f.charter ~= "" then parts[#parts + 1] = "by " .. f.charter end
  local levels = {}
  for _, name in ipairs(S.LEVELS) do levels[#levels + 1] = f.levels[name] and name or nil end
  if #levels > 0 then parts[#parts + 1] = table.concat(levels, " ") end
  if f.min and f.max then parts[#parts + 1] = ("%g to %g"):format(f.min, f.max)
  elseif f.min then parts[#parts + 1] = ("%g and above"):format(f.min)
  elseif f.max then parts[#parts + 1] = ("up to %g"):format(f.max) end
  if f.ranked then parts[#parts + 1] = "Ranked" end
  parts[#parts + 1] = S.SORTS[f.sort][1]
  if f.show ~= 1 then parts[#parts + 1] = S.SHOWS[f.show] end
  if f.source ~= 1 then parts[#parts + 1] = S.SOURCES[f.source] end
  if f.division ~= 1 then parts[#parts + 1] = S.DIVISIONS[f.division] end
  return table.concat(parts, " · ")
end

-- rows ------------------------------------------------------------------------------------------------------------

local textures = {} -- url -> Texture

-- a chart's thumbnail cut to the row's slant, once it's downloaded: it covers its place whatever its shape
local function thumbnail(parent, chart)
  local shape = kit.bar(parent, "phigrospp-fancharts-thumb", { 0, ROW }, { THUMB, ROW }, C.faint)
  shape.gameObject:AddComponent(UE.UI.Mask)
  local lean = ROW * SLOPE
  local art = kit.place(shape.transform, "phigrospp-fancharts-art", UE.UI.RawImage, { (THUMB - lean) / 2, ROW / 2 },
    { THUMB + lean, ROW }, { 0.5, 0.5 })
  art.color = { 1, 1, 1, 0 }
  local url = chart.thumbnail
  local function show()
    if not il2cpp.alive(art) then return end
    local texture = textures[url]
    local cover = math.max((THUMB + lean) / texture.width, ROW / texture.height)
    art.transform.sizeDelta = { texture.width * cover, texture.height * cover }
    art.texture, art.color = texture, C.white
  end
  if not url then return end
  if textures[url] then return show() end
  phigrospp.fetch("GET", url, nil, function(status, body)
    -- a webp is read by the system, where it can
    local picture = status == 200 and (chart.webp and phigrospp.webp(body) or not chart.webp and body)
    if not picture then return end
    textures[url] = textures[url] or phigrospp.texture(picture)
    show()
  end)
end

-- whether a downloaded chart is the one its site lists: its file changed, it was downloaded before fan charts had
-- leaderboards and has no hash to play on them with, or an older converter made it
local function current(mine, chart)
  return mine.version == chart.version and mine.hash ~= nil and mine.converter == L.CONVERTER
end

-- a check on a downloaded chart, Update when it's not the current one
local function mark(row, width)
  if row.mark then UE.Object.Destroy(row.mark.gameObject) end
  row.mark = kit.group(row.shape.transform, "phigrospp-fancharts-mark")
  local mine = have[row.chart.key]
  if not mine then return end
  if current(mine, row.chart) then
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

-- the chart from its site into its folder behind a progress bar, the chapter made again with it
local function download(chart)
  local job, why = L.download(chart, function(why) kit.close(why == nil, why) end)
  if not job then return toast(why) end
  local done, failed = kit.confirm({ title = chart.title, yes = false, no = "Cancel", progress = job.progress })
  if not done then
    if failed then return toast(failed) end
    return job.cancel()
  end
  have = L.downloaded()
  changed = changed or scene() == "SongSelector"
  register()
  marks()
  toast(("%s is in the Fan charts chapter"):format(chart.title))
  return true
end

local function remove(chart)
  if not kit.confirm({ title = "Delete " .. chart.title, yes = "Delete", danger = true,
    message = "Its chart, song and cover are deleted from this device. Its records are kept." }) then return end
  L.delete(have[chart.key])
  have = L.downloaded()
  changed = changed or scene() == "SongSelector"
  register()
  marks()
end

-- a Phira chart's .pez downloaded again for the editor, which makes a project of it (its "edit" event)
local function editCopy(chart)
  local pieces, why = L.SITES.phira.pieces(chart)
  if not pieces then return toast(why) end
  local request, status, body, cancelled
  coroutine.wrap(function()
    status, body = phigrospp.wait(function(back) request = phigrospp.fetch("GET", pieces[1], nil, back, 0) end)
    if not cancelled then kit.close(status == 200) end
  end)()
  local got = kit.confirm({ title = chart.title, yes = false, no = "Cancel", progress = function()
    local length = request and tonumber(request:GetResponseHeader("Content-Length"))
    return length and request.downloadedBytes / length or 0, "Downloading"
  end })
  if got then return phigrospp.emit("edit", body) end
  if status then return toast(("Phira answered %d"):format(status)) end
  cancelled = true
  request:Abort()
end

local function play(chart)
  local id, level = chart.key, have[chart.key].level
  V.hide()
  changed = false -- phigrospp.play makes a song list without the chart again
  phigrospp.play(id, level)
end

local function tapped(chart)
  local mine, choices = have[chart.key], {}
  if not mine or not current(mine, chart) then
    choices[1] = { icon = mine and UPDATE or DOWNLOAD, label = mine and "Update" or "Download", colour = C.green,
      value = download }
  end
  if mine then
    choices[#choices + 1] = { icon = "play", label = "Play", colour = C.green, value = play }
    if chart.site == "phira" then
      choices[#choices + 1] = { icon = "pencil", label = "Edit a copy", colour = C.white, value = editCopy }
    end
    choices[#choices + 1] = { icon = "trash-2", label = "Delete", colour = C.red, value = remove }
  end
  local chosen = kit.choose(chart.title, choices)
  if chosen then chosen(chart) end
end

local function row(l, chart)
  local y, width = #l.rows * STEP, l.list.width
  local shape = kit.bar(l.list.rows, "phigrospp-fancharts-row", { -y * SLOPE, -y }, { width, ROW }, C.faint)
  thumbnail(shape.transform, chart)
  V.text(shape.transform, { 200, ROW / 2 + 14 }, 38, chart.title, C.white, 3, nil, width - 640)
  V.text(shape.transform, { 200, ROW / 2 - 24 }, 26, ("%s · %s · %s"):format(chart.artist, chart.charter,
    L.SITES[chart.site].name), C.dim, 3, nil, width - 640)
  V.plate(shape.transform, { width - 230, ROW / 2 + 20 }, { 140, 40 }, C[chart.level] or C.AT, 24, plate(chart))
  V.tappable(shape, function() tapped(chart) end)
  local r = { chart = chart, shape = shape }
  mark(r, width)
  l.rows[#l.rows + 1] = r
end

-- the next rows of the list, unless the filters changed meanwhile. a site that can't be reached is told once, the
-- other's charts are listed all the same. a search that stopped goes further once its last row is tapped
local function load(l, further)
  local y = #l.rows * STEP
  l.loading = true
  -- in the middle while the list is empty, under its last row after
  local spinner = #l.rows == 0
    and kit.spinner(l.message.transform.parent, "phigrospp-fancharts-spinner", { V.width / 2, V.height / 2 }, 96)
    or kit.spinner(l.list.rows, "phigrospp-fancharts-spinner",
      { (l.list.width - ROW * SLOPE) / 2 - y * SLOPE, -y - ROW / 2 }, 64)
  l.list.content.sizeDelta = { 0, y + STEP + 32 }
  coroutine.wrap(function()
    local charts = l.feed.next(further)
    if not l.live() then return end
    UE.Object.Destroy(spinner.gameObject)
    l.loading = false
    for _, chart in ipairs(charts) do row(l, chart) end
    local bottom, stopped = #l.rows * STEP, not l.feed.more and l.feed.stopped
    l.list.content.sizeDelta = { 0, bottom + (stopped and STEP or 0) + 32 }
    if stopped then
      local keep = V.plate(l.list.rows, { -bottom * SLOPE, -bottom }, { l.list.width, ROW }, C.faint, 32,
        ("The search stopped after %d charts, tap to keep searching"):format(stopped))
      V.tappable(keep, function()
        UE.Object.Destroy(keep.gameObject)
        load(l, true)
      end)
    end
    local down = l.feed.down[1] and table.concat(l.feed.down, " and ") .. " can't be reached"
    local empty = #l.rows == 0 and not l.feed.more and not stopped
    l.message.text = empty and (down or "No chart matches these filters") or ""
    if down and not empty and #l.feed.down > l.told then toast(down) end
    l.told = #l.feed.down
  end)()
end

-- the browser ------------------------------------------------------------------------------------------------------

-- the song list is made again with the charts downloaded or deleted over it, left as Back does once none is left
local function close()
  V.hide()
  if not changed then return end
  changed = false
  if next(have) then return UE.SceneManagement.SceneManager.LoadScene("SongSelector") end
  UE.Object.FindObjectOfType(CS.SongSelector):Back()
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

-- a tile going through names, those offered(i) lets through when given
local function cycling(icon, label, key, names, offered)
  return { icon = kit.icon(icon), label = label, colour = C.white, on = function() return false end,
    note = function() return names[filters[key]] end,
    tap = function()
      repeat filters[key] = filters[key] % #names + 1 until not offered or offered(filters[key])
    end }
end

-- a sort only one site knows is offered when its charts alone are listed
local function sortable(i)
  local site = S.SORTS[i][3]
  return not site or site == S.SOURCES[filters.source]:lower()
end

local function edit()
  local before = summary()
  local cells = { asking(SEARCH, "Title", "title"), asking("users", "Charter", "charter"),
    asking("pencil", "Min difficulty", "min", true), asking("pencil", "Max difficulty", "max", true),
    { icon = kit.icon("badge-check"), label = "Ranked only", colour = C.gold, on = function() return filters.ranked end,
      note = function() return "" end, tap = function() filters.ranked = not filters.ranked end } }
  for _, name in ipairs(S.LEVELS) do
    cells[#cells + 1] = { icon = kit.icon("check"), label = name, colour = C[name] or C.white,
      on = function() return filters.levels[name] == true end, note = function() return "" end,
      tap = function() filters.levels[name] = not filters.levels[name] or nil end }
  end
  local sorts = {}
  for i, sort in ipairs(S.SORTS) do sorts[i] = sort[1] end
  cells[#cells + 1] = cycling("star", "Sort", "sort", sorts, sortable)
  cells[#cells + 1] = cycling("eye", "Show", "show", S.SHOWS)
  -- a division other than Regular lists Phira's charts alone, as another source lists the regular ones
  local division = cycling(LAYERS, "Division", "division", S.DIVISIONS)
  local source = cycling(GLOBE, "Source", "source", S.SOURCES)
  local divide, pick = division.tap, source.tap
  function division.tap()
    divide()
    if filters.division ~= 1 then filters.source = PHIRA end
    if not sortable(filters.sort) then filters.sort = 1 end
  end
  function source.tap()
    pick()
    if filters.source ~= PHIRA then filters.division = 1 end
    if not sortable(filters.sort) then filters.sort = 1 end
  end
  cells[#cells + 1] = division
  cells[#cells + 1] = source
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
    local wide = V.text(root, { 220, V.top }, 56, "Fan charts").preferredWidth
    V.text(root, { 260 + wide, V.top }, 32, line, C.dim, 3, nil, V.width - 680 - wide)
    V.action(root, { V.width - 360, V.top + 38 }, 300, "Filters", edit)
  end)
end

function browse()
  V.show("browse")
  top()
  V.part("list", asked, function(root)
    local l, mine = { rows = {}, told = 0 }, asked
    function l.live() return mine == asked and il2cpp.alive(l.list.transform) end
    l.feed = S.search(filters, have, l.live)
    l.list = kit.list(root, "phigrospp-fancharts-list", { 0, 30 }, { V.width, V.top - 114 }, math.floor(V.width * 0.7))
    l.message = V.text(root, { V.width / 2, V.height / 2 }, 44, "", C.dim, 4, { 0.5, 0.5 }) -- MiddleCenter
    shown = l
    load(l)
  end)
end

on("update", function()
  local l = shown
  if V.shown() ~= "browse" or not l or l.loading or not l.feed.more then return end
  if l.list.content.anchoredPosition.y > (#l.rows - MORE) * STEP - l.list.transform.rect.m_Height then load(l) end
end)

-- the offset (ms) the chart picked in the song list is played with
local function retime()
  local chart = have[phigrospp.selected()]
  local ms = kit.ask("Offset in ms", chart.offset)
  if ms then L.retime(chart, ms) end
end

on("scene", function(name)
  if name == "ChapterSelector" then kit.shortcut(SEARCH, browse) end
  if name ~= "SongSelector" or CS.GameInformation.nowChapterCode ~= CODE then return end
  kit.barButton(SEARCH, "Search", browse)
  -- a chart deleted from the browser over the song list is still in it
  local function offset()
    local chart = have[phigrospp.selected()]
    return chart and chart.offset or 0
  end
  kit.switch(function()
    return offset() == 0 and "Offset" or ("Offset (%g ms)"):format(offset())
  end, function() return offset() ~= 0 end, retime)
end)

-- the level's offset is the chart's and the game's Chart Offset, read by ProgressControl once the song is loaded
on("song", function(song)
  local chart = have[song.id]
  if not chart or chart.offset == 0 then return end
  local info = UE.Object.FindObjectOfType(CS.LevelControl).levelInformation
  info.offset = info.offset + chart.offset / 1000
end)

-- a chart an older converter made may show wrong (lines it hides, notes it moves): Play, a room, a friend's play or a
-- challenge offers to update it first. one played as it is isn't asked about again until the game restarts
local asIs = {}
local function stale(mine)
  if not mine or mine.converter == L.CONVERTER or asIs[mine.key] then return false end
  asIs[mine.key] = not kit.confirm({ title = mine.title, yes = "Update", no = "Play anyway",
    message = "This chart was converted by an older Phigros++ and may show wrong. Update it?" })
  return not asIs[mine.key]
end

local function missing(source)
  toast(("%s doesn't have this chart any more, or can't be reached"):format(source.name))
end

hook(CS.SongSelector, "NormalStart", {
  skip = function(selector)
    local mine = have[phigrospp.selected()]
    if not mine or mine.converter == L.CONVERTER or asIs[mine.key] then return false end
    coroutine.wrap(function()
      if not stale(mine) then
        if il2cpp.alive(selector) then selector:NormalStart() end
        return
      end
      local source = L.SITES[mine.site]
      local entry = source.one(mine.id)
      if not entry then return missing(source) end
      if download(entry) then play(entry) end
    end)()
    return true
  end,
})

-- a chart another player named (a room's, a friend's play, a challenge) that this device lacks, has another file of
-- or has from an older converter: found on its site and downloaded once the player agrees. the id is theirs, so it's
-- checked before it's asked
phigrospp.charts.getter(function(id, _, hash)
  local site, chart = id:match("^(%l+)%-(.+)$")
  local source = L.SITES[site]
  if not source or not chart:find(source.ID) then return end
  local mine = have[id]
  local same = mine ~= nil and mine.hash == hash
  if same and not stale(mine) then return end
  local entry = source.one(chart)
  if not entry then return missing(source) end
  if not same and not kit.confirm({ title = entry.title, yes = mine and "Update" or "Download",
    message = (mine and "This device has another version of this chart. Update it from %s?"
      or "This chart isn't on this device. Download it from %s?"):format(source.name) }) then return end
  if download(entry) and have[entry.key].hash ~= hash then
    toast(("%s has another version of this chart than the one asked for"):format(source.name))
  end
end)
