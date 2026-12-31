-- the room's scores on the left of the screen, best first: over the song, then on dark bars over the result screen's
-- picture. a player passing another slides to their place

local UE = CS.UnityEngine
local kit = phigrospp.ui
local LEFT, TOP, STEP = 36, 700, 44 -- the first row's place, and from a row to the next
local WIDE, HIGH, PAD = 640, 38, 28 -- a row's bar, and its text's room on each side

local B = {}
local canvas, font, backed
local rows = {} -- by player id: { root =, text =, y = where it is, to = where it goes }

-- result: over the result screen, under the game's own popups and the mods' pages
function B.open(result)
  canvas, rows, backed = kit.screen("phigrospp-room-scores", result and 40 or 32000), {}, result
  font = result and UE.Object.FindObjectOfType(CS.LevelOverControl).songsName.font or kit.scoreFont()
end

function B.shown() return il2cpp.alive(canvas) end

local function make(y)
  local root = kit.group(canvas, "phigrospp-room-score")
  root.anchoredPosition = { LEFT, y }
  if backed then kit.bar(root, "phigrospp-room-score-bar", { 0, HIGH / 2 }, { WIDE, HIGH }, { 0, 0, 0, 0.6 }) end
  local text = kit.text(root, "phigrospp-room-score-text", font, { backed and PAD or 0, 0 }, { WIDE - 2 * PAD, HIGH }, 28, 3) -- MiddleLeft
  text.horizontalOverflow, text.verticalOverflow, text.supportRichText = 0, 0, false -- Wrap, Truncate
  return { root = root, text = text, y = y }
end

-- list is best first, each { id =, name =, accuracy =, score =, colour = }
function B.show(list)
  local before = rows
  rows = {}
  for i, p in ipairs(list) do
    local to = TOP - (i - 1) * STEP
    local row = before[p.id] or make(to)
    rows[p.id], before[p.id], row.to = row, nil, to
    row.text.text = ("%d  %.2f%%  %07d  %s"):format(i, p.accuracy, p.score, p.name)
    row.text.color = p.colour
  end
  for _, row in pairs(before) do UE.Object.Destroy(row.root.gameObject) end
end

on("update", function()
  for _, row in pairs(rows) do
    if row.y ~= row.to and il2cpp.alive(row.root) then
      local left = (row.to - row.y) * 0.8 ^ (UE.Time.unscaledDeltaTime * 60) -- a fifth of the way per 60 Hz frame
      row.y = math.abs(left) < 0.5 and row.to or row.to - left
      row.root.anchoredPosition = { LEFT, row.y }
    end
  end
end)

return B
