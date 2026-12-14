//! the player's discord status, through the social sdk's library. android.lua loads it from java first so that its
//! jni finds the sdk's classes (classes2.dex), then everything here runs on the game's main thread
const std = @import("std");
const api = @import("coo").api;
const lua = api.c;

extern fn dlopen(path: [*:0]const u8, flags: c_int) ?*anyopaque;
const RTLD_NOW = 2;
const RTLD_NOLOAD = 4;

const Object = extern struct { handle: ?*anyopaque = null };
const String = extern struct { ptr: [*]const u8, size: usize };
const Done = *const fn (result: *Object, data: ?*anyopaque) callconv(.c) void;
const Free = *const fn (data: ?*anyopaque) callconv(.c) void;
const Method = *const fn (self: *Object) callconv(.c) void;
const Text = *const fn (self: *Object, value: *String) callconv(.c) void;
const Time = *const fn (self: *Object, value: u64) callconv(.c) void;
const Part = *const fn (self: *Object, value: *Object) callconv(.c) void;
const Value = *const fn (self: *Object, value: String) callconv(.c) void;
const Size = *const fn (self: *Object, value: i32) callconv(.c) void;

// the sdk's c functions (cdiscord.h), found by their names
const Sdk = struct {
    Discord_RunCallbacks: *const fn () callconv(.c) void,
    Discord_Free: Free,
    Discord_Client_Init: Method,
    Discord_Client_SetApplicationId: *const fn (self: *Object, id: u64) callconv(.c) void,
    Discord_Client_UpdateRichPresence: *const fn (self: *Object, activity: *Object, done: Done, free: ?Free, data: ?*anyopaque) callconv(.c) void,
    Discord_Client_ClearRichPresence: Method,
    Discord_ClientResult_Successful: *const fn (self: *Object) callconv(.c) bool,
    Discord_ClientResult_Error: Text,
    Discord_ClientResult_Drop: Method,
    Discord_Activity_Init: Method,
    Discord_Activity_Drop: Method,
    Discord_Activity_SetName: Value,
    Discord_Activity_SetDetails: Text,
    Discord_Activity_SetState: Text,
    Discord_Activity_SetAssets: Part,
    Discord_Activity_SetTimestamps: Part,
    Discord_Activity_SetParty: Part,
    Discord_Activity_SetSecrets: Part,
    Discord_Activity_SetSupportedPlatforms: Size,
    Discord_Activity_AddButton: Part,
    Discord_ActivityButton_Init: Method,
    Discord_ActivityButton_Drop: Method,
    Discord_ActivityButton_SetLabel: Value,
    Discord_ActivityButton_SetUrl: Value,
    Discord_ActivityParty_Init: Method,
    Discord_ActivityParty_Drop: Method,
    Discord_ActivityParty_SetId: Value,
    Discord_ActivityParty_SetCurrentSize: Size,
    Discord_ActivityParty_SetMaxSize: Size,
    Discord_ActivitySecrets_Init: Method,
    Discord_ActivitySecrets_Drop: Method,
    Discord_ActivitySecrets_SetJoin: Value,
    Discord_ActivityAssets_Init: Method,
    Discord_ActivityAssets_Drop: Method,
    Discord_ActivityAssets_SetLargeImage: Text,
    Discord_ActivityAssets_SetLargeText: Text,
    Discord_ActivityAssets_SetSmallImage: Text,
    Discord_ActivityAssets_SetSmallText: Text,
    Discord_ActivityTimestamps_Init: Method,
    Discord_ActivityTimestamps_Drop: Method,
    Discord_ActivityTimestamps_SetStart: Time,
    Discord_ActivityTimestamps_SetEnd: Time,
};

var sdk: Sdk = undefined;
var client: Object = .{};
var started = false;

fn updated(result: *Object, _: ?*anyopaque) callconv(.c) void {
    if (!sdk.Discord_ClientResult_Successful(result)) {
        var err: String = undefined;
        sdk.Discord_ClientResult_Error(result, &err);
        std.log.err("discord: {s}", .{err.ptr[0..err.size]});
        sdk.Discord_Free(@constCast(err.ptr));
    }
    sdk.Discord_ClientResult_Drop(result);
}

// a string field of the activity, left on the stack so that it lives until the call returns
fn text(L: ?*lua.lua_State, set: Text, self: *Object, name: [*:0]const u8) void {
    _ = lua.lua_getfield(L, 2, name);
    var len: usize = 0;
    var value: String = .{ .ptr = lua.lua_tolstring(L, -1, &len) orelse return, .size = len };
    set(self, &value);
}

// a string at `at` of the stack, "" when it's none
fn field(L: ?*lua.lua_State, at: c_int, name: [*:0]const u8) String {
    _ = lua.lua_getfield(L, at, name);
    var len: usize = 0;
    return .{ .ptr = lua.lua_tolstring(L, -1, &len) orelse "", .size = len };
}

fn size(L: ?*lua.lua_State, name: [*:0]const u8) i32 {
    _ = lua.lua_getfield(L, -1, name);
    defer lua.lua_settop(L, -2);
    return @intCast(std.math.clamp(lua.lua_tointegerx(L, -1, null), 0, std.math.maxInt(i32)));
}

