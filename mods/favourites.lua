-- favourite songs, one star per song whatever its level: a star over the corner of the song list's cover stars the
-- selected song, Favourites in the song list's bar slides in a page of them to play one. fan charts are starred too.
-- they belong to the phigros.tools profile (its server/favourites.ts says how): kept in phigros++/favourites, what
-- changed while the site couldn't be reached waits in phigros++/favourites-pending and goes once it can

local UE = CS.UnityEngine
local ui, find = phigrospp.ui, phigrospp.find
local LIST, PENDING = phigrospp.root .. "/favourites", phigrospp.root .. "/favourites-pending"
local MAX_CHANGES = 200 -- what the server takes at once
local LEVELS = { "EZ", "HD", "IN", "AT", "SP" }
local SLOTS = { "EZ", "HD", "IN", "AT" } -- the level bar's buttons, which a song's levels take in their order
local PLACE = { EZ = 0, HD = 1, IN = 2, AT = 3 } -- a level's colour among the level slider's, which has none for SP
-- the step between the buttons of the record panel's level bar as the song list sets it, for 1 to 4 levels
local STEP = { 200, 150, 115, 100 }
local CHIP = { 112, 72 } -- the star's slanted chip, over the cover's top right corner

local function lines(path)
  local out, file = {}, io.open(path, "rb")
  if not file then return out end
  for line in file:read("a"):gmatch("[^\n]+") do out[#out + 1] = line end
  file:close()
  return out
end

-- the game's ids, the last starred first, and the changes not sent yet ("+id" stars, "-id" takes a star away)
local list, pending = lines(LIST), lines(PENDING)

local function save()
  phigrospp.write(LIST, table.concat(list, "\n"))
  phigrospp.write(PENDING, table.concat(pending, "\n"))
end

local function starred(id)
  for i, each in ipairs(list) do
    if each == id then return i end
  end
end

local function apply(change)
  local id = change:sub(2)
  local at = starred(id)
  if at then table.remove(list, at) end
  if change:sub(1, 1) == "+" then table.insert(list, 1, id) end
end

-- the site names songs without the game's ".0"
local ids
local function gameId(site)
  if not ids then
    ids = {}
    for _, s in ipairs(songs()) do ids[(s.id:gsub("%.0$", ""))] = s.id end
  end
  return ids[site] or site
end

-- the changes go first, as many as the server takes at once, then the next ones. its answer is the list, with what
-- was changed meanwhile on top. only a 400 drops them (they'd be refused again): anything else, a site not updated
-- yet or none reached, keeps them for the next song list. without a profile they wait for one
local sending

local function sync()
  if sending or not phigrospp.tag() then return end
  sending = true
  local sent = math.min(#pending, MAX_CHANGES)
  local method = sent > 0 and "PUT" or "POST"
  phigrospp.signed(method, "/api/favourites", table.concat(pending, "\n", 1, sent), function(status, body)
    sending = false
    if status ~= 200 and status ~= 400 then
      return print(("favourites: %d changes wait, server answered %d"):format(#pending, status))
    end
    pending = table.pack(table.unpack(pending, sent + 1))
    pending.n = nil
    if status == 200 then
      list = {}
      for i, id in ipairs(phigrospp.json.decode(body)) do list[i] = gameId(id) end
      for _, change in ipairs(pending) do apply(change) end
    else
      print(("favourites: %d changes refused, %s"):format(sent, body))
    end
    save()
    if #pending > 0 then sync() end
  end)
end

local function toggle(id)
  local change = (starred(id) and "-" or "+") .. id
  apply(change)
  pending[#pending + 1] = change
  save()
  sync()
  toast(("%s %s favourites"):format(song(id).name, change:sub(1, 1) == "+" and "added to" or "removed from"),
    { icon = "star" })
end

-- a five-pointed star filling its sprite: the distance to the nearest edge of its outline, negative inside
local function filledStar(n)
  local points = {}
  for i = 0, 9 do
    local r, a = (i % 2 == 0 and 0.47 or 0.2) * n, math.pi / 2 + i * math.pi / 5
    points[#points + 1] = { r * math.cos(a), r * math.sin(a) }
  end
  return phigrospp.sprite(n, function(x, y)
    local nearest, inside = math.huge, false
    for i, a in ipairs(points) do
      local b = points[i % #points + 1]
      local dx, dy = b[1] - a[1], b[2] - a[2]
      local t = math.max(0, math.min(1, ((x - a[1]) * dx + (y - a[2]) * dy) / (dx * dx + dy * dy)))
      nearest = math.min(nearest, math.sqrt((x - a[1] - t * dx) ^ 2 + (y - a[2] - t * dy) ^ 2))
      -- an edge crossed by a ray going right from the pixel: an odd count is inside
      if (a[2] > y) ~= (b[2] > y) and x < a[1] + (y - a[2]) / dy * dx then inside = not inside end
    end
    return inside and -nearest or nearest
  end)
end
local FILLED, OUTLINE = filledStar(96), ui.icon("star")

-- the selected song when phigros.tools knows it: one of the game's own, or a fan chart
local function selected()
  local id, level = phigrospp.selected()
  return id and (not phigrospp.charts.custom(id) or phigrospp.charts.source(id, level)) and id or nil
end

-- the chip over the cover's top right corner, drawn after the cover so it stays over every song's
local function makeChip(selector)
  local cover = find(selector.topBar.parent, "StartInfos/SongsCover")
  local corner = ui.group(cover.parent, "phigrospp-favourite")
  corner:SetSiblingIndex(cover:GetSiblingIndex() + 1)
  corner.anchorMin, corner.anchorMax = cover.anchorMin, cover.anchorMax
  corner.anchoredPosition = { cover.anchoredPosition.x + cover.rect.m_Width / 2 - 24,
    cover.anchoredPosition.y + cover.rect.m_Height / 2 - 16 }
  local chip = ui.bar(corner, "phigrospp-favourite-chip", { -CHIP[1], 0 }, CHIP, { 0, 0, 0, 0.6 })
  local star = ui.rect(chip.transform, "phigrospp-favourite-star", { CHIP[1] / 2 - 12, -CHIP[2] / 2 }, { 48, 48 },
    ui.colours.white, { 0.5, 0.5 })
  star.transform.anchorMin, star.transform.anchorMax = { 0, 1 }, { 0, 1 }
  ui.tappable(chip, function()
    if selected() then toggle(selected()) end
  end)
  return { corner = corner.gameObject, shown = corner.gameObject.activeSelf, star = star }
end

-- the level Play starts for each song, picked under its cover on the page
local picked = {}

local function levelsOf(s)
  local out = {}
  for _, level in ipairs(LEVELS) do
    if s.charts[level] then out[#out + 1] = level end
  end
  return out
end

-- the song list's level when the song has it, else its hardest below it
local function defaultLevel(s)
  local _, current = phigrospp.selected()
  local best
  for _, level in ipairs(LEVELS) do
    if s.charts[level] then best = level end
    if level == current then break end
  end
  return best or levelsOf(s)[1]
end

local function writeLevel(label, s, level, place) phigrospp.writeLevel(label, s.charts[level].constant, level, place) end

-- the player's record on a level: the save's (best, by id and level), Phigros++'s own on a fan chart
local function recordOf(best, s, level)
  if not phigrospp.charts.custom(s.id) then return best[s.id .. level] end
  local r = CS.GameInformation.main:GetSongRecord(s.id, level)
  return r.s > 0 and { score = r.s, accuracy = r.a, fc = r.c == 1 } or nil
end

local selector, chip

-- the page: the songs listed as the song list does, the picked one's cover, its levels and the player's record on the
-- level picked, and Play. a level the player hasn't unlocked shows locked as on the song list
local function open()
  local shown, best = {}, {}
  for _, id in ipairs(list) do
    if song(id) then shown[#shown + 1] = song(id) end
  end
  if #shown == 0 then return toast("No favourites yet: the star on a song's cover adds it", { icon = "star" }) end
  for _, r in ipairs(records()) do best[r.id .. r.difficulty] = r end
  sync()
  local page = ui.page()
  page:part("shadows")
  page:part("background")
  -- one cover showing the picked song and its lock, instead of the stack's
  local stack = page:part("cover").transform
  for i = stack.childCount - 1, 0, -1 do UE.Object.Destroy(stack:GetChild(i).gameObject) end
  local cover = UE.Object.Instantiate(selector.songCoverPrefab, stack, false).transform
  cover.anchoredPosition, cover.sizeDelta = { 0, 0 }, stack.sizeDelta
  local art = cover:GetComponentInChildren(il2cpp.typeof(CS.AddressableImageLoaderWithLowResPreview), true)
  local lock = UE.Object.Instantiate(selector.lockMaskPrefab, cover, false)
  local info = page:part("info").transform
  for _, name in ipairs({ "UnlockInfo", "ShopInfo", "Mirror", "RecordInfo/ChallengeMode" }) do
    UE.Object.Destroy(find(info, name).gameObject)
  end
  -- the level buttons and the slider lighting one are placed here instead of by the song list
  local bar, slider = find(info, "LevelBar"), find(info, "SelectedLevel")
  local colours = slider:GetComponent(CS.LevelSliderController).levelColor
  UE.Object.Destroy(bar:GetComponent(CS.LevelBarController))
  UE.Object.Destroy(slider:GetComponent(CS.LevelSliderController))
  local normal = find(info, "RecordInfo/Normal")
  local score, acc = find(normal, "Score"):GetComponent(UE.UI.Text), find(normal, "acc"):GetComponent(UE.UI.Text)
  local rating = find(normal, "Ratings")
  page:back()

  -- the game is asked once per level, as every row shows it each time a level is picked
  local locks = {}
  local function locked(s)
    local key = s.id .. picked[s.id]
    if locks[key] == nil then locks[key] = not phigrospp.unlocked(s.id, picked[s.id]) end
    return locks[key]
  end

  local current, options
  local play = page:play(function()
    page:close()
    phigrospp.play(current.id, picked[current.id], phigrospp.modifiers.pick())
  end):GetComponent(UE.UI.Button)
  local function show(s)
    current = s
    local level, levels = picked[s.id], levelsOf(s)
    lock:SetActive(locked(s))
    normal.gameObject:SetActive(not locked(s))
    play.interactable = not locked(s)
    local step = STEP[#levels]
    bar.sizeDelta = { 116 + step * (#levels - 1), bar.sizeDelta.y }
    for i, slot in ipairs(SLOTS) do
      local button, name = find(bar, slot), levels[i]
      button.gameObject:SetActive(name ~= nil)
      if name then
        button.anchoredPosition = { 58 + step * (i - 1), button.anchoredPosition.y }
        writeLevel(find(button, "Difficulty"):GetComponent(UE.UI.Text), s, name)
        find(button, "LevelText"):GetComponent(UE.UI.Text).text = name
      end
      if name == level then
        slider.anchoredPosition = { button.anchoredPosition.x, slider.anchoredPosition.y }
        writeLevel(find(slider, "Difficulty"):GetComponent(UE.UI.Text), s, name)
        find(slider, "LevelText"):GetComponent(UE.UI.Text).text = name
        slider:GetComponent(CS.Lean.Gui.LeanPolygon).color = PLACE[name] and colours[PLACE[name]] or ui.colours.SP
      end
    end
    local r = recordOf(best, s, level)
    score.text, acc.text = ("%07d"):format(r and r.score or 0), ("%.2f%%"):format(r and r.accuracy or 0)
    rating.gameObject:SetActive(r ~= nil)
    if r then rating:GetComponent(CS.RatingDisplayController):SetRatingWithScore(r.score, r.fc) end
    art.Code = CS.IdBuilder.BuildCoverImageId(s.id, s.charts[level].cover and level or s.cover or "")
  end
  for i, slot in ipairs(SLOTS) do
    phigrospp.click(find(bar, slot):GetComponent(UE.UI.Button), function()
      picked[current.id] = levelsOf(current)[i]
      show(current)
      page:list(options) -- the rows show the level picked
    end)
  end
  options = {
    count = #shown,
    row = function(item, i)
      local s = shown[i]
      picked[s.id] = picked[s.id] or defaultLevel(s)
      local r = recordOf(best, s, picked[s.id])
      item.songName.text, item.difficulty.text = s.name, ""
      if not locked(s) then writeLevel(item.difficulty, s, picked[s.id], "row") end
      item.locked:SetActive(locked(s))
      item.ratingDisplayController.gameObject:SetActive(r ~= nil and not locked(s))
      if r then item:SetRatingWithScore(r.score, r.fc) end
    end,
    selected = function(item, i)
      local s = shown[i]
      item.songName.text, item.artist.text = s.name, s.composer
      item.level.text = ""
      if not locked(s) then writeLevel(item.level, s, picked[s.id], "picked") end
      item.levelText.text = locked(s) and "" or picked[s.id]
      item.locked:SetActive(locked(s))
    end,
    select = function(i) show(shown[i]) end,
  }
  page:list(options)
end

on("scene", function(name)
  selector, chip = nil, nil
  if name ~= "SongSelector" then return end
  selector = UE.Object.FindObjectOfType(CS.SongSelector)
  -- the bar has room for one button, PhiZone's chapter has its Search there
  if CS.GameInformation.nowChapterCode ~= "FanCharts" then ui.barButton("star", "Favourites", open) end
  sync()
end)
sync()

on("update", function()
  if not selector then return end
  if not chip then
    if not phigrospp.selected() then return end -- the list fills in after the scene starts
    chip = makeChip(selector)
  end
  local id = selected() -- none while the list is empty
  if chip.shown ~= (id ~= nil) then
    chip.shown = id ~= nil
    chip.corner:SetActive(chip.shown)
  end
  local lit = id ~= nil and starred(id) ~= nil
  if lit == chip.lit then return end
  chip.lit = lit
  chip.star.sprite, chip.star.color = lit and FILLED or OUTLINE, lit and ui.colours.gold or ui.colours.white
end)
