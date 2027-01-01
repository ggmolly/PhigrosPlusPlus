-- the charts' illustrations: the small one of their site for the wall, and a large one for the chart opened

local UE = CS.UnityEngine
local kit = phigrospp.ui
local C = kit.colours
local SLOPE = CS.SettingItemsManager.InverseSlope
local LARGE, WAIT = 1280, 20 -- how wide a large one is asked for, and the seconds it may take to come

local P = {}
-- by url: the small ones, their files, which are blurred from, and who asked for one still on its way
local textures, files, blurred, waiting = {}, {}, {}, {}

-- a texture of a picture's bytes, its pixels on the gpu only. a small one shows at about its size, without mipmaps
local function load(bytes, mipmaps)
  local texture = UE.Texture2D(2, 2, 4, mipmaps) -- RGBA32
  UE.ImageConversion.LoadImage(texture, il2cpp.bytes(bytes), true)
  texture.hideFlags = 32 -- DontUnloadUnusedAsset
  return texture
end

-- done(texture) once the small one is there, in this same call when it already is
function P.small(chart, done)
  local url = chart.thumbnail
  if textures[url] then return done(textures[url]) end
  if not url then return end
  if waiting[url] then return table.insert(waiting[url], done) end
  waiting[url] = { done }
  phigrospp.fetch("GET", url, nil, function(status, body)
    local asked = waiting[url]
    if not asked then return end -- freed meanwhile
    waiting[url] = nil
    -- a webp is read by the system, where it can
    local picture = status == 200 and (chart.webp and phigrospp.webp(body) or not chart.webp and body)
    if not picture then return end
    textures[url], files[url] = load(picture, false), picture
    for _, each in ipairs(asked) do each(textures[url]) end
  end)
end

-- the small one blurred, to go behind the chart opened. nil while it isn't there
function P.blur(chart)
  local url = chart.thumbnail
  if not files[url] then return end
  blurred[url] = blurred[url] or load(phigrospp.jpg(files[url], 256, 144, true), false)
  return blurred[url]
end

-- lets go of every small one and blur, once nothing shows them
function P.free()
  for _, kept in ipairs({ textures, blurred }) do
    for _, texture in pairs(kept) do UE.Object.Destroy(texture) end
  end
  textures, files, blurred, waiting = {}, {}, {}, {}
end
on("unload", P.free)

-- the small one filling a slanted bar whatever its shape, faded in once it's there. returns what shows another texture
-- in its place, the small one again without any
function P.bar(parent, pos, size, chart)
  local shape = kit.bar(parent, "phigrospp-fancharts-picture", pos, size, C.faint)
  shape.gameObject:AddComponent(UE.UI.Mask)
  local lean = size[2] * SLOPE
  local art = kit.place(shape.transform, "phigrospp-fancharts-art", UE.UI.RawImage, { (size[1] - lean) / 2, size[2] / 2 },
    { size[1] + lean, size[2] }, { 0.5, 0.5 })
  art.color = { 1, 1, 1, 0 }
  local function show(texture)
    texture = texture or textures[chart.thumbnail]
    if not il2cpp.alive(art) then return end
    art.texture, art.color = texture, texture and C.white or { 1, 1, 1, 0 }
    if not texture then return end
    local scale = math.max((size[1] + lean) / texture.width, size[2] / texture.height)
    art.transform.sizeDelta = { texture.width * scale, texture.height * scale }
  end
  local now = true
  P.small(chart, function(texture)
    show(texture)
    if not now and il2cpp.alive(art) then kit.animate(art, { from = { alpha = 0 }, seconds = 0.25 }) end
  end)
  now = false
  return show
end

-- done(texture) with the large one, the cover of a downloaded chart (dir) or the site's, which isn't downloaded over
-- mobile data. whoever asks destroys it. returns what gives it up
function P.large(chart, dir, done)
  if dir then
    done(load(phigrospp.read(dir .. "/cover.jpg"), true))
    return function() end
  end
  local given, request
  if chart.picture and UE.Application.internetReachability ~= 1 then -- carrier data
    request = phigrospp.fetch("GET", chart.picture, nil, function(status, body)
      request = nil
      local picture = status == 200 and not given and (chart.webp and phigrospp.webp(body, LARGE) or not chart.webp and body)
      if picture then done(load(picture, true)) end
    end, WAIT)
  end
  return function()
    given = true
    if request then request:Abort() end
  end
end

return P
