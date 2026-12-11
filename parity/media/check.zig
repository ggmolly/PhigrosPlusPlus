//! `check <script.lua> [args…]`: lua with `phigrospp.decode` from media.c or media.zig (build.zig's flavors) and
//! `sha(floats)`, the sha256 of what push_floats pushed in hex and its count of floats
const std = @import("std");
const api = @import("coo").api;
const c = api.c;

comptime {
    if (@import("options").zig) _ = @import("media");
}
extern fn open_media(L: ?*c.lua_State) void;

// the game's float[] is a userdata here
export fn push_floats(L: ?*c.lua_State, n: usize) [*]f32 {
    return @ptrCast(@alignCast(c.lua_newuserdatauv(L, n * 4, 0)));
}

fn sha(L: ?*c.lua_State) callconv(.c) c_int {
    const data: [*]const u8 = @ptrCast(c.lua_touserdata(L, 1).?);
    const size = c.lua_rawlen(L, 1);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data[0..size], &digest, .{});
    api.pushBytes(L, &std.fmt.bytesToHex(digest, .lower));
    c.lua_pushinteger(L, @intCast(size / 4));
    return 2;
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const L = c.luaL_newstate().?;
    c.luaL_openlibs(L);
    c.lua_createtable(L, 0, 1);
    open_media(L);
    c.lua_setglobal(L, "phigrospp");
    c.lua_pushcclosure(L, sha, 0);
    c.lua_setglobal(L, "sha");
    c.lua_createtable(L, @intCast(args.len), 0);
    for (args[1..], 0..) |arg, i| {
        api.pushBytes(L, arg);
        c.lua_rawseti(L, -2, @intCast(i));
    }
    c.lua_setglobal(L, "arg");
    if (c.luaL_loadfilex(L, args[1], null) != c.LUA_OK or c.lua_pcallk(L, 0, 0, 0, 0, null) != c.LUA_OK) {
        std.debug.print("{s}\n", .{c.lua_tolstring(L, -1, null)});
        std.process.exit(1);
    }
    c.lua_close(L);
}
