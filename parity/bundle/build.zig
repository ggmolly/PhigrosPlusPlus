//! temporary (deleted at NJ): bundle.c and bundle.zig in one lua, safe build. run.sh makes shim/, builds and runs it
const std = @import("std");

const LUA = [_][]const u8{
    "lapi.c",    "lauxlib.c", "lbaselib.c", "lcode.c",    "lcorolib.c", "lctype.c",   "ldblib.c", "ldebug.c",
    "ldo.c",     "ldump.c",   "lfunc.c",    "lgc.c",      "linit.c",    "liolib.c",   "llex.c",   "lmathlib.c",
    "lmem.c",    "loadlib.c", "lobject.c",  "lopcodes.c", "loslib.c",   "lparser.c",  "lstate.c", "lstring.c",
    "lstrlib.c", "ltable.c",  "ltablib.c",  "ltm.c",      "lundump.c",  "lutf8lib.c", "lvm.c",    "lzio.c",
};

pub fn build(b: *std.Build) void {
    const target = b.graph.host;
    const mod = from(b, "../..");
    const lua = from(b, "../../vendor/lua");
    const coo = b.dependency("coo", .{ .target = target, .optimize = .safe, .@"lua-include" = lua });
    const game = b.option([]const u8, "game", "The game it runs") orelse "4.1.0.1";
    const native = b.option(u32, "native", "Its NATIVE") orelse 14;
    const config = b.addOptions();
    config.addOption([]const u8, "game", game);
    config.addOption(u32, "native", native);
    const bundle = b.createModule(.{ .root_source_file = .{ .cwd_relative = from(b, "../../phigrospp/bundle.zig") }, .target = target, .optimize = .safe, .link_libc = true });
    bundle.addImport("coo", coo.module("lua"));
    bundle.addImport("config", config.createModule());
    bundle.addAnonymousImport("phigrospp.bundle", .{ .root_source_file = b.path("shim/builtin.bundle") });
    const root = b.createModule(.{ .root_source_file = b.path("check.zig"), .target = target, .optimize = .safe, .link_libc = true });
    root.addImport("bundle", bundle);
    root.addImport("coo", coo.module("lua"));
    for ([_][]const u8{ lua, from(b, "shim"), b.fmt("{s}/vendor/tweetnacl", .{mod}), b.fmt("{s}/vendor/tinf/src", .{mod}) }) |dir|
        root.addIncludePath(.{ .cwd_relative = dir });
    root.addCSourceFiles(.{ .root = .{ .cwd_relative = lua }, .files = &LUA, .flags = &.{"-DLUA_USE_POSIX"} });
    root.addCSourceFiles(.{ .root = .{ .cwd_relative = mod }, .files = &.{ "phigrospp/bundle.c", "vendor/tinf/src/tinflate.c" }, .flags = &.{
        "-Dopen_bundle=c_open_bundle", "-Dnext_file=c_next_file", b.fmt("-DNATIVE={d}", .{native}), b.fmt("-DGAME=\"{s}\"", .{game}),
    } });
    // tweetnacl shifts negative numbers
    root.addCSourceFile(.{ .file = .{ .cwd_relative = b.fmt("{s}/phigrospp/sync.c", .{mod}) }, .flags = &.{"-fno-sanitize=undefined"} });
    const exe = b.addExecutable(.{ .name = "check", .root_module = root });
    b.installArtifact(exe);
}

fn from(b: *std.Build, sub_path: []const u8) []const u8 {
    return b.root.root_dir.join(b.graph.arena, &.{ b.root.sub_path, sub_path }) catch @panic("OOM");
}
