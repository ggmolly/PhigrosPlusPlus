-- the fan charts on the device, each in phigros++/<site>/<id>/: chart.json (the chart as its site lists it),
-- <LEVEL>.phc with the files its extras name (images, hit sounds, shaders, videos), its song, cover.jpg, blur.jpg,
-- sha512 (of its file as published), converter (the CONVERTER it was converted by) and offset (ms, the player's,
-- kept through an update). nothing goes through phigros.tools

local IO, json = CS.System.IO, phigrospp.json
local rpe, pec = require("rpe"), require("pec")

-- what rpe.lua and pec.lua write, bumped with any change to it: a chart converted by an older one shows Update, as
-- the device keeps no file to convert again
local L = { SITES = { phizone = require("phizone"), phira = require("phira") }, CONVERTER = 4 }

function L.dir(site) return ("%s/%s/"):format(phigrospp.root, site) end

for site in pairs(L.SITES) do IO.Directory.CreateDirectory(L.dir(site)) end

-- the downloaded charts by their song's id. one downloaded before fan charts had leaderboards has no hash
function L.downloaded()
  local have = {}
  for site, source in pairs(L.SITES) do
    local found = IO.DirectoryInfo(L.dir(site)):GetDirectories()
    for i = 0, #found - 1 do
      local dir = L.dir(site) .. found[i].Name
      if found[i].Name:find(source.ID) and IO.File.Exists(dir .. "/chart.json") then
        local e = source.entry(json.decode(phigrospp.read(dir .. "/chart.json")))
        e.dir, e.hash = dir, IO.File.Exists(dir .. "/sha512") and phigrospp.read(dir .. "/sha512") or nil
        e.offset = IO.File.Exists(dir .. "/offset") and tonumber(phigrospp.read(dir .. "/offset")) or 0
        e.converter = IO.File.Exists(dir .. "/converter") and tonumber(phigrospp.read(dir .. "/converter")) or 1
        have[e.key] = e
      end
    end
  end
  return have
end

-- a downloaded chart as a song of chapter{}
function L.song(e)
  return { id = e.key, folder = e.dir, title = e.title, artist = e.artist, illustrator = e.illustrator,
    music = IO.Directory.GetFiles(e.dir, "music.*")[0], preview = e.preview,
    levels = { [e.level] = { difficulty = e.difficulty, charter = e.charter,
      source = e.hash and { site = e.site, id = e.id, hash = e.hash } } } }
end

-- runs fn a little each frame: a conversion yields between a chart's lines
local function stepped(fn)
  local co = coroutine.create(fn)
  while true do
    local results = table.pack(coroutine.resume(co))
    if not results[1] then error(results[2], 0) end
    if coroutine.status(co) == "dead" then return table.unpack(results, 2, results.n) end
    phigrospp.wait(function(back) after(0, back) end)
  end
end

-- a chart file as official chart json and its extras, the same as official() of web/src/fan/chart.ts: Re:PhiEdit
-- json, official json or PEC text, told apart as Phira does unless its site says it's PEC. `got` is what its site
-- unpacked: `offset` (seconds) is what it adds to the chart's own, and a .pez's (with its manifest `info`) is the
-- package rpe.convert reads
local function official(source, got)
  source = source:gsub("^\239\187\191", "")
  local chart, extras, pkg = source, nil, got.info and got
  got.pec = got.pec or source:sub(1, 1) ~= "{"
  if got.pec then
    chart, extras = stepped(function() return rpe.convert(pec.parse(source), pkg) end)
  elseif source:find('"META"', 1, true) then
    chart, extras = stepped(function() return rpe.convert(json.decode(source), pkg) end)
  end
  if got.offset ~= 0 then
    chart = chart:gsub('"offset"%s*:%s*([%d.eE+-]+)', function(n) return ('"offset":%.9g'):format(n + got.offset) end, 1)
  end
  return chart, extras
end

