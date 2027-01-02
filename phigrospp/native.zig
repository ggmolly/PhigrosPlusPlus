//! c functions called from the core's lua and calling it back. only registers and bytes are known here, what goes in them
//! is lua's (ffi.lua), so an update can fix or widen all of it
const std = @import("std");
const config = @import("config");
const api = @import("coo").api;
const c = api.c;
const State = api.State;
const from_mod = @import("samuelle/samuelle.zig").from_mod;
const ios = @import("builtin").os.tag == .ios;

/// x0-x8, 8 bytes of padding and q0-q7, as thunks.S keeps them
pub const IMAGE = 208;
extern fn phigrospp_call(image: *[IMAGE]u8, code: usize, stack: [*]const u8, size: usize) callconv(.c) void;
extern fn guarded(image: *[IMAGE]u8, code: usize, stack: [*]const u8, size: usize, why: [*]u8, room: usize) bool; // guarded.m
extern const phigrospp_thunks: [config.thunks + config.callbacks][8]u8;
pub var handler_key: u8 = 0;

// a mod must never have these: with them it reads and runs anything. a tail call hides the function it's in, so
// "return native.read(at)" is refused under pcall, "return (native.read(at))" isn't
fn core_only(L: ?*State) void {
    if (from_mod(L)) _ = c.luaL_error(L, "not for mods");
}

// call(address, bytes) -> the image with what the function gave back in x0-x1 and q0-q3. bytes is the image it starts
// with, then its stack
fn l_call(L: ?*State) callconv(.c) c_int {
    core_only(L);
    const code: usize = @bitCast(c.luaL_checkinteger(L, 1));
    const bytes = api.bytes(L, 2);
    if (bytes.len < IMAGE or bytes.len > IMAGE + 4096 or bytes.len % 16 != 0) return c.luaL_argerror(L, 2, "not an image and a stack");
    var image: [IMAGE]u8 align(16) = bytes[0..IMAGE].*;
    if (ios) {
        var why: [512]u8 = undefined;
        if (!guarded(&image, code, bytes.ptr + IMAGE, bytes.len - IMAGE, &why, why.len)) return c.luaL_error(L, "%s", &why);
    } else phigrospp_call(&image, code, bytes.ptr + IMAGE, bytes.len - IMAGE);
    _ = c.lua_pushlstring(L, &image, IMAGE);
    return 1;
}

// read(address, size) -> the bytes there, up to a zero without a size
fn l_read(L: ?*State) callconv(.c) c_int {
    core_only(L);
    const from: [*:0]const u8 = @ptrFromInt(@as(usize, @bitCast(c.luaL_checkinteger(L, 1))));
    if (c.lua_isnoneornil(L, 2)) _ = c.lua_pushstring(L, from) else _ = c.lua_pushlstring(L, from, @bitCast(c.luaL_checkinteger(L, 2)));
    return 1;
}

// address(string) -> where its bytes are, as long as lua holds it
fn l_address(L: ?*State) callconv(.c) c_int {
    core_only(L);
    c.luaL_checktype(L, 1, c.LUA_TSTRING);
    c.lua_pushinteger(L, @bitCast(@intFromPtr(c.lua_tolstring(L, 1, null))));
    return 1;
}

// handle(fn): fn(n, image, address of the stack) answers callback n (answer_call in phigrospp.zig)
fn l_handle(L: ?*State) callconv(.c) c_int {
    core_only(L);
    c.luaL_checktype(L, 1, c.LUA_TFUNCTION);
    c.lua_settop(L, 1);
    c.lua_rawsetp(L, c.LUA_REGISTRYINDEX, &handler_key);
    return 0;
}

/// phigrospp.bridge, on the table at the top of the stack
pub fn open(L: ?*State) void {
    api.table(L, "bridge");
    api.set(L, "call", l_call);
    api.set(L, "read", l_read);
    api.set(L, "address", l_address);
    api.set(L, "handle", l_handle);
    c.lua_pushinteger(L, @bitCast(@intFromPtr(&std.c.dlsym)));
    c.lua_setfield(L, -2, "dlsym");
    c.lua_pushinteger(L, @bitCast(@intFromPtr(&phigrospp_thunks[config.thunks])));
    c.lua_setfield(L, -2, "callbacks");
    c.lua_settop(L, -2);
}
