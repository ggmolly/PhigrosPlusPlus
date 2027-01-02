---@meta
-- the mod api for editors (lua-language-server) and the source of the wiki's Mod API page (scripts/api.ts):
-- `-- #` lines are its headings, --[=[md blocks are copied as they are, the rest is rendered from the annotations

--[=[md
A mod is `mods/<name>.lua` or `mods/<name>/init.lua`, run in name order. Names starting with `_` are skipped. A mod
installed from GitHub ([[Publishing a mod]]) is a folder too, in `installed/<owner>/<name>/`, and runs before them. In
a folder mod, `require("util")` runs the `util.lua` (or `util/init.lua`) of its own folder, once.

Mods run in a sandbox, [[Samuelle]]: each has its own globals, and what's marked "Phigros++'s own mods only" here is
nil for the others.

Your editor knows all of this: `node mod.mjs new` sets it up ([[Your first mod]]), and `node mod.mjs types` brings
the latest `api.lua` into a mod made before.
]=]

---@alias Difficulty "EZ"|"HD"|"IN"|"AT"|"SP"
---@alias Judgement "perfect"|"good"|"bad"|"miss"
---`{ r, g, b, a }` from 0 to 1
---@alias Colour number[]
---`{ x, y }`
---@alias Vector number[]
---@alias Icon "arrow-left"|"badge-check"|"check"|"chevron-down"|"chevron-left"|"chevron-right"|"chevron-up"|"clock"|"cloud"|"copy"|"crown"|"download"|"eye"|"eye-off"|"fast-forward"|"globe"|"layers"|"loader-circle"|"lock"|"menu"|"minus"|"pause"|"pencil"|"play"|"plus"|"redo-2"|"refresh-cw"|"rewind"|"scissors"|"search"|"send"|"skip-back"|"skip-forward"|"square"|"square-check"|"star"|"trash-2"|"trophy"|"undo-2"|"user-plus"|"users"|"x"|string
---A Unity or game object, used with its C# fields and methods.
---@alias Unity any
---@alias Sprite Unity
---@alias Texture2D Unity
---@alias GameObject Unity
---@alias Transform Unity
---@alias RectTransform Unity
---@alias Image Unity
---@alias RawImage Unity
---@alias Text Unity
---@alias LeanPolygon Unity
---@alias UnityWebRequest Unity
---@alias Class Unity
---@alias System.Type Unity
---@alias System.String Unity
---@alias byte integer

---@class phigrospp
phigrospp = {}
phigrospp.json = {}

-- # The game's classes

--[=[md
```lua
local UE = CS.UnityEngine                        -- any class by full name
local go = UE.GameObject("name")                 -- calling a class runs its constructor
local image = go:AddComponent(UE.UI.Image)       -- a class passed for a System.Type becomes that type
image.color = { 1, 1, 1, 0.5 }                   -- structs are tables, by field name or in order
print(image.transform.anchoredPosition.x)        -- fields, properties and methods by name
```

- Overloads are picked from the arguments. To hook an overloaded method, pass its parameter count or type names:
  `hook(Class, "Name", 2, callbacks)` or `hook(Class, "Name", { "System.Single", "*" }, callbacks)`.
- Numbers, booleans and strings convert both ways, enums are integers, arrays index from 0 like in C#.
- Unity calls are only safe on the main thread: in `on("update")`, in hooks on game methods, and at load.
- Unity objects a mod creates (constructors, `Object.Instantiate`) are destroyed before every reload. `on("unload")`
  is only needed for anything else.
]=]

---The classes of the game and of Unity by full name, `CS.UnityEngine.GameObject`, `CS.ScoreControl`: those of
---[`classes.txt`](https://github.com/ggmolly/PhigrosPlusPlus/blob/main/phigrospp/samuelle/classes.txt), the others are errors.
---@type table<string, any>
CS = {}

---@class HookCallbacks
---@field before? fun(self: Unity, ...)
---@field after? fun(self: Unity, ...): any # returning a value replaces the result
---@field skip? fun(self: Unity, ...): boolean # true keeps the method from running: it returns zero and `after` doesn't run

---Runs functions around a game method: `before` gets its arguments, `after` its arguments then its result. `skip` runs
---after `before` with its arguments: returning true (or failing) keeps the method from running, which then returns
---zero (nil, false, 0) and runs no `after`.
---```lua
---hook(CS.ScoreControl, "Perfect", {
---  before = function(self, noteCode, judgeTime) end,
---  after = function(self, noteCode, judgeTime, pos, flag, result) end,
---})
---```
---```lua
---hook(CS.LevelInfo, "UpdateInfo", { skip = function(self, level) return level == "SP" end })
---```
---@param class Unity
---@param name string
---@param callbacks HookCallbacks
---@return integer id # for `unhook`
---@overload fun(class: Unity, name: string, params: integer|string[], callbacks: HookCallbacks): integer
function hook(class, name, callbacks) end

---```lua
---local id = hook(CS.ScoreControl, "Perfect", { after = function() print("perfect") end })
---unhook(id) -- the method runs as the game wrote it again
---```
---@param id integer # what `hook` returned
function unhook(id) end

-- # Events

--[=[md
`on(event, function)` runs the function each time the event happens. [[Reacting to the game]] walks through the ones
used most.

| Event | When | The function gets |
|---|---|---|
| `update` | every frame | |
| `load`, `unload` | the mods loaded, they're about to reload | |
| `scene` | the game changes screen, and once after load | its name: `"ChapterSelector"`, `"SongSelector"`, `"Level"`... |
| `songs` | a song screen opened, after its `scene`: the song list, or chapter 8's own. `ui.switch` and `ui.sideButton` go there | a `SongScreen` |
| `setting` | the player changed a setting | its label and value |
| `song` | a song starts | the `Chart` |
| `chart` | a song's Chart as the game loaded and mirrored it, before it's laid out: what it's given then is what plays | the game's Chart |
| `hit` | a note is judged | a `Hit` |
| `pause`, `resume` | the player pauses or comes back | |
| `leave` | the song is quit, retried or finished | |
| `finish` | the song ended | its `Stats` |
| `jump` | the song jumped (`phigrospp.jump`) | the time jumped to |
| `restart` | the song was put back at its start (`phigrospp.restart`), or a preview became a play (`phigrospp.preview(false)`) | |
| `replays` | a replay was recorded or deleted | its path |
| `best` | a recorded play beat or tied the chart's record (with modifiers it ranks with, or on a fan chart: the best of the player's replays with the same ones, of the same file) | its replay's path |
| `link` | the app was opened or brought back by a `phigrospp://` link (the core plays `play/<song>/<level>?mods=&seed=` and watches `replay/<sha256>` ones, see [[Replays]]) | the url |
| `room` | the room the player is in changed ([[Rooms]]) | the room, nil once out of it |
| anything else | `phigrospp.emit` was called with it, for mods talking to each other | what it was given |
]=]

---@alias Event "update"|"load"|"unload"|"scene"|"songs"|"setting"|"song"|"chart"|"hit"|"pause"|"resume"|"leave"|"finish"|"jump"|"restart"|"replays"|"best"|"link"|"room"|string

---Runs the function each time the event happens.
---```lua
---on("hit", function(hit)
---  if hit.judgement == "miss" then print("missed a " .. hit.note) end --> missed a flick
---end)
---on("finish", function(result)
---  toast(("%d, %.2f%%"):format(result.score, result.accuracy)) --> 996761, 99.68%
---end)
---```
---@param event Event
---@param fn function
---@overload fun(event: "scene", fn: fun(name: string))
---@overload fun(event: "songs", fn: fun(screen: SongScreen))
---@overload fun(event: "setting", fn: fun(label: string, value: any))
---@overload fun(event: "song", fn: fun(chart: Chart))
---@overload fun(event: "hit", fn: fun(hit: Hit))
---@overload fun(event: "finish", fn: fun(result: Stats))
---@overload fun(event: "jump", fn: fun(t: number))
---@overload fun(event: "best", fn: fun(path: string))
---@overload fun(event: "replays", fn: fun(path: string))
---@overload fun(event: "link", fn: fun(url: string))
function on(event, fn) end

---Runs the `on(event)` handlers with these arguments.
---```lua
----- in one mod
---phigrospp.emit("section", 42.5, 60)
----- in another
---on("section", function(from, to) print(from, to) end) --> 42.5	60
---```
---@param event string
---@param ... any
function phigrospp.emit(event, ...) end

-- # Settings

--[=[md
Settings are rows of the Phigros++ settings tab, or of a tab of the mod's own, saved for it ([[Settings]]) under the
mod's name and the label, so two mods may both have a "Size". Each function takes a last `options` table: `tab =` the
tab's name, `shown =` a function saying whether the row shows.
]=]

---@class RowOptions
---@field tab? string # the tab the row is in, "Phigros++" when not given
---@field shown? fun(): boolean # the row shows only while it returns true
---@field category? string # the header the row goes under (`category`), "Mods" in the Phigros++ tab when not given
---@field hint? string # a short line under the label of a toggle, a choice, a link or a slider with a step

---A toggle, a slider or a choice, saved. Returns its getter, which sets it when given a value (as if the player had).
---```lua
---local enabled = setting("Show the thing", true)                 -- a toggle in the Phigros++ tab
---local other = setting("Other thing", false, { tab = "My mod" }) -- or in a tab of its own
---local size = setting("Size", 1.0, { 0.5, 2 })                   -- a slider, whole numbers when the default is one
---local offset = setting("Offset", 0, { -100, 100, step = 5, unit = "ms", hint = "*Shown under it" })
---                                                                -- with a step: - and + buttons, the value on the right
---local style = setting("Style", "osu", { "osu", "classic", shown = enabled }) -- a choice, picked in a dropdown
---if enabled() then end
---enabled(false)
---```
---@generic T
---@param label string
---@param default T
---@param options? RowOptions|table # also `{ min, max, step =, unit =, hint = }` for a slider, the values for a choice, and `was`, the label it had before when you rename it, so players keep their value
---@return fun(value?: T): T
function setting(label, default, options) end

---A header in a tab, over the rows whose `category` is its name, wherever they were made. Headers go in the order
---they're declared, and one without rows to show is hidden. A category only named by its rows gets a header too, without
---an icon.
---```lua
---category("Look", "eye", { tab = "My mod" })
---category("Sound", "play", { tab = "My mod", note = "Opus and Ogg" })
---setting("Big notes", false, { tab = "My mod", category = "Look", hint = "Twice the size" })
---setting("Louder hits", false, { tab = "My mod", category = "Sound" })
---```
---@param name string
---@param icon? Icon
---@param options? { tab?: string, note?: string } # the note is written at the header's right end
function category(name, icon, options) end

---A button running a function. A label can be a function, the button follows what it returns. `danger` makes the
---label red, for what can't be undone.
---```lua
---button("Say hello", function() toast("Hello") end)
---local taps = 0
---button(function() return ("Tapped %d times"):format(taps) end, function() taps = taps + 1 end, { tab = "My mod" })
---button("Forget my records", forget, { tab = "My mod", danger = true }) -- red, for what can't be undone
---```
---@param label string|fun(): string
---@param fn fun()
---@param options? RowOptions|{ danger?: boolean }
function button(label, fn, options) end

---A label with the game's arrow button, as on its Misc page.
---```lua
---link("Open the docs", function() CS.UnityEngine.Application.OpenURL("https://docs.phigros.tools") end)
---```
---@param label string|fun(): string
---@param fn fun()
---@param options? RowOptions
function link(label, fn, options) end

---A bar filled from 0 to 1, redrawn every frame: `fn` returns how far along it is and a text for its middle, or
---`{ left =, center =, right = }`.
---```lua
---progress(function()
---  local done = now() % 5 / 5
---  return done, ("Downloading, %d%%"):format(math.floor(done * 100))
---end, { tab = "My mod" })
---progress(function() return 0.25, { left = "song.zip", right = "10 / 40 MB" } end, { tab = "My mod" })
---```
---@param fn fun(): number, (string|table)?
---@param options? RowOptions
function progress(fn, options) end

---An empty row `height` high that `draw` fills each time the settings are built, for a preview: `area` is its
---RectTransform, as wide as the tab's rows, `font` the game's.
---```lua
---row(190, function(area, font)
---  phigrospp.ui.cover(area, "my-preview", { 40, 170 }, { 300, 150 }, "Glaciaxion.SunsetRay.0")
---end, { tab = "My mod" })
---```
---@param height number
---@param draw fun(area: Unity, font: Unity)
---@param options? RowOptions
function row(height, draw, options) end

---A tab shown only while `shown` returns true. The tab "Profile" puts rows on the game's Profile page. Given `draw`,
---the tab draws its page itself each time the settings are built: `view` is a RectTransform as high as the list,
---centered on screen, and `font` the game's.
---```lua
---local debug = setting("Debug", false)
---tab("Debug tools", function() return debug() end) -- the tab shows while Debug is on
---button("Dump the scene", function() print(scene()) end, { tab = "Debug tools" })
---setting("Show my RKS", true, { tab = "Profile" })   -- a row on the game's Profile page
---```
---@param name string
---@param shown? fun(): boolean
---@param draw? fun(view: Unity, font: Unity)
function tab(name, shown, draw) end

-- # Timers, toasts and files

--[=[md
Everything below hands out plain Lua copies: mods watch the game, they never steer it. Custom charts add songs to it
([[Custom charts]]), they don't change how the game's own play.
]=]

---The current scene's name: "ChapterSelector", "SongSelector", "Level"...
---```lua
---print(scene()) --> SongSelector
---if scene() == "Level" then toast("Later") end
---```
---@return string
function scene() end

---Runs `fn` once in `seconds`.
---```lua
---after(2, function() toast("Two seconds later") end)
---```
---@param seconds number
---@param fn fun()
---@return fun() cancel
function after(seconds, fn) end

---Runs `fn` every `seconds`.
---```lua
---local stop = every(0.5, function() print(stats().combo) end)
---stop() -- it doesn't run again
---```
---@param seconds number
---@param fn fun()
---@return fun() cancel
function every(seconds, fn) end

---Seconds since the game started.
---```lua
---local start = now()
---local list = records()
---print(("%d records in %.3f s"):format(#list, now() - start)) --> 84 records in 0.012 s
---```
---@return number
function now() end

---@class ToastOptions
---@field seconds? number # at most 10
---@field icon? Icon # one of `ui.icon`'s icons
---@field avatar? string # a player's avatar, the game's key of it
---@field tap? fun() # runs when tapped, as a button's function does

---A message at the bottom left of the screen, for 4 seconds unless told: three show at once, the next ones wait their
---turn. Never over a song, unless `phigrospp.preview` holds it: one made meanwhile shows once it's left. One saying
---what another on screen or waiting says isn't made, whatever its icon. A tap dismisses a toast, and so does the
---function it returns. A reload shows it again, unless it has a `tap`.
---```lua
---toast("Saved")
---toast("Saved", 8)
---local dismiss = toast("Update ready", { seconds = 10, icon = "star", tap = function() end })
---```
---@param message any
---@param options? number|ToastOptions # seconds, 10 at most, a negative time is an error
---@return fun() dismiss
function toast(message, options) end

---A Sprite from a png or jpg next to the mod's file.
---```lua
---local logo = image("logo.png") -- logo.png next to init.lua
---phigrospp.ui.rect(parent, "my-logo", { 40, 40 }, { 128, 128 }, { 1, 1, 1, 1 }).sprite = logo
---```
---@param path string
---@return Sprite
function image(path) end

---The mod's folder: `installed/<owner>/<name>/` or `mods/<name>/`, which a single file `mods/<name>.lua` can have too.
---```lua
---print(phigrospp.dir()) --> /sdcard/Android/data/sh.molly.phigrosplusplus/files/phigros++/mods/hello/
---local notes = phigrospp.read(phigrospp.dir() .. "notes.txt")
---```
---@return string
function phigrospp.dir() end

---A whole file of the mod's folder, of `phigrospp.root` or of `phigros++/replays/`. A path that isn't absolute is from
---the mod's folder, here and in the functions below.
---```lua
---local text = phigrospp.read(phigrospp.root .. "/scores.json")
---local notes = phigrospp.read("notes.txt")
---```
---@param path string
---@return string
function phigrospp.read(path) end

---A table as json, and back. Tables nest: one with a `[1]` is a list, the others are objects, and a nil value leaves
---its key out. What `decode` makes keeps its empty lists, `json.list` makes one by hand. Integers come out as integers
---and floats so they decode to the same float. An infinite or NaN number isn't json, don't give it.
---```lua
---print(phigrospp.json.encode({ plays = 3, name = "hi" })) --> {"plays":3,"name":"hi"}
---print(phigrospp.json.encode({ tags = phigrospp.json.list(), best = { 0.1 } })) --> {"tags":[],"best":[0.1]}
---print(phigrospp.json.decode('{"version":"0.3.0"}').version) --> 0.3.0
---```
---@param object table
---@return string
function phigrospp.json.encode(object) end

---@param json string
---@return any
function phigrospp.json.decode(json) end

---A list that stays one when empty: `json.encode` writes `[]` for it, where an empty table is `{}`.
---@param list? table
---@return table
function phigrospp.json.list(list) end

---Writes a whole file under `phigrospp.root`, through a temporary one so a crash never leaves half of it. Folders of
---its path that don't exist are made.
---```lua
---phigrospp.write(phigrospp.root .. "/scores.json", phigrospp.json.encode({ plays = 3 }))
---```
---@param path string
---@param data string
function phigrospp.write(path, data) end

---Whether a file or a folder is there.
---```lua
---local file = phigrospp.root .. "/scores.json"
---local scores = phigrospp.exists(file) and phigrospp.json.decode(phigrospp.read(file)) or {}
---```
---@param path string
---@return boolean
function phigrospp.exists(path) end

---The names of the files and folders in a folder, sorted.
---```lua
---for _, name in ipairs(phigrospp.list(phigrospp.root)) do print(name) end --> scores.json
---```
---@param path string
---@return string[]
function phigrospp.list(path) end

---Deletes a file, or a folder with all it holds, under `phigrospp.root`.
---```lua
---phigrospp.remove(phigrospp.root .. "/scores.json")
---```
---@param path string
function phigrospp.remove(path) end

---The mod's own folder to write in, `phigros++/data/<owner>/<name>` once installed, which updates keep.
---@type string
phigrospp.root = ""

---The app's own folder, which no other app can read. Phigros++'s own mods only.
---```lua
---print(phigrospp.private()) --> /data/user/0/sh.molly.phigrosplusplus/files
---phigrospp.write(phigrospp.private() .. "/token", token) -- for a secret
---```
---@return string
function phigrospp.private() end

---A child by path, the error naming what's missing after a game update.
---```lua
---local canvas = phigrospp.find(go.transform, "ContentCanvas") -- an error naming what's missing if the game moved it
---```
---@param transform Unity
---@param path string # "A/B"
---@return Transform
function phigrospp.find(transform, path) end

-- # Screens

--[=[md
Pages over the song list are made of copies of its own parts, so they look and move like the game.
`local ui = phigrospp.ui` first.
]=]

---@class ConfirmTile
---@field icon? Unity # a Sprite
---@field label string
---@field colour? Colour
---@field tap? fun()
---@field on? fun(): boolean # lit while it returns true
---@field note? fun(): string

---@class ConfirmAbout
---@field icon? Unity # a Sprite
---@field colour? Colour # the icon's
---@field label? string
---@field note? string # dimmed after the label
---@field text? string # dimmed under the label, wrapped

---@class ConfirmOptions
---@field title string
---@field message? string
---@field yes? string|false # false leaves only no
---@field no? string|false # false leaves only yes
---@field danger? boolean # makes yes red
---@field grid? { cells: (string|ConfirmTile)[], columns: integer, height: number, about: (fun(): ConfirmAbout)? } # aligned columns, one is centered. about, asked every frame, is drawn under them where no would be (no = false)
---@field body? fun(root: Unity, font: Unity, width: number): number # draws pieces of your own between the message and the grid, from `root`'s bottom left, and returns how high they are
---@field input? string # a text box's placeholder: its text is returned second
---@field value? string # the text box's text to start from
---@field lines? boolean # the keyboard's enter starts a line instead of answering yes
---@field progress? fun(): number, string # a bar from 0 to 1 and its message, redrawn
---@field done? fun(yes: boolean, text: string?) # gets the choice of a popup asked for outside of a coroutine

---@class ChooseTile
---@field icon Icon
---@field label string
---@field colour? Colour
---@field value any

---@class PageList
---@field count integer
---@field row fun(row: Unity, i: integer) # sets a SongListItem, its lock is off
---@field selected? fun(row: Unity, i: integer) # sets the middle one's songName, artist, level, levelText and locked
---@field select? fun(i: integer) # runs when it changes

---A page sliding over the song list.
---@class Page
local Page = {}

---A copy of a song list part where it is: topbar, shadows, background (the list's dimming), info (record panel),
---cover, selected, up, down, back, play.
---```lua
---local page = phigrospp.ui.page()
---page:part("topbar")
---local cover = page:part("cover").transform
---```
---@param name "topbar"|"shadows"|"background"|"info"|"cover"|"selected"|"up"|"down"|"back"|"play"
---@return GameObject
function Page:part(name) end

---The back button closes the page, and so does Android's back.
---```lua
---local page = phigrospp.ui.page()
---page:back() -- the back arrow slides it out
---```
function Page:back() end

---The play button runs `fn`.
---```lua
---local play = page:play(function() toast("Play!") end) -- the copy of the play button
---play:SetActive(false)
---```
---@param fn fun()
---@return GameObject
function Page:play(fn) end

---The song list's list.
---```lua
---page:list({
---  count = #replays,
---  row = function(row, i) row.songName.text, row.difficulty.text = replays[i].date, "" end,
---  selected = function(row, i) row.songName.text = replays[i].date end,
---  select = function(i) shown = replays[i] end,
---})
---```
---@param options PageList
function Page:list(options) end

---Slides back.
---```lua
---page:play(function()
---  page:close()
---  phigrospp.play(id, "IN")
---end)
---```
function Page:close() end

---A screen of its own over the menus, like the rooms. The song list under it takes no touch meanwhile. Its pieces are
---placed in units from its bottom left.
---@class View
---@field height number # 1080
---@field width number
---@field left number # where the columns start
---@field top number # the middle of the top bar
local View = {}

---Slides a panel in, another one's out. With `still` nothing slides: the panel shown is emptied and drawn again as this
---one.
---```lua
---local view = phigrospp.ui.view("my-mod")
---view.show("list")
---```
---@param screen string
---@param still? boolean
function View.show(screen, still) end

---Slides it out.
---```lua
---view.part("all", "", function(root) view.back(root, view.hide) end)
---```
function View.hide() end

---The panel showing.
---```lua
---print(view.shown()) --> list
---```
---@return string?
function View.shown() end

---Fades what's behind the panel shown to a song's blurred illustration or to a Texture, or back to the menu's without
---any.
---```lua
---view.show("song")
---view.backdrop("Glaciaxion.SunsetRay.0")
---```
---@param of? string|Unity
function View.backdrop(of) end

---Draws a part again only when its key changed.
---```lua
---view.show("scores")
---view.part("all", #scores, function(root) -- drawn again only when #scores changes
---  view.text(root, { view.left, view.top }, 44, ("%d scores"):format(#scores))
---end)
---```
---@param name string
---@param key any
---@param draw fun(root: Unity)
function View.part(name, key, draw) end

---A text from the middle of its left side.
---```lua
---local title = view.text(root, { view.left, view.top }, 44, "Scores")
---view.text(root, { view.width - view.left, view.top }, 30, "11.3288", ui.colours.dim, 5, { 1, 0.5 }) -- MiddleRight
---view.text(row, { 300, 66 }, 34, "A very long song name", ui.colours.white, 3, nil, 400) -- cut at 400 with ...
---local after = title.preferredWidth + 20 -- a UnityEngine.UI.Text
---```
---@param parent Unity
---@param pos Vector
---@param size number
---@param text string
---@param colour? Colour
---@param alignment? integer # a TextAnchor, MiddleLeft when left out
---@param pivot? Vector
---@param box? number # a width: what goes past it is cut and ends with "..."
---@return Text
function View.text(parent, pos, size, text, colour, alignment, pivot, box) end

---One of `ui.icon`'s icons.
---```lua
---view.icon(root, { 60, 60 }, 48, "trophy", ui.colours.gold)
---```
---@param parent Unity
---@param pos Vector
---@param size number
---@param icon Icon
---@param colour? Colour
---@return Image
function View.icon(parent, pos, size, icon, colour) end

---A row of slanted tiles as wide together as `wide`, from their top left, each a value over its label. A third number
---makes one wider or narrower than the others.
---```lua
---view.tiles(root, { view.left, 338 }, view.width - 2 * view.left, {
---  { "Umbrella", "Charter", 2 },
---  { "98.52%", "Accuracy" },
---})
---```
---@param parent Unity
---@param pos Vector
---@param wide number
---@param tiles { [1]: string, [2]: string, [3]: number? }[]
function View.tiles(parent, pos, wide, tiles) end

---An icon on the left end of a slanted row, where a cover would be.
---```lua
---view.badge(row, { 110, 88 }, "trophy", ui.colours.gold)
---```
---@param row Unity
---@param size Vector
---@param icon Icon
---@param colour? Colour
---@return LeanPolygon
function View.badge(row, size, icon, colour) end

---A slanted bar with a centered text.
---```lua
---view.plate(row, { 300, 44 }, { 116, 34 }, ui.colours.IN, 22, "IN 15.8")
---```
---@param parent Unity
---@param pos Vector
---@param size Vector
---@param colour Colour
---@param fontSize number
---@param label string
---@param ink? Colour
---@return LeanPolygon
function View.plate(parent, pos, size, colour, fontSize, label, ink) end

---A button, lit in a color when given one. Without `fn` it's only a label.
---```lua
---view.action(root, { 1500, 120 }, 300, "Start", function() toast("Go") end, ui.colours.green)
---view.action(root, { 1500, 30 }, 300, "Waiting") -- only a label
---```
---@param parent Unity
---@param pos Vector
---@param width number
---@param label string
---@param fn? fun()|false
---@param lit? Colour|false
---@return LeanPolygon
function View.action(parent, pos, width, label, fn, lit) end

---The back arrow, whose `fn` Android's back runs too.
---```lua
---view.part("all", "", function(root) view.back(root, view.hide) end)
---```
---@param root Unity
---@param fn fun()
function View.back(root, fn) end

---Makes anything a button, as `ui.tappable` does.
---```lua
---local box = ui.rect(parent, "my-tap", { 0, 0 }, { 200, 80 }, { 0, 0, 0, 0 })
---view.tappable(box, function() toast("Tapped") end)
---```
---@param shape Unity
---@param fn fun()
---@param sound? "tap"|"back"
function View.tappable(shape, fn, sound) end

---A checkbox ending at `pos`.
---```lua
---view.checkbox(root, { 1800, 120 }, "Spectators", allowed, function() allowed = not allowed end)
---```
---@param parent Unity
---@param pos Vector
---@param label string
---@param checked boolean
---@param fn fun()
---@return fun(on: boolean) tick
---@return number width
function View.checkbox(parent, pos, label, checked, fn) end

---A player from the middle of their left side, as `ui.player` draws one. Returns how wide it is, without the tags when
---they go over the name.
---```lua
---local width = view.player(row, { 40, 48 }, 64, { name = "ggmolly", number = 42, avatar = appearance().avatar })
---view.text(row, { 40 + width + 20, 48 }, 30, "is ready", ui.colours.dim)
---```
---@param parent Unity
---@param pos Vector
---@param size number # the avatar's, the texts follow it
---@param player Player
---@param ink? Colour # the name's, white when left out. The avatar is as see-through as it
---@param above? boolean # the role tags go over the name, smaller, instead of after the number
---@param box? number # the width all of it fits in: the number goes first, then a long name is cut and ends with "..."
---@return number width
function View.player(parent, pos, size, player, ink, above, box) end

---A text box from the middle of its left side, as `ui.field` makes one.
---```lua
---view.field(root, { view.left, 900 }, { 600, 76 }, {
---  hint = "Search a song",
---  done = function(text) toast("Looking for " .. text) end,
---})
---```
---@param parent Unity
---@param pos Vector
---@param size Vector
---@param options FieldOptions
---@return Unity field # its `transform` places it, its text is only told to `done`
function View.field(parent, pos, size, options) end

---A list of rows alike filling the screen under the top bar, as `ui.rows` makes one.
---```lua
---view.rows(root, {
---  height = 88,
---  items = songs(),
---  row = function(row, item) view.text(row, { 60, 44 }, 36, item.name) end,
---  tap = function(item) toast(item.composer) end,
---})
---```
---@param root Unity
---@param options RowsOptions
---@return { transform: Unity, reload: fun() }
function View.rows(root, options) end

---The top bar's title, or tabs when there are several, for screens that go together: `pick(title)` runs when another
---one's is tapped.
---```lua
---local shown = "Rooms"
---view.titles(root, { "Rooms", "Friends" }, shown, function(title)
---  shown = title
---  draw()
---end)
---```
---@param root Unity
---@param titles string[]
---@param own string
---@param pick fun(title: string)
function View.titles(root, titles, own, pick) end

---A screen sliding in over a canvas and its shade.
---@class Panel
---@field transform Unity # to fill
---@field close fun() # slides it out, then `closed()` runs

---@class phigrospp.ui
local ui = {}
phigrospp.ui = ui

---What they're drawn in, a level's plate, and the judgments of the timing bar and the result screen's stats.
---@type { white: Colour, dim: Colour, faint: Colour, dark: Colour, gold: Colour, green: Colour, red: Colour, EZ: Colour, HD: Colour, IN: Colour, AT: Colour, perfect: Colour, good: Colour, bad: Colour }
ui.colours = {}

---A `"#rrggbb"` or `"#rrggbbaa"` hex string as a color.
---```lua
---image.color = ui.colour("#f5f25b")
---```
---@param hex string
---@return Colour
function ui.colour(hex) end

---How far a move begun at `start` (a `now()`) and lasting `seconds` went, from 0 to 1, slow at both ends: 0.35 seconds
---when left out, as panels and pages slide.
---```lua
---local start = now()
---on("update", function() box.color = { 1, 1, 1, ui.slide(start, 2) } end) -- fades in over 2 seconds
---```
---@param start number
---@param seconds? number
---@return number
function ui.slide(start, seconds) end

---How a piece is at one end of a move.
---@class Pose
---@field x? number # units right of its place
---@field y? number # units over its place
---@field scale? number # 1 is its size
---@field angle? number # degrees it's turned by, to the left
---@field alpha? number # from 0 to 1, what's in it fades with it

---@class AnimateOptions
---@field from? Pose # how it starts, to end as it is now: it's put there at once, even with a `delay`
---@field to? Pose # how it ends, from how it is once the `delay` is over
---@field seconds? number # 0.4 when left out
---@field delay? number # seconds before it starts
---@field ease? "out"|"in"|"both"|"back"|"linear" # slows down (when left out), speeds up, both, goes a little too far then comes back, or none
---@field draw? fun(f: number) # runs every frame of it with how far it went, from 0 to 1 (a little over with `"back"`)
---@field done? fun() # runs once it ended, not when the piece is destroyed before

---Moves, scales, turns or fades a piece: a graphic, or a transform (`ui.group`...) with all it holds. It scales and turns
---around its middle. What a pose leaves out stays as it is, and a piece takes several moves one after the other.
---```lua
---for i, card in ipairs(cards) do -- they come in from the right, one after the other
---  ui.animate(card, { from = { x = 120, alpha = 0 }, delay = i * 0.06 })
---end
---ui.animate(title, { to = { y = 40, alpha = 0 }, delay = 2, done = function() print("gone") end })
---ui.animate(total, { seconds = 1, draw = function(f) total.text = ("%d"):format(f * 1000000) end }) -- counts up
---```
---@param piece Unity
---@param options AnimateOptions
function ui.animate(piece, options) end

---@class SparksOptions
---@field count? number # 12 when left out
---@field reach? number # how far they go, 300 when left out
---@field seconds? number # how long they last, 0.5 when left out as the game's
---@field colour? Colour # a Perfect's when left out

---Throws the squares a note hit Perfect does, from `pos`.
---```lua
---ui.sparks(root, { 960, 540 }, { count = 30, reach = 900 })
---ui.sound("hit")
---```
---@param parent Unity
---@param pos number[]
---@param options? SparksOptions
---@return RectTransform group # what holds them until they're gone, `group:SetAsFirstSibling()` puts them behind the rest
function ui.sparks(parent, pos, options) end

---Plays a sound of the game: a button's, the one of leaving, a song going by in the list, or a note hit. None plays
---during a song.
---@param name "tap"|"back"|"tick"|"hit"
function ui.sound(name) end

---A Lucide icon (lucide.dev) as a white Sprite tinted by its Image: one of the names listed, or another icon's svg.
---```lua
---local star = ui.icon("star")
---image.sprite, image.color = star, ui.colours.gold
---```
---@param name Icon
---@return Sprite
function ui.icon(name) end

---A copy of a game button moved by an offset, running `fn` instead.
---```lua
---local copy = ui.clone(original, { -150, 0 }, function() toast("Mine") end)
---```
---@param button Unity
---@param offset Vector
---@param fn fun()
---@param sound? "tap"|"back" # as `ui.tappable`'s
---@return GameObject
function ui.clone(button, offset, fn, sound) end

---A copy of a play button left of it, showing a sprite. The copies line up in the order of their `slot`, closing up
---the slots no button took (chapter 8's screen has no replays button). It fades in and out with the play button.
---```lua
---on("songs", function(screen)
---  local bot = ui.sideButton(screen.play, 2, ui.icon("eye"), function() toast("Autoplay") end)
---  bot:SetActive(false) -- a GameObject
---end)
---```
---@param play Unity
---@param slot integer
---@param sprite Unity
---@param fn fun()
---@return GameObject
function ui.sideButton(play, slot, sprite, fn) end

---A button like the song list's Random one, left of it in its bar: the bar has room for one.
---```lua
---on("scene", function(name)
---  if name == "SongSelector" then ui.barButton("star", "Favorites", function() toast("Favorites") end) end
---end)
---```
---@param icon Icon
---@param label string
---@param fn fun()
function ui.barButton(icon, label, fn) end

---A slanted button of the result screen, right of its retry one and of those already there: asked for once the
---"LevelOver" scene is told. It hides with the retry button.
---```lua
---on("scene", function(name)
---  if name == "LevelOver" then ui.resultButton("Again", function() toast("Again") end) end
---end)
---```
---@param label string
---@param fn fun()
function ui.resultButton(label, fn) end

---A `ui.resultButton` starting the chart just played another way, given to `fn`. It isn't there when that can't be: in
---a room, a challenge mode run, a replay's result or a chart the song list doesn't have yet. When the story goes on from
---the result screen, a tap only says so.
---```lua
---on("scene", function(name)
---  if name ~= "LevelOver" then return end
---  ui.againButton("Hard Rock", function(chart) phigrospp.play(chart.id, chart.difficulty, 16) end)
---end)
---```
---@param label string
---@param fn fun(chart: Chart)
function ui.againButton(label, fn) end

---A switch like a song screen's Mirror one, after it and those already there: lit while `lit` says so, `fn` runs on
---a tap. `label` is its text, or a function giving it each frame. One that would reach the buttons left of Play
---starts a line under Mirror. Only a song screen has them: asked for on another one, it's an error.
---```lua
---local practice = setting("Practice", false)
---on("songs", function() ui.switch("Practice", practice, function() practice(not practice()) end) end)
---```
---@param label string|fun(): string
---@param lit fun(): boolean
---@param fn fun()
function ui.switch(label, lit, fn) end

---A tab left of the chapter screen's settings and of those already there, showing an icon: asked for at each
---"ChapterSelector" scene.
---```lua
---on("scene", function(name)
---  if name == "ChapterSelector" then ui.shortcut("users", open) end
---end)
---```
---@param icon Icon
---@param fn fun()
function ui.shortcut(icon, fn) end

---Slides the song list out to the left and an empty page in.
---```lua
---local page = ui.page()
---page:part("topbar")
---page:part("background")
---page:back()
---```
---@return Page
function ui.page() end

---The game's popup. From a button's function or a coroutine, it waits for the game's loading screen and a popup with a
---`progress` to go, then for the choice, and returns true for yes. From anywhere else (`on("update")`, a socket's
---message...), it waits for a menu without a popup, one after the other, and gives the choice to `done`. The song list is
---off under it. Android's back answers no, or yes when `no` is false.
---```lua
---if ui.confirm({ title = "Delete replay", message = "...", yes = "Delete", danger = true }) then end
---on("room", function(room)
---  if not room then ui.confirm({ title = "You left the room", yes = "OK", no = false }) end
---end)
---ui.confirm({ title = "Join?", done = function(yes) if yes then print("joining") end end })
---```
---@param options ConfirmOptions
---@return boolean yes
---@return string? text
function ui.confirm(options) end

---Closes the open popup, its confirm returning what's given.
---```lua
---button("Ask", function()
---  after(5, function() ui.close(false) end) -- no answer in 5 seconds is a no
---  if ui.confirm({ title = "Still there?" }) then toast("Yes") end
---end)
---```
---@param ... any
function ui.close(...) end

---A popup of tiles to pick one of, called like confirm: returns the value of the one tapped, nothing when the player
---backs out. Outside of a coroutine, `done` gets it.
---```lua
---local value = ui.choose("ggmolly#0042", { { icon = "eye", label = "Watch", colour = ui.colours.green, value = "watch" } })
---```
---@param title string
---@param choices ChooseTile[]
---@param done? fun(value: any)
---@return any
function ui.choose(title, choices, done) end

---A bar slanted like the game's, from its top left corner.
---```lua
---local bar = ui.bar(parent, "my-bar", { 0, 96 }, { 600, 96 }, ui.colours.faint)
---view.text(bar.transform, { 40, 48 }, 34, "In the bar")
---```
---@param parent Unity
---@param name string
---@param pos Vector
---@param size Vector
---@param colour Colour
---@return LeanPolygon
function ui.bar(parent, name, pos, size, colour) end

---A song's illustration cut to fill such a bar, what's put in it is cut to its shape too. It's the level's own when
---the level has one. A few songs have one per
---level: given a level, it's that level's.
---```lua
---ui.cover(row, "my-cover", { 0, 96 }, { 170, 96 }, "Glaciaxion.SunsetRay.0", "IN")
---ui.cover(root, "my-big-cover", { 200, 900 }, { 900, 600 }, "Glaciaxion.SunsetRay.0", nil, true)
---```
---@param parent Unity
---@param name string
---@param pos Vector
---@param size Vector
---@param id string # the song's id, a custom song's too
---@param level? Difficulty
---@param sharp? boolean # the full illustration instead of the small one, for a big bar
---@return LeanPolygon
function ui.cover(parent, name, pos, size, id, level, sharp) end

---@class CarouselOptions
---@field count integer
---@field card fun(root: Unity, i: integer) # fills a card from its bottom left, once it comes into sight
---@field select? fun(i: integer) # runs when another card opens, the first one too
---@field tap? fun(i: integer) # runs when the open card is tapped, as a button's function does
---@field at? integer # the card open at first, 1 when left out
---@field width? number # an open card's, 1.3 times the height when left out
---@field narrow? number # a closed card's, a quarter of the height when left out

---Slanted cards side by side like the chapters': the one in the middle is open, the others are narrow. They follow a
---finger and settle on a card, and a tap on a closed one opens it. `go(i)` opens one, `at()` is the open one.
---```lua
---local ids = { "Glaciaxion.SunsetRay.0", "Igallta.SeURa.0" }
---local carousel = ui.carousel(root, "my-songs", { 0, 600 }, { view.width, 560 }, {
---  count = #ids,
---  width = 800,
---  card = function(card, i) ui.cover(card, "my-cover", { 0, 560 }, { 800, 560 }, ids[i], nil, true) end,
---  select = function(i) title.text = song(ids[i]).name end,
---  tap = function(i) phigrospp.play(ids[i], "HD") end,
---})
---carousel.go(2)
---```
---@param parent Unity
---@param name string
---@param pos Vector
---@param size Vector
---@param options CarouselOptions
---@return { transform: Unity, go: fun(i: integer), at: fun(): integer }
function ui.carousel(parent, name, pos, size, options) end

---A song's blurred illustration over all of `parent`, to put first on a dark panel. Without an id it's the one behind the
---menu. Returns what fades it to another song's, or to a Texture as it is (`phigrospp.jpg` blurs one).
---```lua
---local canvas = ui.screen("my-mod", 50)
---local panel = ui.panel(canvas, "my-panel", nil, 1)
---local behind = ui.backdrop(panel.transform, "my-backdrop")
---behind("Glaciaxion.SunsetRay.0")
---```
---@param parent Unity
---@param name string
---@param id? string
---@return fun(of?: string|Unity) show
function ui.backdrop(parent, name, id) end

---A screen sliding in over a canvas and its shade.
---```lua
---local canvas = ui.screen("my-mod", 50)
---local panel = ui.panel(canvas, "my-panel", function() print("gone") end)
---ui.rect(panel.transform, "my-box", { 100, 100 }, { 400, 300 }, ui.colours.dark)
---after(3, panel.close)
---```
---@param canvas Unity
---@param name string
---@param closed? function
---@param shade? number # how dark it is (0.85), for a screen whose texts go over what's under
---@return Panel
function ui.panel(canvas, name, closed, shade) end

---A component on a new object under `parent`, placed from its bottom left corner: what `ui.rect` and `ui.text` make
---theirs with.
---```lua
---local raw = ui.place(parent, "my-picture", CS.UnityEngine.UI.RawImage, { 0, 0 }, { 400, 400 })
---```
---@param parent Unity
---@param name string
---@param kind Unity # a component's class
---@param pos Vector
---@param size Vector
---@param pivot? Vector # `{ 0, 0.5 }` when left out
---@return Unity component
function ui.place(parent, name, kind, pos, size, pivot) end

---A plain Image in a color, placed like `ui.place`.
---```lua
---local box = ui.rect(parent, "my-box", { 100, 100 }, { 400, 300 }, ui.colours.dark)
---box.sprite = image("logo.png")
---```
---@param parent Unity
---@param name string
---@param pos Vector
---@param size Vector
---@param colour Colour
---@param pivot? Vector
---@return Image image
function ui.rect(parent, name, pos, size, colour, pivot) end

---An empty object at its parent's bottom left, to hold others: destroying it takes them all.
---```lua
---local row = ui.group(parent, "my-row")
---ui.rect(row, "my-dot", { 20, 20 }, { 10, 10 }, ui.colours.red)
---```
---@param parent Unity
---@param name string
---@return RectTransform group
function ui.group(parent, name) end

---Makes a graphic (`ui.rect`, `ui.text`...) a button running `fn` when tapped, with the sound the game's own buttons
---make: `"back"` is the one of those that leave. It makes none during a song.
---```lua
---ui.tappable(ui.rect(parent, "my-tap", { 0, 0 }, { 200, 80 }, { 0, 0, 0, 0 }), function() toast("Tapped") end)
---```
---@param shape Unity
---@param fn fun()
---@param sound? "tap"|"back" # "tap" when left out
function ui.tappable(shape, fn, sound) end

---A Text in white, placed like `ui.place`, its text overflowing its box. `alignment` is a TextAnchor.
---```lua
---local label = ui.text(parent, "my-label", font, { 40, 40 }, { 0, 0 }, 32, 3) -- MiddleLeft
---label.text = "Hello"
---```
---@param parent Unity
---@param name string
---@param font Unity
---@param pos Vector
---@param size Vector
---@param fontSize number
---@param alignment integer
---@param pivot? Vector
---@return Text text
function ui.text(parent, name, font, pos, size, fontSize, alignment, pivot) end

---A dark slanted chip with a gold text, dropping in under a text of the game's player bar, their right ends together.
---Returns its text, to change what it says.
---```lua
---on("scene", function(name)
---  if name ~= "LevelOver" then return end
---  local bar = CS.UnityEngine.Object.FindObjectOfType(CS.PlayerBarControl)
---  ui.chip(bar.rank, "my-chip", "3 plays today", 2) -- under the RKS and points chips of Phigros++
---end)
---```
---@param under Text
---@param name string
---@param value string
---@param row integer # how many chips have their place above it, 0 for right under the text
---@return Text
function ui.chip(under, name, value, row) end

---@class FieldOptions
---@field hint string # shown while it's empty
---@field value? string # its text at first
---@field size? number # its text's, 28 when left out
---@field limit? integer # how many characters it takes at most
---@field wrap? boolean # a long text goes over several lines
---@field lines? boolean # as `wrap`, and enter starts a new line
---@field done? fun(text: string) # runs once the keyboard is closed, not with back, as a button's function does

---A text box from the middle of its left side: the keyboard opens when it's tapped, and `done` gets the text once it's
---closed. A mod can't read a text box otherwise, as the player types in those of Phigros++ and of other mods too.
---```lua
---ui.field(parent, "my-name", font, { 100, 600 }, { 500, 76 }, {
---  hint = "Your name",
---  value = "Molly",
---  limit = 20,
---  done = function(text) toast("Hello " .. text) end,
---})
---```
---@param parent Unity
---@param name string
---@param font Unity
---@param pos Vector
---@param size Vector
---@param options FieldOptions
---@return Unity field # its `transform` places it, its text is only told to `done`
function ui.field(parent, name, font, pos, size, options) end

---The font of the menus, for what `ui.text`, `ui.rows`... draw in one of them. A view has it already.
---```lua
---local canvas = ui.screen("my-mod", 50)
---ui.text(canvas, "my-label", ui.menuFont(), { 40, 40 }, { 0, 0 }, 32, 3).text = "Hi" -- MiddleLeft
---```
---@return Unity font
function ui.menuFont() end

---The font of the score, in a song.
---```lua
---on("song", function() ui.text(canvas, "my-label", ui.scoreFont(), { 40, 40 }, { 0, 0 }, 32, 3).text = "Hi" end)
---```
---@return Unity font
function ui.scoreFont() end

---A canvas over everything in any scene, 1080 units high like the game's menus and `width` wide, whose buttons take
---taps.
---```lua
---local canvas, width = ui.screen("my-mod", 50)
---print(width) --> 1617.98 on a 3200x2136 screen
---ui.rect(canvas, "my-corner", { width - 120, 1080 - 120 }, { 100, 100 }, ui.colours.red)
---```
---@param name string
---@param order integer
---@return RectTransform canvas
---@return number width
function ui.screen(name, order) end

---A canvas over everything in screen pixels, with no scaling and taking no taps: what's drawn over a song.
---```lua
---local canvas = ui.overlay("my-hud", 32000).transform
---ui.text(canvas, "my-label", ui.scoreFont(), { 40, 40 }, { 0, 0 }, 32, 3).text = "Hi"
---```
---@param name string
---@param order integer # canvases of a higher order are drawn over
---@return GameObject
function ui.overlay(name, order) end

---A line of text over the song: on the left under the pause button, or on the right under the score and what shows
---there. The lines of every mod are stacked, they hide while the song is paused and go when it's left. Ask for the line
---once as the mod loads, then call it at any time of a song: outside of one it does nothing. A restart in place (the
---`restart` event) keeps what it says.
---```lua
---local say = ui.hud("left")
---on("song", function(chart) say(chart.name) end)
---on("hit", function(hit)
---  if hit.judgement == "miss" then say("Missed", ui.colours.red) end
---end)
---on("restart", function() say() end) -- clears it
---```
---@param side "left"|"right"
---@return fun(text?: string, colour?: Colour) say # shows the text, white unless given a color, or clears it without one
function ui.hud(side) end

---The dialog shown (`ui.confirm`, `ui.choose`), dead or nil when none is: what reads touches itself leaves them alone
---while it's open.
---```lua
---if not il2cpp.alive(ui.dialog) then react(touches()) end
---```
---@type GameObject?
ui.dialog = nil

---Whether a page (`ui.page`) is over the song list.
---```lua
---print(ui.paging()) --> false
---```
---@return boolean
function ui.paging() end

---The red of buttons that delete.
---@type Colour
ui.danger = {}

---A screen of its own over the menus.
---```lua
---local view = ui.view("my-mod")
---button("Open", function()
---  view.show("main")
---  view.part("all", "", function(root)
---    view.back(root, view.hide)
---    view.text(root, { view.left, view.top }, 44, "My mod")
---  end)
---end)
---```
---@param name string
---@return View
function ui.view(name) end

---Fingers on a shape of a canvas `ui.screen` made, every one of them: `began` runs as one lands on the shape, then
---`moved` and `ended` (lifted or canceled) follow that finger wherever it goes. `x` and `y` are in the shape's units from
---its bottom left. A finger goes to the shape made last under it, never to one hidden or under a popup or a toast. The
---functions run like a button's, so they can wait for a popup.
---```lua
---local area = ui.rect(canvas, "my-pad", { 100, 100 }, { 600, 400 }, ui.colours.faint)
---ui.touch(area, {
---  began = function(x, y, finger) print("down", x, y) end,
---  moved = function(x, y) dot.transform.anchoredPosition = { x, y } end,
---  ended = function(x, y) print("up", x, y) end,
---})
---```
---@param shape Unity
---@param on { began?: fun(x: number, y: number, finger: integer), moved?: fun(x: number, y: number, finger: integer), ended?: fun(x: number, y: number, finger: integer) }
function ui.touch(shape, on) end

---The system's keyboard holding `value`, from a button's function or a coroutine: waits and returns what was typed, a
---number when `value` is one (its keyboard has the digits), nil when the player backs out or types no number.
---```lua
---button("Rename", function()
---  local name = ui.ask("Name", "Untitled")
---  local bpm = ui.ask("BPM", 120)
---  if name and bpm then print(name, bpm) end --> Song	174
---end)
---```
---@param hint string # shown while it's empty
---@param value string|number
---@return string|number?
function ui.ask(hint, value) end

---Whether a point of the screen (pixels) is on a toast, for what reads the touches itself.
---```lua
---for _, touch in ipairs(touches()) do
---  if not ui.toasted(touch.x, touch.y) then press(touch) end
---end
---```
---@param x number
---@param y number
---@return boolean
function ui.toasted(x, y) end

---A player's avatar in a square, from the game's key of it.
---```lua
---ui.avatar(row, "my-avatar", { 40, 48 }, 64, appearance().avatar)
---```
---@param parent Unity
---@param name string
---@param pos Vector
---@param size number
---@param key string
---@return Image
function ui.avatar(parent, name, pos, size, key) end

---A player, as phigros.tools gives them in its answers.
---@class Player
---@field name string
---@field number integer # what follows the # of their tag
---@field avatar string # the game's key of it, one this version doesn't have shows as the default one
---@field roles? string[] # the roles whose tags show

---A player from the middle of their left side: avatar, name, number and role tags. Returns how wide it is, without the
---tags when they go over the name.
---```lua
---local player = { name = "ggmolly", number = 42, avatar = appearance().avatar, roles = { "supporter" } }
---local width = ui.player(row, "my-player", font, { 40, 48 }, 64, player)
---ui.player(row, "my-offline", font, { 60 + width, 48 }, 64, player, ui.colours.dim) -- name and avatar dimmed
---```
---@param parent Unity
---@param name string
---@param font Unity
---@param pos Vector
---@param size number # the avatar's, the texts follow it
---@param player Player
---@param ink? Colour # the name's, white when left out. The avatar is as see-through as it
---@param above? boolean # the role tags go over the name, smaller, instead of after the number
---@param box? number # the width all of it fits in: the number goes first, then a long name is cut and ends with "..."
---@return number width
function ui.player(parent, name, font, pos, size, player, ink, above, box) end

---The header `category` draws, for a tab or a screen drawing its own rows. It fills `area`, as wide as the slanted rows
---under it and `ui.HEADER` high.
---```lua
---local area = ui.rect(list.rows, "my-header", { 0, 0 }, { list.width, ui.HEADER }, { 0, 0, 0, 0 }, { 0, 1 }).transform
---ui.header(area, font, "Songs", "play", "12 of them")
---```
---@param area Unity
---@param font Unity
---@param label string
---@param icon? Icon
---@param note? string # written at its right end
function ui.header(area, font, label, icon, note) end

---The tags of a player's roles (`player.roles` in what phigros.tools answers), which look as the site says, from the
---middle of their left side. Returns what holds them, nil for a player without any, and how wide they are.
---```lua
---local tags, width = ui.roles(row, "my-roles", font, { 300, 48 }, 34, { "supporter" })
---```
---@param parent Unity
---@param name string
---@param font Unity
---@param pos Vector
---@param size number # how high they are
---@param roles? string[]
---@return Transform?, number
function ui.roles(parent, name, font, pos, size, roles) end

---A list scrolling like the game's: bars `width` wide go in `list.rows` at `{ -y * slope, -y }`,
---`list.content.sizeDelta`'s y is their height. Without a width it's upright: what's put in rows scrolls straight
---up and down, with a thin bar on its right. Rows alike are simpler with `ui.rows`.
---```lua
---local list = ui.list(root, "my-list", { 200, 30 }, { 1200, 900 }, 1000)
---local slope = CS.SettingItemsManager.InverseSlope
---for i, name in ipairs(names) do
---  local y = (i - 1) * 108
---  view.plate(list.rows, { -y * slope, -y }, { list.width, 96 }, ui.colours.faint, 34, name)
---end
---list.content.sizeDelta = { 0, #names * 108 }
---```
---@param parent Unity
---@param name string
---@param pos Vector
---@param size Vector
---@param width? number
---@return { transform: Unity, content: Unity, rows: Unity, width: number? }
function ui.list(parent, name, pos, size, width) end

---@class RowsOptions
---@field height number # a row's
---@field width? number # a row's: `ui.rows` needs it, `View.rows` makes it 70% of the screen when left out
---@field bottom? number # `View.rows` only: where the list ends above the bottom of the screen, 30 when left out
---@field columns? integer # makes it a wall: how many items sit side by side in `width`, 1 when left out
---@field row fun(root: Unity, item: any, width: number, bar: LeanPolygon) # fills an item's row (its cell with `columns`, `width` is then the cell's) from its bottom left, `bar.color` is its color
---@field items? any[] # an item per row. Without `more` either, a spinner shows: draw the list again once they're there
---@field empty? string # said in the middle of a list without any item
---@field icon? Icon # over what an empty list says
---@field action? { label: string, tap: fun() } # a button under what an empty list says
---@field still? boolean # the first rows are there at once instead of coming in one after the other, `View.rows` decides it itself
---@field tap? fun(item: any) # runs when a row is tapped, as a button's function does
---@field more? fun(count: integer, tapped?: boolean): any[], (boolean|string)?, string? # gives the items a page at a time instead of `items`

---A list of slanted rows alike, scrolling like the game's, from its bottom left corner.
---
---With `more`, the rows come a page at a time, with a spinner while they load. It gets how many rows there are, runs in
---a coroutine so it can wait, and returns up to three things:
---- the next items, `{}` for none
---- whether others follow: `true` to be asked again near the end of the list, a text for a last row saying it, which
---  asks again once tapped (`tapped` is then true), nothing when it was the last page
---- what went wrong, if something did: written in the middle of an empty list nothing follows, in a toast otherwise
---  (once, until it's something else)
---
---`reload()` empties a list with `more` and asks for its first page again.
---```lua
---ui.rows(root, "my-songs", font, { 0, 30 }, { view.width, 880 }, {
---  width = 1200,
---  height = 88,
---  items = songs(),
---  empty = "No song yet",
---  row = function(row, item) view.text(row, { 60, 44 }, 36, item.name) end,
---  tap = function(item) toast(item.composer) end,
---})
---
---local players = ui.rows(root, "my-players", font, { 0, 30 }, { view.width, 880 }, {
---  width = 1200,
---  height = 88,
---  empty = "No player yet",
---  row = function(row, item) view.player(row, { 60, 44 }, 64, item.player) end,
---  more = function(count)
---    local path = ("/api/players?page=%d"):format(count // 50 + 1) -- 50 players a page
---    local status, body = phigrospp.request("GET", path)
---    if status ~= 200 then return {}, "Try again", "phigros.tools can't be reached" end
---    local answer = phigrospp.json.decode(body)
---    return answer.players, count + #answer.players < answer.count
---  end,
---})
---players.reload()
---```
---@param parent Unity
---@param name string
---@param font Unity
---@param pos Vector
---@param size Vector
---@param options RowsOptions
---@return { transform: Unity, reload: fun() }
function ui.rows(parent, name, font, pos, size, options) end

---A RawImage looping a video file without sound, showing `poster` (a Texture) until it plays. One of a site is downloaded
---with `phigrospp.fetch` first.
---```lua
---ui.video(parent, "my-clip", { 0, 0 }, { 640, 360 }, phigrospp.dir() .. "clip.mp4")
---```
---@param parent Unity
---@param name string
---@param pos Vector
---@param size Vector
---@param path string
---@param poster? Unity
---@param pivot? Vector
---@return RawImage
function ui.video(parent, name, pos, size, path, poster, pivot) end

---Shows a texture, the image shrinking to its shape.
---```lua
---local shown = ui.place(parent, "my-picture", CS.UnityEngine.UI.RawImage, { 0, 0 }, { 400, 400 })
---ui.fit(shown, phigrospp.texture(phigrospp.read(phigrospp.dir() .. "art.png")))
---```
---@param rawImage Unity
---@param texture Unity
function ui.fit(rawImage, texture) end

---A loading circle turning around its middle at `pos` until it's destroyed, white unless given a color.
---```lua
---local spinner = ui.spinner(parent, "my-spinner", { 600, 40 }, 48)
---phigrospp.fetch("GET", url, nil, function() UE.Object.Destroy(spinner.gameObject) end)
---```
---@param parent Unity
---@param name string
---@param pos Vector
---@param size number
---@param colour? Colour
---@return Image
function ui.spinner(parent, name, pos, size, colour) end

---A checkbox ending at `pos`, its box before its label, both `size` high: `fn` runs when either is tapped. Returns
---what ticks it or not, and how wide it is.
---```lua
---local tick
---tick = ui.checkbox(parent, "my-check", font, { 600, 40 }, 32, "Mirror", mirrored, function()
---  mirrored = not mirrored
---  tick(mirrored)
---end)
---```
---@param parent Unity
---@param name string
---@param font Unity
---@param pos Vector
---@param size number
---@param label string
---@param checked boolean
---@param fn fun()
---@return fun(on: boolean) tick
---@return number width
function ui.checkbox(parent, name, font, pos, size, label, checked, fn) end

---@class SliderOptions
---@field min number
---@field max number
---@field step? number # 1 when left out
---@field values number[] # where its thumbs start, from the lowest: one is a slider, two a range
---@field text? fun(value: number): string # writes each value over the track, between a - and a +. The track is alone without it
---@field change fun(...: number) # gets every value as one moves
---@field colour? Colour # the thumbs', white when left out

---@class Slider
---@field height number
---@field set fun(...: number) # moves the thumbs, without running `change`

---A track with a thumb for each of its values, in a screen or a popup's `body`. A thumb is dragged, or moved by a step
---with the - and + around its value, and never crosses another one. `pos` is its bottom left corner.
---```lua
---local low, high = 13, 15
---local ok = ui.confirm({ title = "Which levels?", yes = "OK", body = function(root, font, width)
---  return ui.slider(root, "my-range", font, { 0, 0 }, width, { min = 1, max = 18, values = { low, high }, text = tostring,
---    change = function(from, to) low, high = from, to end }).height
---end })
---```
---@param parent Unity
---@param name string
---@param font Unity
---@param pos Vector
---@param width number
---@param options SliderOptions
---@return Slider slider
function ui.slider(parent, name, font, pos, width, options) end

---@class SegmentsOptions
---@field choices { label: string, value: any }[]
---@field value any # the one picked at first
---@field change fun(value: any)
---@field colour? Colour # the picked one's plate, white when left out
---@field size? number # the labels', 32 when left out

---Slanted plates side by side to pick one of, the picked one lit, in a screen or a popup's `body`. They share `size`
---from its bottom left corner, `pos`. Returns what picks a value from code, without running `change`.
---```lua
---local pick = ui.segments(parent, "my-sort", font, { 60, 800 }, { 600, 72 }, { value = "date",
---  choices = { { label = "Date", value = "date" }, { label = "Score", value = "score" } },
---  change = function(value) print("sorted by", value) end })
---```
---@param parent Unity
---@param name string
---@param font Unity
---@param pos Vector
---@param size Vector
---@param options SegmentsOptions
---@return fun(value: any) pick
function ui.segments(parent, name, font, pos, size, options) end

---@class MomentOptions
---@field value? integer # the time picked at first, in seconds as `os.time` gives it: the soonest when left out or gone
---@field days? integer # how many days ahead it goes, 365 when left out
---@field change fun(time: integer) # gets the time as it changes, and at once the one picked at first

---A calendar to pick a day and a time in, to the quarter of an hour, in the device's time zone and never in the past, in a
---screen or a popup's `body`. `pos` is its bottom left corner. Returns how high it is.
---```lua
---local time
---local ok = ui.confirm({ title = "When?", yes = "OK", body = function(root, font, width)
---  return ui.moment(root, "my-time", font, { 0, 0 }, width, { change = function(value) time = value end })
---end })
---if ok then toast(os.date("See you on %d %b at %H:%M", time)) end
---```
---@param parent Unity
---@param name string
---@param font Unity
---@param pos Vector
---@param width number
---@param options MomentOptions
---@return number height
function ui.moment(parent, name, font, pos, width, options) end

-- # The device

---A Texture2D of a png's or jpg's bytes.
---```lua
---local texture = phigrospp.texture(phigrospp.read(phigrospp.dir() .. "art.png"))
---print(texture.width, texture.height) --> 1024	512
---```
---@param bytes string
---@return Texture2D
function phigrospp.texture(bytes) end

---Keeps a texture or sprite made by a mod until the next reload: Unity destroys those nothing uses when scenes change.
---Returns it.
---```lua
---local sprite = phigrospp.asset(CS.UnityEngine.Sprite.Create(texture, { 0, 0, 64, 64 }, { 0.5, 0.5 }))
---```
---@param object Unity
---@return Unity
function phigrospp.asset(object) end

---A white `n` by `n` sprite drawn from `shape(x, y)`, the distance in pixels from a pixel to the shape's edge (negative
---inside), its center at 0, 0. The Image showing it tints it. Given a `border`, that many pixels of each side keep
---their size when it's drawn sliced (an Image's type Sliced, a SpriteRenderer's drawMode 1).
---```lua
---local disc = phigrospp.sprite(64, function(x, y) return math.sqrt(x * x + y * y) - 30 end)
---ui.rect(parent, "my-dot", { 0, 0 }, { 64, 64 }, ui.colours.gold).sprite = disc
---```
---@param n integer
---@param shape fun(x: number, y: number): number
---@param border? integer
---@return Sprite
function phigrospp.sprite(n, shape, border) end

---Runs `fn` when a Button of the game's UI is tapped, as `ui.tappable` does for a graphic: in a coroutine, so it can
---wait for a dialog, and not again while it waits. A button Phigros++ already uses, as the player's bar, is refused.
---```lua
---local result = CS.UnityEngine.Object.FindObjectOfType(CS.LevelOverControl)
---phigrospp.click(result.retryButton, function() toast("Again!") end)
---```
---@param button Unity
---@param fn fun()
function phigrospp.click(button, fn) end

---The system's share sheet for a text.
---```lua
---button("Share my RKS", function() phigrospp.share(("My RKS is %.2f"):format(rks())) end)
---```
---@param text string
function phigrospp.share(text) end

---The system's file picker for mime types, from a button's function or a coroutine: waits and returns the file's bytes
---(32 MB at most) and name, nothing when the player backs out, nil and why when it can't be read.
---```lua
---button("Import a skin", function()
---  local data, name = phigrospp.pick("application/zip", "application/octet-stream")
---  if not data then return toast(name or "Nothing picked") end -- name is why it couldn't be read
---  print(name, #data) --> skin.zip	2306842
---end)
---```
---@param ... string # mime types
---@return string? data
---@return string name
function phigrospp.pick(...) end

---Whether the device has an Android hardware feature, false on iOS.
---```lua
---print(phigrospp.feature("android.hardware.telephony")) --> false on a tablet
---```
---@param name string # "android.hardware.telephony"
---@return boolean
function phigrospp.feature(name) end

---Phigros++'s own mods only.
---Shows a status on the player's Discord profile, through the Discord app of the device (on iOS through their account,
---once linked with `phigrospp.discordAccount`), nil clears
---it. Discord takes 2 every 20 seconds and drops the others. Times are Unix seconds: from `start` it counts up, to `ends` down. `name`
---is what the player plays, "Phigros++" when not given. Up to 2 `buttons` link to pages (others see them, the player
---doesn't), a `party` shows "(size of max)", and with `join` a Join that opens
---`https://phigros.tools/_discord/join?secret=<join>` on Android (the room's page when it's a room's id).
---```lua
---phigrospp.presence({ details = "Glaciaxion", state = "IN Lv.12", start = os.time() })
---phigrospp.presence({ details = "Editing a chart", image = "https://example.com/cover.png", imageText = "My chart" })
---phigrospp.presence({ details = "In a room", party = { id = "abc", size = 3, max = 8, join = "abc" },
---  buttons = { { label = "Watch the room", url = "https://phigros.tools/rooms/abc" } } })
---phigrospp.presence(nil)
---```
---@param status { name?: string, details?: string, state?: string, start?: integer, ends?: integer, image?: string, imageText?: string, icon?: string, iconText?: string, buttons?: { label: string, url: string }[], party?: { id: string, size: integer, max: integer, join?: string } }?
function phigrospp.presence(status) end

---Phigros++'s own mods only.
---Whether `phigrospp.presence` shows anything: false on Android without the Discord app, and in an app patched without
---Discord's SDK (by an older installer, or an older Phigros++ on iOS).
---@type boolean
phigrospp.presenceAvailable = false

---Phigros++'s own mods only.
---On iOS, where Discord shows the status only through the player's account: whether it's linked, or with true asks
---the player in the Discord app to link it, with false unlinks it. The built-in Discord status has its button. nil on
---Android, which needs no account, and without Discord's SDK.
---```lua
---if phigrospp.discordAccount and not phigrospp.discordAccount() then phigrospp.discordAccount(true) end
---```
---@type (fun(link?: boolean): boolean?)?
phigrospp.discordAccount = nil

---Asks Android to keep the screen at this rate when idle, none for the fastest.
---```lua
---phigrospp.frameRate(120)
---phigrospp.frameRate() -- the fastest the screen goes
---```
---@param hz? number
function phigrospp.frameRate(hz) end

---The screen's rate now (Hz).
---```lua
---print(phigrospp.refreshRate()) --> 60.000003814697
---```
---@return number
function phigrospp.refreshRate() end

---Android's thermal status, 0 (none) to 6.
---```lua
---if phigrospp.thermal() >= 3 then toast("The device is hot") end
---```
---@return integer
function phigrospp.thermal() end

---The frame rate Unity aims for. On iOS, where `Application.targetFrameRate` can't be read, it's the screen's top
---refresh rate (`phigrospp.refreshRate`), what the game's asked rate is capped at there.
---```lua
---print(phigrospp.targetFrameRate()) --> 240
---```
---@return number
function phigrospp.targetFrameRate() end

---The system and its version, "Android 14" or "iOS 17.5".
---```lua
---print(phigrospp.system()) --> Android 15
---```
---@return string
function phigrospp.system() end

---@type "android"|"ios"
phigrospp.platform = "android"

---Seconds Phigros++ ran on the game's thread since it started.
---```lua
---print(("%.1f s"):format(phigrospp.busy())) --> 147.7 s
---```
---@return number
function phigrospp.busy() end

---Phigros++'s own mods only.
---Seconds each mod's handlers and hooks took since load, by mod name.
---@type table<string, number>
phigrospp.spent = {}

---Runs `fn` once a finger stayed `seconds` where `on` says a point of the screen (pixels) is.
---```lua
----- holding the pause button for half a second restarts the song
---phigrospp.hold(function(x, y) return playing() and phigrospp.pauseButton(x, y) end, 0.5, phigrospp.restart)
---```
---@param on fun(x: number, y: number): boolean
---@param seconds number
---@param fn fun()
function phigrospp.hold(on, seconds, fn) end

-- # Network

---An HTTPS request to a host the mod's `mod.json` asks for ([[Samuelle]]), `timeout` in seconds (30, 0 for none, for big
---files). Redirects aren't followed. `status` is 0 when the server couldn't be reached or the answer was cut. Without
---`done`, in a coroutine (a button's function, `ui.confirm`'s caller...), it waits and returns `status, body` instead.
---```lua
---phigrospp.fetch("GET", "https://api.example.com/songs", nil, function(status, body)
---  if status ~= 200 then return toast("Offline") end
---  print(#phigrospp.json.decode(body)) --> 211
---end)
---button("Check", function()
---  local status = phigrospp.fetch("GET", "https://api.example.com/songs")
---  toast(status == 200 and "Online" or "Offline")
---end)
---```
---@param method string
---@param url string
---@param body? string
---@param done? fun(status: integer, body: string)
---@param timeout? number
---@return UnityWebRequest|integer, string? # without `done`, status and body
function phigrospp.fetch(method, url, body, done, timeout) end

---Opens an `https://` page in the browser, once the mod's `mod.json` asked for links ([[Samuelle]]).
---```lua
---button("Guide", function() phigrospp.open("https://example.com/guide") end)
---```
---@param url string
function phigrospp.open(url) end

---Phigros++'s own mods only. `phigrospp.fetch` to a path of phigros.tools, which waits the same without `done`.
---```lua
---phigrospp.request("GET", "/api/rooms", nil, function(status, body)
---  if status == 200 then print(#phigrospp.json.decode(body)) end
---end)
---```
---@param method string
---@param path string
---@param body? string
---@param done? fun(status: integer, body: string)
---@return UnityWebRequest|integer, string?
function phigrospp.request(method, path, body, done) end

---Phigros++'s own mods only. `phigrospp.request` signed as the player, so phigros.tools knows who asks. Signed requests
---go one at a time, in order, and wait the same without `done`.
---```lua
---phigrospp.signed("PUT", "/api/fancharts/" .. hash, text, function(status) print(status) end)
---```
---@param method string
---@param path string
---@param body? string
---@param done? fun(status: integer, body: string)
---@return integer?, string?
function phigrospp.signed(method, path, body, done) end

---Waits in a coroutine for what `start` gives its callback `back`, and returns it: any callback API, waited on.
---```lua
---button("Later", function()
---  phigrospp.wait(function(back) after(2, back) end)
---  toast("Two seconds later")
---end)
---```
---@param start fun(back: fun(...))
---@return any ...
function phigrospp.wait(start) end

---@class SocketHandlers
---@field open? fun()
---@field message? fun(data: string, binary: boolean) # a whole message, text unless binary
---@field close? fun() # it ended or never opened

---A WebSocket (`wss://`) to a host the mod's `mod.json` asks for, carrying texts, and bytes as binary messages.
---```lua
---local socket
---socket = phigrospp.socket("wss://example.com/live", {
---  open = function() socket.send("hello") end,
---  message = function(data, binary) print(binary and #data .. " bytes" or data) end,
---  close = function() print("closed") end,
---})
---socket.send(phigrospp.read(phigrospp.dir() .. "cover.png"), true) -- binary
---```
---@param url string
---@param handlers SocketHandlers
---@return { send: fun(data: string, binary?: boolean), close: fun() }
function phigrospp.socket(url, handlers) end

---Phigros++'s own mods only.
---A socket of phigros.tools signed in with the player's key (`domain` goes before what's signed): `heard[t](message)`
---runs for each json object by its `t`, "welcome" first, `heard.part(data)` for a binary message, `closed()` once it
---dropped. `send` takes a table, or a string sent as it is (bytes with `binary`). What's sent before the welcome waits
---for it, across drops too, and goes right before what `heard.welcome` sends. `ready()` says whether it went. `open()`
---makes a dropped channel again, `close()` ends it and forgets what waited. `path` may be a whole `ws://` or `wss://`
---url instead.
---
---A `kept` channel follows the profile: it's made once there's one, again a while after it dropped (a second, twice as
---long each time up to a minute), and closed when the profile changes, `closed(true)` then. `close()` ends it until
---`open()` or another profile.
---```lua
---local channel = phigrospp.channel("/api/room", "phigros.tools rooms v1\0", {
---  welcome = function(message) print(message.t) end, --> welcome
---}, function() print("gone") end)
---channel.send({ t = "join", room = "ABCD" }) -- goes once the server said welcome
---```
---@param path string # "/api/room"
---@param domain string
---@param heard table<string, fun(message: table|string)>
---@param closed fun(moved: boolean?) # moved: a kept channel closed for another profile
---@param kept? boolean
---@return { send: fun(message: table|string, binary?: boolean), ready: fun(): boolean, close: fun(), open: fun() }
function phigrospp.channel(path, domain, heard, closed, kept) end

-- # Replays

phigrospp.replay = {}

---The replays of a chart on the device, in no particular order: each one's file and header (score, date...).
---```lua
---for _, replay in ipairs(phigrospp.replay.list("Glaciaxion.SunsetRay.0", "IN")) do
---  print(replay.path, replay.header.score)
---end
---```
---@param id string
---@param difficulty Difficulty
---@return { path: string, header: table }[]
function phigrospp.replay.list(id, difficulty) end

---Of a chart's replays, the best for each set of modifiers they rank with (`phigrospp.modifiers.ranked`), by its
---bits. Those ranking without any aren't in it.
---```lua
---local best = phigrospp.replay.bests(phigrospp.replay.list(id, "IN"))
---print(best[16] and best[16].header.score) -- the best with Hard Rock
---```
---@param list table
---@return table
function phigrospp.replay.bests(list) end

---A button of the replays' page (the clock next to the song list's Play), left of its bin, shown for the player's
---own replays: the function gets the chosen one's header, then its `path` on the device and its `sha`, the sha256
---phigros.tools has it under when it was downloaded from there.
---```lua
---phigrospp.replay.action("send", function(header)
---  toast(("%s %s: %07d"):format(header.id, header.difficulty, header.score))
---end)
---```
---@param icon Icon
---@param fn fun(header: table, entry: { path: string, sha?: string })
function phigrospp.replay.action(icon, fn) end

---The frames of the song being played after the first `from`, as a replay of their own with their pauses, and how many
---there are now (nil, from when none is new): a play streams with it, Rooms sends one twice a second.
---```lua
---local sent = 0
---every(0.5, function()
---  local chunk, count = phigrospp.replay.chunk(sent)
---  if chunk then send(chunk) sent = count end
---end)
---```
---@param from integer
---@return string? chunk
---@return integer count
function phigrospp.replay.chunk(from) end

---Plays another player's stream in game as it comes, nil stops.
---```lua
---phigrospp.replay.follow("ggmolly#4141")
---on("leave", function() phigrospp.replay.follow(nil) end)
---```
---@param tag? string # "name#0042"
---@param id? string # the player's on phigros.tools, so that the Discord status names them
function phigrospp.replay.follow(tag, id) end

---Gives what `follow` plays each `chunk()`: the first starts its chart, `feed()` with nothing says the stream is over.
---```lua
---phigrospp.replay.follow("ggmolly#4141")
---socket = phigrospp.socket(url, {
---  message = function(text) phigrospp.replay.feed(phigrospp.unbase64(text)) end,
---  close = function() phigrospp.replay.feed() end, -- the stream is over
---})
---```
---@param data? string
function phigrospp.replay.feed(data) end

---One more button in the replay player's row, with one of `ui.icon`'s icons, running the function when tapped.
---```lua
---phigrospp.replay.button("skip-back", function()
---  phigrospp.jump(math.max(0, phigrospp.replay.state().frames[phigrospp.replay.state().cursor].t - 5))
---end)
---```
---@param icon Icon
---@param fn fun()
function phigrospp.replay.button(icon, fn) end

---The goods, bads and misses of the replay being watched, or else of the play going on or just ended, in order, `t` in
---seconds into the chart.
---```lua
---for _, mark in ipairs(phigrospp.replay.marks()) do
---  print(mark.t, mark.judgement) --> 42.5	miss
---end
---```
---@return { t: number, judgement: Judgement }[]
function phigrospp.replay.marks() end

---The replay being watched, nil when none is: `frames` (each one's `t` is its song time), `cursor` the frame it's at
---(0 before the first), `path` its file (nil for a stream), `stream` the player followed (`replay.follow`), `paused`
---and `speed`.
---```lua
---local state = phigrospp.replay.state()
---if state then print(state.frames[state.cursor].t) end --> 61.25
---```
---@return { frames: { t: number }[], cursor: integer, path: string?, stream: string?, paused: boolean, speed: number }?
function phigrospp.replay.state() end

---Stops watching: the song starts again for the player to play.
---```lua
---phigrospp.replay.button("play", phigrospp.replay.takeover) -- play on from where the replay is
---```
function phigrospp.replay.takeover() end

-- # Playing

---A screen to pick a song on: the song list, or chapter 8's own.
---@class SongScreen
---@field play Unity # its Play button
---@field locked fun(): boolean # whether the song picked is locked, which Play can't start

---A song's chart as it starts.
---@class Chart
---@field id string
---@field name string
---@field difficulty Difficulty
---@field level string # "15", as `phigrospp.levels` writes it
---@field composer string
---@field charter string
---@field illustrator string
---@field mirror boolean
---@field notes integer

---A judged note.
---@class Hit
---@field judgement Judgement
---@field offset number? # in ms, nil for a miss
---@field combo integer
---@field note "tap"|"drag"|"hold"|"flick"
---@field t number # the note's time in the chart, in seconds
---@field score integer # the play's score with this hit
---@field x number? # screen pixels, nil while a replay is sought
---@field y number?
---@field id integer # the note, the same in every play of the chart: its `ChartNote.noteCode`

---The play so far.
---@class Stats
---@field score integer
---@field accuracy number # over the notes judged so far
---@field combo integer
---@field maxcombo integer
---@field fc boolean
---@field ap boolean
---@field perfect integer
---@field good integer
---@field bad integer
---@field miss integer
---@field early integer
---@field late integer

---@class Touch
---@field id integer
---@field phase integer
---@field x number # screen pixels
---@field y number

---The chart being played, or nil.
---```lua
---local chart = playing()
---if chart then print(chart.name, chart.difficulty, chart.level) end --> Glaciaxion	IN	12
---```
---@return Chart?
function playing() end

---The play so far, nil outside of a song.
---```lua
---on("hit", function()
---  local s = stats()
---  print(s.combo, s.score, ("%.2f"):format(s.accuracy)) --> 412	874120	99.31
---end)
---```
---@return Stats?
function stats() end

---This frame's fingers, replayed ones while watching (none while paused).
---```lua
---on("update", function()
---  for _, touch in ipairs(touches()) do print(touch.id, touch.x, touch.y) end --> 0	1520	860
---end)
---```
---@return Touch[]
function touches() end

---True while a replay plays, from its `on("song")` (its Preparing screen) on.
---```lua
---on("hit", function(hit)
---  if replaying() then return end -- only the player's own plays
---  count(hit)
---end)
---```
---@return boolean
function replaying() end

---Puts the song being played `t` seconds into its chart, with its music: going forward the game misses the notes
---jumped over, going back the notes from there on come back unjudged, the score stays as it is. The one way to steer a
---song, a replay makes the same jumps. Given `to`, leaves only the notes from `t` to `to` on the field, whichever way
---it goes and with none missed: a section to practice. Given `from`, the music starts there: a lead-in before the
---notes.
---```lua
---phigrospp.jump(42.5)
---phigrospp.jump(42.5, 60)
---phigrospp.jump(40.5, 60, 42.5)
---```
---@param t number
---@param to? number
---@param from? number
function phigrospp.jump(t, to, from) end

---Puts the song being played back at its start in place, every note unjudged and nothing scored, the music waiting
---like a fresh start. In Challenge Mode the run starts again from its first song instead, and once chapter 9's story
---froze the score or hid the combo the level loads again (`leave` then `song`, no `restart`). Returns whether it could:
---not while `phigrospp.pausing()` is false, once the song reached its end (its result screen is coming) nor in the
---chapter 9 secret challenge, which the game never retries.
---```lua
---button("Restart", phigrospp.restart)
---on("restart", function() print("again") end)
---```
---@return boolean
function phigrospp.restart() end

---Given false, the song being played can't be paused from its button nor started again until it's left, for a play
---others wait on. Returns whether it can.
---```lua
---on("song", function() phigrospp.pausing(false) end)
---print(phigrospp.pausing()) --> false
---```
---@param allowed? boolean
---@return boolean
function phigrospp.pausing(allowed) end

---How fast the song being played runs until it's left: its music, whose pitch follows, and its notes. Returns it.
---```lua
---phigrospp.speed(0.75)
---print(phigrospp.speed()) --> 0.75
---```
---@param x? number
---@return number
function phigrospp.speed(x) end

---Gives the song being played another chart: the official json text (formatVersion 3, what `phigrospp.phc` returns),
---or with `index` only that line's json, at that index (from 0). The notes from the song's time on come back unjudged.
---The play no longer counts (`phigrospp.counts(false)`). Lines are made or removed to match, any number of them.
---Given a `folder`, a whole chart takes `extras` (what `phigrospp.phc` returns second, nil for none) in place of the
---extras it had, their files read from that folder.
---```lua
---phigrospp.rechart(phigrospp.phc(phigrospp.read(phigrospp.dir() .. "IN.phc")))
---phigrospp.rechart('{"bpm":120,"notesAbove":[],...}', 2)
---local json, extras = phigrospp.phc(phigrospp.read(phigrospp.dir() .. "IN.phc"))
---phigrospp.rechart(json, nil, extras, phigrospp.dir())
---```
---@param json string
---@param index? integer
---@param extras? string
---@param folder? string
function phigrospp.rechart(json, index, extras, folder) end

---Changes the offset of the chart being played, the seconds of music before its time 0, heard at once: the music goes
---on and the notes move against it.
---```lua
---phigrospp.offset(0.415)
---```
---@param seconds number
function phigrospp.offset(seconds) end

---Holds the song being played at `t` seconds for an editor: paused without the pause menu, touches not judged, the
---notes from `t` on shown with the holds running then, and no end. Given a rate, time runs from `t` at that speed and
---every note is hit Perfect as it comes, with the music unless `silent`, until the music's end where it stands again.
---`preview(false)` plays it for real from there, after the game's usual wait, the score fresh. The play no longer
---counts. `preview()` is `phigrospp.time()`.
---```lua
---phigrospp.preview(30)          -- stands at 0:30
---phigrospp.preview(30, 0.5)     -- runs from 0:30 at half speed
---phigrospp.preview(30, 1, true) -- runs without the music
---local t, length, running = phigrospp.preview()
---phigrospp.preview(false)       -- a test play from there
---```
---@param t? number|false
---@param rate? number
---@param silent? boolean
---@return number?, number?, boolean?
function phigrospp.preview(t, rate, silent) end

---The time of the song being played and its length, in seconds, and whether time runs (not paused, or a running
---preview). Nothing outside of a song.
---```lua
---every(1, function()
---  local t, length = phigrospp.time()
---  if t then print(("%d%%"):format(t / length * 100)) end
---end)
---```
---@return number?, number?, boolean?
function phigrospp.time() end

---Draws the song being played in a part of the screen, `{ x, y, width, height }` from 0 to 1 from its bottom left, score,
---pause button and the chart's shader effects included, the rest of the screen left to the mod. Without one it takes the
---whole screen again, as it does once the song is left or the mods reload.
---```lua
---phigrospp.viewport({ 0, 0.29, 0.62, 0.62 }) -- the top left, as the chart editor shows it
---phigrospp.viewport()
---```
---@param rect? number[]
function phigrospp.viewport(rect) end

---Draws the lines, notes and hits of the song being played `z` times smaller around the screen's middle, the score,
---pause button, background and touches as they are. Without one, or with 1, they're drawn as the game does again, as
---they are in the next song. A replay of a wider screen than the device's is watched zoomed out until it fits.
---```lua
---phigrospp.zoom(1.5)
---phigrospp.zoom()
---```
---@param z? number
function phigrospp.zoom(z) end

---Where a point of the screen, as touches give it, shows on the stage once `phigrospp.zoom` drew it smaller: itself
---otherwise.
---```lua
---local x, y = phigrospp.drawn(touch.x, touch.y)
---```
---@param x number
---@param y number
---@return number x
---@return number y
function phigrospp.drawn(x, y) end

---Leaves the song being played for its song list, or for a scene of the game.
---```lua
---phigrospp.leave()
---phigrospp.leave("ChapterSelector")
---```
---@param scene? string
function phigrospp.leave(scene) end

---Whether a point of the screen (pixels) is on the pause button.
---```lua
---for _, touch in ipairs(touches()) do
---  if phigrospp.pauseButton(touch.x, touch.y) then print("on pause") end
---end
---```
---@param x number
---@param y number
---@return boolean
function phigrospp.pauseButton(x, y) end

---Whether the song being played counts, false for a replay. A play with modifiers counts: it's recorded, and saves
---nothing unless it ranks without any (`phigrospp.modifiers.ranked`). Given false, it doesn't: not recorded, its
---result shows without saving.
---```lua
---on("song", function() phigrospp.counts(false) end) -- a practice play saves nothing
---print(phigrospp.counts()) --> false
---```
---@param value? false
---@return boolean
function phigrospp.counts(value) end

---@class Modifier
---@field id string # "HR"
---@field bit integer
---@field name string
---@field percent number
---@field colour Colour
---@field icon string # its picture, an svg's paths: `<path d="M9 7 4 12l5 5..."/>`
---@field excludes integer # the bit of the one it can't go with, 0 for none: HR's is EZ's

phigrospp.modifiers = {}

---The modifiers of the song being played as their bits, 0 for none ([[Modifiers]]), and the seed Random shuffled its
---chart from.
---```lua
---local mods, seed = phigrospp.modifiers.play()
---print(mods, seed) --> 16	83612
---```
---@return integer mods
---@return integer seed
function phigrospp.modifiers.play() end

---The ones the player picked for the next song, sets them when given.
---```lua
---print(phigrospp.modifiers.pick()) --> 0
---phigrospp.modifiers.pick(16 | 8) -- HR and HD for the next song
---```
---@param mask? integer
---@return integer
function phigrospp.modifiers.pick(mask) end

---Every modifier.
---@type Modifier[]
phigrospp.modifiers.list = {}

---The score a play counts for with its modifiers.
---```lua
---print(phigrospp.modifiers.total(1000000, 16)) --> 1060000
---```
---@param score integer
---@param mods integer
---@return integer
function phigrospp.modifiers.total(score, mods) end

---The modifiers a play ranks with: Sudden Death and Perfect change neither the chart nor the score, so a play with
---only them saves and ranks as one without.
---```lua
---print(phigrospp.modifiers.ranked(16 | 32)) --> 16
---print(phigrospp.modifiers.ranked(16384)) --> 0
---```
---@param mods integer
---@return integer
function phigrospp.modifiers.ranked(mods) end

---Whether a chart plays with modifiers: one with effects of its own doesn't.
---```lua
---print(phigrospp.modifiers.fits("Glaciaxion.SunsetRay.0", "IN")) --> true
---```
---@param id string
---@param difficulty Difficulty
---@return boolean
function phigrospp.modifiers.fits(id, difficulty) end

---Their plates in a row under parent, each `size` wide and high, placed like `ui.place`: returns the row's
---RectTransform, as wide as the plates.
---```lua
---local row = phigrospp.modifiers.strip(parent, 16 | 8, { 20, 30 }, 48)
---print(row.sizeDelta.x) --> 103.2
---```
---@param parent Unity
---@param mask integer
---@param pos Vector
---@param size number
---@param pivot? Vector
---@return RectTransform row
function phigrospp.modifiers.strip(parent, mask, pos, size, pivot) end

---Their short names.
---```lua
---print(phigrospp.modifiers.names(16 | 8)) --> HR HD
---```
---@param mask integer
---@return string
function phigrospp.modifiers.names(mask) end

---What they make of a score, as it's shown.
---```lua
---print(phigrospp.modifiers.multiplier(16 | 8)) --> ×1.12
---```
---@param mask integer
---@return string
function phigrospp.modifiers.multiplier(mask) end

---Random's shuffle of a seed: `lanes[i + 1]` is the lane the notes of lane `i` go to, 5 lanes counted from 0.
---```lua
---print(table.concat(phigrospp.modifiers.lanes(83612), " ")) --> 4 0 1 2 3
---```
---@param seed integer
---@return integer[]
function phigrospp.modifiers.lanes(seed) end

---What gives the next 32 random bits of a seed each call (mulberry32), the same ones for the same seed.
---```lua
---local next = phigrospp.modifiers.random(42)
---print(next() % 6 + 1) -- a die
---```
---@param seed integer
---@return fun(): integer
function phigrospp.modifiers.random(seed) end

-- # Songs and the player

---@class Song
---@field id string
---@field name string
---@field composer string
---@field illustrator string
---@field charts table<Difficulty, { constant: number, charter: string, cover: boolean }> # cover: the level has its own illustration
---@field cover Difficulty? # the level whose illustration stands for the song, when each level has its own

---@class Record
---@field id string
---@field difficulty Difficulty
---@field score integer
---@field accuracy number
---@field fc boolean

---Every song of the game.
---```lua
---print(#songs()) --> 329
---for _, s in ipairs(songs()) do
---  if s.charts.AT then print(s.name, s.charts.AT.constant) end
---end
---```
---@return Song[]
function songs() end

---A song of the game or of a custom chapter ([[Custom charts]]), nil for none. A custom song's levels have their
---difficulty as `constant`.
---```lua
---local s = song("Glaciaxion.SunsetRay.0")
---print(s.name, s.composer, s.charts.IN.constant) --> Glaciaxion	SunsetRay	12.6
---```
---@param id string # "Glaciaxion.SunsetRay.0"
---@return Song?
function song(id) end

---Writes the level of every chart your way wherever the game and Phigros++ show it as a whole number: the song lists,
---the start of a song, its name while it plays, the result screens, challenge mode. An SP level stays "?", and a longer
---text is shrunk to its label's room. nil gives the game's own back.
---```lua
---phigrospp.levels(function(constant) return ("%.1f"):format(constant) end) -- 15.9 instead of 15
---```
---@param fn? fun(constant: number): string
function phigrospp.levels(fn) end

---A chart's level as the game shows it, for a screen of your own: the whole part of its constant or what
---`phigrospp.levels` makes of it, "?" for an SP one.
---```lua
---print(phigrospp.level(song("Glaciaxion.SunsetRay.0").charts.IN.constant, "IN")) --> 12
---```
---@param constant number
---@param difficulty? Difficulty
---@return string
function phigrospp.level(constant, difficulty) end

---Whether the player can play a chart of the game or of a custom chapter: they have it unlocked. nil when the game
---doesn't list that level for the song.
---```lua
---print(phigrospp.unlocked("Glaciaxion.SunsetRay.0", "IN")) --> true
---```
---@param id string
---@param difficulty Difficulty
---@return boolean?
function phigrospp.unlocked(id, difficulty) end

---Starts a chart of the game or of a custom song from any screen as its song list does, with these modifiers (none when
---left out) instead of the player's picks. Random without a seed shuffles with a new one, as the song list's Play does.
---`phigrospp.play(id, difficulty, phigrospp.modifiers.pick())` plays with the player's picks.
---```lua
---button("Play a random IN", function()
---  local list = songs()
---  local s = list[math.random(#list)]
---  if phigrospp.unlocked(s.id, "IN") then phigrospp.play(s.id, "IN") end
---end)
---```
---@param id string
---@param difficulty Difficulty
---@param mods? integer
---@param seed? integer
function phigrospp.play(id, difficulty, mods, seed) end

---The chart picked on a song screen, nothing elsewhere, while the song list is empty or while chapter 8's shows no
---song.
---```lua
---local id, difficulty = phigrospp.selected()
---if id then print(id, difficulty) end --> Glaciaxion.SunsetRay.0	IN
---```
---@return string?, Difficulty?
function phigrospp.selected() end

---The player's RKS, 0 until the game computes it.
---```lua
---print(rks()) --> 11.32875919342
---```
---@return number
function rks() end

---"english"...
---```lua
---print(language()) --> english
---```
---@return string
function language() end

---The player's "name#0042" on phigros.tools, nil without a profile.
---```lua
---print(phigrospp.tag()) --> ggmolly#4141
---```
---@return string?
function phigrospp.tag() end

---The page of the player's profile on phigros.tools, nil without a profile or while it's unlisted.
---```lua
---print(phigrospp.profileLink()) --> https://phigros.tools/players/8f3a...
---```
---@return string?
function phigrospp.profileLink() end

---Every chart the player has a record on, read from the save.
---```lua
---local r = records()[1]
---print(r.id, r.difficulty, r.score, r.accuracy, r.fc) --> Glaciaxion.SunsetRay.0	EZ	1000000	100.0	true
---```
---@return Record[]
function records() end

---The avatar and background the player picked, "" for the game's.
---```lua
---local look = appearance()
---print(look.avatar, look.background) -->  	ClassMemories.AntistarfeatCtymax.0
---```
---@return { avatar: string, background: string }
function appearance() end

---The game's letter for a score: "φ", "V", "S"... "F".
---```lua
---print(grade(996761, true))   --> V
---print(grade(935000, false))  --> S
---print(grade(1000000, true))  --> φ
---```
---@param score integer
---@param fc boolean
---@return string
function grade(score, fc) end

-- # Cosmetics

--[=[md
Cosmetics take files next to the mod's file. They change how the chart looks, never what it tells the player
([[Skins and hit sounds]]).
]=]

---A chapter of new songs ([[Custom charts]]): `{ code =, title =, cover =, songs = {...} }`, or one described by a
---manifest at a url, signed by the key: `{ url =, key = }`. Paths are in the mod's folder. A song's `id` stays the same
---when its title changes, and isn't one of the game's. A `private` chapter's plays are never told to anyone (friends,
---phigros.tools).
---A chapter with `boards = true` ranks its plays on phigros.tools, which gets each chart's `.phc` (never its song or
---cover) to judge them: its board shows in the game at once, and on the site once an admin showed it.
---`songs` may be empty: the card still shows, and tapping it runs `empty` (in a coroutine) instead of opening a
---song list.
---
---A chapter also takes `subtitle` (under its title), `banner` (its card's text, the title when left out), `blur` (the
---blurred cover, the cover's when left out), `after` (the code of the chapter it's shown after) and, from a url,
---`files` (each path's SHA-512 in hex, which a signed chapter needs for every file). A song also takes `preview` (the
---seconds its preview plays, `{ 0, 15 }` when left out), `price` (in MB of data, bought like the game's songs, 0 is
---free) and `music`, `cover` and `blur`: paths in place of its folder's `music.webm`, `cover.jpg` and `blur.jpg`. A
---level from a url lists the images its chart's lines show in `images`, named as the chart names them.
---```lua
---chapter{
---  code = "MyPack", title = "My pack", cover = "cover.jpg",
---  songs = {
---    { folder = "song", title = "Song", artist = "Composer", illustrator = "Cover artist",
---      levels = { IN = { difficulty = 13.8, charter = "Me" } } },
---  },
---}
---chapter{ code = "Drafts", title = "Drafts", cover = "cover.jpg", private = true, songs = {
---  { id = "draft-1", folder = "draft", title = "Draft", artist = "Me", illustrator = "Me",
---    levels = { EZ = { difficulty = 1, charter = "Me" } } } } }
---chapter{ url = "https://example.com/mypack/index.json", key = "<hex ed25519 public key>" }
---chapter{ code = "Inbox", title = "Inbox", cover = "cover.jpg", songs = {}, empty = function()
---  toast("Nothing downloaded yet")
---end }
---```
---@param def table
function chapter(def) end

phigrospp.charts = {}

---Where a level's chart is from when its chapter says so with `source` ([[Fan charts]]): the site, the chart's id
---there and the sha-512 (hex) of its file as published. Its plays rank on its leaderboard of phigros.tools. A chart of
---a chapter with `boards = true` is its own source: site `file`, its id and hash both the sha-512 of its file.
---```lua
---local source = phigrospp.charts.source("phira-41412", "IN")
---print(source.site, source.id) --> phira	41412
---```
---@param id string
---@param level Difficulty
---@return { site: string, id: string, hash: string }?
function phigrospp.charts.source(id, level) end

---Phigros++'s own mods only.
---Sends the chart of a chapter with `boards = true` to phigros.tools, which judges its replays on it. Phigros++ does it
---when phigros.tools asks for it before the chart's first replay.
---```lua
---phigrospp.charts.publish("MyPack_Song_Composer", "IN", function(status) print(status) end) --> 200
---```
---@param id string
---@param level Difficulty
---@param done fun(status: integer, body: string)
function phigrospp.charts.publish(id, level, done) end

---Whether the player can play a chart another player named: one they have unlocked, or with `hash` the very file of
---a fan chart ([[Fan charts]]).
---```lua
---print(phigrospp.charts.has("Glaciaxion.SunsetRay.0", "IN")) --> true
---print(phigrospp.charts.has("phira-41412", "IN", room.chart.file)) --> false
---```
---@param id string
---@param level Difficulty
---@param hash? string # the sha-512 (hex) of a fan chart's file
---@return boolean
function phigrospp.charts.has(id, level, hash) end

---`phigrospp.charts.has`, after the mods that can get a missing file or update an outdated one tried to: Fan charts
---asks the player, then downloads the chart from its site. From a coroutine. Phigros++'s own mods only.
---```lua
---if phigrospp.charts.get(m.song, m.level, m.file) then phigrospp.play(m.song, m.level) end
---```
---@param id string
---@param level Difficulty
---@param hash? string
---@return boolean
function phigrospp.charts.get(id, level, hash) end

---Gives `phigrospp.charts.get` a way to get a file the device lacks, or to update one an older Phigros++ made. `fn`
---runs in its coroutine for each file named, does nothing when the device has it as it should, asks the player first
---otherwise, and tells them when it couldn't.
---```lua
---phigrospp.charts.getter(function(id, level, hash)
---  if not id:find("^mysite%-") or phigrospp.charts.has(id, level, hash) then return end
---  if phigrospp.ui.confirm({ title = "Download this chart?" }) then download(id) end
---end)
---```
---@param fn fun(id: string, level: Difficulty, hash: string)
function phigrospp.charts.getter(fn) end

---Whether a song is of a `private` chapter.
---```lua
---print(phigrospp.charts.private("draft-1")) --> true
---```
---@param id string
---@return boolean
function phigrospp.charts.private(id) end

---Phigros++'s own mods only.
---Takes away a chapter `chapter{}` added and its songs, gone from the chapter screen once it starts again: not while its
---song list is open.
---```lua
---phigrospp.charts.remove("Drafts")
---```
---@param code string
function phigrospp.charts.remove(code) end

---The keys of a .pez's manifest (its `info.yml`, or the older `info.txt`), as Phira reads them. An error says why
---there's none.
---```lua
---local info = phigrospp.charts.manifest(pez)
---print(info.chart, info.music) --> 41412.json	41412.ogg
---```
---@param pez string
---@return table<string, string>
function phigrospp.charts.manifest(pez) end

---Reads a custom song's music file again, after it changed: the song playing takes it once it's decoded.
---```lua
---phigrospp.charts.music("draft-1")
---```
---@param id string
function phigrospp.charts.music(id) end

---An Ogg Vorbis sound, or any other the device plays, for tap (also holds), drag or flick.
---```lua
---hitsound("tap", "tap.ogg")
---hitsound("flick", "flick.wav")
---```
---@param kind "tap"|"drag"|"flick"
---@param file string
function hitsound(kind, file) end

---How the game looks. A replay names each mod that calls `skin` or `hitsound` (`owner/name@version` once installed)
---and what it changes, and its page on phigros.tools shows them.
skin = {}

---A note's picture, scaled to fit inside the game's note (a hold's body is as wide and stretched over the hold), or
---the Sprite itself, made from the game's. `tap_multi`... is for notes hit together.
---```lua
---skin.note("tap", "tap.png")
---skin.note("tap_multi", "tap-gold.png")
---skin.note("drag", function(game) return image("drag.png") end)
---```
---@param kind "tap"|"drag"|"flick"|"hold_head"|"hold"|"hold_tail"|"tap_multi"|"drag_multi"|"flick_multi"|"hold_head_multi"|"hold_multi"|"hold_tail_multi"
---@param source string|fun(game: Unity): Unity
function skin.note(kind, source) end

---A texture of `rows` rows from the `height` rows over row `y` of another, for a hold's body as high as the game's.
---```lua
---local body = skin.stretch(phigrospp.texture(phigrospp.read(phigrospp.dir() .. "hold.png")), 40, 8, 512)
---```
---@param texture Unity
---@param y integer
---@param height integer
---@param rows integer
---@return Texture2D
function skin.stretch(texture, y, height, rows) end

---The hit effect: frames from the top left, each `scale` times as wide as the game's, tinted, with or without the
---game's sparks.
---```lua
---skin.effect("hit.png", { columns = 8, rows = 4, seconds = 0.5, scale = 1, perfect = "#ffec9f", good = "#b4e1ff", sparks = false })
---```
---@param file string
---@param options { columns: integer, rows: integer, seconds: number, scale?: number, perfect?: string, good?: string, sparks?: boolean }
function skin.effect(file, options) end

---Judge line colors, the chart keeps its alpha.
---```lua
---skin.line({ ap = "#ffd27f", fc = "#7fd4ff", normal = "#ffffff" })
---```
---@param colours { ap?: string, fc?: string, normal?: string }
function skin.line(colours) end

-- # Helpers

il2cpp = {}

---Sorted class names matching a Lua pattern.
---```lua
---print(table.concat(il2cpp.find("^Score"), ", ")) --> ScoreControl
---```
---@param pattern string
---@return string[]
function il2cpp.find(pattern) end

---Every field and method of a class and its parents, for `print`.
---```lua
---print(il2cpp.describe(CS.ScoreControl))
-----> ScoreControl
----->   UnityEngine.GameObject perfectJudge @0x20
----->   UnityEngine.GameObject goodJudge @0x28
----->   ...
---```
---@param class Unity
---@return string
function il2cpp.describe(class) end

---A class whose name isn't a Lua identifier (`List`1`).
---```lua
---local List = il2cpp.class("System.Collections.Generic.List`1")
---```
---@param name string
---@return Class
function il2cpp.class(name) end

---An object's class.
---```lua
---print(il2cpp.classof(CS.UnityEngine.GameObject("x"))) --> class UnityEngine.GameObject
---local copy = il2cpp.classof(list)() -- a new object of the same class
---```
---@param obj Unity
---@return Class
function il2cpp.classof(obj) end

---Whether an object is of a class or one deriving from it.
---```lua
---if il2cpp.is(loader, CS.AddressableImageLoader) then loader.Code = id end
---```
---@param obj Unity
---@param class Unity
---@return boolean
function il2cpp.is(obj, class) end

---False for nil and for destroyed Unity objects.
---```lua
---on("update", function()
---  if not il2cpp.alive(label) then return end -- its scene is gone
---  label.text = tostring(stats().combo)
---end)
---```
---@param obj Unity?
---@return boolean
function il2cpp.alive(obj) end

---A `System.Type`.
---```lua
---local images = go:GetComponentsInChildren(il2cpp.typeof(CS.UnityEngine.UI.Image), true)
---print(images.Length)
---```
---@param class Unity
---@return System.Type
function il2cpp.typeof(class) end

---A `System.String` object.
---```lua
---local s = il2cpp.string("hello") -- for a method taking an object, where a Lua string wouldn't do
---```
---@param s string
---@return System.String
function il2cpp.string(s) end

---A `byte[]` of a Lua string.
---```lua
---local array = il2cpp.bytes("hi!")
---print(array.Length) --> 3
---```
---@param s string
---@return byte[]
function il2cpp.bytes(s) end

---A Lua string of a `byte[]`.
---```lua
---print(il2cpp.unbytes(il2cpp.bytes("hi!"))) --> hi!
---```
---@param array Unity
---@return string
function il2cpp.unbytes(array) end

---Bytes as lowercase hex.
---```lua
---print(phigrospp.hex("hi!")) --> 686921
---```
---@param s string
---@return string
function phigrospp.hex(s) end

---Hex as bytes.
---```lua
---print(phigrospp.unhex("686921")) --> hi!
---```
---@param s string
---@return string
function phigrospp.unhex(s) end

---Bytes as base64.
---```lua
---print(phigrospp.base64("hi!")) --> aGkh
---```
---@param s string
---@return string
function phigrospp.base64(s) end

---Base64 as bytes.
---```lua
---print(phigrospp.unbase64("aGkh")) --> hi!
---```
---@param s string
---@return string
function phigrospp.unbase64(s) end

phigrospp.crypto = {}

---The SHA-512 of bytes, 64 bytes.
---```lua
---print(phigrospp.hex(phigrospp.crypto.sha512("hi")):sub(1, 16)) --> 150a14ed5bea6cc7
---```
---@param s string
---@return string
function phigrospp.crypto.sha512(s) end

---`n` random bytes from the system.
---```lua
---local seed = phigrospp.crypto.random(32)
---```
---@param n integer
---@return string
function phigrospp.crypto.random(n) end

---The Ed25519 public key (32 bytes) of a 32 byte seed.
---```lua
---local public = phigrospp.crypto.keypair(seed)
---```
---@param seed string
---@return string
function phigrospp.crypto.keypair(seed) end

---The Ed25519 signature (64 bytes) of a message by the key of a 32 byte seed.
---```lua
---local sig = phigrospp.crypto.sign(seed, data)
---print(phigrospp.crypto.verify(phigrospp.crypto.keypair(seed), data, sig)) --> true
---```
---@param seed string
---@param msg string
---@return string
function phigrospp.crypto.sign(seed, msg) end

---X25519: the public key of a 32 byte secret, or with another's public key the secret both share.
---```lua
---local mine = phigrospp.crypto.random(32)
---local shared = phigrospp.crypto.x25519(mine, theirs)
---```
---@param secret string
---@param public? string
---@return string
function phigrospp.crypto.x25519(secret, public) end

---Whether an Ed25519 signature is the key's (raw bytes).
---```lua
---local ok = phigrospp.crypto.verify(phigrospp.unhex(KEY), data, phigrospp.read(path .. ".sig"))
---if not ok then return toast("Not signed by its author") end
---```
---@param pub string
---@param msg string
---@param sig string
---@return boolean
function phigrospp.crypto.verify(pub, msg, sig) end

---The chart json of a `.phc` file, and the json of its extras when it has some: what a community chart says past the
---official format (notes never judged, how notes look, lines drawn as an image or a text). A song of `chapter{}` plays
---with its extras without any of this.
---```lua
---local chart = phigrospp.json.decode(phigrospp.phc(phigrospp.read(phigrospp.dir() .. "IN.phc")))
---print(#chart.judgeLineList)
---```
---@param data string
---@return string json
---@return string? extras
function phigrospp.phc(data) end

---The `.phc` file of a chart json (formatVersion 3, as the game reads it), an error when the text isn't one. `extras`
---is kept with it as it is.
---```lua
---phigrospp.write(phigrospp.dir() .. "IN.phc", phigrospp.tophc(json))
---```
---@param json string
---@param extras? string
---@return string
function phigrospp.tophc(json, extras) end

---The files of a zip, an error for the player when a path leaves the folder or it unpacks to too much. With `only`,
---the files it returns true for: the others are neither read nor counted.
---```lua
---local files = phigrospp.unzip(data)
---for path, bytes in pairs(files) do print(path, #bytes) end --> skin/tap.png	20431
---local info = phigrospp.unzip(data, function(path) return path == "info.yml" end)["info.yml"]
---```
---@param data string
---@param only? fun(path: string): boolean
---@return table<string, string>
function phigrospp.unzip(data, only) end

---A jpg of an image (the bytes of a png or a jpg) `width` by `height` pixels: scaled to cover them and cut around its
---middle, never stretched. `blur` softens it, for a song's `blur.jpg`.
---```lua
---phigrospp.write(folder .. "/cover.jpg", phigrospp.jpg(picture, 2048, 1080))
---phigrospp.write(folder .. "/blur.jpg", phigrospp.jpg(picture, 512, 270, true))
---```
---@param bytes string
---@param width integer
---@param height integer
---@param blur? boolean
---@return string
function phigrospp.jpg(bytes, width, height, blur) end

---A jpg of an image the system reads and the game doesn't (a webp), for `phigrospp.texture` or `phigrospp.jpg`.
---Nothing when the system can't read it either.
---```lua
---local texture = phigrospp.texture(phigrospp.webp(body) or body)
---```
---@param bytes string
---@param width? integer # Android scales a wider image down to it, iOS leaves it as it is
---@return string?
function phigrospp.webp(bytes, width) end

---Decodes audio on a thread: `job:poll()` gives nothing until a `float[]`, channels and rate, `job:cancel()` stops it
---when its audio isn't wanted any more.
---```lua
---local job = phigrospp.decode(phigrospp.dir() .. "tap.ogg")
---local stop
---stop = every(0.1, function()
---  local samples, channels, rate = job:poll()
---  if not samples then return end
---  print(samples.Length, channels, rate) --> 22050	2	44100
---  stop()
---end)
---```
---@param path string
---@return { poll: fun(self): (Unity?, integer, integer), cancel: fun(self) }
function phigrospp.decode(path) end

---The Phigros++ running.
---@type string
phigrospp.version = ""

---The Phigros++ the app came with.
---@type string
phigrospp.app = ""

---The game version the app was built for.
---@type string
phigrospp.game = ""
