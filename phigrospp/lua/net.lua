-- requests to phigros.tools through the game's UnityWebRequest, checked each frame. this unity has no SetRequestHeader,
-- so a signed request puts the player's public key, the signature and the time before its body. and WebSockets

local Networking = CS.UnityEngine.Networking
local HOST = "https://phigros.tools"
local pending = {}

phigrospp.site = HOST

-- done(status, body) runs on the main thread, status is 0 when the server couldn't be reached or the answer was cut.
-- timeout is in seconds (30 when not given, 0 for none, for big files). returns the UnityWebRequest, to follow or abort
-- it. without done, in a coroutine, it waits and returns status and body instead (so do request and signed). redirects
-- is how many it follows, as many as the game does when not given
function phigrospp.fetch(method, url, body, done, timeout, redirects)
  if not done then
    return phigrospp.wait(function(back) phigrospp.fetch(method, url, body, back, timeout, redirects) end)
  end
  local request = Networking.UnityWebRequest(url, method)
  request.downloadHandler = Networking.DownloadHandlerBuffer()
  if body then request.uploadHandler = Networking.UploadHandlerRaw(il2cpp.bytes(body)) end
  request.timeout = timeout or 30
  if redirects then request.redirectLimit = redirects end
  request:SendWebRequest()
  pending[#pending + 1] = { request = request, done = done }
  return request
end

function phigrospp.request(method, path, body, done) return phigrospp.fetch(method, HOST .. path, body, done) end

-- a page in the browser
function phigrospp.open(url)
  assert(url:find("^https://"), "phigrospp.open takes an https:// address")
  CS.UnityEngine.Application.OpenURL(url)
end

-- the server checks the signature of "<method> <path>\n<time><body>" and that the time (ms) only goes forward. a clock
-- that ran ahead once leaves the server a later time: it answers 409 with it, and the request goes again after it.
-- requests go one at a time, so they reach the server in the order of their times
local DOMAIN = "phigros.tools request v1\0" -- the key also signs replays, a signature is only good for one use
local stamp = 0
local queue = {}

local function send(method, path, body, done, again)
  local identity = phigrospp.identity
  stamp = math.max(os.time() * 1000, stamp + 1)
  local message = string.pack("<i8", stamp) .. body
  local signature = identity.sign(DOMAIN .. ("%s %s\n"):format(method, path) .. message)
  phigrospp.request(method, path, identity.public() .. signature .. message, function(status, response)
    local last = status == 409 and not again and response:match("\"last\":%s*(%d+)")
    if last then
      stamp = math.max(stamp, tonumber(last))
      return send(method, path, body, done, true)
    end
    table.remove(queue, 1)
    if queue[1] then send(table.unpack(queue[1])) end
    done(status, response)
  end)
end

function phigrospp.signed(method, path, body, done)
  if not done then return phigrospp.wait(function(back) phigrospp.signed(method, path, body, back) end) end
  queue[#queue + 1] = { method, path, body, done }
  if #queue == 1 then send(method, path, body, done) end
end

on("update", function()
  for i = #pending, 1, -1 do
    local request, done = pending[i].request, pending[i].done
    if request.isDone then
      table.remove(pending, i)
      local data = request.downloadHandler.data
      -- a connection lost mid-answer keeps the status it got first: ConnectionError and DataProcessingError are 0
      local result = request.result
      local status = (result == 2 or result == 4) and 0 or request.responseCode
      local body = data and il2cpp.unbytes(data) or ""
      request:Dispose()
      local ok, err = xpcall(done, phigrospp.fault, status, body)
      if not ok then print("request failed: " .. err) end
    end
  end
end)

-- sockets: a WebSocket of .NET's, which works on tasks. each is checked every frame, with one send and one receive
-- going at a time, as many of them a frame as finish at once
local WebSockets = CS.System.Net.WebSockets
local Array, Buffer, BYTE = CS.System.Array, CS.System.Buffer, il2cpp.typeof(CS.System.Byte)
local CHUNK = 65536 -- bytes read at once, a longer message comes in parts
local NEVER = {} -- a CancellationToken that never cancels
local sockets = {}

-- a WebSocket to a url: handlers.open(), handlers.message(data, binary) and handlers.close() (it ended, or couldn't be
-- made) run on the main thread. returns { send = function(data, binary), close = function() }, a closed one tells
-- nothing. data is a string, sent as text unless binary
function phigrospp.socket(url, handlers)
  local s = { ws = WebSockets.ClientWebSocket(), handlers = handlers, queue = {}, parts = {},
    buffer = Array.CreateInstance(BYTE, CHUNK) }
  s.connecting = s.ws:ConnectAsync(CS.System.Uri(url), NEVER)
  sockets[#sockets + 1] = s
  return {
    send = function(data, binary) s.queue[#s.queue + 1] = { data, binary } end,
    close = function()
      s.closed = true
      s.ws:Abort()
    end,
  }
end

-- nil while a task runs, then whether it went well. its state is one field, which costs less than its properties
local RAN, FAILED = 0x1000000, 0x200000 | 0x400000 -- Task's TASK_STATE_RAN_TO_COMPLETION, FAULTED and CANCELED

local function done(task)
  local state = task.m_stateFlags
  if state & RAN ~= 0 then return true end
  if state & FAILED ~= 0 then return false end
end

-- the result of a .NET task once it ran, nil when it failed, from a coroutine
function phigrospp.await(task)
  while done(task) == nil do phigrospp.wait(function(back) after(0, back) end) end
  return done(task) and task.m_result or nil
end

local function tell(s, event, ...)
  local ok, err = xpcall(s.handlers[event], phigrospp.fault, ...)
  if not ok then print(("socket %s failed: %s"):format(event, err)) end
end

local function drop(s)
  s.closed = true
  s.ws:Abort()
  tell(s, "close")
end

local function receive(s) return s.ws:ReceiveAsync({ s.buffer, 0, CHUNK }, NEVER) end

local function poll(s)
  if s.connecting then
    local ok = done(s.connecting)
    if ok == nil then return end
    if not ok then return drop(s) end
    s.connecting, s.receiving = nil, receive(s)
    tell(s, "open")
    if s.closed then return end
  end
  -- a failed send fails the receive too. a socket the server closed refuses to send, its receive says so next
  while s.queue[1] and s.ws.State == 2 and not (s.sending and done(s.sending) == nil) do -- Open
    local m = table.remove(s.queue, 1)
    local bytes = il2cpp.bytes(m[1])
    s.sending = s.ws:SendAsync({ bytes, 0, #bytes }, m[2] and 1 or 0, true, NEVER) -- Binary or Text, the whole message
  end
  local ok = done(s.receiving)
  while ok do
    local result = s.receiving.m_result
    if result.MessageType == 2 then return drop(s) end -- Close
    -- only the bytes read, copied out of the buffer into an array of their size
    local part = Array.CreateInstance(BYTE, result.Count)
    Buffer.BlockCopy(s.buffer, 0, part, 0, result.Count)
    s.parts[#s.parts + 1] = il2cpp.unbytes(part)
    if result.EndOfMessage then
      local data = table.concat(s.parts)
      s.parts = {}
      tell(s, "message", data, result.MessageType == 1) -- Binary
      if s.closed then return end -- by what heard it
    end
    s.receiving = receive(s)
    ok = done(s.receiving)
  end
  if ok == false then drop(s) end
end

on("update", function()
  for i = #sockets, 1, -1 do
    if sockets[i].closed then table.remove(sockets, i) else poll(sockets[i]) end
  end
end)

-- what the game understands of the sockets, told in auth: the server sends newer messages only to games that do
-- 1: "profile", 2: "points", 3: the "banned" error, 4: "punishment", 5: 1v1 rooms and "match"
local PROTOCOL = 5

local function connect(path, domain, heard, closed)
  local socket
  socket = phigrospp.socket(path:find("^wss?://") and path or HOST:gsub("^http", "ws", 1) .. path, {
    open = function() end,
    message = function(data, binary)
      if binary then return heard.part(data) end
      local m = phigrospp.json.decode(data)
      if m.t ~= "hello" then return heard[m.t](m) end
      local identity = phigrospp.identity
      socket.send({ t = "auth", key = phigrospp.hex(identity.public()),
        sig = phigrospp.hex(identity.sign(domain .. m.nonce)), protocol = PROTOCOL })
    end,
    close = closed,
  })
  local raw = socket.send
  socket.send = function(message, binary)
    raw(type(message) == "table" and phigrospp.json.encode(message) or message, binary)
  end
  return socket
end

local RETRY, SLOWEST = 1, 60 -- seconds before a dropped kept channel is made again, twice as long each time

-- a socket of phigros.tools that knows who this is (rooms, friends, the editor), carrying json objects named by their
-- t: the server greets with a nonce, signed with the profile's key after `domain` so the signature is good for nothing
-- else. heard[t](message) runs for what it says next ("welcome" first), heard.part(data) for a binary message, closed()
-- once it dropped. path may be a whole ws:// or wss:// url. send takes a table, or a string sent as it is (as bytes when
-- binary): what's sent before the welcome waits for it, even across a drop, and goes before what heard.welcome sends.
-- open() makes a dropped channel again, close() ends it and forgets what waits. a kept channel follows the profile
-- instead: made once there's one, again a while after it dropped, closed when it changes (closed(true)), and close()
-- ends it until open() or another profile
function phigrospp.channel(path, domain, heard, closed, kept)
  local socket, ready, waiting, signed, parked, fails, retry = nil, false, {}, nil, false, 0, 0
  local channel = {}
  local function down(moved)
    socket, ready = nil, false
    closed(moved)
  end
  -- a welcome is a connection that works: the next drop waits the least again. a profile changed elsewhere or a
  -- punishment may come on any channel, the core follows it
  local told = setmetatable({ welcome = function(m)
    fails, ready = 0, true
    for _, w in ipairs(waiting) do socket.send(w[1], w[2]) end
    waiting = {}
    heard.welcome(m)
  end, profile = phigrospp.followProfile, punishment = phigrospp.punished }, { __index = heard })
  local function dial()
    local s
    s = connect(path, domain, told, function()
      if socket ~= s then return end
      fails = fails + 1
      retry = now() + math.min(SLOWEST, RETRY * 2 ^ (fails - 1))
      down(false)
    end)
    socket = s
  end
  function channel.send(message, binary)
    if ready then return socket.send(message, binary) end
    waiting[#waiting + 1] = { message, binary }
  end
  -- whether the server knows who this is: what's sent goes now
  function channel.ready() return ready end
  function channel.close()
    parked, waiting = true, {}
    if not socket then return end
    socket.close()
    if kept then down(false) else socket, ready = nil, false end
  end
  function channel.open()
    parked, retry = false, 0
    if not kept and not socket then dial() end
  end
  if not kept then
    dial()
    return channel
  end
  every(1, function()
    local tag = phigrospp.tag()
    if tag ~= signed then
      if signed then waiting = {} end -- what the last profile said isn't the next one's
      signed, parked, fails, retry = tag, false, 0, 0
      if socket then
        socket.close()
        down(true)
      end
    end
    if not tag or socket or parked or now() < retry then return end
    dial()
  end)
  return channel
end

on("unload", function()
  for _, p in ipairs(pending) do p.request:Dispose() end
  for _, s in ipairs(sockets) do s.ws:Abort() end
end)
