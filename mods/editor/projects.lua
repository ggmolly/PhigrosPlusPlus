-- the player's projects: phigros++/editor/<id>/ holds project.json, link.json (the marks of link.lua, written after the
-- document), music.<ext>, cover.jpg and <LEVEL>.phc. each with a song is a song of the private chapter "My charts",
-- which is how a project opens and how the player plays it

local IO, json, editor = CS.System.IO, phigrospp.json, phigrospp.editor
local DIR = phigrospp.root .. "/editor/"
local COVER = DIR .. "cover.jpg" -- the mod's, copied out of the bundle for the chapter and new projects
local LEVELS = { "EZ", "HD", "IN", "AT", "SP" }
-- the song's type in the document by its file's extension, and back
local TYPES = { mp3 = "audio/mpeg", ogg = "audio/ogg", wav = "audio/wav", flac = "audio/flac", m4a = "audio/mp4",
  webm = "audio/webm", aac = "audio/aac" }
local EXTENSIONS = { ["audio/x-wav"] = "wav", ["audio/wave"] = "wav", ["audio/x-m4a"] = "m4a", ["video/webm"] = "webm",
  ["video/ogg"] = "ogg" }
for ext, type in pairs(TYPES) do EXTENSIONS[type] = ext end

local P = { CODE = "Editor" }

IO.Directory.CreateDirectory(DIR)
if not IO.File.Exists(COVER) then phigrospp.write(COVER, phigrospp.read(phigrospp.dir() .. "cover.jpg")) end

function P.dir(id) return DIR .. id .. "/" end
function P.song(id) return "editor-" .. id end

-- the music file of a project, whatever its extension, nil for none yet
function P.music(id)
  local found = IO.Directory.GetFiles(P.dir(id), "music.*")
  return found.Length > 0 and found[0] or nil
end

-- the song's hash in the document, as the browser makes it: the first 16 bytes of its SHA-512, in hex
function P.songHash(bytes) return phigrospp.hex(phigrospp.crypto.sha512(bytes):sub(1, 16)) end

local function credit(value, fallback) return value ~= "" and value or fallback end

-- a project's document, its id the name of its folder whatever the file says (a zip of the site's editor unpacked)
local function read(id)
  local tree = json.decode(phigrospp.read(P.dir(id) .. "project.json"))
  tree.id = id
  return editor.doc(json.encode(tree))
end

