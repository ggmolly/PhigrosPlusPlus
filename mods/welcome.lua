-- an empty save (no RKS) is welcomed once a launch with the ways this device has to bring the player's own over, until
-- a play gives it some RKS or the player has a profile, whose save sync.lua offers. a button of the Profile page shows
-- the same ways whatever the save

local ui, UE = phigrospp.ui, CS.UnityEngine
local C = ui.colours
local IOS = phigrospp.platform == "ios"
local TAPTAP = phigrospp.game ~= "4.0.1.2" -- synced with TapTap's global cloud, which closed
local GAME = "/data/data/com.PigeonGames.Phigros/shared_prefs/com.PigeonGames.Phigros.v2.playerprefs.xml"

-- on a rooted device the PlayerPrefs file of Phigros is copied as root over Phigros++'s own, then the app is killed,
-- since quitting would write its prefs back over it. the copy takes the owner and SELinux label of its folder
local function copy()
  -- unity strips Application.identifier on android, the app's data folder is named after its package
  local data = phigrospp.private():match("^(.*)/files$")
  local app, dir = data:match("[^/]+$"), data .. "/shared_prefs"
  local to = ("%s/%s.v2.playerprefs.xml"):format(dir, app)
  local script = ("test -f %s && cp %s %s && chown $(stat -c %%u:%%g %s) %s && chmod 660 %s && chcon $(stat -c %%C %s) %s"
    .. " && am force-stop %s"):format(GAME, GAME, to, dir, to, to, dir, to, app)
  if not ui.confirm({ title = "Copy your save from Phigros?", yes = "Copy my save",
        message = "Records, unlocks and settings are copied with root access and replace those of Phigros++. Phigros "
          .. "itself is left as it is. Phigros++ closes once it's done, open it again." }) then
    return
  end
  io.popen(("su -c '%s'"):format(script)):close()
  -- still running: the copy didn't happen
  ui.confirm({ title = "Couldn't copy the save", yes = "OK", no = false,
    message = "Root access was refused, or Phigros has no save on this device." })
end

local function taptap()
  if ui.confirm({ title = "Bring your save over with TapTap", yes = "Open Profile", no = "Not now",
        message = "1. Update Phigros, open its Settings, then Profile. Log in with TapTap and tap Sync Now.\n"
          .. "2. In Phigros++, log in on the same page with the same account, tap Sync Now and choose Cloud Save.\n"
          .. "It takes a Chinese TapTap account (taptap.cn), made from your phone number on the login page, which is in "
          .. "Chinese. Global accounts no longer work." }) then
    phigrospp.openTab("Profile")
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
    table.insert(cells, 1, tile("cloud", "Use TapTap", "From its cloud", rooted and C.white or C.green, taptap))
  end
  if rooted then
    table.insert(cells, 1, tile("badge-check", "Copy my save", "With root access", C.green, copy))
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
