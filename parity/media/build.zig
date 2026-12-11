//! zig-out/bin/check-c (media.c), check-zig (media.zig, built as shipped) and check-zig-safe, for the host. the vendored
//! c is built without ubsan, which a broken vorbis codebook trips in tremor
const std = @import("std");

const VENDORED = [_][]const u8{ "../../vendor/lua", "../../vendor/opus/src", "../../vendor/opus/celt", "../../vendor/opus/silk", "../../vendor/ogg/src", "../../vendor/tremor" };
const INCLUDES = [_][]const u8{ "include", "../../vendor/lua", "../../vendor/opus/include", "../../vendor/opus/celt", "../../vendor/opus/silk", "../../vendor/opus/silk/float", "../../vendor/ogg/include", "../../vendor/tremor", "../../build" };
const FLAGS = [_][]const u8{ "-std=gnu11", "-Wno-duplicate-decl-specifier", "-DLUA_USE_POSIX", "-DOPUS_BUILD", "-DOPUS_EXPORT=", "-DUSE_ALLOCA", "-DHAVE_LRINTF", "-DHAVE_LRINT", "-fno-sanitize=undefined" };

pub fn build(b: *std.Build) void {
    const target = b.graph.host;
    const Flavor = struct { []const u8, bool, std.lang.Optimize };
    for ([_]Flavor{ .{ "check-c", false, .fast }, .{ "check-zig", true, .fast }, .{ "check-zig-safe", true, .safe } }) |flavor| {
        const name, const zig, const optimize = flavor;
        const coo = b.dependency("coo", .{ .target = target, .optimize = optimize, .@"lua-include" = @as([]const u8, "../../vendor/lua") });
        const root = b.createModule(.{ .root_source_file = b.path("check.zig"), .target = target, .optimize = optimize, .link_libc = true });
        root.addImport("coo", coo.module("lua"));
        const options = b.addOptions();
        options.addOption(bool, "zig", zig);
        root.addImport("options", options.createModule());
        var sources: std.ArrayList([]const u8) = .empty;
        if (zig) {
            const media = b.createModule(.{ .root_source_file = b.path("../../phigrospp/media.zig"), .target = target, .optimize = optimize, .link_libc = true });
            media.addImport("coo", coo.module("lua"));
            root.addImport("media", media);
        } else sources.append(b.graph.arena, "../../phigrospp/media.c") catch @panic("OOM");
        sources.append(b.graph.arena, "stubs.c") catch @panic("OOM");
        for (VENDORED) |dir| sources.appendSlice(b.graph.arena, vendored(b, dir)) catch @panic("OOM");
        for (INCLUDES) |dir| root.addIncludePath(b.path(dir));
        root.addCSourceFiles(.{ .files = sources.items, .flags = &FLAGS });
        b.installArtifact(b.addExecutable(.{ .name = name, .root_module = root }));
    }
}

// as mod's build.zig: the .c files of a vendored folder but its programs and tests
fn vendored(b: *std.Build, dir: []const u8) []const []const u8 {
    const io = b.graph.io;
    var folder = b.root.root_dir.handle.openDir(io, b.pathJoin(&.{ b.root.sub_path, dir }), .{ .iterate = true }) catch |err| std.debug.panic("{s}: {t}", .{ dir, err });
    defer folder.close(io);
    var files: std.ArrayList([]const u8) = .empty;
    var entries = folder.iterate();
    while (entries.next(io) catch |err| std.debug.panic("{s}: {t}", .{ dir, err })) |entry| {
        const program = for ([_][]const u8{ "lua.c", "ltests.c", "onelua.c", "_demo.c", "_compare.c", "_example.c" }) |end| {
            if (std.mem.endsWith(u8, entry.name, end)) break true;
        } else false;
        if (std.mem.endsWith(u8, entry.name, ".c") and !program) files.append(b.graph.arena, b.fmt("{s}/{s}", .{ dir, entry.name })) catch @panic("OOM");
    }
    return files.items;
}
