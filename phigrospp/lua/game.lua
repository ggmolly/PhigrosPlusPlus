-- the song being played, its hits and results, and the game's song list, as read-only copies for mods

local emit = phigrospp.emit
local LANGUAGES = { [40] = "chinese", [41] = "chineseTraditional", [10] = "english", [22] = "japanese", [23] = "korean" }

local chart, scorer, paused, stage
local over -- the song reached its end: the result screen is on its way, a restart would show it with nothing scored
local speed, clock, ticking = 1 -- phigrospp.speed: how fast the song runs, its clock and the hook giving it to the game
local nonstop -- phigrospp.pausing(false): the hooks keeping the song from being paused or started again
-- what ScoreControl counts of a play, and those counts as the song started
local SCORE = { "_score", "_percent", "_combo", "maxcombo", "perfect", "good", "bad", "miss", "early", "late",
  "isAllPerfect", "isFullCombo" }
local fresh
local recharting, preview -- phigrospp.rechart laying the chart out again, and phigrospp.preview's state

function language() return LANGUAGES[CS.MultiLanguageManager.GetCurrentLanguage()] end

function rks() return CS.GameInformation.main.RankingScore end

-- the letter the game gives a score, a full combo is at least V
local GRADES = { { 960000, "V" }, { 920000, "S" }, { 880000, "A" }, { 820000, "B" }, { 700000, "C" } }

function grade(score, fc)
  if score >= 1000000 then return "φ" end
  if fc then return "V" end
  for _, g in ipairs(GRADES) do
    if score >= g[1] then return g[2] end
  end
  return "F"
end

-- the game's whole song list, read once
local catalog, byId

function songs()
  if catalog then return catalog end
  catalog, byId = {}, {}
  local all = CS.GameInformation.main.song.AllSongsBypassLimited
  for i = 0, all._size - 1 do
    local s = all._items[i]
    local charts, cover = {}
    for j = 0, #s.levels - 1 do
      local level = s.levels[j]
      local own = s.hasDifferentCover and s.differentCover & s:CastDifficulty(level) ~= 0
      -- the game lists an AT of constant 0 for a song without one
      if s.difficulty[j] > 0 then
        charts[level] = { constant = math.floor(s.difficulty[j] * 10 + 0.5) / 10, charter = s.charter[j], cover = own }
      end
      cover = cover or own and level
    end
    -- cover is the level whose illustration stands for the song when each level has its own
    catalog[i + 1] = { id = s.songsId, name = s.songsName, composer = s.composer, illustrator = s.illustrator,
      charts = charts, cover = cover }
    byId[s.songsId] = catalog[i + 1]
  end
  return catalog
end

function song(id)
  songs()
  return byId[id]
end

-- whether the player can play a chart: the game has it, and its song and difficulty are unlocked
function phigrospp.unlocked(id, difficulty)
  if not song(id) or not song(id).charts[difficulty] then return false end
  local GI = CS.GameInformation.main
  local levels = GI:GetSongInformation(id).levels
  -- what the song list asks: -1 is unlocked, and its charts are the levels it lists, without Legacy
  local _, kind, charts = GI:CheckSongUnlock(id, 0, nil, false, nil)
  for i = 0, #charts - 1 do
    -- the game locks a level of constant 0, as the SP ones: a custom song's levels are only locked by its price
    if levels[i] == difficulty then return kind == -1 and (charts[i] or phigrospp.charts.custom(id)) end
  end
  return false
end

-- the chart phigrospp.play starts once the song list of its chapter is there: { id, difficulty, mods, seed, loading }
local starting

local function holds(chapter, id)
  local items = chapter.songInfo.songs
  for i = 0, items._size - 1 do
    if items._items[i].songsId == id then return true end
  end
  return false
end

-- the code of a chapter holding a song, the one whose song list was last open when it does, a custom one else
local function chapterOf(id)
  local GI = CS.GameInformation
  local now = GI.nowChapterCode
  -- the game makes All Songs when asked for it, its chapters don't list it
  if now == "AllSong" and holds(GI.main:GetChapterWithCode(now), id) then return now end
  local found
  for i = 0, #GI.main.chapters - 1 do
    local chapter = GI.main.chapters[i]
    if (not found or chapter.chapterCode == now) and holds(chapter, id) then found = chapter.chapterCode end
  end
  return found or phigrospp.charts.chapter(id)
end

-- whether the open song list has a song: one made before a custom chapter got it doesn't
local function listed(id)
  if not phigrospp.selected() then return false end
  local items = CS.UnityEngine.Object.FindObjectOfType(CS.SongSelector).SongItems
  for i = 0, items._size - 1 do
    if items._items[i].songInfo.songsId == id then return true end
  end
  return false
end

