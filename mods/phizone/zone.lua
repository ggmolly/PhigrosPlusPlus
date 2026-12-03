-- the PhiZone client: its charts listed with filters, and one downloaded and converted into phigros++/phizone/<guid>/
-- (chart.json, the chart as listed, <LEVEL>.phc, music.ogg, cover.jpg, blur.jpg). nothing goes through phigros.tools

local IO, json = CS.System.IO, phigrospp.json
local rpe, pec = require("rpe"), require("pec")
local API, RES = "https://api.phi.zone", "https://res.phizone.cn/"
local PER_PAGE = 20
local GUID = "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$"
-- the file host converts its webp illustrations, which the game can't read
local COVER = "?imageMogr2/thumbnail/!2048x1080r/gravity/Center/crop/2048x1080/format/jpg/quality/85"
local BLUR = "?imageMogr2/thumbnail/512x270!/blur/30x12/format/jpg"
local THUMB = "?imageMogr2/thumbnail/!360x190r/gravity/Center/crop/360x190/format/jpg"

local Z = { DIR = phigrospp.root .. "/phizone/", LEVELS = { "EZ", "HD", "IN", "AT", "SP" } } -- by levelType + 1
Z.SORTS = { { "Newest", "DateCreated", true }, { "Most played", "PlayCount", true }, { "Most liked", "LikeCount", true },
  { "Best rated", "Rating", true }, { "Hardest", "Difficulty", true }, { "Easiest", "Difficulty", false } }
Z.SHOWS = { "All", "Downloaded", "Not downloaded" }

IO.Directory.CreateDirectory(Z.DIR)

-- waits in a coroutine for what start gives its callback
local function wait(start)
  local co = coroutine.running()
  start(function(...) assert(coroutine.resume(co, ...)) end)
  return coroutine.yield()
end

local function get(url) return wait(function(back) phigrospp.fetch("GET", url, nil, back) end) end

local function encode(text)
  return (text:gsub("[^%w%-_%.~]", function(c) return ("%%%02X"):format(c:byte()) end))
end

-- the names in an authorName, whose users are written [PZUser:<id>:<name>:PZRT]
function Z.names(author)
  local names = (author or ""):gsub("%[PZUser%a*:%d+:(.-):PZRT%]", "%1")
  return names ~= "" and names or "Unknown"
end

