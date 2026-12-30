//! android: libmain.so loads phigros++ through an added DT_NEEDED, before libil2cpp.so, which dlopen brings later
const std = @import("std");
const elf = std.elf;
const State = @import("coo").api.c.lua_State;

extern fn DobbyHook(address: ?*const anyopaque, replace: ?*const anyopaque, original: ?*?*anyopaque) c_int;
extern fn eglSwapBuffers(display: ?*anyopaque, surface: ?*anyopaque) c_uint;
extern fn eglDestroyContext(display: ?*anyopaque, context: ?*anyopaque) c_uint;
extern fn snprintf(buffer: [*]u8, size: usize, format: [*:0]const u8, ...) c_int;
extern fn strcmp(a: [*:0]const u8, b: [*:0]const u8) c_int;
extern fn strchr(string: [*:0]const u8, char: c_int) ?[*]u8;
extern fn __system_property_get(name: [*:0]const u8, value: [*]u8) c_int;
const phigrospp = @import("phigrospp.zig");
const found_il2cpp = phigrospp.found_il2cpp;
const open_log = @import("root").open_log;
const gles = @import("gles.zig");
const open_effects = @import("effects.zig").open_effects;
const open_discord = @import("discord.zig").open_discord;

// the linker picks the namespace of a library from the caller address, so the hooks below
// call the linker directly with the real caller instead of going through libdl
var loader_dlopen: ?*const fn (?[*:0]const u8, c_int, ?*const anyopaque) callconv(.c) ?*anyopaque = null;
var loader_android_dlopen_ext: ?*const fn (?[*:0]const u8, c_int, ?*const anyopaque, ?*const anyopaque) callconv(.c) ?*anyopaque = null;
var found = false;

noinline fn loaded(filename: ?[*:0]const u8, handle: ?*anyopaque) void {
    const name = filename orelse return;
    if (handle == null or found or !std.mem.endsWith(u8, std.mem.span(name), "libil2cpp.so")) return;
    found = true;
    found_il2cpp(handle);
}

noinline fn hooked_dlopen(filename: ?[*:0]const u8, flags: c_int) callconv(.c) ?*anyopaque {
    const handle = loader_dlopen.?(filename, flags, @ptrFromInt(@returnAddress()));
    loaded(filename, handle);
    return handle;
}

noinline fn hooked_android_dlopen_ext(filename: ?[*:0]const u8, flags: c_int, info: ?*const anyopaque) callconv(.c) ?*anyopaque {
    const handle = loader_android_dlopen_ext.?(filename, flags, info, @ptrFromInt(@returnAddress()));
    loaded(filename, handle);
    return handle;
}

var real_swap: ?*const fn (?*anyopaque, ?*anyopaque) callconv(.c) c_uint = null;
var real_destroy: ?*const fn (?*anyopaque, ?*anyopaque) callconv(.c) c_uint = null;

// on unity's render thread, its context current: a frame gets the chart's effects right before it's shown
fn hooked_swap(display: ?*anyopaque, surface: ?*anyopaque) callconv(.c) c_uint {
    gles.draw_effects(display, surface);
    return real_swap.?(display, surface);
}

fn hooked_destroy(display: ?*anyopaque, context: ?*anyopaque) callconv(.c) c_uint {
    gles.lost_context(context);
    return real_destroy.?(display, context);
}

const Import = struct {
    symbol: [:0]const u8,
    address: ?*anyopaque = null,
};

