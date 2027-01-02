-- the player's discord status, shown by the discord app of the device on their profile (phigrospp.presence): the
-- song played with the time left, the result once it's over, the play watched, the 1v1 or the
-- tournament's match, the chart editor, or the menus, with the room they're in and links to phigros.tools
if not phigrospp.presenceAvailable then return end

local enabled = setting("Discord status", true, { category = "Friends", hint = "Shows what you play on your Discord profile" })
local account = phigrospp.discordAccount
if account then
  button(function() return account() and "Unlink Discord" or "Link Discord" end, function() account(not account()) end,
    { category = "Friends", shown = enabled })
end

-- discord says it takes 5 updates every 20 seconds, but drops those after the 2nd without a word
-- (github.com/discord/discord-api-docs/issues/8838): the latest status waits until one can be taken
local WINDOW = 21
local CALM = 5 -- seconds the menus and a pause wait for, so that the song after them doesn't have to
local LONGEST = 128 -- bytes of a line, discord refuses more
local ROOM_PLAYERS, DUEL_PLAYERS = 8, 2 -- web/src/rooms.ts
local EDITOR = "Editor" -- the chapter of the chart editor's projects (mods/editor/projects.lua)

local charts, json = phigrospp.charts, phigrospp.json
local round = require("multiplayer/duel").round

-- waiting: the status to send, false to clear it, as the text `key` and not before `at`. sent: the text of the one
-- discord has, shown: whether it may have one, the sdk isn't loaded until then
local waiting, key, at, sent, shown = nil, nil, 0, nil, enabled()
local older, newer = -math.huge, -math.huge -- when the last two were sent
local opened = os.time()
local room -- the room the player is in
local attempts, tried = 0, nil -- the player's plays of a chart in a row, and which (its id and level)
local entered, clock -- when the song was opened, and { start, ends } while it plays
local current, calm -- makes the status of now again, when the room or a setting changes (menus until a song)
local public = {} -- by player id, whether their profile is: only then are they named

local function clip(line)
  if not line or #line <= LONGEST then return line end
  return line:sub(1, utf8.offset(line, 0, LONGEST - 2) - 1) .. "…"
end

-- the room's players as a party, and its page and a Join opening it (web/server/routes/_discord) for a room without
-- a password (a locked one says nothing of itself), a tournament's bracket before it. then the player's profile, or
-- where to get phigros++
local function links(status)
  if room then
    local size = 0
    for _, p in ipairs(room.players) do
      if not p.watching then size = size + 1 end
    end
    status.party = { id = room.id, size = size, max = room.duel and DUEL_PLAYERS or ROOM_PLAYERS }
    if not room.locked then
      status.party.join = room.id
      table.insert(status.buttons, 1, { label = "Watch the room", url = phigrospp.site .. "/rooms/" .. room.id })
    end
    local bracket = room.duel and room.duel.bracket
    if bracket then
      table.insert(status.buttons, 1,
        { label = "Watch the bracket", url = phigrospp.site .. "/tournaments/" .. bracket.tournament })
    end
  end
  local profile = phigrospp.profileLink()
  table.insert(status.buttons, profile and { label = "Profile on phigros.tools", url = profile }
    or { label = "Get Phigros++", url = phigrospp.site .. "/phigrospp" })
  status.details, status.state = clip(status.details), clip(status.state)
  return status
end

-- patient: this one can wait CALM for a better one
local function show(make, patient)
  current, calm = make, patient
  if not enabled() then
    waiting = nil
    if shown then waiting = false end
    return
  end
  local status = links(make())
  local text = json.encode(status)
  if text == sent then
    waiting = nil
    return
  end
  local due = now() + (patient and sent and CALM or 0)
  at = waiting and math.min(at, due) or due
  waiting, key = status, text
end

-- a player's name once phigros.tools said their profile is public, nil until then and in a room with a password
local function named(id, name)
  if room and room.locked then return end
  if public[id] == nil then
    public[id] = false
    phigrospp.request("GET", "/api/players/" .. id, nil, function(status, body)
      public[id] = status == 200 and body:find('"unlisted":false', 1, true) ~= nil
      if public[id] then show(current, calm) end
    end)
  end
  return public[id] and name or nil
end

-- the player's seat in the room, and the other player's of a 1v1
local function seats()
  local mine, other
  for _, p in ipairs(room.players) do
    if ("%s#%04d"):format(p.player.name, p.player.number) == phigrospp.tag() then mine = p
    elseif not p.watching then other = p end
  end
  return mine, other
end

-- what the 1v1 is and who it's against: "Semifinals against Lumi"
local function versus(other)
  local bracket = room.duel.bracket
  local title = bracket and round(bracket.size, bracket.third) or "1v1"
  local name = other and named(other.player.id, other.player.name)
  return name and title .. " against " .. name or title
end

