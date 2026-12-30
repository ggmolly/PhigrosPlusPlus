//! libphigrospp for android or ios: the zig of phigrospp/ (root.zig, with coo), lua and the decoders, linked with
//! cmake's archives. run by scripts/build-lib.sh, which makes those, the bundle and the libc file
const std = @import("std");
const Translator = @import("translate_c").Translator;

// the hooks phigrospp_thunks (thunks.S) has room for
const THUNKS = 1024;

// the vendored c: github.com/lua/lua at v5.4.9, github.com/xiph/opus at v1.6.1 (the linker drops all but the decoder),
// github.com/xiph/ogg at v1.3.6 (the pages tremor reads its packets from) and gitlab.xiph.org/xiph/tremor at 820fb3237e
// (it has no releases), from github.com/libsdl-org/tremor since xiph's gitlab is often down. tremor decodes ogg vorbis
// with integers, at half the size of libvorbis
const VENDORED = [_][]const u8{ "vendor/lua", "vendor/opus/src", "vendor/opus/celt", "vendor/opus/silk", "vendor/ogg/src", "vendor/tremor" };
// build holds the ogg/config_types.h build-lib.sh writes
const INCLUDES = [_][]const u8{
    "vendor/lua",             "vendor/opus/include", "vendor/opus/celt", "vendor/opus/silk",
    "vendor/opus/silk/float", "vendor/ogg/include",  "vendor/tremor",    "build",
};

// the flags the ndk's or xcode's clang built with: tremor's tables are const twice and it takes abs() of a long, zig's
// clang keeps leaf functions' frames where they don't
const FLAGS = [_][]const u8{
    "-std=gnu11",                "-fvisibility=hidden", "-Wall",           "-Wno-unused-function", "-Wno-duplicate-decl-specifier",
    "-Wno-absolute-value",       "-ffunction-sections", "-fdata-sections", "-DLUA_USE_POSIX",      "-DLUA_USE_DLOPEN",
    "-DOPUS_BUILD",              "-DOPUS_EXPORT=",      "-DUSE_ALLOCA",    "-DHAVE_LRINTF",        "-DHAVE_LRINT",
    "-momit-leaf-frame-pointer",
};
// android's sys/types.h doesn't say the byte order tremor's misc.h takes from it (the vendored code stays as it is)
const ANDROID_FLAGS = [_][]const u8{ "-DBYTE_ORDER=1234", "-DLITTLE_ENDIAN=1234" };
// ios has no system(), so lua's os.execute says no shell (lua's own option, the vendored code stays as it is)
const IOS_FLAGS = [_][]const u8{"-Dl_system(cmd)=((cmd) == NULL ? 0 : -1)"};

