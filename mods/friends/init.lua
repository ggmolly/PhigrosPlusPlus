-- friends: players of phigros.tools who see each other online and what they play, watch each other's plays live,
-- invite each other into their room and challenge each other to beat a replay. the game keeps one socket to
-- phigros.tools while it runs (its server/friends.ts says what goes through it). their screen (screen.lua) goes with the rooms': the chapter screen's tab opens both, and
-- so does the avatar at the top right of the song list

local UE = CS.UnityEngine
local ui = phigrospp.ui
local DOMAIN = "phigros.tools friends v1\0" -- the profile's key signs requests, replays and rooms too
local MENUS = { ChapterSelector = true, SongSelector = true } -- where the screen shows
-- why the server refused a friend
local ERRORS = {
  unknown = { "No player has this name and number", "Ask your friend for both: they show on the Profile page of "
    .. "their settings and at the top of their friends, like Name#0042." },
  self = { "You can't add yourself", "Type a friend's name and number instead." },
  full = { "Your friends list is full", "It takes 200 friends and requests, remove some first." },
  slow = { "Not so fast", "You asked for a lot in a short time, try again in a minute." },
  unsent = { "This replay isn't on phigros.tools", "A challenge is a replay phigros.tools verified: try again in a "
    .. "moment." },
  unverified = { "This replay wasn't verified", "phigros.tools judged its touches to another result than the one "
    .. "recorded, so it can't be a challenge." },
}
-- seconds before the same news of the same player is told again: a request once, however often it's made again
local QUIET = { request = math.huge, friend = 0, presence = 60, invite = 30, beaten = 0, challenge = 0, settled = 0,
  match = 30 }

local INVISIBLE, SPECTATING = "Appear invisible to my friends", "Allow my friends to spectate me"
local FRIENDS = { category = "Friends" }
local invisible, spectating = setting(INVISIBLE, false, FRIENDS), setting(SPECTATING, true, FRIENDS)
local notify = setting("Tell me when a friend comes online or leaves", true, FRIENDS)
-- whose replays passing the player's best on a chart they hear of, as the server knows them
local RIVALS = { Everyone = "everyone", ["Friends only"] = "friends", None = "none" }
local RIVALRY = "Tell me when someone beats my best"
local rivals = setting(RIVALRY, "Everyone", { "Everyone", "Friends only", "None", category = "Friends" })

-- friends: the player's friends and requests as the server last sent them, nil until it did. each is { player =,
-- state = "friend", "incoming" or "outgoing", online =, playing = { id =, level =, play = }, watch = whether their play
-- can be watched, room = { id =, name = } of the room without a password they sit in }. challenges: those received and
-- still open, as the friends' screen last asked for them
local F = { invisible = invisible, spectating = spectating }
local screen
local socket, refused
-- the play of this game: { told = the server heard of it before the connection dropped, frames = those streamed }
local play
-- the friend's play watched: { id =, play =, parts = those heard, told = as play's, started = once it shows }
local watching
local inRoom -- its id: a room streams its plays itself, and its matches come before a friend's play
local told = {} -- when each news of each player was last told
local accepted -- the challenge the player started: { id =, level =, mods =, seed = }
-- the challenges and matches heard outside of a menu ({ who tells it, what }), told in the next one, where their toast
-- can be tapped
local untold = {}

local function send(message) socket.send(message) end

local function status()
  send({ t = "status", visible = not invisible(), spectating = spectating(), rivals = RIVALS[rivals()],
    challenges = true })
end

local function friend(id)
  for _, f in ipairs(F.friends or {}) do
    if f.player.id == id then return f end
  end
end

-- what a player did (news: a key of QUIET), after their avatar, name and number. what happens during a song is old
-- news once it ends (but a challenge settled), and nobody fills the screen by doing the same thing over and over
local function tell(player, news, did, seconds, tap)
  local key = player.id .. news
  if playing() and news ~= "settled" or now() - (told[key] or -math.huge) < QUIET[news] then return end
  told[key] = now()
  toast(("%s#%04d %s"):format(player.name, player.number, did), { avatar = player.avatar, seconds = seconds,
    tap = tap and function()
      if MENUS[scene()] then tap() end
    end })