-- starts a chart of the game from any screen, as its song list's Play does: the song list of its chapter loads when
-- it isn't the open one. it plays with the modifiers and seed given (phigrospp.modifiers), not the player's picks
function phigrospp.play(id, difficulty, mods, seed)
  local chapter = chapterOf(id)
  starting = { id = id, difficulty = difficulty, mods = mods or 0, seed = seed }
  -- where the result screen leaves to, which the game only sets on its way from the chapters to a song list
  CS.GameInformation.nextScene = "SongSelector"
  if scene() == "SongSelector" and CS.GameInformation.nowChapterCode == chapter and listed(id) then return end
  starting.loading = true
  -- the game's own exits destroy the level's background, which would stay behind every later level
  local main = CS.GameInformation.main
  if il2cpp.alive(main.background) then CS.UnityEngine.Object.Destroy(main.background) end
  main.background = nil
  CS.GameInformation.nowChapterCode = chapter
  CS.UnityEngine.SceneManagement.SceneManager.LoadScene("SongSelector")
end

on("scene", function(name)
  if starting and name == "SongSelector" then starting.loading = false else starting = nil end
end)

-- the song list fills in after its scene starts
on("update", function()
  if not starting or starting.loading then return end
  local selector = CS.UnityEngine.Object.FindObjectOfType(CS.SongSelector)
  selector.enabled = true -- a page over the song list turns it off, and it only fills in while it's on
  if not phigrospp.selected() then return end
  local items = selector.SongItems
  local wanted = starting
  starting = nil
  for i = 0, items._size - 1 do
    local info = items._items[i].songInfo
    for level = 0, #info.levels - 1 do
      if info.songsId == wanted.id and info.levels[level] == wanted.difficulty then
        selector.nowSong, selector.nowLevel = i, level
        -- the start screen shows the list's texts, which the list writes for the song it scrolled to
        selector.songName.text, selector.artist.text = info.songsName, info.composer
        selector.illustratorText.text = info.illustrator
        selector:SetLevel(level) -- sorts a list by difficulty again, nowSong follows the song
        phigrospp.modifiers.start(wanted)
        return selector:GameStart(selector.nowSong, level)
      end
    end
  end
  print(("the song list has no %s %s"):format(wanted.id, wanted.difficulty))
  error("the song list lacks the song to play")
end)

-- while the song list scrolls to Random's pick, nowSong runs ahead of the title it shows: Play would start a song
-- the player never saw, so it waits for the list to stop. targetSong only means something once Random set it
local randomized = false
hook(CS.SongSelector, "RandomSong", { after = function() randomized = true end })
hook(CS.SongSelector, "NormalStart", {
  skip = function(selector) return randomized and selector.nowSong ~= selector.targetSong end,
})
on("scene", function() randomized = false end)

-- the scenes the game opens with (SplashScene3 is its title): the last link followed during them waits in `opened`
local OPENING = { BootScene = true, SplashScene3 = true, TurnToScene = true }
local opened
on("scene", function(name)
  if OPENING[name] or not opened then return end
  local go = opened
  opened = nil
  go()
end)

-- whether the player can play the chart a link names, and the very file (a source's hash) when it gives one: they're
-- offered to download a fan chart they lack, and told why not otherwise. from a coroutine
function phigrospp.linked(id, difficulty, hash)
  if not scene() or OPENING[scene()] then phigrospp.wait(function(back) opened = back end) end
  local here = song(id)
  if hash then here = phigrospp.charts.get(id, difficulty, hash) end
  if here and phigrospp.unlocked(id, difficulty) then return true end
  if here then
    toast("This chart isn't unlocked in your game")
  elseif not (hash and (id:find("^phira%-") or id:find("^phizone%-"))) then -- Fan charts tells why itself
    toast("Your game doesn't have this chart, or has another version of it")
  end
  return false
end

-- a link to a chart (phigrospp://play/<song id, without .0 for the game's songs>/<level>?mods=<bits>&seed=<n>, with
-- &file=<sha512> for a fan chart) plays it with those modifiers, on a chart the player has unlocked
on("link", function(url)
  local id, difficulty = url:match("^phigrospp://play/([^/?]+)/(%u%u)")
  if not id then return end
  id = id:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)
  if song(id .. ".0") then id = id .. ".0" end
  coroutine.wrap(function()
    if not phigrospp.linked(id, difficulty, url:match("[?&]file=(%x+)")) then return end
    phigrospp.play(id, difficulty, tonumber(url:match("[?&]mods=(%d+)")), tonumber(url:match("[?&]seed=(%d+)")))
  end)()
end)

-- a value of the game's save as SaveManagement.LoadString reads it, without the rewrite LoadString makes of a value
-- saved the old way (DES). nil when the save has none. memo keeps the key's encrypted names and its last value
-- decrypted, for a key read often
local function saved(key, memo)
  local SaveManagement, PlayerPrefs = CS.SaveManagement, CS.UnityEngine.PlayerPrefs
  local m = memo or {}
  m.current = m.current or SaveManagement.Encrypt(key)
  m.old = m.old or SaveManagement.EncryptDES(key)
  local name, decrypt = m.current, SaveManagement.Decrypt
  if not PlayerPrefs.HasKey(name) then
    name, decrypt = m.old, SaveManagement.DecryptDES
    if not PlayerPrefs.HasKey(name) then return end
  end
  local value = PlayerPrefs.GetString(name)
  if value ~= m.value or name ~= m.name then m.value, m.name, m.text = value, name, decrypt(value) end
  return m.text
