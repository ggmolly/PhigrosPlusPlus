-- the ios side of the platform api (android.lua has the same functions). phigrospp.thermal, refreshRate and webp come
-- from ios.zig, prompt and prompted from prompt.m, phigrospp.effects from effects.zig. an app patched before 1.15.0 has
-- no objc (objc.lua): the clipboard is its share sheet, and its file picker answers like a player backing out
if phigrospp.platform ~= "ios" then return end

local UE = CS.UnityEngine
local objc = phigrospp.objc

-- shows one of the system's screens over the game's
local function present(controller)
  local top = objc.UIApplication:sharedApplication():delegate():window():rootViewController()
  top:presentViewController_animated_completion_(controller, true, nil)
end

-- the system's share sheet for a text
function phigrospp.share(text)
  if not objc then
    UE.GUIUtility.systemCopyBuffer = text
    toast("Copied to the clipboard")
    return
  end
  local sheet = objc.UIActivityViewController:alloc()
    :initWithActivityItems_applicationActivities_(objc.array(text), nil)
  -- an ipad shows it as a bubble, which needs a place: the middle of the screen, without an arrow
  local bubble = sheet:popoverPresentationController()
  if bubble then
    local view = objc.UIApplication:sharedApplication():delegate():window()
    local size = view:bounds()
    bubble:setSourceView_(view)
    bubble:setSourceRect_({ size[3] / 2, size[4] / 2, 0, 0 })
    bubble:setPermittedArrowDirections_(0)
  end
  present(sheet)
end

function phigrospp.feature() return false end

-- other apps can't be opened by name on ios
function phigrospp.launch() return false end

-- an app can't open itself again on ios: the game starts over from its title screen, as it does after loading a save of
-- TapTap's cloud
function phigrospp.reboot()
  CS.GameInformation.DestroyMainForRestart()
  UE.SceneManagement.SceneManager.LoadScene("BootScene")
end

-- on("link") hears of a link as on android, once engine.lua gave every(). an app patched before links has no opened()
if phigrospp.opened then
  on("load", function()
    every(0.5, function()
      local link = phigrospp.opened()
      if link then phigrospp.emit("link", link) end
    end)
  end)
end

-- unity paces the frames itself on ios (CADisableMinimumFrameDurationOnPhone, set by scripts/ipa.ts, unlocks 120 Hz)
function phigrospp.frameRate() end

-- unity strips Application.targetFrameRate's getter on ios, where it caps the rate the game asks for (380) at the
-- screen's top one
phigrospp.targetFrameRate = phigrospp.refreshRate

function phigrospp.system() return UE.SystemInfo.operatingSystem end

-- a debugger attached is how ios runs the hooks the IPA doesn't hold (JIT), so it tells nothing
function phigrospp.tool() end

-- Library/ is the app's own, unlike Documents/ which the Files app shows
function phigrospp.private() return os.getenv("HOME") .. "/Library" end

-- ios.zig keeps 16 random bytes in the keychain, which a reinstall doesn't empty. nil while it's locked
local keychain = phigrospp.deviceId
function phigrospp.deviceId()
  local id = keychain()
  return id and phigrospp.hex(id)
end

-- discord shows a game's status on ios only through the player's account, linked once (phigrospp.discordAccount): the
-- sdk (put next to phigros++ by scripts/ipa.ts) asks them in the discord app, and its tokens are kept in private()
local DISCORD = 1581744158765220013 -- the application of phigros.tools' bot
local READY = 3 -- Discord_Client_Status_Ready
local TOKENS = phigrospp.private() .. "/discord"
phigrospp.presenceAvailable = CS.System.IO.File.Exists(UE.Application.dataPath .. "/../Frameworks/libdiscord_partner_sdk.dylib")
-- tokens: { access, refresh, when the access one expires }. wanted: the status to show once connected. fresh: the
-- access token came since the last connection, so it's not renewed again when refused
local discord, tokens, ready, wanted, linking, refreshing, fresh

local function keep(access, refresh, expires)
  tokens = access and { access, refresh, expires }
  if tokens then phigrospp.write(TOKENS, table.concat(tokens, "\n")) else os.remove(TOKENS) end
