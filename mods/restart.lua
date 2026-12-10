-- instant restart: the pause menu's Retry and holding the pause button put the song back at its start in place,
-- without loading the level again (a challenge run starts again from its first song)

local enabled = setting("Instant restart", true)
local HOLD = 0.3 -- seconds the pause button is held to restart
local REACH = 1.9 -- world units (the screen is 10 high) around a finger where a note is too close to restart

local progress -- the song's ProgressControl
local lines -- its JudgeLineControls by index

-- the pause menu's Retry (Pause.Update) loads the level while the menu shows. a game event can load it once the menu
-- is gone, for another song (Back in Doppelganger's anomaly plays Evanescent)
hook(CS.UnityEngine.SceneManagement.SceneManager, "LoadScene", { "System.String" }, {
  skip = function(name)
    if name ~= "Level" or not progress or not progress.pauseBar.activeSelf or replaying() or not enabled() then
      return false
    end
    phigrospp.restart()
    return true
  end,
})

-- the lines only exist once the level starts, after "song": they're looked for on the first hold
on("song", function()
  progress, lines = CS.UnityEngine.Object.FindObjectOfType(CS.ProgressControl), nil
end)
on("leave", function() progress, lines = nil, nil end)

-- whether a note is hit too close to the finger at x, y, which may be playing it instead: a tap or hold as the finger
-- lands, a drag or flick while it's held
local function playing(x, y)
  local judge, t = progress.judgeControl, progress.nowTime
  if not lines then
    local all = CS.UnityEngine.Object.FindObjectsOfType(CS.JudgeLineControl)
    lines = {}
    for i = 0, #all - 1 do lines[all[i].index] = all[i] end
  end
  local notes, late, early = judge.chartNoteSortByTime, CS.JudgeControl.GoodTimeRange, CS.JudgeControl.BadTimeRange
  local at = CS.UnityEngine.Camera.main:ScreenToWorldPoint({ x, y, 0 })
  local i = math.max(judge.startIndex, 0) -- about now, the notes are sorted by time (-1 before the first)
  while i > 0 and notes._items[i - 1].realTime > t - early do i = i - 1 end
  while i < notes._size and notes._items[i].realTime < t + HOLD + early do
    local note = notes._items[i]
    local line = lines[math.floor(note.noteCode) // 1000000].transform
    local from, right = line.position, line.right
    local dx, dy = from.x + right.x * note.positionX - at.x, from.y + right.y * note.positionX - at.y
    local slide, dt = note.type == 2 or note.type == 4, note.realTime - t
    if dx * dx + dy * dy < REACH * REACH and (slide or dt > -late and dt < early) then
      return true
    end
    i = i + 1
  end
  return false
end

phigrospp.hold(function(x, y)
  return progress and progress.isPlaying and not replaying() and enabled() and phigrospp.pauseButton(x, y)
    and not playing(x, y)
end, HOLD, phigrospp.restart)