local function ours(url) return type(url) == "string" and url:sub(1, #RES) == RES end

function Z.level(chart) return Z.LEVELS[chart.levelType + 1] end
function Z.thumbnail(chart) return ours(chart.song.illustration) and chart.song.illustration .. THUMB or nil end

-- a TimeSpan ("hh:mm:ss.fffffff") in seconds
local function seconds(span)
  local h, m, s = span:match("^(%d+):(%d+):([%d.]+)$")
  return h * 3600 + m * 60 + tonumber(s)
end

-- the downloaded charts as they were listed, by id
function Z.downloaded()
  local found, have = IO.DirectoryInfo(Z.DIR):GetDirectories(), {}
  for i = 0, #found - 1 do
    local id = found[i].Name
    if id:find(GUID) then have[id] = json.decode(phigrospp.read(Z.DIR .. id .. "/chart.json")) end
  end
  return have
end

-- a downloaded chart as a song of chapter{}
function Z.song(chart)
  local s, dir = chart.song, Z.DIR .. chart.id
  local function credit(value) return value and value ~= "" and value or "Unknown" end
  return { id = "phizone-" .. chart.id, folder = dir, title = credit(s.title), artist = Z.names(s.authorName),
    illustrator = credit(s.illustrator), music = dir .. "/music.ogg",
    preview = s.previewStart and { seconds(s.previewStart), seconds(s.previewEnd) },
    levels = { [Z.level(chart)] = { difficulty = chart.difficulty, charter = Z.names(chart.authorName) } } }
end

local NONE = { charts = {}, more = false }

-- a page (from 1) of the charts the filters let through, from a coroutine: { charts =, more = }, nil when PhiZone
-- can't be reached. have is what Z.downloaded gives
function Z.list(f, page, have)
  local sort = Z.SORTS[f.sort]
  local q = { "RangeFormat=0", "RangeFormat=1", "Page=" .. page, "PerPage=" .. PER_PAGE, "Order=" .. sort[2] }
  if sort[3] then q[#q + 1] = "Desc=true" end
  for i, name in ipairs(Z.LEVELS) do
    if f.levels[name] then q[#q + 1] = "RangeLevelType=" .. i - 1 end
  end
  if f.min then q[#q + 1] = "MinDifficulty=" .. f.min end
  if f.max then q[#q + 1] = "MaxDifficulty=" .. f.max end
  if f.ranked then q[#q + 1] = "IsRanked=true" end
  if f.charter ~= "" then q[#q + 1] = "ContainsAuthorName=" .. encode(f.charter) end
  if f.show == 2 then
    for id in pairs(have) do q[#q + 1] = "RangeId=" .. id end
    if not next(have) then return NONE end
  end
  -- charts have no title of their own: their songs are found first
  if f.title ~= "" then
    local status, body = get(API .. "/songs?PerPage=100&ContainsTitle=" .. encode(f.title))
    if status ~= 200 then return nil end
    local songs = json.decode(body).data
    if #songs == 0 then return NONE end
    for _, s in ipairs(songs) do q[#q + 1] = "RangeSongId=" .. s.id end
  end
  local status, body = get(API .. "/charts?" .. table.concat(q, "&"))
  if status ~= 200 then return nil end
  local answer, charts = json.decode(body), {}
  for _, c in ipairs(answer.data) do
    if f.show ~= 3 or not have[c.id] then charts[#charts + 1] = c end
  end
  return { charts = charts, more = answer.hasNext }
end

-- the official chart json of a chart file, made a little each frame
local function convert(chart, source)
  local co = coroutine.create(function()
    return phigrospp.tophc(rpe.convert(chart.format == 1 and pec.parse(source) or json.decode(source)))
  end)
  while true do
    local ok, phc = coroutine.resume(co)
    if not ok then return nil, phc end
    if coroutine.status(co) == "dead" then return phc end
    wait(function(back) after(0, back) end)
  end
end

-- downloads a chart into its folder, written beside it first so a half download is never there, then done(why)
-- with why it failed. returns its job: progress() gives how much is done and what, cancel() gives up. nil and why
-- for a chart that can't be downloaded
function Z.download(chart, done)
  local s = chart.song
  if not chart.id:find(GUID) or Z.level(chart) == nil then return nil, "PhiZone sent a chart Phigros++ can't read" end
  if not (ours(chart.file) and ours(s.file) and ours(s.illustration)) then
    return nil, "PhiZone sent a file from another host"
  end
  local files = { { chart.file }, { s.file, "music.ogg" }, { s.illustration .. COVER, "cover.jpg" },
    { s.illustration .. BLUR, "blur.jpg" } }
  local part, dir = Z.DIR .. chart.id .. ".part/", Z.DIR .. chart.id
  local job, at, request, converting = {}, 0, nil, false
  local function clean() IO.Directory.Delete(part, true) end
  function job.progress()
    if converting then return 1, "Converting the chart" end
    local length = request and tonumber(request:GetResponseHeader("Content-Length"))
    return (at - 1 + (length and request.downloadedBytes / length or 0)) / #files, "Downloading"
  end
  function job.cancel()
    job.cancelled = true
    if request then request:Abort() end
  end
  if IO.Directory.Exists(part) then clean() end
  IO.Directory.CreateDirectory(part)
  coroutine.wrap(function()
    local source
    for i, f in ipairs(files) do
      at = i
      local status, body = wait(function(back) request = phigrospp.fetch("GET", f[1], nil, back, 0) end)
      if job.cancelled then return clean() end
      if status ~= 200 then
        clean()
        return done(("PhiZone answered %d"):format(status))
      end
      if f[2] then phigrospp.write(part .. f[2], body) else source = body end
    end
    request, converting = nil, true
    local phc, why = convert(chart, source)
    if job.cancelled then return clean() end
    if not phc then
      clean()
      return done("This chart can't be converted: " .. why)
    end
    phigrospp.write(part .. Z.level(chart) .. ".phc", phc)
    phigrospp.write(part .. "chart.json", json.encode(chart))
    if IO.Directory.Exists(dir) then IO.Directory.Delete(dir, true) end
    IO.Directory.Move(part, dir)
    done()
  end)()
  return job
end

function Z.delete(id) IO.Directory.Delete(Z.DIR .. id, true) end

return Z
