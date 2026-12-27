-- updates from github releases, offered in a toast on the chapter screen (see the wiki's Updates page). a release's
-- phigrospp.version is its bundle's first line, with each platform's games as "android:4.0.1.2", the newest last

local ui = phigrospp.ui
local STABLE = "https://github.com/ggmolly/PhigrosPlusPlus/releases/latest/download/"
local TAGGED = "https://github.com/ggmolly/PhigrosPlusPlus/releases/download/%s/"
-- github's latest release is never a pre-release, so betas are found in the newest releases
local RELEASES = "https://api.github.com/repos/ggmolly/PhigrosPlusPlus/releases?per_page=10"
-- on ios the game is patched again on phigros.tools
local INSTALLER = phigrospp.platform == "ios" and "https://phigros.tools/phigrospp?device=ios"
  or "https://github.com/ggmolly/PhigrosPlusPlus-Installer/releases/latest"
local SKIPPED = phigrospp.root .. "/skipped" -- the last version the player skipped
-- the row shown while checking, as high as the game's rows, its line where they write theirs, and its text's size
local CHECKING_ROW, CHECKING_LINE, CHECKING_FONT = 150, 120, 40

local channel = setting("Updates channel", "Stable", { "Stable", "Beta", category = "Updates",
  hint = "Beta gets new features first" })

-- the version offered, where its release's files are, the game of its app when it needs a newer app, whether it goes
-- back from a beta, whether its toast waits for the chapter screen, what dismisses that toast, and whether a check is
-- on its way
local latest, source, game, back, prompt, dismiss, checking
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
  local request, why
  request = phigrospp.fetch("GET", source .. "phigrospp.bundle", nil, function(status, data)
    if not request then return end -- cancelled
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
    ui.close(version ~= nil)
  end, 0)
  local installed = ui.confirm({ title = "Phigros++ " .. latest, message = "Downloading", yes = false, no = "Cancel",
    progress = function()
      local length, got = request:GetResponseHeader("Content-Length"), request.downloadedBytes // 1024
      if not length then return 0, "Downloading" end
      local total = tonumber(length) // 1024
      return got / total, ("Downloading, %d of %d KB"):format(got, total)
    end })
  if installed then return end
  if why then
    return ui.confirm({ title = "The update failed", message = ("Nothing was changed (%s)."):format(why), yes = "OK", no = false })
  end
  local cancelled = request
  request = nil
  cancelled:Abort()
end

-- the popup offering the latest version, from a coroutine
local function offer()
  if game then
    local ios = phigrospp.platform == "ios"
    if ui.confirm({ title = "Phigros++ " .. latest, no = "Skip", yes = ios and "Open phigros.tools" or "Open the installer",
          message = (ios and "This update for Phigros %s is patched into the game again on phigros.tools."
            or "This update for Phigros %s is installed with the Phigros++ Installer."):format(game)
            .. (back and BETA or "") }) then
      -- the installer that installed this app, on this channel, else its download on the release page (on ios, the
      -- patch of this channel on phigros.tools)
      if not phigrospp.launch("sh.molly.phigrosplusplus.installer", { channel = channel() }) then
        CS.UnityEngine.Application.OpenURL(ios and channel() == "Beta" and INSTALLER .. "&channel=beta" or INSTALLER)
      end
      return
    end
  elseif ui.confirm({ title = "Phigros++ " .. latest, no = "Skip", yes = back and "Go back" or "Update",
        message = back and ("Go back to the stable Phigros++ %s?" .. BETA):format(latest)
          or "A new version of Phigros++ is ready to download." }) then
    return install()
  end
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
  local native, version, games = line:match("^phigros%+%+ (%d+) (%S+) (.-)%s*$")
  native = tonumber(native)
  local newest, runs
  for platform, listed in games:gmatch("(%a+):(%S+)") do
    if platform == phigrospp.platform then newest, runs = listed, runs or listed == phigrospp.game end
  end
  -- on ios, a game patched before the release's hooks (phigrospp/HOOKS) can't hook all its bundle does
  local patched = phigrospp.platform ~= "ios" or number(phigrospp.app) >= number(games:match("hooks:(%S+)"))
  runs = runs and native == phigrospp.native and patched
  -- a player who left a beta for Stable is offered the stable release though it's older
  local leaving = channel() == "Stable" and phigrospp.version:find("-beta.", 1, true)
  local function wanted(than) return number(version) > number(than) or leaving and version ~= than end
  if runs and wanted(phigrospp.version) then return version end
  if newest and wanted(phigrospp.app)
    and (native ~= phigrospp.native or newest ~= phigrospp.game or not patched) then
    return version, newest
  end
end

-- fetches the version line of the release at base, then done(version, game) with what it offers
local function check(base, done)
  phigrospp.fetch("GET", base .. "phigrospp.version", nil, function(status, line)
    if status ~= 200 then
      print(("update: no release found (%d)"):format(status))
      return done()
    end
    done(offered(line))
  end)
end

local function found(version, base, needs)
  checking = false
  if not version then return end
  latest, source, game, back = version, base, needs, number(version) < number(phigrospp.version)
  if skipped() == latest then return end
  if scene() == "ChapterSelector" then announce() else prompt = true end
end

local function stable() check(STABLE, function(version, needs) found(version, STABLE, needs) end) end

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
  checking = true
  if channel() == "Stable" then stable() else beta() end
end

on("setting", function(label)
  if label ~= "Updates channel" then return end
  if dismiss then dismiss() end
  latest, source, game, back, prompt, dismiss = nil, nil, nil, nil, nil, nil
  update()
end)

update()
