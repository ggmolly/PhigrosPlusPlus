-- rooms: players in a room play the charts they queue at the same time, each at the level and with the modifiers they
-- pick, and see each other's scores. a fan chart is queued by its file, which every player has to have. a tab on the
-- chapter screen lists the open rooms of phigros.tools, which carries them over a socket (its server/rooms.ts says
-- what goes through it) and keeps the matches of the rooms without a password. a play in a room counts like any other.
-- each play is streamed as it's played: a spectator of the room, or a browser watching it, follows one live. a room's
-- host may pick another mode for it, the 1v1 of duel.lua, which the brackets of tournaments.lua are made of

local UE = CS.UnityEngine
local ui, M = phigrospp.ui, phigrospp.modifiers
local friends = require("friends")
local DOMAIN = "phigros.tools rooms v1\0" -- the profile's key signs requests and replays too
local MENUS = { ChapterSelector = true, SongSelector = true } -- where the room shows
local LEVELS = { EZ = true, HD = true, IN = true, AT = true }
local charts = phigrospp.charts
local RETRY, TRIES = 3, 40 -- seconds before a dropped connection is made again, and how many times
local LOST = 20 -- seconds a match may take to reach its song
local COUNT = 3 -- seconds a 1v1 counts down before a song
local POOL = 5 -- seconds before a 1v1's room is told the charts unlocked again
local AWAY = 30 -- seconds a 1v1's player may leave the app for during a song
local KEPT = 100 -- the chat lines kept, the oldest go first
local NO_PROFILE = { "Rooms need a phigros.tools profile",
  "Turn on Sync to phigros.tools in the settings' Profile page, then come back." }
local UNREACHABLE = { "Couldn't reach phigros.tools", "Check your connection and try again." }
-- why the server refused, a wrong password aside
local ERRORS = {
  ["no-profile"] = NO_PROFILE,
  auth = { "phigros.tools doesn't know this device", "Sign in to your profile again in the settings' Profile page." },
  banned = { "You are banned from phigros.tools", "Rooms are closed to your profile until the ban ends." },
  gone = { "This room is closed", "Its last player left it." },
  full = { "This room is full", "It has all the players and spectators it takes." },
  kicked = { "The host removed you from this room", "You can't join it again." },
  rooms = { "No room is free", "Too many rooms are open on phigros.tools, try again later." },
  queue = { "The queue is full", "A room queues 20 charts, 3 of them from each player." },
  elsewhere = { "You joined from another device", "This one left the room." },
  held = { "This match was put off", "Its tournament's page says when it opens again." },
}

local scores = setting("Show the room's scores while playing", true, { category = "During a song" })

-- me: the player phigros.tools knows this device as, room: the room as the server last sent it, chat: what was said
-- since joining ({ name =, text = }), picking: its host is away from its screen to pick a chart, waiting: the player
-- followed while none of their play came yet, heard: when the server last sent the room
local mp = { chat = {} }
local screen, tournaments
local board, duel = require("board"), require("duel")
local asked, password -- the password last typed, and the one the room was entered with
local socket, tries = nil, 0
local entering -- the id of the room being joined (it may ask a password), true while one is made
local tried -- whether the last join came with a password
local checked -- the chart, and the level picked, this game last said it has or not
local held -- what makes or joins a room, until the server says whether this player still has a place in one
-- the match being played: { at =, started =, done =, sent = notes judged as last sent, count = the seconds before a
-- 1v1's song starts, listed = the song list came since, paused =, seen = when it was last looked at, away = the
-- seconds spent away }
local match
-- its play until the server has the result, sent again from what it lacks after a dropped connection: { seed = the
-- match's, parts = the stream's, told = how many of them were sent, frames = those in them, result = }
local upload
local pooled = 0 -- when the charts unlocked were last told
-- the player of the match this spectator watches: { id =, parts = those heard, started = once their play shows }
local spectating
local function say(why) ui.confirm({ title = why[1], message = why[2], yes = "OK", no = false }) end

-- a dialog can outlive the room: what's sent once it closed and the connection hung up goes nowhere
local function send(message)
  if socket then socket.send(message) end
