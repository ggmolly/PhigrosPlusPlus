-- the chart editor: the player's projects listed from the chapter screen, each one a song of "My charts" that opens in
-- the editing screen (screen.lua) over its level. what the browser's editor does with a project, the same documents,
-- and the open one kept the same as in a browser paired with the game (link.lua). a project also comes from a .pez,
-- picked on the device or a Phira chart of Fan charts (its "edit" event)

local kit = phigrospp.ui
local P, screen, editor = require("projects"), require("screen"), phigrospp.editor
local Pair, newLink = require("pair"), require("link")
local C = kit.colours
local SLOPE = CS.SettingItemsManager.InverseSlope
local ROW, STEP = 96, 112
local LEVELS = { "EZ", "HD", "IN", "AT", "SP" }
local SAVE_AFTER = 3 -- seconds after the open project's last change

local V = kit.view("phigrospp-editor")
local list = P.list()
-- the open project, { doc, n, dirty, edited, unsaved }: the screen's, and the link's still once the screen closed
local cur
local opening -- the open project whose level is starting
local reopen -- the list shows again once the chapter screen is back
local wanted -- the link opened a project: the screen goes to it
local link, saving

local draw

P.register(list)

-- the projects read again after a change, "My charts" and the list following
local function refresh()
  list = P.list()
  P.register(list)
  if V.shown() then
    V.part("list", "", function() end) -- drawn again whatever its key
    draw()
  end
end

-- the open project saved with its marks, now or a while after its last change
local function flush()
  if saving then saving() end
  saving = nil
  if not (cur and cur.unsaved) then return end
  P.save(cur.doc, cur)
  cur.unsaved = false
  if V.shown() then refresh() end
end

local function later()
  cur.unsaved = true
  if saving then saving() end
  saving = after(SAVE_AFTER, function()
    saving = nil
    if screen.busy() then return later() end
    flush()
  end)
end

-- a step of the open project, sent to the browser when paired
local function committed(ops)
  cur.edited = os.time() * 1000
  link.commit(ops)
  later()
end

local function start()
  flush()
  refresh()
  V.hide()
  opening = cur
  phigrospp.play(P.song(cur.doc.id), cur.doc.meta.level)
end

-- what the list shows of a project is read from its file, the open one is the one changed
local function current(doc) return cur and cur.doc.id == doc.id and cur.doc or doc end

local function open(doc)
  if not (cur and cur.doc.id == doc.id) then
    flush()
    cur = P.load(doc.id)
    link.opened()
  end
  if not P.playable(cur.doc) then return toast("This chart is waiting for its song from the browser") end
  start()
end

-- the project the link opened goes on screen while the player is in the editor, once it has its song and tempo: the
-- screen of another one leaves for the list first
local function show()
  local doc = screen.doc()
  if not wanted or doc == cur.doc or not (doc or V.shown() == "list") then
    wanted = nil
    return
  end
  if doc then return screen.leave() end
  if not P.playable(cur.doc) then return end
  wanted = nil
  start()
end

local host = {
  project = function() return cur end,
  mark = function(n, dirty)
    cur.n, cur.dirty = n, dirty
    later()
  end,
  remote = function(ops)
    if screen.doc() == cur.doc then screen.remote(ops) else editor.apply(cur.doc, ops) end
    later()
  end,
  load = function(doc)
    if screen.doc() == cur.doc then screen.replace(doc) end
    cur.doc = doc
    later()
    show()
  end,
  open = function(id)
    flush()
    cur, wanted = P.load(id) or P.blank(id), true
    refresh()
    show()
  end,
  fork = function()
    P.duplicate(cur.doc)
    refresh()
  end,
  readFile = function(hash) return P.read(cur.doc, hash) end,
  saveFile = function(bytes, file)
    if file.id then
      if P.safe(file.id) then P.write(cur.doc.id, file.id, bytes) end
      if screen.doc() == cur.doc then screen.filed() end
      return
    end
    P.setMusic(cur.doc.id, bytes, file.type)
    refresh()
    phigrospp.charts.music(P.song(cur.doc.id))
    show()
  end,
  fail = function(code) toast(Pair.ERRORS[code] or code) end,
  clock = screen.clock,
}

