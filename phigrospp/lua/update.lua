-- updates from github releases, offered in a toast on the chapter screen (see the wiki's Updates page). a release's
-- phigrospp.version is its bundle's first line, with each platform's games as "android:4.0.1.2", the newest last

local ui = phigrospp.ui
local STABLE = "https://github.com/ggmolly/PhigrosPlusPlus/releases/latest/download/"
local TAGGED = "https://github.com/ggmolly/PhigrosPlusPlus/releases/download/%s/"
-- github's latest release is never a pre-release, so betas are found in the newest releases
local RELEASES = "https://api.github.com/repos/ggmolly/PhigrosPlusPlus/releases?per_page=10"
-- on ios the game is patched again on phigros.tools
local IOS = phigrospp.platform == "ios"
local INSTALLER = IOS and "https://phigros.tools/phigrospp?device=ios"
  or "https://github.com/ggmolly/PhigrosPlusPlus-Installer/releases/latest"
local SKIPPED = phigrospp.root .. "/skipped" -- the last version the player skipped
-- the version before this one's minor: What's new tells what came since
local major, minor = phigrospp.version:match("^(%d+)%.(%d+)")
local BEFORE = ("%d.%d.0"):format((major * 1000 + minor - 1) // 1000, (minor - 1) % 1000)
-- the row shown while checking, as high as the game's rows, its line where they write theirs, and its text's size
local CHECKING_ROW, CHECKING_LINE, CHECKING_FONT = 150, 120, 40

local channel = setting("Updates channel", "Stable", { "Stable", "Beta", category = "Updates",
  hint = "Beta gets new features first" })

-- the version offered, where its files are, the game of the app it needs, whether it goes back from a beta, its notes,
-- whether its toast waits for the chapter screen and what dismisses it, then how the check goes
local latest, source, game, back, notes, prompt, dismiss, checking, failed
-- what a player going back from a beta is told
local BETA = " Replays recorded on the beta may not open in it."

local number = phigrospp.versionNumber

local function skipped()
  local file = io.open(SKIPPED, "rb")
  if not file then return nil end
  file:close()
  return phigrospp.read(SKIPPED)
end

-- downloads the bundle in a dialog with a progress bar, then reloads into it
local function install()
  local request, why, box
  request = phigrospp.fetch("GET", source .. "phigrospp.bundle", nil, function(status, data)
    if not request then return end -- canceled
    local version
    if status == 200 then
      -- check refuses a bundle older than the running one: going back, the C side checks it at the reload instead
      if back then version = latest else version, why = phigrospp.check(data) end
    elseif status == 0 then
      why = (source:find(phigrospp.site, 1, true) and "phigros.tools" or "GitHub") .. " can't be reached"
    else
      why = ("error %d"):format(status)
    end
    if version then
      -- going back to the built-in version, the built-in bundle runs once the downloaded one is gone
      if back and number(version) <= number(phigrospp.app) then
        os.remove(phigrospp.root .. "/bundle")
      else
        phigrospp.write(phigrospp.root .. "/bundle", data)
      end
      toast((back and "Phigros++ back to " or "Phigros++ updated to ") .. version)
      phigrospp.reload()
    end
    box.close(version ~= nil)
  end, 0)
  box = { title = "Phigros++ " .. latest, message = "Downloading", yes = false, no = "Cancel",
    progress = function()
      local length, got = request:GetResponseHeader("Content-Length"), request.downloadedBytes // 1024
      if not length then return 0, "Downloading" end
      local total = tonumber(length) // 1024
      return got / total, ("Downloading, %d of %d KB"):format(got, total)
    end }
  if ui.confirm(box) then return end
  if why then
    return ui.confirm({ title = "The update failed", message = ("Nothing was changed (%s)."):format(why), yes = "OK", no = false })
  end
  local cancelled = request
  request = nil
  cancelled:Abort()
end

-- the update the player agreed to
local function accept()
  if not game then return install() end
  -- the installer that installed this app, on this channel, else its download on the release page (on ios, the patch of
  -- this channel on phigros.tools)
  if not phigrospp.launch("sh.molly.phigrosplusplus.installer", { channel = channel() }) then
    CS.UnityEngine.Application.OpenURL(IOS and channel() == "Beta" and INSTALLER .. "&channel=beta" or INSTALLER)
  end
end

-- what accept() does, for its button
local function accepting()
  if game then return IOS and "Open phigros.tools" or "Open the installer" end
  return back and "Go back" or "Update"
end

-- the notes of the releases after a version, newest first, nil without any or when phigros.tools can't be reached. from
-- a coroutine
local function notesAfter(version)
  local betas = channel() == "Beta" and "&channel=beta" or ""
  local status, body = phigrospp.request("GET", "/api/releases?after=" .. version .. betas)
  local list = status == 200 and phigrospp.json.decode(body).notes or {}
  return list[1] and list
end

local view = ui.view("phigrospp-news")

-- the screen of release notes, turning a circle until it's given some
local function show(list)
  view.show("news")
  view.part("news", tostring(list), function(root)
    view.back(root, view.hide)
    view.titles(root, { "What's new" }, "What's new")
    if not list then return ui.spinner(root, "phigrospp-news-spinner", { view.width / 2, view.height / 2 }, 96) end
    if latest then
      view.action(root, { view.width - 440, view.top + 38 }, 380, accepting(), function()
        view.hide()
        accept()
      end)
    end
    local scroll = ui.list(root, "phigrospp-news-list", { 0, 0 }, { view.width, view.top - 84 }, math.floor(view.width * 0.7))
    local add = ui.document(scroll, ui.menuFont(), 0, "/releases/")
    for _, note in ipairs(list) do
      add({ { kind = "heading", level = 2, spans = { { text = "Phigros++ " .. note.phigrospp } }, note = note.date },
        { kind = "heading", level = 3, spans = { { text = note.title } } } })
      add(note.blocks)
    end
  end)
end

-- the popup offering the latest version, from a coroutine
local function offer()
  local message = notes and notes[1].summary or "A new version of Phigros++ is ready to download."
  if game then
    message = (IOS and "This update for Phigros %s is patched into the game again on phigros.tools."
      or "This update for Phigros %s is installed with the Phigros++ Installer."):format(game) .. (back and BETA or "")
  elseif back then
    message = ("Go back to the stable Phigros++ %s?" .. BETA):format(latest)
  end
  local answer = ui.confirm({ title = "Phigros++ " .. latest, no = "Skip", yes = accepting(), message = message,
    grid = notes and { columns = 1, height = 96, cells = { { label = "What's new", colour = ui.colours.white,
      tap = function() ui.close("news") end, on = function() return false end } } } })
  if answer == "news" then return show(notes) end
  if answer then return accept() end
  phigrospp.write(SKIPPED, latest)
end

row(CHECKING_ROW, function(area, font)
  local label = ui.text(area, "phigrospp-update-checking", font, { 0, 0 }, { 0, 0 }, CHECKING_FONT, 3, { 0, 0.5 })
  label.text = "Checking for updates"
  local size, gap = CHECKING_FONT, CHECKING_FONT / 2
  local left = (area.rect.m_Width - size - gap - label.preferredWidth) / 2 -- MiddleLeft
  ui.spinner(area, "phigrospp-update-spinner", { left + size / 2, CHECKING_LINE }, size)
  label.transform.anchoredPosition = { left + size + gap, CHECKING_LINE }
end, { category = "Updates", shown = function() return checking end })
link(function() return ((back and "Go back to" or "Update to") .. " Phigros++ %s"):format(latest) end, offer,
  { category = "Updates", shown = function() return latest ~= nil end })

-- nothing waits on the player: the toast opens the popup when tapped, and goes with the chapter screen
local function announce()
  prompt = nil
  dismiss = toast((back and "Tap to go back to Phigros++ %s" or "Phigros++ %s is out, tap to update"):format(latest),
    { seconds = 10, tap = offer })
end

on("scene", function(name)
  if dismiss then dismiss() end
  dismiss = nil
  if prompt and name == "ChapterSelector" then announce() end
end)

-- what a release's version line offers here: its version, and the game of its app when it needs a newer app
local function offered(line)
  local native, version, words = line:match("^phigros%+%+ (%d+) (%S+) (.-)%s*$")
  local newest, runs
  for platform, listed in words:gmatch("(%a+):(%S+)") do
    if platform == phigrospp.platform then newest, runs = listed, runs or listed == phigrospp.game end
  end
  -- the release runs on the patch of phigrospp/PATCH and later ones, 1.13.0's when it's from before that file. an app
  -- from before it too has a native number (24, phigrospp.native) and takes a bundle with the same one only
  local oldest = words:match("patch:" .. phigrospp.platform .. ":(%S+)") or "1.13.0"
  local patched = number(phigrospp.app) >= number(oldest)
    and (not phigrospp.native or phigrospp.native == tonumber(native))
  runs = runs and patched
  -- a player who left a beta for Stable is offered the stable release though it's older
  local leaving = channel() == "Stable" and phigrospp.version:find("-beta.", 1, true)
  local function wanted(than) return number(version) > number(than) or leaving and version ~= than end
  if runs and wanted(phigrospp.version) then return version end
  if newest and wanted(phigrospp.app) and (newest ~= phigrospp.game or not patched) then return version, newest end
end

-- fetches the version line of the release at base, then done(version, game) with what it offers, or
-- done(nil, nil, true) when there's none
local function check(base, done)
  phigrospp.fetch("GET", base .. "phigrospp.version", nil, function(status, line)
    if status ~= 200 then
      print(("update: no release found (%d)"):format(status))
      return done(nil, nil, true)
    end
    done(offered(line))
  end)
end

local function found(version, base, needs, unreachable)
  checking, failed = false, unreachable
  if not version then return end
  latest, source, game, back = version, base, needs, number(version) < number(phigrospp.version)
  coroutine.wrap(function()
    local list = notesAfter(phigrospp.version)
    if latest == version then notes = list end -- the channel may be another meanwhile
  end)()
  if skipped() == latest then return end
  if scene() == "ChapterSelector" then announce() else prompt = true end
end

local function stable()
  check(STABLE, function(version, needs, unreachable) found(version, STABLE, needs, unreachable) end)
end

-- the newest release, beta or not. one needing a newer app is installed with the installer, or patched on
-- phigros.tools, on their Beta channel
local function beta()
  phigrospp.fetch("GET", RELEASES, nil, function(status, body)
    if status ~= 200 then return stable() end
    local tag
    for _, release in ipairs(phigrospp.json.decode(body)) do
      if not tag or number(release.tag_name:sub(2)) > number(tag:sub(2)) then tag = release.tag_name end
    end
    local base = TAGGED:format(tag)
    check(base, function(version, needs)
      if version then found(version, base, needs) else stable() end
    end)
  end)
end

local function update()
  checking, failed = true, false
  if channel() == "Stable" then stable() else beta() end
end

link("Couldn't check for updates, try again", update, { category = "Updates", shown = function() return failed end })
link("What's new", function()
  show()
  local list = notesAfter(BEFORE)
  if not view.shown() then return end -- closed meanwhile
  if list then return show(list) end
  view.hide()
  toast("The release notes can't be loaded")
end, { category = "Updates" })

if not IOS then
  link("Restart the game", function()
    if ui.confirm({ title = "Restart the game?", message = "Phigros++ closes, then opens again.", yes = "Restart" }) then
      phigrospp.reboot()
    end
  end, { category = "Updates" })
end

on("setting", function(_, _, key)
  if key ~= "core/Updates channel" then return end
  if dismiss then dismiss() end
  latest, source, game, back, notes, prompt, dismiss = nil, nil, nil, nil, nil, nil, nil
  update()
end)

update()
