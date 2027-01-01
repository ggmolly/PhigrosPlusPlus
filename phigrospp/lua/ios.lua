-- the ios side of the platform api (android.lua has the same functions). phigrospp.thermal, refreshRate and webp come
-- from ios.zig, prompt and prompted from prompt.m, phigrospp.effects from effects.zig
if phigrospp.platform ~= "ios" then return end

-- a downloaded bundle hooking methods this app's patch has no room for gives way to the built-in one, before anything
-- hooks (this runs right after prelude). skipped, so an older built-in update.lua doesn't offer it again
if phigrospp.version ~= phigrospp.app
  and phigrospp.versionNumber(phigrospp.app) < phigrospp.versionNumber(phigrospp.bundle.HOOKS:match("%S+")) then
  phigrospp.write(phigrospp.root .. "/skipped", phigrospp.version)
  os.remove(phigrospp.root .. "/bundle")
  phigrospp.reload()
  error(("Phigros++ %s needs the game patched again, back to %s"):format(phigrospp.version, phigrospp.app), 0)
end

local UE = CS.UnityEngine

-- no share sheet without objective-c, the text goes to the clipboard instead
function phigrospp.share(text)
  UE.GUIUtility.systemCopyBuffer = text
  toast("Copied to the clipboard")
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

-- no file picker without objective-c: it answers like a player backing out of android's
function phigrospp.pick() end
