-- the player's projects: phigros++/editor/<id>/ holds project.json, link.json (the marks of link.lua, written after the
-- document), music.<ext>, cover.jpg, <LEVEL>.phc and the project's files (textures, shaders, videos, hit sounds) by
-- their name. each with a song is a song of the private chapter "My charts", which is how a project opens and how the
-- player plays it

local IO, json, editor = CS.System.IO, phigrospp.json, phigrospp.editor
local DIR = phigrospp.root .. "/editor/"
local EXPORTS = phigrospp.root .. "/exports/"
local COVER = DIR .. "cover.jpg" -- the mod's, copied out of the bundle for the chapter and new projects
local LEVELS = { "EZ", "HD", "IN", "AT", "SP" }
-- the song's type in the document by its file's extension, and back
local TYPES = { mp3 = "audio/mpeg", ogg = "audio/ogg", wav = "audio/wav", flac = "audio/flac", m4a = "audio/mp4",
  webm = "audio/webm", aac = "audio/aac" }
local EXTENSIONS = { ["audio/x-wav"] = "wav", ["audio/wave"] = "wav", ["audio/x-m4a"] = "m4a", ["video/webm"] = "webm",
  ["video/ogg"] = "ogg" }
for ext, type in pairs(TYPES) do EXTENSIONS[type] = ext end
-- a project file's type by its extension, what the browser gives it too
local MIMES = { png = "image/png", jpg = "image/jpeg", jpeg = "image/jpeg", gif = "image/gif", webp = "image/webp",
  glsl = "text/plain", frag = "text/plain", txt = "text/plain", mp4 = "video/mp4", webm = "video/webm" }
for ext, type in pairs(TYPES) do MIMES[ext] = type end

local P = { CODE = "Editor", MUSIC = 8 << 20 } -- the largest song, and file the link sends

IO.Directory.CreateDirectory(DIR)
if not IO.File.Exists(COVER) then phigrospp.write(COVER, phigrospp.read(phigrospp.dir() .. "cover.jpg")) end

function P.dir(id) return DIR .. id .. "/" end
function P.song(id) return "editor-" .. id end

-- the music file of a project, whatever its extension, nil for none yet
function P.music(id)
  local found = IO.Directory.GetFiles(P.dir(id), "music.*")
  return found.Length > 0 and found[0] or nil
end

-- the hash of the song and the files in the document, as the browser makes it: the first 16 bytes of the SHA-512, in
-- hex
function P.hash(bytes) return phigrospp.hex(phigrospp.crypto.sha512(bytes):sub(1, 16)) end

-- whether a file of the document can be written by its name in the project's folder: no path leaving it (an empty,
-- "." or ".." part, a drive or a windows separator), and none of the project's own files
function P.safe(name)
  if name:find("[%c\\:]") or ("/" .. name .. "/"):find("/%.?%.?/") then return false end
  return not (name == "project.json" or name == "link.json" or name == "cover.jpg" or name:find("^music%.")
    or name:find("^%u%u%.phc$"))
end

-- the bytes of the song or a file of a project having that hash, nil when the device has none
function P.read(doc, hash)
  local path = doc.meta.audio and doc.meta.audio.hash == hash and P.music(doc.id)
  for _, f in ipairs(doc.files) do
    if not path and f.hash == hash and P.safe(f.id) then path = P.dir(doc.id) .. f.id end
  end
  local bytes = path and IO.File.Exists(path) and phigrospp.read(path)
  if bytes and P.hash(bytes) == hash then return bytes end
end

-- a file of the document, put in the project's folder
function P.write(id, name, bytes)
  IO.Directory.CreateDirectory((P.dir(id) .. name):match("^(.*)/"))
  phigrospp.write(P.dir(id) .. name, bytes)
end

-- the mime type of a file by its name
function P.mime(name) return MIMES[(name:match("%.(%w+)$") or ""):lower()] or "application/octet-stream" end

local function credit(value, fallback) return value ~= "" and value or fallback end

-- a project's document, its id the name of its folder whatever the file says (a zip of the site's editor unpacked)
local function read(id) return editor.doc(phigrospp.read(P.dir(id) .. "project.json"), id) end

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

local function newId() return ("%x%04x"):format(os.time(), math.random(0, 0xffff)) end

