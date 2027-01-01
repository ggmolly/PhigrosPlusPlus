-- pairing with the editor of phigros.tools (link.lua): a panel over the editor's list or its screen, drawn again when
-- what it shows changes, and the state at a glance for the button opening it

local UE = CS.UnityEngine
local kit = phigrospp.ui
local C = kit.colours
local SLOPE = CS.SettingItemsManager.InverseSlope

local Pair = {}

-- why the server refused, told in a toast (and in the panel when the link stopped for it)
Pair.ERRORS = {
  auth = "phigros.tools doesn't know this device: sign in to your profile again in the settings' Profile page.",
  ["no-profile"] = "Pairing needs a phigros.tools profile: turn on Sync to phigros.tools in the settings' Profile page.",
  full = "Too many editors are open on phigros.tools, try again later.",
  elsewhere = "The editor was opened on another device of this profile, which took this one's place.",
  expired = "The PIN expired, so pick the browser's window again for a new one.",
  tries = "That was the last try, so pick the browser's window again for a new PIN.",
  slow = "There were too many requests in a minute: wait a little before trying again.",
  budget = "This pair sent more than phigros.tools relays in an hour, so it ended: pair again in an hour.",
  pin = "The PIN typed in the browser was wrong, it can be typed again.",
  ["update-game"] = "This Phigros++ is older than phigros.tools' editor: update it to pair.",
  ["update-window"] = "The browser's editor is older than this Phigros++: reload its page to pair.",
}

