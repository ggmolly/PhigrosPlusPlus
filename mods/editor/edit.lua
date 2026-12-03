-- the gestures of the lane as ops, the same as web/src/editor/edit.ts: the same input gives the same ops, in order

local model = require("model")
local TPB, CHILDREN, newId = model.TPB, model.CHILDREN, model.newId

local M = {}

-- a hold lasts at least one official tick (1/32 beat), a new one a quarter beat
M.HOLD_MIN = TPB // 32
local HOLD = TPB // 4

-- x is kept to 4 places: moved and mirrored notes would gather float noise
local function fixX(x)
  local v = math.floor(x * 1e4 + 0.5) / 1e4
  return math.tointeger(v) or v
end

local function isNote(v) return v.beat ~= nil end
function M.startOf(v) return isNote(v) and v.beat or v.start end
function M.endOf(v) return isNote(v) and v.beat + v.hold or v["end"] end

local function lineOf(doc, id)
  for _, line in ipairs(doc.lines) do
    if line.id == id then return line end
  end
end

-- the notes and events with these ids: { list, line = its line's id, v }
local function items(doc, ids)
  local want, out = {}, {}
  for _, id in ipairs(ids) do want[id] = true end
  for _, line in ipairs(doc.lines) do
    for _, list in ipairs(CHILDREN) do
      for _, v in ipairs(line[list]) do
        if want[v.id] then out[#out + 1] = { list = list, line = line.id, v = v } end
      end
    end
  end
  return out
end

local function notesOf(doc, ids)
  local out = {}
  for _, i in ipairs(items(doc, ids)) do
    if isNote(i.v) then out[#out + 1] = i.v end
  end
  return out
end

-- a set for each field of patch ({ k1, v1, k2, v2... }, in order) that changes
local function sets(o, patch, ops)
  ops = ops or {}
  for i = 1, #patch, 2 do
    if o[patch[i]] ~= patch[i + 1] then ops[#ops + 1] = { op = "set", id = o.id, k = patch[i], v = patch[i + 1] } end
  end
  return ops
end

-- notes on one tick and side are on one spot when their x are about the same
local function sameSpot(a, b) return a.beat == b.beat and a.above == b.above and math.abs(a.x - b.x) < 1e-3 end

-- deletes the notes of a line where `landing` notes are going
local function cleared(line, landing, ops)
  for _, old in ipairs(line.notes) do
    for _, n in ipairs(landing) do
      if sameSpot(old, n) then
        ops[#ops + 1] = { op = "del", id = old.id }
        break
      end
    end
  end
  return ops
end

-- notes ------------------------------------------------------------------------------------------------------------

-- a note of speed 1 ({ type, beat, x, above, hold?, id? }): one already on its spot is deleted
function M.placeNote(doc, lineId, at)
  local note = { id = at.id or newId(), type = at.type, beat = at.beat, x = at.x, above = at.above,
    hold = at.type == 3 and math.max(M.HOLD_MIN, at.hold or 0) or 0, speed = 1 }
  local ops = cleared(lineOf(doc, lineId), { note }, {})
  ops[#ops + 1] = { op = "put", list = "notes", ["in"] = lineId, v = note }
  return ops
end

function M.setHold(doc, id, hold)
  local ops = {}
  for _, n in ipairs(notesOf(doc, { id })) do sets(n, { "hold", math.max(M.HOLD_MIN, hold) }, ops) end
  return ops
end

-- moves notes in time, what starts at or after tick 0 never before it, and across by dx
function M.move(doc, ids, dTick, dx)
  local list, first = items(doc, ids), math.huge
  for _, i in ipairs(list) do
    if M.startOf(i.v) >= 0 then first = math.min(first, M.startOf(i.v)) end
  end
  local d, ops = math.max(dTick, -first), {}
  for _, i in ipairs(list) do
    local v = i.v
    if isNote(v) then sets(v, { "beat", v.beat + d, "x", fixX(v.x + (dx or 0)) }, ops)
    else sets(v, { "start", v.start + d, "end", v["end"] + d }, ops) end
  end
  return ops
end

local function each(doc, ids, patch)
  local ops = {}
  for _, n in ipairs(notesOf(doc, ids)) do sets(n, patch(n), ops) end
  return ops
end

function M.flipSide(doc, ids) return each(doc, ids, function(n) return { "above", not n.above } end) end
function M.mirror(doc, ids) return each(doc, ids, function(n) return { "x", fixX(-n.x) } end) end
function M.setSpeed(doc, ids, speed) return each(doc, ids, function() return { "speed", speed } end) end
-- a hold needs a length, the others none
function M.setType(doc, ids, type)
  return each(doc, ids, function(n) return { "type", type, "hold", type == 3 and math.max(n.hold, HOLD) or 0 } end)
end

-- both kinds ---------------------------------------------------------------------------------------------------------

function M.remove(doc, ids)
  local ops = {}
  for i, item in ipairs(items(doc, ids)) do ops[i] = { op = "del", id = item.v.id } end
  return ops
end

function M.copy(doc, ids)
  local list, origin = items(doc, ids), math.huge
  for _, i in ipairs(list) do origin = math.min(origin, M.startOf(i.v)) end
  return { origin = origin, items = list }
end

local function later(v, d)
  local o = {}
  for k, x in pairs(v) do o[k] = x end
  if isNote(v) then o.beat = v.beat + d else o.start, o["end"] = v.start + d, v["end"] + d end
  return o
end

-- pastes a clip at a tick: a clip from one line goes to lineId, else each object to its own line. returns the ops
-- and the ids made
function M.paste(doc, clip, tick, lineId)
  local lines, from = {}, {}
  for _, l in ipairs(doc.lines) do lines[l.id] = l end
  for _, i in ipairs(clip.items) do from[i.line] = true end
  local one = next(from) ~= nil and next(from, next(from)) == nil
  local made, landing, order = {}, {}, {}
  for _, i in ipairs(clip.items) do
    local to = lines[one and lineId or i.line]
    if to then
      local v = later(i.v, tick - clip.origin)
      v.id = newId()
      made[#made + 1] = { list = i.list, to = to, v = v }
      if i.list == "notes" then
        if not landing[to] then landing[to], order[#order + 1] = {}, to end
        table.insert(landing[to], v)
      end
    end
  end
  local ops, ids = {}, {}
  for _, line in ipairs(order) do cleared(line, landing[line], ops) end
  for k, m in ipairs(made) do
    ops[#ops + 1] = { op = "put", list = m.list, ["in"] = m.to.id, v = m.v }
    ids[k] = m.v.id
  end
  return ops, ids
end

-- the notes touching a box, its ranges in order
function M.notesIn(line, t0, t1, x0, x1)
  local ids = {}
  for _, n in ipairs(line.notes) do
    if n.beat <= t1 and M.endOf(n) >= t0 and n.x >= x0 and n.x <= x1 then ids[#ids + 1] = n.id end
  end
  return ids
end

function M.addLine(doc)
  local id = newId()
  local last = doc.lines[#doc.lines]
  return { { op = "put", list = "lines", v = { id = id, z = (last and last.z or -1) + 1 } } }, id
end

return M
