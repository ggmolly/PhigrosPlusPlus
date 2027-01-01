-- the globals of a mod: lua without io, os, debug and package, the api less what reaches the player's key, and the CS,
-- il2cpp and hook of mods. a mod reads its folder and the replays, writes in phigros++/data/<its name>/, and gets the
-- rest from what its mod.json asks and the player granted

local IO, ui = CS.System.IO, phigrospp.ui
local samuelle = phigrospp.samuelle
local map, reachable = samuelle.map, samuelle.reachable
local ROOT = phigrospp.root
local DATA, REPLAYS = ROOT .. "/data", ROOT .. "/replays"

-- what these kept in phigros++/ before mods had a folder of their own
local MOVED = {}
for name, old in pairs({ ["phigrospp-pb-pace"] = "pb-pace", ["phigrospp-phira-skins"] = "phira-skins" }) do
  MOVED["ggmolly/" .. name], MOVED[".mods/" .. name] = old, old
end

-- a path under one of the folders ("/" at their ends), relative to the first
local function within(path, ...)
  path = tostring(path)
  if path:sub(1, 1) ~= "/" then path = ... .. path end
  if not path:find("%z") and not (path .. "/"):find("/%.%.?/") then
    for _, dir in ipairs({ ... }) do
      if (path .. "/"):sub(1, #dir) == dir then return path end
    end
  end
  error(path .. " isn't in the mod's own folders", 3)
end

-- what a chapter only shows, any other text of it being a path or an id
local SHOWN = { title = true, subtitle = true, banner = true, artist = true, illustrator = true, charter = true }

-- raises unless every path of a chapter, whose files are next to the mod, stays there
local function contained(def)
  for key, value in next, def do
    if type(value) == "userdata" then
      error("a chapter holds none of the game's objects", 0)
    elseif type(value) == "table" then
      contained(value)
    elseif type(value) == "string" and not SHOWN[key] and (value:find("^/") or ("/" .. value .. "/"):find("/%.%.?/")) then
      error(value .. " isn't in the mod's own folder", 0)
    end
  end
end

-- the most hooks of a mod, far above what one needs: the bridge has places for 1024
local HOOKS = 64
-- what only Phigros++ tells
local EVENTS = {}
for event in ("load unload update scene songs song chart hit pause resume restart jump finish leave replays best tool link "
  .. "setting edit points room friends me"):gmatch("%S+") do EVENTS[event] = true end

-- strings lead to the core's string table through their metatable
debug.getmetatable("").__metatable, string.dump = false, nil -- luacheck: ignore 122

local LUA = "assert error ipairs next pairs pcall rawequal rawget rawlen select tonumber tostring type xpcall "
  .. "_VERSION"
local STRING = "byte char find format gmatch gsub len lower match pack packsize rep reverse sub unpack upper"
local API = "setting category button link progress row scene now toast playing stats touches replaying song rks language "
  .. "records appearance grade"
-- what only turns a value into another, given as it is
local PURE = "phc tophc unzip"
local PHIGROSPP = "asset base64 busy counts drawn feature find frameRate game app hex hold jpg jump leave level levels native offset "
  .. "pauseButton pausing pick platform play preview profileLink refreshRate reload restart selected share speed sprite system tag "
  .. "targetFrameRate texture thermal time unbase64 unhex unlocked version viewport wait webp zoom"
local UI = "againButton animate ask avatar backdrop bar barButton carousel checkbox chip clone colour colours cover danger fit field group "
  .. "header HEADER hud icon list menuFont moment overlay page paging panel place player rect resultButton roles rows scoreFont screen "
  .. "segments shortcut sideButton slide slider sound sparks spinner switch tappable text toasted touch view"
local REPLAY = "action bests button chunk feed follow list marks takeover"
local CHARTS = "getter has manifest music private source"
local MODIFIERS = "fits lanes list multiplier names pick play random ranked strip total"

-- the fields of a table that `names` lists, each through convert. one that's gone is an error here rather than in a mod
local function pick(from, names, convert)
  local t = {}
  for name in names:gmatch("%S+") do
    if from[name] == nil then error("globals.lua: nothing is named " .. name) end
    if convert then t[name] = convert(from[name]) else t[name] = from[name] end
  end
  return t
end

local function shallow(from)
  local t = {}
  for key, value in pairs(from) do t[key] = value end
  return t
end

-- the coroutines of a mod: only the ones it made, a core function's waiting for the player isn't its to answer. free:
-- see wall.lua, as the core may be what resumes one
local function coroutines(free)
  local lib, made = { isyieldable = coroutine.isyieldable }, setmetatable({}, { __mode = "k" })
  function lib.yield(...) return free(coroutine.yield(...)) end
  function lib.create(fn)
    local co = coroutine.create(fn)
    made[co] = true
    return co
  end
  for _, name in ipairs({ "resume", "status", "close" }) do
    lib[name] = function(co, ...)
      if not made[co] then error("not a coroutine the mod made", 2) end
      return coroutine[name](co, ...)
    end
  end
  function lib.running()
    local co, main = coroutine.running()
    return made[co] and co or nil, main
  end
  function lib.wrap(fn)
    local co = lib.create(fn)
    local function passed(ok, ...)
      if ok then return ... end
      error(debug.traceback(co, (...)), 0)
    end
    return function(...) return passed(coroutine.resume(co, ...)) end
  end
  return lib
end

-- the globals of a mod named `name` whose main file is `file`, in dir, given the ids of the permissions it was granted
local function globals(name, dir, file, granted)
  local data = ("%s/%s/"):format(DATA, name)
  local old = MOVED[name]
  IO.Directory.CreateDirectory(data)
  if old and IO.Directory.Exists(ROOT .. "/" .. old) and not IO.Directory.Exists(data .. old) then
    IO.Directory.Move(ROOT .. "/" .. old, data .. old)
  end
  local function readable(path) return within(path, dir, data, REPLAYS .. "/") end
  local function writable(path) return within(path, data) end
  local w = samuelle.wall(file)
  local out, guarded, blamed = w.out, w.guarded, w.blamed
  local function add(to, functions)
    for key, fn in pairs(functions) do to[key] = guarded(fn) end
    return to
  end

  local env = pick(_G, LUA)
  env._G, env.string, env.math, env.table, env.utf8 = env, pick(string, STRING), shallow(math), shallow(table), shallow(utf8)
  env.os, env.coroutine = pick(os, "clock date difftime time"), coroutines(w.free)
  env.debug = { traceback = function(message) return debug.traceback(tostring(message or ""), 2) end }
  env.CS, env.il2cpp = samuelle.CS, shallow(samuelle.il2cpp)
  function env.collectgarbage() return collectgarbage("count") end

  -- a finalizer runs in the middle of anything, the core's code included, and the metatables that aren't the mod's lead
  -- to the core's functions
  local metas = setmetatable({}, { __mode = "k" })
  function env.setmetatable(t, meta)
    if type(meta) == "table" then
      if rawget(meta, "__gc") ~= nil then error("mods have no __gc", 2) end
      metas[meta] = true
    end
    return setmetatable(t, meta)
  end
  function env.getmetatable(value)
    local meta = debug.getmetatable(value)
    if meta and not metas[meta] then return false end
    return getmetatable(value)
  end

  -- text only: bytecode can be made to read and write any memory. a chunk's name tells whose code it is
  local chunks = "@" .. file:gsub("/init%.lua$", "") .. "/"
  function env.load(chunk, chunkname, _, ...)
    chunkname = tostring(chunkname or "load"):gsub("[^%w_ .-]", "_")
    return load(chunk, chunks .. chunkname, "t", select("#", ...) > 0 and (...) or env)
  end

  local loaded = {}
  -- require("util") is util.lua or util/init.lua of the mod's own folder, run once
  function env.require(module)
    if loaded[module] == nil then
      local path = within(module:gsub("%.", "/"), dir)
      local found = IO.File.Exists(path .. ".lua") and path .. ".lua" or path .. "/init.lua"
      if not IO.File.Exists(found) then error(("the mod has no %s.lua"):format(module), 2) end
      local result = assert(load(phigrospp.read(found), "@" .. found, "t", env))(module, found)
      loaded[module] = result == nil or result
    end
    return loaded[module]
  end

  for key, value in pairs(pick(_G, API, out)) do env[key] = value end
  local say = guarded(print)
  function env.print(...) return say(map(tostring, ...)) end

  local hooks, hooked = {}, 0
  local function same(value) return value end
  add(env, {
    on = function(event, fn)
      if event == "me" then error("mods aren't told who plays", 2) end
      on(event, blamed(fn))
      return fn
    end,
    after = function(seconds, fn) return after(seconds, blamed(fn)) end,
    every = function(seconds, fn) return every(seconds, blamed(fn)) end,
    hook = function(cls, method, params, callbacks)
      if callbacks == nil then params, callbacks = nil, params end
      if hooked == HOOKS then error(("too many hooks, a mod has %d"):format(HOOKS), 2) end
      local run = {}
      for when, fn in pairs(callbacks) do run[when] = blamed(fn, same) end
      local id = samuelle.hook(cls, method, params, run)
      hooks[id], hooked = true, hooked + 1
      return id
    end,
    unhook = function(id)
      if not hooks[id] then return end
      unhook(id)
      hooks[id], hooked = nil, hooked - 1
    end,
    -- one copy of the list until it's another, as it's long
    songs = function()
      local all = songs()
      w.outside[all] = w.outside[all] or out(all)
      return all
    end,
    -- those below end in a tail call where the core looks for the file of who called it
    tab = function(title, shown, draw)
      if samuelle.ownTab(title) then error("the tab is Phigros++'s own", 2) end
      return tab(title, shown, draw)
    end,
    image = function(path) return image(readable(path)) end,
    hitsound = function(kind, path) return hitsound(kind, readable(path)) end,
    chapter = function(def)
      contained(def)
      def.mod = name
      if def.url then def.url, def.redirects = reachable(granted, def.url, "https"), 0 end
      return chapter(def)
    end,
  })
  env.skin = add(pick(skin, "line stretch", out), {
    note = function(kind, source) return skin.note(kind, type(source) == "string" and readable(source) or source) end,
    effect = function(path, options) return skin.effect(readable(path), options) end,
  })

  local p = pick(phigrospp, PHIGROSPP, out)
  for key, value in pairs(pick(phigrospp, PURE)) do p[key] = value end
  for _, key in ipairs({ "json", "crypto" }) do p[key] = shallow(phigrospp[key]) end
  -- it sets a metatable from C, which would take the one of a class or a view away
  function p.json.list(t)
    if t and debug.getmetatable(t) then error("the table has a metatable already", 2) end
    return phigrospp.json.list(t)
  end
  env.phigrospp = setmetatable(p, { __index = function(_, key) return key == "frame" and phigrospp.frame or nil end })
  p.root = data:sub(1, -2)
  add(p, {
    dir = function() return dir end,
    click = function(button, fn) return phigrospp.click(button, blamed(fn), false) end,
    emit = function(event, ...)
      if EVENTS[event] then error(event .. " is Phigros++'s own event", 2) end
      return samuelle.emit(event, ...)
    end,
    play = function(id, difficulty, mods, seed)
      local found = song(id)
      if not found or not found.charts[difficulty] then error("no song has this id and difficulty", 2) end
      return phigrospp.play(id, difficulty, mods, seed)
    end,
    read = function(path) return phigrospp.read(readable(path)) end,
    exists = function(path) return phigrospp.exists(readable(path)) end,
    list = function(path) return phigrospp.list(readable(path)) end,
    write = function(path, bytes)
      path = writable(path)
      if #path < #data then error("a mod can't write its data folder itself", 2) end
      IO.Directory.CreateDirectory(path:match("^(.*)/"))
      return phigrospp.write(path, bytes)
    end,
    remove = function(path)
      path = writable(path)
      if #path:gsub("/+$", "") < #data then error("a mod can't remove its data folder itself", 2) end
      return phigrospp.remove(path)
    end,
    decode = function(path) return phigrospp.decode(readable(path)) end,
    rechart = function(json, index, extras, folder)
      return phigrospp.rechart(json, index, extras, folder and readable(folder))
    end,
    fetch = function(method, url, body, done, timeout)
      if not method:find("^%u+$") then error(method .. " isn't a method", 2) end
      return phigrospp.fetch(method, reachable(granted, url, "https"), body, done, timeout, 0)
    end,
    socket = function(url, handlers) return phigrospp.socket(reachable(granted, url, "wss"), handlers) end,
    open = function(url)
      if not granted.links then error("opening a page takes the links permission in its mod.json", 2) end
      return phigrospp.open(url)
    end,
  })
  p.charts, p.modifiers = pick(phigrospp.charts, CHARTS, out), pick(phigrospp.modifiers, MODIFIERS, out)
  p.replay = pick(phigrospp.replay, REPLAY, out)
  function p.replay.state()
    local state = phigrospp.replay.state()
    return state and (w.outside[state] or w.view(state))
  end

  p.ui = add(pick(ui, UI, out), {
    -- a view given back is the core's own table
    confirm = function(options)
      options = shallow(options)
      options.sandboxed, options.safe = name, nil
      return ui.confirm(options)
    end,
    choose = function(title, choices, done) return ui.choose(title, choices, done, name) end,
    -- the system has one keyboard: what a mod puts in it would go to the text box the player types in
    ask = function(hint, value)
      if samuelle.typing() then return nil end
      return ui.ask(hint, value)
    end,
    close = function(...) return ui.closeOwn(name, ...) end,
    -- a file only: the system's player follows a site to any other
    video = function(parent, object, pos, size, path, ...)
      return ui.video(parent, object, pos, size, readable(path), ...)
    end,
  })
  setmetatable(p.ui, { __index = function(_, key) return key == "dialog" and not samuelle.held and ui.dialog or nil end })
  return env
end

-- the chunk of a mod's file, to run in globals of its own, or nil and why it doesn't compile
function samuelle.load(name, dir, file, granted)
  return load(phigrospp.read(file), "@" .. file, "t", globals(name, dir, file, granted))
end
