-- a chart's level wherever the game writes it: "?" for an SP one (the game showed the April Fools charts so), else the
-- whole part of its constant or what the mod which gave phigrospp.levels a function makes of it

local LEVEL_NAMES = CS.LevelSliderController.LEVEL_NAMES
-- how many characters fit a row of the song list and the box of the song picked, any other label has room for 4
local ROOM = { row = 2.8, picked = 3.4 }

local written -- the function of phigrospp.levels
local bar = {} -- the constants last written on a level bar, by difficulty

function phigrospp.levels(fn)
  if fn ~= nil and type(fn) ~= "function" then error("phigrospp.levels takes a function, not a " .. type(fn), 2) end
  written = fn
end

function phigrospp.level(constant, difficulty)
  if difficulty == "SP" or constant <= 0 then return "?" end
  constant = math.floor(constant * 100 + 0.5) / 100 -- the game's floats: 15.9 is 15.899999618530273
  local text = written and written(constant)
  return text and tostring(text) or tostring(math.floor(constant))
end

-- what the game wrote is right
local function plain(difficulty) return not written and difficulty ~= "SP" end

-- a text too long for its label is shrunk by a tag: the label keeps its size for what the game writes next
local function fitted(label, text, place)
  local long, room = utf8.len(text) or #text, ROOM[place] or 4
  return long > room and ("<size=%d>%s</size>"):format(label.fontSize * room // long, text) or text
end

-- writes a level on one of the song list's labels or a copy of it, place being "row" or "picked"
function phigrospp.writeLevel(label, constant, difficulty, place)
  label.text = fitted(label, phigrospp.level(constant, difficulty), place)
end

local function write(label, constant, difficulty, place)
  if not plain(difficulty) then phigrospp.writeLevel(label, constant, difficulty, place) end
end

local function writeSong(label, item, level, place)
  write(label, item.songInfo.difficulty[level], item.songInfo.levels[level], place)
end

-- the slider counts from the last level to the new one in whole numbers, ours up to the constant. it's the one of the
-- bar under it when phigrospp.selected knows no song: chapter 9, or chapter 8 as it opens one
local function slid(slider, moving)
  local name = LEVEL_NAMES[slider.targetLevel]
  if name == "SP" then
    slider.difficultyText.text = "?"
  elseif written and slider.targetDifficulty >= 0 then
    local id = phigrospp.selected()
    local constant = bar[name]
    if id then constant = song(id).charts[name] and song(id).charts[name].constant end
    if not constant then return end
    if moving then
      -- the game's count jumps to its end from 0.5 away, so ours is there by then. it's from -1 after a locked song
      local left = slider.currentDifficulty - slider.targetDifficulty
      left = left > 0 and math.max(0, left - 0.5) or math.min(0, left + 0.5)
      constant = math.max(0.1, constant + left)
    end
    write(slider.difficultyText, constant, name)
  end
end

hook(CS.LevelSliderController, "JumpToLevel", { after = function(slider) slid(slider) end })
hook(il2cpp.find("%f[%w]LevelSliderController%.<Anim>")[1], "MoveNext", {
  after = function(self, moving) slid(self["<>4__this"], moving) end,
})

hook(CS.SongSelector, "SetText", {
  after = function(selector)
    local item = selector.SongItems._items[selector.nowSong]
    if item["<Unlocked>k__BackingField"] then writeSong(selector.difficulty, item, selector.nowLevel, "picked") end
  end,
})

hook(CS.SongSelectorItem, "SetText", {
  after = function(item, level)
    if not item["<Unlocked>k__BackingField"] or level >= item["<PlayableLevelCount>k__BackingField"] then return end
    local name = item.songInfo.levels[level]
    if plain(name) then return end
    local up, down = item.selectorItemUpside.difficulty, item.selectorItemDownside.difficulty
    local text = fitted(up, phigrospp.level(item.songInfo.difficulty[level], name), "row")
    up.text, down.text = text, text
  end,
})

-- the level bar has a look of its own for an unknown level
hook(CS.LevelInfo, "UpdateInfo", {
  skip = function(info, level)
    if level ~= "SP" then return false end
    info:HideInfo(level)
    return true
  end,
  after = function(info, level, constant)
    bar[level] = constant
    write(info.difficulty, constant, level)
  end,
})

hook(CS.Chapter8SelectMusicControl, "UpdateInfo", {
  after = function(self)
    local item = self.selectedSong >= 0 and self.songs._items[self.selectedSong]
    if item and item["<Unlocked>k__BackingField"] then writeSong(self.difficulty, item, self.nowLevel) end
  end,
})

-- the song's start, its name during it and its result screen
hook(CS.SongsItem, "GetLevelStartInfo", {
  after = function(item, level, info)
    if not plain(info.songsLevel) then
      info.songsDifficulty = phigrospp.level(item.difficulty[level], info.songsLevel)
    end
  end,
})

-- challenge mode: the songs picked, each one's start and the result of the three
hook(CS.Phigros2.SongSelector.Scripts.ChallengeSongSelectorControl, "SetText", {
  after = function(self)
    local picked = self.challengeSongItems
    for i = 0, picked._size - 1 do
      writeSong(self.difficulty._items[i], picked._items[i].songInfo, picked._items[i].levelIndex)
    end
  end,
})

hook(il2cpp.find("%f[%w]ChallengeModeControl%.<Start>")[1], "MoveNext", {
  after = function(self)
    local picked = self["<currentSongEntry>5__2"]
    if picked then writeSong(self["<>4__this"].difficulty, picked.songInfo, picked.levelIndex) end
  end,
})

hook(CS.Phigros2.ChallengeMode.Scripts.ChallengeModeOverControl, "Start", {
  after = function(self)
    local songs, shown = CS.GameInformation.main.challengeSongItems, self.levelOverComponents
    for i = 0, math.min(songs._size, shown._size) - 1 do
      local info, level = songs._items[i].songInfo.songInfo, songs._items[i].levelIndex
      local name = info.levels[level]
      if not plain(name) then
        shown._items[i].songsDifficulty.text = "Lv." .. phigrospp.level(info.difficulty[level], name)
      end
    end
  end,
})
