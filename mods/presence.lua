-- the player's discord status, shown by the discord app of the device on their profile (phigrospp.presence): the
-- song played with the time left, the result once it's over, or the menus, the room they're in and links to
-- phigros.tools
if not phigrospp.presenceAvailable then return end

local enabled = setting("Discord status", true, { category = "Friends", hint = "Shows what you play on your Discord profile" })
local account = phigrospp.discordAccount
if account then
  button(function() return account() and "Unlink Discord" or "Link Discord" end, function() account(not account()) end,
    { category = "Friends", shown = enabled })
end

-- discord takes 5 updates every 20 seconds, the last one waiting meanwhile is sent once the gap is over
local GAP = 4
local ROOM_PLAYERS = 8 -- web/src/rooms.ts

-- waiting: the status to send, false to clear it. shown: whether discord may show one, the sdk isn't loaded until then
local waiting, sent, shown = nil, -math.huge, enabled()
local opened = os.time()
local room, seen -- the room the player is in, and what of it the status shows
local attempts, tried = 0, nil -- the player's plays of a chart in a row, and which (its id and level)
local current -- makes the status of now again, when the room or a setting changes (menus until a song)

local function seated()
  local n = 0
  for _, p in ipairs(room.players) do
    if not p.watching then n = n + 1 end
  end
  return n
end

-- the room's players as a party, and its page and a Join opening it (web/server/routes/_discord) for a room without
-- a password (a locked one says nothing of itself). then the player's profile, or where to get phigros++
local function links(status)
  if room then
    status.party = { id = room.id, size = seated(), max = ROOM_PLAYERS }
    if not room.locked then
      status.party.join = room.id
      table.insert(status.buttons, 1, { label = "Watch the room", url = phigrospp.site .. "/rooms/" .. room.id })
    end
  end
  local profile = phigrospp.profileLink()
  table.insert(status.buttons, profile and { label = "Profile on phigros.tools", url = profile }
    or { label = "Get Phigros++", url = phigrospp.site .. "/phigrospp" })
  return status
end

local function show(make)
  current = make
  if enabled() then
    waiting = links(make())
  elseif shown then
    waiting = false
  end
end

local function menus()
  return { details = room and "In a room" or "In the menus", state = room and not room.locked and room.name or nil,
    start = opened, buttons = {} }
end
current = menus

-- the chart's name and level, none of a private chapter's and only a number of what a mod writes (phigrospp.levels).
-- the game's songs have their cover and page on phigros.tools
local function about(chart)
  if phigrospp.charts.private(chart.id) then
    return { details = "A private chart", state = chart.difficulty, buttons = {} }
  end
  local told = chart.level == "?" or tonumber(chart.level)
  local status = { details = chart.name, buttons = {},
    state = told and ("%s Lv.%s"):format(chart.difficulty, chart.level) or chart.difficulty }
  if not phigrospp.charts.custom(chart.id) then
    local id = chart.id:gsub("%.0$", "")
    status.image, status.imageText = ("%s/covers/%s.thumb.avif"):format(phigrospp.site, id), chart.name
    status.buttons[1] = { label = "See the chart", url = ("%s/charts/%s"):format(phigrospp.site, id) }
  end
  return status
end

local function play()
  local status = about(playing())
  if replaying() then
    status.state = status.state .. " · Replay"
  elseif attempts > 0 then
    status.state = ("%s · Attempt %d"):format(status.state, attempts)
  end
  local t, length, running = phigrospp.time()
  if running then
    status.start = os.time() - math.floor(t)
    status.ends = status.start + math.ceil(length)
  else
    status.state = status.state .. " · Paused"
  end
  return status
end

local function playStatus() show(play) end

-- a song starting again (retried, or instantly restarted) without going back to the song list
local function attempt()
  if replaying() then return playStatus() end
  local chart = playing()
  local key = chart.id .. "\t" .. chart.difficulty
  attempts, tried = key == tried and attempts + 1 or 1, key
  playStatus()
end

on("load", function()
  if playing() then show(play) end -- a reload during a song
end)
on("song", attempt)
on("restart", attempt)
on("pause", playStatus)
on("resume", playStatus)
on("jump", playStatus)

on("finish", function(result)
  local chart = playing()
  show(function()
    local status = about(chart)
    status.state = ("%s · %07d · %.2f%%"):format(status.state, result.score, result.accuracy)
    return status
  end)
end)

on("scene", function(name)
  if name ~= "Level" and name ~= "LevelOver" then
    tried = nil
    show(menus)
  end
end)

-- a room changes with every score of its players: the status follows only what it shows of it
on("room", function(now)
  room = now
  local was = seen
  seen = room and table.concat({ room.id, room.name, tostring(room.locked), seated() }, "\t")
  if seen ~= was then show(current) end
end)

on("setting", function(label)
  if label == "Discord status" or label == "Unlisted profile" then show(current) end
end)

on("update", function()
  if waiting == nil or now() - sent < GAP then return end
  phigrospp.presence(waiting or nil)
  waiting, sent, shown = nil, now(), waiting ~= false
end)
