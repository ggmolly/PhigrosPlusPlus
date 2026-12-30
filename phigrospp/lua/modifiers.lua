-- modifiers: what a song can be played with to make it easier, harder or different, like osu!'s mods. a play with some
-- (Sudden Death and Perfect aside, see ranked) is no record of the game's: it's recorded and sent to phigros.tools,
-- which judges its replay again with the same rules (coo's, phigrospp.rules here and the site's wasm there), and the
-- save never hears of it. here is what they look like, the player's picks and the ones of the play going on.
-- mods/modifiers.lua is what each does to the game

local ui, rules = phigrospp.ui, phigrospp.rules
local COLOURS = { { 0.7, 1, 0.4, 1 }, { 1, 0.4, 0.4, 1 }, { 0.55, 0.4, 1, 1 } } -- osu!'s, by kind: easier, harder, other
local M = 0xFFFFFFFF
local UNRANKED = 32 | 16384 -- SD and PF

-- rules.list's bit: the modifier in a replay's mods (osu!'s values), percent: what it makes of the score. here are its
-- looks: excludes: the bit of the one it can't go with, icon: its glyph, stroked in a 24 by 24 box
local LOOKS = {
  EZ = { 16, [[<path d="M9 7 4 12l5 5M15 7l5 5-5 5M10 12h4"/>]] },
  HR = { 2, [[<path d="M4 7l5 5-5 5M20 7l-5 5 5 5M12 9v6"/>]] },
  HT = { 512, [[<path d="M7 5v14M11 6l8 6-8 6z"/>]] },
  NC = { 256, [[<path d="M4 7l5 5-5 5M11 7l5 5-5 5M20 7v10"/>]] },
  HD = { 0, [[<path d="M2 12s3.6-6 10-6 10 6 10 6-3.6 6-10 6S2 12 2 12M9.5 12a2.5 2.5 0 1 0 5 0a2.5 2.5 0 1 0-5 0M4 4l16 16"/>]] },
  FL = { 0, [[<path d="M2 12h20M12 8V4M12 20v-4M6 8 4.5 5.5M18 8l1.5-2.5M6 16l-1.5 2.5M18 16l1.5 2.5"/>]] },
  SD = { 16384, [[<path d="M13 2 4 14h7l-1 8 9-12h-7z"/>]] },
  PF = { 32, [[<path d="M6 12a6 6 0 1 0 12 0a6 6 0 1 0-12 0M12 3v18"/>]] },
  RD = { 0, [[<path d="M3 7h4l10 10h4M3 17h4l10-10h4M18 4l3 3-3 3M18 14l3 3-3 3"/>]] },
}
local LIST = rules.list
for _, m in ipairs(LIST) do m.colour, m.excludes, m.icon = COLOURS[m.kind + 1], LOOKS[m.id][1], LOOKS[m.id][2] end

local picks = 0 -- what the player picked, until the game closes
local mods, seed = 0, 0 -- the play's, from the song list's Play to the song list again
local plate

phigrospp.modifiers = {
  list = LIST,
  random = rules.random,
  lanes = rules.lanes,
  -- the modifiers the player picked as their bits, which the next song started from the song list plays with. given
  -- some, they're picked instead
  pick = function(mask)
    picks = mask and assert(math.tointeger(mask), "the modifiers are an integer") or picks
    return picks
  end,
  -- the modifiers of the song loading, played or on its result screen, and its seed: a watched replay's are its own
  play = function() return mods, seed end,
  -- whether a chart of the game plays with modifiers: one with effects of its own doesn't (see the hook below)
  fits = function(id, difficulty)
    local info = CS.GameInformation.main:GetSongInformation(id)
    if not info then return end -- a custom chart deleted over its song list is still picked there
    for i = 0, #info.levels - 1 do
      if info.levels[i] == difficulty then return info.levelMods._items[i].levelMods._size == 0 end
    end
  end,
  -- what the song list's Play starts: the replay it watches if any (or what a play is given: { mods =, seed = }), else
  -- the picks. Random without a seed gets one that shuffles
  start = function(header)
    mods, seed = header and header.mods or picks, header and header.seed or 0
    if header and header.seed or mods & 2097152 == 0 then return end
    repeat
      seed = math.random(1, M)
    until table.concat(rules.lanes(seed)) ~= "01234"
  end,
  -- the score a play counts for with its modifiers. the grade stays the score's
  total = rules.total,
  -- the ones a play ranks with: Sudden Death and Perfect change neither the chart nor the score, so a play with only
  -- them counts as one without, in the save and on phigros.tools
  ranked = function(mask) return mask & ~UNRANKED end,
  -- what they make of a score, as it's shown: ×1.19
  multiplier = function(mask)
    local num, den = rules.ratio(mask)
    return ("×%.2f"):format(num / den)
  end,
  -- their short names: "HR HD"
  names = function(mask)
    local names = {}
    for _, m in ipairs(LIST) do
      if mask & m.bit ~= 0 then names[#names + 1] = m.id end
    end
    return table.concat(names, " ")
  end,
  -- the modifiers' plates in a row under parent, each `size` wide, placed like ui.place does: its RectTransform
  strip = function(parent, mask, pos, size, pivot)
    -- a square with round corners
    plate = plate or phigrospp.sprite(48, function(x, y)
      local dx, dy = math.max(math.abs(x) - 16, 0), math.max(math.abs(y) - 16, 0)
      return math.sqrt(dx * dx + dy * dy) - 8
    end)
    local row, n = ui.rect(parent, "phigrospp-modifiers", pos, { 0, size }, { 0, 0, 0, 0 }, pivot), 0
    for _, m in ipairs(LIST) do
      if mask & m.bit ~= 0 then
        local back = ui.rect(row.transform, m.id, { n * size * 1.15, 0 }, { size, size }, m.colour, { 0, 0 })
        local glyph = ui.rect(back.transform, "Glyph", { size / 2, size / 2 }, { size * 0.8, size * 0.8 }, ui.colours.dark, { 0.5, 0.5 })
        back.sprite, glyph.sprite, n = plate, ui.icon(m.icon), n + 1
        -- a canvas a camera draws only shows its own layer
        back.gameObject.layer, glyph.gameObject.layer = parent.gameObject.layer, parent.gameObject.layer
      end
    end
    row.gameObject.layer = parent.gameObject.layer
    row.transform.sizeDelta = { math.max(0, n * size * 1.15 - size * 0.15), size }
    return row.transform
  end,
}

on("scene", function(name)
  if name == "SongSelector" or name == "Chapter8SelectMusic" then mods, seed = 0, 0 end
end)

-- a song with effects of its own saves from inside them (its unlocks), which a play with modifiers must never do:
-- it plays without
hook(CS.LevelControl, "Awake", {
  before = function()
    if CS.GameInformation.main.levelStartInfo.levelMods._size > 0 then mods, seed = 0, 0 end
  end,
})

