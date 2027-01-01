-- draws the 1v1 picks and bans, a room's mode whose rules the server keeps (its duel.ts)
-- designed by srxomoiden, whose mod it first was: github.com/srxomoiden/phigros-tournament-mod

local UE = CS.UnityEngine
local kit, json = phigrospp.ui, phigrospp.json
local C = kit.colours
local SLOPE = CS.SettingItemsManager.InverseSlope
local WHITE, DIM, FAINT, GOLD, GREEN, RED = C.white, C.dim, C.faint, C.gold, C.green, C.red
local SOFT, WON = { 1, 1, 1, 0.7 }, { GOLD[1], GOLD[2], GOLD[3], 0.28 }
-- chapter 8's story may play another song in the place of these
local SWAPPED = { ["microwav.dandeless.0"] = true, ["Cereris.SunsetRayNceS.0"] = true }
local BUTTON, GAP = 210, 16 -- as the room's own buttons
local TOP = 826 -- of what's under the column's title
local CARD = 84 -- how high a card's row is, 8 apart
local COVER, SIDE, SIDES = { 473, 260 }, 170, 462 -- the open song of a match, and how high and where its players are
local BANNED = { 105, 58 }
local HURRY = 5 -- seconds left that show in red
local HELD = 3 -- seconds the cards stay once the last one was taken

local D = {}

-- constants are in tenths, as the server has them
local function constant(tenths) return ("%.1f"):format(tenths / 10) end
function D.text(range) return constant(range[1]) .. "-" .. constant(range[2]) end

local ROUNDS = { [2] = "Final", [4] = "Semifinals", [8] = "Quarterfinals" }

-- a text's accuracy going from one value to another
function D.count(label, from, to, delay, seconds, says)
  kit.animate(label, { delay = delay, seconds = seconds, draw = function(f)
    label.text = (says or "%.2f%%"):format(from + (to - from) * f)
  end })
end