// the links shown under the status (2 at most, discord's limit), { label, url } each
fn buttons(L: ?*lua.lua_State, activity: *Object) void {
    _ = lua.lua_getfield(L, 2, "buttons");
    if (lua.lua_type(L, -1) != lua.LUA_TTABLE) return;
    const list = lua.lua_gettop(L);
    for (1..3) |i| {
        if (lua.lua_rawgeti(L, list, @intCast(i)) != lua.LUA_TTABLE) break;
        var button: Object = .{};
        sdk.Discord_ActivityButton_Init(&button);
        sdk.Discord_ActivityButton_SetLabel(&button, field(L, -1, "label"));
        sdk.Discord_ActivityButton_SetUrl(&button, field(L, -2, "url"));
        sdk.Discord_Activity_AddButton(activity, &button);
        sdk.Discord_ActivityButton_Drop(&button);
        lua.lua_settop(L, list);
    }
}

// the group the player is in, { id, size, max, join }: discord shows "(size of max)", and with join a Join that opens
// the mobile link set in discord's developer portal, join being its secret
fn party(L: ?*lua.lua_State, activity: *Object) void {
    _ = lua.lua_getfield(L, 2, "party");
    if (lua.lua_type(L, -1) != lua.LUA_TTABLE) return;
    var group: Object = .{};
    sdk.Discord_ActivityParty_Init(&group);
    sdk.Discord_ActivityParty_SetCurrentSize(&group, size(L, "size"));
    sdk.Discord_ActivityParty_SetMaxSize(&group, size(L, "max"));
    sdk.Discord_ActivityParty_SetId(&group, field(L, -1, "id"));
    sdk.Discord_Activity_SetParty(activity, &group);
    sdk.Discord_ActivityParty_Drop(&group);
    const join = field(L, -2, "join");
    if (join.size == 0) return;
    var secrets: Object = .{};
    sdk.Discord_ActivitySecrets_Init(&secrets);
    sdk.Discord_ActivitySecrets_SetJoin(&secrets, join);
    sdk.Discord_Activity_SetSecrets(activity, &secrets);
    sdk.Discord_ActivitySecrets_Drop(&secrets);
    sdk.Discord_Activity_SetSupportedPlatforms(activity, 16); // Discord_ActivityGamePlatforms_Android
}

fn time(L: ?*lua.lua_State, set: Time, self: *Object, name: [*:0]const u8) bool {
    _ = lua.lua_getfield(L, 2, name);
    var is: c_int = 0;
    const value = lua.lua_tointegerx(L, -1, &is);
    if (is != 0) set(self, @intCast(value));
    return is != 0;
}

// presence(application, activity): shows the activity on the player's discord profile, nil clears it
fn presence(L: ?*lua.lua_State) callconv(.c) c_int {
    const id: u64 = @bitCast(lua.luaL_checkinteger(L, 1));
    if (lua.lua_type(L, 2) > lua.LUA_TNIL) lua.luaL_checktype(L, 2, lua.LUA_TTABLE);
    lua.luaL_checkstack(L, 24, "the Discord status");
    if (!started) {
        const library = dlopen("libdiscord_partner_sdk.so", RTLD_NOW | RTLD_NOLOAD) orelse
            return api.raise(L, "the Discord SDK isn't loaded");
        inline for (@typeInfo(Sdk).@"struct".field_names) |name|
            @field(sdk, name) = @ptrCast(@alignCast(std.c.dlsym(library, name) orelse
                return api.raise(L, "the Discord SDK has no " ++ name)));
        sdk.Discord_Client_Init(&client);
        sdk.Discord_Client_SetApplicationId(&client, id);
        started = true;
    }
    if (lua.lua_type(L, 2) <= lua.LUA_TNIL) {
        sdk.Discord_Client_ClearRichPresence(&client);
        return 0;
    }
    // nothing below raises a lua error, which would leak the sdk's objects
    var activity: Object = .{};
    var assets: Object = .{};
    var timestamps: Object = .{};
    sdk.Discord_Activity_Init(&activity);
    sdk.Discord_ActivityAssets_Init(&assets);
    sdk.Discord_ActivityTimestamps_Init(&timestamps);
    // discord names the activity "Game" unless told
    const name = field(L, 2, "name");
    sdk.Discord_Activity_SetName(&activity, if (name.size > 0) name else .{ .ptr = "Phigros++", .size = 9 });
    text(L, sdk.Discord_Activity_SetDetails, &activity, "details");
    text(L, sdk.Discord_Activity_SetState, &activity, "state");
    text(L, sdk.Discord_ActivityAssets_SetLargeImage, &assets, "image");
    text(L, sdk.Discord_ActivityAssets_SetLargeText, &assets, "imageText");
    text(L, sdk.Discord_ActivityAssets_SetSmallImage, &assets, "icon");
    text(L, sdk.Discord_ActivityAssets_SetSmallText, &assets, "iconText");
    sdk.Discord_Activity_SetAssets(&activity, &assets);
    const timed = time(L, sdk.Discord_ActivityTimestamps_SetStart, &timestamps, "start");
    if (time(L, sdk.Discord_ActivityTimestamps_SetEnd, &timestamps, "ends") or timed)
        sdk.Discord_Activity_SetTimestamps(&activity, &timestamps);
    buttons(L, &activity);
    party(L, &activity);
    sdk.Discord_Client_UpdateRichPresence(&client, &activity, updated, null, null);
    sdk.Discord_ActivityTimestamps_Drop(&timestamps);
    sdk.Discord_ActivityAssets_Drop(&assets);
    sdk.Discord_Activity_Drop(&activity);
    return 0;
}

// runs the callbacks of the sdk's finished calls, once a frame
fn run(_: ?*lua.lua_State) callconv(.c) c_int {
    if (started) sdk.Discord_RunCallbacks();
    return 0;
}

pub fn open_discord(L: ?*lua.lua_State) void {
    api.table(L, "discord");
    api.set(L, "presence", presence);
    api.set(L, "run", run);
    lua.lua_settop(L, -2);
}