end

-- what the game plays now, nothing outside of a song: a fan chart goes with its file's hash and its title, for
-- the friends who don't have it. friends may watch a play told from its start, while one of them is online to
local function tellPlay()
  local chart = playing()
  if chart and phigrospp.charts.private(chart.id) then return end -- the editor's songs never leave the device
  local watched = not invisible() and spectating() and not inRoom and #F.online() > 0
  local source = chart and phigrospp.charts.source(chart.id, chart.difficulty)
  play = chart and { told = socket.ready(), frames = watched and 0 or nil }
  send({ t = "playing", song = chart and chart.id or "", level = chart and chart.difficulty or "",
    file = source and source.hash, title = source and chart.name })
end

local function stream()
  if not (play and play.frames) then return end
  local data
  data, play.frames = phigrospp.replay.chunk(play.frames)
  if data then send({ t = "frames", data = phigrospp.base64(data) }) end
end

-- what keeps a play of the chart from being watched, told in a dialog: true when there's something. a fan chart
-- (file: its hash) this device lacks is offered from its site first
local function blocked(id, level, file)
  if inRoom then
    ui.confirm({ title = "You're in a room", message = "Leave it to watch a play.", yes = "OK", no = false })
    return true
  end
  if phigrospp.charts.get(id, level, file) then return end
  if not file then
    ui.confirm({ title = "You don't have this chart", yes = "OK", no = false,
      message = "A play is watched in your own game, which needs the chart unlocked." })
  end
  return true
end

-- watches a friend's play from where it is, until it ends or the player leaves it (nil)
local function watch(f)
  watching = f and { id = f.player.id, play = f.playing.play, parts = 0, told = socket.ready() }
  send({ t = "follow", player = f and f.player.id or "", from = 0 })
  phigrospp.replay.follow(f and ("%s#%04d"):format(f.player.name, f.player.number), f and f.player.id)
end

local heard = {} -- what the server says, by its t

-- the player's points moved: mods/points.lua tells it
function heard.points(m) phigrospp.emit("points", m.points, m.rank, true) end

-- what was said while the connection was down went just before
function heard.welcome(m)
  refused = nil
  F.me = m.player
  phigrospp.emit("me", m.player)
  status()
  if m.points then phigrospp.emit("points", m.points, m.rank, false) end -- servers before points send none
  -- a play the server forgot since it was told lost its first frames: it's told again without any
  if play and play.told and not m.playing then
    tellPlay()
    play.frames = nil
  elseif m.playing and not play then
    send({ t = "playing", song = "", level = "" })
  end
  -- the play watched goes on from the part missed
  if watching and watching.told then send({ t = "follow", player = watching.id, from = watching.parts }) end
  if play then play.told = true end
  if watching then watching.told = true end
end

-- those online first, the ones playing or in a room before them, then the requests to answer
local function rank(f)
  return f.state == "incoming" and 1 or f.state == "outgoing" and 5 or (f.playing or f.room) and 2 or f.online and 3 or 4
end

-- what changed since the last list: a request, an answer to one, a friend coming or going
local function changes(was)
  local before = {}
  for _, f in ipairs(was) do before[f.player.id] = f end
  for _, f in ipairs(F.friends) do
    local old = before[f.player.id]
    if f.state == "incoming" and not old then
      tell(f.player, "request", "wants to be your friend", 8, screen.open)
    elseif f.state == "friend" and old and old.state == "outgoing" then
      tell(f.player, "friend", "is now your friend")
    elseif old and old.state == "friend" and f.state == "friend" and f.online ~= old.online and notify() then
      tell(f.player, "presence", f.online and "is online" or "went offline")
    end
  end
end

