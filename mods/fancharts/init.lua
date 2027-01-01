-- fan charts: the community charts of PhiZone (phi.zone) and Phira (phira.moe) searched from the game as one list,
-- downloaded and converted on the device, then played as the songs of the chapter "Fan charts" after Legacy.
-- the chapter shows even when empty, it then opens the browser, as does a tab of the chapter screen and a button of
-- its song list. what a site is lives in phizone.lua and phira.lua only. a chart another player names by its file
-- (a room's, a friend's, a challenge's) and that the device lacks is offered from its site. the song list's Offset
-- shifts the chart picked in it, on top of the game's Chart Offset

local UE = CS.UnityEngine
local kit, S, L, P, open = phigrospp.ui, require("search"), require("library"), require("pictures"), require("page")
local C = kit.colours
local SLOPE = CS.SettingItemsManager.InverseSlope
local CARD, TITLE = 420, 84 -- about how wide a chart's card is, and how high its title
local CODE = "FanCharts"
local PHIRA = 3 -- in S.SOURCES
local COVER = L.dir("phizone") .. "cover.jpg" -- the mod's, copied out of the bundle, whose paths File.Exists can't see

if not CS.System.IO.File.Exists(COVER) then phigrospp.write(COVER, phigrospp.read(phigrospp.dir() .. "cover.jpg")) end

local V = kit.view("phigrospp-fancharts")
local have = L.downloaded()
local function defaults()
  return { title = "", charter = "", levels = {}, ranked = false, sort = 1, show = 1, source = 1, division = 1 }
end
local filters = defaults()
local asked = 0 -- goes up as the filters change: the list is made again
local drawn = {} -- the wall's cards: { root =, chart =, high =, mark = }
local page -- the chart opened over the wall (page.lua)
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

-- the wall --------------------------------------------------------------------------------------------------------

-- whether a downloaded chart is the one its site lists: its file changed, it was downloaded before fan charts had
-- leaderboards and has no hash to play on them with, or an older converter made it
local function current(mine, chart)
  return mine.version == chart.version and mine.hash ~= nil and mine.converter == L.CONVERTER
end

-- a check in the corner of a downloaded chart, Update when it's not the current one
local function mark(card)
  if card.mark then UE.Object.Destroy(card.mark.gameObject) end
  card.mark = kit.group(card.root, "phigrospp-fancharts-mark")
  local mine = have[card.chart.key]
  if not mine then return end
  if current(mine, card.chart) then
    kit.bar(card.mark, "phigrospp-fancharts-have", { 0, card.high }, { 56, 40 }, C.green)
    V.icon(card.mark, { 9, card.high - 20 }, 30, "check", C.dark)
  else
    V.plate(card.mark, { 0, card.high }, { 130, 40 }, C.gold, 24, "Update", C.dark)
  end
end

-- what's downloaded changed: the cards say so, and the chart opened over them
local function marks()
  for _, card in ipairs(drawn) do
    if il2cpp.alive(card.root) then mark(card) end
  end
  if page then page.draw() end
end

-- the chart from its site into its folder behind a progress bar, the chapter made again with it
local function download(chart)
  local box = { title = chart.title, yes = false, no = "Cancel" }
  local job, why = L.download(chart, function(why) box.close(why == nil, why) end)
  if not job then return toast(why) end
  box.progress = job.progress
  local done, failed = kit.confirm(box)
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
  local request, status, body
  local box = { title = chart.title, yes = false, no = "Cancel", progress = function()
    local length = request and tonumber(request:GetResponseHeader("Content-Length"))
    return length and request.downloadedBytes / length or 0, "Downloading"
  end }
  coroutine.wrap(function()
    status, body = phigrospp.wait(function(back) request = phigrospp.fetch("GET", pieces[1], nil, back, 0) end)
    box.close(status == 200)
  end)()
  if kit.confirm(box) then return phigrospp.emit("edit", body) end
  if status then return toast(("Phira answered %d"):format(status)) end
  request:Abort()
end

-- the pictures go once the browser doesn't show any more, slid out or gone with its scene
local function free()
  if V.shown() then return end
  if page then page.close() end
  P.free()
end

local freeing
local function hide()
  V.hide()
  if freeing then freeing() end
  freeing = after(0.5, free) -- longer than it slides out for
end

local function play(chart)
  local id, level = chart.key, have[chart.key].level
  if page then page.close() end
  hide()
  changed = false -- phigrospp.play makes a song list without the chart again
  phigrospp.play(id, level)
end

-- what can be done with a chart, as the buttons of its page from the right
local function actions(chart)
  local mine = have[chart.key]
  if not mine then return { { "Download", download, C.green } } end
  local buttons = { { "Play", play, C.green } }
  if not current(mine, chart) then buttons = { { "Update", download, C.green }, { "Play", play } } end
  if chart.site == "phira" then buttons[#buttons + 1] = { "Edit a copy", editCopy } end
  buttons[#buttons + 1] = { "Delete", remove }
  return buttons
end

local function tapped(chart)
  local charts, at = {}, nil
  for i, card in ipairs(drawn) do
    charts[i] = card.chart
    if card.chart == chart then at = i end
  end
  page = open(V, charts, at, plate, actions, function() return have end)
end

-- a chart's illustration under its title, its level in a corner
local function draw(root, chart, wide, shape)
  local high = shape.transform.sizeDelta.y
  P.bar(root, { 0, high }, { wide, high }, chart)
  kit.bar(root, "phigrospp-fancharts-title", { (TITLE - high) * SLOPE, TITLE }, { wide, TITLE }, { 0, 0, 0, 0.65 })
  local left = (TITLE - high) * SLOPE
  V.text(root, { left + 12, 56 }, 30, chart.title, C.white, 3, nil, wide - 40)
  V.text(root, { left + 4, 22 }, 22, chart.charter, { 1, 1, 1, 0.7 }, 3, nil, wide - 40)
  V.plate(root, { wide - 124, high }, { 124, 40 }, C[chart.level], 24, plate(chart))
  local card = { root = root, chart = chart, high = high }
  mark(card)
  drawn[#drawn + 1] = card
end

-- the browser ------------------------------------------------------------------------------------------------------

-- the song list is made again with the charts downloaded or deleted over it, left as Back does once none is left
local function close()
  hide()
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

-- the list made again
local function again()
  asked = asked + 1
  browse()
end

local function edit()
  local before = summary()
  local cells = { asking("search", "Title", "title"), asking("users", "Charter", "charter"),
    asking("pencil", "Min difficulty", "min", true), asking("pencil", "Max difficulty", "max", true),
    { icon = kit.icon("badge-check"), label = "Ranked only", colour = C.gold, on = function() return filters.ranked end,
      note = function() return "" end, tap = function() filters.ranked = not filters.ranked end } }
  for _, name in ipairs(S.LEVELS) do
    cells[#cells + 1] = { icon = kit.icon("check"), label = name, colour = name == "AT" and { 0.62, 0.62, 0.7, 1 } or C[name],
      on = function() return filters.levels[name] == true end, note = function() return "" end,
      tap = function() filters.levels[name] = not filters.levels[name] or nil end }
  end
  local sorts = {}
  for i, sort in ipairs(S.SORTS) do sorts[i] = sort[1] end
  cells[#cells + 1] = cycling("star", "Sort", "sort", sorts, sortable)
  cells[#cells + 1] = cycling("eye", "Show", "show", S.SHOWS)
  -- a division other than Regular lists Phira's charts alone, as another source lists the regular ones
  local division = cycling("layers", "Division", "division", S.DIVISIONS)
  local source = cycling("globe", "Source", "source", S.SOURCES)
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
  if summary() ~= before then again() end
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
    local mine = asked
    local feed = S.search(filters, have, function() return mine == asked and il2cpp.alive(root) end)
    drawn = {}
    local action = { label = "Filters", tap = edit } -- of a wall without any chart
    -- the wall leans, its lines go left as they go down the screen
    local wide = V.width - V.top * SLOPE - V.left
    local columns = math.max(3, math.floor(wide / CARD + 0.5))
    V.rows(root, { width = wide, columns = columns, height = math.floor(wide / columns * 0.5625),
      empty = "No chart matches these filters", icon = "search", action = action,
      row = draw, tap = tapped,
      more = function(_, further)
        local charts = feed.next(further)
        if feed.down[1] then action.label, action.tap = "Try again", again end
        return charts, feed.more or feed.stopped
          and ("The search stopped after %d charts, tap to keep searching"):format(feed.stopped),
          feed.down[1] and table.concat(feed.down, " and ") .. " can't be reached"
      end })
  end)
end

-- the offset (ms) the chart picked in the song list is played with
local function retime()
  local chart = have[phigrospp.selected()]
  local ms = kit.ask("Offset in ms", chart.offset)
  if ms then L.retime(chart, ms) end
end

on("scene", function(name)
  free()
  if name == "ChapterSelector" then kit.shortcut("search", browse) end
  if name ~= "SongSelector" or CS.GameInformation.nowChapterCode ~= CODE then return end
  kit.barButton("search", "Search", browse)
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

-- for the result screen (mods/results): the fan chart of a song's id, nil for any other song
return { chart = function(id) return have[id] end, retime = L.retime }
