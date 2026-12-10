-- Phira (phira.moe) as a site of fan charts: its charts listed with the filters it knows, and the files of one,
-- which come as a .pez (a zip of a manifest, the chart, its song, its picture and the images its lines show)

local json = phigrospp.json
local API, FILES = "https://phira.5wyxi.com", "^https://phira%.5wyxi%.com/files/[%x-]+$"
local ORDERS = { newest = "-created", rated = "-rating", hardest = "-difficulty", easiest = "difficulty" }
local LEVELS = { EZ = true, HD = true, IN = true, AT = true }
local DIVISIONS = { regular = true, troll = true, plain = true, visual = true } -- tags naming a chart's division
-- the older info.txt names a manifest's keys its own way
local TXT = { Chart = "chart", Music = "music", Song = "music", Image = "illustration", Picture = "illustration",
  AspectRatio = "aspectRatio", BackgroundDim = "backgroundDim" }
-- a double-quoted yaml string's escapes: these, a code of 2, 4 or 8 hex digits, else the character itself
local ESCAPES, HEX = { n = "\n", r = "\r", t = "\t", ["0"] = "\0" }, { x = 2, u = 4, U = 8 }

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
local function manifest(pez)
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

-- what the .pez holds: the chart as published is the .pez itself, its cover is made out of its picture. the package
-- phigrospp.fan.convert reads: `info` its manifest, `extra` its extra.json, file(name) any of its files, has(name)
-- whether there is one, told without unpacking it
function R.unpack(_, bodies)
  local pez = bodies[1]
  local info, names = manifest(pez), {}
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
