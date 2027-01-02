-- c functions called by name, and c calling lua back. a function's types are written as objective-c's runtime does, what
-- it gives back first: "{CGSize=dd}^vf" gives a CGSize for an address and a float. a struct is the list of its
-- fields, those of structs in it too. only the core has it (native.zig refuses mods), and an app patched before 1.15.0
-- doesn't
local native = phigrospp.bridge
if not native then return end

local APPLE = phigrospp.platform == "ios"
local PACKS = { c = "i1", C = "I1", s = "i2", S = "I2", i = "i4", I = "I4", l = "i4", L = "I4", q = "i8", Q = "i8", B = "B",
  f = "f", d = "d", v = "", ["*"] = "i8", ["^"] = "i8", ["@"] = "i8", ["#"] = "i8", [":"] = "i8" }
local V, STACK = 80, 208 -- where q0 and the stack are after x0, see thunks.S

-- what lua gives for a type and is given back, by its letter. objc.lua adds objects, a pointer stays a number
local ffi = { into = {}, from = {}, read = function(...) return (native.read(...)) end }
phigrospp.ffi = ffi
local into, from = ffi.into, ffi.from

into["^"] = function(v) return v == nil and 0 or type(v) == "string" and native.address(v) or v end
into["*"] = function(v) return v == nil and 0 or type(v) == "string" and native.address(v) or error("not a string", 0) end
from["*"] = function(v) return v ~= 0 and ffi.read(v) or nil end
into.B = function(v) return v and 1 or 0 end
from.B = function(v) return v ~= 0 end

-- memory c writes in, held by lua: strings this long are each their own, never another's with the same bytes
function ffi.buffer(size) return ("\0"):rep(size + 64) end