-- a new project of one line and one bpm point around a song file
function P.create(title, music, ext, bpm)
  local id = newId()
  local doc = editor.empty(id)
  editor.apply(doc, {
    { op = "set", id = "meta", k = "title", v = title },
    { op = "set", id = "meta", k = "audio", v = { hash = P.hash(music), size = #music, type = TYPES[ext] or "audio/mpeg" } },
    { op = "put", list = "bpm", v = { id = editor.newId(), beat = 0, bpm = bpm } },
    { op = "put", list = "lines", v = { id = editor.newId(), z = 0 } },
  })
  IO.Directory.CreateDirectory(P.dir(id))
  phigrospp.write(P.dir(id) .. "music." .. ext, music)
  phigrospp.write(P.dir(id) .. "cover.jpg", phigrospp.read(COVER))
  P.save(doc)
  return doc
end

-- a new project of a .pez (Phira's zip of a Re:PhiEdit or PEC chart, its song, picture and files), an error saying why it
-- can't be made
function P.openPez(pez)
  local info = phigrospp.charts.manifest(pez)
  local files = phigrospp.unzip(pez)
  local chart = files[info.chart] or error("its .pez has no chart", 0)
  local music = files[info.music] or error("its .pez has no song", 0)
  if #music > P.MUSIC then error("its song file is over 8 MB", 0) end
  local opened = editor.openPez(chart, info, files["extra.json"])
  local doc = editor.doc(editor.json(opened), newId())
  local ext = (info.music:match("%.(%w+)$") or "ogg"):lower()
  local ops = { { op = "set", id = "meta", k = "audio", v = { hash = P.hash(music), size = #music,
    type = TYPES[ext] or "audio/ogg" } } }
  IO.Directory.CreateDirectory(P.dir(doc.id))
  phigrospp.write(P.dir(doc.id) .. "music." .. ext, music)
  local picture = info.illustration and files[info.illustration]
  if picture and picture:sub(1, 4) == "RIFF" then picture = phigrospp.webp(picture) end
  phigrospp.write(P.dir(doc.id) .. "cover.jpg", picture and phigrospp.jpg(picture, 2048, 1080) or phigrospp.read(COVER))
  for name, data in pairs(files) do
    local own = name == info.chart or name == info.music or name == info.illustration or name == "extra.json"
      or name == "info.yml" or name == "info.txt"
    if not own and P.safe(name) then
      P.write(doc.id, name, data)
      local put = editor.putFile(doc, name, P.hash(data), #data, P.mime(name))
      table.move(put, 1, #put, #ops + 1, ops)
    end
  end
  editor.apply(doc, ops)
  P.save(doc)
  return doc
end

-- the project as a .pez in phigros++/exports/, named by its title: its file's name
function P.exportPez(doc)
  local music = P.music(doc.id)
  local song = music:match("[^/]+$")
  local chart, info, extra = editor.pez(doc, song, "cover.jpg")
  local files = { ["chart.json"] = chart, ["info.yml"] = info, ["extra.json"] = extra, [song] = phigrospp.read(music),
    ["cover.jpg"] = phigrospp.read(P.dir(doc.id) .. "cover.jpg") }
  for _, f in ipairs(doc.files) do
    local path = P.dir(doc.id) .. f.id
    if P.safe(f.id) and IO.File.Exists(path) then files[f.id] = phigrospp.read(path) end
  end
  local stream = IO.MemoryStream()
  local archive = IO.Compression.ZipArchive(stream, 1, true, nil) -- ZipArchiveMode.Create, the stream left open
  for name, data in pairs(files) do
    local out = archive:CreateEntry(name):Open()
    out:Write(il2cpp.bytes(data), 0, #data)
    out:Dispose()
  end
  archive:Dispose()
  local title = doc.meta.title:gsub("[%c\\/:*?\"<>|]", ""):match("^%s*(.-)%s*$")
  local path = EXPORTS .. (title ~= "" and title or doc.id) .. ".pez"
  IO.Directory.CreateDirectory(EXPORTS)
  phigrospp.write(path, il2cpp.unbytes(stream:ToArray()))
  return path:match("[^/]+$")
end

-- a copy under a new id, its own files
function P.duplicate(doc)
  local tree = json.decode(editor.json(doc))
  tree.id = newId()
  tree.meta.title = doc.meta.title .. " (copy)"
  local copy = editor.doc(json.encode(tree))
  IO.Directory.CreateDirectory(P.dir(copy.id))
  local paths = { P.dir(doc.id) .. "cover.jpg", P.music(doc.id) }
  for _, f in ipairs(doc.files) do
    if P.safe(f.id) and IO.File.Exists(P.dir(doc.id) .. f.id) then paths[#paths + 1] = P.dir(doc.id) .. f.id end
  end
  for _, path in ipairs(paths) do P.write(copy.id, path:sub(#P.dir(doc.id) + 1), phigrospp.read(path)) end
  P.save(copy)
  return copy
end

function P.delete(doc) IO.Directory.Delete(P.dir(doc.id), true) end

return P
