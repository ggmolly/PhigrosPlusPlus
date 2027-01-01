-- the wall between the core and a mod: nothing of the core's is in a mod's hands, nor the other way

local samuelle = phigrospp.samuelle

-- convert() of each value
local function map(convert, ...)
  local n = select("#", ...)
  if n == 0 then return end
  if n == 1 then return convert((...)) end
  return convert((...)), map(convert, select(2, ...))
end

-- a function calling fn between two conversions, from a chunk of the mod: whoever asks who calls, or whose handler
-- failed, finds the mod
local CROSS = [[local map = ...
return function(fn, first, last) return function(...) return map(last, fn(map(first, ...))) end end]]

-- { out, view, guarded, blamed, free, outside } for the mod of a file: what crosses to the core and back. numbers, strings,
-- booleans and the game's objects go as they are. a mod's table goes in as a plain copy, so it has no metatable to run
-- code from and can't change once checked. a table of the core comes out as a copy, or a view when it has functions.
-- a function becomes one converting what it takes and gives. each thing back where it's from is itself again
function samuelle.wall(file)
  local cross = load(CROSS, "@" .. file, "t", {})(map)
  local own = "^" .. debug.getinfo(cross, "S").short_src:gsub("%p", "%%%0") .. ":2: (.*)"
  local weak = { __mode = "k" }
  -- what the core has for what the mod holds, and the other way
  local inside, outside = setmetatable({}, weak), setmetatable({}, weak)
  local into, out, view

  local function copied(value, convert, back, seen)
    seen = seen or {}
    if not seen[value] then
      local t = {}
      seen[value], back[t] = t, value
      for k, v in next, value do t[convert(k, seen)] = convert(v, seen) end
    end
    return seen[value]
  end

  -- a function of the mod for the core. while a held dialog is open it gives what it last gave, as mods don't run. it
  -- fails for its mod alone and gives nothing then, the core code calling it goes on
  local function entered(fn)
    local run, told, a, b, c = cross(fn, out, into), nil, nil, nil, nil
    local function fail(err)
      err = phigrospp.fault(err)
      if err == told then return end -- it may run each frame
      told = err
      print("failed: " .. err)
      phigrospp.failed(fn, err)
    end
    local function keep(ok, ...)
      if not ok then return end
      a, b, c = ...
      return ...
    end
    local function enter(...)
      if samuelle.held then return a, b, c end
      return keep(xpcall(run, fail, ...))
    end
    samuelle.entered[enter] = true
    return enter
  end

  function into(value, seen)
    local kind = type(value)
    if kind == "thread" then error("a coroutine isn't for the core", 0) end
    if kind ~= "function" and kind ~= "table" then return value end
    if inside[value] then return inside[value] end
    if kind == "table" then return samuelle.class(value) and value or copied(value, into, outside, seen) end
    local fn = entered(value)
    inside[value], outside[fn] = fn, value
    return fn
  end

  -- an error of the core for its caller is told where the mod called it. only a text goes on: a table could be the mod's
  -- own, which out() would take for one of the core's
  local function settled(ok, ...)
    if ok then return ... end
    local err = ...
    if type(err) ~= "string" then error("it failed with a " .. type(err), 0) end
    local told = err:match(own) or err:match("^samuelle/%a+:%d+: (.*)")
    if told then error(told, 2) end
    error(err, 0)
  end

  -- what a function of the core gave the mod, which doesn't go on while a dialog that isn't for it is open
  local function free(...)
    if samuelle.held then phigrospp.wait(samuelle.freed) end
    return ...
  end

  -- a function of the core for the mod. given back to the core it's one of the mod's (see entered), who chose it
  local function guarded(fn)
    local run = cross(fn, into, out)
    local function guard(...)
      if samuelle.held then error(samuelle.HELD, 2) end
      return settled(free(pcall(run, ...)))
    end
    outside[fn] = guard
    return guard
  end

  function out(value, seen)
    local kind = type(value)
    if kind == "thread" then return nil end
    if kind ~= "function" and kind ~= "table" then return value end
    if outside[value] then return outside[value] end
    if kind == "function" then return guarded(value) end
    local class, mods = samuelle.class(value)
    if class then return mods end
    local mt = debug.getmetatable(value)
    if samuelle.kept[mt] then error("it isn't for mods", 0) end
    if mt then return view(value) end
    for _, v in next, value do
      if type(v) == "function" then return view(value) end
    end
    return copied(value, out, {}, seen)
  end

  -- a table of the core as it is now, to read only, and those in it
  local function shown(value)
    if type(value) == "table" and not outside[value] and not samuelle.class(value) then return view(value) end
    return out(value)
  end
  local VIEW = { __metatable = false, __newindex = function() error("it's to read only", 2) end }
  local function seen(v)
    if samuelle.held then error(samuelle.HELD, 3) end
    return inside[v]
  end
  function VIEW.__index(v, key) return shown(seen(v)[key]) end
  function VIEW.__len(v) return #seen(v) end
  function VIEW.__pairs(v)
    local value, key, found = seen(v), nil, nil
    return function()
      key, found = next(value, key)
      return shown(key), shown(found)
    end
  end
  function view(value)
    local v = setmetatable({}, VIEW)
    inside[v], outside[value] = value, v
    return v
  end

  -- a function of the mod, already in the core, for what runs it later: known as the mod's, so held and told as such
  local function blamed(fn, takes)
    if type(fn) ~= "function" then error("expected a function, got " .. type(fn), 3) end
    return cross(outside[fn], takes or out, into)
  end

  return { out = out, view = view, guarded = guarded, blamed = blamed, free = free, outside = outside }
end
samuelle.map = map
