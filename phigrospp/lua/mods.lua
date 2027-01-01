-- mods installed from GitHub releases (the wiki's Publishing a mod page). each lives in installed/<owner>/<name>/, away
-- from mods/ so the files watcher never reloads halfway through an install. a release holds mod.zip (init.lua at its
-- root or in one folder) or mod.lua, and <asset>.sig when signed: the author's public key, then their signature of
-- the repo, the tag and the asset's sha-512

local IO, crypto = CS.System.IO, phigrospp.crypto
local DIR = phigrospp.root .. "/installed"
-- no owner on github has a dot in their name
local INDEX, REGISTRY, STAGING = DIR .. "/.index", DIR .. "/.registry", DIR .. "/.new"
local TRASH, STARTS = DIR .. "/.old", DIR .. "/.starts"
local GRANTED = DIR .. "/.granted" -- "<repo> <permission>" lines, what the player let each mod do (samuelle/permissions.lua)
local LISTING, LATEST = DIR .. "/.listing", DIR .. "/.releases"
local FRESH = 300 -- seconds phigros.tools' answer is kept for before it's asked again
-- signs the registry of the catalog's reviewed releases and their authors' keys (scripts/registry.sh), never the release key
local CATALOG_KEY = phigrospp.unhex("98a336735cc2490bd43ac42080c0e360e6dc8ab23c6a189cae9c5c0f97e6b5d1")
local REGISTRY_DOMAIN, MOD_DOMAIN = "phigros++ mods v1\0", "phigros++ mod v1\0" -- a signature is only good for one use
local ASSET_CAP, UNPACKED_CAP, FILES_CAP = 32 << 20, 64 << 20, 512
local NEEDS = '"needs"%s*:%s*"(%d+%.%d+%.%d+)"' -- in a mod.json

-- installed[repo] ("owner/name" in lowercase) = { repo =, version = its tag, file = "mod.zip" or "mod.lua", size = on
-- the device, key = the hex key its release was signed with, enabled =, error = why it didn't load, granted =
-- { [permission] = true } }.
-- registry: what the catalog lists, listed[repo] = the { version =, hash = } reviewed and authors[owner] = their key.
-- catalog: what phigros.tools says of the registry's mods, in its order and by repo, nothing until it's known
local mods = { installed = {}, registry = { time = 0, authors = {}, listed = {} } }
phigrospp.mods = mods

IO.Directory.CreateDirectory(DIR)

-- the lines of one of our files, made empty the first time
local function stored(path)
  if not IO.File.Exists(path) then phigrospp.write(path, "") end
  return phigrospp.read(path):gmatch("[^\n]+")
end

for line in stored(INDEX) do
  local repo, version, file, size, key, enabled = line:match("^(%S+) (%S+) (%S+) (%d+) (%S+) (%d)$")
  mods.installed[repo] = { repo = repo, version = version, file = file, size = tonumber(size), key = key ~= "-" and key or nil,
    enabled = enabled == "1", granted = {} }
end
for line in stored(GRANTED) do
  local repo, id = line:match("^(%S+) (%S+)$")
  if mods.installed[repo] then mods.installed[repo].granted[id] = true end
end

-- the latest release github gave for a repo and when: { time =, release = }, kept in a file as a reload forgets. what
-- the release needs ends its line, when it says so
local asked = {}
for line in stored(LATEST) do
  local repo, time, version, file, size, needs = line:match("^(%S+) (%d+) (%S+) (%S+) (%d+) (%S*)$")
  asked[repo] = { time = tonumber(time), release = { repo = repo, version = version, file = file, size = tonumber(size),
    needs = needs ~= "" and needs or nil } }
end

-- where a mod's files are
function mods.folder(repo) return ("%s/%s/"):format(DIR, repo) end

local function save()
  local lines = {}
  for repo, m in pairs(mods.installed) do
    lines[#lines + 1] = ("%s %s %s %d %s %d\n"):format(repo, m.version, m.file, m.size, m.key or "-", m.enabled and 1 or 0)
  end
  table.sort(lines)
  phigrospp.write(INDEX, table.concat(lines))
  lines = {}
  for repo, m in pairs(mods.installed) do
    for id in pairs(m.granted) do lines[#lines + 1] = ("%s %s\n"):format(repo, id) end
  end
  table.sort(lines)
  phigrospp.write(GRANTED, table.concat(lines))
  lines = {}
  for repo, a in pairs(asked) do
    lines[#lines + 1] = ("%s %d %s %s %d %s\n"):format(repo, a.time, a.release.version, a.release.file, a.release.size,
      a.release.needs or "")
  end
  table.sort(lines)
  phigrospp.write(LATEST, table.concat(lines))
end

-- this start is a good one (mods.start)
function mods.started() IO.File.Delete(STARTS) end

-- the player changed the mods: this start let them
local function changed()
  mods.started()
  save()
end

-- the owner/name a link, a raw file's url or "owner/name" itself names, as github allows them and in lowercase: what
-- the folder, the signature and the registry go by. nil for anything else
function mods.repo(text)
  local path = text:match("^%s*(.-)%s*$"):gsub("^%a+://[^/]*/", "")
  local owner, name = path:match("^([%w-]+)/([%w._-]+)$")
  if not owner then owner, name = path:match("^([%w-]+)/([%w._-]+)[/?#]") end
  name = name and name:gsub("%.git$", "")
  if not owner or name == "" or name == "." or name == ".." then return nil end
  return (owner .. "/" .. name):lower()
end

-- the registry ---------------------------------------------------------------------------------------------------

-- its first line is when it was published: an older one than the one known is a replay
local function accept(text, signature)
  if #signature ~= 64 or not crypto.verify(CATALOG_KEY, REGISTRY_DOMAIN .. text, signature) then
    return print("mods: the registry isn't signed by the catalog key")
  end
  local r = { time = tonumber(text:match("^time (%d+)\n")), authors = {}, listed = {} }
  if r.time < mods.registry.time then return print("mods: the registry is older than the one known") end
  for author, key in text:gmatch("\n([%w-]+):(%x+)") do r.authors[author] = phigrospp.unhex(key) end
  for repo, version, hash in text:gmatch("\n([%w-]+/[%w._-]+) (%S+) (%x+)") do
    r.listed[repo] = { version = version, hash = hash }
  end
  mods.registry = r
  return true
end

-- phigros.tools' listing isn't trusted: only what it says of the registry's releases is kept. the mods needing a version
-- of Phigros++ are apart, where the games before 1.14.0, which would install them, don't look
local function list(body)
  local listing = phigrospp.json.decode(body)
  mods.catalog = {}
  for _, part in ipairs({ listing.mods, listing.needing or {} }) do
    for _, mod in ipairs(part) do
      local reviewed = mods.registry.listed[mod.repo]
      if reviewed and reviewed.version == mod.version then
        mods.catalog[#mods.catalog + 1], mods.catalog[mod.repo] = mod, mod
      end
    end
  end
  table.sort(mods.catalog, function(a, b)
    if a.stars ~= b.stars then return a.stars > b.stars end
    return a.repo < b.repo
  end)
end

-- both are kept, so the catalog shows offline and after a reload. the listing's file starts with when it was asked
local checked = 0
if IO.File.Exists(REGISTRY) then accept(phigrospp.read(REGISTRY), phigrospp.read(REGISTRY .. ".sig")) end
if IO.File.Exists(LISTING) then
  local time, body = phigrospp.read(LISTING):match("^(%d+)\n(.*)$")
  checked = tonumber(time)
  list(body)
end

-- asks phigros.tools for the registry and its listing, unless it answered less than FRESH seconds ago. done() runs
-- later either way, catalog.failed says it couldn't be reached and nothing was known
function mods.refresh(done)
  if os.time() - checked < FRESH then return after(0, done) end
  local function failed()
    mods.catalog = mods.catalog or { failed = true }
    done()
  end
  phigrospp.request("GET", "/catalog/registry.txt", nil, function(status, text)
    if status ~= 200 then return failed() end
    phigrospp.request("GET", "/catalog/registry.txt.sig", nil, function(code, signature)
      if code == 200 and accept(text, signature) then
        phigrospp.write(REGISTRY, text)
        phigrospp.write(REGISTRY .. ".sig", signature)
      end
      phigrospp.request("GET", "/catalog/index.json", nil, function(answered, body)
        if answered ~= 200 then return failed() end
        checked = os.time()
        list(body)
        phigrospp.write(LISTING, ("%d\n%s"):format(checked, body))
        done()
      end)
    end)
  end)
end

-- installing -----------------------------------------------------------------------------------------------------

-- the hash a review names, of what sha512sum says of each file (scripts/review.sh). not the archive's: two programs can
-- read the same one differently, and what was reviewed is what came out of it
local function digest(files)
  local paths, lines = {}, {}
  for path in pairs(files) do paths[#paths + 1] = path end
  table.sort(paths)
  for i, path in ipairs(paths) do lines[i] = ("%s  %s\n"):format(phigrospp.hex(crypto.sha512(files[path])), path) end
  return phigrospp.hex(crypto.sha512(table.concat(lines)))
end

-- whether a release may be installed and the hex key it's signed with, or nil and why not. one of the catalog must be the
-- one reviewed, signed by its author's key. another may be unsigned, but once it came signed it keeps that key
local function trusted(repo, tag, data, files, signed, pinned)
  local reviewed, hash = mods.registry.listed[repo], crypto.sha512(data)
  if reviewed and (tag ~= reviewed.version or digest(files) ~= reviewed.hash) then
    return nil, "this release wasn't reviewed yet"
  end
  local wanted = mods.registry.authors[repo:match("^[^/]+")] or pinned and phigrospp.unhex(pinned)
  if not signed then
    if reviewed or pinned then return nil, "this release isn't signed" end
    return true
  end
  local key = signed:sub(1, 32)
  if #signed ~= 96 or not crypto.verify(key, MOD_DOMAIN .. repo .. "\0" .. tag .. "\0" .. hash, signed:sub(33)) then
    return nil, "this release's signature is wrong"
  end
  if wanted and key ~= wanted then return nil, "this release is signed by another key than its author's" end
  return true, phigrospp.hex(key)
end

-- the files of a zip as { path = data }, those only(path) wants when given. we write each one ourselves, so a path
-- leaving the mod's folder is refused here, and what's read is counted: a zip unpacking to more than the caps is
-- refused whatever its headers say
function phigrospp.unzip(data, only)
  local archive = IO.Compression.ZipArchive(IO.MemoryStream(il2cpp.bytes(data)), 0, false, nil) -- ZipArchiveMode.Read
  local entries, files, total = archive.Entries, {}, 0
  if entries.Count > FILES_CAP then error("it has too many files", 0) end
  local buffer = il2cpp.bytes(("\0"):rep(65536))
  for i = 0, entries.Count - 1 do
    local entry = entries:get_Item(i)
    local path = entry.FullName
    if path:sub(-1) ~= "/" and (not only or only(path)) then -- not a folder's own entry
      -- an empty, "." or ".." part (an absolute path starts with an empty one), a drive or a windows separator
      if path:find("[%c\\:]") or ("/" .. path .. "/"):find("/%.?%.?/") then error("it holds an unsafe path", 0) end
      local stream, parts = entry:Open(), {}
      repeat
        local n = stream:Read(buffer, 0, 65536)
        total = total + n
        if total > UNPACKED_CAP then error("it unpacks to too much", 0) end
        parts[#parts + 1] = il2cpp.unbytes(buffer):sub(1, n)
      until n == 0
      stream:Dispose()
      files[path] = table.concat(parts)
    end
  end
  archive:Dispose()
  return files
end

-- a release's files with init.lua at their root: a zip made of one folder holding everything loses that folder
local function unpack(file, data)
  if file == "mod.lua" then return { ["init.lua"] = data } end
  local files = phigrospp.unzip(data)
  if files["init.lua"] then return files end
  local top, inside = nil, {}
  for path, content in pairs(files) do
    local folder, rest = path:match("^([^/]+)/(.+)$")
    if not folder or top and folder ~= top then error("it has no init.lua at its root", 0) end
    top, inside[rest] = folder, content
  end
  if not inside["init.lua"] then error("it has no init.lua", 0) end
  return inside
end

-- a mod's folder gone, whatever is in it: it's moved first, as a path of its files may be too long to delete from there
local function drop(repo)
  local dir = DIR .. "/" .. repo
  if IO.Directory.Exists(TRASH) then IO.Directory.Delete(TRASH, true) end
  if not IO.Directory.Exists(dir) then return end
  IO.Directory.Move(dir, TRASH)
  IO.Directory.Delete(TRASH, true)
end

-- the mod's folder is replaced whole: what a mod writes there is gone with its next release
local function write(repo, files)
  local dir, size = DIR .. "/" .. repo, 0
  if IO.Directory.Exists(STAGING) then IO.Directory.Delete(STAGING, true) end
  for path, data in pairs(files) do
    local file = STAGING .. "/" .. path
    IO.Directory.CreateDirectory(file:match("^(.*)/"))
    phigrospp.write(file, data)
    size = size + #data
  end
  drop(repo)
  IO.Directory.CreateDirectory(dir:match("^(.*)/"))
  IO.Directory.Move(STAGING, dir)
  return size
end

-- downloads a release, { repo =, version =, file =, size = } as the catalog or mods.latest gives it, then done(why) with
-- why it can't be installed, or done(nil, ready): ready.asks is what it asks that the player didn't grant yet (see
-- samuelle.asks), and ready.install() installs it, granting all of it. the mod runs after the next phigrospp.reload().
-- returns its job: progress() from 0 to 1, and to give up, cancelled = true then request:Abort()
function mods.install(release, done)
  local repo, job = release.repo, {}
  local url = ("https://github.com/%s/releases/download/%s/%s"):format(repo, release.version, release.file)
  function job.progress() return job.data and 1 or job.request.downloadedBytes / release.size end
  local function finish(signed)
    local old = mods.installed[repo]
    -- an archive is someone else's data: what's wrong with it is told to the player, not thrown
    local unpacked, files, asks = pcall(function()
      local files = unpack(release.file, job.data)
      return files, phigrospp.samuelle.asks(files["mod.json"])
    end)
    if not unpacked then return done(files) end
    local ok, key = trusted(repo, release.version, job.data, files, signed, old and old.key)
    if not ok then return done(key) end
    local granted, new = {}, {}
    for _, ask in ipairs(asks) do
      granted[ask.id] = true
      if not (old and old.granted[ask.id]) then new[#new + 1] = ask end
    end
    done(nil, { release = release, asks = new, install = function()
      mods.installed[repo] = { repo = repo, version = release.version, file = release.file, size = write(repo, files),
        key = key, enabled = not old or old.enabled, granted = granted }
      changed()
    end })
  end
  job.request = phigrospp.fetch("GET", url, nil, function(status, data)
    if job.cancelled then return end
    if status ~= 200 then return done(("GitHub answered %d"):format(status)) end
    if #data > ASSET_CAP then return done("it's too big") end
    job.data = data
    job.request = phigrospp.fetch("GET", url .. ".sig", nil, function(code, signed)
      if job.cancelled then return end
      if code ~= 200 and code ~= 404 then return done(("GitHub answered %d"):format(code)) end
      finish(code == 200 and signed or nil)
    end)
  end, 0)
  return job
end

function mods.uninstall(repo)
  mods.installed[repo], asked[repo] = nil, nil
  changed()
  drop(repo)
end

function mods.enable(repo, enabled)
  mods.installed[repo].enabled = enabled
  changed()
end

function mods.off()
  for _, m in pairs(mods.installed) do m.enabled = false end
  changed()
end

-- the latest release of any repo, asked to github itself: done(release), or done(nil, why), never at once. github
-- answers an address 60 times an hour: an answer younger than `age` seconds is given again instead of asking
function mods.latest(repo, done, age)
  local known = asked[repo]
  if known and age and os.time() - known.time < age then return after(0, function() done(known.release) end) end
  phigrospp.fetch("GET", ("https://api.github.com/repos/%s/releases/latest"):format(repo), nil, function(status, body)
    if status ~= 200 then return done(nil, status == 404 and "it has no release" or ("GitHub answered %d"):format(status)) end
    local answer, sizes = phigrospp.json.decode(body), {}
    for _, asset in ipairs(answer.assets) do sizes[asset.name] = asset.size end
    local file = sizes["mod.zip"] and "mod.zip" or sizes["mod.lua"] and "mod.lua"
    if not file then return done(nil, "its latest release has no mod.zip or mod.lua") end
    if not answer.tag_name:find("^[%w._+-]+$") then return done(nil, "its latest release has an unusable tag") end
    local release = { repo = repo, version = answer.tag_name, file = file, size = sizes[file] }
    phigrospp.fetch("GET", ("https://raw.githubusercontent.com/%s/%s/mod.json"):format(repo, release.version), nil,
      function(code, manifest)
        release.needs = code == 200 and manifest:match(NEEDS) or nil
        asked[repo] = { time = os.time(), release = release }
        save()
        done(release)
      end)
  end)
end

-- for mods ---------------------------------------------------------------------------------------------------------

-- the folder of the mod the function `level` frames up is from, when it has one of its own. the loader's own
-- require of a mod comes from C, with no frame there
local function folder(level)
  local frame = debug.getinfo(level + 1, "S")
  local source = frame and frame.source or ""
  local repo = phigrospp.repo(source)
  return repo and mods.folder(repo) or source:match("^@(.-/mods/[^/]+/)"), source
end

-- the folder of the mod calling it, where its release's files are: installed/<owner>/<name>/, mods/<name>/ for a
-- folder of mods/, mods/ for a single file
function phigrospp.dir()
  local dir, source = folder(2)
  return dir or source:match("^@(.*/)")
end

-- the mod a chunk is from by its source: "owner/name" and true once installed, "mods/<name>" in mods/, nil for the
-- core and the bundle's mods
local function modOf(source)
  local repo = phigrospp.repo(source)
  if repo then return repo, true end
  local name = not source:find("^@bundle/") and source:match("/mods/([^/]+)")
  return name and "mods/" .. name:gsub("%.lua$", "") or nil
end

-- the mod a function was called from, `level` calls above the one asking as debug.getinfo counts them:
-- "owner/name@version" once installed, "mods/<name>" in mods/, nil for the core and the bundle's mods
function mods.caller(level)
  local name, installed = modOf(select(2, folder(level + 1)))
  return installed and ("%s@%s"):format(name, mods.installed[name].version) or name
end

-- a mod's lines in the log start with its name
local say = print
function print(...) -- luacheck: ignore 121
  local name = mods.caller(2)
  if name then return say(("[%s]"):format(name), ...) end
  return say(...)
end

-- how often each mod's handlers and hooks failed since load and the last error, { count =, message = } by modOf's
-- name, shown in the Mods tab. the first failure of a mod is told in a toast
mods.failures = {}
function phigrospp.failed(fn, err)
  local name = modOf(debug.getinfo(fn, "S").source)
  if not name then return end
  local failure = mods.failures[name]
  if not failure then
    failure = { count = 0 }
    mods.failures[name] = failure
    toast(("%s failed: %s"):format(name, tostring(err):match("[^\n]*")), { seconds = 8 })
  end
  failure.count, failure.message = failure.count + 1, tostring(err):sub(1, 1500)
end

-- whether the bundle has a mod of that name, whose copy in mods/ runs in its place as it would
local function builtin(name)
  return phigrospp.bundle["mods/" .. name .. ".lua"] or phigrospp.bundle["mods/" .. name .. "/init.lua"]
end

-- what the mod.json of a mod's folder asks, see samuelle.asks
local function asks(dir)
  local manifest = dir .. "mod.json"
  return phigrospp.samuelle.asks(IO.File.Exists(manifest) and phigrospp.read(manifest) or nil)
end

-- a mod of mods/, sandboxed as it will be once installed. who puts one there by hand grants what it asks
local function runLocal(name)
  local root = phigrospp.root .. "/mods/"
  local alone, dir = IO.File.Exists(root .. name .. ".lua"), root .. name .. "/"
  local granted = {}
  for _, ask in ipairs(alone and {} or asks(dir)) do granted[ask.id] = true end
  local file = alone and root .. name .. ".lua" or dir .. "init.lua"
  return assert(phigrospp.samuelle.load(".mods/" .. name, dir, file, granted))(name, file)
end

-- require("util") is first util.lua (or util/init.lua) of the calling mod's own folder, run once: the bundle's mods
-- run the same from mods/, and two can each have their util. the bridge requires each mod by its name
local anywhere, own = require, {}

function require(name)
  local dir, source = folder(2)
  if source == "" and not builtin(name) then return runLocal(name) end
  local path = dir and dir .. name:gsub("%.", "/")
  for _, file in ipairs(dir and { path .. ".lua", path .. "/init.lua" } or {}) do
    local bundled = file:match("^bundle/(.*)")
    if own[file] == nil and (bundled and phigrospp.bundle[bundled] or IO.File.Exists(file)) then
      local result = assert(load(phigrospp.read(file), "@" .. file, "t"))(name, file)
      own[file] = result == nil or result
    end
    if own[file] ~= nil then return own[file] end
  end
  return anywhere(name)
end

tab("Mods") -- drawn by catalog.lua, named here to come before the tabs of the mods themselves

-- the seconds a start lasts to be a good one, enough to reach the Mods tab, and how many bad ones in a row stop the mods
local STEADY, TRIES = 30, 3

-- the installed mods, once the core is there: the Mods tab stays to remove one whatever they do. one that fails is told
-- in it, the others still load. none does when the last starts all ended early, which one of them can be the cause of
function mods.start()
  local repos = {}
  for repo, m in pairs(mods.installed) do
    if m.enabled then repos[#repos + 1] = repo end
  end
  if #repos == 0 then return end
  local starts = IO.File.Exists(STARTS) and #phigrospp.read(STARTS) or 0
  after(STEADY, mods.started)
  if starts >= TRIES then
    return toast("Your mods are off until the next launch, as Phigros++ kept stopping while they started", { seconds = 10 })
  end
  -- a reload isn't a start: a mod may ask one for each thing the player tries
  if not phigrospp.reloaded then phigrospp.write(STARTS, ("."):rep(starts + 1)) end
  table.sort(repos)
  for _, repo in ipairs(repos) do
    local dir, name = mods.folder(repo), repo:match("[^/]+$")
    -- its mod.json was fine once installed, but Phigros++ can go back to an older version
    local current, why = pcall(asks, dir)
    local ok = current and xpcall(function()
      -- settings are kept under the repository's name, which would open those of ours
      if name == "core" or builtin(name) then error("a mod of Phigros++ itself has its name", 0) end
      assert(phigrospp.samuelle.load(repo, dir, dir .. "init.lua", mods.installed[repo].granted))()
    end, function(err)
      why = debug.traceback(type(err) == "string" and err or "it failed with a " .. type(err), 2)
    end)
    if ok then
      print("loaded " .. repo)
    else
      mods.installed[repo].error = why
      print(("%s failed: %s"):format(repo, why))
    end
  end
end
