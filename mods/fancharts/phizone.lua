-- PhiZone (phi.zone) as a site of fan charts: its charts listed with the filters it knows, and the files of one

local json = phigrospp.json
local API, RES = "https://api.phi.zone", "https://res.phizone.cn/"
local LEVELS = { "EZ", "HD", "IN", "AT", "SP" } -- by levelType + 1
local ORDERS = { newest = "Order=DateCreated&Desc=true", rated = "Order=Rating&Desc=true",
  hardest = "Order=Difficulty&Desc=true", easiest = "Order=Difficulty", played = "Order=PlayCount&Desc=true",
  liked = "Order=LikeCount&Desc=true" }
-- the file host converts its webp illustrations, which the game can't read
local COVER = "?imageMogr2/thumbnail/!2048x1080r/gravity/Center/crop/2048x1080/format/jpg/quality/85"
local BLUR = "?imageMogr2/thumbnail/512x270!/blur/30x12/format/jpg"
local THUMB = "?imageMogr2/thumbnail/!480x270r/gravity/Center/crop/480x270/format/jpg"
local PICTURE = "?imageMogr2/thumbnail/!1280x720r/gravity/Center/crop/1280x720/format/jpg/quality/85"

local P = { site = "phizone", name = "PhiZone",
  ID = "^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$" }

local function encode(text)
  return (text:gsub("[^%w%-_%.~]", function(c) return ("%%%02X"):format(c:byte()) end))
end

-- the names in an authorName, whose users are written [PZUser:<id>:<name>:PZRT]
local function names(author)
  local found = (author or ""):gsub("%[PZUser%a*:%d+:(.-):PZRT%]", "%1")
  return found ~= "" and found or "Unknown"
end

local function ours(url) return type(url) == "string" and url:sub(1, #RES) == RES end

-- a TimeSpan ("hh:mm:ss.fffffff") in seconds
local function seconds(span)
  local h, m, s = span:match("^(%d+):(%d+):([%d.]+)$")
  return h * 3600 + m * 60 + tonumber(s)
end

-- a chart as PhiZone lists it, as every site's are known here
function P.entry(c)
  local s = c.song
  return { site = P.site, id = c.id, key = "phizone-" .. c.id, raw = c, title = s.title or "Unknown",
    artist = names(s.authorName), illustrator = s.illustrator or "Unknown", charter = names(c.authorName),
    level = LEVELS[c.levelType + 1], difficulty = c.difficulty, version = c.fileChecksum, rating = c.rating / 5,
    date = c.dateCreated, thumbnail = ours(s.illustration) and s.illustration .. THUMB or nil,
    picture = ours(s.illustration) and s.illustration .. PICTURE or nil, description = c.description,
    plays = c.playCount,
    preview = s.previewStart and { seconds(s.previewStart), seconds(s.previewEnd) } }
end

-- a page (from 1) of the charts the filters let through, from a coroutine: its entries and whether more follow,
-- nothing when PhiZone can't be reached
function P.page(f, page, per)
  local q = { "RangeFormat=0", "RangeFormat=1", "Page=" .. page, "PerPage=" .. (per or 20), ORDERS[f.sort] }
  for i, name in ipairs(LEVELS) do
    if f.levels[name] then q[#q + 1] = "RangeLevelType=" .. i - 1 end
  end
  if f.min then q[#q + 1] = "MinDifficulty=" .. f.min end
  if f.max then q[#q + 1] = "MaxDifficulty=" .. f.max end
  if f.ranked then q[#q + 1] = "IsRanked=true" end
  if f.charter ~= "" then q[#q + 1] = "ContainsAuthorName=" .. encode(f.charter) end
  -- charts have no title of their own: their songs are found first
  if f.title ~= "" then
    local status, body = phigrospp.fetch("GET", API .. "/songs?PerPage=100&ContainsTitle=" .. encode(f.title))
    if status ~= 200 then return nil end
    local songs = json.decode(body).data
    if #songs == 0 then return {}, false end
    for _, s in ipairs(songs) do q[#q + 1] = "RangeSongId=" .. s.id end
  end
  local status, body = phigrospp.fetch("GET", API .. "/charts?" .. table.concat(q, "&"))
  if status ~= 200 then return nil end
  local answer, entries = json.decode(body), {}
  for i, c in ipairs(answer.data) do entries[i] = P.entry(c) end
  return entries, answer.hasNext
end

-- the chart of an id as PhiZone lists it, from a coroutine: nothing when it has none or can't be reached
function P.one(id)
  local status, body = phigrospp.fetch("GET", API .. "/charts/" .. id)
  return status == 200 and P.entry(json.decode(body).data) or nil
end

-- what a chart is downloaded from, nil and why when it can't be
function P.pieces(e)
  local c, s = e.raw, e.raw.song
  if not (ours(c.file) and ours(s.file) and ours(s.illustration)) then
    return nil, "PhiZone sent a file from another host"
  end
  return { c.file, s.file, s.illustration .. COVER, s.illustration .. BLUR }
end

-- what the pieces hold: the chart file as published, the files kept as they are, and file(name) for a file its
-- extras name (an image, a hit sound), which PhiZone lists apart
function P.unpack(e, bodies)
  local assets
  return { chart = bodies[1], pec = e.raw.format == 1, offset = 0,
    files = { ["music.ogg"] = bodies[2], ["cover.jpg"] = bodies[3], ["blur.jpg"] = bodies[4] },
    file = function(name)
      if not assets then
        local status, body = phigrospp.fetch("GET", ("%s/charts/%s/assets?PerPage=200"):format(API, e.id))
        if status ~= 200 then error(("PhiZone answered %d"):format(status), 0) end
        assets = json.decode(body).data
      end
      for _, asset in ipairs(assets) do
        if asset.name == name and ours(asset.file) then
          local status, body = phigrospp.fetch("GET", asset.file)
          if status ~= 200 then error(("PhiZone answered %d"):format(status), 0) end
          return body
        end
      end
    end }
end

return P
