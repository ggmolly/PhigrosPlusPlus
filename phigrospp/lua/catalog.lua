-- the Mods tab of the settings: the mods installed from GitHub (a switch each, a mark when a release is newer), the
-- ones phigros.tools lists as cards, then those of mods/. a row or a card opens the mod's page: its clip, what its
-- README says and what can be done with it. a repository's link in the clipboard, or a
-- phigrospp://install/<owner>/<name> link, installs any other mod behind a warning

local UE, IO = CS.UnityEngine, CS.System.IO
local kit, mods = phigrospp.ui, phigrospp.mods
local SLOPE = CS.SettingItemsManager.InverseSlope
local ROW, GAP, LINE = 128, 16, 72 -- a row's height, between two rows or cards, a line of text's
local PREVIEW, CARDS, CARD = 210, 3, 250 -- a row's preview's width, the cards side by side and their height
local BUTTON = 80
local HERO, SIDE = 430, 400 -- a mod's page: its preview's height, and the width of the buttons beside it
local MEDIA = "/catalog/" -- where phigros.tools has the pictures of the mods
local CHECK = 3600 -- seconds github's answer about a mod is kept for
local LOG = 60000 -- the bytes of the log shared, its end: a share sheet's text has a size limit
local WHITE, DIM, FAINT, NEW = { 1, 1, 1, 1 }, { 1, 1, 1, 0.5 }, { 1, 1, 1, 0.08 }, { 0.56, 0.86, 1, 1 }
local BLACK, CLEAR = { 0, 0, 0, 1 }, { 0, 0, 0, 0 }
local WARNING = "Nobody reviewed this mod. It can change how the game plays and looks. It can't reach your phigros.tools "
    .. "key or your files, and it asks you before it uses the internet."

local page -- the tab while the settings show it: { view =, font =, list =, rows = its objects, y = where the next goes }
local latest = {} -- repo -> the latest release of an installed mod that isn't of the catalog, from github
local readmes = {} -- repo -> its README's blocks
local link -- the repo of the link followed, until a menu can ask about it
local shown -- the mod's page while it's open
local redraw

