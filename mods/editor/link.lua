-- the game's end of the editor's link with a browser window, web/src/editor-link.ts ported message for message
-- (web/server/editor.ts says the protocol). it keeps one socket open while there's a profile, pairs, then keeps the
-- open project, the playback and the song the same on both ends.
--
-- edits: each end keeps `n`, the last stamp it saw, and `pending`, its own transactions the server didn't ack yet. an
-- edit is applied at once and sent; a remote one is applied, then the pending ones again over it, so both ends end up
-- as the server ordered them. after each link both ends say `have` and decide from the two the same way (outcome).
-- every message is handled whole before the next, the host's steps included: none of them waits

local model, songHash = require("model"), require("projects").songHash
local json = phigrospp.json

local DOMAIN = "phigros.tools editor v1\0"
-- the song travels in parts of at most PART bytes, BURST of them after each `want`, MAX_AUDIO in all
local PART, BURST, MAX_AUDIO = 32768, 8, 8 << 20
local TEXT = 12000 -- the json of the ops one message carries, an op longer than that goes alone
local TICK = 0.25
-- seconds a playing follower may be off before it seeks, and the sound's owner off what it said before it corrects
local JUMP, DRIFT = 0.25, 0.02
local SAY_EVERY = 0.1 -- the least seconds between two playback states said, a dragged playhead stays under the limit
local FATAL = { auth = true, ["no-profile"] = true, full = true, elsewhere = true }

-- what happens to the project once both ends said `have`, the same on both: "live", "open" by a side, "ask" what,
-- "snap" from a side
local function outcome(game, window)
  if game.id == "" and window.id == "" then return "live" end
  if game.id == "" or window.id == "" then return "open", game.id ~= "" and "window" or "game" end
  if game.id ~= window.id then return "ask", "project" end
  -- cold: changes made unpaired or before a reload, whose transactions are gone
  local function cold(have) return have.dirty and have.ahead == 0 end
  if game.n == window.n then
    if not cold(game) and not cold(window) then return "live" end
    if cold(game) and not window.dirty then return "snap", "game" end
    if cold(window) and not game.dirty then return "snap", "window" end
  else
    local high, low = "game", window
    if window.n > game.n then high, low = "window", game end
    if not cold(low) then return "snap", high end
  end
  return "ask", "version"
end