function heard.friends(m)
  local was = F.friends
  F.friends = m.friends
  for i, f in ipairs(F.friends) do f.order = i end
  table.sort(F.friends, function(a, b)
    if rank(a) ~= rank(b) then return rank(a) < rank(b) end
    return a.order < b.order
  end)
  if was then
    changes(was)
  else
    -- the first list of a launch: the requests that came while the game was closed are told together
    local asking = 0
    for _, f in ipairs(F.friends) do asking = asking + (f.state == "incoming" and 1 or 0) end
    if asking > 0 then
      toast(("%d pending friend request%s"):format(asking, asking == 1 and "" or "s"), { icon = "users", seconds = 8,
        tap = function()
          if MENUS[scene()] then screen.open() end
        end })
    end
  end
  -- the play watched ended once its player plays something else or nothing, their last frames came before. one that
  -- ended before any came never shows
  local f = watching and friend(watching.id)
  if watching and not (f and f.playing and f.playing.play == watching.play) then
    if watching.parts == 0 then watch(nil) else phigrospp.replay.feed() end
  end
  screen.refresh()
end

function heard.frames(m)
  if not watching or m.player ~= watching.id then return end
  watching.parts = watching.parts + 1
  phigrospp.replay.feed(phigrospp.unbase64(m.data))
end

-- a friend asks the player into their room: the toast joins it, as its link does
function heard.invite(m)
  tell(m.player, "invite", "invites you to " .. m.name, 10, function()
    phigrospp.emit("link", "phigrospp://room/" .. m.room)
  end)
end

-- a match of the player's tournament opened: the toast joins its room. it's told again every minute until the player
-- is in it, with the ms they have left
function heard.match(m)
  m.ends = m.ends or m.left and os.time() + m.left // 1000
  if not MENUS[scene()] then
    local at = #untold + 1
    for i, each in ipairs(untold) do
      if each[2].room == m.room then at = i end
    end
    untold[at] = { heard.match, m }
    return
  end
  local left = m.ends and m.ends - os.time()
  if inRoom == m.room or left and left <= 0 then return end
  local did = "is your opponent, tap to join" .. (left and (" within %d min"):format(math.ceil(left / 60)) or "")
  tell(m.against, "match", did, 10, function()
    phigrospp.emit("link", "phigrospp://room/" .. m.room)
  end)
end

-- the game's song of a chart the server names: the site's ids drop the game's .0, a fan chart (it has a file)
-- keeps its own and comes with its title
local function named(m)
  local chart = not m.file and (song(m.song) or song(m.song .. ".0"))
  return chart and chart.id or m.song, chart and chart.name or m.title or m.song
end

-- watches the replay of a player the server names with its chart
local function watchReplay(m)
  if blocked(named(m), m.level, m.file) then return end
  screen.close()
  phigrospp.replay.download(m.replay, function(path, why)
    if not path then return toast(why) end
    phigrospp.replay.watch(path, ("%s#%04d"):format(m.player.name, m.player.number))
  end)
end

-- a player passed the player's best on a chart: the toast watches their replay
function heard.beaten(m)
  local _, name = named(m)
  tell(m.player, "beaten", ("beat your %07d on %s %s"):format(m.was, name, m.level), 10,
    function() watchReplay(m) end)
end

-- the result a challenge asks to beat, and its chart: "0987654 on the IN of Song", whose end a row may cut
local function asks(m)
  local _, name = named(m)
  return ("%07d on the %s of %s"):format(phigrospp.modifiers.total(m.score, m.mods), m.level, name)
end

-- plays the chart of a challenge with its modifiers and seed
local function accept(m)
  if inRoom then
    return toast("Leave your room to play this challenge, it waits at the top of your friends' screen")
  end
  local id = named(m)
  if not phigrospp.charts.get(id, m.level, m.file) then
    return not m.file and toast("You don't have this chart unlocked, so the challenge can't be played")
  end
  screen.close()
  accepted = { id = id, level = m.level, mods = m.mods, seed = m.seed }
  phigrospp.play(id, m.level, m.mods, m.seed)
end

