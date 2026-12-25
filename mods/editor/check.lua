-- what is wrong with the project before it's published, as the Check tab of phigros.tools' editor tells it: a tile a
-- kind, then the places it's at, each selecting the notes or events at fault and moving the song there

local kit = phigrospp.ui
local editor, Sh, Ev = phigrospp.editor, require("sheets"), require("events")
local TPB = editor.TPB

local PAGE = 15 -- the places a dialog has room for, the others behind a tile

-- by editor.verify's kinds: a tile's label and what it means. a missing cover (noCover) isn't told, the project's is a
-- file of its folder the document knows nothing of
local KINDS = {
  shortHold = { "Holds too short", "These holds are shorter than one official tick (1/32 of a beat)." },
  duplicate = { "Duplicate notes", "These notes sit on the same beat, side and place as another note." },
  pastEnd = { "Past the song's end", "These notes and events go past the end of the song." },
  beforeStart = { "Before the start", "These notes come before the start of the chart and are lost in the game." },
  offGrid = { "Off the beat grid", "These notes are on no beat division up to 1/32." },
  drifts = { "Moved by over 10 ms", "These notes move by more than 10 ms when the chart is made for the game." },
  overlap = { "Overlapping events", "These events overlap another event of the same track." },
  backwards = { "Backwards events", "These events end before they start." },
  badBpm = { "BPM of zero or less", "These tempo points have a BPM of zero or less." },
  sameBeatBpm = { "BPMs on one beat", "These tempo points are on the same beat." },
  tooManyLines = { "Over 100 lines", "A chart has at most 100 lines, and these come after the 100th." },
  missingFile = { "Missing files", "These name a file the project doesn't have." },
  unknownShader = { "Unknown shaders",
    "These effects use a shader that is neither a preset nor a file of the project." },
  parentLoop = { "Lines in a loop", "These lines move with each other in a loop." },
  noTitle = { "No title", "The song has no title, which Details sets in My charts." },
  noComposer = { "No composer", "The song has no composer, which Details sets in My charts." },
  noCharter = { "No charter", "The song has no charter, which Details sets in My charts." },
  noAudio = { "No audio", "The song has no audio, which the editor of phigros.tools sets." },
}

-- the lines, tempo points, effects and videos of the project by id, each a place to go to
local function things(doc)
  local by = {}
  for i, l in ipairs(doc.lines) do by[l.id] = { label = ("Line %d"):format(i), ids = {}, line = l.id, of = l } end
  for _, b in ipairs(doc.bpm) do by[b.id] = { label = ("%g BPM"):format(b.bpm), ids = {}, tick = b.beat } end
  for _, e in ipairs(doc.effects) do by[e.id] = { label = e.shader, ids = {}, tick = e.start } end
  for _, v in ipairs(doc.videos) do by[v.id] = { label = v.file, ids = {}, tick = v.beat } end
  return by
end

local function counted(n, what) return ("%d %s%s"):format(n, what, n == 1 and "" or "s") end

-- where the issues of a kind are: the screen shows the notes or one layer of events at a time, so what a line has at
-- fault is a place for its notes and one a layer
local function places(doc, issues)
  local list, at, by = {}, {}, things(doc)
  local function place(key, made)
    if not at[key] then at[key], list[#list + 1] = made, made end
    return at[key]
  end
  for _, issue in ipairs(issues) do
    local line, notes, events = by[issue.line], {}, {}
    if line then
      for _, n in ipairs(line.of.notes) do notes[n.id] = n end
      events = Ev.index(line.of)
    end
    for _, id in ipairs(issue.ids) do
      local note, event = notes[id], events[id]
      if by[id] then
        local p = place(id, by[id])
        p.note = p.tick and ("beat %g"):format(p.tick / TPB)
      else
        local layer = event and Sh.value(event.e, "layer")
        local p = place(("%s %s"):format(issue.line, note and "notes" or layer), { label = line.label, ids = {},
          line = issue.line, count = 0, tick = math.huge, mode = note and "notes" or event and "events", layer = layer })
        p.count = p.count + 1
        if p.mode then
          p.ids[p.count], p.tick = id, math.min(p.tick, note and note.beat or event.e.start)
          p.note = counted(p.count, note and "note" or "event") .. (layer and layer > 0 and ", layer " .. layer or "")
        else
          -- an event of a track only the browser shows
          p.tick, p.note = issue.tick, p.count .. " on phigros.tools"
        end
      end
    end
  end
  return list
end

local function pick(kind, list, from)
  local options = {}
  for i = from, math.min(#list, from + PAGE - 1) do
    options[#options + 1] = { list[i].label, list[i], note = list[i].note }
  end
  local left = #list - from - PAGE + 1
  if left > 0 then options[#options + 1] = { "More", "more", note = left .. " left" } end
  local chosen = Sh.pick(KINDS[kind][1], options, math.min(#options, 4), KINDS[kind][2])
  if chosen == "more" then return pick(kind, list, from + PAGE) end
  return chosen
end

local function go(ed, p)
  if p.mode then ed.mode, ed.layer, ed.tool = p.mode, p.layer or ed.layer, "Pointer" end
  ed.s.select(p.ids, p.line)
  if p.tick then
    ed.link.transport({ playing = false, at = editor.secOf(ed.marks, p.tick) })
  end
end

-- back to the kinds from the places of one, until the player goes to a place or closes them
return function(ed)
  local kinds, by = {}, {}
  -- the length is the chart's, the check takes the song's
  for _, issue in ipairs(editor.verify(ed.doc, ed.length + ed.doc.offset)) do
    local kind = issue.kind
    if KINDS[kind] then
      if not by[kind] then by[kind], kinds[#kinds + 1] = { count = 0 }, kind end
      table.insert(by[kind], issue)
      by[kind].count = by[kind].count + #issue.ids
    end
  end
  if #kinds == 0 then
    return kit.confirm({ title = "Check", message = "The chart has nothing to report.", yes = "OK", no = false })
  end
  local options = {}
  for i, kind in ipairs(kinds) do
    local count = by[kind].count
    options[i] = { KINDS[kind][1], kind, note = count > 0 and counted(count, "item") or nil }
  end
  while true do
    local kind = Sh.pick("Check", options)
    if not kind then return end
    if by[kind].count == 0 then
      kit.confirm({ title = KINDS[kind][1], message = KINDS[kind][2], yes = "OK", no = false })
    else
      local place = pick(kind, places(ed.doc, by[kind]), 1)
      if place then return go(ed, place) end
    end
  end
end
