-- tournaments: brackets of 1v1 matches (duel.lua) that phigros.tools runs (its server/tournaments.ts)
-- designed by srxomoiden, github.com/srxomoiden/phigros-tournament-mod

local UE = CS.UnityEngine
local kit, json, D = phigrospp.ui, phigrospp.json, require("duel")
local C = kit.colours
local WHITE, DIM, DARK, GOLD, GREEN, RED = C.white, C.dim, C.dark, C.gold, C.green, C.red
local API = "/api/tournaments"
local LISTED, SHOWN = 10, 4 -- seconds between two reads of the player's tournaments, and of the one shown
local GAP = 16 -- between the buttons at the bottom right
local COLUMN, MATCH, EVERY, HEAD = { 440, 600 }, 112, 136, 60 -- the bracket's: how wide a round may be, and heights
local LEAD, AVATAR, CHAMPION = 30, 42, 150 -- from a round's left to its matches, and how big avatars are
local ROW, WON_ROW, SOFT, LINK = { 0, 0, 0, 0.5 }, { 1, 1, 1, 0.2 }, { 1, 1, 1, 0.7 }, { 1, 1, 1, 0.4 }
local SLOPE = CS.SettingItemsManager.InverseSlope
local CAPS, WAITS = { 4, 8, 16, 32, 64, 128 }, { 5, 10, 15, 20, 30 }
local CARDS = { [3] = 5, [5] = 7 } -- the charts drawn for a match, by its songs
local COVER, SIDE, CENTER = { 800, 440 }, { 690, 150 }, { 0.5, 0.5 } -- a result's open song, and each player under it
local SEEDINGS = { rks = "By RKS", random = "Random" }
-- why the server refused
local REFUSED = {
  hosting = "You already host a tournament", full = "This tournament is full", closed = "Its entries are closed",
  few = "A tournament starts with 2 players or more", now = "It can only be replayed once a song ends",
  late = "The next match already began", cap = "More players than that already joined",
  unknown = "No tournament has this code", slow = "Wait a moment before trying again",
  banned = "You are banned from phigros.tools", ["no-profile"] = "Tournaments need a phigros.tools profile",
  began = "It already began", out = "You were removed from this tournament",
}
local WON = { bye = "No opponent", absent = "Didn't show up", left = "Their opponent left", staff = "A staff decision",
  score = "On total score", tiebreak = "On the tiebreak", acc = "On total accuracy" }
local DECIDED = { lose = "%s made %s lose", song = "%s had a song replayed", match = "%s had the match replayed",
  time = "%s moved the match" }

local function tagOf(player) return ("%s#%04d"):format(player.name, player.number) end

-- how many players each round has for this many, the first round first
local function sizes(players)
  local list, size = { 2 }, 2
  while size < players do
    size = size * 2
    table.insert(list, 1, size)
  end
  return list
end

local function minutes(ms) return ("%d min"):format(math.max(1, math.ceil(ms / 60000))) end

-- a time of the server as the player's own clock has it, nil once it's gone
local function date(ms)
  local time = ms and ms // 1000
  return time and time > os.time() and os.date("%a %b %d, %H:%M", time) or nil
end

-- asks when something opens: whether they chose, and the time of it in ms, nil for right away
local function askTime(title, message, at)
  local timed, time = date(at) ~= nil, nil
  local ok = kit.confirm({ title = title, message = message, yes = "OK", body = function(root, font, width)
    local held = kit.group(root, "phigrospp-tournaments-moment").gameObject:AddComponent(CS.UnityEngine.CanvasGroup)
    local pick
    local function change(value)
      timed, held.alpha = value, value and 1 or 0.35
    end
    local high = kit.moment(held.transform, "phigrospp-tournaments-time", font, { 0, 0 }, width, {
      value = at and at // 1000, change = function(value)
        time = value
        if not pick then return end -- the one it starts from
        pick(true)
        change(true)
      end })
    pick = kit.segments(root, "phigrospp-tournaments-timed", font, { 0, high + 20 }, { width, 72 }, { value = timed,
      choices = { { label = "Right away", value = false }, { label = "At a time", value = true } }, change = change })
    change(timed)
    return high + 92
  end })
  return ok, timed and time * 1000 or nil
end