// the platform's own linker links, as zig's adds a soname and its own libc functions, lacks the ndk's cortex-a53 fix
// and can't hide what ios's archives export. nothing is exported: the loader runs the constructor, which finds the rest
const ANDROID_LINK = [_][]const u8{
    "-l:libc++_static.a", "-l:libc++abi.a",    "-lm",                    "-llog",                      "-lmediandk",          "-ldl", "-lEGL",
    "-lGLESv3",           "-Wl,--gc-sections", "-Wl,--exclude-libs,ALL", "-Wl,-z,max-page-size=16384", "-Wl,--build-id=none",
};
const IOS_LINK = [_][]const u8{
    "-fuse-ld=lld",    "-install_name",                        "@executable_path/Frameworks/libphigrospp.dylib", "-framework",
    "AudioToolbox",    "-framework",                           "CoreFoundation",                                 "-framework",
    "UIKit",           "-framework",                           "Security",                                       "-framework",
    "CoreGraphics",    "-framework",                           "CoreText",                                       "-framework",
    "QuartzCore",      "-lobjc",                               "-lc++",                                          "-flto",
    "-Wl,-dead_strip", "-Wl,-exported_symbols_list,/dev/null",
    // discord's sdk, which phigros++ loads (discord.zig), finds the system's swift libraries through its loader
    "-Wl,-rpath,/usr/lib/swift",
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const libc = b.option([]const u8, "libc-file", "The libc.txt pointing at the ndk's or the sdk's libc") orelse "";
    const cc = b.option([]const []const u8, "cc", "The platform's compiler and its target flags, which links") orelse &.{};
    const archives = b.option([]const []const u8, "lib", "An archive cmake made") orelse &.{};
    const game = b.option([]const u8, "game", "The version of the game the library ships with") orelse "";
    const native = b.option([]const u8, "native", "phigrospp/NATIVE") orelse "";
    if (libc.len == 0 or cc.len == 0 or game.len == 0 or native.len == 0) {
        b.getInstallStep().dependOn(&b.addFail("-Dlibc-file, -Dcc, -Dgame and -Dnative are needed: run scripts/build-lib.sh").step);
        return;
    }
    const ios = target.result.os.tag == .ios;

    const root = b.createModule(.{
        .root_source_file = b.path("phigrospp/root.zig"),
        .target = target,
        .optimize = .fast,
        .link_libc = true,
        .strip = true,
        .pic = true,
        .omit_frame_pointer = false,
        .unwind_tables = .async,
    });
    const coo = b.dependency("coo", .{ .target = target, .optimize = .fast, .@"lua-include" = @as([]const u8, "vendor/lua"), .@"libc-file" = libc });
    root.addImport("coo", coo.module("lua"));

    // the c headers the zig reads as module "c": on ios glslang's and SPIRV-Cross's, on android EGL and GLES3
    const header = b.addWriteFiles().add("c.h", if (ios)
        \\#include "glslang/Include/glslang_c_interface.h"
        \\#include "glslang/Public/resource_limits_c.h"
        \\#include "spirv_cross_c.h"
        \\
    else
        \\#include <EGL/egl.h>
        \\#include <GLES3/gl3.h>
        \\
    );
    const translator: Translator = .init(b.dependency("translate_c", .{}), .{
        .c_source_file = header,
        .target = target,
        .optimize = .fast,
        .libc_file = b.graph.cwdRelativePath(libc),
    });
    if (ios) for ([_][]const u8{ "vendor/glslang", "vendor/spirv-cross" }) |dir| translator.addIncludePath(b.path(dir));
    // aro does not define the api level the ndk's headers require, clang reads it from the triple
    if (target.result.abi.isAndroid()) translator.defineCMacro("__ANDROID_MIN_SDK_VERSION__", b.fmt("{d}", .{target.result.os.version_range.linux.android}));
    root.addImport("c", translator.mod);

    const config = b.addOptions();
    config.addOption([]const u8, "game", game);
    config.addOption(u32, "native", std.fmt.parseInt(u32, std.mem.trim(u8, native, " \n"), 10) catch std.debug.panic("-Dnative: {s}", .{native}));
    config.addOption(usize, "thunks", THUNKS);
    root.addImport("config", config.createModule());
    root.addAnonymousImport("phigrospp.bundle", .{ .root_source_file = b.path("build/phigrospp.bundle") });

    var sources: std.ArrayList([]const u8) = .empty;
    const arena = b.graph.arena;
    // log.c holds ios's log_line, a variadic function zig can't define
    if (ios) sources.append(arena, "phigrospp/log.c") catch @panic("OOM");
    for (VENDORED) |dir| sources.appendSlice(arena, vendored(b, dir)) catch @panic("OOM");
    const flags = std.mem.concat(arena, []const u8, &.{ &FLAGS, if (ios) &IOS_FLAGS else &ANDROID_FLAGS }) catch @panic("OOM");
    for (INCLUDES) |dir| root.addIncludePath(b.path(dir));
    root.addCSourceFiles(.{ .files = sources.items, .flags = flags });
    root.addCMacro("THUNKS", b.fmt("{d}", .{THUNKS}));
    root.addAssemblyFile(b.path("phigrospp/thunks.S"));
    const objects = b.addLibrary(.{ .name = "phigrospp", .root_module = root });
    objects.setLibCFile(.{ .cwd_relative = libc });
    objects.link_function_sections = true;
    objects.link_data_sections = true;

    const link = b.addSystemCommand(cc);
    link.addArgs(&.{ "-shared", "-o" });
    const lib = link.addOutputFileArg(if (ios) "libphigrospp.dylib" else "libphigrospp.so");
    // every object, ios.zig's DobbyCodePatch before dobby's own
    if (ios) link.addPrefixedArtifactArg("-Wl,-force_load,", objects) else {
        link.addArg("-Wl,--whole-archive");
        link.addArtifactArg(objects);
        link.addArg("-Wl,--no-whole-archive");
    }
    for (archives) |archive| link.addFileArg(.{ .cwd_relative = archive });
    link.addArgs(if (ios) &IOS_LINK else &ANDROID_LINK);
    // the platform's clang has uikit's headers
    if (ios) {
        link.addArgs(&.{ "-Os", "-fobjc-arc", "-fvisibility=hidden", "-Ivendor/lua" });
        link.addFileArg(b.path("phigrospp/prompt.m"));
    }
    b.getInstallStep().dependOn(&b.addInstallLibFile(lib, if (ios) "libphigrospp.dylib" else "libphigrospp.so").step);
}

// the .c files of a vendored folder but its programs and tests, sorted so the link is the same everywhere
fn vendored(b: *std.Build, dir: []const u8) []const []const u8 {
    b.dependOnDirectoryContents(b.path(dir));
    const io = b.graph.io;
    var folder = b.root.root_dir.handle.openDir(io, b.pathJoin(&.{ b.root.sub_path, dir }), .{ .iterate = true }) catch |err|
        std.debug.panic("{s}: {t}", .{ dir, err });
    defer folder.close(io);
    var files: std.ArrayList([]const u8) = .empty;
    var entries = folder.iterate();
    while (entries.next(io) catch |err| std.debug.panic("{s}: {t}", .{ dir, err })) |entry| {
        const program = for ([_][]const u8{ "lua.c", "ltests.c", "onelua.c", "_demo.c", "_compare.c", "_example.c" }) |end| {
            if (std.mem.endsWith(u8, entry.name, end)) break true;
        } else false;
        if (std.mem.endsWith(u8, entry.name, ".c") and !program)
            files.append(b.graph.arena, b.fmt("{s}/{s}", .{ dir, entry.name })) catch @panic("OOM");
    }
    std.mem.sort([]const u8, files.items, {}, struct {
        fn less(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.less);
    return files.items;
}