-- a change made from the list: through the link when it's the open project's
local function change(doc, ops)
  if cur and cur.doc.id == doc.id then
    editor.apply(cur.doc, ops)
    committed(ops)
    flush()
  else
    editor.apply(doc, ops)
    P.save(doc)
  end
  refresh()
end

-- a project's title, credits and level, each tile asking for its value, and the difficulty its notes are rated at
local function details(doc)
  doc = current(doc)
  local m, cells = {}, {}
  for k, v in pairs(doc.meta) do m[k] = v end
  for i, f in ipairs({ { "title", "Title" }, { "composer", "Composer" }, { "charter", "Charter" },
    { "illustrator", "Illustrator" }, { "level", "Level" }, { "difficulty", "Difficulty" } }) do
    local key, label = f[1], f[2]
    cells[i] = { icon = kit.icon(key == "level" and "star" or "pencil"), label = label, colour = C.white,
      on = function() return false end, note = function() return tostring(m[key]) end,
      tap = function()
        if key == "level" then
          for j, level in ipairs(LEVELS) do
            if level == m.level then m.level = LEVELS[j % #LEVELS + 1] break end
          end
          return
        end
        local value = kit.ask(label, m[key])
        if value then m[key] = value end
      end }
  end
  -- a project still waiting for its tempo from the browser can't be rated, and one without notes is rated 0
  local guess = doc.bpm[1] and editor.round(editor.difficulty(doc) * 10) / 10 or 0
  if guess > 0 then
    cells[#cells + 1] = { icon = kit.icon("check"), label = "Use the estimate", colour = C.white,
      on = function() return m.difficulty == guess end, note = function() return ("About %.1f"):format(guess) end,
      tap = function() m.difficulty = guess end }
  end
  kit.confirm({ title = "Details", yes = "Done", no = false, grid = { columns = 3, height = 190, cells = cells } })
  local ops = {}
  for k, v in pairs(m) do
    if doc.meta[k] ~= v then ops[#ops + 1] = { op = "set", id = "meta", k = k, v = v } end
  end
  if #ops > 0 then change(doc, ops) end
end

local function cover(doc)
  local data, why = phigrospp.pick("image/jpeg", "image/png")
  if not data then return why and toast(why) end
  phigrospp.write(P.dir(doc.id) .. "cover.jpg", data)
  refresh()
end

local function remove(doc)
  local title = doc.meta.title ~= "" and doc.meta.title or "Untitled"
  if not kit.confirm({ title = "Delete " .. title, message = "Its chart and song file are deleted from this device.",
    yes = "Delete", danger = true }) then return end
  if cur and cur.doc.id == doc.id then
    flush()
    cur, wanted = nil, nil
    link.opened()
  end
  P.delete(doc)
  refresh()
  -- the chapter screen made its cards as it started, without the chapter they'd be one too many
  if #list == 0 then
    reopen = true
    CS.UnityEngine.SceneManagement.SceneManager.LoadScene("ChapterSelector")
  end
end

local function tapped(doc)
  local chosen = kit.choose(doc.meta.title ~= "" and doc.meta.title or "Untitled", {
    { icon = "play", label = "Open", colour = C.green, value = open },
    { icon = "pencil", label = "Details", colour = C.white, value = details },
    { icon = "eye", label = "Cover", colour = C.white, value = cover },
    { icon = "square", label = "Duplicate", colour = C.white, value = function(d)
      P.duplicate(current(d))
      refresh()
    end },
    { icon = "trash-2", label = "Delete", colour = C.red, value = remove },
  })
  if chosen then chosen(doc) end
end

-- a project from a song file: its title, the file, its bpm
local function create()
  if phigrospp.platform == "ios" then
    return toast("iOS has no file picker: a chart starts from phigros.tools, in a browser paired with the game")
  end
  local title = kit.ask("Title", "")
  if not title or not title:find("%S") then return end
  local data, name = phigrospp.pick("audio/*")
  if not data then return name and toast(name) end
  if #data > P.MUSIC then return toast("The song file can be 8 MB at most") end
  local bpm = kit.ask("BPM", 120)
  if not bpm or bpm <= 0 then return toast("A BPM is a number above 0") end
  local doc = P.create(title, data, (name:match("%.(%w+)$") or "mp3"):lower(), bpm)
  refresh()
  open(doc)
end

-- a project of a .pez's chart, song, picture and files, opened
local function fromPez(pez)
  local ok, doc = pcall(P.openPez, pez)
  if not ok then return toast("This .pez can't be opened: " .. doc) end
  refresh()
  open(doc)
end

local function pickPez()
  if phigrospp.platform == "ios" then
    return toast("iOS has no file picker: a .pez opens in phigros.tools' editor, in a browser paired with the game")
  end
  local data, why = phigrospp.pick("application/zip", "application/octet-stream")
  if not data then return why and toast(why) end
  fromPez(data)
end

local paired -- what the pair button says

local function pairing()
  Pair.open(V.stage(), V.width, CS.UnityEngine.Object.FindObjectOfType(CS.ChapterSelector).nowLevel.font, link)
end

local function drawTop(root)
  V.back(root, V.hide)
  V.titles(root, { "My charts" }, "My charts", function() end)
  V.action(root, { V.width - 360, V.top + 38 }, 300, "New chart", create)
  V.action(root, { V.width - 680, V.top + 38 }, 300, "Open a .pez", pickPez)
  V.action(root, { V.width - 1000, V.top + 38 }, 300, paired, pairing)
end

local function top()
  paired = Pair.label(link.state())
  V.part("top", paired, drawTop)
end

function draw()
  -- the socket opens with the editor, and stays for the pair to come back after a reload
  link = link or newLink(host, "/api/editor")
  V.show("list")
  top()
  V.part("list", #list, function(root)
    if #list == 0 then
      return V.text(root, { V.width / 2, V.height / 2 }, 44, "Make a chart for any song file with New chart", C.dim, 4,
        { 0.5, 0.5 }) -- MiddleCenter
    end
    local rows = kit.list(root, "phigrospp-editor-list", { 0, 120 }, { V.width, V.top - 204 }, math.floor(V.width * 0.7))
    for i, doc in ipairs(list) do
      local y, m = (i - 1) * STEP, doc.meta
      local shape = kit.bar(rows.rows, "phigrospp-editor-row", { -y * SLOPE, -y }, { rows.width, ROW }, C.faint)
      kit.cover(shape.transform, "phigrospp-editor-cover", { 0, ROW }, { 180, ROW }, P.song(doc.id), m.level)
      V.text(shape.transform, { 200, ROW / 2 + 14 }, 38, m.title ~= "" and m.title or "Untitled", C.white, 3, nil,
        rows.width - 480)
      V.text(shape.transform, { 200, ROW / 2 - 24 }, 26, m.composer, C.dim, 3, nil, rows.width - 480)
      V.plate(shape.transform, { rows.width - 230, ROW / 2 + 20 }, { 140, 40 }, C[m.level] or C.AT, 24,
        ("%s %g"):format(m.level, m.difficulty))
      V.tappable(shape, function() tapped(doc) end)
    end
    rows.content.sizeDelta = { 0, #list * STEP + 32 }
  end)
end

on("update", function()
  if V.shown() == "list" then top() end
end)

on("scene", function(name)
  if name ~= "ChapterSelector" then return end
  kit.shortcut("pencil", draw)
  if reopen then
    reopen = nil
    draw()
    show()
  end
end)

-- the level gets the project as it is, not as its file was saved, with its extras
on("chart", function(chart)
  local info = CS.GameInformation.main.levelStartInfo
  if not opening or info.songsId ~= P.song(opening.doc.id) then return end
  local json, extras = phigrospp.phc(editor.phc(opening.doc))
  CS.UnityEngine.JsonUtility.FromJsonOverwrite(json, chart)
  phigrospp.extras(chart, extras, P.dir(opening.doc.id):sub(1, -2))
  if info.mirror then chart:Mirror() end
end)

-- a Phira chart Fan charts downloaded again to be edited
on("edit", function(pez)
  draw()
  fromPez(pez)
end)

on("song", function(chart)
  if not opening or chart.id ~= P.song(opening.doc.id) then return end
  local o = opening
  opening = nil
  screen.open(o, function() reopen = true end, { link = link, flush = flush, committed = committed })
end)

on("unload", flush)
