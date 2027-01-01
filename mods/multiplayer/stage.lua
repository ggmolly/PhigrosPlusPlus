-- what covers a 1v1's room for a moment: the coin saying who goes first as a match begins, and the songs adding up to
-- the winner as it ends. a tap skips it

local UE = CS.UnityEngine
local kit = phigrospp.ui
local C = kit.colours
local WHITE, DIM, FAINT, GOLD, DARK = C.white, C.dim, C.faint, C.gold, C.dark
local CENTER = { 0.5, 0.5 }
local COIN, RIM, HALVES = 320, 12, 12 -- how wide the coin and its edge are, and how many half turns it makes
local LANDED, TOLD = 1.8, 3 -- seconds who goes first shows for, and who won
local HEADING, UNDER = 900, 790
local ROW, APART = 130, 170 -- how high a player's total is, and from one to the other
local MIDDLE = 500 -- where the coin lands

-- duel: what duel.lua gives it, over() to run once a cover is, how(d) saying how a match was won, and its cardOf
return function(mp, V, duel)
  local S = {}
  local flipped -- the match whose coin was seen
  local followed -- the match seen being played, whose end didn't show yet
  local disc

  local function line(root, y, size, value, colour)
    return V.text(root, { V.width / 2, y }, size, value, colour, 4, CENTER, V.width * 0.7) -- MiddleCenter
  end

  function S.count(label, from, to, delay, seconds)
    kit.animate(label, { delay = delay, seconds = seconds, draw = function(f)
      label.text = ("%.2f%%"):format(from + (to - from) * f)
    end })
  end

  local function hit(root, y, options)
    kit.sparks(root, { V.width / 2, y }, options):SetAsFirstSibling()
    kit.sound("hit")
  end

  -- lands: which of the players it ends on
  local function toss(root, players, lands, seconds)
    disc = disc or phigrospp.sprite(256, function(x, y) return math.sqrt(x * x + y * y) - 127 end)
    local coin, faces, inner = kit.group(root, "phigrospp-duel-coin"), {}, COIN - 2 * RIM
    for i, player in ipairs(players) do
      local rim = kit.rect(coin, "phigrospp-duel-rim", { 0, 0 }, { COIN, COIN }, GOLD, CENTER)
      local middle = { COIN / 2, COIN / 2 }
      local face = kit.rect(rim.transform, "phigrospp-duel-face", middle, { inner, inner }, DARK, CENTER)
      rim.sprite, face.sprite, faces[i] = disc, disc, rim.transform
      face.gameObject:AddComponent(UE.UI.Mask)
      kit.avatar(face.transform, "phigrospp-duel-avatar", { 0, inner / 2 }, inner, player.avatar)
    end
    local function draw(f)
      local halves = (HALVES + lands - 1) * (1 - (1 - f) ^ 2)
      faces[math.floor(halves + 0.5) % 2 + 1]:SetAsLastSibling()
      coin.localScale = { 1, math.max(0.03, math.abs(math.cos(halves * math.pi))), 1 }
      coin.anchoredPosition = { V.width / 2, MIDDLE + 600 * f * (1 - f) }
    end
    draw(0)
    kit.animate(coin, { seconds = seconds, ease = "linear", draw = draw, done = function()
      hit(root, MIDDLE, { count = 16, reach = 500 })
    end })
  end

  local function drawFlip(root, d, left)
    local spin = math.max(0.3, left - LANDED)
    local players = { d.players[1], d.players[2] }
    table.sort(players, function(a, b) return a.id < b.id end) -- the winner comes first, which their places would tell
    local lands = players[1] == d.players[1] and 1 or 2
    local asks = line(root, HEADING, 64, "Who goes first?", WHITE)
    kit.animate(asks, { from = { y = 40, alpha = 0 }, seconds = 0.3 })
    kit.animate(asks, { to = { alpha = 0 }, delay = spin, seconds = 0.1 })
    for i, player in ipairs(players) do
      local side = kit.group(root, "phigrospp-duel-side")
      side.anchoredPosition = { V.width * (i == 1 and 0.2 or 0.8), MIDDLE }
      kit.avatar(side, "phigrospp-duel-avatar", { -90, 30 }, 180, player.avatar)
      V.text(side, { 0, -110 }, 48, player.name, WHITE, 4, CENTER, V.width * 0.26)
      kit.animate(side, { from = { x = i == 1 and -200 or 200, alpha = 0 }, seconds = math.min(0.5, spin) })
      kit.animate(side, { to = i == lands and { scale = 1.25 } or { alpha = 0.3 }, delay = spin, ease = "back" })
    end
    toss(root, players, lands, spin)
    kit.animate(line(root, HEADING, 72, d.players[1].name .. " goes first", GOLD),
      { from = { scale = 0.5, alpha = 0 }, delay = spin, ease = "back" })
  end

  -- returns how many seconds it takes, as at is the second its next move starts
  local function drawEnding(root, d)
    local wide, at = math.min(1300, V.width - 400), 0.7
    local each = math.min(1.2, 4.5 / #d.rounds) -- seconds a song takes to be added
    local heading = line(root, HEADING, 64, "Total accuracy", WHITE)
    kit.animate(heading, { from = { y = 40, alpha = 0 } })
    local rows = {}
    for i, player in ipairs(d.players) do
      local y = 690 - (i - 1) * APART
      local shape = kit.bar(root, "phigrospp-duel-total", { (V.width - wide) / 2, y }, { wide, ROW }, FAINT)
      local t = shape.transform
      kit.avatar(t, "phigrospp-duel-avatar", { 30, ROW / 2 }, 90, player.avatar)
      V.text(t, { 150, ROW / 2 }, 46, player.name, WHITE, 3, nil, wide - 750)
      local total = V.text(t, { wide - 60, ROW / 2 }, 64, "0.00%", WHITE, 5, { 1, 0.5 }) -- MiddleRight
      kit.animate(shape, { from = { x = 200, alpha = 0 }, delay = i * 0.1 })
      rows[i] = { shape = shape, total = total, sum = 0, middle = y - ROW / 2 }
    end

    for _, round in ipairs(d.rounds) do
      local card, s = duel.cardOf(d, round.entry)
      local named = line(root, UNDER, 38, (round.tiebreak and "Tiebreak: " or "") .. (s and s.name or card.song), DIM)
      kit.animate(named, { from = { y = -20, alpha = 0 }, delay = at, seconds = each * 0.2,
        done = function() kit.sound("tick") end })
      kit.animate(named, { to = { y = 20, alpha = 0 }, delay = at + each * 0.8, seconds = each * 0.2 })
      for i, player in ipairs(d.players) do
        local row, got = rows[i], round.plays[player.id].accuracy
        local plus = V.text(row.shape.transform, { wide - 390, ROW / 2 }, 38,
          (round.tiebreak and "%.2f%%" or "+%.2f%%"):format(got), GOLD, 5, { 1, 0.5 })
        kit.animate(plus, { from = { x = -60, alpha = 0 }, delay = at, seconds = each * 0.25 })
        kit.animate(plus, { to = { x = 80, alpha = 0 }, delay = at + each * 0.6, seconds = each * 0.25 })
        if not round.tiebreak then
          S.count(row.total, row.sum, row.sum + got, at + each * 0.35, each * 0.5)
          row.sum = row.sum + got
        end
      end
      at = at + each
    end

    local name, won
    for i, player in ipairs(d.players) do
      local row = rows[i]
      if player.id == d.winner then
        name, won = player.name, row.middle
        kit.animate(row.shape, { to = { scale = 1.06 }, delay = at, ease = "back", draw = function(f)
          row.shape.color = { 1, 1 - 0.18 * f, 1 - 0.7 * f, 0.08 + 0.3 * f }
        end })
      elseif d.winner ~= "draw" then
        kit.animate(row.shape, { to = { alpha = 0.35 }, delay = at })
      end
    end
    kit.animate(heading, { to = { alpha = 0 }, delay = at, seconds = 0.1, done = function()
      if won then hit(root, won, { count = 40, reach = 1100, seconds = 1.2 }) end
    end })
    kit.animate(line(root, HEADING, 96, name and name .. " wins" or "Draw", GOLD),
      { from = { scale = 0.4, alpha = 0 }, delay = at, ease = "back", seconds = 0.5 })
    kit.animate(line(root, UNDER, 38, duel.how(d), DIM), { from = { y = -20, alpha = 0 }, delay = at + 0.2 })
    return at + TOLD
  end

  -- what covers the room now: "flip", "ending" or nothing, and the match it's of
  function S.cover(r)
    local d = r.duel
    local match = d.cards[1] and r.id .. d.cards[1].entry
    if d.phase ~= "waiting" then
      followed = match
      local left = d.flip and d.flip / 1000 - (now() - mp.heard) or 0
      if left > 0 and flipped ~= match then return "flip", match, left end
    elseif d.winner and followed == match and d.why ~= "left" and d.why ~= "staff" then
      return "ending", match
    end
  end

  function S.draw(r)
    local cover, match, left = S.cover(r)
    V.part("cover", match, function(root)
      local function over()
        if cover == "flip" then flipped = match elseif followed == match then followed = nil end
        duel.over()
      end
      local all = kit.rect(root, "phigrospp-duel-skip", { 0, 0 }, { V.width, V.height }, { 0, 0, 0, 0 }, { 0, 0 })
      V.tappable(all, over)
      if cover == "flip" then drawFlip(root, r.duel, left) else left = drawEnding(root, r.duel) end
      after(left, over)
    end)
  end

  return S
end
