-- what a mod may ask the player for in its mod.json

local samuelle = phigrospp.samuelle
local WHY = 120 -- the characters of a mod's reason for a permission that show
local HOSTS = 6 -- the dialog asking for them shows them all

-- a permission for the player
function samuelle.told(id) return id == "links" and "Open web pages" or "Exchange data with " .. id:match("^network:(.*)") end

-- what turns a text around or hides in it is taken out, what looks like a space is one, and quotes would let a reason
-- write past its own
local HIDDEN = {}
local function hide(as, ...)
  for _, range in ipairs({ ... }) do
    for code = range[1], range[2] or range[1] do HIDDEN[utf8.char(code)] = as end
  end
end
hide("", { 0x200b, 0x200f }, { 0x2028, 0x202e }, { 0x2060, 0x2069 }, { 0xfeff }, { 0x85 }, { 0xad }, { 0x180e })
hide(" ", { 0xa0 }, { 0x115f, 0x1160 }, { 0x2000, 0x200a }, { 0x202f }, { 0x205f }, { 0x2800 }, { 0x3000 }, { 0x3164 },
  { 0x1680 }, { 0xffa0 })
hide("'", { 0x22 }, { 0x201c, 0x201f }, { 0xff02 }, { 0x2033, 0x2036 }, { 0x275d, 0x275e }, { 0x301d, 0x301f }, { 0x2ba }, { 0x2dd },
  { 0x2ee }, { 0x5f4 })

-- why a mod needing a version of Phigros++ (nil when it says none) can't run on this one, nil when it can. a beta of a
-- version has what the version has
function samuelle.outdated(needs)
  local number = phigrospp.versionNumber
  if not needs or number(phigrospp.version:match("^[%d.]+")) >= number(needs) then return nil end
  return ("it needs Phigros++ %s, update Phigros++ first"):format(needs)
end

-- what a mod.json asks: { id =, why = } each, an id being "links" or "network:<host>". raises what's wrong with it, or
-- when it needs a newer Phigros++
function samuelle.asks(manifest)
  local asks = {}
  manifest = manifest and phigrospp.json.decode(manifest) or {}
  if manifest.needs and not tostring(manifest.needs):find("^%d+%.%d+%.%d+$") then
    error("its mod.json needs an unusable version of Phigros++", 0)
  end
  local old = samuelle.outdated(manifest.needs)
  if old then error(old, 0) end
  for name, asked in pairs(manifest.permissions or {}) do
    local why = type(asked.why) == "string" and utf8.len(asked.why) and asked.why or ""
    why = why:gsub("[%c<>]", " "):gsub(utf8.charpattern, HIDDEN):gsub(" +", " "):match("^ ?(.-) ?$")
    name = tostring(name):gsub("[^%w_-]", "?")
    if why == "" then error(("its mod.json doesn't say why it asks for %s"):format(name), 0) end
    why = why:sub(1, (utf8.offset(why, WHY + 1) or #why + 1) - 1)
    if name == "links" then
      asks[#asks + 1] = { id = name, why = why }
    elseif name == "network" and type(asked.hosts) == "table" and #asked.hosts > 0 then
      if #asked.hosts > HOSTS then error(("its mod.json asks for more than %d hosts"):format(HOSTS), 0) end
      for _, host in ipairs(asked.hosts) do
        -- a name, not an address, of the length one can have
        if type(host) ~= "string" or #host > 253 or not host:find("^[%l%d.-]+%.%l[%l%d-]+$") then
          error("its mod.json names an unusable host", 0)
        end
        asks[#asks + 1] = { id = "network:" .. host, why = why }
      end
    else
      error(("its mod.json asks for the unknown permission %s"):format(name), 0)
    end
  end
  table.sort(asks, function(a, b) return a.id < b.id end)
  return asks
end

-- raises unless granted ({ [id] = true }) has the host of an address
function samuelle.reachable(granted, url, scheme)
  url = tostring(url) -- an object of a mod could answer the check and the core differently
  local host = url:match("^" .. scheme .. "://([%w.-]+)/") or url:match("^" .. scheme .. "://([%w.-]+):%d+/")
  if not host or url:find("[%c\\ ]") or not granted["network:" .. host:lower()] then
    error(("%s isn't %s://<a host its mod.json asks for>/..."):format(url, scheme), 3)
  end
  return url
end
