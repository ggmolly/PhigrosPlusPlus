-- the phigros.tools leaderboard: a trophy left of the chapter screen's settings slides the players by RKS or by points
-- in over it, 50 more each time the list nears its end. the player's own row is white, a row opens the player's page
-- on phigros.tools

local UE = CS.UnityEngine
local kit, find = phigrospp.ui, phigrospp.find
local SLOPE = CS.SettingItemsManager.InverseSlope -- the game's slant: sideways per unit of height
local ROW, PAGE = 88, 50 -- a row's height, the players phigros.tools gives at once
local WHITE, BLACK = { 1, 1, 1, 1 }, { 0, 0, 0, 1 }
local MEDALS = { kit.colours.gold, { 0.8, 0.85, 0.92, 1 }, { 0.87, 0.57, 0.36, 1 } } -- the first three's

local canvas, font, screen
local verified, points = false, true
local shortcuts -- the last tab kit.shortcut made on this chapter screen, and how many there are

-- a copy of a tab of the chapter screen showing a Lucide icon
local function tab(original, offset, icon, fn, sound)
  local copy = kit.clone(original, offset, fn, sound)
  local image = find(copy.transform, "Image")
  image.sizeDelta = { 44, 44 } -- like the game's icons
  image:GetComponent(UE.UI.Image).sprite = kit.icon(icon)
  return copy
end

-- a tab left of the chapter screen's settings one and of those made before it, showing an icon and running fn. each
-- goes under the one on its right, which hides its square end behind its stripe: the icon moves left by what that
-- covers, to the middle of what shows
function kit.shortcut(icon, fn)
  local settings = UE.GameObject.Find("Canvas/Settings").transform
  shortcuts = shortcuts or { last = settings, count = 0 }
  shortcuts.count = shortcuts.count + 1
  local made = tab(settings, { -settings.sizeDelta.x * shortcuts.count, 0 }, icon, fn).transform
  made:SetSiblingIndex(shortcuts.last:GetSiblingIndex())
  local image = find(made, "Image")
  image.anchoredPosition = { image.anchoredPosition.x - 12, image.anchoredPosition.y }
  shortcuts.last = made
end

local collection -- the game's GetCollectionControl, found once for every row

-- a player's avatar (the game's key of it, as phigros.tools gives it) in a square placed like kit.rect does. one
-- this version of the game doesn't have yet shows as the default one
function kit.avatar(parent, name, pos, size, key)
  local image = kit.rect(parent, name, pos, { size, size }, WHITE)
  collection = il2cpp.alive(collection) and collection or UE.Object.FindObjectOfType(CS.GetCollectionControl)
  local avatars = collection.Avatars
  key = avatars:ContainsKey(key) and key or "Introduction"
  image.gameObject:AddComponent(CS.AddressableImageLoader).Code = avatars:get_Item(key).addressableKey
  return image
end

-- the roles phigros.tools gives players, in the order their tags show: { role =, label =, colour = }. the site says
-- how they look, a new one needs no release of ours
local design = {}
phigrospp.request("GET", "/api/roles", nil, function(status, body)
  if status ~= 200 then return end
  design = phigrospp.json.decode(body)
  for _, role in ipairs(design) do role.colour = kit.colour(role.colour) end
end)

-- a player's role tags from the middle of their left side, `size` high. returns what holds them, nil without any,
-- and how wide they are
function kit.roles(parent, name, face, pos, size, roles)
  local held, x, group = {}, 0, nil
  for _, role in ipairs(roles or {}) do held[role] = true end
  for _, role in ipairs(design) do
    if held[role.role] then
      group = group or kit.group(parent, name)
      x = x + (x > 0 and size * 0.3 or 0)
      local shape = kit.bar(group, role.role, { x, size / 2 }, { 0, size }, role.colour)
      local label = kit.text(shape.transform, "label", face, { 0, size / 2 }, { 0, 0 }, size * 0.7, 4, { 0.5, 0.5 }) -- MiddleCenter
      label.supportRichText, label.text = false, role.label
      local wide = label.preferredWidth + size
      shape.transform.sizeDelta, label.transform.anchoredPosition = { wide, size }, { (wide - size * SLOPE) / 2, size / 2 }
      x = x + wide
    end
  end
  if group then group.anchoredPosition = pos end
  return group, x
end

