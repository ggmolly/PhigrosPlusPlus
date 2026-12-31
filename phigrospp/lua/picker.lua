-- the replays of a chart: a clock next to the song list's play button slides in a page made like the song list, with
-- the player's replays and the chart's top 50 on phigros.tools where the songs are (date, time, accuracy and grade)
-- and the chosen one's result on the right. its play button watches the replay, the bin left of it deletes one of the
-- player's, the buttons mods add (phigrospp.replay.action) go left of it. checkboxes in the top bar show only the
-- player's, or the plays with modifiers: those have their own top 50, by the total their modifiers give. the result
-- screen of a play has a button watching its replay

local UE = CS.UnityEngine
local replay, kit, find, modifiers = phigrospp.replay, phigrospp.ui, phigrospp.find, phigrospp.modifiers
local SORTS = { "date", "score", "accuracy" }
local SORT_NAMES = { date = "Date", score = "Score", accuracy = "Accuracy" }
-- the result screen's numbers: the judgements over the bottom of the cover, the rest in the record panel's difficulty
-- buttons (the chart's difficulty is in the selected row already)
local JUDGEMENTS = { { "perfect", "Perfect" }, { "good", "Good" }, { "bad", "Bad" }, { "miss", "Miss" } }
local BUTTONS = { { "EZ", "maxcombo", "Max Combo" }, { "HD", "early", "Early" }, { "IN", "late", "Late" } }
local BUTTON_WIDTH = 125 -- room for 4 digits (a difficulty button holds 2) that still leaves the score its place
local PHI_LIFT = 0.2 -- φ hangs below the line in the game's font, onto the difficulty under it
local RESULT_GAP, RESULT_PAD = 24, 36 -- between the result screen's buttons, and around their texts

local selector, clock, loading
local locked, playable -- the song list's lock, and whether the clock shows
local sort, descending, onlyMine = "date", true, false
local modded -- whether the page lists the plays with modifiers, or the ones without

local chart = phigrospp.selected

local actions = {} -- what mods do with the player's own replays: { icon =, fn = }

-- a button of the replays' page for the player's own replays, left of its bin: fn(header, entry) gets the chosen one's
function replay.action(icon, fn) actions[#actions + 1] = { icon = icon, fn = fn } end

-- what a play counts for: its score, times what its modifiers give
local function total(h) return modifiers.total(h.score, h.mods) end

local function sorted(list)
  table.sort(list, function(a, b)
    local x, y = a.header[sort], b.header[sort]
    if sort == "score" then x, y = total(a.header), total(b.header) end
    if x == y then x, y = a.header.date, b.header.date end
    if descending then return x > y end
    return x < y
  end)
  return list
end

-- a play phigros.tools tells of, its replay not on the device yet
local function told(play, player, mine, roles)
  return { header = { date = play.date // 1000, score = play.score, accuracy = play.accuracy, mods = play.mods },
    fc = play.fc, player = player, mine = mine, roles = roles, sha = play.replay,
    modded = modifiers.ranked(play.mods) ~= 0 }
end

-- the player's own replays phigros.tools has and the device doesn't, as after installing the game again
local function lost(id, difficulty)
  local me, list = phigrospp.tag(), {}
  if not me then return list end
  local source = phigrospp.charts.source(id, difficulty)
  local status, body = phigrospp.signed("POST", "/api/replays/mine",
    phigrospp.json.encode(source and { file = source.hash } or { id = id, level = difficulty }))
  if status ~= 200 then return list end
  for _, play in ipairs(phigrospp.json.decode(body)) do
    if not replay.known(id, difficulty, play.date // 1000) then list[#list + 1] = told(play, me, true) end
  end
  return list
end

-- the chart's top 50 with a verified replay on phigros.tools, played with modifiers or without, and not the player's
-- own (lost() has them). returns the entries and whether phigros.tools was reached. a fan chart's leaderboard may hold
-- plays of another file of it, which this one's notes can't replay
local function online(id, difficulty, with)
  local source = phigrospp.charts.source(id, difficulty)
  local song = id:gsub("%.0$", ""):gsub("[^%w%.%-_]", function(c) return ("%%%02X"):format(c:byte()) end)
  local board = with and "mods" or "verified"
  local url = source and ("/api/fancharts/%s%s"):format(source.hash, with and "?mods=1" or "")
    or ("/api/charts/%s/%s?%s=1"):format(song, difficulty, board)
  local status, body = phigrospp.request("GET", url)
  if status ~= 200 then return {}, false end
  local list, me = {}, phigrospp.tag()
  for _, play in ipairs(phigrospp.json.decode(body).plays) do
    local player = ("%s#%04d"):format(play.player.name, play.player.number)
    if player ~= me and (not source or play.file == source.hash) then
      list[#list + 1] = told(play, player, nil, play.player.roles)
    end
  end
  return list, true
end

-- the record panel under the cover shows the replay's result, the result screen's numbers go under it (those of
-- another player's replay once it's downloaded)
-- the score, accuracy and grade of a record panel (SongCoverPanel's, on the page or the song list)
local function record(info)
  local normal = find(info, "RecordInfo/Normal")
  return { score = find(normal, "Score"):GetComponent(UE.UI.Text), acc = find(normal, "acc"):GetComponent(UE.UI.Text),
    rating = find(normal, "Ratings"):GetComponent(CS.RatingDisplayController) }
end

-- the grade is the score's, whatever its modifiers make of it
local function showScore(r, entry)
  local h = entry.header
  r.score.text, r.acc.text = ("%07d"):format(total(h)), ("%.2f%%"):format(h.accuracy)
  r.rating:SetRatingWithScore(h.score, entry.fc)
end

local function result(s, entry)
  local h = entry.header
  showScore(s.record, entry)
  if s.strip then UE.Object.Destroy(s.strip.gameObject) end
  local score = s.record.score.transform
  s.strip = modifiers.strip(score, h.mods, { 0, score.rect.m_Height + 8 }, 40, { 0, 0 })
  for _, stat in ipairs(s.stats) do stat.value.text = h[stat.key] and tostring(h[stat.key]) or "-" end
end

-- the page closed, or the song list left
local function gone(s) return s.page.closing or not il2cpp.alive(s.own) end

-- a replay of phigros.tools downloads when its row is chosen, one at a time: the row chosen meanwhile goes next
local function download(s)
  local entry = s.selected
  if s.downloading or entry.path or entry.failed then return end
  s.downloading = true
  replay.download(entry.sha, function(path, why)
    s.downloading = false
    if path then
      entry.path, entry.header = path, phigrospp.replayfile.header(phigrospp.read(path))
    else
      entry.failed = why
    end
    if gone(s) then return end
    if s.selected == entry then
      result(s, entry)
      s.buttons()
    end
    download(s)
  end)
end

-- a piece of the panel, placed from the cover's centre
local function centred(component)
  component.transform.anchorMin, component.transform.anchorMax = { 0.5, 0.5 }, { 0.5, 0.5 }
  return component
end

-- inside the cover's slanted mask, over a shade darkening its bottom
local function judgements(cover, font, stats)
  local size = cover.sizeDelta
  local bottom = -size.y / 2
  local shade = centred(kit.rect(cover, "phigrospp-stats-shade", { 0, bottom + 140 }, { size.x, 280 },
    { 0, 0, 0, 0.85 }, { 0.5, 0.5 }))
  shade.sprite = phigrospp.sprite(32, function(_, y) return y / 16 end) -- opaque in its bottom half
  local step = 170
  for i, stat in ipairs(JUDGEMENTS) do
    local x = (i - (#JUDGEMENTS + 1) / 2) * step - 70 -- the bottom edge leans left
    local value = centred(kit.text(cover, "phigrospp-stat", font, { x, bottom + 78 }, { 0, 0 }, 42, 4, { 0.5, 0.5 }))
    local name = centred(kit.text(cover, "phigrospp-stat-name", font, { x, bottom + 38 }, { 0, 0 }, 22, 4,
      { 0.5, 0.5 }))
    name.text, name.color = stat[2], { 1, 1, 1, 0.7 }
    stats[#stats + 1] = { key = stat[1], value = value }
  end
end

-- a checkbox made of the top bar's Random button, ticked while get() says so. returns what draws its tick again
local function checkbox(button, label, get, tap)
  local text = find(button, "Text")
  UE.Object.Destroy(text:GetComponent(UE.UI.MultiLanguageFromTextBase)) -- it would translate the text back
  text:GetComponent(UE.UI.Text).text = label
  local icon = find(button, "Icon")
  icon.sizeDelta = { 34, 34 }
  local box = icon:GetComponent(UE.UI.Image)
  local function tick() box.sprite = kit.icon(get() and "square-check" or "square") end
  tick()
  phigrospp.click(button:GetComponent(UE.UI.Button), tap)
  return tick
end

-- the top bar keeps its sort and direction, its Random button becomes the checkboxes, the other buttons go
local function topBar(page, s)
  local bar = page:part("topbar").transform
  local own = find(bar, "Random")
  own.anchoredPosition = find(bar, "Setting").anchoredPosition
  for _, name in ipairs({ "Setting", "Image", "ToggleSimulate" }) do UE.Object.Destroy(find(bar, name).gameObject) end
  local with = UE.Object.Instantiate(own.gameObject, bar, false).transform
  with.anchoredPosition = { own.anchoredPosition.x - own.rect.m_Width - 24, own.anchoredPosition.y }
  local tick
  tick = checkbox(own, "Only mine", function() return onlyMine end, function()
    onlyMine = not onlyMine
    tick()
    s.refill()
  end)
  s.tick = checkbox(with, "With modifiers", function() return modded end, function() s.switch() end)
  s.own = own.gameObject
  local label, arrow = find(bar, "SortType/SortTypeText"):GetComponent(UE.UI.Text), find(bar, "SortDirection/Icon")
  local function show()
    label.text, arrow.localScale = SORT_NAMES[sort], { 1, descending and 1 or -1, 1 }
  end
  show()
  phigrospp.click(find(bar, "SortType"):GetComponent(UE.UI.Button), function()
    for i, key in ipairs(SORTS) do
      if key == sort then
        sort = SORTS[i % #SORTS + 1]
        break
      end
    end
    show()
    s.refill()
  end)
  phigrospp.click(find(bar, "SortDirection"):GetComponent(UE.UI.Button), function()
    descending = not descending
    show()
    s.refill()
  end)
end

-- the record panel without the song list's unlock and shop, its difficulty buttons showing numbers
local function infoPanel(page, s)
  local info = page:part("info").transform
  for _, name in ipairs({ "UnlockInfo", "ShopInfo", "Mirror", "RecordInfo/ChallengeMode", "SelectedLevel", "LevelBar/AT" }) do
    UE.Object.Destroy(find(info, name).gameObject)
  end
  local bar = find(info, "LevelBar")
  UE.Object.Destroy(bar:GetComponent(CS.LevelBarController))
  bar.sizeDelta = { BUTTON_WIDTH * #BUTTONS + 6, bar.sizeDelta.y }
  for i, stat in ipairs(BUTTONS) do
    local button = find(bar, stat[1])
    button.gameObject:SetActive(true)
    button.anchoredPosition = { BUTTON_WIDTH * (i - 0.5), button.anchoredPosition.y }
    local label = find(button, "LevelText"):GetComponent(UE.UI.Text)
    label.text, label.horizontalOverflow = stat[3], 1 -- Overflow
    local value = find(button, "Difficulty"):GetComponent(UE.UI.Text)
    value.horizontalOverflow = 1
    s.stats[#s.stats + 1] = { key = stat[2], value = value }
  end
  s.record = record(info)
end

-- the page over the song list with entries { header =, fc =, player =, path = (once on the device), mine = true for
-- the player's, sha = for one of phigros.tools }. returns its state, entries added later show with s.refill()
local function show(id, difficulty, entries, with)
  modded = with
  local page = kit.page()
  local s = { stats = {}, page = page, entries = entries, with = with, asked = { [with] = true } }
  local shown -- the entries listed, sorted
  local levelY -- where the game puts the selected row's level, the grade replacing it moves up from there when it's φ
  local bin, own -- the bin and the actions, shown for the player's replays
  local rows = {
    row = function(row, i)
      local entry = shown[i]
      row.songName.text, row.difficulty.text = os.date("%Y-%m-%d  %H:%M", entry.header.date), ""
      row:SetRatingWithScore(entry.header.score, entry.fc)
    end,
    selected = function(row, i)
      local entry = shown[i]
      local h = entry.header
      row.songName.text = os.date("%Y-%m-%d  %H:%M", h.date)
      local about = { ("%.2f%%"):format(h.accuracy) }
      if entry.player then table.insert(about, 1, entry.player) end
      if h.mods ~= 0 then about[#about + 1] = modifiers.names(h.mods) end
      row.artist.text = table.concat(about, "  ·  ")
      if s.roles then UE.Object.Destroy(s.roles.gameObject) end
      local line = row.artist.transform
      s.roles = kit.roles(line, "phigrospp-roles", row.artist.font,
        { row.artist.preferredWidth + 20, line.rect.m_Height / 2 }, 34, entry.roles)
      local rank = grade(h.score, entry.fc)
      row.level.text, row.levelText.text = rank, difficulty
      local t = row.level.transform
      levelY = levelY or t.anchoredPosition.y
      t.anchoredPosition = { t.anchoredPosition.x, levelY + (rank == "φ" and row.level.fontSize * PHI_LIFT or 0) }
    end,
    select = function(i)
      s.selected = shown[i]
      result(s, s.selected)
      s.buttons()
      download(s)
    end,
  }
  -- they take a whole header, which one of phigros.tools has once downloaded
  function s.buttons()
    for _, button in ipairs(own) do button:SetActive(s.selected.mine == true and s.selected.path ~= nil) end
  end
  -- with none of the player's replays, or only theirs, the checkbox would change nothing
  function s.refill()
    local mine, all = 0, 0
    for _, entry in ipairs(entries) do
      if entry.modded == modded then mine, all = mine + (entry.mine and 1 or 0), all + 1 end
    end
    s.own:SetActive(mine > 0 and mine < all)
    shown = {}
    for _, entry in ipairs(entries) do
      if entry.modded == modded and (entry.mine or not onlyMine or mine == 0) then shown[#shown + 1] = entry end
    end
    rows.count = #sorted(shown)
    page:list(rows)
  end

  -- the plays with modifiers, or back to the ones without: phigros.tools is asked for them the first time, and a
  -- side with nothing to list isn't shown
  function s.switch()
    local to = not modded
    local function turn()
      local any = false
      for _, entry in ipairs(entries) do any = any or entry.modded == to end
      if not any then
        return toast(s.asked[to] and ("No replays %s modifiers of this chart yet"):format(to and "with" or "without")
          or "phigros.tools can't be reached")
      end
      modded = to
      s.tick()
      s.refill()
    end
    if s.asked[to] then return turn() end
    s.asked[to] = true -- a second tap doesn't ask twice
    coroutine.wrap(function()
      local list, reached = online(id, difficulty, to)
      if gone(s) then return end
      s.asked[to] = reached -- asked again by the next tap
      table.move(list, 1, #list, #entries + 1, entries)
      turn()
    end)()
  end

  page:part("shadows")
  page:part("background") -- dims the list
  local cover = page:part("cover").transform
  infoPanel(page, s)
  topBar(page, s)
  page:back()
  -- the song list shows during the game's start transition, with the replay's score instead of the player's record
  -- (the song list reloads after the song)
  local function watch(entry)
    showScore(record(find(selector.topBar.parent, "SongCoverPanel")), entry)
    page:remove()
    replay.watch(entry.path, entry.player)
  end
  local play = page:play(function()
    local entry = s.selected
    if entry.path then return watch(entry) end
    replay.download(entry.sha, function(path, why)
      if gone(s) then return end
      if not path then return toast(why) end
      entry.path = path
      watch(entry)
    end)
  end)
  bin = kit.sideButton(play, 1, kit.icon("trash-2"), function()
    local entry = s.selected
    local h = entry.header
    if not kit.confirm({ title = "Delete replay", yes = "Delete", danger = true,
      message = ("The replay of %s, %07d, can't be brought back."):format(os.date("%Y-%m-%d %H:%M", h.date), total(h)) })
    then return end
    replay.delete(id, difficulty, h.date)
    for i, e in ipairs(entries) do
      if e == entry then table.remove(entries, i) end
    end
    if #entries == 0 then return page:close() end
    s.refill()
  end)
  bin:GetComponent(CS.Lean.Gui.LeanPolygon).color = kit.danger
  find(bin.transform, "phigrospp-icon"):GetComponent(UE.UI.Image).color = { 1, 1, 1, 1 }
  own = { bin }
  for i, action in ipairs(actions) do
    own[i + 1] = kit.sideButton(play, i + 1, kit.icon(action.icon), function()
      action.fn(s.selected.header, s.selected)
    end)
  end
  judgements(cover, selector.songName.font, s.stats)
  s.refill()
  return s
end

-- the replays on the device show at once, then join the player's others and the top 50 as phigros.tools answers. with
-- none on the device, the page waits for them. it opens on the plays without modifiers, unless there are only ones with
local function open(id, difficulty)
  local s
  local function add(list)
    if #list == 0 then return end
    if s then
      if gone(s) then return end
      table.move(list, 1, #list, #s.entries + 1, s.entries)
      return s.refill()
    end
    -- the song list was left meanwhile, or its song starts
    if not selector or kit.paging() or selector.onStart then return end
    local with = true
    for _, entry in ipairs(list) do with = with and entry.modded end
    loading = false
    s = show(id, difficulty, list, with)
  end
  local entries = {}
  for _, r in ipairs(replay.list(id, difficulty)) do
    entries[#entries + 1] = { header = r.header, fc = r.header.bad + r.header.miss == 0, player = phigrospp.tag(),
      path = r.path, mine = true, modded = modifiers.ranked(r.header.mods) ~= 0 }
  end
  add(entries)
  -- phigros.tools only keeps replays of the game's own charts and of fan charts
  if phigrospp.charts.custom(id) and not phigrospp.charts.source(id, difficulty) then
    return s or toast("No replays of this chart yet")
  end
  loading = not s
  coroutine.wrap(function()
    add(lost(id, difficulty))
    local list, reached = online(id, difficulty, s ~= nil and s.with)
    if reached and #list == 0 and not s and selector then list, reached = online(id, difficulty, true) end
    add(list)
    if s then return end
    loading = false
    if #list > 0 or not selector or kit.paging() or selector.onStart then return end
    toast(reached and "No replays of this chart yet" or "phigros.tools can't be reached")
  end)()
end

local beside -- where the last button of the result screen ends, right of its retry one

-- where a piece that wide starts on the result screen, right of its retry button and of those already there
function kit.besideRetry(retry, wide)
  local left = (beside or retry.rect.m_Width) + RESULT_GAP
  beside = left + wide
  return left
end

-- a slanted button of the result screen, right of its retry one and of those already there: it hides with retry
function kit.resultButton(label, fn)
  local over = UE.Object.FindObjectOfType(CS.LevelOverControl)
  local retry = over.retryButton:GetComponent(UE.RectTransform)
  local high = retry.rect.m_Height
  local shape = kit.bar(retry, "phigrospp-result-button", { 0, high }, { 0, high }, kit.colours.faint)
  local text = kit.text(shape.transform, "Text", over.songsName.font, { 0, 0 }, { 0, 0 }, 30, 4, -- MiddleCenter
    { 0.5, 0.5 })
  text.text = label
  local wide = text.preferredWidth + 2 * RESULT_PAD
  shape.transform.anchoredPosition, shape.transform.sizeDelta = { kit.besideRetry(retry, wide), high }, { wide, high }
  text.transform.anchoredPosition = { (wide - high * CS.SettingItemsManager.InverseSlope) / 2, high / 2 }
  kit.tappable(shape, fn)
end

local inRoom
on("room", function(room) inRoom = room ~= nil end)

local again -- the chart just played, nil when its result screen can't start it again: a room's, a challenge run's
on("finish", function()
  local run = UE.Object.FindObjectOfType(CS.ProgressControl)._inChallengeMode
  again = not (inRoom or run or replaying()) and playing() or nil
end)

-- a button of the result screen running fn(chart), which starts the chart just played another way. the tutorial and
-- the story's own plays aren't in a song list yet
function kit.againButton(label, fn)
  if not again or not phigrospp.unlocked(again.id, again.difficulty) then return end
  kit.resultButton(label, function()
    local over = UE.Object.FindObjectOfType(CS.LevelOverControl)
    if over._unlockBossSong or over.petrichorEnteredBaselineChallenge then
      return toast("The story goes on from the arrow of this screen, the song list has the rest")
    end
    fn(again)
  end)
end

local recorded -- the replay of the play that just ended, until its result screen shows
on("replays", function(path)
  if playing() then recorded = path end -- a replay deleted from the page is told too
end)

on("scene", function(name)
  selector, clock, loading, playable = nil, nil, false, nil
  if name ~= "LevelOver" then beside = nil end -- the player's text is already beside retry
  if name == "SongSelector" then selector = UE.Object.FindObjectOfType(CS.SongSelector) end
  local path = name == "LevelOver" and recorded
  recorded = nil
  if path then kit.againButton("Watch replay", function() replay.watch(path, phigrospp.tag()) end) end
end)

on("update", function()
  if not selector then return end
  if not clock then
    if not phigrospp.selected() then return end -- the list fills in after the scene starts
    -- once Play is tapped the song list stays on screen while its song starts, a replay watched then would start a
    -- song a second time
    clock = kit.sideButton(selector.startButton, 1, kit.icon("clock"), function()
      -- a second tap while the page slides in
      if not kit.paging() and not loading and not selector.onStart then open(chart()) end
    end)
    locked = selector.locked
  end
  -- only this shows or hides the clock
  local unlocked = not locked.activeSelf
  if unlocked ~= playable then
    playable = unlocked
    clock:SetActive(playable)
  end
end)