local function size(bytes) return bytes < 1e6 and ("%d KB"):format(bytes // 1000 + 1) or ("%.1f MB"):format(bytes / 1e6) end

-- whether a mod's author is who the registry says: a mod of the catalog not installed yet (its release is checked
-- as it's installed), or an installed one whose release their key signed
local function verified(repo)
  local m, author = mods.installed[repo], mods.registry.authors[repo:match("^[^/]+")]
  return author ~= nil and (not m or m.key == phigrospp.hex(author))
end

-- the newest release known of a mod: the catalog's for its mods, github's for the others
local function newest(repo) return mods.catalog and mods.catalog[repo] or latest[repo] end

-- the release an installed mod can be updated to, nil when it has the newest or needs a newer Phigros++ for it
local function update(repo)
  local new = newest(repo)
  return new and new.version ~= mods.installed[repo].version and not phigrospp.samuelle.outdated(new.needs) and new or nil
end

-- what phigros.tools lists, then what github has for the installed mods it doesn't. done() runs once phigros.tools
-- answered or didn't
local function load(done)
  mods.refresh(function()
    for repo in pairs(mods.installed) do
      if not mods.registry.listed[repo] then
        mods.latest(repo, function(release)
          latest[repo] = release
          redraw()
        end, CHECK)
      end
    end
    done()
  end)
end

-- whether the player lets a downloaded mod do what it asks and they didn't grant it yet. from a coroutine
local function allows(ready)
  if #ready.asks == 0 then return true end
  local lines = {}
  for i, ask in ipairs(ready.asks) do
    lines[i] = ("%s.\nIts author says: \"%s\""):format(phigrospp.samuelle.told(ask.id), ask.why)
  end
  return kit.safeDialog({ title = ("Allow %s?"):format(ready.release.repo), danger = true,
    yes = "Allow and install", no = "Don't install", message = table.concat(lines, "\n") })
end

-- a mod of the catalog goes by its name, another by its repository
local function called(release) return release.name or release.repo end

-- downloads releases one after the other behind a progress bar, installs them and reloads into them. from a coroutine
local function install(releases)
  local at, job, failed, box, downloaded = 0, nil, nil, {}, {}
  local function step()
    at = at + 1
    local release = releases[at]
    if not release then return box.close(true) end
    job = mods.install(release, function(why, ready)
      if ready then
        downloaded[#downloaded + 1] = ready
        return step()
      end
      failed = ("%s wasn't installed: %s."):format(called(release), why)
      box.close(false)
    end)
  end
  box = { title = #releases == 1 and called(releases[1]) or "Updating mods", message = "Downloading", yes = false,
    no = "Cancel", progress = function()
      local release = releases[at]
      return job.progress(), #releases == 1 and ("Downloading %s"):format(size(release.size))
        or ("Downloading %s, %s"):format(called(release), size(release.size))
    end }
  step()
  local done = kit.confirm(box)
  if failed then
    kit.confirm({ title = "Mods", message = failed, yes = "OK", no = false })
  elseif not done then
    job.cancelled = true
    job.request:Abort()
  end
  local installed = {}
  for _, ready in ipairs(downloaded) do
    if allows(ready) then
      ready.install()
      installed[#installed + 1] = ready.release
    end
  end
  if #installed == 0 then return end
  toast(#installed == 1 and ("%s %s is installed"):format(called(installed[1]), installed[1].version)
    or ("%d mods are updated"):format(#installed), { icon = "check" })
  phigrospp.reload()
end

-- asks whether to install the mod a link names, behind a warning when it isn't of the catalog. from a coroutine
local function ask(repo)
  phigrospp.wait(load)
  local release, why = newest(repo), nil
  if not release then release, why = phigrospp.wait(function(done) mods.latest(repo, done) end) end
  why = why or phigrospp.samuelle.outdated(release.needs)
  if why then
    return kit.confirm({ title = repo, message = ("This mod can't be installed: %s."):format(why), yes = "OK", no = false })
  end
  local listed = mods.registry.listed[repo]
  if kit.safeDialog({ title = ("%s %s"):format(repo, release.version), yes = "Install", danger = not listed,
        message = listed and ("A mod of the catalog, %s to download."):format(size(release.size)) or WARNING }) then
    install({ release })
  end
end

-- the "Install from GitHub" row: the mod the clipboard names
local function paste()
  local repo = mods.repo(UE.GUIUtility.systemCopyBuffer or "")
  if repo then return ask(repo) end
  kit.confirm({ title = "Install from GitHub", yes = "OK", no = false,
    message = "Copy the link of a mod's GitHub repository, then tap here again." })
end

-- drawing ----------------------------------------------------------------------------------------------------------

-- texts never read markup: names and descriptions come from other people
local function text(parent, pos, fontSize, value, colour, alignment, pivot)
  local t = kit.text(parent, "phigrospp-mods-text", page.font, pos, { 0, 0 }, fontSize, alignment or 3, pivot) -- MiddleLeft
  t.text, t.color, t.supportRichText = value, colour, false
  return t
end

-- an error in a line, without its traceback and the place in the code it starts with
local function brief(err) return (err:match("[^\n]*"):gsub("^%S-:%d+: ", "")) end

-- a mod's preview, 16 by 9, covering a slanted frame
local function preview(parent, pos, box, path, clip)
  local wide = math.max(box[1] + box[2] * SLOPE, box[2] * 16 / 9)
  return kit.picture(parent, "phigrospp-mods-picture", pos, box, { wide, wide * 9 / 16 }, path and MEDIA .. path,
    clip and MEDIA .. clip)
end

-- a slanted button from its top left corner, white as the game's unless it's given another colour
local function plate(parent, pos, box, label, fn, colour, ink)
  local shape = kit.bar(parent, "phigrospp-mods-button", pos, box, colour or WHITE)
  text(shape.transform, { (box[1] - box[2] * SLOPE) / 2, box[2] / 2 }, 30, label, ink or BLACK, 4, { 0.5, 0.5 }) -- MiddleCenter
  kit.tappable(shape, fn)
  return shape
end

-- a line of facts about a mod at pos: its author's verified mark before them, its stars (once it has any) behind a
-- star after them
local function facts(parent, pos, fontSize, values, repo, stars)
  stars = stars and stars > 0 and stars
  local x = pos[1]
  if verified(repo) then
    kit.rect(parent, "phigrospp-mods-verified", pos, { fontSize * 1.1, fontSize * 1.1 }, NEW).sprite = kit.icon("badge-check")
    x = x + fontSize * 1.4
  end
  local line = text(parent, { x, pos[2] }, fontSize, table.concat(values, " · ") .. (stars and " ·" or ""), DIM)
  if not stars then return end
  x = x + line.preferredWidth + fontSize * 0.35
  kit.rect(parent, "phigrospp-mods-star", { x, pos[2] }, { fontSize * 0.9, fontSize * 0.9 }, DIM).sprite = kit.icon("star")
  text(parent, { x + fontSize * 1.15, pos[2] }, fontSize, tostring(stars), DIM)
end

local tappable = kit.tappable

-- a mod's page, in place of the list on the tab's own background and as slanted: its clip or poster under its name,
-- what can be done with it beside, then its README. it scrolls as a whole. the game's back button closes it (see the
-- hook below)
local function show(repo)
  local m, info, new = mods.installed[repo], mods.catalog and mods.catalog[repo], newest(repo)
  local newer, old = m and update(repo), new and phigrospp.samuelle.outdated(new.needs)
  local list, area = page.list.transform.gameObject, page.view.rect
  list:SetActive(false)
  shown = kit.panel(page.view, "phigrospp-mod", function()
    shown = nil
    if il2cpp.alive(list) then list:SetActive(true) end
  end, 0)
  kit.onBack(shown.transform, shown.close)
  local width = page.list.width
  local scroll = kit.list(shown.transform, "phigrospp-mod-page", { 0, 0 }, { area.m_Width, area.m_Height }, width)
  local body, wide = scroll.rows, width - SIDE - GAP
  local hero = preview(body, { 0, 0 }, { wide, HERO }, info and info.poster, info and info.clip).transform
  local lean, shade = HERO * SLOPE, 130
  kit.rect(hero, "phigrospp-mod-shade", { -lean, 0 }, { wide + lean, shade }, { 0, 0, 0, 0.75 }, { 0, 0 })
  text(hero, { 32 - (HERO - 84) * SLOPE, 84 }, 52, info and info.name or repo:match("/(.*)"), WHITE)
  facts(hero, { 32 - (HERO - 34) * SLOPE, 34 }, 28, { info and info.author or repo:match("^[^/]+"),
    newer and ("%s, %s is out"):format(m.version, new.version) or (m or new).version, size((m or new).size) }, repo,
    info and info.stars)

  -- stacked up from the preview's bottom, five of them fit. what the page is opened for comes first, where the song
  -- list has Play
  local down = HERO - BUTTON
  local function action(label, fn, ink, colour)
    plate(body, { wide + GAP - down * SLOPE, -down }, { SIDE, BUTTON }, label, fn, colour or FAINT, ink or WHITE)
    down = down - BUTTON - (HERO - 5 * BUTTON) / 4
  end
  if newer or not (m or old) then
    action(m and "Update" or "Install", function()
      shown.close() -- the download shows over the list
      install({ new })
    end, BLACK, WHITE)
  end
  local settings = m and phigrospp.tabOf(mods.folder(repo))
  if settings then
    action("Settings", function()
      shown.close()
      phigrospp.openTab(settings)
    end)
  end
  if m then
    action(m.enabled and "Disable" or "Enable", function()
      mods.enable(repo, not m.enabled)
      phigrospp.reload()
    end)
    action("Uninstall", function()
      if kit.safeDialog({ title = "Uninstall " .. repo, message = "Its settings are kept.", yes = "Uninstall",
            danger = true }) then
        mods.uninstall(repo)
        phigrospp.reload()
      end
    end, kit.danger)
  end
  action("GitHub", function() UE.Application.OpenURL("https://github.com/" .. repo) end)

  local add = kit.document(scroll, page.font, HERO + 36, MEDIA, info and info.poster)
  local function say(value, colour) add({ { kind = "text", spans = { { text = value } }, colour = colour } }) end
  if m and m.error then say(m.error:sub(1, 1500), kit.danger) end
  if old then say(("%s can't be installed: %s."):format(new.version, old), DIM) end
  local granted = {}
  for id in pairs(m and m.granted or {}) do granted[#granted + 1] = phigrospp.samuelle.told(id) end
  table.sort(granted)
  if #granted > 0 then say("You allowed it to:\n" .. table.concat(granted, "\n"), DIM) end
  local failure = mods.failures[repo]
  if failure then
    say(("Failed %d times since the game started, last with:\n%s"):format(failure.count, failure.message), kit.danger)
  end
  if not info then return say(WARNING) end
  if readmes[repo] then return add(readmes[repo]) end
  phigrospp.request("GET", ("/catalog/%s/readme.json"):format(repo), nil, function(status, answer)
    if status ~= 200 then return end
    readmes[repo] = phigrospp.json.decode(answer)
    add(readmes[repo])
  end)
end

-- keeps an object of the list, `height` high with the room under it
local function placed(object, height)
  page.rows[#page.rows + 1] = object.gameObject
  page.y = page.y + height
end

local function at(x) return { x - page.y * SLOPE, -page.y } end

local function header(label, icon)
  placed(kit.heading(page.list.rows, page.y, page.list.width, page.font, label, icon), kit.HEADER)
end

-- what there is to say of an empty section
local function line(value)
  placed(text(page.list.rows, { 8 - page.y * SLOPE, -page.y - LINE / 2 }, 30, value, DIM), LINE)
end

-- { label, fn } each, sharing the width of the rows
local function buttons(list)
  local wide = (page.list.width - GAP * (#list - 1)) / #list
  for i, b in ipairs(list) do
    placed(plate(page.list.rows, at((i - 1) * (wide + GAP)), { wide, BUTTON }, b[1], b[2]), i == #list and BUTTON + GAP or 0)
  end
end

-- a row: { title =, facts = (with repo =, stars =) or text =, poster =, mark = its button (mark.danger for an
-- error's), switch = whether the mod is on, toggle = what its switch does, tap = what the row does }
local function row(r)
  local list = page.list
  local shape = kit.bar(list.rows, "phigrospp-mods-row", at(0), { list.width, ROW }, FAINT)
  local parent, x, right = shape.transform, 24, list.width - ROW / 2 * SLOPE - 32
  if r.poster then
    preview(parent, { 0, ROW }, { PREVIEW, ROW }, r.poster)
    x = PREVIEW + 12
  end
  if r.toggle then
    -- the game's own switch, which only shows the state: the area over it is easier to hit
    local manager = UE.Object.FindObjectOfType(CS.Setting).settingItemsManager
    local item = manager:AddToggle(CS.Phigros2.Utils.MultiLanguageText.MultiLanguageTextString(), r.switch, {})
    local t = item.transform
    t:SetParent(parent, false)
    t.anchorMin, t.anchorMax, t.pivot, t.anchoredPosition, t.sizeDelta = { 0, 0 }, { 0, 0 }, { 1, 0.5 },
        { right, ROW / 2 }, { 130, 60 }
    item.title.gameObject:SetActive(false)
    tappable(kit.rect(parent, "phigrospp-mods-switch", { right + 32, ROW / 2 }, { 210, ROW }, CLEAR, { 1, 0.5 }), r.toggle)
    right = right - 130 - 40
  end
  if r.mark then
    plate(parent, { right - 170, ROW / 2 + 30 }, { 180, 60 }, r.mark.label, r.mark.tap, r.mark.danger and kit.danger,
      r.mark.danger and WHITE)
    right = right - 210
  end
  text(parent, { x, ROW / 2 + 22 }, 38, r.title, WHITE)
  if r.facts then
    facts(parent, { x - 10, ROW / 2 - 24 }, 26, r.facts, r.repo, r.stars)
  else
    -- no row fits 160 characters, and cutting a long text one by one is slow
    kit.cut(text(parent, { x - 10, ROW / 2 - 24 }, 26, "", DIM), r.text:sub(1, (utf8.offset(r.text, 160) or 0) - 1), right - x)
  end
  if r.tap then tappable(shape, r.tap) end
  placed(shape, ROW + GAP)
end

-- a mod of the catalog as a slanted card, the i-th of its line: its preview, its name and author over a shade
local function card(mod, i, last)
  local wide = (page.list.width - GAP * (CARDS - 1)) / CARDS
  local shape = preview(page.list.rows, at((i - 1) * (wide + GAP)), { wide, CARD }, mod.poster)
  local lean = CARD * SLOPE
  kit.rect(shape.transform, "phigrospp-mods-shade", { -lean, 0 }, { wide + lean, 96 }, { 0, 0, 0, 0.75 }, { 0, 0 })
  text(shape.transform, { 24 - (CARD - 64) * SLOPE, 64 }, 34, mod.name, WHITE)
  facts(shape.transform, { 24 - (CARD - 26) * SLOPE, 26 }, 24, { mod.author, mod.version }, mod.repo, mod.stars)
  tappable(shape, function() show(mod.repo) end)
  placed(shape, (i == CARDS or last) and CARD + GAP or 0)
end

-- what a mod's file says of itself: the comment it starts with
local function described(source)
  local lines = {}
  for said in source:gmatch("([^\n]*)\n") do
    local comment = said:match("^%-%-%s?(.*)")
    if not comment then break end
    lines[#lines + 1] = comment
  end
  return table.concat(lines, " ")
end

-- the mods of mods/ by name, and what each says of itself
local function others()
  local here = {}
  local dir = phigrospp.root .. "/mods/"
  local function add(name, file)
    -- the loader skips these names, and a folder is only a mod with its init.lua
    if name:find("^[._]") or not IO.File.Exists(file) then return end
    here[name] = described(phigrospp.read(file))
  end
  local files, folders = IO.Directory.GetFiles(dir, "*.lua"), IO.DirectoryInfo(dir):GetDirectories()
  for i = 0, #files - 1 do add(files[i]:match("([^/]+)%.lua$"), files[i]) end
  for i = 0, #folders - 1 do add(folders[i].Name, folders[i].FullName .. "/init.lua") end
  return here
end

-- the log of this launch after the one before (root.zig), for a bug report
local function shareLog()
  local parts = {}
  for _, name in ipairs({ "log.old.txt", "log.txt" }) do
    local file = io.open(phigrospp.root .. "/" .. name, "rb")
    if file then
      parts[#parts + 1] = file:read("a")
      file:close()
    end
  end
  phigrospp.share(table.concat(parts, "\n"):sub(-LOG))
end

function redraw()
  if not page or not il2cpp.alive(page.view) then return end
  for _, object in ipairs(page.rows) do UE.Object.Destroy(object) end
  page.rows, page.y = {}, 0
  local repos, updates = {}, {}
  for repo in pairs(mods.installed) do repos[#repos + 1] = repo end
  table.sort(repos)
  if #repos > 0 then header("Installed", "check") end
  for _, repo in ipairs(repos) do
    local m, info, new = mods.installed[repo], mods.catalog and mods.catalog[repo], update(repo)
    updates[#updates + 1] = new
    local function open() show(repo) end
    row({ title = info and info.name or repo:match("/(.*)"), poster = info and info.poster, repo = repo,
      text = m.error and "Not loaded: " .. brief(m.error),
      facts = not m.error and { info and info.author or repo:match("^[^/]+"), m.version }, stars = info and info.stars,
      mark = (m.error or mods.failures[repo]) and { label = "Errors", danger = true, tap = open }
        or new and { label = "Update", tap = function() install({ new }) end },
      switch = m.enabled, toggle = function()
        mods.enable(repo, not m.enabled)
        phigrospp.reload()
      end, tap = open })
  end
  if #updates > 1 then
    buttons({ { ("Update all %d mods"):format(#updates), function() install(updates) end } })
  end

  local offered = {}
  for _, mod in ipairs(mods.catalog or {}) do
    if not mods.installed[mod.repo] then offered[#offered + 1] = mod end
  end
  header("Catalog", "star")
  for i, mod in ipairs(offered) do card(mod, (i - 1) % CARDS + 1, i == #offered) end
  if #offered == 0 then
    line(not mods.catalog and "Asking phigros.tools" or mods.catalog.failed and "phigros.tools can't be reached"
      or #mods.catalog == 0 and "No mod is listed yet" or "Every mod of the catalog is installed")
  end
  buttons({ { "Install from GitHub", paste }, { "Share the log", shareLog } })

  local here, names = others(), {}
  for name in pairs(here) do names[#names + 1] = name end
  table.sort(names)
  if #names > 0 then header("Local mods", "pencil") end
  for _, name in ipairs(names) do
    local failure = mods.failures["mods/" .. name]
    row({ title = name, text = failure and brief(failure.message) or here[name] })
  end
  page.list.content.sizeDelta = { 0, page.y + 32 }
end

-- back closes a mod's page before it leaves the settings
hook(CS.Setting, "Back", {
  skip = function()
    if not shown or not il2cpp.alive(shown.transform) then return false end -- it dies with the settings
    shown.close()
    return true
  end,
})

tab("Mods", nil, function(view, font)
  local area = view.rect
  page = { view = view, font = font, rows = {},
    list = kit.list(view, "phigrospp-mods", { 0, 0 }, { area.m_Width, area.m_Height }, math.floor(area.m_Width * 0.8)) }
  redraw()
  load(redraw)
end)

-- once a launch, the chapter screen tells of the mods of the catalog having an update
local told, dismiss = phigrospp.reloaded, nil
on("scene", function(name)
  if dismiss then dismiss() end
  dismiss = nil
  if told or name ~= "ChapterSelector" or not next(mods.installed) then return end
  mods.refresh(function()
    if told or scene() ~= "ChapterSelector" then return end
    told = true
    local updates = {}
    for repo in pairs(mods.installed) do updates[#updates + 1] = update(repo) end
    if #updates == 0 then return end
    dismiss = toast(#updates == 1 and ("%s has an update"):format(called(updates[1])) or ("%d mods have an update"):format(#updates),
      { seconds = 8, icon = "download", tap = function() phigrospp.openTab("Mods") end })
  end)
end)

-- a link's mod is asked about where the game's popup is loaded. phigrospp://mods/off is the way out when a mod keeps
-- the player from the Mods tab, or stops the game once it started
on("link", function(url)
  if url == "phigrospp://mods/off" then
    mods.off()
    return phigrospp.reload()
  end
  link = url:find("^phigrospp://install/") and mods.repo(url) or link
end)

on("update", function()
  if link and (scene() == "ChapterSelector" or scene() == "Setting") and not kit.occupied() then
    local repo = link
    link = nil
    coroutine.wrap(ask)(repo)
  end
end)

mods.start()
