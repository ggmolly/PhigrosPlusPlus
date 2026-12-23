-- the chart's shader effects and videos, listed from the editing screen's menu: a preset or a GLSL file of the project
-- over a span of beats, its uniforms each a value or going from one to another, and videos from a beat

local kit = phigrospp.ui
local editor, P, Sh = phigrospp.editor, require("projects"), require("sheets")
local TPB = editor.TPB
local SHADER = 64 << 10 -- the largest shader file the game reads
local SCALES = { { "Cropped to the screen", 0 }, { "Inside the screen", 1 }, { "Stretched to it", 2 } }
-- what a new shader file starts as: Phira's uniforms and a default for the one it adds
local TEMPLATE = [[#version 100
precision mediump float;
varying lowp vec2 uv;
uniform sampler2D screenTexture;
uniform float time;
uniform float power; // %0.5%

void main() {
  gl_FragColor = texture2D(screenTexture, uv) * (1.0 - power);
}
]]

local Fx = {}
local NEW = {} -- a shader file or video to add rather than one the project has

local function var(doc, of, name)
  for _, v in ipairs(doc.vars) do
    if v.of == of and v.name == name then return v end
  end
end

local function list(x) return type(x) == "table" and x or { x } end

local function text(values)
  local shown = {}
  for i, x in ipairs(values) do shown[i] = ("%g"):format(x) end
  return table.concat(shown, ", ")
end

local function shownVar(doc, of, name, default)
  local v = var(doc, of, name)
  if not v then return text(default) end
  local from, to = text(list(v.from)), text(list(v.to))
  return from == to and from or from .. " to " .. to
end

