-- replays: every frame of a song keeps its touches, song time and delta time, and playback feeds them back one frame
-- per frame, so the game judges the same touches at the same times. a replay's result screen only shows, it never saves.
-- every play is kept, as replays/<song id>.<difficulty>/<unix time>.pigeon

local UE = CS.UnityEngine
local Input, Time, Screen, IO = UE.Input, UE.Time, UE.Screen, CS.System.IO
local DIR = phigrospp.root .. "/replays"
local ONLINE = phigrospp.root .. "/online" -- other players' replays downloaded to be watched, until the next load
-- "<song id>\t<difficulty>\t<score>\t<accuracy>\t<fc>" lines: what a record of each chart got while Lua that neither the
-- release key nor the registry vouches for ran, or a tool read or changed the game (phigrospp.tool), "-" for what it
-- didn't get then. sync doesn't send a save record that still has any of it to phigros.tools
local UNRANKED = phigrospp.root .. "/unranked"
local SIGNED = 96 -- phigros.tools keeps a replay with its player's key and signature after it
local file = phigrospp.replayfile
local SEEK_TIME = 0.008 -- seconds of a screen frame the recorded frames may take while seeking
local JUDGE_TIME = 0.05 -- the same while a replay is judged before it plays, only a progress bar moves then
local STARTED = 1e-4 -- seconds of song time, the game holds it at 1e-5 until its music plays
local JUMPED = 0.5 -- seconds between two frames that only a jump of the song makes
local DELAY = 2 -- seconds of a followed stream kept ahead of what plays, so frames coming late don't stall it
local SMOOTH = 1.5 -- screen frames a recorded frame stays on screen from which the song is drawn through it
local DIM = 0.75 -- how dark the screen is at its edges above and below the band a wider screen's replay plays in
local FADED = 0.3 -- how much of that is left where the band starts

if IO.Directory.Exists(ONLINE) then IO.Directory.Delete(ONLINE, true) end

-- the replay as it's uploaded, signed with the player's key. what's signed starts with the file's version
function file.sign(data)
  local identity = phigrospp.identity
  return data .. identity.public() .. identity.sign(("phigros++ replay v%d"):format(file.header(data).version) .. "\0" .. data)
end

local record = setting("Record replays", true, { category = "Replays", hint = "Watch your plays again from the song list" })

local level, mode = UE.Object.FindObjectOfType(CS.LevelControl) -- the song a reload comes during, which isn't recorded
local control = level and level.progressControl -- its ProgressControl, read by hooks the game calls very often
local audio = control and control.audioSource -- and its music player
local parts -- the components judging the song, see judging()
local armed, watchNext -- the replay the next song start watches
local whose -- the name#number of the player of the replay started by watch()
local judged = {} -- the replays (by path) whose marks are known since the game started, see on("song")
-- the play's recorder (from its song or restart to leaving it), its hits' timing, and the play just kept until its
-- result screen compares it with the record
local rec, timed, kept
local clock -- the AudioSource of the song recorded
local playback, serving, touching, hooks, simulating, enabled, cross, unjudged -- watching
local followed -- the stream of another player's play being followed: { player =, header =, frames =, over = }

-- a mod can change what the game says it plays: a difficulty is two capitals, so no folder is another file's name
local function folder(id, difficulty)
  local name = ("%s.%s"):format(id, difficulty)
  if name:find("[%c/]") or not (difficulty:find("^%u%u$") or difficulty == "Legacy") then
    error("the song or its difficulty has an unusable name")
  end
  return DIR .. "/" .. name
end
local function place(id, difficulty, date) return ("%s/%d.pigeon"):format(folder(id, difficulty), date) end

-- the result fields a replay keeps and compares when it's watched (accuracy is kept too, as an f32 for showing)
local RESULT = { "score", "maxcombo", "perfect", "good", "bad", "miss", "early", "late" }
local HR, HARDER = 16, phigrospp.versionNumber("1.6.1") -- Hard Rock's bit, the version it got its new windows

-- android's unity reports positions on the 1/1024 pixel grid replays code, ios scales them to any float
local function snap(v) return math.floor(v * 1024 + 0.5) / 1024 end

local NONE = {} -- no touches, for the recorder which only reads them

-- none: what's given back without touches, a new list unless said
local function readTouches(none)
  if Input.touchCount == 0 then return none or {} end -- Input.touches makes an array each time
  local list, all = {}, Input.touches
  for i = 0, #all - 1 do
    local t = all[i]
    list[i + 1] = { id = t.m_FingerId, phase = t.m_Phase, x = snap(t.m_Position.x), y = snap(t.m_Position.y) }
  end
  return list
end

-- the touches of this frame, replayed ones while watching (none while the game pauses the replay or judges it first)
function touches()
  if not serving then return readTouches() end
  return control.isPlaying and not playback.judging and serving.touches or {}
end

-- from on("song") on: its frames are only served once the replay plays
function replaying() return mode == "watch" end

-- what every replay was played with, read once: see the header of coo's replay
local environment, game, unsigned

local function gameVersion()
  game = game or CS.CloudSaveSummary.FromLocalSave().GameVersion
  return game
end