-- every project's document, newest first
function P.list()
  local deep = IO.EnumerationOptions()
  deep.RecurseSubdirectories = true
  local found, list = IO.Directory.GetFiles(DIR, "project.json", deep), {}
  for i = 0, #found - 1 do
    local id = found[i]:match("([^/]+)/project%.json$")
    if found[i] == P.dir(id) .. "project.json" then list[#list + 1] = read(id) end
  end
  table.sort(list, function(a, b) return a.id > b.id end)
  return list
end

-- whether a project can open: one from the browser waits for its song and its tempo
function P.playable(doc) return P.music(doc.id) ~= nil and doc.bpm[1] ~= nil end

-- the 1.4.0 betas wrote each chart with itself as its extras (mode 6), which the game can't play: made again then
local function repair(doc)
  local path = P.dir(doc.id) .. doc.meta.level .. ".phc"
  local file = IO.File.OpenRead(path)
  local mode = file:ReadByte()
  file:Dispose()
  if mode == 6 then phigrospp.write(path, editor.phc(doc)) end
end

-- "My charts", one song a project that can open, gone without any
function P.register(list)
  local songs = {}
  for _, doc in ipairs(list) do
    local m = doc.meta
    if P.playable(doc) then
      repair(doc)
      songs[#songs + 1] = { id = P.song(doc.id), folder = P.dir(doc.id):sub(1, -2), title = credit(m.title, "Untitled"),
        artist = credit(m.composer, "Unknown"), illustrator = credit(m.illustrator, "Unknown"),
        music = P.music(doc.id), blur = P.dir(doc.id) .. "cover.jpg",
        levels = { [m.level] = { difficulty = m.difficulty, charter = credit(m.charter, "Unknown") } } }
    end
  end
  if #songs == 0 then return phigrospp.charts.remove(P.CODE) end
  chapter{ code = P.CODE, title = "My charts", cover = COVER, private = true, songs = songs }
end

local function marksOf(id)
  local file = P.dir(id) .. "link.json"
  return IO.File.Exists(file) and json.decode(phigrospp.read(file)) or { n = 0, dirty = true, edited = 0 }
end

-- the document, its marks and its chart together, the chart of another level gone. without marks the change never
-- went through the link: the project is dirty
function P.save(doc, marks)
  local dir = P.dir(doc.id)
  if not marks then
    marks = marksOf(doc.id)
    marks.dirty, marks.edited = true, os.time() * 1000
  end
  phigrospp.write(dir .. "project.json", editor.json(doc))
  phigrospp.write(dir .. "link.json", json.encode({ n = marks.n, dirty = marks.dirty, edited = marks.edited }))
  if not doc.bpm[1] then return end
  phigrospp.write(dir .. doc.meta.level .. ".phc", editor.phc(doc))
  for _, level in ipairs(LEVELS) do
    if level ~= doc.meta.level and IO.File.Exists(dir .. level .. ".phc") then IO.File.Delete(dir .. level .. ".phc") end
  end
end

-- a project to open: { doc, n, dirty, edited }, nil when there's none of that id
function P.load(id)
  if not IO.File.Exists(P.dir(id) .. "project.json") then return end
  local o = marksOf(id)
  o.doc = read(id)
  return o
end

-- an empty project of that id, stored, that the other end of the link fills
function P.blank(id)
  IO.Directory.CreateDirectory(P.dir(id))
  phigrospp.write(P.dir(id) .. "cover.jpg", phigrospp.read(COVER))
  local o = { doc = editor.empty(id), n = 0, dirty = false, edited = 0 }
  P.save(o.doc, o)
  return o
end

-- the song's file of a project, replaced by one of that type
function P.setMusic(id, bytes, type)
  local old = P.music(id)
  if old then IO.File.Delete(old) end
  phigrospp.write(P.dir(id) .. "music." .. (EXTENSIONS[type] or "mp3"), bytes)
end

-- a new project of one line and one bpm point around a song file
function P.create(title, music, ext, bpm)
  local id = ("%x%04x"):format(os.time(), math.random(0, 0xffff))
  local doc = editor.empty(id)
  editor.apply(doc, {
    { op = "set", id = "meta", k = "title", v = title },
    { op = "set", id = "meta", k = "audio", v = { hash = P.songHash(music), size = #music, type = TYPES[ext] or "audio/mpeg" } },
    { op = "put", list = "bpm", v = { id = editor.newId(), beat = 0, bpm = bpm } },
    { op = "put", list = "lines", v = { id = editor.newId(), z = 0 } },
  })
  IO.Directory.CreateDirectory(P.dir(id))
  phigrospp.write(P.dir(id) .. "music." .. ext, music)
  phigrospp.write(P.dir(id) .. "cover.jpg", phigrospp.read(COVER))
  P.save(doc)
  return doc
end

-- a copy under a new id, its own files
function P.duplicate(doc)
  local tree = json.decode(editor.json(doc))
  tree.id = ("%x%04x"):format(os.time(), math.random(0, 0xffff))
  tree.meta.title = doc.meta.title .. " (copy)"
  local copy = editor.doc(json.encode(tree))
  IO.Directory.CreateDirectory(P.dir(copy.id))
  for _, path in ipairs({ P.dir(doc.id) .. "cover.jpg", P.music(doc.id) }) do
    phigrospp.write(P.dir(copy.id) .. path:match("[^/]+$"), phigrospp.read(path))
  end
  P.save(copy)
  return copy
end

function P.delete(doc) IO.Directory.Delete(P.dir(doc.id), true) end

return P
