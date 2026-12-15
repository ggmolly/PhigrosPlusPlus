-- the mod api (see the wiki's Mod API page) on top of the raw bridge from phigrospp.zig

local raw = __il2cpp
__il2cpp = nil

-- a sweep counts 100 objects as little work, so default steps freed ~30k objects at once (25 ms) at the end of a
-- cycle. a slow step multiplier spreads a cycle over a few seconds of frames
collectgarbage("incremental", 200, 10, 10)

local OBJECT = raw.object_mt
local ClassMT, NamespaceMT = {}, {}

-- Il2CppTypeEnum values used below
local K = { BOOLEAN = 0x02, CHAR = 0x03, U8 = 0x0b, R4 = 0x0c, R8 = 0x0d, STRING = 0x0e, PTR = 0x0f, VAR = 0x13,
  I = 0x18, U = 0x19, SZARRAY = 0x1d, MVAR = 0x1e }

local function memo(build)
  local cache = {}
  return function(key)
    local value = cache[key]
    if value == nil then
      value = build(key)
      cache[key] = value
    end
    return value
  end
end

-- a table giving a new table for each key not seen yet
local function tables() return setmetatable({}, { __index = function(t, key) t[key] = {} return t[key] end }) end

local classes = raw.classes()
local UnityObject = classes["UnityEngine.Object"]
local MAX_ERRORS = raw.max_errors
local namespaces = {}
for name in pairs(classes) do
  local prefix = name:match("^(.*)%.")
  while prefix and not namespaces[prefix] do
    namespaces[prefix] = true
    prefix = prefix:match("^(.*)%.")
  end
end

local info = memo(raw.classinfo)
local isUnityObject = memo(function(k) return raw.assignable(UnityObject, k) end)

-- unity objects created by mods, destroyed on reload so mods never clean up after themselves
local created = {}

local function track(obj)
  created[#created + 1] = obj
  return obj
end

-- iterates a class, then its parents
local function lineage(k)
  return function(_, c)
    if c == nil then return k end
    return info(c).parent
  end
end

local function generic(m)
  for _, p in ipairs(m.params) do
    if p.kind == K.VAR or p.kind == K.MVAR then return true end
  end
  return m.ret.kind == K.VAR or m.ret.kind == K.MVAR
end

local function describe(m)
  local parts = {}
  for i, p in ipairs(m.params) do parts[i] = p.type .. " " .. (p.name or "") end
  return ("%s%s(%s)"):format(m.static and "static " or "", m.name, table.concat(parts, ", "))
end

local function describeAll(list)
  local all = {}
  for i, m in ipairs(list) do all[i] = describe(m) end
  return table.concat(all, ", ")
end

-- callable methods of a class, generic ones left out since they can't be invoked
local function callable(k)
  local list = {}
  for _, m in ipairs(raw.methods(k)) do
    if not generic(m) then
      for _, p in ipairs(m.params) do m.takesType = m.takesType or p.type == "System.Type" end
      m.creates = k == UnityObject and m.name == "Instantiate"
      list[#list + 1] = m
    end
  end
  return list
end

-- fields and methods of a class and its parents, the most derived one wins (so overrides appear once)
local members = memo(function(k)
  local r, seen = { fields = {}, methods = {} }, {}
  for c in lineage(k) do
    for _, f in ipairs(raw.fields(c)) do r.fields[f.name] = r.fields[f.name] or f end
    for _, m in ipairs(callable(c)) do
      local key = m.name .. (m.static and " static" or "")
      for _, p in ipairs(m.params) do key = key .. " " .. p.type end
      if not seen[key] then
        seen[key] = true
        r.methods[m.name] = r.methods[m.name] or {}
        table.insert(r.methods[m.name], m)
      end
    end
  end
  return r
end)

-- how well lua value v fits parameter p: nil if it can't, higher is better
local function fit(p, v)
  local t, kind = type(v), p.kind
  if p.byref then return 1 end
  if v == nil then return p.ref and 1 or nil end
  if t == "boolean" then return kind == K.BOOLEAN and 3 or nil end
  if t == "number" then
    local integer = math.type(v) == "integer"
    if kind == K.R4 or kind == K.R8 then return 3 end
    if (kind >= K.CHAR and kind <= K.U8) or kind == K.I or kind == K.U or kind == K.PTR then return integer and 3 or nil end
    return p.class and info(p.class).enum and integer and 2 or nil
  end
  if t == "string" then return kind == K.STRING and 3 or p.type == "System.Object" and 1 or nil end
  if t == "table" then
    if getmetatable(v) == ClassMT then return p.type == "System.Type" and 3 or nil end
    if kind == K.SZARRAY then return getmetatable(v) == nil and 2 or nil end
    local c = p.class and info(p.class)
    return not p.ref and c and c.valuetype and not c.enum and 2 or nil
  end
  if t == "userdata" and getmetatable(v) == OBJECT and p.class then
    local vc = raw.classof(v)
    return vc == p.class and 3 or raw.assignable(p.class, vc) and 2 or nil
  end
  -- type() says userdata for a light one too (a pointer), which has no metatable
  return t == "userdata" and getmetatable(v) == nil and 1 or nil
end

local function pick(list, name, args)
  local best, bestScore
  for _, m in ipairs(list) do
    local score = #m.params == args.n and 0 or nil
    for i, p in ipairs(m.params) do
      if not score then break end
      local s = fit(p, args[i])
      score = s and score + s
    end
    if score and (not best or score > bestScore) then best, bestScore = m, score end
  end
  if best then return best end
  local given = {}
  for i = 1, args.n do given[i] = type(args[i]) end
  error(("%s: no overload takes (%s), there is %s"):format(name, table.concat(given, ", "), describeAll(list)), 3)
end

-- a function calling the best overload of `list` for its arguments, static ones take no self
local function caller(list, name, static)
  local own = {}
  for _, m in ipairs(list) do
    if m.static == static then own[#own + 1] = m end
  end
  local only, call = #own == 1 and own[1]
  if only and not only.takesType and not only.creates then
    -- the arguments of a lone overload go to invoke as they are, pick only tells what's wrong with their count
    local ptr, n = only.ptr, #only.params
    call = function(self, ...)
      if select("#", ...) ~= n then pick(own, name, table.pack(...)) end
      return raw.invoke(ptr, self, ...)
    end
  else
    call = function(self, ...)
      local args = table.pack(...)
      local m = only and #only.params == args.n and only or pick(own, name, args)
      if m.takesType then
        for i, p in ipairs(m.params) do
          if p.type == "System.Type" and getmetatable(args[i]) == ClassMT then args[i] = raw.typeof(args[i].__ptr) end
        end
      end
      if m.creates then return track(raw.invoke(m.ptr, self, table.unpack(args, 1, args.n))) end
      return raw.invoke(m.ptr, self, table.unpack(args, 1, args.n))
    end
  end
  if static then return function(...) return call(nil, ...) end end
  return call
end

local function hasStatic(list, static)
  for _, m in ipairs(list or {}) do
    if m.static == static then return true end
  end
  return false
end

local function getter(r, key, static)
  for _, m in ipairs(r.methods["get_" .. key] or {}) do
    if m.static == static and #m.params == 0 then return m end
  end
end

local function setter(r, key, static)
  local list = r.methods["set_" .. key]
  return hasStatic(list, static) and caller(list, "set_" .. key, static) or nil
end

-- obj[key] and obj[key] = value are phigrospp.zig's: they keep how to do it in cache[class][key], which
-- find(class, key) fills the first time (false when there's no such member, then find errors)
local function accessors(verb, build)
  local cache = tables()
  return cache, function(k, key)
    local access = cache[k][key]
    if access == nil then
      access = build(members(k), key) or false
      cache[k][key] = access
    end
    return access or error(("%s has no %s %s"):format(info(k).fullname, verb, tostring(key)), 3)
  end
end

-- a field's pointer, a getter's method or a method's caller
OBJECT.__index = raw.index(accessors("member", function(r, key)
  local f, list = r.fields[key], r.methods[key]
  if f then return f.ptr end
  if list then return caller(list, key, not hasStatic(list, false)) end
  return getter(r, key, false) or getter(r, key, true)
end))

-- a field's pointer or a function setting the value
OBJECT.__newindex = raw.newindex(accessors("writable member", function(r, key)
  local f = r.fields[key]
  if f then return f.ptr end
  local static = setter(r, key, true)
  return setter(r, key, false) or static and function(_, v) static(v) end
end))

OBJECT.__len = raw.alen

local proxy = memo(function(k) return setmetatable({ __ptr = k, __name = info(k).fullname }, ClassMT) end)

-- per class and key, how to read or write a static field or property, as their values change
local staticReaders, staticWriters = tables(), tables()

ClassMT.__index = function(cls, key)
  local read = staticReaders[cls][key]
  if read then return read() end
  local r = members(cls.__ptr)
  local f, list, get = r.fields[key], r.methods[key], getter(r, key, true)
  if f and f.static then
    read = function() return raw.getfield(f.ptr) end
  elseif get then
    read = function() return raw.invoke(get.ptr) end
  end
  if read then
    staticReaders[cls][key] = read
    return read()
  end
  local value
  -- Class.Method(...) calls the static overloads, or the instance ones with self first if there are none
  if list then value = caller(list, key, hasStatic(list, true))
  elseif classes[cls.__name .. "." .. key] then value = proxy(classes[cls.__name .. "." .. key])
  else error(("%s has no static member %s"):format(cls.__name, tostring(key)), 2) end
  rawset(cls, key, value)
  return value
end

ClassMT.__newindex = function(cls, key, value)
  local write = staticWriters[cls][key]
  if not write then
    local r = members(cls.__ptr)
    local f = r.fields[key]
    write = f and f.static and function(v) raw.setfield(f.ptr, nil, v) end or setter(r, key, true)
    if not write then error(("%s has no writable static member %s"):format(cls.__name, tostring(key)), 2) end
    staticWriters[cls][key] = write
  end
  return write(value)
end

local constructor = memo(function(k)
  local own = {}
  for _, m in ipairs(callable(k)) do
    if m.name == ".ctor" and not m.static then own[#own + 1] = m end
  end
  return #own > 0 and caller(own, info(k).fullname .. " constructor", false)
end)

local instanceFields = memo(function(k)
  local names = {}
  for _, f in ipairs(raw.fields(k)) do
    if not f.static then names[#names + 1] = f.name end
  end
  return names
end)

-- structs are built as tables of their fields, in declaration order
ClassMT.__call = function(cls, ...)
  local k = cls.__ptr
  if info(k).valuetype then
    local t = {}
    for i, name in ipairs(instanceFields(k)) do t[name] = select(i, ...) or 0 end
    return t
  end
  local obj, construct = raw.new(k), constructor(k)
  if construct then construct(obj, ...) end
  if isUnityObject(k) then track(obj) end
  return obj
end

ClassMT.__tostring = function(cls) return "class " .. cls.__name end

local function namespace(path) return setmetatable({ __path = path }, NamespaceMT) end

NamespaceMT.__index = function(ns, key)
  local full = ns.__path == "" and key or ns.__path .. "." .. key
  local value = classes[full] and proxy(classes[full]) or namespaces[full] and namespace(full)
  if not value then error(("CS.%s doesn't exist"):format(full), 2) end
  rawset(ns, key, value)
  return value
end

NamespaceMT.__tostring = function(ns) return "namespace " .. ns.__path end

CS = namespace("")

local function classOf(target)
  if getmetatable(target) == ClassMT then return target.__ptr end
  if type(target) == "string" and classes[target] then return classes[target] end
  error("expected a class, got " .. tostring(target), 3)
end

il2cpp = {
  string = raw.string,
  -- a byte[] of a lua string, and back
  bytes = function(s) return raw.bytes(classes["System.Byte"], s) end,
  unbytes = raw.unbytes,
  class = function(name) return classes[name] and proxy(classes[name]) end,
  classof = function(obj) return obj ~= nil and proxy(raw.classof(obj)) or nil end,
  is = function(obj, cls) return obj ~= nil and raw.assignable(classOf(cls), raw.classof(obj)) end,
  typeof = function(cls) return raw.typeof(classOf(cls)) end,
  alive = raw.alive,
  find = function(pattern)
    local found = {}
    for name in pairs(classes) do
      if name:find(pattern) then found[#found + 1] = name end
    end
    table.sort(found)
    return found
  end,
  describe = function(cls)
    local lines = {}
    for c in lineage(classOf(cls)) do
      local i = info(c)
      lines[#lines + 1] = i.fullname
      for _, f in ipairs(raw.fields(c)) do
        lines[#lines + 1] = ("  %s%s %s @0x%x"):format(f.static and "static " or "", f.type, f.name, f.offset)
      end
      for _, m in ipairs(raw.methods(c)) do lines[#lines + 1] = ("  %s -> %s"):format(describe(m), m.ret.type) end
    end
    return table.concat(lines, "\n")
  end,
}

-- the errors of the bundle's own code (its core and built-in mods) to tell phigros.tools, and the messages told since
-- load, a few at most. a mod of phigros++/ (from GitHub, or being worked on) isn't ours to fix
local faults, told, count, MOST = {}, {}, 0, 5

-- whether a chunk, as a traceback names it, is one of the bundle's core files or mods
local function ours(chunk) return chunk:find("^bundle/") or phigrospp.bundle["core/" .. chunk .. ".lua"] end

-- the message handler of the code mods run: the error with its traceback (co's when it failed in one), to be told when
-- every frame of it is the bundle's. one traced already, then passed on (see traced), stays as it is
function phigrospp.fault(err, co)
  if type(err) == "string" and err:find("\nstack traceback:\n", 1, true) then return err end
  local traceback = co and debug.traceback(co, err) or debug.traceback(err, 2)
  if type(traceback) ~= "string" then return traceback end -- an error that isn't a message
  for chunk in traceback:gmatch("\n\t([^:\n]+):") do
    if chunk ~= "[C]" and not ours(chunk) then return traceback end
  end
  local message = traceback:match("[^\n]*")
  if told[message] or count == MOST then return traceback end
  told[message], count = true, count + 1
  faults[#faults + 1] = { kind = "lua", message = message:sub(1, 300), stack = traceback:sub(1, 4000) }
  return traceback
end

-- runs fn through fault for a caller that logs and counts errors itself (the bridge), failing as fn did
local function traced(fn, ...)
  local ok, result = xpcall(fn, phigrospp.fault, ...)
  if not ok then error(result, 0) end
  return result
end

-- seconds each mod spent in its handlers and hooks since load, by its name ("hud", or "settings" for the core's)
phigrospp.spent = {}
local spent = phigrospp.spent

-- the name of the mod a function is from, by its file
local function owner(fn)
  return (debug.getinfo(fn, "S").source:gsub("/init%.lua$", ""):match("[^/=@]+$"):gsub("%.lua$", ""))
end

local function timed(fn)
  if not fn then return nil end
  local name = owner(fn)
  return function(...)
    local start = now()
    local result = fn(...)
    spent[name] = (spent[name] or 0) + now() - start
    return result
  end
end

-- (fn, err): a mod's handler or hook fn failed with err. mods.lua tells it to the player
function phigrospp.failed() end

local function passed(ok, ...)
  if not ok then error((...), 0) end
  return ...
end

-- the bundle's own hooks fail through fault, a mod's through phigrospp.failed, then both go on to the bridge
local function hooked(fn)
  local run = timed(fn)
  if not run then return nil end
  if ours(debug.getinfo(fn, "S").short_src) then return function(...) return traced(run, ...) end end
  local function blamed(err)
    err = debug.traceback(err, 2)
    phigrospp.failed(fn, err)
    return err
  end
  return function(...) return passed(xpcall(run, blamed, ...)) end
end

function hook(cls, name, params, callbacks)
  if callbacks == nil then params, callbacks = nil, params end
  local k = classOf(cls)
  local list = members(k).methods[name] or error(("%s has no method %s"):format(info(k).fullname, name), 2)
  local matches = {}
  for _, m in ipairs(list) do
    local ok = params == nil or #m.params == (type(params) == "table" and #params or params)
    for i, p in ipairs(type(params) == "table" and m.params or {}) do
      ok = ok and (params[i] == "*" or params[i] == p.type)
    end
    if ok then matches[#matches + 1] = m end
  end
  if #matches ~= 1 then
    error(("hook %s.%s: %d overloads match, pass params to pick one of %s"):format(info(k).fullname, name, #matches,
      describeAll(list)), 2)
  end
  return raw.hook(matches[1].ptr, hooked(callbacks.before), hooked(callbacks.after), hooked(callbacks.skip))
end

unhook = raw.unhook

local handlers = {}
local at -- the index of the handler the innermost emit runs, the one that failed when its xpcall did

function on(event, fn)
  handlers[event] = handlers[event] or {}
  table.insert(handlers[event], { fn = fn, mod = owner(fn), errors = 0 })
  return fn
end

-- runs a list of handlers from i on, the time between two of them going to the mod of the one that ran
local function run(list, i, ...)
  local start, handler = now(), list[i]
  while handler do
    if handler.errors < MAX_ERRORS then
      at = i
      handler.fn(...)
      local stop = now()
      spent[handler.mod] = (spent[handler.mod] or 0) + stop - start
      start = stop
    end
    i = i + 1
    handler = list[i]
  end
end

-- runs the handlers of an event with its arguments, all in one xpcall that starts again after the one failing. one
-- failing too often is disabled
local function emit(event, ...)
  local list, outer, from = handlers[event], at, 1
  if not list then return end
  repeat
    local ok, err = xpcall(run, phigrospp.fault, list, from, ...)
    if not ok then
      local handler = list[at]
      handler.errors = handler.errors + 1
      print(("%s handler failed%s: %s"):format(event, handler.errors == MAX_ERRORS and " (disabled)" or "", err))
      phigrospp.failed(handler.fn, err)
      from = at + 1
    end
  until ok
  at = outer -- a handler may emit, the one that ran it is still the one running
end

phigrospp.emit = emit

-- told once the scene is known, with what ran it (Phigros++, its app, the game, system, language and screen), the
-- song played and the mods from GitHub that could be involved. a private chapter's songs are never named
on("update", function()
  if #faults == 0 or not scene() then return end
  local chart, installed, Screen = playing(), {}, CS.UnityEngine.Screen
  for repo, m in pairs(phigrospp.mods.installed) do
    if m.enabled then installed[#installed + 1] = repo .. "@" .. m.version end
  end
  table.sort(installed)
  local context = { path = scene(), phigrospp = phigrospp.version, app = phigrospp.app, native = phigrospp.native,
    game = phigrospp.platform .. ":" .. phigrospp.game, os = phigrospp.system(), language = language(),
    screen = ("%dx%d"):format(Screen.width, Screen.height),
    installed = #installed > 0 and table.concat(installed, " ") or nil }
  if chart then
    context.song = phigrospp.charts.private(chart.id) and "private" or chart.id
    context.difficulty, context.replay, context.modifiers = chart.difficulty, replaying(), phigrospp.modifiers.play()
  end
  for _, fault in ipairs(faults) do
    for key, value in pairs(context) do fault[key] = value end
    phigrospp.request("POST", "/api/errors", phigrospp.json.encode(fault), function() end)
  end
  faults = {}
end)

-- a game update breaks built-in mods as they load first, so they're required through fault. the bridge requires every
-- mod, those of phigros++/mods/ are left to it, and so is a name the bundle doesn't have (a folder still being pushed)
local required = require
function require(name)
  local builtin = phigrospp.bundle["mods/" .. name .. ".lua"] or phigrospp.bundle["mods/" .. name .. "/init.lua"]
  if not builtin or package.searchpath(name, package.path) then return required(name) end
  return traced(required, name)
end

-- unity objects that died with their scene are forgotten
on("scene", function()
  local alive = {}
  for _, obj in ipairs(created) do
    if il2cpp.alive(obj) then alive[#alive + 1] = obj end
  end
  created = alive
end)

-- a version as a number to compare, as bundle.zig does: a beta ("1.2.3-beta.4") comes before its release
function phigrospp.versionNumber(version)
  local major, minor, patch, rest = version:match("^(%d+)%.(%d+)%.(%d+)(.*)$")
  local beta = rest == "" and 999 or tonumber(rest:match("^%-beta%.(%d+)$"))
  return ((tonumber(major) * 1000 + tonumber(minor)) * 1000 + tonumber(patch)) * 1000 + beta
end

-- files: read whole, written through a temporary file so a crash never leaves half of one. bundle/<path> is a file of
-- the bundle, as built-in mods see theirs
function phigrospp.read(path)
  local bundled = path:match("^bundle/(.*)")
  if bundled then return phigrospp.bundle[bundled] or error("the bundle has no " .. bundled, 2) end
  local handle = assert(io.open(path, "rb"))
  local data = handle:read("a")
  handle:close()
  return data
end

-- raw bytes as lowercase hex, and back
function phigrospp.hex(s) return (s:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end
function phigrospp.unhex(s) return (s:gsub("%x%x", function(h) return string.char(tonumber(h, 16)) end)) end

-- raw bytes as base64, and back
function phigrospp.base64(s) return CS.System.Convert.ToBase64String(il2cpp.bytes(s)) end
function phigrospp.unbase64(s) return il2cpp.unbytes(CS.System.Convert.FromBase64String(s)) end

function phigrospp.write(path, data)
  local handle = assert(io.open(path .. ".new", "wb"))
  assert(handle:write(data))
  assert(handle:close())
  assert(os.rename(path .. ".new", path))
end

-- the system makes the app's folder (files/ on android, Documents/ on ios), phigros++/ in it doesn't exist yet on a fresh
-- install. mods/ and core/ are made here too: one made by adb (make push) belongs to the shell and the app can't read it
CS.System.IO.Directory.CreateDirectory(phigrospp.root .. "/mods")
CS.System.IO.Directory.CreateDirectory(phigrospp.root .. "/core")

-- a child by path, the error naming what the game no longer has
-- waits in a coroutine for what start(back) gives back, its callback
function phigrospp.wait(start)
  local co, waiting, early = coroutine.running(), false, nil
  start(function(...)
    if waiting then assert(coroutine.resume(co, ...)) else early = table.pack(...) end
  end)
  if early then return table.unpack(early, 1, early.n) end
  waiting = true
  return coroutine.yield()
end

function phigrospp.find(root, path)
  return root:Find(path) or error(("%s has no child %s"):format(root.name, path), 2)
end

function __phigrospp_emit(event)
  emit(event)
  if event ~= "unload" then return end
  local Component = CS.UnityEngine.Component
  for _, obj in ipairs(created) do
    if il2cpp.alive(obj) then CS.UnityEngine.Object.Destroy(il2cpp.is(obj, Component) and obj.gameObject or obj) end
  end
end