end

local function hang()
  if socket then socket.close() end
  socket, tries = nil, 0
end

local heard = {} -- what the server says, by its t

-- out of the room for good, or of the try to join one
local function out()
  mp.lost, entering, held = false, nil, nil
  heard.room({})
end

local function leave()
  if mp.lost then return out() end -- the server gives the seat away by itself
  send({ t = "leave" })
end

local function quit()
  send({ t = "quit" })
  match, upload = nil, nil
end

-- sends what the server lacks of the play, which waits here while the connection is down
local function deliver()
  if not upload or not socket.ready() then return end
  for i = upload.told + 1, #upload.parts do send({ t = "frames", data = upload.parts[i] }) end
  upload.told = #upload.parts
  if upload.result then send(upload.result) end
end

local function connect()
  if socket then return end
  local s
  -- the server keeps a player's place for a while: the connection is made again, a few times, unless it hung up
  s = phigrospp.channel("/api/room", DOMAIN, heard, function()
    -- a join sent before the drop may be lost, one asked since still waits to be sent
    if tries == 0 then entering = nil end
    tries = tries + 1
    if mp.room and tries <= TRIES then
      mp.lost = true -- the connection dropped and the room waits for it
      screen.refresh()
      return after(RETRY, function()
        if socket == s then s.open() end
      end)
    end
    socket = nil
    say(UNREACHABLE)
    out()
  end)
  socket = s
end

-- makes or joins a room, which takes a profile
local function enter(message)
  if not phigrospp.tag() then return say(NO_PROFILE) end
  entering, asked, tried = message.room or true, message.password, message.password ~= ""
  if socket and not held then return send(message) end
  held = message
  connect()
end

local function join(id, typed) enter({ t = "join", room = id, password = typed }) end

-- what was said while the connection was down went just before
function heard.welcome(m)
  mp.me, tries, pooled = m.player, 0, 0
  if upload and m.play and m.play.seed == upload.seed then
    upload.told = m.play.parts
    deliver()
  else
    upload = nil
  end
  -- back from a dropped connection, the play followed goes on from the part missed
  if spectating then send({ t = "follow", player = spectating.id, from = spectating.parts }) end
end

-- the room as it is now, none once out of it
local function seat(room, id)
  for _, p in ipairs(room.players) do
    if p.player.id == id then return p end
  end
end

-- whether a player is in a match of a 1v1, which they lose by leaving the room
local function fighting(id)
  local room = mp.room
  return room and room.duel and room.duel.phase ~= "waiting" and not seat(room, id).watching
end

-- makes or joins a room from the one the player is in, if any
local function move(message)
  if not fighting(mp.me and mp.me.id) or mp.room.id == message.room then return enter(message) end
  ui.confirm({ title = ("Leave %s?"):format(mp.room.name), message = "You lose the match if you leave now.",
    yes = "Leave", done = function(ok)
      if ok then enter(message) end
    end })
end

-- a tap on a room or its link, once until the server answers
local function visit(id)
  if not entering then move({ t = "join", room = id, password = "" }) end
end

-- a spectator watches a player's play from where it is, until it ends or they leave it (nil)
local function follow(p)
  spectating = p and { id = p.player.id, parts = 0 }
  mp.waiting = p and p.player
  send({ t = "follow", player = p and p.player.id or "", from = 0 })
  phigrospp.replay.follow(p and ("%s#%04d"):format(p.player.name, p.player.number), p and p.player.id)
  screen.refresh()
end

-- whether this game has the room's chart at the level picked, asked again each time the room shows: it may have been
-- downloaded or unlocked meanwhile
local function check()
  local chart, mine = mp.room and mp.room.chart, mp.room and seat(mp.room, mp.me.id)
  if chart then send({ t = "able", able = charts.has(chart.id, mine.level, chart.file) }) end
end

-- a 1v1 draws its charts among those both players have unlocked
local function tellPool(room)
  for _, id in ipairs(room.duel.told) do
    if id == mp.me.id then return end
  end
  if now() - pooled < POOL then return end
  pooled = now()
  send(duel.pool())
end

