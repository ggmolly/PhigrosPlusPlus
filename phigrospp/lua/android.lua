-- the android side of the platform api (ios.lua has the same functions): sharing and the screen, through raw jni
-- since unity's java helpers are generic methods the bridge can't call. phigrospp.effects comes from effects.zig
if phigrospp.platform ~= "android" then return end

local UE = CS.UnityEngine

local JNI = UE.AndroidJNI
local function jstring(s) return { l = JNI.NewStringUTF(s) } end

-- UnityPlayer, whose field is the activity, and the methods the link is looked for with, found once: ids stay good
-- while their class is loaded
JNI.PushLocalFrame(4)
local Player = JNI.NewGlobalRef(JNI.FindClass("com/unity3d/player/UnityPlayer"))
local CURRENT = JNI.GetStaticFieldID(Player, "currentActivity", "Landroid/app/Activity;")
local GET_INTENT = JNI.GetMethodID(JNI.FindClass("android/app/Activity"), "getIntent", "()Landroid/content/Intent;")
local GET_DATA, SET_DATA
do
  local Intent = JNI.FindClass("android/content/Intent")
  GET_DATA = JNI.GetMethodID(Intent, "getDataString", "()Ljava/lang/String;")
  SET_DATA = JNI.GetMethodID(Intent, "setData", "(Landroid/net/Uri;)Landroid/content/Intent;")
end
JNI.PopLocalFrame(0)
local NONE, NO_DATA = {}, { { l = 0 } }

local function activity() return JNI.GetStaticObjectField(Player, CURRENT) end

local function call(object, name, signature, args, kind)
  return JNI["Call" .. (kind or "Object") .. "Method"](object, JNI.GetMethodID(JNI.GetObjectClass(object), name, signature),
    args or {})
end

-- android's share sheet for a text
function phigrospp.share(text)
  local Intent, returnsIntent = JNI.FindClass("android/content/Intent"), "Landroid/content/Intent;"
  local intent = JNI.NewObject(Intent, JNI.GetMethodID(Intent, "<init>", "(Ljava/lang/String;)V"),
    { jstring("android.intent.action.SEND") })
  call(intent, "setType", "(Ljava/lang/String;)" .. returnsIntent, { jstring("text/plain") })
  call(intent, "putExtra", "(Ljava/lang/String;Ljava/lang/String;)" .. returnsIntent,
    { jstring("android.intent.extra.TEXT"), jstring(text) })
  local chooser = JNI.CallStaticObjectMethod(Intent,
    JNI.GetStaticMethodID(Intent, "createChooser", "(Landroid/content/Intent;Ljava/lang/CharSequence;)" .. returnsIntent),
    { { l = intent }, jstring("Share") })
  call(activity(), "startActivity", "(Landroid/content/Intent;)V", { { l = chooser } }, "Void")
end

-- whether the device has an android hardware feature, "android.hardware.telephony" for a mobile network
function phigrospp.feature(name)
  local packages = call(activity(), "getPackageManager", "()Landroid/content/pm/PackageManager;")
  return call(packages, "hasSystemFeature", "(Ljava/lang/String;)Z", { jstring(name) }, "Boolean")
end

-- the intent opening an installed app, a null object (0) when there's none or android hides it from this one (it shows
-- an app the one that installed it)
local function opener(package)
  local packages = call(activity(), "getPackageManager", "()Landroid/content/pm/PackageManager;")
  return call(packages, "getLaunchIntentForPackage", "(Ljava/lang/String;)Landroid/content/Intent;", { package })
end

-- opens an installed app, false when there's none to see. extras are strings put in its intent
function phigrospp.launch(package, extras)
  local intent = opener(jstring(package))
  if intent == 0 then return false end
  for key, value in pairs(extras or {}) do
    call(intent, "putExtra", "(Ljava/lang/String;Ljava/lang/String;)Landroid/content/Intent;",
      { jstring(key), jstring(value) })
  end
  -- FLAG_ACTIVITY_CLEAR_TOP: an app already open gets the intent (onNewIntent) instead of only coming to the front
  call(intent, "addFlags", "(I)Landroid/content/Intent;", { { i = 0x04000000 } })
  call(activity(), "startActivity", "(Landroid/content/Intent;)V", { { l = intent } }, "Void")
  return true
