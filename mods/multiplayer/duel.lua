-- draws the 1v1 picks and bans, a room's mode whose rules the server keeps (its duel.ts)
-- designed by srxomoiden, whose mod it first was: github.com/srxomoiden/phigros-tournament-mod

local kit, json = phigrospp.ui, phigrospp.json
local C = kit.colours
local WHITE, DIM, FAINT, GOLD, GREEN, RED = C.white, C.dim, C.faint, C.gold, C.green, C.red
-- chapter 8's story may play another song in the place of these
local SWAPPED = { ["microwav.dandeless.0"] = true, ["Cereris.SunsetRayNceS.0"] = true }
local BUTTON, GAP = 210, 16 -- as the room's own buttons
local TOP = 826 -- of what's under the column's title
local CARD, ROUND = 84, 54 -- how high their rows are, 8 apart
local HURRY = 5 -- seconds left that show in red
local HELD = 3 -- seconds the cards stay once the last one was taken

local D = {}

-- constants are in tenths, as the server has them
local function constant(tenths) return ("%.1f"):format(tenths / 10) end
function D.text(range) return constant(range[1]) .. "-" .. constant(range[2]) end

local ROUNDS = { [2] = "Final", [4] = "Semifinals", [8] = "Quarterfinals" }

-- a tournament's round by how many players it has
function D.round(size, third) return third and "Third place" or ROUNDS[size] or "Round of " .. size end

-- the lowest and highest constants of the game's IN and AT
local function bounds()
  local min, max = math.huge, 0
  for _, s in ipairs(songs()) do
    for _, level in ipairs({ "IN", "AT" }) do
      local chart = s.charts[level]
      if chart and chart.constant > 0 then
        local tenths = math.floor(chart.constant * 10 + 0.5)
        min, max = math.min(min, tenths), math.max(max, tenths)
      end
    end
  end
  return min, max
end

-- the message telling which charts a match may draw for this player
function D.pool()
  local pool = { t = "pool", IN = json.list({}), AT = json.list({}) }
  for _, s in ipairs(songs()) do
    for _, level in ipairs(SWAPPED[s.id] and {} or { "IN", "AT" }) do
      if phigrospp.unlocked(s.id, level) then table.insert(pool[level], s.id) end
    end
  end
  return pool
end

-- asks what a match is played on: its range and its songs, from those given or 3 songs around the player's RKS.
-- nothing when they back out
function D.settings(range, count)
  local min, max = bounds()
  local yes = range and "OK" or "Next"
  local function within(value, top) return math.max(min, math.min(top, value)) end
  if range then
    range = { within(range[1], max), within(range[2], max) }
  else
    local low = within(math.floor(rks()) * 10 - 10, max - 20)
    range, count = { low, low + 20 }, 3
  end
  local ok = kit.confirm({ title = "1v1 picks and bans", yes = yes,
    message = "Two players pick and ban charts drawn among the IN and AT both have unlocked in this range of constants, "
      .. "then play them at the same time. The highest total accuracy wins.",
    body = function(root, font, width)
      kit.segments(root, "phigrospp-duel-songs", font, { 0, 0 }, { width, 72 }, { value = count,
        choices = { { label = "3 songs", value = 3 }, { label = "5 songs", value = 5 } },
        change = function(songs) count = songs end })
      return 100 + kit.slider(root, "phigrospp-duel-range", font, { 0, 100 }, width, { min = min, max = max,
        values = range, text = constant, change = function(low, high) range = { low, high } end }).height
    end })
  if ok then return range, count end
end