-- ops in messages of at most TEXT characters of json, each valid alone
local function cut(ops)
  local parts, size = { json.list() }, 0
  for _, op in ipairs(ops) do
    local length = #json.encode(op) + 1
    if size + length > TEXT and #parts[#parts] > 0 then parts[#parts + 1], size = json.list(), 0 end
    table.insert(parts[#parts], op)
    size = size + length
  end
  return parts
end

-- the whole project as ops that build it from model.empty
local function snapshot(doc)
  local ops = {}
  for k, v in pairs(doc) do
    if k ~= "v" and k ~= "id" and k ~= "bpm" and k ~= "lines" then ops[#ops + 1] = { op = "set", id = "root", k = k, v = v } end
  end
  for _, b in ipairs(doc.bpm) do ops[#ops + 1] = { op = "put", list = "bpm", v = b } end
  for _, line in ipairs(doc.lines) do
    ops[#ops + 1] = { op = "put", list = "lines", v = model.head(line) }
    for _, list in ipairs(model.CHILDREN) do
      for _, o in ipairs(line[list]) do ops[#ops + 1] = { op = "put", list = list, ["in"] = line.id, v = o } end
    end
  end
  return ops
end

local function gameNow() return now() * 1000 end

-- a copy of a table with a t, as a message
local function message(t, fields)
  local m = { t = t }
  for k, v in pairs(fields) do m[k] = v end
  return m
end

-- links the editor with a window through the relay at url (a path of phigros.tools or a whole ws:// one). it only
-- connects with a profile, and without one only moves the clock. host is what it needs of the editor:
--   project() -> { doc, n, dirty, edited } the open project, nil for none
--   mark(n, dirty) the open project's marks changed: saved with its document, never ahead of it
--   remote(ops) the other end's ops, applied under a running gesture
--   load(doc) replaces the open project's document, outside the history
--   open(id) opens that project from the store, or an empty one of that id stored with n 0, not dirty
--   fork() saves a copy of the open project as a new project, the open one stays
--   readAudio(hash) -> the open project's song file when it has that hash
--   saveAudio(bytes, { hash, size, type }) the song of the open project came
--   fail(code) the server refused something, a code of web/src/editor-pair.ts
--   clock: { now(), playing(), rate(), seek(t), play(), pause(), setRate(rate), setVolume(volume) }, moved only through
--     `transport` while linked
return function(host, url)
  local socket, closed, retries, retry, signed
  local desk, paired, linked, sync, err, pin = nil, false, 0, "idle", nil, nil

  local sent, pending, lastSnap = 0, {}, 0
  local mine, theirs, asking, aside

  -- the whole playback: the song is at `at` seconds when the game's clock says `time` ms. `sound` is heard
  local transport = { v = 0, playing = false, at = 0, time = 0, rate = 1, sound = "game", test = false }

  local known, song, held

  local heard = {}
  local decide, say

  local function send(m) if socket then socket.send(m) end end

  local function down()
    sync = "idle"
    theirs, asking, aside = nil, nil, nil
    if song then song.asked = false end
    host.clock.setVolume(1)
  end

  local function gone()
    socket, desk, linked = nil, nil, 0
    down()
  end

  local function connect()
    retry = nil
    local s
    s = phigrospp.channel(url, DOMAIN, heard, function()
      if socket ~= s then return end
      gone()
      if closed then return end
      retry = after(math.min(30, 2 ^ retries), connect)
      retries = retries + 1
    end)
    socket = s
  end

  local function own()
    local ops = {}
    for _, p in ipairs(pending) do table.move(p.ops, 1, #p.ops, #ops + 1, ops) end
    return ops
  end

  local function mark(n)
    local p = host.project()
    local dirty = #pending > 0
    if p and (p.n ~= n or p.dirty ~= dirty) then host.mark(n, dirty) end
  end

  local function open(id)
    host.open(id)
    pending = {}
  end

  local function follow()
    local clock = host.clock
    if clock.rate() ~= transport.rate then clock.setRate(transport.rate) end
    if transport.playing and not clock.playing() then clock.play() end
    if not transport.playing and clock.playing() then clock.pause() end
    local target = transport.playing and transport.at + (gameNow() - transport.time) / 1000 * transport.rate
      or transport.at
    if math.abs(clock.now() - target) > (transport.playing and JUMP or 0.001) then clock.seek(target) end
    clock.setVolume((linked == 0 or transport.sound == "game") and 1 or 0)
  end

  local function ask()
    song.asked, song.parts = true, 0
    send({ t = "want", hash = song.hash, from = song.got })
  end

  local function wantSong()
    local p = host.project()
    local audio = p and p.doc.meta.audio
    if not audio or audio.size > MAX_AUDIO then return end
    if audio.hash ~= known then
      known, song = audio.hash, nil
      if host.readAudio(audio.hash) then return end
      song = { hash = audio.hash, size = audio.size, type = audio.type, chunks = {}, got = 0, parts = 0, asked = false,
        retried = false }
    end
    if song and not song.asked and not song.failed then ask() end
  end

  local function live()
    sync = "live"
    for _, p in ipairs(pending) do send({ t = "ops", i = p.i, ops = p.ops }) end
    return wantSong()
  end

  -- its own pending ops are in the document it cuts
  local function sendSnap()
    local doc = host.project().doc
    pending = {}
    local parts = cut(snapshot(doc))
    for k, ops in ipairs(parts) do
      sent = sent + 1
      lastSnap = sent
      send({ t = "snap", i = sent, id = doc.id, first = k == 1, last = k == #parts, ops = ops })
    end
  end

  function say()
    local p = host.project()
    if p then
      local count, title = 0, p.doc.meta.title
      for _, line in ipairs(p.doc.lines) do count = count + #line.notes end
      -- 256 bytes, cut between characters, are never more than the server's 256 utf-16 units
      if #title > 256 then title = title:sub(1, utf8.offset(title, 0, 257) - 1) end
      mine = { id = p.doc.id, name = title, edited = p.edited,
        count = count, n = p.n, dirty = p.dirty, ahead = #pending }
    else
      mine = { id = "", name = "", edited = 0, count = 0, n = 0, dirty = false, ahead = 0 }
    end
    send(message("have", mine))
    return decide()
  end

  function decide()
    if sync ~= "syncing" or not mine or not theirs then return end
    local o, side = outcome(mine, theirs)
    asking = nil
    if o == "open" then
      if side ~= "game" then return end
      open(theirs.id)
      return say()
    end
    if o == "ask" then
      asking = side
    elseif o == "snap" and side ~= "game" then
      sync = "receiving"
    else
      if o == "snap" then sendSnap() end
      return live()
    end
  end

  -- the window's answer
  local function kept(side)
    if sync ~= "syncing" or not asking or not theirs then return end
    local what = asking
    asking = nil
    local lost = side ~= "game"
    if what == "project" then
      if not lost then return end
      open(theirs.id)
      return say()
    end
    if not lost then
      sendSnap()
      return live()
    end
    host.fork()
    pending = {}
    -- its changes live on in the copy
    mark(host.project().n)
    sync = "receiving"
  end

  -- the desk says whether this end is paired and linked
  local function seat(next)
    desk = next
    paired = next.paired ~= nil
    if not paired then pending = {} end
    if not next.asked then pin = nil end
    local now = paired and next.linked or 0
    if now == linked then return end
    linked = now
    if linked == 0 then return down() end
    sync = "syncing"
    theirs, asking, aside = nil, nil, nil
    lastSnap = 0
    if song then song.asked = false end
    send(message("transport", transport))
    follow()
    return say()
  end

  function heard.welcome()
    retries = 0
    send({ t = "game" })
  end

  function heard.error(m)
    err = m.code
    host.fail(m.code)
    if not FATAL[m.code] then return end
    closed = true
    socket.close()
    gone()
  end

  function heard.desk(m) seat(m.desk) end

  function heard.pin(m) pin = m.pin end

  function heard.have(m)
    m.t = nil
    theirs = m
    if sync == "syncing" then return decide() end
    -- the other end opened another project while live: this one follows it, then answers
    sync, aside = "syncing", nil
    local p = host.project()
    if m.id ~= "" and m.id ~= (p and p.doc.id) then open(m.id) end
    return say()
  end

  function heard.keep(m) kept(m.keep) end

  function heard.ack(m)
    if pending[1] and pending[1].i == m.i then
      table.remove(pending, 1)
    elseif m.i ~= lastSnap then
      return
    end
    mark(m.n)
  end

  function heard.ops(m)
    if sync ~= "live" then return end
    local ops, ours = m.ops, own()
    table.move(ours, 1, #ours, #ops + 1, ops)
    host.remote(ops)
    mark(m.n)
    wantSong()
  end

  -- built aside and swapped at the last part: a drop never leaves half a project
  function heard.snap(m)
    if sync ~= "receiving" then return end
    if m.first then aside = model.empty(m.id) end
    if not aside then return end
    model.apply(aside, m.ops)
    if not m.last then return end
    model.apply(aside, own())
    host.load(aside)
    aside = nil
    mark(m.n)
    live()
  end

  -- the game wins a tie
  function heard.transport(m)
    if m.v <= transport.v then return end
    m.t = nil
    transport = m
    follow()
  end

  function heard.clock(m)
    if m.v ~= transport.v then return end
    transport.at, transport.time = m.at, m.time
    follow()
  end

  function heard.ping(m) send({ t = "pong", time = m.time, now = gameNow() }) end

  function heard.want(m)
    if not held or held.hash ~= m.hash then
      local bytes = host.readAudio(m.hash)
      held = bytes and { hash = m.hash, bytes = bytes }
    end
    if not held then return send({ t = "none", hash = m.hash }) end
    local last = math.min(#held.bytes, m.from + BURST * PART)
    for from = m.from, last - 1, PART do
      if socket then socket.send(held.bytes:sub(from + 1, math.min(from + PART, last)), true) end
    end
  end

  function heard.none(m)
    if not song or song.hash ~= m.hash then return end
    song.asked, song.failed = false, "none"
  end

  -- a part of the song, the next after what came, BURST of them after each `want`
  function heard.part(bytes)
    if not (song and song.asked) then return end
    if song.got + #bytes > song.size then
      song.asked, song.failed = false, "hash"
      return
    end
    song.chunks[#song.chunks + 1] = bytes
    song.got, song.parts = song.got + #bytes, song.parts + 1
    if song.got < song.size then
      if song.parts == BURST then ask() end
      return
    end
    song.asked = false
    local whole = table.concat(song.chunks)
    if songHash(whole) == song.hash then
      host.saveAudio(whole, { hash = song.hash, size = song.size, type = song.type })
      song = nil
    elseif song.retried then
      song.failed = "hash"
    else
      song.retried, song.got, song.chunks = true, 0, {}
      ask()
    end
  end

  local function tick()
    -- the socket follows the profile: made once there's one, again a while after it dropped
    local tag = phigrospp.tag()
    if tag ~= signed then
      signed, closed, retries = tag, false, 0
      if socket then socket.close() end
      if retry then retry() end
      gone()
      retry = nil
    end
    if tag and not socket and not retry and not closed then connect() end
    if linked == 0 then return end
    if transport.sound ~= "game" then return follow() end
    if not transport.playing then return end
    local said = transport.at + (gameNow() - transport.time) / 1000 * transport.rate
    local at = host.clock.now()
    if math.abs(at - said) <= DRIFT then return end
    transport.at, transport.time = at, gameNow()
    send({ t = "clock", v = transport.v, at = at, time = transport.time })
  end

  -- a playhead being dragged is told SAY_EVERY seconds apart at most, and always where it ended
  local spoke, speaking = 0, nil
  local function speak()
    if speaking then speaking() end
    speaking = nil
    local wait = spoke + SAY_EVERY - now()
    if wait > 0 then
      speaking = after(wait, speak)
      return
    end
    spoke = now()
    if linked ~= 0 then send(message("transport", transport)) end
  end

  every(TICK, tick)

  local L = {}

  -- what the pairing screen shows: the desk (none while the socket is down), whether this end is paired, the sync
  -- (idle, syncing, receiving or live), what the window is asked (project or version), the pin, the error, the
  -- transport and the song coming
  function L.state()
    return { signed = signed ~= nil, desk = desk, paired = paired, sync = sync, asking = asking, pin = pin, error = err,
      transport = transport, audio = song and { got = song.got, size = song.size, failed = song.failed } }
  end

  -- a step the editor committed and applied (`heard` of its session)
  function L.commit(ops)
    local p = host.project()
    if #ops == 0 or not p then return end
    if paired then
      for _, part in ipairs(cut(ops)) do
        sent = sent + 1
        pending[#pending + 1] = { i = sent, ops = part }
        if sync == "live" then send({ t = "ops", i = sent, ops = part }) end
      end
    end
    if not p.dirty then host.mark(p.n, true) end
  end

  -- the player opened or closed a project, not through host.open
  function L.opened()
    pending, lastSnap = {}, 0
    if linked == 0 then return end
    -- a resolved peer follows and answers, one still deciding uses what it was sent
    if sync ~= "syncing" then theirs = nil end
    sync = "syncing"
    say()
  end

  -- the window of that letter is asked to type a PIN
  function L.pair(tag)
    err = nil
    send({ t = "pair", window = tag })
  end

  function L.unpair() send({ t = "unpair" }) end

  -- what the player did: { playing, at, rate, hear, test }, each when it changed
  function L.transport(action)
    local clock = host.clock
    if action.at then clock.seek(action.at) end
    local playing, test = action.playing, action.test
    if playing == nil then playing = transport.playing end
    if test == nil then test = transport.test end
    transport = { v = transport.v + 1, playing = playing, at = clock.now(), time = gameNow(),
      rate = action.rate or transport.rate, sound = (action.playing or action.hear) and "game" or transport.sound,
      test = test }
    follow()
    if linked ~= 0 then speak() end
  end

  return L
end