local function parse(text, at)
  at = text:match("^[rnNoORVA%d]*()", at)
  local code = text:sub(at, at)
  if code == "^" then
    at = text:match("^%^+[rnNoORVA]*()", at)
    at = text:match("^%b{}()", at) or text:match("^%b()()", at) or text:match("^%b[]()", at) or at + 1
  elseif code == "@" then
    local rest = text:match('^"[^"]*"()', at + 1) or text:match("^%?%b<>()", at + 1) or text:match("^%?()", at + 1)
    if text:sub(at + 1, at + 1) == "?" then code = "^" end -- a block, an address as any
    at = rest or at + 1
  elseif code == "{" then
    local fields, formats, widest, field = {}, {}, "i1"
    at = text:match("^{[^={}]*=()", at)
    while text:sub(at, at) ~= "}" do
      field, at = parse(text, at)
      formats[#formats + 1] = field.pack
      table.move(field.fields, 1, #field.fields, #fields + 1, fields)
    end
    for _, pack in ipairs(fields) do if pack:packsize() > widest:packsize() then widest = pack end end
    local pack = ("X%s%sX%s"):format(widest, table.concat(formats), widest)
    return { code = code, pack = pack, size = ("!8" .. pack):packsize(), fields = fields }, at + 1
  else
    at = at + 1
  end
  local pack = PACKS[code] or error("ffi: no type " .. text, 0)
  return { code = code, pack = pack, size = pack:packsize(), fields = { pack } }, at
end

-- a struct of up to 4 floats or doubles goes as they would, one in each register
local function floats(t)
  for _, pack in ipairs(t.fields) do
    if pack ~= t.fields[1] or not pack:find("^[fd]$") then return false end
  end
  return #t.fields <= 4
end

-- the types of a function, each argument with where it is (at): from 0 in x0-x7, V in q0-q7 or STACK, as arm64's
-- procedure call standard and apple's own say. one over 16 bytes is copied, its address goes instead (big)
local signatures = setmetatable({}, { __index = function(all, text)
  local types, at = {}, 1
  while not text:find("^%d*$", at) do types[#types + 1], at = parse(text, at) end
  local x, v, stack = 0, 0, 0
  for i, t in ipairs(types) do
    t.float = t.size > 0 and floats(t)
    t.big = t.size > 16 and not t.float
    local words = t.float and #t.fields or t.big and 1 or (t.size + 7) // 8
    if i == 1 then
      t.at = t.float and V or 0
    elseif t.float and v + words <= 8 then
      t.at, v = V + 16 * v, v + words
    elseif not t.float and x + words <= 8 then
      t.at, x = 8 * x, x + words
    else
      if t.float then v = 8 else x = 8 end
      -- apple packs them on the stack, but structs of integers
      local packed = APPLE and (t.float or t.code ~= "{")
      local align = packed and t.fields[1]:packsize() or 8
      stack = stack + -stack % align
      t.at, stack = STACK + stack, stack + (packed and t.size or 8 * (t.big and 1 or (t.size + 7) // 8))
    end
  end
  types.size = STACK + stack + -stack % 16
  all[text] = types
  return types
end })

local function pad(bytes, n) return bytes .. ("\0"):rep(-#bytes % n) end

local function encode(t, v)
  if t.code == "{" then return ("!8" .. t.pack):pack(table.unpack(v)) end
  if into[t.code] then v = into[t.code](v) end
  return t.pack:pack(v)
end

-- the bytes of a value as registers hold it: floats one in each, an integer as wide as its own (apple's functions count
-- on it, sign and all)
local function spread(t, v)
  local bytes, out = encode(t, v), {}
  if t.float then
    local size = t.fields[1]:packsize()
    for i = 1, #bytes, size do out[#out + 1] = pad(bytes:sub(i, i + size - 1), 16) end
    return table.concat(out)
  end
  return pad(t.code ~= "{" and ("i8"):pack((t.pack:unpack(bytes))) or bytes, 8)
end

local function decode(t, bytes)
  if t.code == "{" then
    local v = { ("!8" .. t.pack):unpack(bytes) }
    v[#v] = nil
    return v
  end
  local v = t.pack:unpack(bytes)
  if from[t.code] then return from[t.code](v) end
  return v
end

-- the value of a type at its place in an image
local function gather(t, image)
  if not t.float then return decode(t, image:sub(t.at + 1, t.at + t.size)) end
  local size, out = t.fields[1]:packsize(), {}
  for i = 1, #t.fields do out[i] = image:sub(t.at + 16 * i - 15, t.at + 16 * i - 16 + size) end
  return decode(t, table.concat(out))
end

function ffi.call(address, text, ...)
  local types, args, held, parts = signatures[text], { ... }, {}, {}
  for i = 2, #types do
    local t, bytes = types[i]
    if t.big then
      held[i] = encode(t, args[i - 1]) .. ffi.buffer(0) -- the function may write in its copy
      bytes = ("i8"):pack(native.address(held[i]))
    else
      bytes = t.at < STACK and spread(t, args[i - 1]) or encode(t, args[i - 1])
    end
    parts[#parts + 1] = { t.at, bytes }
  end
  local back = types[1]
  if back.big then
    held[1] = ffi.buffer(back.size)
    parts[#parts + 1] = { 64, ("i8"):pack(native.address(held[1])) } -- x8
  end
  table.sort(parts, function(a, b) return a[1] < b[1] end)
  local image, size = {}, 0
  for _, part in ipairs(parts) do
    image[#image + 1] = ("\0"):rep(part[1] - size) .. part[2]
    size = part[1] + #part[2]
  end
  image[#image + 1] = ("\0"):rep(types.size - size)
  local answer = native.call(address, table.concat(image))
  if back.size == 0 then return nil end
  return back.big and decode(back, held[1]:sub(1, back.size)) or gather(back, answer)
end

-- the address of a function or a constant of the system's libraries
function ffi.symbol(name)
  local address = ffi.call(native.dlsym, "^v^v*", APPLE and -2 or 0, name) -- RTLD_DEFAULT
  return address ~= 0 and address or error("ffi: nothing is named " .. name, 2)
end

-- a function by its name and types
function ffi.fn(name, text)
  local address = ffi.symbol(name)
  return function(...) return ffi.call(address, text, ...) end
end

local malloc, memcpy = ffi.fn("malloc", "^vQ"), ffi.fn("memcpy", "^v^v^vQ")

-- bytes copied where they stay for good
function ffi.keep(bytes) return memcpy(malloc(#bytes), bytes, #bytes) end

-- the address c calls for callback n (under native.zig's 32), which find(its first two integers) tells the types and the
-- function of. c can hold it longer than this lua state: n always means the same, and find gives nothing for what it
-- doesn't know. it runs on the thread it's called from, whose use of unity or the system's ui must wait for after()
local answers = {}
function ffi.callback(n, find)
  answers[n] = find
  return native.callbacks + 8 * n
end

local function answer(n, image, stack)
  local text, fn = answers[n](("i8i8"):unpack(image))
  if not text then return nil end
  local types, args = signatures[text], {}
  for i = 2, #types do
    local t = types[i]
    if t.big then
      local at = t.at < STACK and image:sub(t.at + 1) or ffi.read(stack + t.at - STACK, 8)
      args[i - 1] = decode(t, ffi.read(("i8"):unpack(at), t.size))
    elseif t.at < STACK then args[i - 1] = gather(t, image)
    else args[i - 1] = decode(t, ffi.read(stack + t.at - STACK, t.size)) end
  end
  local back, v = types[1], fn(table.unpack(args, 1, #types - 1))
  if back.size == 0 or v == nil then return nil end
  if back.big then
    memcpy(("i8"):unpack(image, 65), encode(back, v), back.size)
    return nil
  end
  return pad(("\0"):rep(back.at) .. spread(back, v), STACK)
end

native.handle(function(...)
  local ok, image = xpcall(answer, phigrospp.fault, ...)
  if ok then return image end
  print("a callback failed: " .. image)
end)
