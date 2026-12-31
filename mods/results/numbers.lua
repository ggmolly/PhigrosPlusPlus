-- the numbers of a play from its hits in judged order: { note, judgement, offset (ms), timing, t, x from 0 to 1 }
-- offset and timing are nil unless a tap or a hold's head was hit. phigros.tools shows the same, neither changes alone

local STEP = 4 -- ms in a bar of the histogram, as offsetBins of web/src/touches.ts
local HELD = 3 -- seconds the best notes per second are held for
local SECTION = 10 -- seconds of the worst section
local LOST = { perfect = 0, good = 7, bad = 20, miss = 20 } -- what a judgement takes off the accuracy, in 20ths of a note

local function group() return { n = 0, lost = 0, sum = 0, timed = 0 } end

local function count(g, hit)
  g.n, g.lost = g.n + 1, g.lost + LOST[hit.judgement]
  if hit.timing then g.sum, g.timed = g.sum + hit.offset, g.timed + 1 end
end

-- a group's accuracy from 0 to 1 and its mean offset, nil without any note
local function close(g)
  g.accuracy = g.n > 0 and 1 - g.lost / 20 / g.n or nil
  g.mean = g.timed > 0 and g.sum / g.timed or nil
  return g
end

-- the sum of value(note) over each `seconds` starting at a note, given to each(sum, note)
local function windows(notes, seconds, value, each)
  local last, sum = 0, 0
  for _, note in ipairs(notes) do
    while notes[last + 1] and notes[last + 1].t < note.t + seconds do
      last = last + 1
      sum = sum + value(notes[last])
    end
    each(sum, note)
    sum = sum - value(note)
  end
end

return function(hits)
  local p = { bins = {}, kinds = { tap = group(), drag = group(), hold = group(), flick = group() }, left = group(),
    right = group(), streak = 0, held = 0, STEP = STEP, SECTION = SECTION }
  local all, streak, timing, squares = group(), 0, 0, 0
  for _, hit in ipairs(hits) do
    count(all, hit)
    count(p.kinds[hit.note], hit)
    if hit.x then count(hit.x < 0.5 and p.left or p.right, hit) end
    streak = hit.judgement == "perfect" and streak + 1 or 0
    p.streak = math.max(p.streak, streak)
    if hit.timing then
      timing = timing + hit.timing
      local at = math.floor(hit.offset / STEP) -- bin i goes from i to i + 1 steps
      local bin = p.bins[at] or { perfect = 0, good = 0, bad = 0 }
      p.bins[at], bin[hit.judgement] = bin, bin[hit.judgement] + 1
    end
  end
  for _, g in ipairs({ all, p.left, p.right, p.kinds.tap, p.kinds.drag, p.kinds.hold, p.kinds.flick }) do close(g) end
  p.timed, p.mean = all.timed, all.mean
  if p.mean then
    for _, hit in ipairs(hits) do
      if hit.timing then squares = squares + (hit.offset - p.mean) ^ 2 end
    end
    p.deviation, p.timing = math.sqrt(squares / p.timed), timing / p.timed
  end

  local notes = table.move(hits, 1, #hits, 1, {})
  table.sort(notes, function(a, b) return a.t < b.t end)
  -- one bad or miss outweighs any number of notes, so a window holding one is never the best
  windows(notes, HELD, function(note) return LOST[note.judgement] < 20 and 1 or -#notes end, function(n)
    p.held = math.max(p.held, n / HELD)
  end)
  windows(notes, SECTION, function(note) return LOST[note.judgement] end, function(lost, note)
    if lost > (p.worst and p.worst.lost or 0) and LOST[note.judgement] > 0 then p.worst = { from = note.t, lost = lost } end
  end)
  if p.worst then p.worst.lost = p.worst.lost / 20 / #hits end
  return p
end
