-- Phira (phira.moe) as a site of fan charts: its charts listed with the filters it knows, and the files of one,
-- which come as a .pez (a zip of a manifest, the chart, its song, its picture and the images its lines show)

local json = phigrospp.json
local API, FILES = "https://phira.5wyxi.com", "^https://phira%.5wyxi%.com/files/[%x-]+$"
local ORDERS = { newest = "-created", rated = "-rating", hardest = "-difficulty", easiest = "difficulty" }
local LEVELS = { EZ = true, HD = true, IN = true, AT = true }
local DIVISIONS = { regular = true, troll = true, plain = true, visual = true } -- tags naming a chart's division

-- loose: the level, the difficulty and the charter can't be asked for, the search sorts its charts out itself
local R = { site = "phira", name = "Phira", ID = "^%d+$", loose = true }

local function encode(text)
  return (text:gsub("[^%w%-_%.~]", function(c) return ("%%%02X"):format(c:byte()) end))
end

local function credit(text) return text and text ~= "" and text or "Unknown" end

-- a chart as Phira lists it, as every site's are known here. its level is free text ("IN Lv.15"): one the game
-- doesn't have is played as SP, and its difficulty a float32 (16.700003), taken as it's shown
function R.entry(c)
  local id, level = ("%d"):format(c.id), c.level:match("^%a+")
  level = level and LEVELS[level:upper()] and level:upper() or "SP"
  local division = "regular"
  for _, tag in ipairs(c.tags) do division = DIVISIONS[tag] and tag or division end
  return { site = R.site, id = id, key = "phira-" .. id, raw = c, title = credit(c.name), artist = credit(c.composer),
    illustrator = credit(c.illustrator), charter = credit(c.charter), level = level,
    difficulty = tonumber(("%g"):format(c.difficulty)), version = c.chartUpdated, rating = c.rating or 0,
    date = c.created, thumbnail = c.illustration .. ".thumbnail", picture = c.illustration, webp = true,
    division = division, description = c.description }
end

-- a page (from 1) of the charts of a division Phira's own app lists (reviewed, not rated badly), from a coroutine:
-- its entries, whether more follow and how many pages there are, nothing when Phira can't be reached. its search
-- looks into titles and charters alike
function R.page(f, page)
  local q = { "page=" .. page, "pageNum=30", "order=" .. ORDERS[f.sort], "reviewed=true", "division=" .. f.division,
    "rating=0.3,1" }
  if f.ranked then q[#q + 1] = "type=0" end
  local text = f.title ~= "" and f.title or f.charter
  if text ~= "" then q[#q + 1] = "search=" .. encode(text) end
  local status, body = phigrospp.fetch("GET", API .. "/chart?" .. table.concat(q, "&"))
  if status ~= 200 then return nil end
  local answer, entries = json.decode(body), {}
  for i, c in ipairs(answer.results) do entries[i] = R.entry(c) end
  local pages = math.ceil(answer.count / 30)
  return entries, page < pages, pages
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

-- what the .pez holds: the chart as published is the .pez itself, its cover is made out of its picture. the package
-- phigrospp.fan.convert reads: `info` its manifest, `extra` its extra.json, file(name) any of its files, has(name)
-- whether there is one, told without unpacking it
function R.unpack(_, bodies)
  local pez = bodies[1]
  local info, names = phigrospp.charts.manifest(pez), {}
  local named = phigrospp.unzip(pez, function(path)
    names[path] = true
    return path == info.chart or path == info.music or path == info.illustration or path == "extra.json"
  end)
  local chart = named[info.chart] or error("its .pez has no chart", 0)
  local music = named[info.music] or error("its .pez has no song", 0)
  local picture = named[info.illustration] or error("its .pez has no picture", 0)
  if picture:sub(1, 4) == "RIFF" then
    picture = phigrospp.webp(picture) or error("its picture is a WebP, which this device can't read", 0)
  end
  return { chart = chart, hashed = pez, offset = tonumber(info.offset) or 0, info = info, extra = named["extra.json"],
    files = { ["music." .. (info.music:match("%.(%w+)$") or "ogg")] = music,
      ["cover.jpg"] = phigrospp.jpg(picture, 2048, 1080), ["blur.jpg"] = phigrospp.jpg(picture, 512, 270, true) },
    file = function(name) return phigrospp.unzip(pez, function(path) return path == name end)[name] end,
    has = function(name) return names[name] or false end }
end

return R
