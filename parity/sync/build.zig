//! temporary (deleted at NJ): phigrospp/sync.zig against tweetnacl, run from this folder with `zig build run`
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.graph.host;
    const coo = b.dependency("coo", .{ .target = target, .optimize = .safe, .@"lua-include" = @as([]const u8, "../../vendor/lua") });
    const sync = b.createModule(.{ .root_source_file = b.path("../../phigrospp/sync.zig"), .target = target, .optimize = .safe });
    sync.addImport("coo", coo.module("lua"));
    const root = b.createModule(.{ .root_source_file = b.path("check.zig"), .target = target, .optimize = .safe, .link_libc = true });
    root.addImport("sync", sync);
    root.addImport("coo", coo.module("lua"));
    // tweetnacl's open renamed, as sync.zig exports the same symbol
    root.addCSourceFile(.{ .file = b.path("../../vendor/tweetnacl/tweetnacl.c"), .flags = &.{ "-Dcrypto_sign_ed25519_tweet_open=tweet_open", "-fno-sanitize=undefined" } });
    var lua = std.Io.Dir.cwd().openDir(b.graph.io, "../../vendor/lua", .{ .iterate = true }) catch @panic("vendor/lua");
    var entries = lua.iterate();
    while (entries.next(b.graph.io) catch @panic("vendor/lua")) |entry| {
        if (!std.mem.endsWith(u8, entry.name, ".c")) continue;
        if (for ([_][]const u8{ "lua.c", "luac.c", "onelua.c", "ltests.c" }) |skip| {
            if (std.mem.eql(u8, entry.name, skip)) break true;
        } else false) continue;
        root.addCSourceFile(.{ .file = b.path(b.fmt("../../vendor/lua/{s}", .{entry.name})), .flags = &.{ "-DLUA_USE_POSIX", "-fno-sanitize=undefined" } });
    }
    const exe = b.addExecutable(.{ .name = "check", .root_module = root });
    b.step("run", "Run the check").dependOn(&b.addRunArtifact(exe).step);
}