-- friends is that mod, whose screen and the rooms' take turns with this one. changed() runs when it opens or closes
return function(friends, changed)
  local T = {}
  local V = kit.view("phigrospp-tournaments")
  local text, action, part = V.text, V.action, V.part
  local at -- what shows: "list", "edit", "one" or "manage", nil while closed
  local mine, barred -- the player's tournaments, false when they can't be read, and whether a ban is why
  local id, view -- the tournament shown, and what the server last said of it
  local me, names, avatars -- the player in it ({ id =, host =, staff =, entrant = }), and its players' by id
  local draft -- the settings being edited, with the id of the tournament they're of unless it's a new one
  local swapping -- the player to swap with the next one tapped
  local bracket -- its list, to keep where it's scrolled when it's drawn again
  local sheet -- the panel of a match's result, over the bracket
  local polling -- stops the reads
  local inside -- the id of the room the player is in
  local known, knownTag -- the player's id as the last signed answer gave it, for this name

  local function refused(status, body)
    local code = status >= 400 and status < 500 and json.decode(body).code
    kit.confirm({ title = status == 0 and "phigros.tools can't be reached" or REFUSED[code]
      or "That can't be done any more", yes = "OK", no = false })
  end

  local function ask(method, path, body, done)
    phigrospp.signed(method, API .. path, json.encode(body), function(status, answer)
      if status ~= 200 then return refused(status, answer) end
      done(json.decode(answer))
    end)
  end

  local function take(v)
    -- the name may have changed elsewhere: it only tells who the player is while the server didn't
    local tag = phigrospp.tag()
    if v.me or tag ~= knownTag then known, knownTag = v.me, tag end
    local own = tag and (known or friends.me and friends.me.id)
    local function is(player)
      if own then return player.id == own end
      return tagOf(player) == tag
    end
    view, names, avatars, me = v, {}, {}, { host = is(v.host) }
    for _, player in ipairs(v.staff) do me.staff = me.staff or is(player) end
    for _, entrant in ipairs(v.players) do
      names[entrant.player.id], avatars[entrant.player.id] = entrant.player.name, entrant.player.avatar
      if is(entrant.player) then me.entrant, me.id = entrant, entrant.player.id end
    end
    if at == "manage" and not ((me.host or me.staff) and v.state == "running") then at = "one" end
    T.refresh()
  end

  local function poll(seconds, fetch)
    if polling then polling() end
    polling = fetch and every(seconds, fetch)
    if fetch then fetch() end
  end

  local function fetchMine()
    phigrospp.signed("POST", API .. "/mine", "", function(status, body)
      mine, barred = status == 200 and json.decode(body), status == 403 and json.decode(body).code == "banned"
      T.refresh()
    end)
  end

  -- the code of a tournament the player hosts or helps with
  local function codeOf()
    for _, each in ipairs(mine or {}) do
      if each.id == id then return each.code end
    end
  end

  local function fetchOne()
    local wanted = id
    phigrospp.request("GET", API .. "/" .. wanted, nil, function(status, body)
      if id ~= wanted or at ~= "one" and at ~= "manage" then return end
      if status == 200 then return take(json.decode(body)) end
      if status ~= 404 then return end
      toast("This tournament doesn't exist")
      T.open()
    end)
  end

  local function change(m)
    local wanted = id
    ask("PATCH", "/" .. wanted, m, function(v)
      if id == wanted then take(v) end
    end)
  end

  -- a dialog asking first
  local function sure(title, message, yes, m)
    if kit.confirm({ title = title, message = message, yes = yes, danger = true }) then change(m) end
  end

  local function toRoom(room) phigrospp.emit("link", "phigrospp://room/" .. room) end

  -- enters with the charts unlocked, then says how many each round could draw
  local function enter(code)
    if not phigrospp.tag() then
      return kit.confirm({ title = REFUSED["no-profile"], yes = "OK", no = false,
        message = "Turn on Sync to phigros.tools in the settings' Profile page, then come back." })
    end
    local pool = D.pool()
    ask("PUT", "/join", { code = code, IN = pool.IN, AT = pool.AT }, function(v)
      T.show(v.id)
      take(v)
      local lines = {}
      for _, size in ipairs(sizes(v.cap)) do
        lines[#lines + 1] = ("%s: %d"):format(D.round(size), me.entrant.charts[tostring(size)])
      end
      kit.confirm({ title = "You're in " .. v.name, yes = "OK", no = false,
        message = "Songs you have in each round's range:\n" .. table.concat(lines, "\n") })
    end)
  end

  local function joinWithCode()
    local ok, code = kit.confirm({ title = "Join a tournament", input = "Code", yes = "Join",
      message = "Type the code its host gave you." })
    if ok and code:find("%S") then enter(code) end
  end

  -- the buttons at the bottom right, the first one at the right: { label, fn, color }
  local function buttons(root, list)
    local x = V.width - V.left
    for _, each in ipairs(list) do
      local wide = math.max(190, 64 + #each[1] * 17)
      x = x - wide
      action(root, { x, 100 }, wide, each[1], each[2], each[3])
      x = x - GAP
    end
  end

  -- the player's tournaments -----------------------------------------------------------------------------------------

  local function create()
    local range, songs = D.settings()
    if not range then return end
    draft = { name = "", cap = 64, seeding = "rks", wait = 10, third = false, rounds = {} }
    for _, size in ipairs(sizes(CAPS[#CAPS])) do
      draft.rounds[tostring(size)] = { range = range, songs = size <= 4 and 5 or songs }
    end
    at = "edit"
    T.refresh()
  end

  local function status(t)
    if t.next then
      local says = ("%s against %s"):format(D.round(t.next.size, t.next.third), t.next.against.name)
      if t.next.room then return says, GREEN end
      return ("%s, %s"):format(says, t.paused and "paused" or date(t.next.at) or "about to open"), WHITE
    end
    if t.paused then return "Paused", WHITE end
    if t.state == "open" then return ("Entries open, %d/%d"):format(t.players, t.cap), WHITE end
    if t.state == "seeded" then return "Bracket drawn", WHITE end
    if t.state == "running" then return "Running", WHITE end
    return t.winner and "Won by " .. t.winner.name or t.state == "done" and "Over" or "Canceled", DIM
  end

  local function drawList()
    local tag = phigrospp.tag()
    local none = mine and #mine == 0 -- the list asks for a code itself
    part("top", ("%s %s"):format(tag, none), function(root)
      V.back(root, T.close)
      V.titles(root, { "Rooms", "Friends", "Tournaments" }, "Tournaments", function(title)
        T.close()
        if title == "Rooms" then friends.rooms() else friends.open() end
      end)
      if not tag then
        return text(root, { V.width / 2, V.height / 2 }, 44, "Tournaments need a phigros.tools profile, turn on Sync in "
          .. "the settings", DIM, 4, { 0.5, 0.5 }) -- MiddleCenter
      end
      text(root, { V.left, 62 }, 28, "1v1 and tournaments were designed by srxomoiden", DIM)
      buttons(root, { { "Create", create }, not none and { "Join with a code", joinWithCode, GREEN } or nil })
    end)
    if not tag then return end
    local keys = { tostring(barred or mine) }
    for i, t in ipairs(mine or {}) do
      keys[i] = t.id .. t.name .. status(t)
    end
    part("list", table.concat(keys, "\n"), function(root)
      V.rows(root, { bottom = 130, height = 88, items = mine or mine == false and {} or nil,
        empty = mine and "You're in no tournament yet" or barred
          and "Tournaments are closed to your profile until its ban on phigros.tools ends" or "phigros.tools can't be reached",
        icon = mine and "trophy" or "cloud",
        action = mine and { label = "Join with a code", tap = joinWithCode } or nil,
        row = function(row, t, wide)
          local says, colour = status(t)
          V.badge(row, { 110, 88 }, "trophy", t.state == "done" and GOLD or colour)
          text(row, { 130, 44 }, 40, t.name, WHITE, 3, nil, wide * 0.45)
          text(row, { wide - 48, 44 }, 30, says, colour, 5, { 1, 0.5 }, wide * 0.42) -- MiddleRight
        end,
        tap = function(t) T.show(t.id) end })
    end)
  end

  -- its settings -----------------------------------------------------------------------------------------------------

  local function pick(title, values, icon, label)
    local choices = {}
    for i, value in ipairs(values) do choices[i] = { icon = icon, label = label:format(value), value = value } end
    return kit.choose(title, choices)
  end

  local function save()
    local body, editing = draft, draft.id
    local function done(v)
      draft = nil
      T.show(v.id)
      take(v)
    end
    if not editing then return ask("POST", "", body, done) end
    body.t, body.id = "settings", nil
    ask("PATCH", "/" .. editing, body, done)
    body.id = editing
  end

  local function drawEdit()
    local d = draft
    local rows = {
      { "Name", d.name ~= "" and d.name or "After you", function()
        local ok, name = kit.confirm({ title = "Name the tournament", input = "Name", value = d.name, yes = "OK",
          message = "In 32 characters at most, or leave it empty to name it after you." })
        if ok then d.name = name end
      end },
      { "Players", tostring(d.cap), function() d.cap = pick("How many players at most?", CAPS, "users", "%d") or d.cap end },
      { "Bracket", SEEDINGS[d.seeding], function() d.seeding = d.seeding == "rks" and "random" or "rks" end },
      { "Wait for a missing player", d.wait .. " minutes", function()
        d.wait = pick("How long to wait?", WAITS, "clock", "%d minutes") or d.wait
      end },
      { "Third place match", d.third and "On" or "Off", function() d.third = not d.third end },
    }
    for _, size in ipairs(sizes(d.cap)) do
      local round = d.rounds[tostring(size)]
      local says = ("%s, %d songs, %s"):format(D.text(round.range), round.songs, date(round.at) or "right away")
      rows[#rows + 1] = { D.round(size), says, function()
        local chosen = kit.choose(D.round(size), { { icon = "pencil", label = "Songs", value = "songs" },
          { icon = "clock", label = "Time", value = "time" } })
        if chosen == "songs" then
          local range, songs = D.settings(round.range, round.songs)
          if range then round.range, round.songs = range, songs end
        elseif chosen then
          local ok, time = askTime(D.round(size), "When do its matches open, once their players are known?", round.at)
          if ok then round.at = time end
        end
      end }
    end
    part("top", tostring(d.id), function(root)
      V.back(root, function()
        at, draft = d.id and "one" or "list", nil
        T.refresh()
      end)
      text(root, { 220, V.top }, 56, d.id and "Settings" or "Create a tournament")
      buttons(root, { { d.id and "Save" or "Create", save, GREEN } })
    end)
    local keys = {}
    for i, row in ipairs(rows) do keys[i] = row[2] end
    part("list", table.concat(keys, "\n"), function(root)
      V.rows(root, { bottom = 130, height = 76, items = rows,
        row = function(row, each, wide)
          text(row, { 40, 38 }, 34, each[1])
          text(row, { wide - 40, 38 }, 32, each[2], GOLD, 5, { 1, 0.5 }, wide * 0.65) -- MiddleRight
        end,
        tap = function(each)
          each[3]()
          T.refresh()
        end })
    end)
  end

  -- its players, before it starts ------------------------------------------------------------------------------------

  -- the first round this player has too few songs for
  local function short(entrant)
    for _, size in ipairs(sizes(view.size > 0 and view.size or view.cap)) do
      local has = entrant.charts[tostring(size)]
      if has < CARDS[view.rounds[tostring(size)].songs] then return ("%d songs for %s"):format(has, D.round(size)) end
    end
  end

  local function manage(entrant)
    local player = entrant.player
    if swapping and entrant.rks then
      change({ t = "swap", a = swapping, b = player.id })
      swapping = nil
      return
    end
    local choices = {}
    if entrant.rks then choices[1] = { icon = "x", label = "Remove", colour = RED, value = "remove" } end
    if me.host and player.id ~= me.id then
      local helps = false
      for _, each in ipairs(view.staff) do helps = helps or each.id == player.id end
      choices[#choices + 1] = { icon = "crown", label = helps and "Remove from staff" or "Make staff", colour = GOLD,
        value = helps and "off" or "on" }
    end
    if #choices == 0 then return end
    if me.host and entrant.rks and view.state == "seeded" then
      choices[#choices + 1] = { icon = "refresh-cw", label = "Swap with", value = "swap" }
    end
    local chosen = kit.choose(tagOf(player), choices)
    if chosen == "remove" then
      sure(("Remove %s?"):format(player.name), nil, "Remove", { t = "remove", player = player.id })
    elseif chosen == "swap" then
      swapping = player.id
      toast("Tap the player to swap them with")
    elseif chosen then
      change({ t = "staff", player = player.id, on = chosen == "on" })
    end
  end

  local function invite()
    local code = codeOf()
    -- only the host makes a new code
    local chosen = me.staff and "share" or kit.choose("Code " .. code, {
      { icon = "send", label = "Share", colour = GREEN, value = "share" },
      { icon = "refresh-cw", label = "New code", value = "code" } })
    if chosen == "share" then
      phigrospp.share(("Join %s in Phigros++: https://phigros.tools/tournaments/%s?code=%s"):format(view.name, id, code))
    elseif chosen then
      ask("PATCH", "/" .. id, { t = "code" }, fetchMine)
    end
  end

  local function edit()
    draft = { id = id, name = view.name, cap = view.cap, seeding = view.seeding, wait = view.wait, third = view.third,
      rounds = {} }
    local last
    -- rounds of a higher cap start as the first one
    for _, size in ipairs({ 2, 4, 8, 16, 32, 64, 128 }) do
      local round = view.rounds[tostring(size)]
      last = round or last
      draft.rounds[tostring(size)] = { range = last.range, songs = last.songs, at = round and round.at }
    end
    at = "edit"
    T.refresh()
  end

  local function drawAgain()
    local seeding = kit.choose("Draw the bracket again", { { icon = "trophy", label = "By RKS", value = "rks" },
      { icon = "refresh-cw", label = "Random", value = "random" } })
    if seeding then change({ t = "seed", seeding = seeding }) end
  end

  local function lobbyButtons()
    local open, code, list = view.state == "open", codeOf(), {}
    local function add(label, fn, colour) list[#list + 1] = { label, fn, colour } end
    local function sends(t) return function() change({ t = t }) end end
    if me.host and open then
      add("Close entries", #view.players > 0 and sends("close"), #view.players > 0 and GREEN)
      add("Settings", edit)
    elseif me.host then
      add("Start", sends("start"), GREEN)
      add("Draw again", drawAgain)
      add("Reopen entries", sends("reopen"))
    end
    if code and open then add("Invite", invite) end
    if me.entrant or me.staff then
      add("Leave", function() sure(("Leave %s?"):format(view.name), nil, "Leave", { t = "leave" }) end)
    end
    if open and not me.entrant then
      add("Join", code and function() enter(code) end or joinWithCode, not me.host and GREEN)
    end
    if me.host then
      add("Cancel", function()
        sure(("Cancel %s?"):format(view.name), "It ends for all its players.", "End it", { t = "cancel" })
      end)
    end
    return list
  end

  local function drawLobby()
    local helps, code = me.host or me.staff, codeOf()
    local keys, items, staff = { view.state, tostring(code) }, {}, {}
    for _, each in ipairs(view.staff) do staff[each.id] = each end
    for i, each in ipairs(view.players) do
      items[i], staff[each.player.id] = each, nil
      keys[i + 2] = ("%s %s %s %s"):format(each.player.id, each.seed, each.rks, short(each) or "")
    end
    -- the staff who don't play, or not any more
    for _, each in pairs(staff) do
      items[#items + 1], keys[#keys + 1] = { player = each }, each.id
    end
    part("actions", ("%s %s %s %s %s"):format(view.state, code, me.entrant ~= nil, me.staff, #view.players > 0), function(root)
      if code and view.state == "open" then text(root, { V.left, 62 }, 32, "Code " .. code, GOLD) end
      if view.state ~= "cancelled" then buttons(root, lobbyButtons()) end
    end)
    part("list", table.concat(keys, "\n"), function(root)
      V.rows(root, { bottom = 130, height = 80, items = items, empty = "Nobody joined yet",
        row = function(row, each, wide)
          text(row, { 40, 40 }, 34, each.seed and tostring(each.seed) or "-", DIM)
          text(row, { wide - 40, 40 }, 32, each.rks and ("%.2f"):format(each.rks) or "Staff", WHITE, 5, { 1, 0.5 }) -- MiddleRight
          local lacks, ends = each.rks and (helps or each == me.entrant) and short(each), wide - 180
          if lacks then ends = ends - 30 - text(row, { ends, 40 }, 26, lacks, RED, 5, { 1, 0.5 }).preferredWidth end
          V.player(row, { 110, 40 }, 56, each.player, each == me.entrant and GOLD or WHITE, false, ends - 110)
        end,
        tap = helps and view.state ~= "cancelled" and manage or nil })
    end)
  end

  -- the bracket ------------------------------------------------------------------------------------------------------

  local function sizeOf(m) return math.floor(view.size / 2 ^ (m.round - 1)) end

  local function timeOf(m) return m.at or view.rounds[tostring(sizeOf(m))].at end

  -- without a slot it's the whole round
  local function move(m)
    local ok, time = askTime(m.slot and "Move the match" or "Move the " .. D.round(sizeOf(m)):lower(),
      not m.slot and "Its matches being played go on." or m.state == "open" and "Its players leave its room until then." or nil,
      timeOf(m))
    if ok then change({ t = "time", round = m.round, slot = m.slot, at = time }) end
  end

  -- the songs of a match to browse, over what both players did on the open one
  local function drawResult(root, m, title, under)
    local behind = kit.backdrop(root, "phigrospp-tournaments-backdrop")
    V.back(root, sheet.close)
    text(root, { 220, V.top + 14 }, 48, title, WHITE, 3, nil, V.width - 280)
    text(root, { 220, V.top - 38 }, 26, under, SOFT, 3, nil, V.width - 280)

    local left, sides = (V.width - 2 * SIDE[1] - GAP + SIDE[2] * SLOPE) / 2, {}
    for _, entrant in ipairs(view.players) do
      local player = entrant.player
      local i = player.id == m.a and 1 or player.id == m.b and 2
      if i then
        local x = left + (i - 1) * (SIDE[1] + GAP)
        local t = kit.bar(root, "phigrospp-tournaments-side", { x, 320 }, SIDE, player.id == m.winner and WON_ROW or ROW).transform
        V.player(t, { 30, 96 }, 60, player, WHITE, true, 430)
        text(t, { 24, 32 }, 28, ("Total %.2f%%"):format(m.result.totals[player.id]), SOFT)
        sides[i] = { id = player.id, x = x + SIDE[1] - 40, y = 266, under = { x + SIDE[1] - 58, 202 } }
      end
    end

    local rounds = {}
    for i, round in ipairs(m.result.rounds) do
      local s = song(round.song .. ".0") or song(round.song)
      local chart, name = s and s.charts[round.level], s and s.name or round.song
      rounds[i] = { id = s and s.id or round.song, level = round.level, constant = chart and chart.constant,
        name = round.tiebreak and "Tiebreak: " .. name or name, note = s and s.composer or "", plays = round.plays }
    end
    D.songs(V, root, { rounds = rounds, middle = V.width / 2, width = V.width * 0.7, pos = { 0, 700 },
      size = { V.width, COVER[2] }, cover = COVER, name = 434, note = 380, align = 5, sides = sides, backdrop = behind }) -- MiddleRight
  end

  local function result(m)
    local lines = { WON[m.why] }
    for _, each in ipairs(view.decisions) do
      local says = each.round == m.round and each.slot == m.slot and DECIDED[each.what]
      if says then
        lines[#lines + 1] = says:format(each.by.name, each.player and each.player.name)
          .. os.date(", %H:%M", math.floor(each.at / 1000))
      end
    end
    local title = names[m.winner] .. " wins"
    if not (m.result and m.result.rounds[1]) then
      return kit.confirm({ title = title, message = table.concat(lines, "\n"), yes = "OK", no = false })
    end
    table.insert(lines, 1, D.round(sizeOf(m), m.third))
    sheet = kit.panel(V.stage(), "phigrospp-tournaments-result", nil, 1)
    drawResult(sheet.transform, m, title, table.concat(lines, " · "))
  end

  local function closeResult()
    if sheet then sheet.close() end
    sheet = nil
  end

  -- what a match may be asked: watched or joined, its result, given up, and what its staff decides
  local function tapped(m)
    local both, helps = m.a and m.b, (me.host or me.staff) and view.state ~= "cancelled"
    local on, plays = m.state == "open" or m.state == "live", me.id and (me.id == m.a or me.id == m.b)
    local ahead = m.state == "pending" and view.state == "running"
    local choices = {}
    local function add(icon, label, colour, value)
      choices[#choices + 1] = { icon = icon, label = label, colour = colour, value = value }
    end
    local function loses(player, title, message)
      return function() sure(title, message, "Yes", { t = "lose", round = m.round, slot = m.slot, player = player }) end
    end
    local function replays(what, title, message)
      return function() sure(title, message, "Replay", { t = "replay", round = m.round, slot = m.slot, what = what }) end
    end
    if on then add(plays and "play" or "eye", plays and "Join" or "Watch", GREEN, function() toRoom(m.room) end) end
    if m.winner then add("trophy", "Result", GOLD, function() result(m) end) end
    if (on or ahead and both) and plays then
      add("x", "Give up", RED, loses(me.id, "Give up this match?", "Your opponent wins it."))
    end
    if helps and not plays and (ahead or m.state == "open") then
      add("clock", "Move", WHITE, function() move(m) end)
    end
    if helps and not plays and both and (ahead or m.state ~= "pending") then
      for _, player in ipairs({ m.a, m.b }) do
        if not m.winner or player == m.winner then
          add("x", ("Make %s lose"):format(names[player]), RED, loses(player, ("Make %s lose?"):format(names[player]),
            m.live and m.live.stuck and "They share too few songs to play this match." or nil))
        end
      end
      if m.state == "live" then
        add("refresh-cw", "Replay the song", WHITE, replays("song", "Replay the last song?",
          "What both players did on it is erased."))
      end
      if m.state == "live" or m.state == "done" then
        add("refresh-cw", "Replay the match", WHITE, replays("match", "Replay the match?", m.state == "done"
          and "Its result is erased, and its players are called to a new room."
          or "Its picks, its bans and the songs played so far are erased."))
      end
    end
    if #choices < 2 then return choices[1] and choices[1].value() end
    local title = both and ("%s against %s"):format(names[m.a], names[m.b]) or D.round(sizeOf(m), m.third)
    local chosen = kit.choose(title, choices)
    if chosen then chosen() end
  end

  -- what a player's row ends with
  local function aside(m, player)
    if m.why == "bye" then return "Bye" end
    if m.why == "left" or m.why == "absent" then
      return player == m.winner and "" or m.why == "left" and "Left" or "Absent"
    end
    return m.result and ("%.2f%%"):format(m.result.totals[player]) or ""
  end

  -- x, wide: where the matches of its round are. the champion's rows are lit, all the way to the final
  local function drawMatch(rows, m, x, down, wide, champion)
    local half = MATCH / 2
    local players = m.why == "bye" and { m.winner } or { m.a or false, m.b or false }
    if #players == 1 then down = down + half / 2 end
    local on = m.state == "open" or m.state == "live"
    local opens = m.state == "pending" and (m.at or m.a and m.b) and date(timeOf(m))
    local stuck = m.live and m.live.stuck
    local says = stuck and { "Too few", "songs" } or on and { "Live", "" }
      or opens and { opens:match("(.+), (.+)") } -- the day over the hour
    for i, player in ipairs(players) do
      local won, y = player and player == m.winner, (i - 1) * half
      local lit = won and player == champion
      local shape = kit.bar(rows, "phigrospp-tournaments-match", { x - y * SLOPE, -down - y }, { wide, half },
        lit and GOLD or won and WON_ROW or ROW)
      V.tappable(shape, function() tapped(m) end)
      local colour = lit and DARK or player == me.id and GOLD or (won or not m.winner) and WHITE or SOFT
      local said = text(shape.transform, { wide - 26, half / 2 }, 26, says and says[i] or player and aside(m, player) or "",
        stuck and RED or on and GREEN or says and GOLD or colour, 5, { 1, 0.5 }) -- MiddleRight
      if player then
        kit.avatar(shape.transform, "phigrospp-tournaments-avatar", { 12, half / 2 }, AVATAR, avatars[player]).color =
          { 1, 1, 1, colour[4] }
        text(shape.transform, { AVATAR + 26, half / 2 }, 27, names[player], colour, 3, nil,
          wide - AVATAR - 60 - said.preferredWidth)
      end
    end
  end

  -- the lines to a match, whose left is at x, from the two its players come from: those are apart from its middle
  local function drawLinks(rows, m, x, middle, gap, apart, champion)
    x = x - MATCH / 2 * SLOPE - gap
    local function line(pos, size, lit)
      kit.rect(rows, "phigrospp-tournaments-link", pos, size, lit and GOLD or LINK, { 0, 0.5 })
    end
    for way = -1, 1, 2 do
      local lit = champion and champion == (way < 0 and m.a or way > 0 and m.b)
      line({ x - gap, -middle - way * apart }, { gap, 3 }, lit)
      line({ x, -middle - way * apart / 2 }, { 3, apart + 3 }, lit)
    end
    line({ x, -middle }, { gap, 3 }, champion and (m.a == champion or m.b == champion))
  end

  -- who won it all, in the middle of x and right over the final, which is down from the top
  local function drawChampion(rows, player, x, down)
    local held, lean, inner = kit.group(rows, "phigrospp-tournaments-champion"), CHAMPION * SLOPE, CHAMPION - 12
    held.anchoredPosition = { x, -down }
    local frame = kit.bar(held, "phigrospp-tournaments-frame", { (lean - CHAMPION) / 2, CHAMPION + 76 }, { CHAMPION, CHAMPION }, GOLD)
    local face = kit.bar(frame.transform, "phigrospp-tournaments-face", { 6 - 6 * SLOPE, CHAMPION - 6 }, { inner, inner }, DARK)
    face.gameObject:AddComponent(UE.UI.Mask)
    kit.avatar(face.transform, "phigrospp-tournaments-avatar", { -inner * SLOPE, inner / 2 }, inner * (1 + SLOPE), avatars[player])
    text(held, { 0, 40 }, 40, names[player], GOLD, 4, CENTER)
    return held
  end

  local function drawBracket()
    local helps = (me.host or me.staff) and view.state == "running"
    local keys, playing, upcoming = { tostring(me.id), tostring(helps) }, nil, nil
    for i in ipairs(sizes(view.size)) do keys[i + 2] = tostring(date(timeOf({ round = i }))) end
    for _, m in ipairs(view.matches) do
      keys[#keys + 1] = ("%s %s %s %s %s %s %s %s"):format(m.a, m.b, m.state, m.winner, m.ended, m.room, date(m.at),
        m.live and m.live.stuck)
      local own = me.id and (m.a == me.id or m.b == me.id)
      if own and (m.state == "open" or m.state == "live") then playing = m.room end
      if own and m.state == "pending" and m.a and m.b and view.state == "running" then
        local opens = date(timeOf(m))
        upcoming = ("Your match against %s %s"):format(names[m.a == me.id and m.b or m.a], view.paused
          and "waits for the tournament to go on" or opens and "opens on " .. opens or "is about to open")
      end
    end
    part("actions", ("%s %s %s"):format(playing, helps, upcoming), function(root)
      if upcoming then text(root, { V.left, 62 }, 30, upcoming, GOLD, 3, nil, V.width - 620) end
      local list = {}
      if playing then list[1] = { "Join your match", function() toRoom(playing) end, GREEN } end
      if helps then
        list[#list + 1] = { "Manage", function()
          at = "manage"
          T.refresh()
        end }
      end
      if me.host and view.state == "running" then
        list[#list + 1] = { "Cancel", function()
          sure(("Cancel %s?"):format(view.name), "Its matches stop and it ends for all its players.", "End it",
            { t = "cancel" })
        end }
      end
      buttons(root, list)
    end)
    part("list", table.concat(keys, "\n"), function(root)
      local place = bracket and il2cpp.alive(bracket.content) and bracket.content.anchoredPosition
      local x, y = place and place.x or 0, place and place.y or 0
      local size = { V.width - 2 * V.left, V.top - 84 - 130 }
      -- a few rounds fill the screen, more of them scroll
      local count = #sizes(view.size)
      local column = math.max(COLUMN[1], math.min(COLUMN[2], size[1] / count))
      local every = math.max(EVERY, (size[2] - HEAD - 20) / (view.size / 2))
      local across, gap = column - 50, 25 -- a match's width, and half of what's between it and the next round's
      local wide = count * column
      local start = math.max(0, (size[1] - wide) / 2)
      bracket = kit.list(root, "phigrospp-tournaments-bracket", { V.left, 130 }, size)
      bracket.transform:GetComponent(UE.UI.ScrollRect).horizontal = true
      local rounds, champion = {}, nil -- what holds each round
      for i, players in ipairs(sizes(view.size)) do
        rounds[i] = kit.group(bracket.rows, "phigrospp-tournaments-round")
        local left, opens = start + (i - 1) * column, date(timeOf({ round = i }))
        local named = text(bracket.rows, { left + LEAD, -HEAD / 2 }, 32, D.round(players))
        if opens then text(bracket.rows, { left + 40 + named.preferredWidth, -HEAD / 2 }, 24, opens, DIM) end
        if helps then
          local head = kit.rect(bracket.rows, "phigrospp-tournaments-head", { left, -HEAD / 2 }, { column, HEAD }, { 0, 0, 0, 0 })
          V.tappable(head, function() move({ round = i }) end)
        end
      end
      for _, m in ipairs(view.matches) do
        if m.round == count and not m.third then champion = m.winner end
      end
      local high = 0
      for _, m in ipairs(view.matches) do
        local rows, left, tall = rounds[m.round], start + (m.round - 1) * column + LEAD, every * 2 ^ (m.round - 1)
        local down = HEAD + ((m.third and 0 or m.slot) + 0.5) * tall - MATCH / 2
        if m.third then
          down = down + MATCH + HEAD
          text(rows, { left, -down + HEAD / 2 }, 28, D.round(2, true), DIM)
        else
          if m.round > 1 then drawLinks(rows, m, left, down + MATCH / 2, gap, tall / 4, champion) end
          if champion and m.round == count then
            local held = drawChampion(rows, champion, left + across / 2, down)
            if not place then kit.animate(held, { from = { scale = 0.5, alpha = 0 }, delay = count * 0.12, ease = "back" }) end
          end
        end
        drawMatch(rows, m, left, down, across, champion)
        high = math.max(high, down + MATCH + 20)
      end
      -- the rounds come one after the other as it opens
      for i, rows in ipairs(place and {} or rounds) do
        kit.animate(rows, { from = { x = -40, alpha = 0 }, delay = (i - 1) * 0.12 })
      end
      bracket.content.sizeDelta, bracket.content.anchoredPosition = { math.max(0, wide - size[1]), high }, { x, y }
    end)
  end

  -- the matches being played, those that need someone first
  local function drawManage()
    local list, keys = {}, {}
    for _, m in ipairs(view.matches) do
      local live = m.live
      if live then
        local here, says, rank = {}, D.round(sizeOf(m), m.third), 3
        for _, player in ipairs(live.here) do here[player] = true end
        local missing = not here[m.a] and m.a or not here[m.b] and m.b
        if live.stuck then
          rank, says = 1, "Too few songs in common, make one lose"
        elseif missing then
          rank, says = 1, "Waiting for " .. names[missing] .. (live.left and ", " .. minutes(live.left) .. " left" or "")
        elseif live.phase == "settling" then
          rank, says = 2, "A player left the song"
        elseif m.state == "open" then
          says = says .. ", getting ready"
        end
        list[#list + 1] = { m = m, rank = rank, says = says }
      end
    end
    table.sort(list, function(a, b)
      if a.rank ~= b.rank then return a.rank < b.rank end
      if a.m.round ~= b.m.round then return a.m.round < b.m.round end
      return a.m.slot < b.m.slot
    end)
    for i, each in ipairs(list) do keys[i] = ("%s %s %s"):format(each.m.room, each.m.state, each.says) end
    part("actions", ("%s %s"):format(view.paused, me.staff), function(root)
      text(root, { V.left, 62 }, 30, view.paused and "No match opens until you resume it, those being played go on"
        or "Tap a round's name in the bracket to move all its matches", DIM, 3, nil, V.width - (me.staff and 760 or 420))
      buttons(root, { view.paused and { "Resume", function() change({ t = "pause", on = false }) end, GREEN }
        or { "Pause", function()
          if kit.confirm({ title = ("Pause %s?"):format(view.name), yes = "Pause",
              message = "No match opens until you resume it. Those being played go on, those still waiting for their players "
                .. "close until then." }) then
            change({ t = "pause", on = true })
          end
        end }, me.staff and { "Leave the staff", function()
          sure("Leave the staff?", me.entrant and "You still play in this tournament, but can't run it any more."
            or "You can't run this tournament any more.", "Leave", { t = "leave" })
        end } or nil })
    end)
    part("list", "manage" .. table.concat(keys, "\n"), function(root)
      V.rows(root, { bottom = 130, height = 88, items = list, empty = "No match is being played",
        row = function(row, each, wide)
          text(row, { 40, 44 }, 34, ("%s against %s"):format(names[each.m.a], names[each.m.b]), WHITE, 3, nil, wide * 0.5)
          text(row, { wide - 40, 44 }, 28, each.says, each.rank < 3 and GOLD or DIM, 5, { 1, 0.5 }, wide * 0.42)
        end,
        tap = function(each) tapped(each.m) end })
    end)
  end

  local STATES = { open = "Entries open", seeded = "Bracket drawn", running = "Running", done = "Over", cancelled = "Canceled" }

  local function drawOne()
    if not view then
      part("top", "", function(root) V.back(root, T.open) end)
      return part("list", "", function(root) V.rows(root, { height = 88 }) end)
    end
    local state = view.state == "running" and view.paused and "Paused" or STATES[view.state]
    local under = ("%s · %d/%d players · %s · %d minutes to show up"):format(state, #view.players, view.cap,
      SEEDINGS[view.seeding], view.wait)
    part("top", ("%s %s %s"):format(at, view.name, under), function(root)
      V.back(root, function()
        if at == "one" then return T.open() end
        at = "one"
        T.refresh()
      end)
      local room = V.width - V.left - 190 - 250 -- between Back and Share
      text(root, { 220, V.top + 14 }, 48, view.name, WHITE, 3, nil, room)
      text(root, { 220, V.top - 38 }, 26, under, DIM, 3, nil, room)
      if view.size == 0 or view.state == "cancelled" then return end
      action(root, { V.width - V.left - 190, V.top + 38 }, 190, "Share", function()
        phigrospp.share(("Follow %s on phigros.tools: https://phigros.tools/tournaments/%s"):format(view.name, id))
      end)
    end)
    if at == "manage" then return drawManage() end
    if view.started then drawBracket() else drawLobby() end
  end

  -- the screen -------------------------------------------------------------------------------------------------------

  function T.refresh()
    if not at then return V.hide() end
    -- the lobby and the bracket are two panels, one after the other
    V.show(at == "one" and view and view.started and "bracket" or at)
    if at == "list" then drawList() elseif at == "edit" then drawEdit() else drawOne() end
  end

  function T.showing() return at ~= nil end

  function T.open()
    closeResult()
    at, id, view = "list", nil, nil
    friends.close()
    changed()
    poll(LISTED, phigrospp.tag() and fetchMine or nil)
    T.refresh()
  end

  function T.show(wanted)
    closeResult()
    if id ~= wanted then id, view, bracket, swapping = wanted, nil, nil, nil end
    at = "one"
    friends.close()
    changed()
    if phigrospp.tag() then fetchMine() end
    poll(SHOWN, fetchOne)
    T.refresh()
  end

  function T.close()
    if not at then return end
    closeResult()
    poll()
    at, id, view, draft = nil, nil, nil, nil
    changed()
    T.refresh()
  end

  -- a link opens a tournament, and enters it first with its code (phigrospp://tournament/<id>/<code>), once in a menu
  local linked
  local function followLink()
    if not linked or scene() ~= "ChapterSelector" and scene() ~= "SongSelector" then return end
    local wanted, code = table.unpack(linked)
    linked = nil
    T.show(wanted:upper())
    if code ~= "" then enter(code) end
  end
  on("link", function(url)
    -- the room the player is in already, under this screen
    local room = url:match("^phigrospp://room/(%w+)")
    if room and room:upper() == inside then return T.close() end
    local wanted, code = url:match("^phigrospp://tournament/(%w+)/?(%w*)")
    if not wanted then return end
    linked = { wanted, code }
    followLink()
  end)

  on("scene", function()
    T.close()
    followLink()
  end)
  on("room", function(room)
    if room and room.id ~= inside then T.close() end
    inside = room and room.id
  end)

  return T
end