end

-- the app closes and opens again. going back to the title screen instead (ios.lua) can freeze unity: it waits there for
-- all that's loading, while what the screen left had loaded is still being freed
function phigrospp.reboot()
  phigrospp.emit("unload") -- what waits to be saved
  phigrospp.remove(phigrospp.root .. "/toasts") -- a reload's, they may not be true after a restart
  phigrospp.mods.started()
  local package = call(activity(), "getPackageName", "()Ljava/lang/String;")
  -- android writes the save later, on another thread: commit() waits until all of it is on the disk
  UE.PlayerPrefs.Save()
  local save = call(activity(), "getSharedPreferences", "(Ljava/lang/String;I)Landroid/content/SharedPreferences;",
    { jstring(JNI.GetStringUTFChars(package) .. ".v2.playerprefs"), { i = 0 } })
  call(call(save, "edit", "()Landroid/content/SharedPreferences$Editor;"), "commit", "()Z", nil, "Boolean")
  local intent = opener({ l = package })
  -- FLAG_ACTIVITY_NEW_TASK | FLAG_ACTIVITY_CLEAR_TASK: nothing of this process stays open
  call(intent, "addFlags", "(I)Landroid/content/Intent;", { { i = 0x10008000 } })
  call(activity(), "startActivity", "(Landroid/content/Intent;)V", { { l = intent } }, "Void")
  local Process = JNI.FindClass("android/os/Process")
  local pid = JNI.CallStaticIntMethod(Process, JNI.GetStaticMethodID(Process, "myPid", "()I"), {})
  JNI.CallStaticVoidMethod(Process, JNI.GetStaticMethodID(Process, "killProcess", "(I)V"), { { i = pid } })
end

-- the highest rate picked in android's settings, 0 when there's none. newer androids (pixels) write infinity for the
-- screen's fastest, which setFrameRate throws on
local function peakRate()
  local System = JNI.FindClass("android/provider/Settings$System")
  local getFloat = JNI.GetStaticMethodID(System, "getFloat", "(Landroid/content/ContentResolver;Ljava/lang/String;F)F")
  local resolver = call(activity(), "getContentResolver", "()Landroid/content/ContentResolver;")
  local peak = JNI.CallStaticFloatMethod(System, getFloat, { { l = resolver }, jstring("peak_refresh_rate"), { f = 0 } })
  if peak < math.huge then return peak end
  local rates = call(call(activity(), "getDisplay", "()Landroid/view/Display;"), "getSupportedRefreshRates", "()[F")
  local fastest = 0
  for i = 0, JNI.GetArrayLength(rates) - 1 do fastest = math.max(fastest, JNI.GetFloatArrayElement(rates, i)) end
  return fastest
end

local rate, focused

-- asks android to run the screen at hz while nothing touches it, through unity's surface. without hz it's the peak
-- rate: hyperos keeps the renamed package at 60 Hz otherwise
function phigrospp.frameRate(hz)
  rate = hz
  local SurfaceView, ViewGroup = JNI.FindClass("android/view/SurfaceView"), JNI.FindClass("android/view/ViewGroup")
  local function find(view)
    if JNI.IsInstanceOf(view, SurfaceView) then return view end
    if not JNI.IsInstanceOf(view, ViewGroup) then return nil end
    for i = 0, call(view, "getChildCount", "()I", nil, "Int") - 1 do
      local found = find(call(view, "getChildAt", "(I)Landroid/view/View;", { { i = i } }))
      if found then return found end
    end
  end
  local view = find(call(call(activity(), "getWindow", "()Landroid/view/Window;"), "getDecorView", "()Landroid/view/View;"))
  local surface = call(call(view, "getHolder", "()Landroid/view/SurfaceHolder;"), "getSurface", "()Landroid/view/Surface;")
  call(surface, "setFrameRate", "(FI)V", { { f = hz or peakRate() }, { i = 0 } }, "Void") -- FRAME_RATE_COMPATIBILITY_DEFAULT
