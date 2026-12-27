-- what the editing screen's parts are drawn with: plates to tap, rows of them, and pools of rects placed again each
-- frame. `W.font` is the screen's, set as it's built

local kit = phigrospp.ui

local W = {}
W.WHITE, W.DIM, W.FAINT, W.DARK = kit.colours.white, kit.colours.dim, kit.colours.faint, kit.colours.dark
W.LIT = { 0.56, 0.86, 1, 1 } -- the browser's selection colour

-- rects made once and placed again each frame, only those placed showing: { put(x, y, w, h, colour), done() }. a
-- pool draws over the ones made before it
function W.pool(parent, name)
  local p, items, used = {}, {}, 0
  parent = kit.group(parent, name)
  function p.put(x, y, w, h, colour)
    used = used + 1
    local it = items[used]
    if not it then
      it = { image = kit.rect(parent, name, { x, y }, { w, h }, colour, { 0.5, 0.5 }), on = true }
      items[used] = it
    end
    if not it.on then it.image.enabled, it.on = true, true end
    local t = it.image.transform
    if it.x ~= x or it.y ~= y then t.anchoredPosition, it.x, it.y = { x, y }, x, y end
    if it.w ~= w or it.h ~= h then t.sizeDelta, it.w, it.h = { w, h }, w, h end
    if it.colour ~= colour then it.image.color, it.colour = colour, colour end
  end
  function p.done()
    for i = used + 1, #items do
      if items[i].on then items[i].image.enabled, items[i].on = false, false end
    end
    used = 0
  end
  return p
end

-- a plate running fn when tapped, with a text or one of kit.icon's: { plate, text or icon, light(on) }
function W.button(parent, x, y, w, h, label, fn)
  local b = { plate = kit.rect(parent, "editor-button", { x, y }, { w, h }, W.FAINT, { 0, 0.5 }) }
  kit.tappable(b.plate, fn)
  if label.icon then
    local size = math.min(w, h) * 0.6
    b.icon = kit.rect(b.plate.transform, "editor-icon", { w / 2, h / 2 }, { size, size }, W.WHITE, { 0.5, 0.5 })
    b.icon.sprite = kit.icon(label.icon)
  else
    -- a long label gets smaller to fit its plate. 4 is MiddleCenter
    local size = math.min(30, h * 0.4, w * 1.6 / #label)
    b.text = kit.text(b.plate.transform, "editor-label", W.font, { w / 2, h / 2 }, { 0, 0 }, size, 4, { 0.5, 0.5 })
    b.text.text = label
  end
  -- lit, or dim when it does nothing now
  function b.light(on, off)
    if b.on == on and b.off == off then return end
    b.on, b.off = on, off
    b.plate.color = on and W.LIT or W.FAINT
    local ink = on and W.DARK or off and W.DIM or W.WHITE
    if b.icon then b.icon.color = ink else b.text.color = ink end
  end
  return b
end

-- a row of buttons filling w from x, each { label, fn }
function W.row(parent, x, y, w, h, buttons)
  local gap, list = 8, {}
  local each = (w - gap * (#buttons - 1)) / #buttons
  for i, b in ipairs(buttons) do
    list[i] = W.button(parent, x + (i - 1) * (each + gap), y, each, h, b[1], b[2])
  end
  return list
end

-- the value after `value` in a list, its first after the last
function W.cycle(list, value)
  for i, v in ipairs(list) do
    if v == value then return list[i % #list + 1] end
  end
  return list[1]
end

return W
