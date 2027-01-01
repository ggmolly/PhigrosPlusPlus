-- objective-c over ffi.lua: objc.UIScreen:mainScreen():nativeScale(). a method's colons are written as underscores
-- (view:addSubview_(other)), its types asked from the runtime. a string given for an object is made an NSString, and
-- tostring(object) is its description, an NSString's own text. uikit is the main thread's only
local ffi = phigrospp.ffi
if phigrospp.platform ~= "ios" or not ffi then return end

-- what's asked of the runtime takes objects as addresses, as wrapping one calls it
local getClass, classOf = ffi.fn("objc_getClass", "^v*"), ffi.fn("object_getClass", "^v^v")
local methodOf, encoding = ffi.fn("class_getInstanceMethod", "^v^v^v"), ffi.fn("method_getTypeEncoding", "*^v")
local selector = ffi.fn("sel_registerName", "^v*")
local retain, release = ffi.fn("objc_retain", "^v^v"), ffi.fn("objc_release", "v^v")
local newClass, addClass = ffi.fn("objc_allocateClassPair", "^v^v*Q"), ffi.fn("objc_registerClassPair", "v^v")
local addMethod = ffi.fn("class_addMethod", "B^v^v^v*")
local send = ffi.symbol("objc_msgSend")

-- an object is let go of in update: lua frees its own on any thread, and uikit's only bear the main one
local OBJECT, dropped = {}, {}
phigrospp.samuelle.kept[OBJECT] = true -- an object does all its app can
function OBJECT.__gc(object) dropped[#dropped + 1] = object.address end
on("update", function()
  if not dropped[1] then return end
  local addresses = dropped
  dropped = {}
  for _, address in ipairs(addresses) do release(address) end
end)

local function wrap(address)
  return address ~= 0 and setmetatable({ address = retain(address) }, OBJECT) or nil
end

local objc = setmetatable({}, { __index = function(all, name)
  all[name] = wrap(getClass(name)) or error("objc: no class " .. name, 2)
  return all[name]
end })
phigrospp.objc = objc

local function object(v)
  if v == nil then return 0 end
  if type(v) == "string" then v = objc.NSString:stringWithUTF8String_(v) end
  return getmetatable(v) == OBJECT and v.address or error("not an object", 0)
end
for _, code in ipairs({ "@", "#" }) do ffi.into[code], ffi.from[code] = object, wrap end
ffi.into[":"] = function(v) return type(v) == "string" and selector(v) or v end

-- a method whose name starts with one of these words gives an object that's the caller's already, and an init takes the
-- one it's sent to (arc's rules)
local function family(name, ...)
  for _, word in ipairs({ ... }) do
    if name:find("^_*" .. word .. "%f[%L]") then return true end
  end
  return false
end

local methods = setmetatable({}, { __index = function(all, name)
  local sel = selector((name:gsub("_", ":")))
  local init, owned = family(name, "init"), family(name, "init", "alloc", "new", "copy", "mutableCopy")
  all[name] = function(self, ...)
    local method = methodOf(classOf(object(self)), sel)
    if method == 0 then error("objc: no method " .. name, 2) end
    if init then retain(self.address) end
    local value = ffi.call(send, encoding(method), self, sel, ...)
    if owned and type(value) == "table" then release(value.address) end
    return value
  end
  return all[name]
end })
function OBJECT.__index(_, name) return methods[name] end
function OBJECT:__tostring() return self:description():UTF8String() end

function objc.array(...)
  local array = objc.NSMutableArray:array()
  for _, v in ipairs({ ... }) do array:addObject_(v) end
  return array
end

-- a block for a completion handler: "v@?B" gives nothing back and takes a boolean, fn without the block itself. it's kept
-- for good, so one is made when the game loads rather than for each call
local blocks = {}
local run = ffi.callback(0, function(block)
  local found = blocks[block]
  if found then return found[1], function(_, ...) return found[2](...) end end
end)
function objc.block(types, fn)
  -- Block_layout: a global one (1 << 28), which nothing copies or frees, whose descriptor has its types (1 << 30)
  local descriptor = ffi.keep(("i8i8i8i8"):pack(0, 32, ffi.keep(types .. "\0"), 0))
  local block = ffi.keep(("i8i4i4i8i8"):pack(ffi.symbol("_NSConcreteGlobalBlock"), 1 << 28 | 1 << 30, 0, run, descriptor))
  blocks[block] = { types, fn }
  return block
end

-- the one object of a class made here, name, answering methods: { ["sheetDidDismiss:"] = { "v@:@", fn } }, fn without the
-- object and the selector. a class outlives a reload, one of the lua state before answers nothing
local delegates = {}
local reply = ffi.callback(1, function(self, sel)
  local found = delegates[self] and delegates[self][sel]
  if found then return found[1], function(_, _, ...) return found[2](...) end end
end)
function objc.delegate(name, answers)
  local class, known = getClass(name), {}
  local new = class == 0
  if new then class = newClass(getClass("NSObject"), name, 0) end
  for method, answer in pairs(answers) do
    known[selector(method)] = answer
    addMethod(class, selector(method), reply, answer[1])
  end
  if new then addClass(class) end
  local delegate = objc[name]:new()
  delegates[delegate.address], known.delegate = known, delegate
  return delegate
end