-- the songs of a match to browse, over what both players did on the open one. options: middle, width = its texts',
-- pos, size, cover = the carousel's, at = the song open first, name, note = how high the texts are, align = the
-- scores', sides = { { id = a player, x =, y =, under = { x, y } of the points } }, backdrop = given the open song,
-- rounds = { { id =, level =, constant =, name =, note =, live = it's being played, plays = { [player] = play } } }
function D.songs(V, root, options)
  local rounds, open = options.rounds, nil
  local group, labels

  -- counts: whether the scores count up, which those still changing don't
  local function fill(counts)
    local round, best = rounds[open], 0
    for _, play in pairs(round.plays) do best = math.max(best, play.accuracy) end
    for i, side in ipairs(options.sides) do
      local play, label = round.plays[side.id], labels[i]
      local scored = play and not play.zero
      local says = scored and ("%.2f%%"):format(play.accuracy) or play and "Left" or "-"
      label.got.color = scored and best > 0 and play.accuracy == best and GOLD or WHITE
      label.points.text = scored and ("%07d"):format(play.score) or ""
      if scored and counts and not round.live then
        label.got.text = "0.00%"
        D.count(label.got, 0, play.accuracy, 0, 0.5)
      elseif says ~= label.says then label.got.text = says end
      label.says = says
    end
  end

  local carousel = kit.carousel(root, "phigrospp-duel-songs", options.pos, options.size, { count = #rounds,
    width = options.cover[1], at = options.at, card = function(card, i)
      local round, high = rounds[i], options.cover[2]
      kit.cover(card, "phigrospp-duel-cover", { 0, high }, options.cover, round.id, round.level, true)
      V.plate(card, { (50 - high) * SLOPE, 50 }, { 150, 50 }, C[round.level], 30,
        round.constant and ("%s %.1f"):format(round.level, round.constant) or round.level, WHITE)
    end, select = function(i)
      open = i
      local round, pivot = rounds[i], { options.align == 5 and 1 or 0.5, 0.5 }
      options.backdrop(song(round.id) and round.id)
      if group then UE.Object.Destroy(group.gameObject) end
      group, labels = kit.group(root, "phigrospp-duel-scores"), {}
      V.text(group, { options.middle, options.name }, 42, round.name, WHITE, 4, { 0.5, 0.5 }, options.width) -- MiddleCenter
      V.text(group, { options.middle, options.note }, 28, round.note, SOFT, 4, { 0.5, 0.5 }, options.width)
      for j, side in ipairs(options.sides) do
        labels[j] = { got = V.text(group, { side.x, side.y }, 54, "", WHITE, options.align, pivot),
          points = V.text(group, side.under, 28, "", SOFT, options.align, pivot) }
      end
      fill(true)
    end })
  carousel.transform.gameObject:AddComponent(UE.UI.RectMask2D)

  -- shows what changed of the same songs
  function carousel.set(changed)
    rounds = changed
    fill()
  end
  return carousel
end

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
  local board -- a match's songs as drawn: { songs = their carousel, sides = { { bar =, total = } } }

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

  -- the player a match without a clock waits for, who loses it once their own time is up
  local function missing(r)
    if r.duel.left or r.duel.phase == "waiting" then return end
    for _, p in ipairs(r.players) do
      if p.away and not p.watching then return p end
    end
  end

  -- the ms the clock had as the room was heard, if it shows one
  local function timed(r)
    local gone = missing(r)
    return r.duel.left or gone and gone.back
  end

  local function tick()
    local time = il2cpp.alive(clock) and mp.room and mp.room.duel and timed(mp.room)
    if not time then return end
    local left = math.max(0, math.ceil(time / 1000 - (now() - mp.heard)))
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
    local gone = missing(r)
    if gone then return head, "They lose at 0 if still away" end
    for _, p in ipairs(seats(r)) do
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

  local stage = require("stage")(mp, V, { over = function() room.refresh() end, how = how, cardOf = cardOf,
    count = D.count })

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

  -- the songs of a match in their order, the one being played with the scores its players have so far
  local function roundsOf(r, d)
    local live, rounds = {}, {}
    for _, p in ipairs(seats(r)) do
      if d.phase == "playing" and (p.playing or p.score > 0) then live[p.player.id] = p end
    end
    for i, round in ipairs(d.rounds) do
      local card, s = cardOf(d, round.entry)
      local now, plays = i == d.round + 1 and not d.winner, {}
      for _, p in ipairs(d.players) do plays[p.id] = round.plays[p.id] or now and live[p.id] or nil end
      rounds[i] = { id = card.id, level = card.level, constant = card.constant / 10, name = s and s.name or card.song,
        note = round.tiebreak and "Tiebreak" or TAGS[card.state]:format(card.by and named(d, card.by)), live = now,
        plays = plays }
    end
    return rounds
  end

  local function drawSongs(root, r, d, cx, wide)
    if not was.round then kit.animate(root, { from = { x = 120, alpha = 0 } }) end
    local half, sides = (wide - GAP) / 2, {}
    board = { sides = {} }
    for i, p in ipairs(d.players) do
      local left = cx + (i - 1) * (half + GAP)
      local shape = kit.bar(root, "phigrospp-duel-side", { left, SIDES }, { half, SIDE }, FAINT)
      local function middle(y) return half / 2 - (SIDE - y) * SLOPE end -- its bottom leans left
      local function line(y, says)
        return text(shape.transform, { middle(y), y }, 26, says, SOFT, 4, { 0.5, 0.5 }, half - 60)
      end
      line(147, p.name)
      was.totals[p.id] = was.totals[p.id] or d.totals[p.id]
      board.sides[i] = { bar = shape, total = line(21, ("Total %.2f%%"):format(was.totals[p.id])) }
      sides[i] = { id = p.id, x = left + middle(104), y = SIDES - SIDE + 104,
        under = { left + middle(57), SIDES - SIDE + 57 } }
    end
    board.songs = D.songs(V, root, { rounds = roundsOf(r, d), at = math.min(#d.rounds, (was.round or d.round) + 1),
      middle = cx + wide / 2, width = wide, pos = { cx - 60, TOP - COVER[2] / 2 }, size = { wide + 120, COVER[2] },
      cover = COVER, name = 530, note = 488, align = 4, sides = sides, backdrop = V.backdrop })
  end

  -- what changed since they were drawn. the song played next comes to the middle by itself
  local function updateSongs(r, d)
    board.songs.set(roundsOf(r, d))
    for i, p in ipairs(d.players) do
      local side, from, to = board.sides[i], was.totals[p.id], d.totals[p.id]
      side.bar.color = p.id == d.winner and WON or FAINT
      if from ~= to then D.count(side.total, from, to, 0.3, 1, "Total %.2f%%") end
      was.totals[p.id] = to
    end
    if was.round and was.round ~= d.round then board.songs.go(d.round + 1) end
    was.round = d.round
  end

  local function drawBanned(root, d, cx, wide)
    local half, i = (wide - GAP) / 2, 0
    for _, card in ipairs(d.cards) do
      if card.state == "ban" then
        local x, s = cx + i * (half + GAP), song(card.id)
        i = i + 1
        kit.cover(root, "phigrospp-duel-banned", { x, 274 }, BANNED, card.id, card.level)
        kit.bar(root, "phigrospp-duel-dark", { x, 274 }, BANNED, { 0, 0, 0, 0.5 })
        V.icon(root, { x + (BANNED[1] - BANNED[2] * SLOPE) / 2 - 17, 274 - BANNED[2] / 2 }, 34, "x", RED)
        text(root, { x + 120, 260 }, 24, s and s.name or card.song, DIM, 3, nil, half - 130)
        text(root, { x + 120, 230 }, 20, named(d, card.by), DIM, 3, nil, half - 130)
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
    local time = timed(r)
    part("duel-title", ("%s\n%s\n%s"):format(head, under, time ~= nil), function(root)
      local box, words = wide - (time and 150 or 0), kit.group(root, "phigrospp-duel-words")
      text(words, { cx, 918 }, 44, head, WHITE, 3, nil, box)
      text(words, { cx, 866 }, 28, under, DIM, 3, nil, box)
      kit.animate(words, { from = { x = 40, alpha = 0 }, seconds = 0.3 })
      clock = time and text(root, { cx + wide, 900 }, 64, "", WHITE, 5, { 1, 0.5 }) -- MiddleRight
      shown = nil
    end)
    tick()

    -- the scores change too often to draw the songs again, which would also take the player back to the first one
    local scored = not cards and (not waiting or d.winner) and #d.rounds > 0
    part("duel-body", cards and ("%s %s %s %d"):format(d.phase, d.turn, picked, first)
      or scored and ("songs %d %d"):format(first, #d.rounds) or "", function(root)
      if cards then return drawCards(root, d, cx, wide) end
      if scored then drawSongs(root, r, d, cx, wide) end
    end)
    if scored then updateSongs(r, d) end
    part("duel-banned", ("%s %s"):format(scored and not waiting, first), function(root)
      if scored and not waiting then drawBanned(root, d, cx, wide) end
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
