//! temporary (deleted at NJ): gif.c and gif.zig in one lua, safe build. `zig build`, then `zig-out/bin/check check.lua <gifs>`
const std = @import("std");

const LUA = [_][]const u8{
    "lapi.c",    "lauxlib.c", "lbaselib.c", "lcode.c",    "lcorolib.c", "lctype.c",   "ldblib.c", "ldebug.c",
    "ldo.c",     "ldump.c",   "lfunc.c",    "lgc.c",      "linit.c",    "liolib.c",   "llex.c",   "lmathlib.c",
    "lmem.c",    "loadlib.c", "lobject.c",  "lopcodes.c", "loslib.c",   "lparser.c",  "lstate.c", "lstring.c",
    "lstrlib.c", "ltable.c",  "ltablib.c",  "ltm.c",      "lundump.c",  "lutf8lib.c", "lvm.c",    "lzio.c",
};

pub fn build(b: *std.Build) void {
    const target = b.graph.host;
    const lua = b.path("../../vendor/lua");
    const coo = b.dependency("coo", .{ .target = target, .optimize = .safe, .@"lua-include" = @as([]const u8, "../../vendor/lua") });
    const gif = b.createModule(.{ .root_source_file = b.path("../../phigrospp/gif.zig"), .target = target, .optimize = .safe, .link_libc = true });
    gif.addImport("coo", coo.module("lua"));
    const root = b.createModule(.{ .root_source_file = b.path("check.zig"), .target = target, .optimize = .safe, .link_libc = true });
    root.addImport("gif", gif);
    root.addImport("coo", coo.module("lua"));
    root.addIncludePath(lua);
    root.addIncludePath(b.path("shim"));
    root.addCSourceFiles(.{ .root = lua, .files = &LUA, .flags = &.{"-DLUA_USE_POSIX"} });
    root.addCSourceFile(.{ .file = b.path("../../phigrospp/gif.c"), .flags = &.{"-Dopen_gif=c_open_gif"} });
    const exe = b.addExecutable(.{ .name = "check", .root_module = root });
    b.installArtifact(exe);
}
