-- the game's end of the editor's link with a browser window, web/src/editor-link.ts ported message for message
-- (web/server/editor.ts says the protocol). it keeps one socket open while there's a profile, pairs, then keeps the
-- open project, the playback, its song and its files the same on both ends.
--
-- edits: each end keeps `n`, the last stamp it saw, and `pending`, its own transactions the server didn't ack yet. an
-- edit is applied at once and sent; a remote one is applied, then the pending ones again over it, so both ends end up
-- as the server ordered them. after each link both ends say `have` and decide from the two the same way (outcome).
-- every message is handled whole before the next, the host's steps included: none of them waits

local P = require("projects")
local json, editor = phigrospp.json, phigrospp.editor

local DOMAIN = "phigros.tools editor v1\0"
local VERSION = 2 -- the document's, as link.zig's: ends of another version don't pair
-- a file travels in parts of at most PART bytes, BURST of them after each `want`, P.MUSIC in all
local PART, BURST = 32768, 8
local TEXT = 12000 -- the json of the ops one message carries, an op longer than that goes alone
local TICK = 0.25
-- seconds the sound's owner may be off what it said before it corrects
local DRIFT = 0.02
local SAY_EVERY = 0.1 -- the least seconds between two playback states said, a dragged playhead stays under the limit
local FATAL = { auth = true, ["no-profile"] = true, full = true, elsewhere = true }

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
--   readFile(hash) -> the open project's song or file of that hash, nil when the device lacks it
--   saveFile(bytes, file) the song ({ hash, size, type }) or a file (a document's, with its id) of the open project
--     came
--   fail(code) the server refused something, a code of web/src/editor-pair.ts, or the side to update
--   clock: { now(), playing(), rate(), seek(t), play(), pause(), setRate(rate), setVolume(volume) }, moved only through
--     `transport` while linked
return function(host, url)
  local socket
  local desk, paired, linked, sync, err, pin = nil, false, 0, "idle", nil, nil

  local sent, pending, lastSnap = 0, {}, 0
  local mine, theirs, asking, aside

  -- the whole playback: the song is at `at` seconds when the game's clock says `time` ms. `sound` is heard
  local transport = { v = 0, playing = false, at = 0, time = 0, rate = 1, sound = "game", test = false }

  -- the file coming: { hash, size, type, id (none for the song), chunks, got, parts, asked, retried }. by hash, `had`
  -- says whether the device has it, `failed` why it couldn't come ("none" or "hash") and `big` is over P.MUSIC, which
  -- doesn't sync. `missed` is the last that failed, { id, why }
  local file, held, missed
  local had, failed, big = {}, {}, {}

  local heard = {}
  local decide, say

  local function send(m) socket.send(m) end

  local function down()
    sync = "idle"
    theirs, asking, aside = nil, nil, nil
    if file then file.asked = false end
    host.clock.setVolume(1)
  end

  -- the socket follows the profile
  socket = phigrospp.channel(url, DOMAIN, heard, function()
    desk, linked = nil, 0
    down()
  end, true)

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
    if editor.off(transport, clock.now(), gameNow()) then clock.seek(editor.target(transport, gameNow())) end
    clock.setVolume((linked == 0 or transport.sound == "game") and 1 or 0)
  end

  local function ask()
    file.asked, file.parts = true, 0
    send({ t = "want", hash = file.hash, from = file.got })
  end

  -- the song first, then each file of the document the device lacks, one at a time. one still coming goes on from
  -- where it was
  local function wantFiles()
    local p = host.project()
    if not p then return end
    local wanted = { p.doc.meta.audio }
    for _, f in ipairs(p.doc.files) do wanted[#wanted + 1] = f end
    for _, f in ipairs(wanted) do
      if file and file.hash == f.hash then
        if not file.asked then ask() end
        return
      end
    end
    file = nil
    for _, f in ipairs(wanted) do
      if f.size > P.MUSIC then
        big[f.hash] = true
      elseif not had[f.hash] and not failed[f.hash] then
        had[f.hash] = host.readFile(f.hash) ~= nil
        if not had[f.hash] then
          file = { hash = f.hash, size = f.size, type = f.type or f.mime, id = f.id, chunks = {}, got = 0, parts = 0,
            asked = false, retried = false }
          return ask()
        end
      end
    end
  end

  local function fail(why)
    failed[file.hash], missed, file = why, { id = file.id, why = why }, nil
    wantFiles()
  end

  local function live()
    sync = "live"
    for _, p in ipairs(pending) do send({ t = "ops", i = p.i, ops = p.ops }) end
    return wantFiles()
  end

  -- its own pending ops are in the document it cuts
  local function sendSnap()
    local doc = host.project().doc
    pending = {}
    local parts = editor.snapshot(doc)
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
        count = count, n = p.n, dirty = p.dirty, ahead = #pending, v = VERSION }
    else
      mine = { id = "", name = "", edited = 0, count = 0, n = 0, dirty = false, ahead = 0, v = VERSION }
    end
    send(message("have", mine))
    return decide()
  end

  function decide()
    if sync ~= "syncing" or not mine or not theirs then return end
    local o, side = editor.outcome(mine, theirs)
    asking = nil
    -- the older end is told to update, and the pair ends
    if o == "update" then
      err = "update-" .. side
      host.fail(err)
      return send({ t = "unpair" })
    end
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
    if file then file.asked = false end
    send(message("transport", transport))
    follow()
    return say()
  end

  function heard.welcome()
    send({ t = "game" })
  end

  function heard.error(m)
    err = m.code
    host.fail(m.code)
    if not FATAL[m.code] then return end
    socket.close()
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
    wantFiles()
  end

  -- built aside and swapped at the last part: a drop never leaves half a project
  function heard.snap(m)
    if sync ~= "receiving" then return end
    if m.first then aside = editor.empty(m.id) end
    if not aside then return end
    editor.apply(aside, m.ops)
    if not m.last then return end
    editor.apply(aside, own())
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
      local bytes = host.readFile(m.hash)
      held = bytes and { hash = m.hash, bytes = bytes }
    end
    if not held then return send({ t = "none", hash = m.hash }) end
    local last = math.min(#held.bytes, m.from + BURST * PART)
    for from = m.from, last - 1, PART do
      socket.send(held.bytes:sub(from + 1, math.min(from + PART, last)), true)
    end
  end

  function heard.none(m)
    if not file or file.hash ~= m.hash then return end
    fail("none")
  end

  -- a part of the file coming, the next after what came, BURST of them after each `want`
  function heard.part(bytes)
    if not (file and file.asked) then return end
    if file.got + #bytes > file.size then return fail("hash") end
    file.chunks[#file.chunks + 1] = bytes
    file.got, file.parts = file.got + #bytes, file.parts + 1
    if file.got < file.size then
      if file.parts == BURST then ask() end
      return
    end
    file.asked = false
    local whole = table.concat(file.chunks)
    if P.hash(whole) == file.hash then
      local came = file
      had[came.hash], file = true, nil
      host.saveFile(whole, came.id and { id = came.id, hash = came.hash } or
        { hash = came.hash, size = came.size, type = came.type })
      wantFiles()
    elseif file.retried then
      fail("hash")
    else
      file.retried, file.got, file.chunks = true, 0, {}
      ask()
    end
  end

  local function tick()
    if linked == 0 then return end
    if transport.sound ~= "game" then return follow() end
    if not transport.playing then return end
    local said = editor.target(transport, gameNow())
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
  -- transport, the file coming (the song when it has no id), the last that failed { id, why } and how many files are
  -- too large to sync
  function L.state()
    local p, large = host.project(), 0
    for _, f in ipairs(p and p.doc.files or {}) do
      if big[f.hash] then large = large + 1 end
    end
    if p and p.doc.meta.audio and big[p.doc.meta.audio.hash] then large = large + 1 end
    return { signed = phigrospp.tag() ~= nil, desk = desk, paired = paired, sync = sync, asking = asking, pin = pin,
      error = err, transport = transport, big = large, lost = missed,
      file = file and { got = file.got, size = file.size, id = file.id } }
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
