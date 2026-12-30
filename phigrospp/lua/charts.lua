-- custom chapters and their songs (the wiki's Custom charts page). the game's song list never changes (it checks it
-- at boot): hooks on its lookups answer for our chapter codes and song ids, and its asset keys of them read our files

local UE, IO = CS.UnityEngine, CS.System.IO
local GI, SaveManagement = CS.GameInformation, CS.SaveManagement
local crypto, json = phigrospp.crypto, phigrospp.json
local DIR = phigrospp.root .. "/charts"
local LEVELS = { "EZ", "HD", "IN", "AT", "SP" } -- SP: the April Fools charts, levelled "?" like the game showed them
local DOMAIN = "phigros++ charts v1\0" -- so a chart key's signature can't pass for anything else
local ALWAYS = -1 -- the unlockType of songs and charts that are always unlocked
local MONEY = 1 -- the unlockType of songs bought with data

local chapters, byCode, byId = {}, {}, {}

IO.Directory.CreateDirectory(DIR)

local function credit(value, what, where)
  if type(value) ~= "string" or value == "" then error(("%s needs %s"):format(where, what), 0) end
  return value
end

-- a chapter's code or a song's id, which name files and what's kept of them. a record's json is no name
local function identified(value, what, where)
  if credit(value, what, where):find('[%c/\\"{}]') then error(("%s can't be named %q"):format(where, value), 0) end
  return value
end

-- what a chapter may leave out, which the game reads much later
local function optional(value, kind, default, where)
  if value == nil then return default end
  if type(value) ~= kind then error(("%s: a %s is a %s"):format(where, kind, type(value)), 0) end
  return value
end

-- the folder of the manifest of a url, and of the files of one a mod gave: its songs' ids could be another chapter's
local function cached(url) return ("%s/%s"):format(DIR, phigrospp.hex(crypto.sha512(url)):sub(1, 16)) end

-- a file a chapter uses: { path } on the device, with the url it's downloaded from and the sha-512 (hex) it must have
-- for a chapter from a url. a local chapter's path is next to its mod unless it's absolute
local function locate(chapter, ref, folder, name)
  if not chapter.url then
    local path = ref:find("^/") and ref or chapter.base .. ref
    if not IO.File.Exists(path) then error(("%s: no file %s"):format(chapter.code, path), 0) end
    return { path = path }
  end
  local hash = chapter.files[ref]
  if chapter.key and not hash then error(("%s: the signed chapter doesn't hash %s"):format(chapter.code, ref), 0) end
  local dir = chapter.mod and cached(chapter.url) or DIR
  local path = ("%s/%s/%s%s"):format(dir, folder, name, ref:match("%.%w+$") or "")
  if path:find("/%.%.?/") then error(("%s: %s leaves the chapter's folder"):format(chapter.code, path), 0) end
  return { path = path, url = chapter.base .. ref, hash = hash, redirects = chapter.redirects }
end

-- the keys each table of a chapter takes: any other is a typo, an error rather than ignored
local KEYS = {
  chapter = { code = 1, title = 1, subtitle = 1, banner = 1, after = 1, cover = 1, blur = 1, songs = 1, files = 1,
    private = 1, empty = 1, boards = 1, mod = 1 },
  song = { id = 1, folder = 1, title = 1, artist = 1, illustrator = 1, preview = 1, price = 1, music = 1, cover = 1, blur = 1,
    levels = 1 },
  levels = { EZ = 1, HD = 1, IN = 1, AT = 1, SP = 1 },
  level = { difficulty = 1, charter = 1, chart = 1, source = 1, images = 1 },
  source = { site = 1, id = 1, hash = 1 },
}

local function known(t, kind, where)
  for k in pairs(t) do
    if not KEYS[kind][k] then error(("%s: unknown %s key %s"):format(where, kind, tostring(k)), 0) end
  end
end

-- what a chapter definition (a mod's table or a manifest's json) describes, checked: credits are required. its mod is
-- the one of samuelle/globals.lua that gave it
local function define(def, base, url, key, redirects)
  known(def, "chapter", tostring(def.code))
  local c = { code = identified(def.code, "a code", "a chapter"), title = credit(def.title, "a title", "a chapter"),
    redirects = redirects, mod = def.mod,
    subtitle = optional(def.subtitle, "string", "", "the subtitle"), after = optional(def.after, "string", nil, "after"),
    banner = optional(def.banner, "string", def.title, "the banner"), base = base, url = url, key = key,
    files = def.files or {}, songs = {}, private = def.private == true, empty = def.empty,
    boards = def.boards == true }
  if c.private and c.boards then error(("%s: a private chapter has no boards"):format(c.code), 0) end
  c.cover = locate(c, credit(def.cover, "a cover", c.code), c.code, "cover")
  c.blur = def.blur and locate(c, def.blur, c.code, "blur") or c.cover
  for _, d in ipairs(def.songs or {}) do
    local where = ("%s: %s"):format(c.code, tostring(d.title))
    known(d, "song", where)
    known(d.levels or {}, "levels", where)
    -- a song's folder holds its files under their usual names, a path given instead wins
    local folder = d.folder and credit(d.folder, "a folder with a name", where)
    local function file(given, name) return given or folder and folder .. "/" .. name end
    local s = { chapter = c, title = credit(d.title, "a title", where), artist = credit(d.artist, "an artist", where),
      illustrator = credit(d.illustrator, "an illustrator", where), preview = d.preview or { 0, 15 },
      price = optional(d.price, "number", 0, where), levels = {} }
    s.id = identified(d.id or ("%s_%s_%s"):format(c.code, s.title, s.artist):gsub('[%c/\\:*?"<>|{}]', ""), "an id", where)
    s.music = locate(c, credit(file(d.music, "music.webm"), "music", where), s.id, "music")
    s.cover = locate(c, credit(file(d.cover, "cover.jpg"), "a cover", where), s.id, "cover")
    local blur = file(d.blur, "blur.jpg")
    s.blur = blur and locate(c, blur, s.id, "blur") or s.cover
    for _, name in ipairs(LEVELS) do
      local l = (d.levels or {})[name]
      if l then
        known(l, "level", where .. " " .. name)
        known(l.source or {}, "source", where .. " " .. name)
        if not optional(l.difficulty, "number", name == "SP" and 0 or nil, where) then
          error(("%s needs a difficulty for %s"):format(where, name), 0)
        end
        if l.source and (#l.source.hash ~= 128 or l.source.hash:find("%X")) then
          error(("%s: the source of %s needs its file's sha-512"):format(where, name), 0)
        end
        local chart = credit(file(l.chart, name .. ".phc"), "a chart for " .. name, where)
        local level = { name = name, difficulty = l.difficulty or 0, source = l.source, images = {},
          charter = credit(l.charter, "a charter for " .. name, where), chart = locate(c, chart, s.id, name) }
        -- a url chapter's line images are named as the chart names them, from its folder
        local dir = chart:match("^(.*/)") or ""
        for _, image in ipairs(l.images or {}) do
          level.images[#level.images + 1] = locate(c, dir .. image, s.id, (image:gsub("%.%w+$", "")))
        end
        s.levels[#s.levels + 1] = level
      end
    end
    if #s.levels == 0 then error(where .. " has no levels", 0) end
    c.songs[#c.songs + 1] = s
  end
  return c
end

local forget -- drops the decoded music of a song (see music)

-- a chapter replaces the one of the same code (a manifest downloaded again), its songs the same. one signed is only
-- replaced by its key, and a mod only replaces its own while Phigros++ replaces any mod's
local function add(c)
  local old = byCode[c.code]
  local function own(other)
    if other and (c.mod or not other.mod) and (other.key and other.key ~= c.key or other.mod ~= c.mod) then
      error(("%s is another chapter's"):format(c.code), 0)
    end
  end
  own(old)
  for _, s in ipairs(c.songs) do own(byId[s.id] and byId[s.id].chapter) end
  for _, s in ipairs(old and old.songs or {}) do byId[s.id] = byId[s.id] ~= s and byId[s.id] or nil end
  if old then
    for i, o in ipairs(chapters) do
      if o == old then chapters[i] = c end
    end
  else
    chapters[#chapters + 1] = c
  end
  byCode[c.code] = c
  for _, s in ipairs(c.songs) do byId[s.id] = s end
  for _, s in ipairs(old and old.songs or {}) do forget(s.id) end
end

-- a chapter from a url: its manifest (and the signature of it when key is given) is kept, so it shows offline and
-- before the new one arrives
local function remote(url, key, after, redirects, mod)
  local cache = cached(url)
  local base = url:match("^(.*/)")
  local function accept(manifest, signature)
    if key and not crypto.verify(key, DOMAIN .. manifest, signature or "") then
      return print(("charts: %s isn't signed by its key"):format(url))
    end
    local def = json.decode(manifest)
    def.after, def.mod = def.after or after, mod
    add(define(def, base, url, key, redirects))
    return true
  end
  if IO.File.Exists(cache .. ".json") then
    accept(phigrospp.read(cache .. ".json"), key and phigrospp.read(cache .. ".sig"))
  end
  phigrospp.fetch("GET", url, nil, function(status, manifest)
    if status ~= 200 then return print(("charts: %s answered %d"):format(url, status)) end
    local function done(signature)
      if not accept(manifest, signature) then return end
      phigrospp.write(cache .. ".json", manifest)
      if signature then phigrospp.write(cache .. ".sig", signature) end
    end
    if not key then return done() end
    phigrospp.fetch("GET", url .. ".sig", nil, function(code, signature)
      if code ~= 200 then return print(("charts: %s.sig answered %d"):format(url, code)) end
      done(signature)
    end, nil, redirects)
  end, nil, redirects)
end

-- chapter{ url =, key = } for a chapter described at a url (key: the hex ed25519 public key that must sign it), or
-- chapter{ code =, title =, cover =, songs = {...} } with files next to the mod. after = the code of the chapter
-- it's shown after. redirects = how many of a url's are followed
function chapter(def)
  if def.url then return remote(def.url, def.key and phigrospp.unhex(def.key), def.after, def.redirects, def.mod) end
  add(define(def, phigrospp.resolve("", 2)))
end

-- downloads ------------------------------------------------------------------------------------------------------

-- the hash each downloaded file was found to have: a file whose chapter hashes it otherwise since is downloaded again
local HASHES = DIR .. "/hashes.json"
local hashes = IO.File.Exists(HASHES) and json.decode(phigrospp.read(HASHES)) or {}

local function hashed(file)
  hashes[file.path] = file.hash
  phigrospp.write(HASHES, json.encode(hashes))
end

local function ready(file)
  if not IO.File.Exists(file.path) then return false end
  if not file.hash or hashes[file.path] == file.hash then return true end
  if phigrospp.hex(crypto.sha512(phigrospp.read(file.path))) ~= file.hash then
    IO.File.Delete(file.path)
    return false
  end
  hashed(file)
  return true
end

-- gets a file once, then runs done(ok) (at once when it's there already). a file that isn't what its chapter hashed
-- is refused
local function get(file, done)
  if ready(file) then return done(true) end
  if file.waiting then
    file.waiting[#file.waiting + 1] = done
    return
  end
  file.waiting = { done }
  file.request = phigrospp.fetch("GET", file.url, nil, function(status, body)
    local waiting, ok = file.waiting, false
    file.waiting, file.request = nil, nil
    if status ~= 200 then
      print(("charts: %s answered %d"):format(file.url, status))
    elseif file.hash and phigrospp.hex(crypto.sha512(body)) ~= file.hash then
      print(("charts: %s isn't the file its chapter hashed"):format(file.url))
    else
      IO.Directory.CreateDirectory(file.path:match("^(.*)/"))
      phigrospp.write(file.path, body)
      hashed(file)
      ok = true
    end
    for _, fn in ipairs(waiting) do fn(ok) end
  end, 0, file.redirects)
end

-- what a song needs to be played: its music and charts
local function playable(s)
  local files = { s.music }
  for _, l in ipairs(s.levels) do
    files[#files + 1] = l.chart
    table.move(l.images, 1, #l.images, #files + 1, files)
  end
  return files
end

-- the game's objects --------------------------------------------------------------------------------------------

-- the first official song without judge line images or level mods: its lists stand in for ours, and its EZ chart
-- is what the level loads before ours replaces it
local plain

local function plainSong()
  if plain then return plain end
  local all = GI.main.song.AllSongsBypassLimited
  for i = 0, all._size - 1 do
    local s, empty = all._items[i], true
    for j = 0, s.judgeLineImages._size - 1 do empty = empty and s.judgeLineImages._items[j]._size == 0 end
    for j = 0, s.levelMods._size - 1 do empty = empty and s.levelMods._items[j].levelMods._size == 0 end
    if empty and #s.levels == 4 then
      plain = s
      return s
    end
  end
end

-- a new List<string> of the strings given
local function strings(list)
  local out = il2cpp.classof(plainSong().levelMods._items[0].levelMods)()
  for _, s in ipairs(list) do out:Add(s) end
  return out
end

local function songsItem(s)
  if s.item then return s.item end
  local item, p = CS.SongsItem(), plainSong()
  item.songsId, item.songsKey, item.songsName, item.songsTitle = s.id, s.id, s.title, s.title
  item.composer, item.illustrator = s.artist, s.illustrator
  item.previewTime, item.previewEndTime = s.preview[1], s.preview[2]
  -- the game wants four levels and shows the first ones: ours go first, the missing ones pad the arrays
  local levels, difficulty, charter, unlock, named = {}, {}, {}, {}, {}
  for _, l in ipairs(s.levels) do named[l.name] = true end
  for _, l in ipairs(s.levels) do levels[#levels + 1] = l end
  for _, name in ipairs(LEVELS) do
    if not named[name] and #levels < 4 then levels[#levels + 1] = { name = name, difficulty = 0, charter = "" } end
  end
  for i, l in ipairs(levels) do
    levels[i], difficulty[i], charter[i] = l.name, l.difficulty, l.charter
    unlock[i] = CS.ChartUnlock()
    unlock[i].unlockType, unlock[i].unlockInfo = ALWAYS, strings({})
  end
  item.levels, item.difficulty, item.charter, item.unlockInfo = levels, difficulty, charter, unlock
  item.judgeLineImages, item.levelMods = p.judgeLineImages, p.levelMods
  s.item = item
  return item
end

local function chapterObject(c)
  if c.object then return c.object end
  local single = GI.main:GetChapterWithCode("Single")
  local info, items = CS.ChapterSongInfo(), il2cpp.classof(single.songInfo.songs)()
  info.title, info.subTitle, info.banner = c.title, c.subtitle, c.banner
  for _, s in ipairs(c.songs) do
    local item = CS.ChapterSongItem()
    item.songsId, item.secretType, item.secretInfo = s.id, 0, strings({})
    item.unlockType, item.unlockInfo = s.price > 0 and MONEY or ALWAYS, strings(s.price > 0 and { tostring(s.price) } or {})
    items:Add(item)
  end
  info.songs, info.songsBypassLimited = items, items
  c.object = CS.Chapter()
  c.object.chapterCode, c.object.songInfo, c.object.unlockInfo = c.code, info, single.unlockInfo
  return c.object
end

hook(GI, "GetChapterWithCode", { after = function(_, code, real)
  return not real and byCode[code] and chapterObject(byCode[code]) or nil
end })

-- the game looks for a song's unlock rules in its own chapters only: while it checks one of ours, they include ours
local own

hook(GI, "CheckSongUnlock", {
  before = function(info, id)
    if not byId[id] then return end
    own = info.chapters
    local all = {}
    for i = 0, #own - 1 do all[i + 1] = own[i] end
    all[#all + 1] = chapterObject(byId[id].chapter)
    info.chapters = all
  end,
  after = function(info)
    if own then info.chapters, own = own, nil end
  end,
})
hook(GI, "GetSongInformation", { after = function(_, id) return byId[id] and songsItem(byId[id]) end })

local getters = {} -- what mods give phigrospp.charts.getter

-- song() gives a custom song as it gives the game's own
local gameSong = song

-- a custom song never stands for one of the game's, whose records it would hide
on("scene", function()
  for id in pairs(GI.main and byId or {}) do
    if gameSong(id) then
      print(("charts: %s is a song of the game"):format(id))
      byId[id] = nil
    end
  end
end)
function song(id)
  local s = byId[id]
  if not s then return gameSong(id) end
  local charts = {}
  for _, l in ipairs(s.levels) do charts[l.name] = { constant = l.difficulty, charter = l.charter } end
  return { id = id, name = s.title, composer = s.artist, illustrator = s.illustrator, charts = charts }
end

phigrospp.charts = {
  custom = function(id) return byId[id] ~= nil end,
  -- where a level's chart is from: what its chapter says, or its own file for a chapter with `boards`.
  -- { site =, id =, hash = }, its plays rank on phigros.tools
  source = function(id, level)
    for _, l in ipairs(byId[id] and byId[id].levels or {}) do
      if l.name == level then
        -- a `boards` chapter's chart is its own source: phigros.tools knows it by its file
        if not l.source and byId[id].chapter.boards and (l.chart.hash or IO.File.Exists(l.chart.path)) then
          local hash = l.chart.hash or phigrospp.hex(crypto.sha512(phigrospp.read(l.chart.path)))
          l.source = { site = "file", id = hash, hash = hash }
        end
        return l.source
      end
    end
  end,
  -- sends a `boards` chapter's chart to phigros.tools, which judges its replays on it: done(status, body)
  publish = function(id, level, done)
    local s = byId[id] or error(("no chart %s"):format(id), 2)
    for _, l in ipairs(s.levels) do
      if l.name == level then
        local source = phigrospp.charts.source(id, level) or error(("%s %s has no source"):format(id, level), 2)
        local text = json.encode({ title = s.title, composer = s.artist, charter = l.charter, level = level,
          difficulty = l.difficulty })
        return phigrospp.signed("PUT", "/api/fancharts/" .. source.hash, text .. "\n" .. phigrospp.read(l.chart.path),
          done)
      end
    end
    error(("%s has no level %s"):format(id, level), 2)
  end,
  chapter = function(id) return byId[id] and byId[id].chapter.code end,
  private = function(id) return byId[id] ~= nil and byId[id].chapter.private end,
  -- whether the player can play a chart another player named: one of the game they unlocked, or the very file
  -- (a source's hash) when they named one
  has = function(id, level, hash)
    if not hash then return phigrospp.unlocked(id, level) == true end
    local source = phigrospp.charts.source(id, level)
    return source ~= nil and source.hash == hash
  end,
  -- fn(id, level, hash) gets a named file the device lacks or has from an older Phigros++, from a coroutine, and
  -- tells the player why it couldn't
  getter = function(fn) getters[#getters + 1] = fn end,
  -- has, after the mods that can get or update a file tried (they ask the player first): from a coroutine
  get = function(id, level, hash)
    for _, fn in ipairs(hash and getters or {}) do fn(id, level, hash) end
    return phigrospp.charts.has(id, level, hash)
  end,
}

-- the older info.txt names a manifest's keys its own way
local TXT = { Chart = "chart", Music = "music", Song = "music", Image = "illustration", Picture = "illustration",
  AspectRatio = "aspectRatio", BackgroundDim = "backgroundDim" }
-- a double-quoted yaml string's escapes: these, a code of 2, 4 or 8 hex digits, else the character itself
local ESCAPES, HEX = { n = "\n", r = "\r", t = "\t", ["0"] = "\0" }, { x = 2, u = 4, U = 8 }

-- a value of a yaml line as a string, nil for none or what isn't one (a list, a block): quoted, or bare up to a
-- comment. a number or a boolean stays as written
local function scalar(v)
  local q, out, i = v:sub(1, 1), {}, 2
  if q ~= '"' and q ~= "'" then
    v = v:gsub("^#.*", ""):gsub("%s+#.*$", "")
    if v:find("^[%[{|>&*!%%@`]") or v == "" or v == "~" or v:lower() == "null" then return end
    return v
  end
  while true do
    local c = v:sub(i, i)
    if c == "" then return end
    if c == q and (q == '"' or v:sub(i + 1, i + 1) ~= "'") then break end
    if c == "'" then
      i = i + 1 -- two are one
    elseif c == "\\" and q == '"' then
      local e = v:sub(i + 1, i + 1)
      local n = HEX[e]
      local code = n and tonumber(v:sub(i + 2, i + 1 + n):match("^%x+$") or "", 16)
      if n and not code then return end
      c, i = n and utf8.char(code) or ESCAPES[e] or e, i + 1 + (n or 0)
    end
    out[#out + 1], i = c, i + 1
  end
  if v:find("^%s*$", i + 1) or v:find("^%s+#", i + 1) then return table.concat(out) end
end

-- a .pez's manifest: info.yml's `key: value` lines (at times a json object instead), else the older info.txt's
-- `Key: value` lines, read as Phira does
function phigrospp.charts.manifest(pez)
  local files = phigrospp.unzip(pez, function(path) return path == "info.yml" or path == "info.txt" end)
  local yml = files["info.yml"] and files["info.yml"]:gsub("^\239\187\191", "")
  if yml and yml:find("^%s*{") then return json.decode(yml) end
  local info = {}
  for line in (yml or files["info.txt"] or error("its .pez has no info.yml", 0)):gmatch("[^\r\n]+") do
    if yml then
      local key, value = line:match("^([%w_]+)%s*:(.*)$")
      if key and (value == "" or value:find("^%s")) then info[key] = scalar(value:match("^%s*(.-)%s*$")) end
    else
      local key, value = line:match("^(.-): (.*)$")
      key = key and TXT[key:match("^%s*(.-)%s*$")]
      if key then info[key] = value end
    end
  end
  return info
end

-- the song or chapter an asset key of the game is about, and which of its files: Assets/Tracks/<id>/music.wav,
-- .../Illustration[Blur|LowRes].jpg, Assets/Tracks/#ChapterCover/<code>[Blur].jpg
local function asset(key)
  local folder, name = key:match("^Assets/Tracks/([^/]+)/(.+)$")
  local s = byId[folder]
  if folder == "#ChapterCover" then
    local code, blur = name:match("^(.-)(Blur)%.jpg$")
    local c = byCode[code or name:match("^(.-)%.jpg$")]
    return c and (blur and c.blur or c.cover)
  end
  if not s then return end
  if name:find("^music") then return s.music, s end
  return name:find("^IllustrationBlur") and s.blur or name:find("^Illustration") and s.cover or nil
end

-- images ---------------------------------------------------------------------------------------------------------

-- the game's illustrations are 40.96 units wide in the world (a 256 px blur at 6.25 pixels per unit): a level's
-- background, a sprite renderer, only fills the screen at that size
local WIDTH = 40.96
local KEPT = 8 -- covers kept once no loader shows them, so going back to a song doesn't load its cover again
local illustrations, shown = {}, {} -- path -> sprite, and { loader =, path = } of the cover each loader shows

-- a chapter can have more covers than memory holds: those no loader shows any more are destroyed past KEPT. a loader
-- scrolled on to another song still shows its last cover until the next one is ready, so that one is kept too
local function illustration(loader, path)
  local alive, used, count = { { loader = loader, path = path } }, { [path] = true }, 0
  for _, s in ipairs(shown) do
    if s.loader ~= loader and il2cpp.alive(s.loader) then alive[#alive + 1], used[s.path] = s, true end
  end
  shown = alive
  if illustrations[path] then return illustrations[path] end
  for _ in pairs(illustrations) do count = count + 1 end
  if count >= KEPT then
    for p, sprite in pairs(illustrations) do
      if not used[p] then
        UE.Object.Destroy(sprite.texture)
        UE.Object.Destroy(sprite)
        illustrations[p] = nil
      end
    end
  end
  local texture = UE.Texture2D(2, 2)
  UE.ImageConversion.LoadImage(texture, il2cpp.bytes(phigrospp.read(path)), true) -- its pixels on the gpu only
  local sprite = UE.Sprite.Create(texture, { 0, 0, texture.width, texture.height }, { 0.5, 0.5 }, texture.width / WIDTH)
  texture.hideFlags, sprite.hideFlags = 32, 32 -- DontUnloadUnusedAsset, it outlives scenes
  illustrations[path] = sprite
  return sprite
end

-- a scrolled song list gives its cover loader each song it passes: a cover not made yet loads once it stays on one
local SETTLE = 0.1

-- shows a custom cover in a loader of the game once it's downloaded, unless the loader moved on to another key. a
-- low-res preview loader is done at once: the song list's loading screen waits for one, and asks again every frame
local function show(loader, key, file, settle)
  loader._code = key
  if il2cpp.is(loader, CS.AddressableImageLoaderWithLowResPreview) then
    loader.loadedImage, loader.loadImageOver, loader.loadedLowResImage = true, true, true
  end
  local function display(ok)
    if not ok or not il2cpp.alive(loader) or loader._code ~= key then return end
    -- what the game's LoadImage does around loading its sprite
    loader:CheckInitialized()
    loader:set__settedFile(illustration(loader, file.path))
    loader:set_imageEnabled(true)
    loader:set_ImageLoaded(true)
    if loader.onLoaded then loader.onLoaded:Invoke() end
  end
  if illustrations[file.path] or not settle then return get(file, display) end
  after(SETTLE, function() get(file, display) end)
end

-- sharp: a loader showing a low-res image before a transition to the sharp one, which ours skip straight to
local function imageHook(class, method, sharp)
  hook(class, method, {
    skip = function(loader, key)
      if sharp then key = key:gsub("LowRes(%.jpg)$", "%1"):gsub("Blur(%.jpg)$", "%1") end
      local file, music = asset(key)
      if not file or music then return false end
      -- a chapter card closing sets its key to "", which loads the low-res key again: ours is the one it shows
      if method == "SetLowResImage" then loader.lowResImageCode = key end
      show(loader, key, file, sharp)
      return true
    end,
  })
end

imageHook(CS.AddressableImageLoader, "set_Code")
imageHook(CS.AddressableImageLoader, "LoadImage") -- the level yields it itself, a skipped one yields a frame
for _, method in ipairs({ "set_Code", "SetLowResImage", "SetImageWithTransition" }) do
  imageHook(CS.AddressableImageLoaderWithLowResPreview, method, true)
end

-- music ----------------------------------------------------------------------------------------------------------

-- the decoded music of one custom song at a time (its preview, level and result screen share it), the song being
-- decoded, and the game's audio sources set to our songs: each gets the music when it's its song's
local music, decoding, sources = nil, nil, {}
local held -- the hook holding a level's clock while its music is still decoding

local function refresh()
  local alive = {}
  for _, s in ipairs(sources) do
    if il2cpp.alive(s.source) and s.source.clipKey == s.key then
      local clip = music and music.id == s.id and music.clip or nil
      s.source.clipFile, s.source.audioSource.clip, s.source.loadOver = clip, clip, clip ~= nil
      alive[#alive + 1] = s
    end
  end
  sources = alive
end

-- decodes a song's music, unless it's the one decoded or being decoded. the one it replaces is stopped, as scrolling
-- the song list passes many songs
local function want(s)
  if music and music.id == s.id or decoding and decoding.id == s.id then return end
  if decoding and decoding.job then decoding.job:cancel() end
  decoding = { id = s.id, started = now() }
  local mine = decoding
  for _, f in ipairs(playable(s)) do get(f, function() end) end -- the charts too, a level start needs them
  get(s.music, function(ok)
    if ok and decoding == mine then decoding.job = phigrospp.decode(s.music.path) end
  end)
end

-- a song's music is decoded again, for the game's sources still playing it or when asked
function forget(id, asked)
  if music and music.id == id then
    UE.Object.Destroy(music.clip)
    music = nil
  end
  if decoding and decoding.id == id then
    if decoding.job then decoding.job:cancel() end
    decoding = nil
  end
  refresh()
  for _, s in ipairs(sources) do asked = asked or s.id == id end
  if asked and byId[id] then want(byId[id]) end
end

function phigrospp.charts.music(id) forget(id, true) end

-- a chapter of chapter{} gone with its songs, shown no more once the chapter screen starts again
function phigrospp.charts.remove(code)
  local c = byCode[code]
  if not c then return end
  for i, o in ipairs(chapters) do
    if o == c then table.remove(chapters, i) end
  end
  byCode[code] = nil
  for _, s in ipairs(c.songs) do
    byId[s.id] = nil
    forget(s.id)
  end
end

hook(CS.AddressableAudioSource, "set_Clip", {
  skip = function(source, key)
    local _, s = asset(key)
    if not s then return false end
    source.clipKey = key
    sources[#sources + 1] = { source = source, key = key, id = s.id }
    refresh()
    -- the song list sets every song's preview at once, it decodes the one picked
    if scene() ~= "SongSelector" then want(s) end
    -- a level started at once (phigrospp.play, a quick tap) would play before its music exists
    if scene() == "Level" and not (music and music.id == s.id) and not held then
      held = hook(CS.ProgressControl, "Update", { skip = function() return true end })
    end
    return true
  end,
})

on("update", function()
  local picked = scene() == "SongSelector" and byId[phigrospp.selected()]
  if picked then want(picked) end
  if not (decoding and decoding.job) then return end
  local samples, channels, rate = decoding.job:poll()
  if not samples then return end
  local clip = UE.AudioClip.Create(decoding.id, #samples // channels, channels, rate, false)
  clip:SetData(samples, 0)
  clip.hideFlags = 32 -- DontUnloadUnusedAsset, it outlives scenes
  if music then UE.Object.Destroy(music.clip) end
  print(("charts: %s decoded in %.1fs"):format(decoding.id, now() - decoding.started))
  music, decoding = { id = decoding.id, clip = clip }, nil
  refresh()
  if held then unhook(held) end
  held = nil
end)

-- a level left before its music came would hold the next one's clock
on("scene", function(name)
  if held and name ~= "Level" then
    unhook(held)
    held = nil
  end
end)

-- a reload drops the result screen's protection, so one of our songs is left before it can count
on("unload", function()
  if music then UE.Object.Destroy(music.clip) end
  if decoding and decoding.job then decoding.job:cancel() end
  for _, sprite in pairs(illustrations) do
    UE.Object.Destroy(sprite.texture)
    UE.Object.Destroy(sprite)
  end
  if playing() and byId[playing().id] then phigrospp.leave() end
end)

-- playing --------------------------------------------------------------------------------------------------------

-- the song screen shows as many levels as the constructor counts (2 to 4, from which charts are unlocked)
local WIDTHS = { 200, 150, 115, 100 } -- the level bar's width for 1 to 4 levels, from the constructor

hook(CS.SongSelectorItem, ".ctor", 4, {
  after = function(item, info)
    local s = byId[info.songsId]
    if not s then return end
    item["<PlayableLevelCount>k__BackingField"] = #s.levels
    item["<SelectorTargetWidth>k__BackingField"] = WIDTHS[#s.levels]
  end,
})

-- the level slider names and colours a level by its position: it gets our song's order, or the game's back
local POSITION = { EZ = 0, HD = 1, IN = 2, AT = 3, SP = 4 }
local colors

local function slide(slider)
  colors = colors or { [0] = slider.levelColor[0], slider.levelColor[1], slider.levelColor[2], slider.levelColor[3],
    phigrospp.ui.colours.SP }
  -- chapter 8 and 9 have song screens of their own, with a level slider but no SongSelector
  local s = byId[phigrospp.selected()]
  for i = 0, 3 do
    local name = s and songsItem(s).levels[i] or LEVELS[i + 1]
    CS.LevelSliderController.LEVEL_NAMES[i], slider.levelColor[i] = name, colors[POSITION[name]]
  end
end

-- an SP level is "?" wherever the game writes a level's number: its level bar still has that look (HideInfo)
local function sp(slider) return CS.LevelSliderController.LEVEL_NAMES[slider.targetLevel] == "SP" end
local function unknown(slider)
  if sp(slider) then slider.difficultyText.text = "?" end
end

hook(CS.LevelSliderController, "MoveToLevel", { before = slide })
hook(CS.LevelSliderController, "JumpToLevel", { before = slide, after = unknown })
hook(il2cpp.find("%f[%w]LevelSliderController%.<Anim>")[1], "MoveNext", {
  after = function(self) unknown(self["<>4__this"]) end,
})
hook(CS.SongSelector, "SetText", {
  after = function(selector)
    if sp(selector.levelSliderController) then selector.difficulty.text = "?" end
  end,
})
hook(CS.SongSelectorItem, "SetText", {
  after = function(item, level)
    if item["<Unlocked>k__BackingField"] and level < item["<PlayableLevelCount>k__BackingField"]
      and item.songInfo.levels[level] == "SP" then
      item.selectorItemUpside.difficulty.text, item.selectorItemDownside.difficulty.text = "?", "?"
    end
  end,
})
hook(CS.LevelInfo, "UpdateInfo", {
  skip = function(info, level)
    if level ~= "SP" then return false end
    info:HideInfo(level)
    return true
  end,
})

-- the level loads the plain song's EZ chart (its asset must exist), then ours replaces it before anything reads it
hook(CS.SongsItem, "GetLevelStartInfo", {
  after = function(item, _, info)
    if not byId[item.songsId] then return end
    info.chartAddressableKey = ("Assets/Tracks/%s/Chart_EZ.json"):format(plainSong().songsId)
    if info.songsLevel == "SP" then info.songsDifficulty = "?" end
  end,
})

hook(CS.DoppelgangerLevelEffect, "TryStripHdUnlockNote", {
  before = function(chart, info)
    local s = byId[info.songsId]
    for _, l in ipairs(s and s.levels or {}) do
      if l.name == info.songsLevel then
        local text, extras = phigrospp.phc(phigrospp.read(l.chart.path))
        UE.JsonUtility.FromJsonOverwrite(text, chart)
        phigrospp.extras(chart, extras, l.chart.path:match("^(.*)/"))
      end
    end
    if s and info.mirror then chart:Mirror() end
    -- any song's Chart as it's about to be played: loaded, mirrored, and not laid out for the screen yet
    phigrospp.emit("chart", chart)
  end,
})

-- play waits for a song's files, with the download's progress shown
hook(CS.SongSelector, "NormalStart", {
  skip = function(selector)
    local s = byId[phigrospp.selected()]
    if not s then return false end
    local files, missing = playable(s), false
    for _, f in ipairs(files) do missing = missing or not ready(f) end
    if not missing then return false end
    coroutine.wrap(function()
      local left, failed = #files, false
      local box = { title = s.title, yes = false, no = "Cancel", progress = function()
        local done = 0
        for _, f in ipairs(files) do
          local length = f.request and tonumber(f.request:GetResponseHeader("Content-Length"))
          done = done + (ready(f) and 1 or length and f.request.downloadedBytes / length or 0)
        end
        return done / #files, "Downloading"
      end }
      for _, f in ipairs(files) do
        get(f, function(ok)
          left, failed = ok and left - 1 or left, failed or not ok
          if not ok or left == 0 then box.close(ok) end
        end)
      end
      local fine = phigrospp.ui.confirm(box)
      if fine and il2cpp.alive(selector) then return selector:NormalStart() end
      if failed then toast("The download failed") end
    end)()
    return true
  end,
})

-- a chapter without songs opens what its empty function shows instead of an empty song list
hook(CS.ChapterSelector, "LoadSongSelector", {
  skip = function(_, code)
    local c = byCode[code]
    if not (c and c.empty and #c.songs == 0) then return false end
    coroutine.wrap(c.empty)()
    return true
  end,
})

-- records --------------------------------------------------------------------------------------------------------

-- what the player did with our songs, kept by Phigros++ since the game's save can't: { records = { ["<id>.<level>"] =
-- { score, accuracy, fc } }, bought = { [id] = true }, last = { [chapter code] = index of the song last selected } }
local PROGRESS = DIR .. "/progress.lua"
local progress = IO.File.Exists(PROGRESS) and load(phigrospp.read(PROGRESS), "=progress", "t", {})()
  or { records = {}, bought = {} }
progress.last = progress.last or {}

local function saveProgress()
  local lines = { "return { records = {" }
  for k, v in pairs(progress.records) do
    lines[#lines + 1] = ("  [%q] = { score = %q, accuracy = %q, fc = %s },"):format(k, v.score, v.accuracy, v.fc)
  end
  lines[#lines + 1] = "}, bought = {"
  for id in pairs(progress.bought) do lines[#lines + 1] = ("  [%q] = true,"):format(id) end
  lines[#lines + 1] = "}, last = {"
  for code, index in pairs(progress.last) do lines[#lines + 1] = ("  [%q] = %d,"):format(code, index) end
  lines[#lines + 1] = "} }"
  phigrospp.write(PROGRESS, table.concat(lines, "\n"))
end

local HIGHEST = 1000000 -- the best score there is, a mod can give a play any

on("finish", function(result)
  local chart = playing()
  if not byId[chart.id] or not phigrospp.counts() or phigrospp.modifiers.ranked(phigrospp.modifiers.play()) ~= 0
    or math.type(result.score) ~= "integer" or result.score > HIGHEST then return end
  local key = chart.id .. "." .. chart.difficulty
  local r = progress.records[key] or {}
  progress.records[key] = { score = math.max(r.score or 0, result.score),
    accuracy = math.max(r.accuracy or 0, result.accuracy), fc = r.fc or result.fc }
  saveProgress()
end)

hook(GI, "GetSongRecord", {
  after = function(_, id, level)
    if not byId[id] then return end
    local r, record = progress.records[id .. "." .. level], CS.LevelRecord()
    if r then record.s, record.a, record.c = r.score, r.accuracy, r.fc and 1 or 0 end
    return record
  end,
})

-- the save -------------------------------------------------------------------------------------------------------

-- the game saves where its chapter and song screens were: none of it may name ours (nothing outside Phigros++ knows
-- them), and the chapter screen's index is saved as it'd be without our cards. buying a song is the exception
local cards, leaving, passing, reopen

-- saves past the guard below, which is back even when it fails: a mod can call from as deep as lua goes
local function pass(values)
  local ok, err = pcall(function()
    passing = true
    for key, value in pairs(values) do SaveManagement.SaveInt(key, value) end
  end)
  passing = false
  if not ok then error(err, 0) end
end

-- the index a chapter card would have without ours, nil for ours
local function vanilla(index)
  if cards[index] then return nil end
  local ours = 0
  for i in pairs(cards) do
    if i < index then ours = ours + 1 end
  end
  return index - ours
end

-- whether a save key or value names a custom song or chapter: keys hold song ids (<id>.Record.EZ) or end with
-- chapter codes (NowSong<code>), values are song ids, codes or asset keys. a key the save already has is the game's,
-- whatever a mod named its song
local function names(s, key)
  if type(s) ~= "string" then return false end
  if not key then return byId[s] ~= nil or byCode[s] ~= nil or asset(s) end
  local song = s:match("^(.*)%.Record%.")
  if song and gameSong(song) or SaveManagement.HasKey(s) then return false end
  -- the game keeps nothing under the id alone, and what it unlocks (<kind>key<name>) is only its own: one of its keys
  -- could be named as a song
  if byId[s] or s:find("^%dkey") then return false end
  for id in pairs(byId) do
    local i, j = s:find(id, 1, true)
    while i do
      -- not inside a word, as a short one can be
      if not s:sub(i - 1, i):find("^%w%w") and not s:sub(j, j + 1):find("^%w%w") then return true end
      i, j = s:find(id, i + 1, true)
    end
  end
  return byCode[s:match("^NowSong(.*)")] ~= nil
end

-- the frame of a save being loaded over this one, which may lower it all, and of a song being bought, which takes data.
-- both are over within the call, a frame at most when it fails
local loading, buying
hook(CS.CloudSaveManager, "LoadFromFolder", {
  before = function() loading = UE.Time.frameCount end,
  after = function() loading = nil end,
})

-- a record as the game writes it, nil for one no play gives
local function recorded(value)
  local s, a, c = value:match('^{"s":(%d+),"a":([%d.e-]+),"c":(%d+)}$')
  s, a = tonumber(s), tonumber(a)
  return s and a and s <= HIGHEST and a <= 100 and { s = s, a = a, c = tonumber(c) } or nil
end

-- whether the save would lose something of a record or an unlock: a mod can change the record the game compares a play
-- with, or have it save any. what's better in one is told to the replays, which know whether it's worth sending
local function spoils(key, value)
  if loading == UE.Time.frameCount then return false end
  if key:find("^%dkey") then return value < SaveManagement.LoadInt(key, 0) end
  local id, difficulty = key:match("^(.*)%.Record%.(%a+)$")
  if not id then return false end
  local new, better = recorded(value), {}
  if not new then return true end
  local old = recorded(SaveManagement.LoadString(key, "")) or { s = 0, a = 0, c = 0 }
  for field, now in pairs(new) do
    if now < old[field] then return true end
    if now > old[field] then better[field] = now end
  end
  if next(better) then phigrospp.replay.saving(id, difficulty, better) end
  return false
end

-- the player's data is saved as five units, one after the other. they're kept until the last to be saved together,
-- unless it makes less data: a mod can have a play's reward take some
local wallet = {}
local function data(unit)
  local total = 0
  for i = 4, 0, -1 do total = total * 1024 + unit("NumOfMoney" .. i) end
  return total
end

local function poorer(key, value)
  local frame = UE.Time.frameCount
  if not key:find("^NumOfMoney%d$") or loading == frame or buying == frame then return false end
  wallet[key] = value
  if key ~= "NumOfMoney4" then return true end
  if data(function(k) return wallet[k] end) >= data(function(k) return SaveManagement.LoadInt(k, 0) end) then
    pass(wallet)
  end
  return true
end

for _, method in ipairs({ "SaveBool", "SaveInt", "SaveFloat", "SaveString" }) do
  hook(SaveManagement, method, {
    skip = function(key, value)
      if passing then return false end
      if key:find("^LastChapter") and leaving and cards then
        -- the screen opens on our card again until the game saves another one
        reopen = cards[leaving] and leaving or nil
        if reopen then return true end
        local index = vanilla(value)
        if key == "LastChapterSelectorIndex" and index ~= value then
          if index then pass({ [key] = index }) end -- nil when a mod moved the screen to our card since
          return true
        end
      end
      local code = key:match("^NowSong(.+)")
      if byCode[code] and not SaveManagement.HasKey(key) then
        -- the song screen reopens on this song as it does in the game's chapters
        if progress.last[code] ~= value then
          progress.last[code] = value
          saveProgress()
        end
        return true
      end
      return names(key, true) or names(value) or spoils(key, value) or poorer(key, value)
    end,
  })
end

hook(SaveManagement, "LoadInt", {
  after = function(key, _, index)
    local code = key:match("^NowSong(.+)")
    if byCode[code] then return progress.last[code] end
    if key ~= "LastChapterSelectorIndex" or not cards then return end
    if reopen then return reopen end
    for i = index, index + #chapters do
      if vanilla(i) == index then return i end
    end
  end,
})

-- a priced song is locked until bought: the game's Buy spends the data, but the key it then gives is one of its own
-- keys only, so Phigros++ keeps that the song was bought
hook(GI, "GetRemainingUnlockTimes", {
  after = function(_, key) if byId[key] then return progress.bought[key] and 0 or 1 end end,
})

hook(CS.SongSelector, "Buy", {
  before = function() buying = UE.Time.frameCount end,
  after = function(selector)
    buying = nil
    local item = selector.SongItems._items[selector.nowSong]
    if byId[item.songInfo.songsId] and item.Unlocked then
      progress.bought[item.songInfo.songsId] = true
      saveProgress()
    end
  end,
})
-- the cards as the screen collected them, which a reload since its Start can't remember
hook(CS.ChapterSelector, "OnDisable", {
  before = function(selector)
    local infos = selector._chapterInfos
    leaving, cards = selector._nowChapterIndex, {}
    for i = 0, #infos - 1 do cards[i] = byCode[infos[i].chapterCode] and true or nil end
  end,
  after = function() leaving = nil end,
})

-- the chapter screen -----------------------------------------------------------------------------------------------

-- our cards are copies of the one of the chapter they follow, made before the screen's Start collects its cards
hook(CS.ChapterSelector, "Start", {
  before = function(selector)
    local panel, found, last = selector.chapterPanel, {}, {}
    for i = 0, panel.childCount - 1 do
      local child = panel:GetChild(i)
      local info = child:GetComponent(CS.ChapterInfo)
      if info then found[info.chapterCode] = child end
    end
    for _, c in ipairs(chapters) do
      local anchor = c.after or ""
      local after = last[anchor] or found[anchor] or panel:GetChild(panel.childCount - 1)
      local card = UE.Object.Instantiate(after.gameObject, panel, false)
      card.name = "phigrospp-" .. c.code
      card:GetComponent(CS.ChapterInfo).chapterCode = c.code
      card.transform:SetSiblingIndex(after:GetSiblingIndex() + 1)
      last[anchor], found[c.code] = card.transform, card.transform
    end
    cards = {}
    local index = 0
    for i = 0, panel.childCount - 1 do
      local info = panel:GetChild(i):GetComponent(CS.ChapterInfo)
      if info then
        cards[index] = byCode[info.chapterCode] and true or nil
        index = index + 1
      end
    end
  end,
})