-- numbers typed with commas between them, as many as `count`: nil when backed out, false for none typed
local function numbers(label, start, count)
  local typed = kit.ask(label, text(start))
  if typed == nil then return nil end
  if typed:find("^%s*$") then return false end
  local out = {}
  for x in typed:gmatch("[^,%s]+") do out[#out + 1] = tonumber(x) end
  if #out ~= count then return nil, toast(("%d number%s, with commas between them"):format(count, count == 1 and "" or "s")) end
  return out
end

-- a value of an effect or a video going from one value to another over its time, back to its default when none is
-- typed
local function setVar(ed, of, name, default)
  local v = var(ed.doc, of, name)
  local from = numbers(name .. " at the start", v and list(v.from) or default, #default)
  if from == false then return ed.commit("Reset " .. name, function(d) return editor.clearVar(d, of, name) end) end
  if not from then return end
  local to = numbers(name .. " at the end", v and list(v.to) or from, #default)
  if not to then return end
  ed.commit("Set " .. name, function(d) return editor.setVar(d, of, name, from, to, 1) end)
end

-- a shader file of the project typed in the game's text box, saved when it fits
local function glsl(ed, name)
  local path = P.dir(ed.doc.id) .. name
  local source = CS.System.IO.File.Exists(path) and phigrospp.read(path) or TEMPLATE
  local yes, typed = kit.confirm({ title = name, input = "GLSL", value = source, lines = true, yes = "Save" })
  if not yes then return end
  if #typed > SHADER then return nil, toast("A shader file can be 64 KB at most") end
  P.write(ed.doc.id, name, typed)
  ed.commit("Edit " .. name, function(d) return editor.putFile(d, name, P.hash(typed), #typed, "text/plain") end)
  return name
end

local function effect(ed, e)
  local file = true
  for _, name in ipairs(editor.SHADERS) do file = file and name ~= e.shader end
  local source = e.shader
  if file then
    local path = P.dir(ed.doc.id) .. e.shader
    source = CS.System.IO.File.Exists(path) and phigrospp.read(path) or ""
  end
  local fields = {
    { key = "start", label = "Start beat", value = e.start / TPB, kind = "number" },
    { key = "end", label = "End beat", value = e["end"] / TPB, kind = "number" },
    { key = "global", label = "Over the UI too", value = Sh.value(e, "global"), kind = "bool" },
  }
  for _, u in ipairs(editor.uniforms(source)) do
    fields[#fields + 1] = { label = u.name, tap = function() setVar(ed, e.id, u.name, u.default) end,
      note = function() return shownVar(ed.doc, e.id, u.name, u.default) end }
  end
  if file then fields[#fields + 1] = { label = "Edit the shader", tap = function() glsl(ed, e.shader) end } end
  fields[#fields + 1] = { label = "Delete", colour = kit.colours.red, tap = function()
    kit.close()
    ed.commit("Delete an effect", function(d) return editor.remove(d, { e.id }) end)
  end }
  local changed = Sh.form(e.shader, fields)
  for _, k in ipairs({ "start", "end" }) do
    if changed[k] then changed[k] = editor.round(changed[k] * TPB) end
  end
  Sh.apply(ed, "Edit an effect", { e.id }, changed)
end

local function video(ed, v)
  local fields = {
    { key = "beat", label = "Start beat", value = v.beat / TPB, kind = "number" },
    { key = "scale", label = "Size", value = Sh.value(v, "scale"), kind = "choice", options = SCALES },
  }
  for _, name in ipairs({ "alpha", "dim" }) do
    local default = { name == "alpha" and 1 or 0 }
    fields[#fields + 1] = { label = name == "alpha" and "Opacity" or "Dim",
      note = function() return shownVar(ed.doc, v.id, name, default) end,
      tap = function() setVar(ed, v.id, name, default) end }
  end
  fields[#fields + 1] = { label = "Delete", colour = kit.colours.red, tap = function()
    kit.close()
    ed.commit("Delete a video", function(d) return editor.remove(d, { v.id }) end)
  end }
  local changed = Sh.form(v.file, fields)
  if changed.beat then changed.beat = editor.round(changed.beat * TPB) end
  Sh.apply(ed, "Edit a video", { v.id }, changed)
end

-- an effect of a preset, a shader file of the project or a new one, over the 4 beats from the playhead
local function addEffect(ed)
  local options = {}
  for _, name in ipairs(editor.SHADERS) do options[#options + 1] = { name, name } end
  for _, f in ipairs(Sh.files(ed.doc, "text/")) do
    if f[2] ~= "" then options[#options + 1] = f end
  end
  options[#options + 1] = { "New shader file", NEW }
  local shader = Sh.pick("New effect", options, 4)
  if shader == NEW then
    local name = kit.ask("Shader file name", "effect.glsl")
    if not name then return end
    if not P.safe(name) then return toast(name .. " is a name the project keeps for itself") end
    shader = glsl(ed, name)
  end
  if not shader then return end
  local start = ed.tick()
  local made
  ed.commit("Add an effect", function(d)
    local ops, id = editor.addEffect(d, start, start + 4 * TPB, shader)
    made = id
    return ops
  end)
  for _, e in ipairs(ed.doc.effects) do
    if e.id == made then return effect(ed, e) end
  end
end

local function addVideo(ed)
  local options = Sh.files(ed.doc, "video/")
  options[1] = { "From this device", NEW }
  local file = Sh.pick("New video", options)
  if file == NEW then file = Sh.addFile(ed, "video/mp4", "video/webm") end
  if not file then return end
  local beat = ed.tick()
  ed.commit("Add a video", function(d) return (editor.addVideo(d, beat, file)) end)
end

function Fx.open(ed)
  local doc, options = ed.doc, {}
  for _, e in ipairs(doc.effects) do
    options[#options + 1] = { e.shader, e, note = ("beats %g to %g"):format(e.start / TPB, e["end"] / TPB) }
  end
  for _, v in ipairs(doc.videos) do options[#options + 1] = { v.file, v, note = ("from beat %g"):format(v.beat / TPB) } end
  options[#options + 1] = { "New effect", "effect" }
  options[#options + 1] = { "New video", "video" }
  local chosen = Sh.pick("Effects and videos", options)
  if chosen == "effect" then
    addEffect(ed)
  elseif chosen == "video" then
    addVideo(ed)
  elseif chosen then
    if chosen.shader then effect(ed, chosen) else video(ed, chosen) end
  end
end

return Fx