// dlsym can't see the linker's __loader_* functions from an app, but libdl imports them: read its
// already bound GOT entries (bionic binds at load and doesn't relocate .dynamic)
fn find_import(info: *std.c.dl_phdr_info, _: usize, data: ?*anyopaque) callconv(.c) c_int {
    const import: *Import = @ptrCast(@alignCast(data));
    const name = info.name orelse return 0;
    if (!std.mem.endsWith(u8, std.mem.span(name), "/libdl.so")) return 0;
    var dynamic: ?[*]const elf.Dyn = null;
    var symbols: ?[*]const elf.ElfN.Sym = null;
    var relocations: ?[*]const elf.ElfN.Rela = null;
    var strings: ?[*:0]const u8 = null;
    var size: usize = 0;
    for (info.phdr[0..info.phnum]) |phdr|
        if (phdr.type == .DYNAMIC) {
            dynamic = @ptrFromInt(info.addr + phdr.vaddr);
        };
    if (dynamic) |entries| {
        var d = entries;
        while (d[0].d_tag != elf.DT_NULL) : (d += 1) {
            const at = info.addr + d[0].d_val;
            switch (d[0].d_tag) {
                elf.DT_SYMTAB => symbols = @ptrFromInt(at),
                elf.DT_STRTAB => strings = @ptrFromInt(at),
                elf.DT_JMPREL => relocations = @ptrFromInt(at),
                elf.DT_PLTRELSZ => size = d[0].d_val,
                else => {},
            }
        }
    }
    const syms = symbols orelse return 0;
    const strs = strings orelse return 0;
    const relas = relocations orelse return 0;
    for (relas[0 .. size / @sizeOf(elf.ElfN.Rela)]) |rela|
        if (strcmp(strs + syms[rela.info.sym].name, import.symbol) == 0) {
            import.address = @as(*const ?*anyopaque, @ptrFromInt(info.addr + rela.offset)).*;
            return 1;
        };
    return 0;
}

fn libdl_import(symbol: [:0]const u8) ?*anyopaque {
    var import: Import = .{ .symbol = symbol };
    _ = std.c.dl_iterate_phdr(find_import, &import);
    return import.address;
}

pub fn boot_platform(root: [*]u8, size: usize) void {
    var package: [256]u8 = @splat(0);
    const default = "sh.molly.phigrosplusplus";
    @memcpy(package[0..default.len], default);
    if (std.c.fopen("/proc/self/cmdline", "r")) |f| {
        package[std.c.fread(&package, 1, package.len - 1, f)] = 0;
        _ = std.c.fclose(f);
    }
    const process = strchr(@ptrCast(&package), ':');
    if (process) |name| name[0] = 0;
    _ = snprintf(root, size, "/sdcard/Android/data/%s/files/phigros++", &package);
    // another process of the app would start the log again
    if (process == null) open_log(@ptrCast(root));
    loader_dlopen = @ptrCast(@alignCast(libdl_import("__loader_dlopen")));
    loader_android_dlopen_ext = @ptrCast(@alignCast(libdl_import("__loader_android_dlopen_ext")));
    if (loader_dlopen == null or loader_android_dlopen_ext == null or
        DobbyHook(std.c.dlsym(null, "dlopen"), &hooked_dlopen, null) != 0 or
        DobbyHook(std.c.dlsym(null, "android_dlopen_ext"), &hooked_android_dlopen_ext, null) != 0)
        std.log.err("couldn't hook dlopen, Phigros++ is off", .{});
    // the swap hook draws, so it goes in only with the one that tells it a context is gone
    if (DobbyHook(@ptrCast(&eglDestroyContext), &hooked_destroy, @ptrCast(&real_destroy)) != 0 or
        DobbyHook(@ptrCast(&eglSwapBuffers), &hooked_swap, @ptrCast(&real_swap)) != 0)
        std.log.err("couldn't hook eglSwapBuffers, charts' effects won't show", .{});
}

/// whether adb said this is a developer's device (scripts/push.sh and mod.mjs), until it restarts: no app can
pub fn developing() bool {
    var value: [92]u8 = undefined; // PROP_VALUE_MAX
    return __system_property_get("debug.phigrospp.dev", &value) > 0;
}

// the android helpers are in lua, through jni (phigrospp/lua/android.lua), but for charts' effects
pub fn open_platform(L: ?*State) void {
    open_effects(L);
    open_discord(L);
}

pub fn hook_code(code: ?*anyopaque, replace: ?*anyopaque, original: ?*?*anyopaque) c_int {
    return if (phigrospp.long_enough(code)) DobbyHook(code, replace, original) else -1;
}

// hooks take effect as soon as dobby writes them
pub fn flush_code() void {}