-- asks phigros.tools for the challenges received, which the friends' screen shows once they come
local function receive()
  phigrospp.signed("POST", "/api/challenges", "", function(code, body)
    if code ~= 200 then return end
    F.challenges = {}
    for _, m in ipairs(phigrospp.json.decode(body)) do
      if not m.sent then F.challenges[#F.challenges + 1] = m end
    end
    screen.refresh()
  end)
end

-- 1234567 as 1,234,567
local function thousands(n) return (tostring(n):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")) end

-- a friend challenges the player to beat their replay: the toast plays it, as its row of the friends' screen does
function heard.challenge(m)
  if not MENUS[scene()] then
    untold[#untold + 1] = { heard.challenge, m }
    return
  end
  if screen.showing() then receive() end
  tell(m.player, "challenge", "challenges you: " .. asks(m), 10, function() accept(m) end)
end

-- a challenge was settled by the verified play of the one challenged
function heard.settled(m)
  if screen.showing() then receive() end
  local _, name = named(m)
  local on = ("%s %s"):format(name, m.level)
  local margin = m.result - m.score
  local by = thousands(math.abs(margin))
  local did
  if m.sent then
    did = margin > 0 and ("beat your challenge on %s by %s"):format(on, by)
      or margin < 0 and ("fell %s short of your challenge on %s"):format(by, on)
      or ("tied your challenge on %s"):format(on)
  else
    did = ("challenged you on %s: %s"):format(on, margin > 0 and "you beat it by " .. by
      or margin < 0 and ("you fell %s short"):format(by) or "you tied")
  end
  tell(m.player, "settled", did, 8)
end

-- a friend refused is told why. anything else ends the connection for good: the player joined from another device,
-- or the server doesn't know this one. opening the screen makes it again
function heard.error(m)
  local why = ERRORS[m.code]
  if why then
    return ui.confirm({ title = why[1], message = why[2], yes = "OK", no = false })
  end
  refused = m.code
  socket.close()
end

-- the socket follows the profile, the friends heard go with it
socket = phigrospp.channel("/api/friends", DOMAIN, heard, function(moved)
  if moved then F.friends, F.challenges, F.me = nil, nil, nil else screen.refresh() end
end, true)

-- the player's own plays: a replay watched isn't one, nor a friend's play
on("song", function()
  if watching then watching.started = true end
  if accepted then accepted.started = true end
  if not phigrospp.replay.state() then tellPlay() end
end)

on("restart", function()
  if play then tellPlay() end
end)

on("leave", function()
  if play then tellPlay() end
end)

every(0.5, stream)
on("finish", stream)

-- back in a menu, the play watched is over, and so is the challenge played
on("scene", function(name)
  if watching and watching.started and MENUS[name] then watch(nil) end
  if accepted and accepted.started and MENUS[name] then accepted = nil end
  if not MENUS[name] then return end
  local queued = untold
  untold = {}
  for _, each in ipairs(queued) do each[1](each[2]) end
end)

-- a challenge's play goes to phigros.tools even when it's no best: its verdict settles the challenge
on("replays", function(path)
  local chart, mods, seed = playing(), phigrospp.modifiers.play()
  local c = accepted
  if c and chart and chart.id == c.id and chart.difficulty == c.level and mods == c.mods and seed == c.seed then
    phigrospp.emit("best", path)
  end
end)

-- why phigros.tools didn't take a replay
local function refusal(code)
  if code == 0 or code >= 500 then return "phigros.tools can't be reached, try again in a moment" end
  if code == 403 then return "phigros.tools doesn't take your replays for now, so it can't be a challenge" end
  return "phigros.tools refused this replay, so it can't be a challenge"
end

-- sends a replay of the player's (its path and header) to phigros.tools, after its chart when that's what it lacks
-- (424, a `boards` chapter's), then runs done. one it has already changes nothing
local function upload(path, h, done)
  phigrospp.signed("POST", "/api/replays", phigrospp.replayfile.sign(phigrospp.read(path)), function(code)
    if code == 200 then return done() end
    local source = code == 424 and phigrospp.charts.source(h.id, h.difficulty)
    if not (source and source.hash == h.hash) then return toast(refusal(code)) end
    phigrospp.charts.publish(h.id, h.difficulty, function(sent)
      if sent == 200 then upload(path, h, done) else toast(refusal(sent)) end
    end)
  end)
end

-- a friend picked on the friends' screen is challenged to beat a replay of the player's: its header, with its path or
-- its sha when phigros.tools has it already
local function challenge(h, entry)
  -- a fan chart's replay is on phigros.tools when it ranks without modifiers
  local file = h.hash ~= "" and h.hash or nil
  if file and phigrospp.modifiers.ranked(h.mods) ~= 0 then
    return toast("A fan chart's challenge is a play without modifiers")
  end
  if not file and phigrospp.charts.custom(h.id) then
    return toast("Only the game's own charts and fan charts can be challenges")
  end
  if not phigrospp.tag() then return toast("Challenges need a phigros.tools profile, turn on Sync in the settings") end
  screen.open({ title = "Challenge a friend", done = function(f)
    local function ask()
      send({ t = "challenge", player = f.player.id, song = h.id, level = h.difficulty, mods = h.mods, score = h.score,
        file = file })
      toast(("%s#%04d is challenged to beat your %07d"):format(f.player.name, f.player.number,
        phigrospp.modifiers.total(h.score, h.mods)), { avatar = f.player.avatar })
    end
    if entry.sha then ask() else upload(entry.path, h, ask) end
  end })
end

phigrospp.replay.action("trophy", challenge)

-- the result screen of a play whose replay goes to phigros.tools offers it as a challenge
local offered -- that replay's path, until the result screen shows
local shown -- the last one offered: a challenge's play is told best twice
local function offer()
  if not offered or offered == shown or scene() ~= "LevelOver" then return end
  local path = offered
  shown = path
  ui.resultButton("Challenge a friend", function()
    challenge(phigrospp.replayfile.header(phigrospp.read(path)), { path = path })
  end)
end

-- a custom chart's best isn't one to challenge a friend on, unless it's a fan chart's. it comes on the result screen,
-- once playing() is nil, so the chart is the replay's
on("best", function(path)
  local h = phigrospp.replayfile.header(phigrospp.read(path))
  if phigrospp.charts.custom(h.id) and h.site == "" then return end
  offered = path
  offer()
end)

on("scene", function(name)
  if name == "LevelOver" then offer() elseif name ~= "Level" then offered = nil end
end)

on("room", function(room) inRoom = room and room.id end)
on("setting", function(label)
  if label == INVISIBLE or label == SPECTATING or label == RIVALRY then status() end
end)

-- what the screen and the rooms do with friends ---------------------------------------------------------------------

function F.connected() return socket.ready() end
function F.refused() return refused end

-- the friends who are online
function F.online()
  local list = {}
  for _, f in ipairs(F.friends or {}) do
    if f.online then list[#list + 1] = f end
  end
  return list
end

-- what a player (their id) is to this one: "friend", "incoming" or "outgoing" for a request, nothing otherwise
function F.state(id) return (friend(id) or {}).state end

-- asks a player to be a friend, by id or name#0042, or accepts their request
function F.add(player) send({ t = "add", player = player }) end

-- ends a friendship, turns a request down or takes one back
function F.remove(id) send({ t = "remove", player = id }) end

-- asks a friend into the room the player is in
function F.invite(id) send({ t = "invite", player = id }) end

-- watches the play of a friend (an entry of F.friends), once nothing is in the way
function F.watch(f)
  if blocked(f.playing.id, f.playing.level, f.playing.file) then return end
  screen.close()
  watch(f)
end

-- joins the room a friend sits in, as its link does
function F.join(f)
  screen.close()
  phigrospp.emit("link", "phigrospp://room/" .. f.room.id)
end

-- a challenge of F.challenges: what it asks to beat, playing it and watching its replay. F.receive asks for them again
F.asks, F.accept, F.watchReplay, F.receive = asks, accept, watchReplay, receive

-- turns one of the player's two switches (F.invisible, F.spectating) the other way
function F.flip(switch)
  switch(not switch())
  status()
  screen.refresh()
end

-- a connection that ended for good is made again
function F.wake() socket.open() end

screen = require("screen")(F)
F.open, F.close, F.showing = screen.open, screen.close, screen.showing -- F.rooms and F.tournaments open the rooms', theirs to set

-- the avatar of the song list opens the screen. without a profile the game slides the player's name out as it does
on("scene", function(name)
  screen.close()
  if name ~= "SongSelector" then return end
  local bar = UE.Object.FindObjectOfType(CS.PlayerBarControl)
  phigrospp.click(bar:GetComponent(UE.UI.Button), function()
    if not phigrospp.tag() then return end
    bar._playerIdAppear = true -- which the game turns off right after: the name stays in
    screen.open()
  end, false)
end)

return F