-- the files the extras name, to go next to the .phc: a .pez's converter names only those it has, a PhiZone chart's
-- are asked for one by one
local function named(extras)
  local out = {}
  for _, line in ipairs(extras.lines) do
    out[#out + 1] = line.texture
    for _, n in ipairs(line.looks or {}) do
      if n.sound ~= "tap" and n.sound ~= "drag" and n.sound ~= "flick" then out[#out + 1] = n.sound end
    end
  end
  for _, e in ipairs(extras.effects or {}) do out[#out + 1] = e.file end
  for _, v in ipairs(extras.videos or {}) do out[#out + 1] = v.file end
  return out
end

-- a chart's folder out of what was downloaded, as { name = data }. an error says why it can't be made
local function build(source, e, bodies)
  local got = source.unpack(e, bodies)
  local chart, extras = official(got.chart, got)
  local files = got.files
  files[e.level .. ".phc"], files["chart.json"] = phigrospp.tophc(chart, extras), json.encode(e.raw)
  files.sha512 = phigrospp.hex(phigrospp.crypto.sha512(got.hashed or got.chart))
  for _, name in ipairs(extras and named(json.decode(extras)) or {}) do
    if not files[name] then
      if name:find("[%c\\:]") or ("/" .. name .. "/"):find("/%.?%.?/") then error("it holds the unsafe path " .. name, 0) end
      files[name] = got.file(name) or error("it misses the file " .. name, 0)
    end
  end
  return files
end

-- downloads a chart into its folder, written beside it first so a half download is never there, then done(why)
-- with why it failed. returns its job: progress() gives how much is done and what, cancel() gives up. nil and why
-- for a chart that can't be downloaded
function L.download(e, done)
  local source = L.SITES[e.site]
  if not e.id:find(source.ID) or not e.level then return nil, source.name .. " sent a chart Phigros++ can't read" end
  local pieces, why = source.pieces(e)
  if not pieces then return nil, why end
  local dir = L.dir(e.site) .. e.id
  local part = dir .. ".part/"
  local job, at, request, converting = {}, 0, nil, false
  local function clean() IO.Directory.Delete(part, true) end
  function job.progress()
    if converting then return 1, "Converting the chart" end
    local length = request and tonumber(request:GetResponseHeader("Content-Length"))
    return (at - 1 + (length and request.downloadedBytes / length or 0)) / #pieces, "Downloading"
  end
  function job.cancel()
    job.cancelled = true
    if request then request:Abort() end
  end
  if IO.Directory.Exists(part) then clean() end
  IO.Directory.CreateDirectory(part)
  coroutine.wrap(function()
    local bodies = {}
    for i, url in ipairs(pieces) do
      at = i
      local status, body = phigrospp.wait(function(back) request = phigrospp.fetch("GET", url, nil, back, 0) end)
      if job.cancelled then return clean() end
      if status ~= 200 then
        clean()
        return done(("%s answered %d"):format(source.name, status))
      end
      bodies[i] = body
    end
    request, converting = nil, true
    local ok, files = pcall(build, source, e, bodies)
    if job.cancelled then return clean() end
    if not ok then
      clean()
      return done("This chart can't be converted: " .. files)
    end
    for name, data in pairs(files) do
      IO.Directory.CreateDirectory((part .. name):match("^(.*)/"))
      phigrospp.write(part .. name, data)
    end
    phigrospp.write(part .. "converter", tostring(L.CONVERTER))
    if IO.Directory.Exists(dir) then
      if IO.File.Exists(dir .. "/offset") then phigrospp.write(part .. "offset", phigrospp.read(dir .. "/offset")) end
      IO.Directory.Delete(dir, true)
    end
    IO.Directory.Move(part, dir)
    done()
  end)()
  return job
end

function L.delete(e) IO.Directory.Delete(e.dir, true) end

function L.retime(e, ms)
  e.offset = ms
  phigrospp.write(e.dir .. "/offset", ("%g"):format(ms))
end

return L