end

-- the game gets a new surface each time it comes back, without the rate
on("update", function()
  local back = UE.Application.isFocused
  if back and not focused then phigrospp.frameRate(rate) end
  focused = back
end)

-- a function calling a java getter of an object, with no local reference left behind each time
local function getter(object, name, signature, kind)
  object = JNI.NewGlobalRef(object)
  local method = JNI.GetMethodID(JNI.GetObjectClass(object), name, signature)
  return function() return JNI["Call" .. kind .. "Method"](object, method, {}) end
end

-- the screen's refresh rate right now (Hz), and android's thermal status from 0 (none) to 6 (shutdown)
phigrospp.refreshRate = getter(call(activity(), "getDisplay", "()Landroid/view/Display;"), "getRefreshRate", "()F", "Float")
phigrospp.thermal = getter(call(activity(), "getSystemService", "(Ljava/lang/String;)Ljava/lang/Object;", { jstring("power") }),
  "getCurrentThermalStatus", "()I", "Int")

function phigrospp.targetFrameRate() return UE.Application.targetFrameRate end

-- unity strips SystemInfo.operatingSystem on android
function phigrospp.system()
  local Version = JNI.FindClass("android/os/Build$VERSION")
  local release = JNI.GetStaticObjectField(Version, JNI.GetStaticFieldID(Version, "RELEASE", "Ljava/lang/String;"))
  return "Android " .. JNI.GetStringUTFChars(release)
end

-- android's id of this device for apps signed with our key: a reinstall keeps it, a factory reset changes it
function phigrospp.deviceId()
  local Secure = JNI.FindClass("android/provider/Settings$Secure")
  local resolver = call(activity(), "getContentResolver", "()Landroid/content/ContentResolver;")
  return JNI.GetStringUTFChars(JNI.CallStaticObjectMethod(Secure, JNI.GetStaticMethodID(Secure, "getString",
    "(Landroid/content/ContentResolver;Ljava/lang/String;)Ljava/lang/String;"), { { l = resolver }, jstring("android_id") }))
end

-- what a library hooking the game from inside it names in its memory map
local HOOKS = { "frida", "xposed", "lsposed", "substrate" }

-- a tool reading or changing the game from inside it, nil when none is seen: a process tracing it (a debugger or a
-- memory editor attached) or a hooking library loaded in it, which runs code where a file only being read doesn't
function phigrospp.tool()
  if phigrospp.read("/proc/self/status"):match("TracerPid:%s*(%d+)") ~= "0" then return "tracer" end
  local maps = phigrospp.read("/proc/self/maps"):lower()
  for _, name in ipairs(HOOKS) do
    if maps:find("\n%S+ ..x[^\n]*" .. name) then return name end
  end
end

-- the app's own folder, which no other app can read on any android: for secrets (the phigros.tools key)
function phigrospp.private()
  local dir = call(activity(), "getFilesDir", "()Ljava/io/File;")
  return JNI.GetStringUTFChars(call(dir, "getAbsolutePath", "()Ljava/lang/String;"))
end

