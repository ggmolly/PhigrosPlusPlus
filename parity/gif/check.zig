//! runs check.lua with gif.c's gif as gifc, gif.zig's as gifz, and capture(pixels, size) -> string
const std = @import("std");
const c = @import("coo").api.c;

comptime {
    _ = @import("gif");
}
extern fn open_gif(L: ?*c.lua_State) void;
extern fn c_open_gif(L: ?*c.lua_State) void;

fn capture(L: ?*c.lua_State) callconv(.c) c_int {
    const pixels: [*]const u8 = @ptrCast(c.lua_touserdata(L, 1).?);
    _ = c.lua_pushlstring(L, pixels, @intCast(c.lua_tointegerx(L, 2, null)));
    return 1;
}

fn register(L: *c.lua_State, open: *const fn (?*c.lua_State) callconv(.c) void, name: [*:0]const u8) void {
    c.lua_createtable(L, 0, 1);
    open(L);
    _ = c.lua_getfield(L, -1, "gif");
    c.lua_setglobal(L, name);
    c.lua_settop(L, -2);
}

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const L = c.luaL_newstate().?;
    c.luaL_openlibs(L);
    register(L, c_open_gif, "gifc");
    register(L, open_gif, "gifz");
    c.lua_pushcclosure(L, capture, 0);
    c.lua_setglobal(L, "capture");
    if (c.luaL_loadfilex(L, args[1], null) != c.LUA_OK) return fail(L);
    _ = c.lua_checkstack(L, @intCast(args.len));
    for (args[2..]) |arg| _ = c.lua_pushstring(L, arg);
    if (c.lua_pcallk(L, @intCast(args.len - 2), 0, 0, 0, null) != c.LUA_OK) return fail(L);
    return 0;
}

fn fail(L: *c.lua_State) u8 {
    std.debug.print("{s}\n", .{c.lua_tolstring(L, -1, null)});
    return 1;
}
