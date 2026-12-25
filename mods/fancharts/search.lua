-- one list out of the sites' own: each is read a page at a time as the list needs more, both at once, and their
-- rows are merged on what the list is sorted by. a chart both sites have is listed once, as PhiZone's

local L = require("library")

local S = {}
-- a sort's name, what the sites call it here, and the site it's only known to
S.SORTS = { { "Newest", "newest" }, { "Best rated", "rated" }, { "Hardest", "hardest" }, { "Easiest", "easiest" },
  { "Most played", "played", "phizone" }, { "Most liked", "liked", "phizone" } }
S.SOURCES = { "Both", "PhiZone", "Phira" }
S.SHOWS = { "All", "Downloaded", "Not downloaded" }
S.LEVELS = { "EZ", "HD", "IN", "AT", "SP" }
S.DIVISIONS = { "Regular", "Troll", "Plain", "Visual" } -- Phira's, every PhiZone chart is a regular one
local ROWS = 20 -- given at a time
-- a site's pages read at a time for rows, how many times in a row for none before the search stops, and the pages
-- tried at once to find where a range of difficulty starts
local PAGES, FILLS, PROBES = 4, 5, 6

-- whether a comes before b in a sort: both sites date in UTC to the second, the same way
local BEFORE = {
  newest = function(a, b) return a.date:sub(1, 19) > b.date:sub(1, 19) end,
  rated = function(a, b) return a.rating > b.rating end,
  hardest = function(a, b) return a.difficulty > b.difficulty end,
  easiest = function(a, b) return a.difficulty < b.difficulty end,
}

-- a text as it's compared: no case, space or punctuation
local function fold(text) return (text:lower():gsub("[%s%p]", "")) end

-- what two sites' copies of a chart share
local function twin(e) return ("%s\0%s\0%s"):format(fold(e.title), fold(e.charter), e.level) end

-- whether the filters a site can't be asked for let a chart through
local function fits(e, f)
  if f.charter ~= "" and not fold(e.charter):find(fold(f.charter), 1, true) then return false end
  if next(f.levels) and not f.levels[e.level] then return false end
  if (e.division or "regular") ~= f.division then return false end
  return (not f.min or e.difficulty >= f.min) and (not f.max or e.difficulty <= f.max)
end

-- runs functions as coroutines and comes back once all of them ended
local function together(fns)
  local left, back = #fns, nil
  for _, fn in ipairs(fns) do
    coroutine.wrap(function()
      fn()
      left = left - 1
      if left == 0 and back then back() end
    end)()
  end
  if left > 0 then phigrospp.wait(function(resume) back = resume end) end
end

-- every chart of PhiZone by what a copy of it shares, read once: it has a few hundred
local twins
local function known()
  if twins then return twins end
  local all, page, more = {}, 1, true
  while more do
    local entries
    entries, more = L.SITES.phizone.page({ sort = "newest", levels = {}, title = "", charter = "" }, page, 200)
    if not entries then return {} end
    for _, e in ipairs(entries) do all[twin(e)] = true end
    page = page + 1
  end
  twins = all
  return all
end

