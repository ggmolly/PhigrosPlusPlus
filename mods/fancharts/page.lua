-- a chart opened from the wall, over it: its illustration between those of its neighbors, what its site says of it and
-- what to do with it

local UE = CS.UnityEngine
local kit, P, L = phigrospp.ui, require("pictures"), require("library")
local C = kit.colours
local SLOPE = CS.SettingItemsManager.InverseSlope
local SOFT = { 1, 1, 1, 0.7 }
local COVER = { 800, 440 }
local BUTTON, GAP = 240, 16
local SETTLED, STILL = 0.2, 0.4 -- seconds a chart stays open before it's blurred behind, and shown in large
local SAID = 160 -- characters of a description at most, a line shows less

local function date(chart)
  local y, m, d = chart.date:match("^(%d+)%-(%d+)%-(%d+)")
  return (os.date("%b %d, %Y", os.time({ year = y, month = m, day = d, hour = 12 })):gsub(" 0", " "))
end

-- opens the i-th of charts. plate(chart) says its level, actions(chart) what can be done with it: { { label, fn, lit } },
-- and have() gives the charts downloaded. returns draw(), for when that changed, and close()
return function(V, charts, i, plate, actions, have)
  local page, picked, turn, details = {}, nil, 0, nil
  local covers, large, giveUp = {}, nil, nil

  -- the small illustration again, a large one is too heavy to keep
  local function release()
    turn = turn + 1
    if giveUp then giveUp() end
    if large then
      covers[picked]()
      UE.Object.Destroy(large)
    end
    large, giveUp = nil, nil
  end

  local panel = kit.panel(V.stage(), "phigrospp-fancharts-page", nil, 1)
  local root = panel.transform
  local behind = kit.backdrop(root, "phigrospp-fancharts-backdrop")

  function page.close()
    release()
    panel.close()
  end

  V.back(root, page.close)
  V.titles(root, { "Fan charts" }, "Fan charts")

  function page.draw()
    if not il2cpp.alive(root) then return end
    if details then UE.Object.Destroy(details.gameObject) end
    details = kit.group(root, "phigrospp-fancharts-details")
    local chart, middle, wide = charts[picked], V.width / 2, V.width - 2 * V.left
    V.text(details, { middle, 434 }, 46, chart.title, C.white, 4, { 0.5, 0.5 }, wide * 0.8) -- MiddleCenter
    V.text(details, { middle, 380 }, 28, chart.artist, SOFT, 4, { 0.5, 0.5 }, wide * 0.8)
    local tiles = {
      { chart.charter, "Charter", 2 },
      { chart.illustrator, "Illustrator", 2 },
      { chart.rating > 0 and ("%.1f / 5"):format(chart.rating * 5) or "-", "Rating" },
      { date(chart), "Published", 1.5 },
      { L.SITES[chart.site].name, "Site" },
    }
    if chart.plays then table.insert(tiles, 4, { ("%d"):format(chart.plays), "Plays" }) end
    V.tiles(details, { V.left, 338 }, wide, tiles)
    local x = V.width - V.left
    for _, each in ipairs(actions(chart)) do
      x = x - BUTTON
      V.action(details, { x, 190 }, BUTTON, each[1], function() each[2](chart) end, each[3])
      x = x - GAP
    end
    local says = (chart.description or ""):gsub("%s+", " ")
    says = says:sub(1, (utf8.offset(says, SAID) or #says + 1) - 1)
    V.text(details, { V.left, 152 }, 26, says, C.dim, 3, nil, x - V.left - 40)
  end

  local function open(now)
    if panel.closing then return end -- the cards may still settle as the page slides out
    release()
    picked = now
    local chart, mine = charts[now], turn
    page.draw()
    local function still(seconds, fn)
      after(seconds, function()
        if turn == mine and il2cpp.alive(root) then fn() end
      end)
    end
    still(SETTLED, function()
      behind(P.blur(chart)) -- the menu's until the small one comes, if it does
      P.small(chart, function()
        if turn == mine then behind(P.blur(chart)) end
      end)
    end)
    still(STILL, function()
      local own = have()[chart.key]
      giveUp = P.large(chart, own and own.dir, function(texture)
        large = texture
        covers[now](texture)
      end)
    end)
  end

  kit.carousel(root, "phigrospp-fancharts-covers", { 0, 700 }, { V.width, COVER[2] }, { count = #charts, width = COVER[1],
    at = i, select = open, card = function(card, at)
      covers[at] = P.bar(card, { 0, COVER[2] }, COVER, charts[at])
      V.plate(card, { (50 - COVER[2]) * SLOPE, 50 }, { 150, 50 }, C[charts[at].level], 30, plate(charts[at]))
    end })
  return page
end