-- the server gave the seat away before the connection was back: the room is joined again as it was left
local function rejoin(room)
  join(room.id, password)
  if seat(room, mp.me.id).watching then send({ t = "spectate", spectate = true }) end
  if spectating then send({ t = "follow", player = spectating.id, from = spectating.parts }) end
end

function heard.room(m)
  local room, was = m.room, mp.room
  if mp.lost and not room then return rejoin(was) end
  local waited = held
  held = nil
  mp.room, mp.heard = room, now()
  phigrospp.emit("room", room)
  if not room then
    if spectating then follow(nil) end
    mp.chat, mp.picking, checked, match, upload = {}, false, nil, nil, nil
    if waited then move(waited) elseif not entering then hang() end
    return screen.refresh()
  end
  -- the room left for another may still come before it, also while one is made
  if waited or entering == room.id or entering == true and not (was and was.id == room.id) then entering = nil end
  -- a room just entered takes the screen from the friends
  if not was or was.id ~= room.id then
    mp.chat, checked, password, pooled = {}, nil, asked, 0
    friends.close()
  end
  if mp.lost then
    mp.lost, checked = false, nil
    if not playing() then toast("Back in " .. room.name, { icon = "users" }) end
  end
  -- each game says whether it has a chart at the level its player picked, once
  local chart, mine = room.chart, seat(room, mp.me.id)
  local key = chart and chart.entry .. " " .. mine.level
  if key ~= checked then
    checked = key
    check()
  end
  if room.duel and not mine.watching then tellPool(room) end
  -- the result screen covers the room, where the player has little time to answer
  local decides = room.duel and room.duel.asked == mp.me.id
  if decides and not (was and was.duel and was.duel.asked) and not MENUS[scene()] then
    local a, b = table.unpack(room.duel.players)
    toast(("%s left the song and you decide its result in the room"):format((a.id == mp.me.id and b or a).name), { icon = "users" })
  end
  -- a game that plays for the room without a match was restarted during it (the server kept its place): it gave up
  if not mine.playing then upload = nil elseif not upload then quit() end
  -- the play followed ended once its player doesn't play any more, their last frames came before. one that ended
  -- before any came never shows, the room does again
  local followed = spectating and seat(room, spectating.id)
  if spectating and not (followed and followed.playing) then
    if spectating.parts == 0 then return follow(nil) end
    phigrospp.replay.feed()
  end
  screen.refresh()
  if waited then move(waited) end
end

function heard.frames(m)
  if not spectating or m.player ~= spectating.id then return end
  spectating.parts = spectating.parts + 1
  phigrospp.replay.feed(phigrospp.unbase64(m.data))
  if mp.waiting then
    mp.waiting = nil
    screen.refresh()
  end
end

-- everyone plays the room's chart at the level and with the modifiers they picked
function heard.start(m)
  local mine, chart = seat(mp.room, mp.me.id), mp.room.chart
  local count = mp.room.duel and COUNT
  local this = { at = now() + (count or 0), sent = -1, count = count }
  match, mp.picking = this, false
  upload = { seed = m.seed, parts = {}, told = 0, frames = 0 }
  local function go()
    if match ~= this then return end
    screen.refresh()
    if not this.count then
      this.listed = MENUS[scene()]
      return phigrospp.play(chart.id, mine.level, mine.mods, m.seed)
    end
    if this.count == COUNT and not MENUS[scene()] then
      toast(("%s starts in %d seconds"):format(song(chart.id).name, COUNT), { icon = "users" })
    end
    after(1, function()
      this.count = this.count > 1 and this.count - 1 or nil
      go()
    end)
  end
  go()
end