-- the link the app was opened with or brought back by (phigrospp://...), given once
local function opened()
  local intent = JNI.CallObjectMethod(activity(), GET_INTENT, NONE)
  local link = JNI.CallObjectMethod(intent, GET_DATA, NONE)
  if link == 0 then return nil end -- a null object
  JNI.CallObjectMethod(intent, SET_DATA, NO_DATA)
  return JNI.GetStringUTFChars(link)
end

-- on("link") hears of it. the app doesn't always see itself lose the focus, so it's looked for twice a second
every(0.5, function()
  JNI.PushLocalFrame(8)
  local link = opened()
  JNI.PopLocalFrame(0)
  if link then phigrospp.emit("link", link) end
end)

-- a jpg of an image android reads and unity doesn't (a webp), no wider than `width` when given. nothing when android
-- can't read it either
function phigrospp.webp(bytes, width)
  JNI.PushLocalFrame(16)
  local Factory, Stream = JNI.FindClass("android/graphics/BitmapFactory"), JNI.FindClass("java/io/ByteArrayOutputStream")
  local Format, kind = JNI.FindClass("android/graphics/Bitmap$CompressFormat"), "Landroid/graphics/Bitmap$CompressFormat;"
  local bitmap = JNI.CallStaticObjectMethod(Factory,
    JNI.GetStaticMethodID(Factory, "decodeByteArray", "([BII)Landroid/graphics/Bitmap;"),
    { { l = JNI.ToByteArray(il2cpp.bytes(bytes)) }, { i = 0 }, { i = #bytes } })
  local jpg
  local wide = bitmap ~= 0 and call(bitmap, "getWidth", "()I", nil, "Int") or 0 -- 0 is a null object
  if width and wide > width then
    local high = call(bitmap, "getHeight", "()I", nil, "Int")
    local Bitmap = JNI.GetObjectClass(bitmap)
    local scaled = JNI.CallStaticObjectMethod(Bitmap, JNI.GetStaticMethodID(Bitmap, "createScaledBitmap",
      "(Landroid/graphics/Bitmap;IIZ)Landroid/graphics/Bitmap;"),
      { { l = bitmap }, { i = width }, { i = math.floor(high * width / wide) }, { z = true } })
    call(bitmap, "recycle", "()V", nil, "Void")
    bitmap = scaled
  end
  if wide > 0 then
    local stream = JNI.NewObject(Stream, JNI.GetMethodID(Stream, "<init>", "()V"), {})
    local format = JNI.GetStaticObjectField(Format, JNI.GetStaticFieldID(Format, "JPEG", kind))
    call(bitmap, "compress", "(" .. kind .. "ILjava/io/OutputStream;)Z", { { l = format }, { i = 90 }, { l = stream } },
      "Boolean")
    jpg = il2cpp.unbytes(JNI.FromByteArray(call(stream, "toByteArray", "()[B")))
    call(bitmap, "recycle", "()V", nil, "Void")
  end
  JNI.PopLocalFrame(0)
  return jpg
end

-- the player's discord status, nil clears it (phigrospp.discord, discord.zig). java loads the sdk's library so that its
-- jni finds the sdk's classes, which the app has in classes2.dex. an app patched by an installer older than the sdk
-- has neither, and without the discord app there's nothing to show it
local DISCORD = 1581744158765220013 -- the application of phigros.tools' bot
local discord

do
  JNI.PushLocalFrame(8)
  local app = call(activity(), "getApplicationInfo", "()Landroid/content/pm/ApplicationInfo;")
  local libs = JNI.GetStringField(app, JNI.GetFieldID(JNI.GetObjectClass(app), "nativeLibraryDir", "Ljava/lang/String;"))
  phigrospp.presenceAvailable = opener(jstring("com.discord")) ~= 0
    and CS.System.IO.File.Exists(libs .. "/libdiscord_partner_sdk.so")
  JNI.PopLocalFrame(0)
end

function phigrospp.presence(status)
  if not phigrospp.presenceAvailable then return end
  if not discord then
    JNI.PushLocalFrame(4)
    local System = JNI.FindClass("java/lang/System")
    JNI.CallStaticVoidMethod(System, JNI.GetStaticMethodID(System, "loadLibrary", "(Ljava/lang/String;)V"),
      { jstring("discord_partner_sdk") })
    local Init = JNI.FindClass("com/discord/socialsdk/DiscordSocialSdkInit")
    JNI.CallStaticVoidMethod(Init, JNI.GetStaticMethodID(Init, "setEngineActivity", "(Landroid/app/Activity;)V"),
      { { l = activity() } })
    JNI.PopLocalFrame(0)
    discord = phigrospp.discord
    on("update", discord.run)
  end
  discord.presence(DISCORD, status)
end

-- a class of the bundle's java.dex (the .java files), loaded the first time
local java = setmetatable({}, { __index = function(classes, name)
  JNI.PushLocalFrame(16)
  local Buffer, Loader = JNI.FindClass("java/nio/ByteBuffer"), JNI.FindClass("dalvik/system/InMemoryDexClassLoader")
  local dex = JNI.CallStaticObjectMethod(Buffer, JNI.GetStaticMethodID(Buffer, "wrap", "([B)Ljava/nio/ByteBuffer;"),
    { { l = JNI.ToByteArray(il2cpp.bytes(phigrospp.bundle["java.dex"])) } })
  local loader = JNI.NewObject(Loader, JNI.GetMethodID(Loader, "<init>", "(Ljava/nio/ByteBuffer;Ljava/lang/ClassLoader;)V"),
    { { l = dex }, { l = call(activity(), "getClassLoader", "()Ljava/lang/ClassLoader;") } })
  classes[name] = JNI.NewGlobalRef(call(loader, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;",
    { jstring("phigrospp." .. name) }))
  JNI.PopLocalFrame(0)
  return classes[name]
end })

-- the game's popup in a window of android's (Prompt.java), the options are samuelle/dialog.lua's
function phigrospp.prompt(options)
  local Prompt = java.Prompt
  JNI.PushLocalFrame(16)
  local args = { { l = activity() }, { l = JNI.ToByteArray(il2cpp.bytes(options.font)) } }
  for _, name in ipairs({ "title", "message", "yes", "no", "hint", "cells" }) do
    args[#args + 1] = { l = options[name] and JNI.NewString(options[name]) or 0 }
  end
  table.move({ { i = options.columns }, { z = options.danger }, { f = options.lean } }, 1, 3, #args + 1, args)
  JNI.CallStaticVoidMethod(Prompt, JNI.GetStaticMethodID(Prompt, "show",
    ("(Landroid/app/Activity;[B%sIZF)V"):format(("Ljava/lang/String;"):rep(6))), args)
  JNI.PopLocalFrame(0)
end

-- whether yes was picked and what was typed, nothing until the player answers
function phigrospp.prompted()
  local Prompt = java.Prompt
  local function get(kind, name, signature)
    return JNI["GetStatic" .. kind .. "Field"](Prompt, JNI.GetStaticFieldID(Prompt, name, signature))
  end
  if not get("Boolean", "done", "Z") then return end
  return get("Boolean", "yes", "Z"), get("String", "typed", "Ljava/lang/String;")
end

-- android's file picker, showing the files of the mime types given: the picked file's bytes and name, nothing when
-- the player backs out, nil and why when it can't be read. it waits for the player, so it's called from a coroutine
-- (a button's function is one). the picker answers a Fragment (Picker.java)
local picking

function phigrospp.pick(...)
  local _, main = coroutine.running()
  assert(not main, "phigrospp.pick waits for the player: call it from a button's function or a coroutine")
  if picking then return end -- a second tap before the picker shows
  local Picker = java.Picker
  JNI.PushLocalFrame(16)
  local types = JNI.NewObjectArray(select("#", ...), JNI.FindClass("java/lang/String"), 0)
  for i, mime in ipairs({ ... }) do JNI.SetObjectArrayElement(types, i - 1, JNI.NewStringUTF(mime)) end
  JNI.CallStaticVoidMethod(Picker, JNI.GetStaticMethodID(Picker, "pick", "(Landroid/app/Activity;[Ljava/lang/String;)V"),
    { { l = activity() }, { l = types } })
  JNI.PopLocalFrame(0)
  return phigrospp.wait(function(back) picking = back end)
end

on("update", function()
  local Picker = picking and java.Picker
  if not Picker or not JNI.GetStaticBooleanField(Picker, JNI.GetStaticFieldID(Picker, "done", "Z")) then return end
  JNI.PushLocalFrame(16)
  local field = JNI.GetStaticFieldID(Picker, "data", "[B")
  local data = JNI.GetStaticObjectField(Picker, field)
  local name = JNI.GetStaticStringField(Picker, JNI.GetStaticFieldID(Picker, "name", "Ljava/lang/String;"))
  data = data ~= 0 and il2cpp.unbytes(JNI.FromByteArray(data)) or nil
  JNI.SetStaticObjectField(Picker, field, 0) -- java keeps no copy
  JNI.PopLocalFrame(0)
  local back = picking
  picking = nil
  back(data, name)
end)
