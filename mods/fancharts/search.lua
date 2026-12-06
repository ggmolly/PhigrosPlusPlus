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
local PAGES, FILLS = 4, 5 -- a site's pages read at a time for rows, and how many times in a row for none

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
-- and `down` names the sites that couldn't be reached. have is what the library has
function S.search(filters, have)
  local sort, wanted = S.SORTS[filters.sort][2], S.SOURCES[filters.source]:lower()
  -- the sites are asked for a sort and a division by their names
  local f = setmetatable({ sort = sort, division = S.DIVISIONS[filters.division]:lower() }, { __index = filters })
  local feed, streams = { more = true, down = {} }, {}
  for site, source in pairs(L.SITES) do
    if f.show ~= 2 and (wanted == "both" or wanted == site) then
      streams[#streams + 1] = { source = source, rows = {}, page = 0, more = true, empty = 0 }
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

  -- reads a site until it gives rows, a few pages at most: its filters may let few of its charts through
  local function fill(s)
    local copies = #streams == 2 and s.source.site == "phira" and known()
    for _ = 1, PAGES do
      local entries, more = s.source.page(f, s.page + 1)
      if not entries then
        s.more, feed.down[#feed.down + 1] = false, s.source.name
        return
      end
      s.page, s.more = s.page + 1, more
      for _, e in ipairs(entries) do
        if (not s.source.loose or fits(e, f)) and (f.show ~= 3 or not have[e.key]) and not (copies and copies[twin(e)]) then
          s.rows[#s.rows + 1] = e
        end
      end
      if s.rows[1] or not s.more then break end
    end
    s.empty = s.rows[1] and 0 or s.empty + 1
    if s.empty == FILLS then s.more = false end
  end

  -- the next row comes from the site whose first one sorts first, so each has rows or nothing left before it's picked
  function feed.next()
    local rows = table.move(mine, 1, #mine, 1, {})
    mine = {}
    repeat
      local reading, best = {}, nil
      for _, s in ipairs(streams) do
        if not s.rows[1] and s.more then reading[#reading + 1] = function() fill(s) end end
      end
      together(reading)
      feed.more = false
      for _, s in ipairs(streams) do
        feed.more = feed.more or s.more or s.rows[1] ~= nil
        if s.rows[1] and (not best or BEFORE[sort](s.rows[1], best.rows[1])) then best = s end
      end
      if best then rows[#rows + 1] = table.remove(best.rows, 1) end
    until #rows >= ROWS or not feed.more
    return rows
  end
  return feed
end

return S