local function played()
  if environment then return environment end
  local files, recurse = {}, IO.EnumerationOptions()
  recurse.RecurseSubdirectories = true
  for _, dir in ipairs({ "mods", "core" }) do
    local path = phigrospp.root .. "/" .. dir
    if IO.Directory.Exists(path) then
      local found = IO.Directory.GetFiles(path, "*", recurse)
      for i = 0, #found - 1 do
        local data = IO.File.ReadAllBytes(found[i])
        files[#files + 1] = found[i]:sub(#phigrospp.root + 2) .. ":" .. phigrospp.hex(phigrospp.crypto.sha512(il2cpp.unbytes(data)):sub(1, 4))
      end
    end
  end
  unsigned = #files > 0 -- every file of mods/ and core/ is the player's own
  for repo, mod in pairs(phigrospp.mods.installed) do
    if mod.enabled then
      files[#files + 1] = ("installed/%s@%s"):format(repo, mod.version)
      unsigned = unsigned or not phigrospp.mods.registry.listed[repo]
    end
  end
  table.sort(files)
  environment = { game = gameVersion(), phigrospp = phigrospp.version,
    device = UE.SystemInfo.deviceModel, os = phigrospp.system(),
    refresh = phigrospp.refreshRate(), fps = phigrospp.targetFrameRate(),
    files = table.concat(files, ","), dpi = Screen.dpi }
  return environment
end

-- the Touch structs Input.touches returns while watching
local function structs(list)
  local out = {}
  for i, t in ipairs(list) do
    local position = { t.x, t.y }
    out[i] = { m_FingerId = t.id, m_Position = position, m_RawPosition = position, m_Phase = t.phase, m_TapCount = 1 }
  end
  return out
end

-- the frame being played, with its touches as Input.touches returns them (made for it alone, frames keep none)
local function offer(frame)
  serving, touching = frame, frame and structs(frame.touches)
end

-- the recorded touches and delta time while the song plays. paused by the game, it gets the real ones, for its pause
-- menu (Resume, Retry, Back)
local function live() return control.isPlaying end

-- the lines as the last recorded frame left them: the next one measures the fingers against their position and
-- theta (JudgeControl.GetFingerPosition) before it moves them
local function keep(p)
  local judge = level.judgeControl
  p.kept = {}
  for i = 0, judge.judgeLines._size - 1 do
    p.kept[i] = { judge.judgeLines._items[i].transform.localPosition, judge.judgeLineControls._items[i].theta }
  end
end

local function settle(p)
  if not p.kept then return end
  local judge = level.judgeControl
  for i = 0, #p.kept do
    judge.judgeLines._items[i].transform.localPosition, judge.judgeLineControls._items[i].theta =
      p.kept[i][1], p.kept[i][2]
  end
  p.kept = nil
end

-- on a frame drawn between two recorded ones the notes move and none judges itself. every recorded frame pays a
-- call per note near its time for these, so a seek drops them
local NOTES = { "ClickControl", "DragControl", "HoldControl", "FlickControl" }
local function unjudge(on)
  if on == (unjudged ~= nil) then return end
  if not on then
    for _, id in ipairs(unjudged) do unhook(id) end
    unjudged = nil
    return
  end
  unjudged = {}
  for i, class in ipairs(NOTES) do
    unjudged[i] = hook(CS[class], "Judge", { skip = function() return playback.drawing end })
  end
end

local function serve()
  local mute = { skip = function() return simulating end }
  hooks = {
    hook(Input, "get_touches", { after = function() if live() then return touching end end }),
    -- a drawn frame takes no time: a hold's sparks tick with the recorded frames
    hook(Time, "get_deltaTime", { after = function()
      if live() then return playback.drawing and 0 or serving.dt end
    end }),
    -- the recorded taps on the pause button don't pause, its cross quits (see quitButton)
    hook(CS.JudgeControl, "CheckPause", { skip = function() return true end }),
    -- the game derives its time (and the progress bar) from the music player's clock, so that clock is set first.
    -- the exact time is written after, since (t + offset) - offset can round
    hook(CS.ProgressControl, "Update", {
      before = function(self)
        settle(playback)
        audio.time = serving.t + self._offset
      end,
      after = function(self) self.nowTime = serving.t end,
    }),
    hook(CS.SEPlayer, "PlayHit", mute),
    hook(CS.SEPlayer, "PlayNA", mute),
  }
end

-- the header of the replay a song plays or is about to play
local loaded
local function watchedHeader()
  local path = watchNext or playback and playback.path
  if not path then return followed and followed.header end
  if not loaded or loaded.path ~= path then loaded = { path = path, header = file.header(phigrospp.read(path)) } end
  return loaded.header
end

-- while the game lays a replay's chart out, it gets the screen the replay was played on: lines, note sizes and the
-- flick speed come from Screen's size and dpi, the notes' spread from the size GameInformation kept at launch, which
-- LevelControl's start reads (the rest of that start needs the real Screen). lines and notes are laid out in the
-- chart's own play area (phigrospp.box), touches on the whole screen
local laying, layout = 0, nil
-- the game reads Screen all the time: it's only hooked from the first chart laid out on another screen until the
-- levels are left
local screened
local function screen()
  if screened then return end
  screened = {}
  for method, field in pairs({ get_width = "width", get_height = "height", get_dpi = "dpi" }) do
    screened[#screened + 1] = hook(Screen, method, { after = function() if layout then return layout[field] end end })
  end
end
on("scene", function(name)
  if name == "Level" or not screened then return end
  for _, id in ipairs(screened) do unhook(id) end
  screened = nil
end)
for _, m in ipairs({ { CS.JudgeLineControl, "Start", true }, { CS.JudgeLineControl, "CreateNote", true }, { CS.FingerManagement, "Start" } }) do
  hook(m[1], m[2], {
    before = function()
      laying, layout = laying + 1, watchedHeader()
      if m[3] then layout = phigrospp.box(layout or Screen) or layout end
      if layout then screen() end
    end,
    after = function()
      laying = laying - 1
      if laying == 0 then layout = nil end
    end,
  })
end

-- the start mirrors the chart when the song list's Mirror is on: a replay's chart is mirrored as it was played
local real
hook(il2cpp.find("%f[%w]LevelControl%.<Start>")[1], "MoveNext", {
  before = function()
    local h, info = watchedHeader(), CS.GameInformation.main
    if not h then return end
    info.levelStartInfo.mirror = h.mirror == 1
    real = { info.screenW, info.screenH }
    info.screenW, info.screenH = h.width, h.height
  end,
  after = function()
    if not real then return end
    local info = CS.GameInformation.main
    info.screenW, info.screenH, real = real[1], real[2], nil
  end,
})

-- touches of another screen moved to where they meet the same world point through this screen's camera, which shows
-- 5 units up and down from the middle and as much across as its aspect allows
local function moveTouches(h, frames)
  local width, height = Screen.width, Screen.height
  if h.width == width and h.height == height then return end
  local k = h.width / h.height / (width / height)
  for _, frame in ipairs(frames) do
    for _, t in ipairs(frame.touches) do
      t.x, t.y = ((t.x / h.width * 2 - 1) * k + 1) / 2 * width, t.y / h.height * height
    end
  end
end

-- the fingers of a frame kept still, for a moment the replay waits through
local function still(frame)
  local list = {}
  for _, t in ipairs(frame.touches) do
    if t.phase ~= 3 and t.phase ~= 4 then list[#list + 1] = { id = t.id, phase = 2, x = t.x, y = t.y } end -- Stationary
  end
  return { t = frame.t, dt = frame.dt, touches = list }
end

-- the game's pause button is a cross while watching, a real tap on it quits
local function quitButton()
  local icon = level.judgeControl.pauseRing.transform.parent
  icon:GetComponent(UE.UI.Image).sprite = phigrospp.ui.icon("x")
  cross = icon:GetComponent(UE.RectTransform)
end

local function unserve()
  unjudge(false)
  for _, id in ipairs(hooks or {}) do unhook(id) end
  hooks, playback = nil, nil
  offer(nil)
end

-- the components judging a song, in the order Unity updates them. while they're off the song stands still
local function judging()
  if parts then return parts end
  local judge = level.judgeControl
  parts = { level.progressControl, judge.fingerManagement, judge, judge.noteUpdateManager }
  return parts
end

local function setJudging(on)
  if on == enabled then return end
  enabled = on
  for _, component in ipairs(judging()) do component.enabled = on end
end

-- the music plays along at normal and slow speeds, from where the replay is, and waits otherwise
local function music(p)
  local source = audio.audioSource
  if p.paused or p.starved or p.target or p.still or p.speed > 1 then return source:Pause() end
  source.time = p.frames[math.max(p.cursor, 1)].t + level.progressControl._offset
  source.pitch = p.speed * phigrospp.speed() -- a replay of Half Time or Nightcore sounds like it was played
  source:UnPause()
end

-- the recorded 3, 2, 1 after a pause: the song stands still and JudgeControl waits as it does while the game's music
-- doesn't play (stopJudge takes the same way out), the music too
local function stand(p, frame)
  if frame.still == p.still then return end
  p.still = frame.still
  level.judgeControl.stopJudge = p.still or false
  music(p)
end

-- Unity goes on with the next component when one throws, as JudgeControl does past the 20 fingers its lines hold
local function update(component) pcall(component.Update, component) end

-- recorded frames played inside the current screen frame: the game's per-frame judging and scoring steps with the song
-- time set like the hook does, hit sounds muted
local function simulate(p, n)
  local _, fingers, judge, notes = table.unpack(judging())
  local score = level.scoreControl
  simulating = true
  local stop = now() + (p.judging and JUDGE_TIME or SEEK_TIME)
  settle(p)
  for _ = 1, n do
    if now() > stop then break end
    p.cursor = p.cursor + 1
    local frame = p.frames[p.cursor]
    offer(frame)
    control.nowTime = frame.t
    stand(p, frame)
    update(fingers)
    update(judge)
    update(notes)
    -- the game samples its max combo there once a frame: skipped, a simulated frame's peak would be lost
    update(score)
  end
  simulating = false
end

-- a recorded frame staying on screen (the player's game lagged, or the replay plays slowly) is drawn through: the
-- song goes on to where the replay is by the game's own update of its lines and notes, nothing is judged, and
-- settle() puts the lines back before the next recorded frame
local function draw(p)
  local to = p.frames[p.cursor + 1]
  if p.cursor < 1 or not to or to.still or p.target or p.paused or p.starved or p.credit <= 0 then return end
  local from = p.frames[p.cursor].t
  local gap = to.t - from
  if gap > JUMPED or gap <= SMOOTH * p.speed * phigrospp.speed() / p.rate then return end
  if not p.kept then keep(p) end
  unjudge(true)
  p.drawing, control.nowTime = true, math.min(from + p.credit, to.t)
  update(judging()[4])
  p.drawing = false
end

-- the song's seconds a recorded frame took: the song's own time when it ran on to it, the frame's otherwise (before
-- the music, through a 3, 2, 1, over a jump)
local function span(p, i)
  local frame = p.frames[i]
  local d = i > 1 and not frame.still and frame.t - p.frames[i - 1].t or 0
  return d > 0 and d <= JUMPED and d or frame.dt * phigrospp.speed()
end

-- what the coming screen frame plays: k recorded frames, the first by the game's own update and the others simulated
-- at its end. JudgeControl only judges once the music plays, which happens on its own clock, so until then k is 1
local function plan(p)
  local left = math.min(#p.frames, p.target or math.huge) - p.cursor
  local k = p.target and left or 0
  if not (p.target or p.paused or p.starved) then
    -- as much of the song as the screen frame lasted: a frame each when the screen runs at the recorded rate (see
    -- on("song")), more when it can't go that fast, none while a frame the player's game took long over lasts
    p.credit = p.credit + p.speed * phigrospp.speed() * Time.unscaledDeltaTime
    while k < left and p.credit >= span(p, p.cursor + k + 1) do
      k = k + 1
      p.credit = p.credit - span(p, p.cursor + k)
    end
    if k == left then p.credit = 0 end
  end
  if audio.CurrentStatus ~= 0 then k = math.min(k, 1) end
  p.live, p.extra = k > 0, math.max(k - 1, 0)
  setJudging(p.live)
end

-- the song back at its start, every note unjudged and nothing scored, then played fast up to target. the frames from
-- before the music started are always passed, the music only follows a replay once it plays
local function rewind(p, target)
  unjudge(false)
  p.kept = nil
  phigrospp.restart()
  p.cursor, p.credit, p.extra, p.live, p.target = 0, 0, 0, true, math.max(target, p.first)
  offer(p.frames[1])
  stand(p, serving)
  setJudging(true)
  music(p)
end

local unranked = {}
if IO.File.Exists(UNRANKED) then
  for line in phigrospp.read(UNRANKED):gmatch("[^\n]+") do
    -- 1.12.2 and older only wrote the score
    local chart, s, a, c = line:match("^([^\t]+\t[^\t]+)\t([^\t]+)\t?([^\t]*)\t?([^\t]*)$")
    unranked[chart] = { s = tonumber(s), a = tonumber(a), c = tonumber(c) }
  end
end

-- whether every mod a replay was played with ("installed/<repo>@<version>", or a file of the player's own) is one the
-- catalog reviewed: any other could have made it, of any score
local function reviewed(files)
  for name in files:gmatch("[^,]+") do
    if not phigrospp.mods.registry.listed[name:match("^installed/([^@]+)@")] then return false end
  end
  return true
end

-- the replays of a chart and control of the one being watched, for the picker and the player on screen
phigrospp.replay = {
  -- whether one of records() still has something that doesn't rank (see UNRANKED)
  unranked = function(r)
    local mark = unranked[r.id .. "\t" .. r.difficulty]
    return mark ~= nil and (mark.s == r.score or mark.a == r.accuracy or mark.c == 1 and r.fc)
  end,
  -- the save is getting a better record for a chart: what's better in it, as the game names it (s, a, c)
  saving = function(id, difficulty, better)
    played()
    if not (unsigned or phigrospp.evaluated or phigrospp.tool()) then return end
    local at = id .. "\t" .. difficulty
    unranked[at] = unranked[at] or {}
    for field, value in pairs(better) do unranked[at][field] = value end
    local lines = {}
    for chart, mark in pairs(unranked) do
      lines[#lines + 1] = ("%s\t%s\t%s\t%s\n"):format(chart, mark.s or "-", mark.a and ("%.17g"):format(mark.a) or "-",
        mark.c or "-")
    end
    phigrospp.write(UNRANKED, table.concat(lines))
  end,
  -- { path =, header = } of every replay of the chart in this version's format, in no particular order
  list = function(id, difficulty)
    local dir, list = folder(id, difficulty), {}
    if not IO.Directory.Exists(dir) then return list end
    local paths = IO.Directory.GetFiles(dir, "*")
    for i = 0, #paths - 1 do
      local data = phigrospp.read(paths[i])
      if file.current(data) then list[#list + 1] = { path = paths[i], header = file.header(data) } end
    end
    return list
  end,
  -- whether the device has the player's replay of that date, or had it until they deleted it
  known = function(id, difficulty, date) return IO.File.Exists(place(id, difficulty, date)) end,
  -- done(path) once a replay of phigros.tools is on the device, done(nil, why) when it can't be watched
  download = function(sha256, done)
    local path = ("%s/%s.pigeon"):format(ONLINE, sha256)
    if IO.File.Exists(path) then return done(path) end
    phigrospp.request("GET", "/api/replays/" .. sha256, nil, function(status, body)
      if status ~= 200 then return done(nil, "phigros.tools can't be reached") end
      if not file.current(body) then return done(nil, "This replay is from another version of Phigros++") end
      IO.Directory.CreateDirectory(ONLINE)
      phigrospp.write(path, body:sub(1, -SIGNED - 1))
      done(path)
    end)
  end,
  -- starts that replay of player (name#number, nil when unknown) from any screen, as phigrospp.play does its chart
  watch = function(path, player)
    local h = file.header(phigrospp.read(path))
    armed, whose = path, player
    phigrospp.play(h.id, h.difficulty, h.mods, h.seed)
  end,
  -- plays another player's play as it's streamed (rooms): feed() takes each part chunk() made of it, the first one
  -- starts its chart, feed() with nothing says it's over. follow() with nothing stops following
  follow = function(player, id)
    if not player and playback and playback.stream then phigrospp.leave() end
    followed = player and { player = player, id = id, frames = {} }
  end,
  feed = function(data)
    if not followed then return end
    if not data then
      followed.over = true
      return
    end
    local h, frames = file.decode(data)
    moveTouches(h, frames)
    table.move(frames, 1, #frames, #followed.frames + 1, followed.frames)
    if followed.header then return end
    followed.header = h
    phigrospp.play(h.id, h.difficulty, h.mods, h.seed)
  end,
  -- an empty file takes its place, so the copy phigros.tools has of it isn't listed again
  delete = function(id, difficulty, date)
    local path = place(id, difficulty, date)
    IO.Directory.CreateDirectory(folder(id, difficulty))
    phigrospp.write(path, "")
    phigrospp.emit("replays", path)
  end,
  -- the best entry of a list() for each set of modifiers its replays rank with, by their bits. Hard Rock
  -- took challenge mode's windows in 1.6.1, and phigros.tools judged its older plays again: they're no bests here
  bests = function(list)
    local bests = {}
    for _, entry in ipairs(list) do
      local h = entry.header
      local mods = phigrospp.modifiers.ranked(h.mods)
      local judgedAgain = h.mods & HR ~= 0 and phigrospp.versionNumber(h.phigrospp) < HARDER
      if mods ~= 0 and not judgedAgain and (not bests[mods] or h.score > bests[mods].header.score) then
        bests[mods] = entry
      end
    end
    return bests
  end,
  state = function() return playback end,
  -- the cross quitting the replay, in the game's UI
  cross = function() return cross end,
  -- the game paused the song (its pause menu is open)
  halted = function() return not live() end,
  pause = function(paused)
    playback.paused = paused
    music(playback)
  end,
  speed = function(speed)
    playback.speed = speed
    music(playback)
  end,
  -- forward plays fast up to the frame, backward does that from the song's start
  seek = function(frame)
    local p = playback
    frame = math.max(1, math.min(frame, #p.frames))
    if frame > p.cursor then
      p.target = frame
      unjudge(false)
      return music(p)
    end
    rewind(p, frame)
  end,
  -- the song again from its start for the player to play, loaded like the pause menu's Retry does
  takeover = function()
    playback.taken = true
    UE.SceneManagement.SceneManager.LoadScene("Level")
  end,
}

-- every step of the result screen that saves or unlocks something (LevelOverControl.<Start>d__N.MoveNext calls
-- these and display ones only). a replay skips them all, so its result screen shows without counting. the first
-- closure class is Start's, its number changes with game updates
local START = il2cpp.find("^LevelOverControl%.<>c__DisplayClass%d+_0$")[1]
local SAVING = {
  { START, "<Start>g__UpdateRecord|18" }, { START, "<Start>g__SetNewbestInNormalPlaying|19" },
  { START, "<Start>g__HandleFirstRun|4" }, { START, "<Start>g__HandleTutorialPlaying|5" },
  { START, "<Start>g__Handle92wRequirement|6" }, { START, "<Start>g__HandlePassRequirement|7" },
  { START, "<Start>g__HandleSpasmodicEvent|8" }, { START, "<Start>g__HandleIgalltaUnlock|9" },
  { START, "<Start>g__HandleIgalltaReplay|10" }, { START, "<Start>g__HandleCraveWaveEvent|11" },
  { START, "<Start>g__HandleLuminescenceEvent|12" }, { START, "<Start>g__HandleRandomUnlock|13" },
  { START, "<Start>g__HandleTrueHomeTrueWorldEvent|15" }, { START, "<Start>g__HandelAmetrineEvent|16" },
  { START, "<Start>g__HandlePetrichorEvent|17" }, { CS.LevelOverControl, "HandleC9ImplexroughUnlock" },
  { CS.LevelOverControl, "HandleC9EvanescentUnlock" }, { CS.LevelOverControl, "HandleAboutTheUniverseUnlock" },
  { CS.LevelOverControl, "GetCollection" },
}
local blockers, watched

-- from the start of a replay, a custom chart or a play with modifiers until the song list, its result screen saves
-- nothing, and a replay's retry watches again
local function protect(replay)
  watched = replay
  if blockers then return end
  local all = {}
  for _, saving in ipairs(SAVING) do
    all[#all + 1] = hook(saving[1], saving[2], { skip = function() return true end })
  end
  blockers = all
end

-- the player of the replay watched or whose result shows (false when unknown), nil when none is
function phigrospp.replay.by()
  if blockers and watched then return whose or false end
end

local function unprotect()
  for _, id in ipairs(blockers or {}) do unhook(id) end
  blockers = nil
end

-- whether the song being played counts: a watched replay doesn't, nor a play given counts(false), which from then on
-- isn't recorded and whose result screen shows without saving
local uncounted
function phigrospp.counts(value)
  if value == false and mode ~= "watch" then
    mode, uncounted = nil, true
    protect(false)
  end
  return mode ~= "watch" and not uncounted
end

-- a wider screen's replay plays in a band of this one (phigrospp.zoom): the screen above and below it is dimmed,
-- under the score, so the stage's edges show
local fade -- a sprite going from opaque at its top to FADED at its bottom
local function dim()
  local canvas = level.levelUICont.score.transform:GetComponentInParent(UE.Canvas, true).rootCanvas.transform
  -- the canvas is in the world and its own rect is a dot: the screen's top right corner, in its units
  local corner = canvas:InverseTransformPoint(UE.Camera.main:ViewportToWorldPoint({ 1, 1, 0 }))
  local high = (1 - phigrospp.band()) * corner.y
  fade = fade or phigrospp.sprite(64, function(_, y)
    local t = (y + 31.5) / 63
    return 0.5 - (FADED + (1 - FADED) * t * t * (3 - 2 * t))
  end)
  for _, side in ipairs({ 1, -1 }) do
    -- the bottom one is the top one upside down
    local bar = phigrospp.ui.rect(canvas, "phigrospp-band", { 0, side * (corner.y - high / 2) },
      { 2 * corner.x, high }, { 0, 0, 0, DIM }, { 0.5, 0.5 })
    bar.sprite = fade
    bar.transform.localScale = { 1, side, 1 }
    bar.transform.anchorMin, bar.transform.anchorMax = { 0.5, 0.5 }, { 0.5, 0.5 }
    bar.transform:SetAsFirstSibling()
    bar.gameObject.layer = canvas.gameObject.layer
  end
end

on("song", function(chart)
  -- a play finished without a result screen (the chariot's in chapter 8) leaves kept behind
  level, enabled, uncounted, clock, parts, kept = UE.Object.FindObjectOfType(CS.LevelControl), true, nil, nil, nil, nil
  control = level.progressControl
  audio = control.audioSource
  local path = watchNext
  watchNext = nil
  local header, frames
  if path then
    header, frames = file.decode(phigrospp.read(path))
    moveTouches(header, frames)
  elseif followed and followed.header then
    header, frames, whose = followed.header, followed.frames, followed.player
  end
  if header then
    -- the rate it was played at, which the screen's reported refresh rate isn't always (60 Hz on the tablet at 120),
    -- and the frame its music started at
    local seconds, first = 0, 1
    for i, frame in ipairs(frames) do
      seconds = seconds + frame.dt
      if frame.t < STARTED then first = i + 1 end
    end
    local rate = #frames / seconds
    phigrospp.frameRate(rate)
    protect(true)
    quitButton()
    -- laid out as the recorder's screen, a wider one shows whole: the stage zooms out until its width fits, as the
    -- game fits a narrow screen
    phigrospp.zoom(math.max(1, header.width / header.height / (Screen.width / Screen.height)))
    mode = "watch"
    playback = { path = path, stream = not path and followed or nil, header = header, frames = frames, rate = rate,
      cursor = 0, credit = 0, live = true, extra = 0, speed = 1, paused = false, first = first }
    -- the game stops the music for good where it ends, a replay ends where its frames do and can go back until then
    level.levelInformation.canLevelOver = false
    if path and not judged[path] then
      -- the first time, it's played through fast and silently, so the seek bar marks every good, bad and miss before
      -- it plays again from its start
      playback.judging, playback.target = true, #frames - 1
    elseif not path then
      -- a stream waits to be DELAY ahead, and one followed late is judged silently up to there first
      local behind = #frames - math.floor(rate * DELAY)
      playback.starved = true
      if behind > first then playback.judging, playback.target = true, behind end
    end
    if playback.judging then
      playback.cameras = UE.Camera.allCameras -- nothing of it is drawn
      for i = 0, #playback.cameras - 1 do playback.cameras[i].enabled = false end
    end
    print(("replay: watching %s, %d frames"):format(path or followed.player, #frames))
  else
    local modded = phigrospp.modifiers.ranked(phigrospp.modifiers.play()) ~= 0
    if phigrospp.charts.custom(chart.id) or modded then protect(false) else unprotect() end
    mode, rec, timed = "record", file.recorder(), { sum = 0, n = 0 }
  end
end)

local pausing -- the song was paused since the last frame

-- runs at the end of every frame, after the game's updates
on("update", function()
  if not mode then return end
  local progress = control
  -- the game still judges the frame its pause button is tapped in, with that tap. the song moved in it, which it
  -- doesn't when the app going away pauses it
  local last = mode == "record" and pausing and progress.nowTime ~= rec:time()
  pausing = nil
  if not progress.isPlaying and not last then return end
  if mode == "record" then
    clock = clock or audio.audioSource
    rec:push(progress.nowTime, Time.deltaTime, readTouches(NONE), Time.unscaledDeltaTime, Time.timeScale,
      Time.realtimeSinceStartup, clock.time, math.floor(now() * 1e6 + 0.5),
      math.floor(UE.AudioSettings.dspTime * 1e6 + 0.5), UE.Application.isFocused)
    return
  end
  local p = playback
  if not p or p.ended then return end
  for i = 0, Input.touchCount - 1 do
    local touch = Input.GetTouch(i)
    if touch.m_Phase == 0 and phigrospp.pauseButton(touch.m_Position.x, touch.m_Position.y) then return phigrospp.leave() end -- Began
  end
  -- resumed from the game's pause menu, the song stands still until the music plays again after its 3, 2, 1
  if p.countdown then
    if audio.CurrentStatus ~= 0 then
      offer(still(p.frames[math.max(p.cursor, 1)]))
      return
    end
    p.countdown = nil
  end
  -- a custom song's music can still be decoding once the frames before it are passed, none would be judged until then
  if p.cursor == p.first - 1 and audio.CurrentStatus ~= 0 then
    p.live = false
    setJudging(true)
    return offer(still(p.frames[math.max(p.cursor, 1)]))
  end
  if p.starved and not p.target and (#p.frames - p.cursor >= p.rate * DELAY or p.stream.over) then
    p.starved = false
    if p.dry then print(("replay: the stream of %s was late, held %.1f s"):format(p.stream.player, now() - p.dry)) end
    p.dry = nil
    music(p)
  end
  if p.live then
    p.cursor = p.cursor + 1
    -- the play jumped there (phigrospp.jump), its music follows
    if p.cursor > p.first and p.frames[p.cursor].t - p.frames[p.cursor - 1].t > JUMPED then music(p) end
  end
  if not hooks then serve() end
  -- the camera only has its final size once the song plays, and isn't Camera.main while a first pass hides it
  if not (p.dimmed or p.judging) then
    p.dimmed = true
    if phigrospp.band() < 1 then dim() end
  end
  if p.extra > 0 then simulate(p, p.extra) end
  if p.judging and p.cursor >= p.target then
    p.judging = nil
    for i = 0, #p.cameras - 1 do p.cameras[i].enabled = true end
    if not p.stream then
      judged[p.path] = true
      return rewind(p, 1)
    end
  end
  if p.target and p.cursor >= p.target then
    p.target = nil
    music(p)
  end
  draw(p)
  plan(p)
  progress.nowTime = p.frames[p.cursor].t
  offer(p.frames[p.cursor + 1])
  if serving then
    stand(p, serving)
    return
  end
  -- a stream holds still until more of it comes
  if p.stream and not p.stream.over then
    p.starved, p.dry = true, p.dry or now()
    offer(still(p.frames[p.cursor]))
    return music(p)
  end
  -- a recording stops where the game ended the song, so the replay ends it there too and holds that last moment,
  -- whatever the music's clock says
  p.ended = true
  offer({ t = p.frames[p.cursor].t, dt = p.frames[p.cursor].dt, touches = {} })
  setJudging(true)
  progress:StartCoroutine(progress:LevelOver())
end)

-- nothing is recorded while paused, the replay knows when it was
for kind, name in ipairs({ "pause", "resume" }) do
  on(name, function()
    if mode ~= "record" then return end
    rec:event(kind, math.floor(now() * 1e6 + 0.5))
    pausing = kind == 1
  end)
end

-- a play restarted in place is recorded from its new start
on("restart", function()
  if mode == "record" then rec, timed = file.recorder(), { sum = 0, n = 0 } end
end)

-- a hit's timing accuracy as phigros.tools counts it (timingAccuracy of coo's src/judge/root.zig), a play's is their average:
-- 1 on time, 0 at the edge of a bad of normal play (challenge mode too) or Easy. nil unless a tap or a hold's head is hit
local TIMED = { tap = true, hold = true }
function phigrospp.replay.timing(hit)
  if not TIMED[hit.note] or hit.judgement == "miss" then return nil end
  return 1 - math.abs(hit.offset or 0) / (phigrospp.modifiers.play() & 2 ~= 0 and 308 or 220) -- EZ
end

on("hit", function(hit)
  local timing = mode == "record" and phigrospp.replay.timing(hit)
  if timing then timed.sum, timed.n = timed.sum + timing, timed.n + 1 end
end)

-- the best timing accuracy among the plays of the best score of each chart, set of modifiers and fan chart file. a
-- play tying that score is only worth sending when its timing beats it, phigros.tools then ranks it above
local TIMINGS = DIR .. "/timings"
local timings
local function sharper(h)
  -- 1.9.5 and older wrote a play of a chart without notes with a score of nan, which isn't json
  timings = timings or IO.File.Exists(TIMINGS) and
    phigrospp.json.decode((phigrospp.read(TIMINGS):gsub('"score":%-?nan', '"score":0'))) or {}
  local key = ("%s.%s.%d.%s"):format(h.id, h.difficulty, h.mods, h.hash)
  local timing = timed.n > 0 and timed.sum / timed.n * 100 or 0
  local had = timings[key]
  if had and (had.score > h.score or had.score == h.score and had.timing >= timing) then return false end
  timings[key] = { score = h.score, timing = timing }
  phigrospp.write(TIMINGS, phigrospp.json.encode(timings))
  return true
end

-- the header of the play being recorded, with its result. a part of it streamed leaves out how it was played, which
-- takes reading every file, but its game (a room's play is judged on that version), where a fan chart is from and
-- the mods dressing the game, which older versions watching it can't read
local NOWHERE = { site = "", id = "", hash = "" }
local function header(result, streamed)
  local chart, mods, seed = playing(), phigrospp.modifiers.play()
  local source = not streamed and phigrospp.charts.source(chart.id, chart.difficulty) or NOWHERE
  local h = { id = chart.id, difficulty = chart.difficulty, width = Screen.width, height = Screen.height,
    date = os.time(), duration = rec:time(), accuracy = result.accuracy,
    offset = level.progressControl._offset, mirror = chart.mirror and 1 or 0,
    challenge = level.progressControl._inChallengeMode and 1 or 0, mods = mods, seed = seed, site = source.site,
    chart = source.id, hash = source.hash, skin = streamed and "" or phigrospp.skins() }
  for _, field in ipairs(RESULT) do h[field] = result[field] end
  local how = streamed and { game = gameVersion(), phigrospp = "", device = "", os = "", refresh = 0, fps = 0,
    files = "", dpi = Screen.dpi } or played()
  for key, value in pairs(how) do h[key] = value end
  return h
end

-- the frames recorded after the first `from` as a replay of their own with their pauses, and how many are recorded
-- now: a play is streamed with it (rooms). nil while nothing new was
function phigrospp.replay.chunk(from)
  if mode ~= "record" or rec:count() <= from then return nil, from end
  return rec:chunk(header(stats(), true), from), rec:count()
end

-- a watched replay checks it gave the recorded result, a recorded play is written with its result (when it's on)
on("finish", function(result)
  if mode == "watch" and not playback.stream then
    local h, differences = playback.header, {}
    for _, field in ipairs(RESULT) do
      if result[field] ~= h[field] then
        differences[#differences + 1] = ("%s %s, recorded %s"):format(field, result[field], h[field])
      end
    end
    print("replay: " .. (#differences == 0 and "same result as recorded" or table.concat(differences, ", ")))
  end
  if mode ~= "record" then return end
  local chart, mods = playing(), phigrospp.modifiers.ranked(phigrospp.modifiers.play())
  local dir = folder(chart.id, chart.difficulty)
  local tool = phigrospp.tool()
  if tool then phigrospp.emit("tool", tool) end
  if not record() or math.type(result.score) ~= "integer" then return end -- a mod can make it infinite
  local h = header(result)
  IO.Directory.CreateDirectory(dir)
  -- the best the player had on the chart with these modifiers, which is only what their replays say. so is their
  -- best on a fan chart, among the replays of the same file of it
  local had = {}
  for _, r in ipairs(phigrospp.replay.list(chart.id, chart.difficulty)) do
    if unsigned or reviewed(r.header.files) then had[#had + 1] = r end
  end
  local best = mods ~= 0 and phigrospp.replay.bests(had)[mods]
  local sharp, beaten = sharper(h), h.site == ""
  for _, r in ipairs(had) do
    local score = phigrospp.modifiers.ranked(r.header.mods) == 0 and r.header.hash == h.hash and r.header.score
    beaten = beaten or score and (score > h.score or score == h.score and not sharp)
  end
  local path, data = place(chart.id, chart.difficulty, h.date), rec:encode(h)
  phigrospp.write(path, data)
  print(("replay: %s, %d frames, %d bytes"):format(path, rec:count(), #data))
  judged[path] = true -- the player (player.lua) kept its marks as it was played
  phigrospp.emit("replays", path)
  if mods == 0 then
    kept = { path = path, score = h.score, chart = chart, sharp = sharp }
    if not beaten then phigrospp.emit("best", path) end
  -- a custom song ranks with modifiers only when phigros.tools has its chart from a site
  elseif (h.site ~= "" or not phigrospp.charts.custom(chart.id)) and
    (not best or h.score > best.header.score or h.score == best.header.score and sharp) then
    phigrospp.emit("best", path)
  end
end)

-- the result screen raises the chart's record with the play, and record still holds the one from before it. a tie
-- counts when its timing is better, or when its replay proves a record that was only imported until then
hook(START, "<Start>g__UpdateRecord|18", {
  before = function(self)
    local had, chart = self.record.s, kept and kept.chart
    local tie = kept and kept.score == had and (kept.sharp or phigrospp.typed(chart.id, chart.difficulty) == had)
    if kept and not blockers and (kept.score > had or tie) then
      phigrospp.emit("best", kept.path)
    end
    kept = nil
  end,
})

-- back to the song screen (or a scene, directly: Loading follows GameInformation.nextScene, which a challenge run's
-- exits need) without a result screen. ProgressControl.Update acts on a level break once the level is over
function phigrospp.leave(scene)
  setJudging(true)
  level.judgeControl.stopJudge = true
  if not scene and CS.GameInformation.nextScene ~= "Chapter8SelectMusic" then
    CS.GameInformation.nextScene = "SongSelector"
  end
  level.progressControl:LevelBreak(scene or "Loading")
  level.levelInformation.levelOver = true
end

-- a reload drops the replay's hooks and protection, so the song is left before it can count
on("unload", function()
  if mode == "watch" or (uncounted or phigrospp.modifiers.play() ~= 0) and playing() then phigrospp.leave() end
end)

on("resume", function()
  if mode == "watch" then playback.countdown = true end
end)

-- a replay restarted from the game's pause menu is watched again, the song list forgets it
on("leave", function()
  if mode == "watch" then
    if playback.stream then
      followed = nil
    elseif not playback.taken then
      watchNext = watchNext or playback.path
    end
    phigrospp.frameRate()
  end
  unserve()
  mode, rec = nil, nil
end)

-- the song list's Play plays the player's picks
hook(CS.SongSelector, "NormalStart", { before = function() phigrospp.modifiers.start() end })

-- a song started by watch() is that replay. the flag lives from there to the song, through the scenes in between
hook(CS.SongSelector, "GameStart", { before = function() watchNext, armed = armed, nil end })

on("scene", function(name)
  if name ~= "SongSelector" and name ~= "Chapter8SelectMusic" then return end
  watchNext = nil
  unprotect()
  -- chapter 8's Play plays the picks too, from its button's tap
  if name == "Chapter8SelectMusic" then
    phigrospp.click(UE.Object.FindObjectOfType(CS.Chapter8SelectMusicControl).playButton,
      function() phigrospp.modifiers.start() end, false)
  end
end)

-- a link to a replay of phigros.tools (phigrospp://replay/<sha256>) watches it, on the chart file it was played on
on("link", function(url)
  local sha = url:match("^phigrospp://replay/(%x+)")
  if not sha then return end
  phigrospp.replay.download(sha, coroutine.wrap(function(path, why)
    if not path then return toast(why) end
    local h = file.header(phigrospp.read(path))
    if phigrospp.linked(h.id, h.difficulty, h.hash ~= "" and h.hash or nil) then phigrospp.replay.watch(path) end
  end))
end)
