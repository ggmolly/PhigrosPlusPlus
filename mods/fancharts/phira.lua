-- Phira (phira.moe) as a site of fan charts: its charts listed with the filters it knows, and the files of one,
-- which come as a .pez (a zip of a manifest, the chart, its song, its picture and the images its lines show)

local json = phigrospp.json
local API, FILES = "https://phira.5wyxi.com", "^https://phira%.5wyxi%.com/files/[%x-]+$"
local ORDERS = { newest = "-created", rated = "-rating", hardest = "-difficulty", easiest = "difficulty" }
local LEVELS = { EZ = true, HD = true, IN = true, AT = true }
local DIVISIONS = { regular = true, troll = true, plain = true, visual = true } -- tags naming a chart's division
-- the older info.txt names a manifest's files its own way
local TXT = { Chart = "chart", Music = "music", Song = "music", Image = "illustration", Picture = "illustration" }

-- loose: the level, the difficulty and the charter can't be asked for, the search sorts its charts out itself
local R = { site = "phira", name = "Phira", ID = "^%d+$", loose = true }

local function encode(text)
  return (text:gsub("[^%w%-_%.~]", function(c) return ("%%%02X"):format(c:byte()) end))
end

local function credit(text) return text and text ~= "" and text or "Unknown" end

-- a chart as Phira lists it, as every site's are known here. its level is free text ("IN Lv.15"): one the game
-- doesn't have is played as SP
function R.entry(c)
  local id, level = ("%d"):format(c.id), c.level:match("^%a+")
  level = level and LEVELS[level:upper()] and level:upper() or "SP"
  local division = "regular"
  for _, tag in ipairs(c.tags) do division = DIVISIONS[tag] and tag or division end
  return { site = R.site, id = id, key = "phira-" .. id, raw = c, title = credit(c.name), artist = credit(c.composer),
    illustrator = credit(c.illustrator), charter = credit(c.charter), level = level, difficulty = c.difficulty,
    version = c.chartUpdated, rating = c.rating or 0, date = c.created, thumbnail = c.illustration .. ".thumbnail",
    webp = true, division = division }
end

-- a page (from 1) of the charts of a division Phira's own app lists (reviewed, not rated badly), from a coroutine:
-- its entries and whether more follow, nothing when Phira can't be reached
function R.page(f, page)
  local q = { "page=" .. page, "pageNum=30", "order=" .. ORDERS[f.sort], "reviewed=true", "division=" .. f.division,
    "rating=0.3,1" }
  if f.ranked then q[#q + 1] = "type=0" end
  if f.title ~= "" then q[#q + 1] = "search=" .. encode(f.title) end
  local status, body = phigrospp.fetch("GET", API .. "/chart?" .. table.concat(q, "&"))
  if status ~= 200 then return nil end
  local answer, entries = json.decode(body), {}
  for i, c in ipairs(answer.results) do entries[i] = R.entry(c) end
  return entries, page * 30 < answer.count
end

-- the chart of an id as Phira lists it, from a coroutine: nothing when it has none or can't be reached
function R.one(id)
  local status, body = phigrospp.fetch("GET", API .. "/chart/" .. id)
  return status == 200 and R.entry(json.decode(body)) or nil
end

function R.pieces(e)
  if not e.raw.file:find(FILES) then return nil, "Phira sent a file from another host" end
  return { e.raw.file }
end

-- a .pez's manifest: info.yml's `key: value` lines (at times a json object instead), else the older info.txt's
local function manifest(pez)
  local files = phigrospp.unzip(pez, function(path) return path == "info.yml" or path == "info.txt" end)
  local yml = files["info.yml"]
  if yml and yml:find("^%s*{") then return json.decode(yml) end
  local info = {}
  for line in (yml or files["info.txt"]):gmatch("[^\r\n]+") do
    local key, value = line:match("^([%w_]+):%s*(.-)%s*$")
    if key then info[yml and key or TXT[key] or key] = value:match([[^(["'])(.*)%1$]]) and value:sub(2, -2) or value end
  end
  return info
end

-- what the .pez holds: the chart as published is the .pez itself, its cover is made out of its picture
function R.unpack(_, bodies)
  local pez = bodies[1]
  local info = manifest(pez)
  local named = phigrospp.unzip(pez, function(path)
    return path == info.chart or path == info.music or path == info.illustration
  end)
  local picture = named[info.illustration]
  if picture:sub(1, 4) == "RIFF" then
    picture = phigrospp.webp(picture) or error("its picture is a WebP, which this device can't read", 0)
  end
  return { chart = named[info.chart], hashed = pez, offset = tonumber(info.offset) or 0,
    files = { ["music." .. (info.music:match("%.(%w+)$") or "ogg")] = named[info.music],
      ["cover.jpg"] = phigrospp.jpg(picture, 2048, 1080), ["blur.jpg"] = phigrospp.jpg(picture, 512, 270, true) },
    texture = function(name) return phigrospp.unzip(pez, function(path) return path == name end)[name] end }
end

return R