end

-- read each time the game shows the player's name or intro (sync.lua's hooks)
local looks = { avatar = {}, background = {} }

-- the avatar and background the player picked on their profile, "" while they keep the game's
function appearance()
  return { avatar = saved("UserIconKeyName", looks.avatar) or "",
    background = saved("UserIllustrationKeyName", looks.background) or "" }
end

-- every chart the player has a record on: { id, difficulty = "IN", score, accuracy, fc }, from their save. the game
-- keeps an empty record (score 0) for charts never played, those aren't records
function records()
  local list = {}
  for _, s in ipairs(songs()) do
    for difficulty in pairs(s.charts) do
      local json = saved(("%s.Record.%s"):format(s.id, difficulty)) -- what GameInformation.GetSongRecord reads
      local r = json and json ~= "" and phigrospp.json.decode(json) -- LevelRecord: s = score, a = accuracy, c = 1 for FC
      if r and r.s > 0 then
        list[#list + 1] = { id = s.id, difficulty = difficulty, score = math.tointeger(r.s), accuracy = r.a, fc = r.c == 1 }
      end
    end
  end
  return list
end

-- the chart being played, nil outside of a song. songsLevel holds the difficulty name and songsDifficulty the level
function playing() return chart end

-- accuracy is over the notes judged so far, like the game's result screen once every note is judged
function stats()
  if not scorer then return nil end
  local s = scorer
  local judged = s.perfect + s.good + s.bad + s.miss
  return {
    score = math.floor(s._score + 0.5), accuracy = judged > 0 and (s.perfect + 0.65 * s.good) / judged * 100 or 100,
    combo = s._combo, maxcombo = s.maxcombo, fc = s.isFullCombo, ap = s.isAllPerfect,
    perfect = s.perfect, good = s.good, bad = s.bad, miss = s.miss, early = s.early, late = s.late,
  }
end

local function enter(level)
  local info, notes = CS.GameInformation.main.levelStartInfo, level.levelInformation.numOfNotes
  -- the score divides by the notes: a chart without any (an editor project) would score NaN
  level.levelInformation.numOfNotes = math.max(1, notes)
  chart = { id = info.songsId, name = info.songsName, difficulty = info.songsLevel, level = info.songsDifficulty,
    composer = info.composer, charter = info.charter, illustrator = info.illustrator, mirror = info.mirror,
    notes = notes }
  scorer, paused, stage, over = level.scoreControl, false, level, false
  fresh = {}
  for _, field in ipairs(SCORE) do fresh[field] = scorer[field] end
end

-- the chart is loaded and sorted, the song is about to start
hook(CS.LevelControl, "SortForAllNoteWithTime", {
  after = function(level)
    if recharting then return end
    enter(level)
    emit("song", chart)
  end,
})

-- a reload during a song (make push) keeps playing it
local during = CS.UnityEngine.Object.FindObjectOfType(CS.LevelControl)
if during then enter(during) end

hook(CS.LevelControl, "OnDestroy", {
  before = function()
    if not chart then return end
    chart, scorer, speed = nil, nil, 1
    if ticking then ticking = unhook(ticking) end
    for _, id in ipairs(preview and preview.hooks or {}) do unhook(id) end
    preview = nil
    for _, id in ipairs(nonstop or {}) do unhook(id) end
    nonstop = nil
    emit("leave")
  end,
})

local KINDS = { "tap", "drag", "hold", "flick" } -- by a chart note's type

-- the note a judgment is about, the one NoteUpdateManager's Update is judging, and its line. the judgment's code is
-- a float, too coarse past a few dozen lines to tell a note from its neighbors (line × 1000000 + index × 10)
local function judged()
  local judge = stage.judgeControl
  local note = judge.noteUpdateManager.tempoNoteInfo
  return note, judge.judgeLineControls._items[note.judgeLineIndex // 2] -- the line and its side, below when odd
end

-- the camera drawing the stage zoomed out, see phigrospp.zoom, and how much of the screen's height it takes
local zoomed, band

-- where a hit is on screen, in pixels: nothing while nothing is drawn (a replay being sought). the game says where a
-- perfect or a good is, a miss or a bad is where its note sits on its line
local function where(note, line, at)
  local camera = il2cpp.alive(zoomed) and zoomed or CS.UnityEngine.Camera.main
  if not camera then return nil end
  local point = camera:WorldToScreenPoint(at or line.transform:TransformPoint({ note.positionX, 0, 0 }))
  return point.x, point.y
end

-- what the game scores perfects, goods and a longest combo among that many notes. challenge mode has no combo part
function phigrospp.score(perfect, good, combo, notes)
  local accuracy = (perfect + 0.65 * good) / notes
  local score = stage.progressControl._inChallengeMode and 1000000 * accuracy
    or 900000 * accuracy + 100000 * combo / notes
  return math.floor(score + 0.5)
end

-- offset is in ms, positive when late, nil for a miss. note: the kind of note, t: its time in the chart. x, y: where
-- it is on screen. score: the play's score with this hit, which the game's Update only adds to maxcombo later
for method, judgement in pairs({ Perfect = "perfect", Good = "good", Bad = "bad", Miss = "miss" }) do
  hook(CS.ScoreControl, method, {
    after = function(self, code, judgeTime, at)
      local offset = judgement ~= "miss" and judgeTime ~= 0 and judgeTime * 1000 or nil
      local note, line = judged()
      local x, y = where(note, line, at)
      emit("hit", { judgement = judgement, offset = offset, combo = self._combo, note = KINDS[note.type], t = note.realTime,
        score = phigrospp.score(self.perfect, self.good, math.max(self.maxcombo, self._combo), chart.notes),
        x = x, y = y, id = math.floor(code) })
    end,
  })
end

-- NoteUpdateManager's notes on the field
local FIELD = { "clickControls", "dragControls", "holdControls", "flickControls" }

-- every note is made when the song starts and destroyed once judged: going back to t the ones left are destroyed and
-- those from t on (up to `to`) made again, unjudged. held: with the holds still running at t
local function renote(judge, t, to, held)
  local Object = CS.UnityEngine.Object
  for _, name in ipairs(FIELD) do
    local list = judge.noteUpdateManager[name]
    for i = 0, list._size - 1 do
      if il2cpp.alive(list._items[i]) then Object.Destroy(list._items[i].gameObject) end
    end
    list:Clear()
  end
  local all = judge.judgeLineControls
  for i = 0, all._size - 1 do
    local line = all._items[i]
    line.nowSpeedIndex, line.nowDisappearIndex, line.nowMoveIndex, line.nowRotateIndex = 0, 0, 0, 0
    -- UpdateInfo makes the notes past these on its own, every one of a new line
    line.lastProductIndexAbove, line.lastProductIndexBelow = line.notesAbove._size - 1, line.notesBelow._size - 1
    for _, above in ipairs({ true, false }) do
      local notes = above and line.notesAbove or line.notesBelow
      for n = 0, notes._size - 1 do
        local note = notes._items[n]
        -- a hold ending at t by lua's sum may have ended by the game's, in floats
        local keep = note.realTime >= t and note.realTime <= to
          or held and note.type == 3 and note.realTime < t and note.realTime + note.holdTime > t + 0.001
        note.isJudged, note.isJudgedForFlick = not keep, false
        if keep then line:CreateNote(n, above) end
      end
    end
  end
  -- touches are judged against the notes from the first one left
  local sorted, first = judge.chartNoteSortByTime, 0
  while first < sorted._size and sorted._items[first].realTime < t do first = first + 1 end
  judge.startIndex, judge.endIndex = first, first
end

-- puts the song being played at t (seconds into the chart) with its music. going forward the game misses the notes
-- jumped over, going back the notes from t on come back unjudged. the score stays as it is. given `to`, only the
-- notes from t to there are on the field whichever way it goes, none is missed: a section to practice. given `from`
-- too, the notes start there instead of at t, for a section that comes after some music
function phigrospp.jump(t, to, from)
  local progress = stage.progressControl
  if to or t < progress.nowTime then renote(progress.judgeControl, from or t, to or math.huge) end
  local clip = math.max(0, t + progress._offset)
  progress.audioSource:Seek(clip)
  -- the seek starts the music's clock, which the game reads: while the song is paused or counts down to resume, it's
  -- stopped until the game schedules the music, or the chart would run ahead of it by that long. a replay has its own
  if not replaying() and not (progress.isPlaying and progress._playPrepared) then progress.audioSource:Pause() end
  -- audioTime is where the game starts the music again after a pause
  progress.audioTime, progress.nowTime, clock = clip, t, clip
  emit("jump", t)
end

-- the music plays a second after the game schedules it, and the song's clock starts once frames add up to a second:
-- frames longer than Time.maximumDeltaTime (a heavy chart's first) add up less, so the music goes back to the clock
local LATE = 0.1 -- seconds the music may have played as the clock starts, past a frame and an audio buffer
hook(il2cpp.find("^AddressableAudioSource%.<SetPlayFlag>")[1], "MoveNext", {
  after = function(self)
    local source = self["<>4__this"]
    if source.playFlag and CS.UnityEngine.AudioSettings.dspTime - source.startDspTime > LATE then
      source.audioSource.time = source.startTime
    end
  end,
})

-- the game's time is the music's, read from a clock that doesn't follow its pitch: at another speed ours is given
-- instead, before the game reads it. AudioSource.time follows the pitch but moves a buffer at a time, so ours runs by
-- itself, pulled to it while the music plays (once it ended the game still counts up to the level's end). a watched
-- replay has its own times
local function follow(time, source, rate)
  time = time + CS.UnityEngine.Time.deltaTime * rate
  if not source.isPlaying then return time end
  local heard = source.time
  return math.abs(heard - time) > 0.12 and heard or time + (heard - time) * 0.05
end

local function tick(progress)
  local music = progress.audioSource
  if not progress.isPlaying or music.CurrentStatus ~= 0 or replaying() then return end
  clock = follow(clock, music.audioSource, speed)
  music.time = clock
end

-- how fast the song being played runs, 1 as the game plays it: its music (the pitch follows) and its notes. given a
-- speed, the song takes it until it's left
function phigrospp.speed(x)
  if not x then return speed end
  local music = stage.progressControl.audioSource
  speed, music.audioSource.pitch = x, x
  if ticking and x == 1 then ticking = unhook(ticking) end
  -- the clock starts from the music's, then keeps its own: a jump sets it
  if not ticking and x ~= 1 then clock, ticking = music.time, hook(CS.ProgressControl, "Update", { before = tick }) end
end

-- a challenge run starts again from its first song as the game's Retry after it does (ChallengeModeOverControl):
-- at index 0 ChallengeModeControl keeps no result of the song left. the chapter 9 secret run has no Retry
local function restartRun()
  local info = CS.GameInformation.main
  if info.secretChallengeLifeEnabled then return false end
  info.nowChallengeIndex = 0
  local songs = info.challengeSongItems
  while songs._size > 3 do songs:RemoveAt(3) end -- a hidden song joins the run as its 4th
  CS.Phigros2.ChallengeMode.Scripts.SecretChallengeLifeRules.RestartRun(info)
  phigrospp.leave("ChallengeMode")
  return true
end

-- the score back to what it was as the song started
local function unscore()
  for _, field in ipairs(SCORE) do scorer[field] = fresh[field] end
  scorer._noteCodes:Clear()
  -- chapter 9's story hides the combo (Ametrine) or freezes the score (Petrichor)
  if scorer.comboBlocked or scorer.scoreFrozen then
    scorer.scoreFrozen = false
    scorer.score.gameObject:SetActive(true)
    scorer:UnblockCombo()
  end
end

-- the song played again from t in place, the notes from there unjudged and nothing scored. the game then waits before
-- the music like a fresh start does, a replay plays its own recorded start instead
local function anew(t)
  local progress = stage.progressControl
  if preview then
    for _, id in ipairs(preview.hooks) do unhook(id) end
    preview = nil
    progress.audioSource.audioSource:Pause()
    progress.audioSource.audioSource.pitch = speed
    progress.judgeControl.stopJudge = false
    renote(progress.judgeControl, t, math.huge) -- without the holds it kept running
  end
  if not replaying() and progress.isPlaying then progress:Play(false) end -- the music stops as the pause button does
  phigrospp.jump(t)
  unscore()
  local blocks = progress.judgeControl.previewElementUpdateControl
  if blocks.HasBlocks then blocks:DestroyAndCreateAllBlocks() end -- the ones gone by come back
  if not replaying() then
    -- Play(true) has ProgressControl.Update wait 1.5 s at a first launch, 3 s (the 3, 2, 1) after a pause
    progress._isFirstTimeLaunch = true
    progress:Play(true)
    progress.pauseBar:SetActive(false)
    progress.pauseCamera.enabled = false
    progress.judgeControl.pauseTime = 0 -- the ring a first tap on the pause button shows
  end
  emit("restart")
end

-- puts the song being played back at its start in place, but a play chapter 9's story locked or whose song has ended:
-- what locked it and the game's countdown to the result screen only go when the level loads again
function phigrospp.restart()
  if nonstop or over and not replaying() then return false end
  if stage.progressControl._inChallengeMode and not replaying() then return restartRun() end
  if (scorer.comboBlocked or scorer.scoreFrozen or stage.levelInformation.levelOver) and not replaying() then
    stage.progressControl.pauseBar:SetActive(false) -- open, mods/restart.lua takes this for its Retry
    CS.UnityEngine.SceneManagement.SceneManager.LoadScene("Level")
    return true
  end
  anew(0)
  return true
end

-- pausing(false): the song being played can't be paused from its button nor started again until it's left, for a
-- play others wait on. the game still pauses when the app goes away: its menu then resumes or quits. pausing() says
-- whether it can
function phigrospp.pausing(allowed)
  if allowed == false and not nonstop then
    nonstop = {
      hook(CS.JudgeControl, "CheckPause", { skip = function() return true end }),
      -- the pause menu's Retry loads the level again
      hook(CS.UnityEngine.SceneManagement.SceneManager, "LoadScene", { "System.String" },
        { skip = function(name) return name == "Level" end }),
    }
  end
  return not nonstop
end

-- whether a point of the screen (pixels) is on the pause button of the song being played
function phigrospp.pauseButton(x, y)
  local icon = stage.judgeControl.pauseRing.transform.parent
  local canvas = icon:GetComponentInParent(il2cpp.typeof(CS.UnityEngine.Canvas), true)
  local camera = canvas.renderMode ~= 0 and canvas.worldCamera or nil -- ScreenSpaceOverlay has none
  local at = CS.UnityEngine.RectTransformUtility.WorldToScreenPoint(camera, icon.position)
  local reach = 100 * CS.UnityEngine.Screen.height / 1080
  return math.abs(x - at.x) < reach and math.abs(y - at.y) < reach
end

hook(CS.ProgressControl, "Play", {
  before = function(self, play)
    if not chart or self.isPlaying == play then return end
    if not play then emit("pause") elseif paused then emit("resume") end
    paused = not play
  end,
})

-- ios inlines Play into the pause menu's Continue (Pause.Update), where the hook above never sees it
hook(CS.Pause, "Update", {
  after = function(menu)
    if not (paused and menu.progressControl.isPlaying) then return end
    paused = false
    emit("resume")
  end,
})

hook(CS.ProgressControl, "LevelOver", {
  before = function()
    if over and not replaying() then return end -- a mod can end it again
    over = true
    emit("finish", stats())
  end,
})
-- chapter 8's story never lets its play of the chariot reach LevelOver: TheChariotEffect saves the record itself
-- then starts Retribution
hook(CS.TheChariotEffect, "UnlockRetribution", {
  before = function()
    over = true
    emit("finish", stats())
  end,
})

-- the editor: the level shows any chart at any time ----------------------------------------------------------------

-- a line without anything, standing before the line recharted alone so the game lays it out as the one at its index
local EMPTY = '{"bpm":1,"speedEvents":[],"notesAbove":[],"notesBelow":[],"judgeLineDisappearEvents":[],' ..
  '"judgeLineMoveEvents":[],"judgeLineRotateEvents":[]}'

-- as many line objects as the chart has lines, made as the level makes them
-- each line moves its notes by its own slot of floorPositions, and the game has only as many as its own charts
-- need: a chart with more lines gets more, or its lines past them throw at every frame
local function slots(info)
  local count = info.judgeLineList._size
  if #info.floorPositions >= count then return end
  local list = {}
  for i = 1, count do list[i] = 0 end
  info.floorPositions = list
end

-- the level sums each line's scroll (its speed events' floorPosition) in floats, which drift past its 0.001 margin on
-- long charts and hide notes resting on the line. the game's own charts were placed on those floats, Phigros++'s on
-- doubles: their sums are made again in doubles, laid on once SetInformation ran
local floors

hook(CS.LevelControl, "SetCodeForNote", {
  after = function(control)
    local all = control.levelInformation.judgeLineList
    slots(control.levelInformation)
    floors = {}
    if not phigrospp.charts.custom(CS.GameInformation.main.levelStartInfo.songsId) then return end
    for i = 0, all._size - 1 do
      local line = all._items[i]
      local events, unit = line.speedEvents, 1.875 / line.bpm
      -- a chart of the 2.x format brings each event's floorPosition, which its notes were placed with: those are kept
      local own = false
      for k = 1, events._size - 1 do own = own or events._items[k].floorPosition ~= 0 end
      local list, fp, start, stop, rate = { events = events }
      for k = 0, events._size - 1 do
        local e = events._items[k]
        local s = e.startTime
        fp = own and e.floorPosition or k == 0 and s * unit or fp + (stop - start) * unit * rate
        -- the game starts an event at its whole tick with its own speed, so it starts that much behind to be exact
        -- from its real start on
        list[k] = k == 0 and fp or fp - math.fmod(s, 1) * unit * e.value
        start, stop, rate = s, e.endTime, e.value
      end
      floors[#floors + 1] = list
    end
  end,
})

hook(CS.LevelControl, "SortForAllNoteWithTime", {
  before = function()
    for _, list in ipairs(floors) do
      for k = 0, list.events._size - 1 do list.events._items[k].floorPosition = list[k] end
    end
    floors = nil
  end,
})

local function relines(count)
  local info, judge, Object = stage.levelInformation, stage.judgeControl, CS.UnityEngine.Object
  local all = judge.judgeLineControls
  while all._size > count do
    local i = all._size - 1
    Object.Destroy(all._items[i].gameObject)
    all:RemoveAt(i)
    judge.judgeLines:RemoveAt(i)
    info.judgeLines:RemoveAt(i)
  end
  while all._size < count do
    local go = Object.Instantiate(stage.judgeLine)
    go.transform.parent = stage.gameCanvas.transform
    local line = go:GetComponent(CS.JudgeLineControl)
    line.index, line.levelInformation, line.progressControl, line.scoreControl =
      all._size, info, stage.progressControl, stage.scoreControl
    line.Click, line.Drag, line.Hold, line.Flick = stage.Click, stage.Drag, stage.Hold, stage.Flick
    line.ClickHL, line.HoldHL0, line.HoldHL1, line.DragHL, line.FlickHL =
      stage.ClickHL, stage.HoldHL0, stage.HoldHL1, stage.DragHL, stage.FlickHL
    info.judgeLines:Add(go)
    judge.judgeLines:Add(go)
    all:Add(line)
  end
end

-- the chart's offset, the seconds of music before its time 0, changed under the song being played
function phigrospp.offset(seconds)
  local progress, info, moved = stage.progressControl, stage.levelInformation, seconds - stage.chart.offset
  stage.chart.offset, info.offset = seconds, info.offset + moved
  -- the game copies the level's offset once its song is loaded, _offset is -100 until then
  if progress._offset ~= -100 then progress._offset = progress._offset + moved end
end

-- the level as the game lays out a chart: SetInformation rewrites it for the screen in place, so the json is read
-- again. a line alone is laid out behind empty ones, its notes coded for its index, and the sorted notes are rebuilt.
-- given a folder, the whole chart's extras are drawn again from `extras` (none when nil)
function phigrospp.rechart(json, index, extras, folder)
  phigrospp.counts(false)
  local UE, info = CS.UnityEngine, stage.levelInformation
  local mirror = CS.GameInformation.main.levelStartInfo.mirror
  local real, sorted, list = info.judgeLineList, info.chartNoteSortByTime
  if index then
    local line, empty = CS.JudgeLine(), CS.JudgeLine()
    UE.JsonUtility.FromJsonOverwrite(json, line)
    UE.JsonUtility.FromJsonOverwrite(EMPTY, empty)
    if mirror then line:Mirror(stage.chart.formatVersion == 1) end
    list = il2cpp.classof(real)()
    for _ = 1, index do list:Add(empty) end
    list:Add(line)
  else
    local new = CS.Chart()
    UE.JsonUtility.FromJsonOverwrite(json, new)
    phigrospp.offset(new.offset)
    stage.chart = new
    if folder then phigrospp.extras(stage.chart, extras, folder) end
    if mirror then stage.chart:Mirror() end
    list = stage.chart.judgeLineList
  end
  info.judgeLineList, info.chartNoteSortByTime = list, il2cpp.classof(sorted)()
  stage:SortForNoteWithFloorPosition()
  stage:SetCodeForNote()
  stage:SetInformation()
  if index then real:set_Item(index, list._items[index]) else real = list end
  sorted:Clear()
  for i = 0, real._size - 1 do
    sorted:AddRange(real._items[i].notesAbove)
    sorted:AddRange(real._items[i].notesBelow)
  end
  -- the score divides by the notes
  info.judgeLineList, info.chartNoteSortByTime, info.numOfNotes = real, sorted, math.max(1, sorted._size)
  slots(info)
  recharting = true
  stage:SortForAllNoteWithTime()
  recharting = false
  chart.notes = sorted._size
  if not index then relines(real._size) end
  -- Start reads its line's lists, and a new line needs it before notes are made on it
  local all = stage.judgeControl.judgeLineControls
  for i = index or 0, index or all._size - 1 do all._items[i]:Start() end
  renote(stage.judgeControl, stage.progressControl.nowTime, math.huge, preview ~= nil)
end

-- the stage drawn in a part of the screen, { x, y, width, height } from 0 to 1 from its bottom left, or the whole
-- screen. the level's one camera draws all of it, score and pause button too, and a camera under it clears the rest
local clearing, view
function phigrospp.viewport(rect)
  local UE = CS.UnityEngine
  UE.Camera.main.rect, view = rect or { 0, 0, 1, 1 }, rect
  if rect and not il2cpp.alive(clearing) then
    clearing = UE.GameObject("phigrospp-viewport"):AddComponent(UE.Camera)
    clearing.depth, clearing.clearFlags, clearing.cullingMask = -100, 2, 0 -- SolidColor
    clearing.backgroundColor = { 0, 0, 0, 1 }
  elseif not rect and clearing then
    if il2cpp.alive(clearing) then UE.Object.Destroy(clearing.gameObject) end
    clearing = nil
  end
end

-- a reload destroys the clearing camera (at the frame's end), the stage gets the screen back with it
on("unload", function()
  if il2cpp.alive(clearing) then CS.UnityEngine.Camera.main.rect = { 0, 0, 1, 1 } end
end)

-- the level's camera draws the stage (lines, notes, hits) between the dimmed background's canvas and the score's, and
-- touches go through it. zoomed out, the stage gets a camera of its own between the level's one, left with the score,
-- and one under it for the dimmed background. it draws in a band of the screen as wide as the recorder's, so nothing
-- they couldn't see (notes still above the stage) shows
local function layer(go, to)
  go.layer = to
  for i = 0, go.transform.childCount - 1 do go.transform:GetChild(i).gameObject.layer = to end
end

function phigrospp.zoom(z)
  local UE = CS.UnityEngine
  local level, dimmed, ui = UE.Camera.main, UE.GameObject.Find("UI/Canvas"), UE.LayerMask.NameToLayer("UI")
  if not z or z == 1 then
    if not il2cpp.alive(zoomed) then return end
    level.cullingMask = level.cullingMask | zoomed.cullingMask
    layer(dimmed, ui)
    UE.Object.Destroy(zoomed.gameObject)
    zoomed = nil
    return
  end
  if not il2cpp.alive(zoomed) then
    local background = UE.GameObject.Find("BackgroundImage").layer -- only the game's blurring camera draws it
    zoomed = UE.GameObject("phigrospp-stage"):AddComponent(UE.Camera)
    zoomed:CopyFrom(level)
    zoomed.transform:SetParent(level.transform, true)
    zoomed.cullingMask, zoomed.depth = level.cullingMask & ~(1 << ui), level.depth - 0.5
    local behind = UE.GameObject("phigrospp-dimmed"):AddComponent(UE.Camera)
    behind:CopyFrom(level)
    behind.transform:SetParent(zoomed.transform, true)
    behind.cullingMask, behind.depth = 1 << background, level.depth - 0.75
    level.cullingMask = 1 << ui
    layer(dimmed, background)
  end
  band = 1 / z
  zoomed.rect = { 0, (1 - band) / 2, 1, band }
end

-- how much of the screen's height the stage takes: 1 unless phigrospp.zoom drew it smaller
function phigrospp.band()
  return il2cpp.alive(zoomed) and band or 1
end

-- where the stage is drawn: x, y, width and height from 0 to 1 from the screen's bottom left
function phigrospp.stage()
  if il2cpp.alive(zoomed) then return 0, (1 - band) / 2, 1, band end
  if view then return view[1], view[2], view[3], view[4] end
  return 0, 0, 1, 1
end

-- where a point of the screen touches are read from is drawn, once phigrospp.zoom drew the stage smaller. there's no
-- main camera while a replay is judged silently, which turns them all off
function phigrospp.drawn(x, y)
  local main = il2cpp.alive(zoomed) and CS.UnityEngine.Camera.main
  if not main then return x, y end
  local at = zoomed:WorldToScreenPoint(main:ScreenToWorldPoint({ x, y, 0 }))
  return at.x, at.y
end

-- a note of the preview is hit when it comes, as touches would: Perfect, with the game's sounds and effects. a hold
-- running is held even while the preview stands, or the game misses it, and one running from before it has its head
-- hit already
local AUTOPLAY = {
  ClickControl = function(note) note.noteInfor.isJudged = true end,
  DragControl = function(note) note.isJudged = true end,
  FlickControl = function(note) note.noteInfor.isJudgedForFlick = true end,
  HoldControl = function(note)
    note.noteInfor.isJudged, note._safeFrame = true, 2
    if note.noteInfor.realTime < preview.from then note.judged, note.isPerfect = true, true end
  end,
}

-- while the preview runs, the song's time is ours, on the music when it plays. it stands at the music's end
local function run(progress)
  if not preview.rate then return end
  local source, length = progress.audioSource.audioSource, progress._audioLength - progress._offset
  -- the frame preview() ran in is long (the notes are made again), the song starts after it
  if preview.held then preview.held = false else preview.clock = follow(preview.clock, source, preview.rate) end
  if preview.clock - progress._offset >= length then return phigrospp.preview(length) end
  progress.nowTime = preview.clock - progress._offset
end

-- the chart's time and length in seconds and whether time runs, nothing outside of a song. the game reads its
-- music's length at the start, phigrospp.charts.music may have changed it since
function phigrospp.time()
  if not chart then return end
  local progress = stage.progressControl
  local clip = progress.audioSource.audioSource.clip
  local running = preview and preview.rate ~= nil or not preview and progress.isPlaying
  return progress.nowTime, (clip and clip.length or progress._audioLength) - progress._offset, running
end

-- whether an editor holds the song being played
function phigrospp.previewing() return preview ~= nil end

function phigrospp.preview(t, rate, silent)
  if t == nil then return phigrospp.time() end
  local progress = stage.progressControl
  local source = progress.audioSource.audioSource
  if source.clip then progress._audioLength = source.clip.length end
  if t == false then return anew(progress.nowTime) end
  phigrospp.counts(false)
  if not preview then
    if progress.isPlaying then progress:Play(false) end
    progress.pauseBar:SetActive(false)
    progress.pauseCamera.enabled = false
    progress.judgeControl.stopJudge = true
    unscore() -- what a play scored before, as the editor's test, isn't the preview's
    emit("jump", t)
    preview = { hooks = { hook(CS.ProgressControl, "Update", { before = run }) } }
    for class, hit in pairs(AUTOPLAY) do
      preview.hooks[#preview.hooks + 1] = hook(CS[class], "NoteMove", {
        after = function(note)
          if (preview.rate or class == "HoldControl") and note.noteInfor.realTime <= progress.nowTime then hit(note) end
        end,
      })
    end
  end
  preview.from, preview.rate, preview.clock, preview.held = t, rate, t + progress._offset, true
  renote(progress.judgeControl, t, math.huge, true)
  progress.nowTime = t
  source.pitch = rate or 1
  if rate and not silent then
    source.time = math.max(0, preview.clock)
    if not source.isPlaying then source:Play() end -- Play starts a playing source over from 0
  else
    source:Pause()
  end
end
