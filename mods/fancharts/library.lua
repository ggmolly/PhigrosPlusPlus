-- the fan charts on the device, each in phigros++/<site>/<id>/: chart.json (the chart as its site lists it),
-- <LEVEL>.phc with the files its extras name (images, hit sounds, shaders, videos), its song, cover.jpg, blur.jpg,
-- sha512 (of its file as published), converter (the CONVERTER it was converted by) and offset (ms, the player's,
-- kept through an update). nothing goes through phigros.tools

local IO, json = CS.System.IO, phigrospp.json

-- what phigrospp.fan.convert writes, bumped with any change to it: a chart converted by an older one shows Update, as
-- the device keeps no file to convert again
local L = { SITES = { phizone = require("phizone"), phira = require("phira") }, CONVERTER = 6 }

function L.dir(site) return ("%s/%s/"):format(phigrospp.root, site) end

for site in pairs(L.SITES) do IO.Directory.CreateDirectory(L.dir(site)) end

-- the downloaded charts by their song's id. one downloaded before fan charts had leaderboards has no hash. a .pez
-- unpacked there by hand is left out: its chart.json is the chart itself, without a .phc beside it or the folder's id
function L.downloaded()
  local have = {}
  for site, source in pairs(L.SITES) do
    local found = IO.DirectoryInfo(L.dir(site)):GetDirectories()
    for i = 0, #found - 1 do
      local dir = L.dir(site) .. found[i].Name
      local raw = found[i].Name:find(source.ID) and IO.File.Exists(dir .. "/chart.json")
        and #IO.Directory.GetFiles(dir, "*.phc") > 0 and json.decode(phigrospp.read(dir .. "/chart.json"))
      if raw and tostring(raw.id) == found[i].Name then
        local e = source.entry(raw)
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

-- a chart's folder out of what was downloaded, as { name = data }. an error says why it can't be made. its chart
-- becomes a .phc as official() of coo's src/fan/root.zig makes it, the package being what its site unpacked
local function build(source, e, bodies)
  local got = source.unpack(e, bodies)
  local files = got.files
  local phc, names = phigrospp.fan.convert(got.chart, got)
  files[e.level .. ".phc"], files["chart.json"] = phc, json.encode(e.raw)
  files.sha512 = phigrospp.hex(phigrospp.crypto.sha512(got.hashed or got.chart))
  -- a .pez's converter names only the files it has, a PhiZone chart's are asked for one by one
  for _, name in ipairs(names) do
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
  function job.progress()
    if converting then return 1, "Converting the chart" end
    local length = request and tonumber(request:GetResponseHeader("Content-Length"))
    return (at - 1 + (length and request.downloadedBytes / length or 0)) / #pieces, "Downloading"
  end
  function job.cancel()
    job.cancelled = true
    if request then request:Abort() end
  end
  coroutine.wrap(function()
    local bodies = {}
    for i, url in ipairs(pieces) do
      at = i
      local status, body = phigrospp.wait(function(back) request = phigrospp.fetch("GET", url, nil, back, 0) end)
      request = nil -- disposed once it answered
      if job.cancelled then return end
      if status ~= 200 then return done(("%s answered %d"):format(source.name, status)) end
      bodies[i] = body
    end
    -- the conversion holds the game until it's done (seconds for the largest charts): the dialog says so first.
    -- a timer set now may still run this frame, the one it sets runs the next, after the dialog drew
    converting = true
    phigrospp.wait(function(back) after(0, function() after(0, back) end) end)
    local ok, files = pcall(build, source, e, bodies)
    if job.cancelled then return end
    if not ok then return done("This chart can't be converted: " .. files) end
    -- the folder is only made here, in one go: a job canceled earlier may still end while another downloads it
    if IO.Directory.Exists(part) then IO.Directory.Delete(part, true) end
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
