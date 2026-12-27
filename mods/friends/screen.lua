-- the friends' screen, over the menus: the challenges received, then the player's friends and the requests, those
-- online first with what they play. its top bar goes to the rooms and adds a friend, the bottom right says how the
-- player shows to them (invisible or not, their plays watched or not). S.open(pick) shows the friends alone, to pick
-- one

local kit = phigrospp.ui
local SLOPE = CS.SettingItemsManager.InverseSlope -- the game's slant: sideways per unit of height
local ROW, STEP = 88, 104 -- a friend's row, and from a row to the next
local C = kit.colours
local WHITE, DIM, FAINT, GOLD, GREEN, RED = C.white, C.dim, C.faint, C.gold, C.green, C.red

-- F is the mod (init.lua): its friends and what it does with them
return function(F)
  local S = {}
  local V = kit.view("phigrospp-friends")
  local TOP = V.top
  local text, action, part = V.text, V.action, V.part
  local open -- whether the player opened it
  local picking -- what the friend tapped is given, while the screen picks one (S.pick)

  local function add()
    local ok, typed = kit.confirm({ title = "Add a friend", input = "Name#0042", yes = "Add",
      message = "Type your friend's name and number, as the bottom of their friends' screen shows them." })
    if ok and typed:find("%S") then F.add(typed) end
  end

  -- what a row says on its right
  local function state(f)
    if f.challenge then return "Beat " .. F.asks(f.challenge), GOLD end
    if f.state == "incoming" then return "Wants to be your friend", GOLD end
    if f.state == "outgoing" then return "Request sent", DIM end
    if not f.online then return "Offline", DIM end
    if f.room then return "In " .. f.room.name, GREEN end
    if not f.playing then return "Online", GREEN end
    local chart = song(f.playing.id)
    return ("Playing %s  %s"):format(chart and chart.name or f.playing.title or "a custom chart", f.playing.level),
      f.watch and GREEN or WHITE
  end

  -- a request is answered or taken back, a friend's play watched, a friend removed
  local function tapped(f)
    local id, choices = f.player.id, {}
    if f.state == "incoming" then
      choices[1] = { icon = "check", label = "Accept", colour = GREEN, value = F.add }
      choices[2] = { icon = "x", label = "Decline", colour = RED, value = F.remove }
    elseif f.state == "outgoing" then
      choices[1] = { icon = "x", label = "Take back", colour = RED, value = F.remove }
    else
      if f.room then choices[1] = { icon = "users", label = "Join", colour = GREEN, value = F.join } end
      if f.watch then choices[#choices + 1] = { icon = "eye", label = "Watch", colour = GREEN, value = F.watch } end
      choices[#choices + 1] = { icon = "trash-2", label = "Remove", colour = RED, value = F.remove }
    end
    local chosen = kit.choose(("%s#%04d"):format(f.player.name, f.player.number), choices)
    if chosen == F.watch or chosen == F.join then return chosen(f) end
    if chosen then chosen(id) end
  end

  -- a challenge received is played, or its replay watched
  local function answer(m)
    local chosen = kit.choose(("%s#%04d"):format(m.player.name, m.player.number), {
      { icon = "play", label = "Play", colour = GREEN, value = F.accept },
      { icon = "eye", label = "Watch", colour = GREEN, value = F.watchReplay } })
    if chosen then chosen(m) end
  end

  local function draw()
    local width, tag = V.width, phigrospp.tag()
    if picking then
      part("top", picking.title, function(root)
        V.back(root, S.close)
        V.titles(root, { picking.title }, picking.title)
      end)
    else
      part("top", tostring(tag), function(root)
        V.back(root, S.close)
        V.titles(root, { "Rooms", "Friends" }, "Friends", function()
          S.close()
          F.rooms()
        end)
        if not tag then
          return text(root, { width / 2, V.height / 2 }, 44, "Friends need a phigros.tools profile, turn on Sync in "
            .. "the settings", DIM, 4, { 0.5, 0.5 }) -- MiddleCenter
        end
        action(root, { width - 360, TOP + 38 }, 300, "Add a friend", add)
        text(root, { V.left, 120 }, 28, ("Your friends add you as %s"):format(tag), DIM)
      end)
      -- how the player shows to their friends
      if tag then
        part("status", ("%s %s"):format(F.invisible(), F.spectating()), function(root)
          local _, wide = V.checkbox(root, { width - V.left, 120 }, "Allow spectating", F.spectating(),
            function() F.flip(F.spectating) end)
          V.checkbox(root, { width - V.left - wide - 48, 120 }, "Appear invisible", F.invisible(),
            function() F.flip(F.invisible) end)
        end)
      end
    end
    if not tag then return end
    local list, keys = {}, { tostring(F.connected()) .. tostring(F.refused()) }
    for _, m in ipairs(not picking and F.challenges or {}) do
      list[#list + 1] = { player = m.player, challenge = m }
      keys[#keys + 1] = ("%s %s %s %s"):format(m.replay, m.player.id, m.player.name, m.player.avatar)
    end
    for _, f in ipairs(F.friends or {}) do
      if not picking or f.state == "friend" then
        local playing = f.playing or {}
        list[#list + 1] = f
        keys[#keys + 1] = ("%s %s %s %s %s %s %s %s"):format(f.player.id, f.player.name, f.player.avatar, f.state,
          f.online, playing.play, f.watch, f.room and f.room.name)
      end
    end
    part("list", table.concat(keys, "\n"), function(root)
      if #list == 0 then
        local why = F.refused() == "banned" and "Friends are closed to your profile until its ban on phigros.tools ends"
          or not F.connected() and "phigros.tools can't be reached"
          or F.friends and "Add a friend with their name and number to see when they play" or ""
        return text(root, { width / 2, V.height / 2 }, 44, why, DIM, 4, { 0.5, 0.5 }) -- MiddleCenter
      end
      local rows = kit.list(root, "phigrospp-friends-list", { 0, 180 }, { width, TOP - 264 }, math.floor(width * 0.7))
      for i, f in ipairs(list) do
        local y, lit = (i - 1) * STEP, f.online or f.state == "incoming" or f.challenge
        local shape = kit.bar(rows.rows, "phigrospp-friends-row", { -y * SLOPE, -y }, { rows.width, ROW }, FAINT)
        local avatar = kit.avatar(shape.transform, "phigrospp-friends-avatar", { 40, ROW / 2 }, 64, f.player.avatar)
        if not lit then avatar.color = DIM end
        local name = text(shape.transform, { 128, ROW / 2 }, 40, f.player.name, lit and WHITE or DIM)
        local left = 138 + name.preferredWidth
        left = left + text(shape.transform, { left, ROW / 2 }, 30, ("#%04d"):format(f.player.number), DIM).preferredWidth
        local _, wide = kit.roles(shape.transform, "phigrospp-friends-roles", name.font, { left + 24, ROW / 2 }, 34,
          f.player.roles)
        left = left + 24 + wide
        local says, colour = state(f)
        text(shape.transform, { rows.width - 48, ROW / 2 }, 30, says, colour, 5, { 1, 0.5 }, rows.width - left - 80) -- MiddleRight
        V.tappable(shape, function()
          if f.challenge then return answer(f.challenge) end
          if not picking then return tapped(f) end
          picking.done(f)
          S.close()
        end)
      end
      rows.content.sizeDelta = { 0, #list * STEP + 32 }
    end)
  end

  -- what shows follows the friends and the scene: the mod calls it at each change
  function S.refresh()
    if not open then return V.hide() end
    V.show(picking and "pick" or "friends")
    draw()
  end

  -- the rooms' screen leaves its place while this one shows ("friends" tells it)
  function S.showing() return open == true end

  -- pick = { title =, done = } shows the friends alone under the title, done(f) gets the one tapped
  function S.open(pick)
    open, picking = true, pick
    phigrospp.emit("friends")
    F.wake()
    if not pick and phigrospp.tag() then F.receive() end
    S.refresh()
  end

  function S.close()
    if not open then return end
    open, picking = false, nil
    phigrospp.emit("friends")
    S.refresh()
  end

  return S
end
