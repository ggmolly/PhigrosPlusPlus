-- phigrospp.ui.document: the blocks phigros.tools makes of a mod's README or a release's notes (Block in its
-- web/src/mods.ts), drawn down a slanted list as it's scrolled to them

local UE = CS.UnityEngine
local kit = phigrospp.ui
local C, SLOPE = kit.colours, CS.SettingItemsManager.InverseSlope
local TITLE = 36 -- the characters of a heading that fit a section's header
local CLIPS = 2 -- the videos that play, the others show their poster

local posters = {} -- path -> Texture

-- shows a poster of phigros.tools in a RawImage once it's downloaded
local function poster(view, path)
  local function show()
    if not il2cpp.alive(view) then return end
    view.color = C.white
    kit.fit(view, posters[path])
  end
  if posters[path] then return show() end
  phigrospp.request("GET", path, nil, function(status, body)
    if status ~= 200 then return end
    posters[path] = posters[path] or phigrospp.texture(body)
    show()
  end)
end

-- a picture as wide and high as given over the middle of a slanted frame placed as kit.bar's, which cuts it: a clip or
-- a poster of phigros.tools, by their paths (either can be nil). returns the frame
function kit.picture(parent, name, pos, box, picture, path, clip)
  local frame = kit.bar(parent, name, pos, box, C.dark)
  frame.gameObject:AddComponent(UE.UI.Mask)
  local middle = { (box[1] - box[2] * SLOPE) / 2, box[2] / 2 }
  if clip then
    kit.video(frame.transform, name .. "-clip", middle, picture, phigrospp.site .. clip, posters[path], { 0.5, 0.5 })
  elseif path then
    local view = kit.place(frame.transform, name .. "-poster", UE.UI.RawImage, middle, picture, { 0.5, 0.5 })
    view.color = { 0, 0, 0, 0 }
    poster(view, path)
  end
  return frame
end

-- how many characters the game counts in a text: its strings are utf-16
local function units(value)
  local n = 0
  for _, c in utf8.codes(value) do n = n + (c > 0xFFFF and 2 or 1) end
  return n
end