-- a search with the filters: next() gives its next rows from a coroutine, `more` says whether others may follow
-- and `down` names the sites that couldn't be reached. `stopped` is how many charts were read when too many in a row
-- had nothing to show, next(true) then reads further. have is what the library has, a search live() is false for
-- asks the sites for nothing more
function S.search(filters, have, live)
  local sort, wanted = S.SORTS[filters.sort][2], S.SOURCES[filters.source]:lower()
  -- a copy, the player may change the filters while the sites are read, which know a sort and a division by their names
  local f, levels = {}, {}
  for key, value in pairs(filters) do f[key] = value end
  for level in pairs(filters.levels) do levels[level] = true end
  f.levels, f.sort, f.division = levels, sort, S.DIVISIONS[filters.division]:lower()
  local feed, streams = { more = true, down = {} }, {}
  for site, source in pairs(L.SITES) do
    if f.show ~= 2 and (wanted == "both" or wanted == site) then
      streams[#streams + 1] = { source = source, rows = {}, page = 0, more = true, empty = 0, read = 0 }
    end
  end
  -- the downloaded charts need no site
  local mine = {}
  for _, e in pairs(f.show == 2 and have or {}) do
    if (wanted == "both" or wanted == e.site) and fits(e, f) and fold(e.title):find(fold(f.title), 1, true) then
      mine[#mine + 1] = e
    end
  end
  table.sort(mine, BEFORE[sort] or BEFORE.newest)

  -- where the range of difficulty starts and ends in a sort by it
  local start, stop
  if sort == "easiest" then start, stop = f.min, f.max elseif sort == "hardest" then start, stop = f.max, f.min end
  local function early(entries)
    return start and entries[1] and BEFORE[sort](entries[#entries], { difficulty = start })
  end
  local function late(entries) return stop and entries[1] and BEFORE[sort]({ difficulty = stop }, entries[#entries]) end

  -- the last page before the range, between a page known to be before it (low) and one known not to be (high).
  -- nothing when the site can't be reached
  local function seek(source, low, high)
    local lost
    while high - low > 1 and not lost do
      local probes, step = {}, math.ceil((high - low) / (PROBES + 1))
      for page = low + step, high - 1, step do
        probes[#probes + 1] = function()
          local entries = source.page(f, page)
          if not entries then lost = true
          elseif early(entries) then low = math.max(low, page)
          else high = math.min(high, page) end
        end
      end
      together(probes)
    end
    return not lost and low or nil
  end

  -- reads a site until it gives rows, a few pages at most: its filters may let few of its charts through
  local function fill(s)
    local copies = #streams == 2 and s.source.site == "phira" and known()
    for _ = 1, PAGES do
      if not live() then
        s.more = false
        return
      end
      local page = s.page + 1
      local entries, more, pages = s.source.page(f, page)
      if pages and early(entries) then
        page = seek(s.source, page, pages + 1)
        more = page and page < pages
      end
      if not entries or not page then
        s.more, feed.down[#feed.down + 1] = false, s.source.name
        return
      end
      s.page, s.more, s.read = page, more and not late(entries), s.read + #entries
      for _, e in ipairs(entries) do
        if (not s.source.loose or fits(e, f)) and (f.show ~= 3 or not have[e.key])
          and not (copies and copies[twin(e)]) then
          s.rows[#s.rows + 1] = e
        end
      end
      if s.rows[1] or not s.more then break end
    end
    s.empty = s.rows[1] and 0 or s.empty + 1
  end

  -- the next row comes from the site whose first one sorts first, so each has rows or nothing left before it's picked.
  -- rows already there are given before a site is read again: a rare filter shows them as they're found
  function feed.next(further)
    local rows = table.move(mine, 1, #mine, 1, {})
    mine = {}
    for _, s in ipairs(further and streams or {}) do s.empty = 0 end
    repeat
      local reading, best = {}, nil
      for _, s in ipairs(streams) do
        if not s.rows[1] and s.more and s.empty < FILLS then reading[#reading + 1] = function() fill(s) end end
      end
      if rows[1] and reading[1] then break end
      together(reading)
      feed.more, feed.stopped = false, nil
      for _, s in ipairs(streams) do
        local tired = s.more and s.empty == FILLS
        feed.more = feed.more or s.more and not tired or s.rows[1] ~= nil
        if tired then feed.stopped = (feed.stopped or 0) + s.read end
        if s.rows[1] and (not best or BEFORE[sort](s.rows[1], best.rows[1])) then best = s end
      end
      if best then rows[#rows + 1] = table.remove(best.rows, 1) end
    until #rows >= ROWS or not feed.more
    return rows
  end
  return feed
end

return S
