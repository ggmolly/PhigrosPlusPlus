-- the editor's document, the same as web/src/editor/project.ts and time.ts: a project is plain tables, as the json the
-- browser sends. both sides apply the same ops and must get the same document, in the same order

local M = {}
local newList = phigrospp.json.list -- an empty list stays one in json

-- ticks per beat: 2^5 * 3^2 * 5 * 7, one official tick (1/32 beat) is 315
M.TPB = 10080
M.TRACKS = { "x", "y", "rotate", "alpha", "speed" }
-- a track's value when it has no event
M.BLANK = { x = 0.5, y = 0.5, rotate = 0, alpha = 1, speed = 1 }
M.CHILDREN = { "notes", "x", "y", "rotate", "alpha", "speed" }
M.META = { title = "", composer = "", charter = "", illustrator = "", level = "IN", difficulty = 0, bar = 4 }

-- ids -------------------------------------------------------------------------------------------------------------

local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"

local function base36(n)
  local text = ""
  repeat
    local digit = n % 36 + 1
    text, n = DIGITS:sub(digit, digit) .. text, n // 36
  until n == 0
  return text
end

local session = ""
for _ = 1, 4 do session = session .. base36(math.random(0, 35)) end
local count = 0

-- padded so ids of one session sort in the order they were made
function M.newId()
  count = count + 1
  local text = base36(count - 1)
  return session .. ("0"):rep(4 - #text) .. text
end

-- time ------------------------------------------------------------------------------------------------------------

local TPB = M.TPB

function M.round(x) return math.floor(x + 0.5) end
local round = M.round

-- the last mark at or before v, else the first
local function markAt(marks, key, v)
  local lo, hi = 1, #marks
  while lo < hi do
    local mid = (lo + hi + 1) // 2
    if marks[mid][key] <= v then lo = mid else hi = mid - 1 end
  end
  return marks[lo]
end

function M.secOf(marks, tick)
  local m = markAt(marks, "tick", tick)
  return m.sec + ((tick - m.tick) * 60) / (TPB * m.bpm)
end

-- the marks of a sorted bpm list ({ beat, bpm } each), the first one starting at tick 0 whatever its beat
function M.tempo(bpm)
  local marks = {}
  for i, b in ipairs(bpm) do
    local tick = i > 1 and b.beat or 0
    marks[i] = { tick = tick, sec = i > 1 and M.secOf(marks, tick) or 0, bpm = b.bpm }
  end
  return marks
end

function M.tickOf(marks, sec)
  local m = markAt(marks, "sec", sec)
  return round(m.tick + ((sec - m.sec) * TPB * m.bpm) / 60)
end

-- the nearest tick on a 1/divisor beat grid
function M.snap(tick, divisor)
  local step = TPB / divisor
  return round(round(tick / step) * step)
end

-- the coarsest beat division tick sits on, 0 if none
function M.gridOf(tick)
  for _, d in ipairs { 1, 2, 3, 4, 6, 8, 12, 16 } do
    if tick % (TPB // d) == 0 then return d end
  end
  return 0
end

-- ops -------------------------------------------------------------------------------------------------------------

local CHILDREN = M.CHILDREN

local function copy(t)
  local o = {}
  for k, v in pairs(t) do o[k] = v end
  return o
end

local function same(a, b)
  for k, v in pairs(a) do
    if b[k] ~= v then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

-- a line without its notes and events
local function head(line)
  local o = copy(line)
  for _, k in ipairs(CHILDREN) do o[k] = nil end
  return o
end
M.head = head

-- a project of nothing, as an id's first snapshot part starts from
function M.empty(id)
  return { v = 1, id = id, meta = copy(M.META), offset = 0, bpm = newList(), lines = newList() }
end

-- lists are kept sorted: lines by z, bpm and notes by beat, events by start, then id
local function before(a, b)
  local x, y = a.z or a.beat or a.start, b.z or b.beat or b.start
  if x ~= y then return x < y end
  return a.id < b.id
end

-- where o is, or would go
local function find(list, o)
  local lo, hi = 1, #list + 1
  while lo < hi do
    local mid = (lo + hi) // 2
    if before(list[mid], o) then lo = mid + 1 else hi = mid end
  end
  return lo
end

local function insert(list, o) table.insert(list, find(list, o), o) end
local function remove(list, o) table.remove(list, find(list, o)) end

-- every id of a doc: { list = "lines" | "bpm" | a child list, in = the line of a child, item }. kept by apply, so a doc
-- changed any other way is out of date
local indexes = setmetatable({}, { __mode = "k" })

local function index(doc)
  local ix = {}
  for _, b in ipairs(doc.bpm) do ix[b.id] = { list = "bpm", item = b } end
  for _, line in ipairs(doc.lines) do
    ix[line.id] = { list = "lines", item = line }
    for _, list in ipairs(CHILDREN) do
      for _, o in ipairs(line[list]) do ix[o.id] = { list = list, ["in"] = line.id, item = o } end
    end
  end
  return ix
end

-- the line an entry is, or is in, as dirty
local function touch(dirty, w)
  local id = w["in"] or w.list == "lines" and w.item.id
  if id then dirty[id] = true end
end

-- the list of the document an entry is in
local function listOf(doc, ix, w) return w["in"] and ix[w["in"]].item[w.list] or doc[w.list] end

local function put(doc, ix, dirty, op)
  local v, list, line = op.v, op.list, op["in"]
  if line and not (ix[line] and ix[line].list == "lines") then return {} end
  local w = ix[v.id]
  local old = w and w.item
  if list == "lines" then
    local item, was = head(v), old and head(old)
    for _, k in ipairs(CHILDREN) do item[k] = old and old[k] or newList() end
    if old then remove(doc.lines, old) end
    insert(doc.lines, item)
    ix[v.id] = { list = "lines", item = item }
    if not (was and same(was, head(item))) then dirty[v.id] = true end
    return { old and { op = "put", list = "lines", v = was } or { op = "del", id = v.id } }
  end
  local item = copy(v)
  local changed = not (w and w.list == list and w["in"] == line and same(old, item))
  if w then remove(listOf(doc, ix, w), old) end
  insert(listOf(doc, ix, { list = list, ["in"] = line }), item)
  ix[v.id] = { list = list, ["in"] = line, item = item }
  if changed then
    if w then touch(dirty, w) end
    touch(dirty, ix[v.id])
  end
  return { old and { op = "put", list = w.list, ["in"] = w["in"], v = old } or { op = "del", id = v.id } }
end

local function del(doc, ix, dirty, op)
  local id = op.id
  local w = ix[id]
  if not w then return {} end
  local o = w.item
  local inv = { { op = "put", list = w.list, ["in"] = w["in"], v = w.list == "lines" and head(o) or o } }
  if w.list == "lines" then
    for _, list in ipairs(CHILDREN) do
      for _, c in ipairs(o[list]) do
        inv[#inv + 1] = { op = "put", list = list, ["in"] = id, v = c }
        ix[c.id] = nil
      end
    end
  end
  remove(listOf(doc, ix, w), o)
  ix[id] = nil
  touch(dirty, w)
  return inv
end

local function set(doc, ix, dirty, op)
  local id, k, v = op.id, op.k, op.v
  local o, w = id == "meta" and doc.meta or id == "root" and doc
  if not o then
    w = ix[id]
    o = w and w.item
  end
  if not o then return {} end
  local inv = { { op = "set", id = id, k = k, v = o[k] } }
  if o[k] ~= v then
    -- its place in the list may depend on the key
    local list = w and listOf(doc, ix, w)
    if w then remove(list, o) end
    o[k] = v
    if w then
      insert(list, o)
      touch(dirty, w)
    end
  end
  return inv
end

-- applies ops in order to doc, in place. returns the ops that give doc back when applied to the result, and the ids of
-- the lines whose content changed (the line itself, its notes or its events). a line put carries only its own fields
function M.apply(doc, ops)
  local ix = indexes[doc]
  if not ix then
    ix = index(doc)
    indexes[doc] = ix
  end
  local invs, dirty = {}, {}
  for i, op in ipairs(ops) do
    invs[i] = (op.op == "put" and put or op.op == "del" and del or set)(doc, ix, dirty, op)
  end
  local inv = newList()
  for i = #invs, 1, -1 do table.move(invs[i], 1, #invs[i], #inv + 1, inv) end
  return inv, dirty
end

return M