-- spans as the game's rich text, and their links: { from = the place of the link's first character in that
-- text, count =, url = }. the only tags are ours: a "<" of theirs is kept from starting one
local function rich(spans, bold)
  local parts, links, at = {}, {}, bold and 3 or 0 -- after the "<b>" around a bold text
  for i, span in ipairs(spans) do
    local t = span.text:gsub("<", "<\u{200B}")
    local colour = (span.code or span.link) and ("<color=%s>"):format(span.code and "#ffd9a0" or "#8fdcff") or ""
    local open = (span.bold and "<b>" or "") .. (span.italic and "<i>" or "") .. colour
    if span.link then links[#links + 1] = { from = at + #open, count = units(t), url = span.link } end
    parts[i] = open .. t .. (colour ~= "" and "</color>" or "") .. (span.italic and "</i>" or "") .. (span.bold and "</b>" or "")
    at = at + units(parts[i])
  end
  local value = table.concat(parts)
  return bold and "<b>" .. value .. "</b>" or value, links
end

-- a link is one of Phigros++'s own (another mod to install), or a page for the browser
local function follow(url)
  if url:find("^phigrospp:") then return phigrospp.emit("link", url) end
  UE.Application.OpenURL(url)
end

-- tap areas over the links of a text, a line of it each. the game says where its characters are (tags count as
-- characters without a width) once it drew the text
local function linked(t, links)
  local generator, scale = t.cachedTextGenerator, t.pixelsPerUnit
  local chars, lines = generator.characters, generator.lines
  for _, found in ipairs(links) do
    for i = 0, lines.Count - 1 do
      local line = lines:get_Item(i)
      local next = i + 1 < lines.Count and lines:get_Item(i + 1).startCharIdx or chars.Count
      local from, to = math.max(found.from, line.startCharIdx), math.min(found.from + found.count, next) - 1
      if from <= to then
        local first, last = chars:get_Item(from), chars:get_Item(to)
        local area = kit.rect(t.transform, "phigrospp-document-link", { first.cursorPos.x / scale, (line.topY - line.height) / scale },
          { (last.cursorPos.x + last.charWidth - first.cursorPos.x) / scale, line.height / scale }, { 0, 0, 0, 0 }, { 0, 0 })
        kit.tappable(area, function() follow(found.url) end)
      end
    end
  end
end

-- blocks down a slanted list (kit.list's) from y, their pictures from folder, but the one the page shows. returns
-- add(blocks): a first heading of level 1 is the page's title, not drawn
function kit.document(list, font, y, folder, shown)
  local body, width = list.rows, list.width
  local column = width - 80 -- a high block's end stays within the slant
  local waiting, parts, clips = {}, {}, 0

  local function draw(block, first)
    local root = kit.group(body, "phigrospp-document-part")
    local part = { root = root, top = y, on = true }
    parts[#parts + 1] = part
    local function at(x, down) return { x - (y + (down or 0)) * SLOPE, -y - (down or 0) } end
    -- a text wrapping from its top left corner, and the height it takes. markup is only read when it's ours (see
    -- rich), and before the height is: tags would count as text
    local function flowed(place, wide, fontSize, value, colour, markup)
      local t = kit.text(root, "phigrospp-document-text", font, place, { wide, 0 }, fontSize, 0, { 0, 1 }) -- UpperLeft
      t.horizontalOverflow, t.supportRichText, t.color, t.text = 0, markup or false, colour, value -- Wrap
      return t, t.preferredHeight
    end
    local function write(spans, indent, fontSize, colour, bold)
      local value, links = rich(spans, bold)
      local t, height = flowed(at(indent), column - indent, fontSize, value, colour, true)
      if #links > 0 then part.linking = { text = t, links = links } end
      return height
    end
    if block.kind == "heading" then
      local value = rich(block.spans)
      if block.level < 3 and units(value) <= TITLE then
        if not first or block.level > 1 then
          kit.heading(root, y, width, font, value, nil, block.note)
          y = y + kit.HEADER
        end
      elseif not first then
        y = y + 20
        y = y + write(block.spans, 0, 34, C.white, true) + 16
      end
    elseif block.kind == "text" then
      y = y + write(block.spans, 0, 28, block.colour or C.white) + 18
    elseif block.kind == "item" then
      local indent = block.depth * 40
      local mark = kit.text(root, "phigrospp-document-mark", font, at(indent, 18), { 0, 0 }, 28, 3) -- MiddleLeft
      mark.text, mark.color = block.mark, C.dim
      y = y + write(block.spans, indent + 48, 28, C.white) + 10
    elseif block.kind == "quote" then
      local height = write(block.spans, 28, 28, C.dim)
      kit.bar(root, "phigrospp-document-quote", at(0), { 6, height }, C.dim)
      y = y + height + 18
    elseif block.kind == "code" then
      local t, height = flowed(at(24, 16), column - 40, 24, block.text, { 1, 0.85, 0.63, 1 })
      kit.bar(root, "phigrospp-document-code", at(0), { width, height + 32 }, C.faint)
      t.transform:SetAsLastSibling()
      y = y + height + 32 + 18
    elseif block.kind == "rule" then
      kit.rect(root, "phigrospp-document-rule", at(0, 10), { width, 2 }, C.faint, { 0, 1 })
      y = y + 40
    elseif block.poster ~= shown then
      -- as wide as it is, within the column and 480 high, its left and right ends cut to the slant
      local scale = math.min(1, column / block.width, 480 / block.height)
      local box = { block.width * scale, block.height * scale }
      part.plays = block.clip and clips < CLIPS
      if part.plays then clips = clips + 1 end
      kit.picture(root, "phigrospp-document-picture", at(0), { box[1] - box[2] * SLOPE, box[2] }, box,
        folder .. block.poster, part.plays and folder .. block.clip)
      y = y + box[2] + 24
    end
    part.bottom = y
  end

  local function fit() list.content.sizeDelta = { 0, y + 60 } end

  -- blocks are drawn a screen before they show, and hidden once they're a screen away. a hidden video would stop
  local function frame()
    local seen, high = list.content.anchoredPosition.y, list.transform.rect.m_Height
    local from, to = seen - high, seen + 2 * high
    while waiting[1] and y < to do
      local next = table.remove(waiting, 1)
      draw(next.block, next.first)
      fit()
    end
    for _, part in ipairs(parts) do
      local on = part.plays or part.bottom > from and part.top < to
      if on ~= part.on then
        part.root.gameObject:SetActive(on)
        part.on = on
      end
      local linking = part.linking
      if on and linking and linking.text.cachedTextGenerator.lines.Count > 0 then
        part.linking = nil
        linked(linking.text, linking.links)
      end
    end
  end

  fit()
  kit.everyFrame({ transform = list.transform, frame = frame })
  return function(blocks)
    for i, block in ipairs(blocks) do waiting[#waiting + 1] = { block = block, first = i == 1 } end
  end
end