function heard.chat(m)
  mp.chat[#mp.chat + 1] = { name = m.name, text = m.text }
  if #mp.chat > KEPT then table.remove(mp.chat, 1) end
  screen.refresh()
end

function heard.error(m)
  if m.code ~= "password" then
    entering = nil
    say(ERRORS[m.code])
    -- out of the room on this device, not let back in, or never in one
    if m.code == "elsewhere" or mp.lost or not mp.room then out() end
    return
  end
  local id = entering
  ui.safeDialog({ title = "This room has a password", message = tried and "That's not the room's password." or nil,
    input = "Password", yes = "Join", done = function(ok, typed)
      entering = nil
      if ok then return join(id, typed) end
      if mp.lost or not mp.room then out() end
    end })
end

-- a song list's Play adds the chart to the room's queue instead of starting it, until the room starts it for
-- everyone. false when rooms can't play it
local function queue(info, level)
  if mp.room.duel then
    say({ "This room draws its charts", "A 1v1 plays the charts its two players pick and ban." })
    return false
  end
  local difficulty = level < #info.levels and info.levels[level]
  mp.picking = false
  -- a fan chart goes with its file's hash and its title, for the games that don't have it
  local source = difficulty and charts.source(info.songsId, difficulty)
  if not source and (charts.custom(info.songsId) or not LEVELS[difficulty] or not song(info.songsId).charts[difficulty]) then
    say({ "This chart can't be played in a room",
      "Rooms play the game's own EZ, HD, IN and AT charts, and fan charts downloaded since Phigros++ 1.4.0." })
    mp.picking = true
    return false
  end
  send({ t = "queue", song = info.songsId, level = difficulty, file = source and source.hash,
    title = source and info.songsName, mods = M.fits(info.songsId, difficulty) and M.pick() or 0 })
  screen.refresh()
  return true
end

-- what called GameStart then marks the song list as starting (onStart), which is taken back once it returned
hook(CS.SongSelector, "GameStart", {
  skip = function(selector, index, level)
    if not mp.room or match or spectating then return false end
    after(0, function() selector.onStart = false end)
    queue(selector.SongItems._items[index].songInfo, level)
    return true
  end,
})

-- chapter 9's maps have song lists of their own, where the room's screen doesn't show
for _, map in ipairs({ CS.Phigros2.Chapter9.Chapter9Phase1Control, CS.Phigros2.Chapter9.Scripts.Chapter9Phase2Control }) do
  hook(map, "Play", {
    skip = function(control)
      if not mp.room or match or spectating then return false end
      if queue(control.songs._items[control.selectedSong].songInfo, control.nowLevel) then
        toast("Added to the room's queue", { icon = "users" })
      end
      return true
    end,
  })
end

-- the song: the score goes to the room as it's played, the result at its end -------------------------------------

-- what a play's accuracy is worth on the game's charts, a fan chart has no constant. a 1v1 that ended has no chart
-- left while its spectators still watch the last seconds
local function rks(level, accuracy)
  local played = mp.room.chart
  local chart = played and not played.file and song(played.id).charts[level]
  if not chart or accuracy < 70 then return 0 end
  return chart.constant * ((accuracy - 55) / 45) ^ 2
end

-- best first as the site ranks matches (byRank in its src/rooms.ts): by RKS, then by accuracy, both times the
-- modifiers' multiplier, then by score
local function ranked()
  local list, mine = {}, stats()
  for _, p in ipairs(mp.room.players) do
    local own = p.player.id == mp.me.id
    local live = own and mine and match and not match.done
    if p.playing or p.score > 0 or live then
      local play = live and mine or p
      local num, den = phigrospp.rules.ratio(p.mods)
      list[#list + 1] = { id = p.player.id, name = p.player.name, accuracy = play.accuracy,
        score = M.total(play.score, p.mods), rks = rks(p.level, play.accuracy) * num / den,
        worth = play.accuracy * num / den, colour = { 1, 1, 1, own and 1 or not mine and p.playing and 0.3 or 0.6 } }
    end
  end
  table.sort(list, function(a, b)
    if a.rks ~= b.rks then return a.rks > b.rks end
    if a.worth ~= b.worth then return a.worth > b.worth end
    return a.score > b.score
  end)
  return list
end

-- the match as it stands, then on the result screen as the server ranked it once everyone is done
local function standings()
  local last = mp.room.last
  if playing() or mp.room.playing or not last then return ranked() end
  local list = {}
  for i, p in ipairs(last.plays) do
    list[i] = { id = p.player.id, name = p.player.name, accuracy = p.accuracy, score = p.total,
      colour = p.player.id == mp.me.id and ui.colours.gold or { 1, 1, 1, 0.6 } }
  end
  return list
end

-- a song started again from the result screen is the player's own, even while the room's next one is about to start
on("song", function()
  if match and not match.listed then return end
  if spectating then
    spectating.started = true
  elseif match and not match.done then
    match.started = true
    phigrospp.pausing(false) -- the others wait on this play
  else
    match = nil
    return
  end
  if scores() then board.open(false) end
end)

on("pause", function()
  if match and match.started then match.paused = true end
end)

on("resume", function()
  if match and match.started then match.paused = false end
end)

-- a 1v1's player who leaves the app, or its pause menu open, too long gives the song up: the other waits for them. no
-- frame runs in the background, so a gap since the last call is time away too
local function wandered()
  local t = os.time()
  local gap = t - (match.seen or t)
  match.seen = t
  if match.paused or gap > 1 then match.away = (match.away or 0) + gap end
  return (match.away or 0) > AWAY
end

-- what was played since the last part of the stream, nothing once the server gave the play up
local function stream()
  if not upload then return end
  local data
  data, upload.frames = phigrospp.replay.chunk(upload.frames)
  if data then table.insert(upload.parts, phigrospp.base64(data)) end
  deliver()
end

every(0.5, function()
  if match and not match.started and now() - match.at > LOST then
    quit()
    toast("This song didn't load in time, so it counts as left")
    return screen.refresh()
  end
  if match and match.started and not match.done and mp.room.duel and wandered() then
    quit()
    toast(("This song counts as left after %d seconds away"):format(AWAY))
    return phigrospp.leave()
  end
  if not (match or spectating) or not mp.room then return end
  if match and match.started and not match.done and playing() then
    stream()
    local s = stats()
    local judged = s.perfect + s.good + s.bad + s.miss -- a miss changes the accuracy, not the score
    -- a score the connection can't take now is dropped, the next one says more
    if socket.ready() and judged ~= match.sent then
      match.sent = judged
      send({ t = "score", score = s.score, accuracy = s.accuracy, combo = s.combo })
    end
  end
  if board.shown() then board.show(standings()) end
end)

on("finish", function(result)
  if not (match and match.started) or match.done then return end
  stream()
  match.done = true
  if not upload then return end
  upload.result = { t = "result", score = result.score, accuracy = result.accuracy, maxcombo = result.maxcombo,
    perfect = result.perfect, good = result.good, bad = result.bad, miss = result.miss }
  deliver()
end)

-- back in a menu, the match is over for this player: one who left the song before its end gave up
on("scene", function(name)
  if name == "LevelOver" and mp.room and (spectating or match and match.done) then
    board.open(true)
    board.show(standings())
  end
  if match and MENUS[name] then
    if not match.started then match.listed = not match.count elseif match.done then match = nil else quit() end
  end
  if spectating and spectating.started and MENUS[name] then follow(nil) end
  screen.refresh()
end)

-- a link to a room (phigrospp://room/<id>) joins it
on("link", function(url)
  local id = url:match("^phigrospp://room/(%w+)")
  if id then visit(id:upper()) end
end)

-- shown: whether the room's screen has its place, in a menu while no match is played. a menu's scene is still the
-- active one in the frame its objects die leaving it (its class is named as the scene)
screen = require("screen")(mp, { send = send, enter = enter, join = visit, leave = leave, follow = follow, seat = seat,
  fighting = fighting, check = check, friends = friends, bracket = function(id)
    leave()
    tournaments.show(id)
  end, counting = function() return match and match.count end, shown = function()
    return MENUS[scene()] and UE.Object.FindObjectOfType(CS[scene()]) and (not match or match.count)
      and (not spectating or mp.waiting) and not friends.showing() and not tournaments.showing()
  end })

friends.rooms = screen.open -- the friends' screen goes to the rooms', which leave their place while it shows
on("friends", function() screen.refresh() end)
tournaments = require("tournaments")(friends, screen.refresh)
friends.tournaments = tournaments.open

on("scene", function(name)
  if name == "ChapterSelector" then ui.shortcut("users", screen.open) end
end)