-- where the 1v1 is at
local function stage(mine)
  local duel = room.duel
  if duel.phase == "waiting" then
    if not duel.winner then return "About to start" end
    return duel.winner == "draw" and "Draw" or duel.winner == mine.player.id and "Won" or "Lost"
  end
  if duel.phase == "choosing" then return "Picking and banning" end
  return duel.rounds[duel.round + 1].tiebreak and "Tiebreak" or ("Song %d of %d"):format(duel.round + 1, duel.songs)
end

local function menus()
  local status = { details = "In the menus", start = opened, buttons = {} }
  if not room then return status end
  local mine, other = seats()
  local bracket = room.duel and room.duel.bracket
  if mine and mine.watching then
    status.details = bracket and bracket.name or room.duel and "Watching a 1v1" or "Watching a room"
    status.state = bracket and "Watching the match" or not room.locked and room.name or nil
  elseif mine and room.duel then
    status.details = bracket and bracket.name or versus(other)
    status.state = bracket and versus(other) .. " · " .. stage(mine) or stage(mine)
  else
    status.details, status.state = "In a room", not room.locked and room.name or nil
  end
  return status
end
current = menus

-- the chart's name and level, none of a private chapter's and only a number of what a mod writes (phigrospp.levels).
-- the game's songs have their cover and page on phigros.tools, the others their charter
local function about(chart)
  if charts.private(chart.id) then return { details = "A private chart", state = chart.difficulty, buttons = {} } end
  local told = chart.level == "?" or tonumber(chart.level)
  local status = { details = chart.name, buttons = {},
    state = told and ("%s Lv.%s"):format(chart.difficulty, chart.level) or chart.difficulty }
  if charts.custom(chart.id) then
    if chart.charter ~= "" then status.state = ("%s · by %s"):format(status.state, chart.charter) end
  else
    local id = chart.id:gsub("%.0$", "")
    status.image, status.imageText = ("%s/covers/%s.thumb.avif"):format(phigrospp.site, id), chart.name
    status.buttons[1] = { label = "See the chart", url = ("%s/charts/%s"):format(phigrospp.site, id) }
  end
  return status
end

-- another player's play followed live, a replay, or the player's own
local function play()
  local chart = playing()
  if charts.chapter(chart.id) == EDITOR then
    return { details = "Making a chart", state = "In the chart editor", start = entered, buttons = {} }
  end
  local status = about(chart)
  local stream = replaying() and phigrospp.replay.state().stream
  if stream then
    status.state = status.details .. " · " .. status.state
    status.details = "Watching " .. (named(stream.id, stream.player:match("^(.*)#")) or "a play")
  elseif replaying() then
    status.state = status.state .. " · Replay"
  elseif room and room.duel then
    local _, other = seats()
    status.state = status.state .. " · " .. versus(other)
  elseif attempts > 0 then
    status.state = ("%s · Attempt %d"):format(status.state, attempts)
  end
  if clock then
    status.start, status.ends = clock.start, clock.ends
  else
    status.state = status.state .. " · Paused"
  end
  return status
end

local function playStatus()
  local t, length, running = phigrospp.time()
  local start = os.time() - math.floor(t)
  clock = running and { start = start, ends = start + math.ceil(length) } or nil
  show(play, not running)
end

-- a song starting again (retried, or instantly restarted) without going back to the song list
local function attempt()
  entered = os.time()
  if replaying() then return playStatus() end
  local chart = playing()
  local this = chart.id .. "\t" .. chart.difficulty
  attempts, tried = this == tried and attempts + 1 or 1, this
  playStatus()
end

on("load", function()
  if playing() then attempt() end -- a reload during a song
end)
on("song", attempt)
on("restart", attempt)
on("pause", playStatus)
on("resume", playStatus)
on("jump", playStatus)

on("finish", function(result)
  local status = play()
  if not replaying() then
    status = about(playing())
    status.state = status.state .. (result.ap and " · All Perfect"
      or ("%s · %07d · %.2f%%"):format(result.fc and " · Full Combo" or "", result.score, result.accuracy))
  end
  local details, state, image, text, button =
    status.details, status.state, status.image, status.imageText, status.buttons[1]
  show(function()
    return { details = details, state = state, image = image, imageText = text, buttons = { button } }
  end)
end)

on("scene", function(name)
  if name ~= "Level" and name ~= "LevelOver" then
    tried = nil
    show(menus, true)
  end
end)

-- a song left isn't there any more for what changes before its scene does
on("leave", function()
  if current == play then current, calm = menus, true end
end)

on("room", function(seen)
  room = seen
  show(current, calm)
end)

on("setting", function(label)
  if label == "Discord status" or label == "Unlisted profile" then show(current, calm) end
end)

on("update", function()
  if waiting == nil or waiting and (now() < at or now() - older < WINDOW) then return end
  phigrospp.presence(waiting or nil)
  if waiting then older, newer = newer, now() end -- clearing it always goes through
  sent, shown, waiting = waiting and key or nil, waiting ~= false, nil
end)