-- the right column of a 1v1's room. mp is the rooms' state, room what they can do (screen.lua's), V their view
function D.screen(mp, room, V)
  local text, plate, action, part = V.text, V.plate, V.action, V.part
  local picked -- the card tapped, by its entry
  local clock, shown -- the text of the time left, and what it says
  -- what the column last showed of a match, to only move what changed: { match = its first card's entry, states = each
  -- card's by its entry, totals = each player's, round =, choosing =, held = until when its cards stay }
  local was = {}

  local function named(d, id)
    for _, p in ipairs(d.players) do
      if p.id == id then return p.name end
    end
  end

  -- the players of the room, without its spectators
  local function seats(r)
    local list = {}
    for _, p in ipairs(r.players) do
      if not p.watching then list[#list + 1] = p end
    end
    return list
  end

  local function tick()
    local d = mp.room and mp.room.duel
    if not (d and d.left and il2cpp.alive(clock)) then return end
    local left = math.max(0, math.ceil(d.left / 1000 - (now() - mp.heard)))
    if left == shown then return end
    shown = left
    clock.text = left < 60 and tostring(left) or ("%d:%02d"):format(left // 60, left % 60)
    clock.color = left <= HURRY and RED or WHITE
  end
  every(0.25, tick)

  -- how the last match was won
  local function how(d)
    if d.winner == "draw" then return "Level to the last note" end
    if d.why == "acc" then
      local a, b = d.totals[d.players[1].id], d.totals[d.players[2].id]
      local by = math.abs(a - b)
      return (by < 0.01 and "by %.4f%% of accuracy" or "by %.2f%% of accuracy"):format(by)
    end
    if d.why == "left" then
      local loser = d.players[d.winner == d.players[1].id and 2 or 1]
      return loser.name .. " left the match"
    end
    return d.why == "score" and "on total score" or d.why == "tiebreak" and "on the tiebreak" or "by a staff decision"
  end

  -- the column's title and the line under it
  local function title(r, d)
    if d.phase == "waiting" then
      if d.winner then return d.winner == "draw" and "Draw" or named(d, d.winner) .. " wins", how(d) end
      if d.bracket then return D.round(d.bracket.size, d.bracket.third), d.bracket.name end
      return "1v1 picks and bans", "by srxomoiden"
    end
    if d.phase == "choosing" then
      local step = d.steps[d.turn + 1]
      local ban, under = step.kind == "ban", "At 0 one is taken at random"
      if step.by == mp.me.id then return ban and "Ban one chart" or "Pick one chart", under end
      return ("%s is %s"):format(named(d, step.by), ban and "banning" or "picking"), under
    end
    local head = d.rounds[d.round + 1].tiebreak and "Tiebreak" or ("Song %d of %d"):format(d.round + 1, d.songs)
    if d.phase == "settling" then
      if d.asked ~= mp.me.id then return head, named(d, d.asked) .. " is deciding the result" end
      return head, named(d, d.players[d.asked == d.players[1].id and 2 or 1].id) .. " left the song"
    end
    for _, p in ipairs(seats(r)) do
      if d.phase == "ready" and p.away then return head, ("Waiting for %s to come back"):format(p.player.name) end
      if d.phase == "playing" and p.playing and p.player.id ~= mp.me.id then
        local me = room.seat(r, mp.me.id)
        return head, me.watching and "Tap a player to watch them play" or p.player.name .. " is still playing"
      end
    end
    return head, d.phase == "ready" and "Starts when both are ready or at 0" or ""
  end

  -- whether a tournament's match is over, a draw is played again
  local function won(d) return d.bracket and d.winner and d.winner ~= "draw" end

  -- what a room without a match waits for, and whether that's more songs
  local function waits(r, d)
    if won(d) then return "" end
    local players = seats(r)
    if #players < 2 then return "Waiting for an opponent" end
    local told = {}
    for _, id in ipairs(d.told) do told[id] = true end
    for _, p in ipairs(players) do
      if not told[p.player.id] then return ("Waiting for %s's charts"):format(p.player.name) end
    end
    if d.bracket and d.left then return "Starts when both are ready or at 0" end
    local says = ("%d %s in common, "):format(d.common, d.common == 1 and "song" or "songs")
    -- the clock of a bracket's match stops when even the widest range has too few songs
    return says .. (d.bracket and "the staff decides" or d.needs .. " needed"), d.common < d.needs
  end

  local function level(parent, pos, size, card)
    return plate(parent, pos, size, C[card.level], size[2] * 0.6, ("%s %.1f"):format(card.level, card.constant / 10), WHITE)
  end

  local function cardOf(d, entry)
    for _, card in ipairs(d.cards) do
      if card.entry == entry then return card, song(card.id) end
    end
  end

  local stage = require("stage")(mp, V, { over = function() room.refresh() end, how = how, cardOf = cardOf })

  local TAGS = { pick = "Picked by %s", ban = "Banned by %s", decider = "Decider" }

  local function drawCards(root, d, cx, wide)
    local step = d.steps[d.turn + 1]
    for i, card in ipairs(d.cards) do
      local s = song(card.id)
      local shape = kit.bar(root, "phigrospp-duel-card", { cx, TOP - (i - 1) * (CARD + 8) }, { wide, CARD },
        card.entry == picked and { 1, 1, 1, 0.3 } or FAINT)
      local t = shape.transform
      kit.cover(t, "phigrospp-duel-cover", { 8, CARD - 4 }, { 135, CARD - 8 }, card.id, card.level)
      level(t, { 158, 38 }, { 108, 30 }, card)
      local before = was.states[card.entry]
      local taking = before == "open" and card.state ~= "open"
      local late = card.state == "decider" and 0.6 or 0 -- it's told after the last ban
      was.states[card.entry] = card.state
      if not before then
        kit.animate(shape, { from = { x = 160, alpha = 0 }, delay = i * 0.07 })
      elseif taking then
        kit.animate(shape, { from = { scale = 1.06 }, delay = late })
        after(late, function() kit.sound("tick") end)
      end
      if card.state == "ban" then
        local dark = kit.bar(t, "phigrospp-duel-banned", { 0, CARD }, { wide, CARD }, { 0, 0, 0, 0.55 })
        if taking then kit.animate(dark, { from = { alpha = 0 } }) end
      end
      local taken = 200
      if card.state ~= "open" then
        local tag = TAGS[card.state]:format(card.by and named(d, card.by))
        local said = text(t, { wide - 32, card.random and 56 or CARD / 2 }, 26, tag,
          card.state == "ban" and RED or card.state == "decider" and GOLD or WHITE, 5, { 1, 0.5 }, 280) -- MiddleRight
        taken = 220 + said.preferredWidth
        if taking then kit.animate(said, { from = { x = 80, alpha = 0 }, delay = late }) end
        if card.random then text(t, { wide - 40, 26 }, 22, "at random", DIM, 5, { 1, 0.5 }) end
      elseif step.by == mp.me.id then
        V.tappable(shape, function()
          picked = card.entry
          room.refresh()
        end)
      end
      text(t, { 164, 56 }, 30, s and s.name or card.song, card.state == "ban" and DIM or WHITE, 3, nil, wide - taken)
    end
  end

  local function drawSong(root, d, cx, wide)
    if was.round ~= d.round then kit.animate(root, { from = { x = 120, alpha = 0 } }) end
    was.round = d.round
    local card, s = cardOf(d, d.rounds[d.round + 1].entry)
    local tall = math.min(400, math.floor(wide * 0.527)) -- as wide for its height as the game's covers
    kit.cover(root, "phigrospp-duel-cover", { cx, TOP }, { wide, tall }, card.id, card.level, true)
    local y = TOP - tall
    text(root, { cx, y - 40 }, 42, s and s.name or card.song, WHITE, 3, nil, wide - 180)
    text(root, { cx, y - 86 }, 28, s and s.composer or "", DIM, 3, nil, wide - 180)
    level(root, { cx + wide - 150, y - 16 }, { 150, 50 }, card)
    local half = (wide - GAP) / 2
    for i, p in ipairs(d.players) do
      local t = kit.bar(root, "phigrospp-duel-total", { cx + (i - 1) * (half + GAP), y - 124 }, { half, 88 }, FAINT).transform
      text(t, { 26, 64 }, 24, p.name, DIM, 3, nil, half - 60)
      local to = d.totals[p.id]
      local from = was.totals[p.id] or to
      was.totals[p.id] = to
      local total = text(t, { 20, 28 }, 32, ("%.2f%%"):format(from), WHITE, 3)
      if from ~= to then stage.count(total, from, to, 0.3, 1) end
    end
  end

  local function drawResult(root, d, cx, wide)
    local rows = {}
    local first = {}
    for i, p in ipairs(d.players) do first[i] = p.name end
    rows[1] = { label = "", values = first }
    for i, round in ipairs(d.rounds) do
      local card, s = cardOf(d, round.entry)
      local values = {}
      for j, p in ipairs(d.players) do
        local play = round.plays[p.id]
        values[j] = not play and "-" or play.zero and "left" or ("%.2f%%"):format(play.accuracy)
      end
      rows[i + 1] = { card = card, label = s and s.name or card.song, values = values, tag = round.tiebreak }
    end
    local totals = {}
    for i, p in ipairs(d.players) do totals[i] = ("%.2f%%"):format(d.totals[p.id]) end
    rows[#rows + 1] = { label = "Total", values = totals }
    for i, each in ipairs(rows) do
      local t = kit.bar(root, "phigrospp-duel-round", { cx, TOP - (i - 1) * (ROUND + 8) }, { wide, ROUND },
        i == 1 and { 0, 0, 0, 0 } or FAINT).transform
      local x = 20
      if each.card then
        level(t, { x - 6, ROUND - 13 }, { 92, ROUND - 26 }, each.card)
        x = x + 98
      end
      text(t, { x, ROUND / 2 }, 26, each.tag and "Tiebreak: " .. each.label or each.label, WHITE, 3, nil, wide - 290 - x)
      for j, value in ipairs(each.values) do
        text(t, { wide - 28 - (2 - j) * 128, ROUND / 2 }, 26, value, d.players[j].id == d.winner and GOLD or WHITE, 5,
          { 1, 0.5 }, 120) -- MiddleRight
      end
    end
  end

  local function settings()
    local range, count = D.settings(mp.room.duel.range, mp.room.duel.songs)
    if range then room.send({ t = "duel", range = range, songs = count }) end
  end

  local S = { cover = stage.cover, stage = stage.draw }

  function S.draw(r, cx, wide)
    local d, me = r.duel, room.seat(r, mp.me.id)
    local waiting = d.phase == "waiting"
    local first = d.cards[1] and d.cards[1].entry
    if was.match ~= first then was = { match = first, states = {}, totals = {} } end
    if was.choosing and d.phase == "ready" then
      was.held = now() + HELD
      after(HELD, function() room.refresh() end)
    end
    was.choosing = d.phase == "choosing"
    local cards = was.choosing or d.phase == "ready" and was.held and now() < was.held
    local step = d.phase == "choosing" and d.steps[d.turn + 1]
    if picked and not (step and step.by == mp.me.id and cardOf(d, picked) and cardOf(d, picked).state == "open") then
      picked = nil
    end

    local head, under = title(r, d)
    part("duel-title", ("%s\n%s\n%s"):format(head, under, d.left ~= nil), function(root)
      local box, words = wide - (d.left and 150 or 0), kit.group(root, "phigrospp-duel-words")
      text(words, { cx, 918 }, 44, head, WHITE, 3, nil, box)
      text(words, { cx, 866 }, 28, under, DIM, 3, nil, box)
      kit.animate(words, { from = { x = 40, alpha = 0 }, seconds = 0.3 })
      clock = d.left and text(root, { cx + wide, 900 }, 64, "", WHITE, 5, { 1, 0.5 }) -- MiddleRight
      shown = nil
    end)
    tick()

    local keys = { tostring(cards), d.phase, d.turn, d.round, tostring(picked), #d.cards, first or 0, #d.rounds }
    part("duel-body", table.concat(keys, " ") .. tostring(d.winner), function(root)
      if cards then return drawCards(root, d, cx, wide) end
      if not waiting then return drawSong(root, d, cx, wide) end
      if d.winner then drawResult(root, d, cx, wide) end
    end)

    local says, short = "", false
    if waiting then says, short = waits(r, d) end
    part("duel-note", ("%s %s %s %s %s"):format(waiting, d.winner, says, D.text(d.range), d.songs), function(root)
      if not waiting then return end
      -- under a result there's room for one line: what the next match lacks, or its settings
      if d.winner and (short or #seats(r) < 2) then return text(root, { cx, 226 }, 28, says, short and RED or DIM, 3, nil, wide) end
      local y = d.winner and 252 or TOP
      plate(root, { cx, y }, { 210, 52 }, FAINT, 28, D.text(d.range), WHITE)
      plate(root, { cx + 226, y }, { 170, 52 }, FAINT, 28, d.songs .. " songs", WHITE)
      if not d.winner then text(root, { cx, y - 80 }, 28, says, short and RED or DIM, 3, nil, wide) end
    end)

    local host = r.host == mp.me.id
    local bracket = d.bracket
    -- a bracket's match widens its range by itself
    local able = d.common >= d.needs or bracket and #d.told == 2
    local over = won(d)
    local asked = d.phase == "settling" and d.asked == mp.me.id
    part("duel-actions", ("%s %s %s %s %s %s %s %s %s"):format(d.phase, step and d.turn, picked, me.ready, me.watching,
      able, host, asked, over), function(root)
      local x = V.width - V.left - BUTTON
      if asked then
        action(root, { x - 90, 158 }, 300, "Play it again", function() room.send({ t = "settle", again = true }) end, GREEN)
        action(root, { x - 406, 158 }, 300, "0% for them", function() room.send({ t = "settle", again = false }) end)
      elseif step and step.by == mp.me.id then
        local ban = step.kind == "ban"
        action(root, { x, 158 }, BUTTON, ban and "Ban" or "Pick", picked and function()
          room.send({ t = "choose", entry = picked })
        end, picked and (ban and RED or GREEN))
      elseif waiting and over then
        action(root, { x, 158 }, BUTTON, "Bracket", function() room.bracket(bracket.tournament) end, GREEN)
      elseif waiting or d.phase == "ready" then
        if not me.watching then
          action(root, { x, 158 }, BUTTON, waiting and d.winner and "Rematch" or "Ready", (able or not waiting) and function()
            room.send({ t = "ready", ready = not me.ready })
          end, me.ready and GREEN)
          x = x - BUTTON - GAP
        end
        if waiting and host and not bracket then action(root, { x, 158 }, BUTTON, "Settings", settings) end
      end
    end)
  end

  return S
end

return D
