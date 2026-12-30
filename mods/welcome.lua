-- an empty save (no RKS) is welcomed once a launch with the ways this device has to bring the player's own over, until
-- a play gives it some RKS or the player has a profile, whose save sync.lua offers. a button of the Profile page shows
-- the same ways whatever the save

local ui, UE = phigrospp.ui, CS.UnityEngine
local C = ui.colours
local IOS = phigrospp.platform == "ios"
local TAPTAP = phigrospp.game ~= "4.0.1.2" -- synced with TapTap's global cloud, which closed
local GAME = "/data/data/com.PigeonGames.Phigros/shared_prefs/com.PigeonGames.Phigros.v2.playerprefs.xml"
-- on a jailbroken ios device, where the installer's tweak found the save of Phigros
local TWEAK = os.getenv("PHIGROSPP_GAME_SAVE")

-- the game starts over with the save it now has, as it does after loading one of TapTap's cloud
local function again()
  CS.GameInformation.DestroyMainForRestart()
  UE.SceneManagement.SceneManager.LoadScene("BootScene")
end

-- unity encodes the names and texts of its android prefs as in urls
local function decoded(text) return (text:gsub("%%(%x%x)", phigrospp.unhex)) end

local function copy()
  if not ui.safeDialog({ title = "Copy your save from Phigros?", yes = "Copy my save",
        message = "Records, unlocks and settings are copied and replace those of Phigros++, which then goes back to its "
          .. "title screen. Phigros itself is left as it is." }) then return end
  if TWEAK then
    phigrospp.write(phigrospp.private() .. "/bring-save", "") -- the tweak copies the save when it sees this file
    return after(1, again)
  end
  local file = io.popen(("su -c 'cat %s'"):format(GAME))
  local save = file:read("a")
  file:close()
  if not save:find("</map>", 1, true) then
    return ui.confirm({ title = "Couldn't copy the save", yes = "OK", no = false,
      message = "Root access was refused, or Phigros has no save on this device." })
  end
  local prefs = UE.PlayerPrefs
  prefs.DeleteAll()
  for name, text in save:gmatch('<string name="(.-)">(.-)</string>') do prefs.SetString(decoded(name), decoded(text)) end
  for name, number in save:gmatch('<int name="(.-)" value="(.-)"') do prefs.SetInt(decoded(name), tonumber(number)) end
  prefs.Save()
  again()
end

local frame -- the Profile page's, once it was opened

-- logs in to TapTap, then the page shows what it does after the game's own login
local function logIn()
  local user = require("taptap")()
  if user and frame and il2cpp.alive(frame) then
    frame.notLoginPanel:SetActive(false)
    frame.loggedInPanel:SetActive(true)
    frame.userIdText.text = "ID: " .. user:get_Item("shortId")
    frame.setting:RefreshDeleteAccountButtonState()
  end
  return user
end

-- the page's own button logs in this way too
local function take(self)
  frame = self
  frame.loginButton.onClick = UE.UI.Button.ButtonClickedEvent()
  phigrospp.click(frame.loginButton, logIn)
end

if TAPTAP then
  hook(CS.StatsFrameController, "Start", { after = take })
  on("load", function()
    local open = UE.Object.FindObjectOfType(CS.StatsFrameController)
    if open then take(open) end
  end)
end

local function taptap()
  if ui.confirm({ title = "Bring your save over with TapTap", yes = "Log in", no = "Not now",
        message = "1. Update Phigros, open its Settings, then Profile. Log in with TapTap and tap Sync Now.\n"
          .. "2. Log in here with the same account, then tap Sync Now and choose Cloud Save.\n"
          .. "It takes a Chinese TapTap account (taptap.cn), made from your phone number on the login page, which is in "
          .. "Chinese. Global accounts no longer work." }) and logIn() then
    phigrospp.openTab("Profile")
    toast("Logged in: tap Sync Now, then choose Cloud Save")
  end
end

-- a tile closes the popup and runs fn after it
local function tile(icon, label, note, colour, fn)
  return { icon = ui.icon(icon), label = label, colour = colour, tap = function() ui.close(fn) end,
    on = function() return false end, note = function() return note end }
end

local function choose(title, no, message)
  local rebuild = tile("pencil", "Rebuild my save", "On phigros.tools", C.white)
  -- the popup stays under the browser: the rebuilt save comes by signing in
  rebuild.tap = function() UE.Application.OpenURL(phigrospp.site .. "/rebuild") end
  local cells = { rebuild }
  if not phigrospp.tag() then
    table.insert(cells, 1, tile("users", "Sign in", "With my profile", C.white, phigrospp.signIn))
  end
  local rooted = not IOS and io.popen("command -v su"):read("l")
  if TAPTAP then
    table.insert(cells, 1, tile("cloud", "Use TapTap", "From its cloud", (rooted or TWEAK) and C.white or C.green, taptap))
  end
  if rooted or TWEAK then
    table.insert(cells, 1, tile("badge-check", "Copy my save", rooted and "With root access" or "From Phigros", C.green, copy))
  end
  local chosen = ui.confirm({ title = title, yes = false, no = no, message = message,
    grid = { columns = #cells, height = 190, cells = cells } })
  if chosen then chosen() end
end

local function welcome()
  choose("Welcome to Phigros++", "Start fresh", "Phigros++ is an app of its own, so it starts with an empty save. If "
    .. "you already played Phigros, bring yours over:")
end

button("Bring my save over", function()
  choose("Bring your save over", "Cancel", "Phigros++ is an app of its own, with a save of its own. If you already "
    .. "played Phigros, bring yours over:")
end, { tab = "Profile" })

local seen
on("scene", function(name)
  if seen or name ~= "ChapterSelector" then return end
  seen = true
  if not phigrospp.tag() and CS.CloudSaveSummary.FromLocalSave().RankingScore == 0 then coroutine.wrap(welcome)() end
end)