-- a player from the middle of their left side: avatar, name in ink (cut to fit box), number and role tags (over the
-- name with above, then left out of the width returned). the avatar is as see-through as the ink
function kit.player(parent, name, face, pos, size, player, ink, above, box)
  ink = ink or WHITE
  kit.avatar(parent, name .. "-avatar", pos, size, player.avatar).color = { 1, 1, 1, ink[4] }
  local function text(high, value, colour)
    local t = kit.text(parent, name .. "-text", face, { 0, 0 }, { 0, 0 }, high, 3) -- MiddleLeft
    t.supportRichText, t.text, t.color = false, value, colour
    return t
  end
  local called = text(size * 0.625, player.name, ink)
  local number = text(size * 0.47, ("#%04d"):format(player.number), { ink[1], ink[2], ink[3], 0.5 })
  local tags, wide = kit.roles(parent, name .. "-roles", face, { 0, 0 }, size * (above and 0.385 or 0.53), player.roles)
  local left, gap, tagGap = pos[1] + size * 1.375, size * 0.15, size * 0.375
  local beside = tags and not above and tagGap + wide or 0
  if box then
    local free = box - size * 1.375 - gap - beside
    -- the number leaves its place to a name that doesn't fit beside it
    if called.preferredWidth + number.preferredWidth > free then number.text = "" end
    kit.cut(called, player.name, free - number.preferredWidth)
  end
  local right = left + called.preferredWidth + gap
  called.transform.anchoredPosition, number.transform.anchoredPosition = { left, pos[2] }, { right, pos[2] }
  right = right + number.preferredWidth
  if tags then tags.anchoredPosition = above and { left + 4, pos[2] + size * 0.58 } or { right + tagGap, pos[2] } end
  return right + beside - pos[1]
end

local function row(root, entry, width, bar)
  local player, ink, medal = entry.player, WHITE, MEDALS[entry.rank]
  local own = ("%s#%04d"):format(player.name, player.number) == phigrospp.tag()
  if medal then
    bar.color = { medal[1], medal[2], medal[3], 0.28 }
    kit.bar(root, "phigrospp-leaderboard-medal", { 0, ROW }, { 14, ROW }, medal)
  end
  if own then bar.color, ink = WHITE, BLACK end
  local function text(x, value)
    local t = kit.text(root, "phigrospp-leaderboard-text", font, { x, ROW / 2 }, { 0, 0 }, 40, 5, -- MiddleRight
      { 1, 0.5 })
    t.text, t.color = value, not own and medal or ink
    return t.preferredWidth
  end
  text(100, tostring(entry.rank))
  local value = text(width - 48, points and ("%.0f"):format(entry.points) or ("%.2f"):format(entry.rks))
  kit.player(root, "phigrospp-leaderboard", font, { 124, ROW / 2 }, 64, player, ink, nil, width - 48 - value - 32 - 124)
end

local function more(count)
  local path = ("/api/players?page=%d%s%s"):format(count // PAGE + 1, verified and "&verified=1" or "",
    points and "&by=points" or "")
  local status, body
  -- signed with a profile: phigros.tools answers its player with what they see
  if phigrospp.tag() then status, body = phigrospp.signed("POST", path, "")
  else status, body = phigrospp.request("GET", path) end
  if status ~= 200 then return {}, false, "phigros.tools can't be reached" end
  local answer = phigrospp.json.decode(body)
  return answer.players, #answer.players > 0 and count + #answer.players < answer.count
end

local function open()
  if screen then return end
  local width, height = canvas.rect.m_Width, canvas.rect.m_Height
  screen = kit.panel(canvas, "phigrospp-leaderboard", function() screen = nil end, 1)
  local root = screen.transform
  kit.backdrop(root, "phigrospp-leaderboard-backdrop")
  tab(find(canvas, "Collection"), { 0, 0 }, "arrow-left", screen.close, "back").transform:SetParent(root, false)
  kit.onBack(root, screen.close)

  local middle = height - 66 -- of the tabs at the top
  kit.text(root, "phigrospp-leaderboard-title", font, { 220, middle }, { 0, 0 }, 56, 3, { 0, 0.5 }).text = "Leaderboard"
  local rows = kit.rows(root, "phigrospp-leaderboard", font, { 0, 30 }, { width, middle - 114 }, {
    width = math.floor(width * 0.6), height = ROW, empty = "No player is ranked yet", row = row, more = more,
    tap = function(entry) UE.Application.OpenURL(("%s/players/%s"):format(phigrospp.site, entry.player.id)) end,
  })
  local tick, wide
  tick, wide = kit.checkbox(root, "phigrospp-leaderboard-verified", font, { width - 64, middle }, 40, "Verified only",
    verified, function()
      verified = not verified
      tick(verified)
      rows.reload()
    end)
  local by
  by = kit.checkbox(root, "phigrospp-leaderboard-points", font, { width - 64 - wide - 48, middle }, 40, "Points", points,
    function()
      points = not points
      by(points)
      rows.reload()
    end)
end

on("scene", function(name)
  screen, shortcuts = nil, nil
  if name ~= "ChapterSelector" then return end
  canvas = UE.GameObject.Find("Canvas/Settings").transform.parent
  font = UE.Object.FindObjectOfType(CS.ChapterSelector).nowLevel.font
  kit.shortcut("trophy", open)
end)
