-- Samuelle is the sandbox the mods of installed/ and mods/ run in. what they reach of the game is here, what they may
-- ask of the player in permissions.lua, what goes between them and the core in wall.lua, their globals and files in
-- globals.lua, and the dialogs kept from them in dialog.lua. samuelle.zig knows whose code runs and prelude.lua makes
-- the CS, il2cpp and hook of mods from this file, which runs before it

local samuelle = phigrospp.samuelle

local listed, section = {}, nil
for line in phigrospp.bundle["samuelle/classes.txt"]:gmatch("[^\n]+") do
  section = line:match("^%[(%a+)%]$") or section
  local name, rest = line:match("^([%w_.`]+)(.*)$")
  if name then
    local class = { game = section == "game", refused = {}, hooked = {} }
    for sign, member in rest:gmatch(" ([+-])([%w_.]+)") do
      class[sign == "+" and "hooked" or "refused"][member] = true
    end
    listed[name] = class
  end
end

-- the entry of a class, its outer one's for a nested one. what the compiler names (<Login>d__73) runs the method it's
-- made from, refused or not
local function entry(name)
  if listed[name] then return listed[name] end
  local outer, inner = name:match("^(.*)%.([^.]+)$")
  return outer and inner:sub(1, 1) ~= "<" and entry(outer) or nil
end

function samuelle.reaches(name, member)
  local class = entry(name)
  if not class or not member then return class ~= nil end
  if member.name:find("^<") then return false end -- a lambda or a local function runs what may be refused
  if class.refused[member.name] or class.refused[member.name:match("^[gs]et_(.*)")] then return false end
  return class.game or member.public or class.hooked[member.name] ~= nil
end

function samuelle.hooks(name, method)
  local class = entry(name)
  return class.game or class.hooked[method] ~= nil
end

-- the end of an error telling a mod why the game seems to lack something
samuelle.WHY = ", or not for mods (the wiki's Samuelle page)"
samuelle.HELD = "a dialog that isn't for mods is open"

samuelle.kept = {} -- the metatables of what never goes to a mod
samuelle.entered = setmetatable({}, { __mode = "k" }) -- the functions of wall.lua running a mod's

-- whether a function is a mod's
function samuelle.is(fn) return samuelle.entered[fn] or samuelle.owns(debug.getinfo(fn, "S").source) end

local waiting = {} -- what goes on once the held dialog is gone

-- held while a dialog shows the player's secrets or asks for them (dialog.lua): no mod runs on its own, nor reaches the
-- game from what still calls it
function samuelle.hold(held)
  samuelle.held = held
  samuelle.freeze(held)
  if held then return end
  local free = waiting
  waiting = {}
  for _, back in ipairs(free) do back() end
end

-- calls back once no dialog is held
function samuelle.freed(back) waiting[#waiting + 1] = back end