-- the button's label, which says on its own how the pairing stands
function Pair.label(s)
  if not s.desk then return "Pair" end
  if s.pin then return "PIN " .. s.pin end
  if not s.paired then return "Pair" end
  if s.file then return ("%s %d%%"):format(s.file.id and "File" or "Song", 100 * s.file.got // s.file.size) end
  return s.sync == "receiving" and "Receiving chart" or s.sync == "idle" and "Offline" or "Paired"
end

local function windowOf(desk, tag)
  for _, w in ipairs(desk.windows) do
    if w.tag == tag then return w end
  end
end

-- what the panel shows, top to bottom: texts { text, size, colour }, windows to pick { window }, a bar { bar } and
-- buttons { button, fn }
local function contents(link)
  local s, items = link.state(), {}
  local function text(value, size, colour) items[#items + 1] = { text = value, size = size or 40, colour = colour } end
  local function button(label, fn) items[#items + 1] = { button = label, fn = fn } end
  local desk = s.desk
  if not s.signed then
    text(Pair.ERRORS["no-profile"])
  elseif not desk then
    text(s.error and Pair.ERRORS[s.error] or "Connecting to phigros.tools...", 40, s.error and C.red or C.dim)
  elseif s.paired then
    local w = windowOf(desk, desk.paired)
    text(("Paired with window %s, %s"):format(desk.paired, w and w.name or ""), 48)
    if s.sync == "idle" then
      text("The browser is offline, and the pair waits five minutes for it to come back.", 40, C.dim)
    elseif s.asking then
      text(("The browser is asking which %s to keep."):format(s.asking == "project" and "project"
        or "version of this project"), 40, C.dim)
    elseif s.sync == "receiving" then
      text("The project is arriving from the browser.", 40, C.dim)
    end
    local lost, file = s.lost, s.file
    if lost then
      local what = lost.id or "the song's file"
      text(lost.why == "none" and ("The browser doesn't have %s to send."):format(what)
        or ("%s arrived damaged."):format(lost.id or "The song's file"), 40, C.red)
    end
    if file then
      text(("Receiving %s, %.1f of %.1f MB"):format(file.id or "the song", file.got / 2 ^ 20, file.size / 2 ^ 20), 40,
        C.dim)
      items[#items + 1] = { bar = file.got / file.size }
    end
    if s.big > 0 then
      text(("%d file%s over 8 MB stay%s in the browser."):format(s.big, s.big == 1 and "" or "s",
        s.big == 1 and "s" or ""), 40, C.dim)
    end
    if s.sync ~= "idle" and s.transport.sound ~= "game" then
      text("The sound plays in the browser while the game follows in silence.", 40, C.dim)
      button("Hear it here", function() link.transport({ hear = true }) end)
    end
    button("Unpair", link.unpair)
  elseif s.pin and desk.asked then
    text(s.pin, 260)
    text(("Type this PIN in window %s on phigros.tools. It has %d tr%s left."):format(desk.asked.window,
      desk.asked.tries, desk.asked.tries == 1 and "y" or "ies"), 44)
    button("Cancel", link.unpair)
  elseif #desk.windows == 0 then
    text("Open the editor on phigros.tools in a browser signed in to this profile, and its window shows up here.")
  else
    text("Pick your browser's window by the letter it shows, then type in it the PIN shown here.", 40, C.dim)
    for _, w in ipairs(desk.windows) do items[#items + 1] = { window = w, fn = function() link.pair(w.tag) end } end
  end
  return items
end

local function keyOf(items)
  local parts = {}
  for i, item in ipairs(items) do
    local w = item.window
    parts[i] = w and table.concat({ w.tag, w.name, w.ip, w.country or "", tostring(w.near) }, " ")
      or item.text or item.button or ("%.3f"):format(item.bar)
  end
  return table.concat(parts, "\n")
end

local tappable = kit.tappable

local function label(parent, font, pos, size, value, colour, alignment, pivot)
  local t = kit.text(parent, "editor-pair-text", font, pos, { 0, 0 }, size, alignment or 3, pivot) -- MiddleLeft
  t.text, t.color, t.supportRichText = value, colour or C.white, false
  return t
end

local function draw(root, font, width, items)
  local x, y, wide = 220, 1080 - 190, width - 440
  for _, item in ipairs(items) do
    if item.text then
      local t = label(root, font, { x, y }, item.size, item.text, item.colour, 0, { 0, 1 }) -- UpperLeft
      t.transform.sizeDelta, t.horizontalOverflow = { wide, item.size * 2 }, 0 -- Wrap
      y = y - t.preferredHeight - 24
    elseif item.bar then
      kit.rect(root, "editor-pair-track", { x, y }, { wide, 12 }, C.faint, { 0, 1 })
      kit.rect(root, "editor-pair-fill", { x, y }, { wide * item.bar, 12 }, C.white, { 0, 1 })
      y = y - 48
    elseif item.window then
      local w, high = item.window, 150
      local shape = kit.bar(root, "editor-pair-window", { x, y }, { wide, high }, C.faint)
      label(shape.transform, font, { 70, high / 2 }, 110, w.tag, C.white, 4, { 0.5, 0.5 }) -- MiddleCenter
      label(shape.transform, font, { 170, high / 2 + 28 }, 44, w.name)
      label(shape.transform, font, { 170, high / 2 - 30 }, 32, w.country and w.ip .. " · " .. w.country or w.ip, C.dim)
      label(shape.transform, font, { wide - high * SLOPE - 40, high / 2 }, 32,
        w.near and "Same network as this device" or "Another network", w.near and C.green or C.dim, 5, { 1, 0.5 })
      tappable(shape, item.fn)
      y = y - high - 24
    else
      local shape = kit.bar(root, "editor-pair-button", { x, y }, { 340, 80 }, C.faint)
      label(shape.transform, font, { (340 - 80 * SLOPE) / 2, 40 }, 34, item.button, C.white, 4, { 0.5, 0.5 })
      tappable(shape, item.fn)
      x = x + 380
    end
  end
end

local shown -- the panel open: { panel, root, key, font, width, link }

-- the panel over a canvas (width wide, with the font of its scene), until it's closed with its back arrow
function Pair.open(canvas, width, font, link)
  local panel = kit.panel(canvas, "editor-pair", function() shown = nil end, 1)
  kit.backdrop(panel.transform, "editor-pair-backdrop")
  -- the editor's lane and timeline read fingers themselves: the panel takes them
  kit.touch(panel.transform, { began = function() end, moved = function() end, ended = function() end })
  local back = kit.rect(panel.transform, "editor-pair-back", { 20, 1080 - 66 }, { 130, 110 }, { 0, 0, 0, 0 })
  tappable(back, panel.close, "back")
  kit.onBack(panel.transform, panel.close)
  kit.rect(panel.transform, "editor-pair-arrow", { 60, 1080 - 66 }, { 56, 56 }, C.white).sprite = kit.icon("arrow-left")
  label(panel.transform, font, { 220, 1080 - 66 }, 56, "Pair with a browser")
  shown = { panel = panel, font = font, width = width, link = link }
end

on("update", function()
  if not shown then return end
  if not il2cpp.alive(shown.panel.transform) then shown = nil end -- gone with its scene
  if not shown or shown.panel.closing then return end
  local items = contents(shown.link)
  local key = keyOf(items)
  if key == shown.key then return end
  shown.key = key
  if shown.root then UE.Object.Destroy(shown.root.gameObject) end
  local root = kit.group(shown.panel.transform, "editor-pair-content")
  shown.root = root
  draw(root, shown.font, shown.width, items)
end)

return Pair