end

-- an unlink or a refresh going on leaves nothing to renew
local function renew()
  if not tokens or refreshing then return end
  refreshing = true
  discord.refresh(tokens[2])
end

-- a refresh token refused means the player removed phigros++ from discord's authorized apps
local function answered(kind, a, b, n)
  if kind == "token" then
    if linking then toast("Discord linked") end
    linking, refreshing = false, false
    keep(a, b, os.time() + n)
    fresh = true
    discord.connect(a)
  elseif kind == "failed" and linking then
    linking = false
    toast("Discord wasn't linked: " .. a)
  elseif kind == "failed" and refreshing then
    refreshing = false
    keep(nil)
    toast("Discord was unlinked, link it again in the settings")
  elseif kind == "failed" and not fresh then
    renew() -- the access token was refused when connecting
  elseif kind == "expiring" then
    renew()
  elseif kind == "status" then
    ready = n == READY
    if ready then
      fresh = false
      discord.presence(DISCORD, wanted)
    end
  end
end

local function start()
  if discord then return end
  discord = phigrospp.discord
  discord.start(DISCORD)
  on("update", function()
    for _, event in ipairs(discord.run() or {}) do answered(event[1], event[2], event[3], event[4]) end
  end)
end

function phigrospp.discordAccount(link)
  if link == nil then return tokens ~= nil end
  start()
  if link then
    -- a second authorization at once would free the first one's secret under it (discord.zig)
    if linking then return end
    linking = true
    discord.link()
  else
    discord.unlink(tokens[1])
    keep(nil)
    ready = false
  end
end

function phigrospp.presence(status)
  wanted = status
  if ready then discord.presence(DISCORD, status) end
end

if phigrospp.presenceAvailable then
  local saved = io.open(TOKENS, "rb")
  if saved then
    local access, refresh, expires = saved:read("a"):match("^(.-)\n(.-)\n(%d+)$")
    saved:close()
    tokens = { access, refresh, tonumber(expires) }
    start()
    -- an access token lasts 7 days, one about to expire is renewed before connecting
    if tokens[3] - os.time() < 86400 then renew() else discord.connect(access) end
  end
else
  phigrospp.discordAccount = nil
end

-- ios's file picker for these mime types, as android.lua's: its bytes and name, nil and why when it can't be read,
-- nothing when the player backs out. asCopy leaves a copy in the app's tmp/, read then removed
local picking, picker
local CAP = 32 << 20

local function picked(...)
  local back, answer = picking, table.pack(...)
  picking = nil
  after(0, function() back(table.unpack(answer, 1, answer.n)) end)
end

local function read(path)
  local file, why = io.open(path, "rb")
  if not file then return nil, why end
  local data = file:seek("end") <= CAP and file:seek("set") and file:read("a")
  file:close()
  os.remove(path)
  if not data then return nil, "it's bigger than 32 MB" end
  return data, path:match("[^/]+$")
end

function phigrospp.pick(...)
  local _, main = coroutine.running()
  assert(not main, "phigrospp.pick waits for the player: call it from a button's function or a coroutine")
  if not objc then return end
  picker = picker or objc.delegate("PhigrosppPicker", {
    ["documentPicker:didPickDocumentsAtURLs:"] = { "v@:@@", function(_, urls)
      picked(read(urls:firstObject():path():UTF8String()))
    end },
    ["documentPickerWasCancelled:"] = { "v@:@", function() picked() end },
  })
  local types = objc.array()
  for _, mime in ipairs({ ... }) do
    local group = mime:match("^(%a+)/%*$") -- audio/* and image/* are types of their own here
    types:addObject_(group and objc.UTType:typeWithIdentifier_("public." .. group) or objc.UTType:typeWithMIMEType_(mime))
  end
  local controller = objc.UIDocumentPickerViewController:alloc():initForOpeningContentTypes_asCopy_(types, true)
  controller:setDelegate_(picker)
  present(controller)
  return phigrospp.wait(function(back) picking = back end) -- of two taps the last is answered, by the first's picker
end
