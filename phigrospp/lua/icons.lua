-- phigrospp.ui.icon(name): a Lucide icon (lucide.dev) as a white sprite, tinted by the Image showing it. the icons are
-- the markup of lucide-static 1.60.0's svg files, its license is at the end. a mod can give another one's svg instead

local SIZE, STROKE = 96, 1.5 -- pixels, and the stroke width in lucide's 24 by 24 box, thinner than its 2 like the game's
local CURVE, ARC = 8, math.pi / 16 -- segments per curve, and radians per arc segment

local LUCIDE = {
  ["arrow-left"] = [[<path d="m12 19-7-7 7-7" /><path d="M19 12H5" />]],
  ["badge-check"] = [[<path d="M3.85 8.62a4 4 0 0 1 4.78-4.77 4 4 0 0 1 6.74 0 4 4 0 0 1 4.78 4.78 4 4 0 0 1 0 6.74 4 4 0 0 1-4.77 4.78 4 4 0 0 1-6.75 0 4 4 0 0 1-4.78-4.77 4 4 0 0 1 0-6.76Z" />
    <path d="m16 9-5.5 5.5L8 12" />]],
  check = [[<path d="M20 6 9 17l-5-5" />]],
  ["chevron-down"] = [[<path d="m6 9 6 6 6-6" />]],
  ["chevron-left"] = [[<path d="m15 18-6-6 6-6" />]],
  ["chevron-right"] = [[<path d="m9 18 6-6-6-6" />]],
  ["chevron-up"] = [[<path d="m18 15-6-6-6 6" />]],
  clock = [[<circle cx="12" cy="12" r="10" /><path d="M12 6v6l4 2" />]],
  cloud = [[<path d="M17.5 19H9a7 7 0 1 1 6.71-9h1.79a4.5 4.5 0 1 1 0 9Z" />]],
  copy = [[<rect width="14" height="14" x="8" y="8" rx="2" ry="2" />
    <path d="M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2" />]],
  crown = [[<path d="M11.562 3.266a.5.5 0 0 1 .876 0L15.39 8.87a1 1 0 0 0 1.516.294L21.183 5.5a.5.5 0 0 1 .798.519l-2.834 10.246a1 1 0 0 1-.956.734H5.81a1 1 0 0 1-.957-.734L2.02 6.02a.5.5 0 0 1 .798-.519l4.276 3.664a1 1 0 0 0 1.516-.294z" />
    <path d="M5 21h14" />]],
  download = [[<path d="M12 15V3" /><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" /><path d="m7 10 5 5 5-5" />]],
  eye = [[<path d="M2.062 12.348a1 1 0 0 1 0-.696 10.75 10.75 0 0 1 19.876 0 1 1 0 0 1 0 .696 10.75 10.75 0 0 1-19.876 0" />
    <circle cx="12" cy="12" r="3" />]],
  ["eye-off"] = [[<path d="M10.733 5.076a10.744 10.744 0 0 1 11.205 6.575 1 1 0 0 1 0 .696 10.747 10.747 0 0 1-1.444 2.49" />
    <path d="M14.084 14.158a3 3 0 0 1-4.242-4.242" />
    <path d="M17.479 17.499a10.75 10.75 0 0 1-15.417-5.151 1 1 0 0 1 0-.696 10.75 10.75 0 0 1 4.446-5.143" />
    <path d="m2 2 20 20" />]],
  ["fast-forward"] = [[<path d="M12 6a2 2 0 0 1 3.414-1.414l6 6a2 2 0 0 1 0 2.828l-6 6A2 2 0 0 1 12 18z" />
    <path d="M2 6a2 2 0 0 1 3.414-1.414l6 6a2 2 0 0 1 0 2.828l-6 6A2 2 0 0 1 2 18z" />]],
  globe = [[<circle cx="12" cy="12" r="10" /><path d="M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20" /><path d="M2 12h20" />]],
  layers = [[<path d="M12.83 2.18a2 2 0 0 0-1.66 0L2.6 6.08a1 1 0 0 0 0 1.83l8.58 3.91a2 2 0 0 0 1.66 0l8.58-3.9a1 1 0 0 0 0-1.83z" />
    <path d="M2 12a1 1 0 0 0 .58.91l8.6 3.91a2 2 0 0 0 1.65 0l8.58-3.9A1 1 0 0 0 22 12" />
    <path d="M2 17a1 1 0 0 0 .58.91l8.6 3.91a2 2 0 0 0 1.65 0l8.58-3.9A1 1 0 0 0 22 17" />]],
  ["loader-circle"] = [[<path d="M21 12a9 9 0 1 1-6.219-8.56" />]],
  lock = [[<rect width="18" height="11" x="3" y="11" rx="2" ry="2" /><path d="M7 11V7a5 5 0 0 1 10 0v4" />]],
  menu = [[<path d="M4 5h16" /><path d="M4 12h16" /><path d="M4 19h16" />]],
  minus = [[<path d="M5 12h14" />]],
  pause = [[<rect x="14" y="3" width="5" height="18" rx="1" /><rect x="5" y="3" width="5" height="18" rx="1" />]],
  pencil = [[<path d="M21.174 6.812a1 1 0 0 0-3.986-3.987L3.842 16.174a2 2 0 0 0-.5.83l-1.321 4.352a.5.5 0 0 0 .623.622l4.353-1.32a2 2 0 0 0 .83-.497z" />
    <path d="m15 5 4 4" />]],
  play = [[<path d="M5 5a2 2 0 0 1 3.008-1.728l11.997 6.998a2 2 0 0 1 .003 3.458l-12 7A2 2 0 0 1 5 19z" />]],
  plus = [[<path d="M5 12h14" /><path d="M12 5v14" />]],
  ["redo-2"] = [[<path d="m15 14 5-5-5-5" /><path d="M20 9H9.5A5.5 5.5 0 0 0 4 14.5A5.5 5.5 0 0 0 9.5 20H13" />]],
  ["refresh-cw"] = [[<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8" /><path d="M21 3v5h-5" />
    <path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74-2.74L3 16" /><path d="M8 16H3v5" />]],
  rewind = [[<path d="M12 6a2 2 0 0 0-3.414-1.414l-6 6a2 2 0 0 0 0 2.828l6 6A2 2 0 0 0 12 18z" />
    <path d="M22 6a2 2 0 0 0-3.414-1.414l-6 6a2 2 0 0 0 0 2.828l6 6A2 2 0 0 0 22 18z" />]],
  scissors = [[<circle cx="6" cy="6" r="3" /><path d="M8.12 8.12 12 12" /><path d="M20 4 8.12 15.88" />
    <circle cx="6" cy="18" r="3" /><path d="M14.8 14.8 20 20" />]],
  search = [[<path d="m21 21-4.34-4.34" /><circle cx="11" cy="11" r="8" />]],
  send = [[<path d="M14.536 21.686a.5.5 0 0 0 .937-.024l6.5-19a.496.496 0 0 0-.635-.635l-19 6.5a.5.5 0 0 0-.024.937l7.93 3.18a2 2 0 0 1 1.112 1.11z" />
    <path d="m21.854 2.147-10.94 10.939" />]],
  ["skip-back"] = [[<path d="M17.971 4.285A2 2 0 0 1 21 6v12a2 2 0 0 1-3.029 1.715l-9.997-5.998a2 2 0 0 1-.003-3.432z" />
    <path d="M3 20V4" />]],
  ["skip-forward"] = [[<path d="M21 4v16" />
    <path d="M6.029 4.285A2 2 0 0 0 3 6v12a2 2 0 0 0 3.029 1.715l9.997-5.998a2 2 0 0 0 .003-3.432z" />]],
  square = [[<rect width="18" height="18" x="3" y="3" rx="2" />]],
  star = [[<path d="M11.525 2.295a.53.53 0 0 1 .95 0l2.31 4.679a2.123 2.123 0 0 0 1.595 1.16l5.166.756a.53.53 0 0 1 .294.904l-3.736 3.638a2.123 2.123 0 0 0-.611 1.878l.882 5.14a.53.53 0 0 1-.771.56l-4.618-2.428a2.122 2.122 0 0 0-1.973 0L6.396 21.01a.53.53 0 0 1-.77-.56l.881-5.139a2.122 2.122 0 0 0-.611-1.879L2.16 9.795a.53.53 0 0 1 .294-.906l5.165-.755a2.122 2.122 0 0 0 1.597-1.16z" />]],
  ["square-check"] = [[<rect width="18" height="18" x="3" y="3" rx="2" /><path d="m16 9-5.5 5.5L8 12" />]],
  ["trash-2"] = [[<path d="M10 11v6" /><path d="M14 11v6" /><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6" />
    <path d="M3 6h18" /><path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2" />]],
  trophy = [[<path d="M10 14.66V17a1 1 0 0 1-1 1 2 2 0 0 0-2 2v2" /><path d="M14 14.66V17a1 1 0 0 0 1 1 2 2 0 0 1 2 2v2" />
    <path d="M17.916 10H19.5A2.5 2.5 0 0 0 22 7.5V5a1 1 0 0 0-1-1h-3" /><path d="M4 22h16" />
    <path d="M6 9a6 6 0 0 0 12 0V3a1 1 0 0 0-1-1H7a1 1 0 0 0-1 1z" /><path d="M6.084 10H4.5A2.5 2.5 0 0 1 2 7.5V5a1 1 0 0 1 1-1h3" />]],
  ["undo-2"] = [[<path d="M9 14 4 9l5-5" /><path d="M4 9h10.5a5.5 5.5 0 0 1 5.5 5.5a5.5 5.5 0 0 1-5.5 5.5H11" />]],
  ["user-plus"] = [[<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2" /><circle cx="9" cy="7" r="4" />
    <line x1="19" x2="19" y1="8" y2="14" /><line x1="22" x2="16" y1="11" y2="11" />]],
  users = [[<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2" /><path d="M16 3.128a4 4 0 0 1 0 7.744" />
    <path d="M22 21v-2a4 4 0 0 0-3-3.87" /><circle cx="9" cy="7" r="4" />]],
  x = [[<path d="M18 6 6 18" /><path d="m6 6 12 12" />]],
}

local function ellipse(cx, cy, rx, ry)
  return ("M%g %ga%g %g 0 1 0 %g 0a%g %g 0 1 0 %g 0"):format(cx - rx, cy, rx, ry, 2 * rx, rx, ry, -2 * rx)
end

-- every element drawn, as path data. others (the svg element around them) aren't drawn
local ELEMENTS = {
  path = function(a) return a.d end,
  line = function(a) return ("M%g %gL%g %g"):format(a.x1, a.y1, a.x2, a.y2) end,
  polyline = function(a) return "M" .. a.points end,
  polygon = function(a) return "M" .. a.points .. "z" end,
  circle = function(a) return ellipse(a.cx, a.cy, a.r, a.r) end,
  ellipse = function(a) return ellipse(a.cx, a.cy, a.rx, a.ry) end,
  rect = function(a)
    local x, y, w, h = a.x or 0, a.y or 0, a.width, a.height
    local rx, ry = math.min(a.rx or a.ry or 0, w / 2), math.min(a.ry or a.rx or 0, h / 2)
    local corner = ("a%g %g 0 0 1 %%g %%g"):format(rx, ry)
    return ("M%g %gh%g" .. corner .. "v%g" .. corner .. "h%g" .. corner .. "v%g" .. corner .. "z"):format(x + rx, y,
      w - 2 * rx, rx, ry, h - 2 * ry, -rx, ry, 2 * rx - w, -rx, -ry, 2 * ry - h, rx, -ry)
  end,
}

local ARGS = { m = 2, l = 2, h = 1, v = 1, c = 6, s = 4, q = 4, t = 2, a = 7, z = 0 }

-- the straight segments { ax, ay, bx, by } a path's data draws, curves and arcs cut into short ones
local function trace(d, segments)
  local x, y, sx, sy, cx, cy, qx, qy = 0, 0, 0, 0, 0, 0, 0, 0
  local function to(nx, ny)
    segments[#segments + 1] = { x, y, nx, ny }
    x, y = nx, ny
  end
  local function cubic(ax, ay, bx, by, ex, ey)
    local x0, y0 = x, y
    for i = 1, CURVE do
      local t = i / CURVE
      local u = 1 - t
      to(u ^ 3 * x0 + 3 * u * u * t * ax + 3 * u * t * t * bx + t ^ 3 * ex,
        u ^ 3 * y0 + 3 * u * u * t * ay + 3 * u * t * t * by + t ^ 3 * ey)
    end
    cx, cy = bx, by
  end
  local function quadratic(ax, ay, ex, ey)
    cubic(x + (ax - x) * 2 / 3, y + (ay - y) * 2 / 3, ex + (ax - ex) * 2 / 3, ey + (ay - ey) * 2 / 3, ex, ey)
    qx, qy = ax, ay
  end
  -- the svg 2 spec's endpoint to centre conversion (appendix b.2.4): the ellipse's centre and the angles it turns through
  local function arc(rx, ry, angle, large, sweep, ex, ey)
    if x == ex and y == ey then return end
    if rx == 0 or ry == 0 then return to(ex, ey) end
    local cos, sin = math.cos(math.rad(angle)), math.sin(math.rad(angle))
    local dx, dy = (x - ex) / 2, (y - ey) / 2
    local px, py = cos * dx + sin * dy, cos * dy - sin * dx
    local grow = math.sqrt(math.max(1, px * px / (rx * rx) + py * py / (ry * ry))) -- too small radii are scaled up
    rx, ry = math.abs(rx) * grow, math.abs(ry) * grow
    local k = math.sqrt(math.max(0, (rx * rx * ry * ry - rx * rx * py * py - ry * ry * px * px)
      / (rx * rx * py * py + ry * ry * px * px)))
    if large == sweep then k = -k end
    local ox, oy = k * rx * py / ry, -k * ry * px / rx
    local mx, my = cos * ox - sin * oy + (x + ex) / 2, sin * ox + cos * oy + (y + ey) / 2
    local from = math.atan((py - oy) / ry, (px - ox) / rx)
    local turn = math.atan((-py - oy) / ry, (-px - ox) / rx) - from
    if sweep == 1 and turn < 0 then turn = turn + 2 * math.pi end
    if sweep == 0 and turn > 0 then turn = turn - 2 * math.pi end
    local steps = math.ceil(math.abs(turn) / ARC)
    for i = 1, steps do
      local a = from + turn * i / steps
      local ux, uy = rx * math.cos(a), ry * math.sin(a)
      to(mx + cos * ux - sin * uy, my + sin * ux + cos * uy)
    end
  end
  for letter, args in d:gmatch("(%a)([^%a]*)") do
    local command, relative, n, i = letter:lower(), letter:match("%l") ~= nil, {}, 1
    for number in args:gmatch("[-+]?%d*%.?%d+") do n[#n + 1] = tonumber(number) end
    repeat
      local a, ox, oy = { table.unpack(n, i, i + ARGS[command] - 1) }, relative and x or 0, relative and y or 0
      i = i + ARGS[command]
      if command == "m" then
        x, y = ox + a[1], oy + a[2]
        sx, sy, command = x, y, "l" -- the pairs after a move draw lines
      elseif command == "l" then to(ox + a[1], oy + a[2])
      elseif command == "h" then to(ox + a[1], y)
      elseif command == "v" then to(x, oy + a[1])
      elseif command == "c" then cubic(ox + a[1], oy + a[2], ox + a[3], oy + a[4], ox + a[5], oy + a[6])
      elseif command == "s" then cubic(2 * x - cx, 2 * y - cy, ox + a[1], oy + a[2], ox + a[3], oy + a[4])
      elseif command == "q" then quadratic(ox + a[1], oy + a[2], ox + a[3], oy + a[4])
      elseif command == "t" then quadratic(2 * x - qx, 2 * y - qy, ox + a[1], oy + a[2])
      elseif command == "a" then arc(a[1], a[2], a[3], a[4], a[5], ox + a[6], oy + a[7])
      else to(sx, sy) end
      -- s and t mirror the last curve's control point, or start from the pen after anything else
      if command ~= "c" and command ~= "s" then cx, cy = x, y end
      if command ~= "q" and command ~= "t" then qx, qy = x, y end
    until i > #n
  end
end

-- the distance to the nearest segment minus half the stroke, in the sprite's pixels (see phigrospp.sprite). a segment
-- is skipped when the pixel is out of its box grown by the stroke, it can't touch the pixel
local function shape(markup)
  local segments, scale = {}, SIZE / 24
  for name, attributes in markup:gmatch("<(%a+)(.-)/?>") do
    local a = {}
    for key, value in attributes:gmatch('([%w-]+)="([^"]*)"') do a[key] = tonumber(value) or value end
    if ELEMENTS[name] then trace(ELEMENTS[name](a), segments) end
  end
  local half = STROKE * scale / 2
  local reach = half + 1
  for i, s in ipairs(segments) do
    -- lucide's y goes down, a texture's up
    local ax, ay, bx, by = s[1] * scale - SIZE / 2, SIZE / 2 - s[2] * scale, s[3] * scale - SIZE / 2, SIZE / 2 - s[4] * scale
    segments[i] = { ax, ay, bx - ax, by - ay, math.min(ax, bx) - reach, math.max(ax, bx) + reach,
      math.min(ay, by) - reach, math.max(ay, by) + reach }
  end
  -- phigrospp.sprite goes row by row, so the segments a row can touch are found once per row
  local row, near
  return function(x, y)
    if y ~= row then
      row, near = y, {}
      for _, s in ipairs(segments) do
        if y > s[7] and y < s[8] then near[#near + 1] = s end
      end
    end
    local nearest = reach
    for _, s in ipairs(near) do
      if x > s[5] and x < s[6] then
        local ex, ey, dx, dy = x - s[1], y - s[2], s[3], s[4]
        local length = dx * dx + dy * dy
        local t = length > 0 and math.max(0, math.min(1, (ex * dx + ey * dy) / length)) or 0
        nearest = math.min(nearest, math.sqrt((ex - t * dx) ^ 2 + (ey - t * dy) ^ 2))
      end
    end
    return nearest - half
  end
end

local icons = {}

function phigrospp.ui.icon(name)
  icons[name] = icons[name] or phigrospp.sprite(SIZE, shape(LUCIDE[name] or name))
  return icons[name]
end

--[[
ISC License

Copyright (c) 2026 Lucide Icons and Contributors

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

The arrow-left, clock, square, trash-2 and x icons are derived from the Feather project:

The MIT License (MIT)

Copyright (c) 2013-present Cole Bemis

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
]]
