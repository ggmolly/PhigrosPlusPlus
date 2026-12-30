//! the native part of Samuelle, the sandbox of mods (access.lua says what's in it): whether a chunk of lua is a mod's
const std = @import("std");
const api = @import("coo").api;
const c = api.c;
const State = api.State;

pub const MAX_MODS = 256;

/// no object is read or written by a mod while a dialog shows what isn't for them
pub var held = false;
var root: []const u8 = ""; // the phigros++ folder
// the built-in mods phigros++/mods/ has its own copy of, to work on them
var copies: [MAX_MODS][]const u8 = undefined;
var copied: usize = 0;

/// a new lua state
pub fn reset(folder: []const u8) void {
    root = folder;
    copied = 0;
    held = false;
}

/// a mod of phigros++/mods/ replacing a built-in one runs as it does
pub fn trust(name: []const u8) void {
    if (copied == MAX_MODS) return;
    copies[copied] = name;
    copied += 1;
}

fn after(source: []const u8, prefix: []const u8) ?[]const u8 {
    return if (std.mem.startsWith(u8, source, prefix)) source[prefix.len..] else null;
}

// any chunk but the bundle's ("=core" and "@bundle/mods/...") and the copies in phigros++/ that replace them
fn owns(source: []const u8) bool {
    if (source.len > 0 and source[0] == '=' or after(source, "@bundle/") != null) return false;
    const file = after(after(source, "@") orelse return true, root) orelse return true;
    if (after(file, "/core/") != null) return false;
    const mod = after(file, "/mods/") orelse return true;
    for (copies[0..copied]) |name| {
        const rest = after(mod, name) orelse continue;
        if (after(rest, "/") != null or std.mem.eql(u8, rest, ".lua")) return false;
    }
    return true;
}

/// whether a mod's code runs the metamethod called. a C function doing it (gsub given a table over an object) can be a
/// mod's doing, so it counts as one
pub fn from_mod(L: ?*State) bool {
    var ar: c.lua_Debug = undefined;
    if (c.lua_getstack(L, 1, &ar) == 0) return true;
    _ = c.lua_getinfo(L, "S", &ar);
    return ar.what[0] == 'C' or owns(ar.source[0..ar.srclen]);
}

fn l_owns(L: ?*State) callconv(.c) c_int {
    c.lua_pushboolean(L, @intFromBool(owns(api.bytes(L, 1))));
    return 1;
}

fn l_freeze(L: ?*State) callconv(.c) c_int {
    held = c.lua_toboolean(L, 1) != 0;
    return 0;
}

/// phigrospp.samuelle, on the table at the top of the stack
pub fn open(L: ?*State) void {
    api.table(L, "samuelle");
    api.set(L, "owns", l_owns);
    api.set(L, "freeze", l_freeze);
    c.lua_settop(L, -2);
}
