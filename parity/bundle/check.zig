//! runs check.lua with open(side, root) -> phigrospp table, {path, data...}, files(side, text) -> {path, data...}
//! of next_file over any text, and sign(message) -> it signed by a new key, side being "c" or "zig"
const std = @import("std");
const api = @import("coo").api;
const c = api.c;

comptime {
    _ = @import("bundle");
}
const Bundle = extern struct { at: [*]const u8, end: [*]const u8 };
const Next = fn (*Bundle, *[*]const u8, *usize, *[*]const u8, *usize) callconv(.c) bool;
extern fn open_bundle(L: ?*c.lua_State, root: [*:0]const u8) Bundle;
extern fn c_open_bundle(L: ?*c.lua_State, root: [*:0]const u8) Bundle;
extern fn next_file(*Bundle, *[*]const u8, *usize, *[*]const u8, *usize) bool;
extern fn c_next_file(*Bundle, *[*]const u8, *usize, *[*]const u8, *usize) bool;
extern fn crypto_sign_ed25519_tweet_keypair(pk: *[32]u8, sk: *[64]u8) c_int;
extern fn crypto_sign_ed25519_tweet(sm: [*]u8, n: *u64, m: [*]const u8, len: u64, sk: *const [64]u8) c_int;

fn zig(L: ?*c.lua_State) bool {
    return std.mem.eql(u8, api.bytes(L, 1), "zig");
}

fn list(L: ?*c.lua_State, next: *const Next, bundle: Bundle) void {
    var rest = bundle;
    var path: [*]const u8 = undefined;
    var data: [*]const u8 = undefined;
    var path_size: usize = 0;
    var size: usize = 0;
    c.lua_createtable(L, 0, 0);
    var i: c.lua_Integer = 1;
    while (next(&rest, &path, &path_size, &data, &size)) : (i += 2) {
        _ = c.lua_pushlstring(L, path, path_size);
        c.lua_rawseti(L, -2, i);
        _ = c.lua_pushlstring(L, data, size);
        c.lua_rawseti(L, -2, i + 1);
    }
}

fn open(L: ?*c.lua_State) callconv(.c) c_int {
    const root = c.luaL_checklstring(L, 2, null);
    c.lua_createtable(L, 0, 0);
    list(L, if (zig(L)) next_file else c_next_file, if (zig(L)) open_bundle(L, root) else c_open_bundle(L, root));
    return 2;
}

fn files(L: ?*c.lua_State) callconv(.c) c_int {
    const text = api.bytes(L, 2);
    list(L, if (zig(L)) next_file else c_next_file, .{ .at = text.ptr, .end = text.ptr + text.len });
    return 1;
}

fn sign(L: ?*c.lua_State) callconv(.c) c_int {
    const m = api.bytes(L, 1);
    var pk: [32]u8 = undefined;
    var sk: [64]u8 = undefined;
    _ = crypto_sign_ed25519_tweet_keypair(&pk, &sk);
    const sm = std.heap.c_allocator.alloc(u8, m.len + 64) catch @panic("OOM");
    var n: u64 = 0;
    _ = crypto_sign_ed25519_tweet(sm.ptr, &n, m.ptr, m.len, &sk);
    api.pushBytes(L, sm);
    std.heap.c_allocator.free(sm);
    return 1;
}

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const L = c.luaL_newstate().?;
    c.luaL_openlibs(L);
    inline for (.{ .{ "open", open }, .{ "files", files }, .{ "sign", sign } }) |function| {
        c.lua_pushcclosure(L, function[1], 0);
        c.lua_setglobal(L, function[0]);
    }
    if (c.luaL_loadfilex(L, args[1], null) != c.LUA_OK) return fail(L);
    for (args[2..]) |arg| _ = c.lua_pushstring(L, arg);
    if (c.lua_pcallk(L, @intCast(args.len - 2), 0, 0, 0, null) != c.LUA_OK) return fail(L);
    return 0;
}

fn fail(L: *c.lua_State) u8 {
    std.debug.print("{s}\n", .{c.lua_tolstring(L, -1, null)});
    return 1;
}
