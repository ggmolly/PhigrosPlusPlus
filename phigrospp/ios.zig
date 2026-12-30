//! ios: scripts/ipa.ts makes UnityFramework load phigros++, so it runs before il2cpp starts, and prepares the
//! methods it may hook as ios forbids writing code. other methods need JIT (StikDebug, AltStore...) and dobby
const std = @import("std");
const c = @import("coo").api.c;
const State = c.lua_State;

extern fn DobbyHook(address: ?*const anyopaque, replace: ?*const anyopaque, original: ?*?*anyopaque) c_int;
extern fn snprintf(buffer: [*]u8, size: usize, format: [*:0]const u8, ...) c_int;
extern fn csops(pid: c_int, ops: c_uint, useraddr: ?*anyopaque, usersize: usize) c_int;
extern fn vm_remap(target: u32, address: *usize, size: usize, mask: usize, flags: c_int, source: u32, source_address: usize, copy: c_int, current: *c_int, max: *c_int, inheritance: c_uint) c_int;
extern fn vm_protect(task: u32, address: usize, size: usize, set_maximum: c_int, protection: c_int) c_int;
extern fn vm_deallocate(task: u32, address: usize, size: usize) c_int;
extern fn sys_icache_invalidate(start: *anyopaque, size: usize) void;
extern fn objc_getClass(name: [*:0]const u8) ?*anyopaque;
extern fn sel_registerName(name: [*:0]const u8) ?*anyopaque;
extern fn objc_msgSend() void;
extern fn UIImageJPEGRepresentation(image: ?*anyopaque, quality: f64) ?*anyopaque;
extern fn SecItemCopyMatching(query: ?*anyopaque, result: *?*anyopaque) c_int;
extern fn SecItemAdd(attributes: ?*anyopaque, result: ?*?*anyopaque) c_int;
extern fn arc4random_buf(buffer: [*]u8, size: usize) void;
extern fn CFRelease(object: ?*anyopaque) void;
extern fn CFStringCreateWithCString(allocator: ?*anyopaque, text: [*:0]const u8, encoding: u32) ?*anyopaque;
extern fn CFStringGetCString(string: ?*anyopaque, buffer: [*]u8, size: isize, encoding: u32) u8;
extern fn CFURLGetString(url: ?*anyopaque) ?*anyopaque;
extern fn CFDictionaryGetValue(dictionary: ?*anyopaque, key: ?*anyopaque) ?*anyopaque;
extern fn CFBundleGetMainBundle() ?*anyopaque;
extern fn CFBundleGetValueForInfoDictionaryKey(bundle: ?*anyopaque, key: ?*anyopaque) ?*anyopaque;
extern fn l_prompt(L: ?*State) callconv(.c) c_int; // prompt.m
extern fn l_prompted(L: ?*State) callconv(.c) c_int;
extern fn CFNotificationCenterGetLocalCenter() ?*anyopaque;
extern fn CFNotificationCenterAddObserver(center: ?*anyopaque, observer: ?*anyopaque, callback: *const fn (?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(.c) void, name: ?*anyopaque, object: ?*anyopaque, suspension: isize) void;
extern const kSecClass: ?*anyopaque;
extern const kSecClassGenericPassword: ?*anyopaque;
extern const kSecAttrService: ?*anyopaque;
extern const kSecAttrAccount: ?*anyopaque;
extern const kSecAttrAccessible: ?*anyopaque;
extern const kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly: ?*anyopaque;
extern const kSecValueData: ?*anyopaque;
extern const kSecReturnData: ?*anyopaque;
extern const kCFBooleanTrue: ?*anyopaque;
const phigrospp = @import("phigrospp.zig");
const found_il2cpp = phigrospp.found_il2cpp;
const open_effects = @import("effects.zig").open_effects;
const open_discord = @import("discord.zig").open_discord;
const swizzle_present = @import("metal.zig").swizzle_present;
const open_log = @import("root").open_log;

const CS_OPS_STATUS = 0;
const CS_DEBUGGED = 0x10000000;
// CFString.h
const kCFStringEncodingUTF8 = 0x08000100;
// sys/sysctl.h, mach/vm_statistics.h, mach/vm_prot.h and stdio.h of the ios sdk
const CTL_KERN = 1;
const KERN_PROC = 14;
const KERN_PROC_PID = 1;
const P_TRACED = 0x800;
const VM_FLAGS_ANYWHERE = 1;
const VM_INHERIT_NONE = 2;
const VM_PROT_READ = 1;
const VM_PROT_WRITE = 2;
const RTLD_DEFAULT = @import("metal.zig").RTLD_DEFAULT;

const PAGE: usize = 16384;

// since ios 26 code the app wrote only runs in pages a debugger wrote in once. so with a debugger attached, writes
// wait in a queue until flush_code() has it write in their new pages, all in one stop
var attached = false;
var written_pages: ?[*]usize = null;
var written_count: usize = 0;
const Write = extern struct {
    to: [*]u8,
    bytes: [*]u8,
    size: u32,
};
var queue: ?[*]Write = null;
var queued: usize = 0;

fn written(page: usize) bool {
    const pages = written_pages orelse return false;
    for (pages[0..written_count]) |at|
        if (at == page) return true;
    return false;
}

// through a second, writable mapping of the page, as code pages can't be made writable
fn write_code(code: [*]u8, data: [*]const u8, length: usize) void {
    const task = std.c.mach_task_self();
    var to = code;
    var bytes = data;
    var size = length;
    while (size != 0) {
        const page = @intFromPtr(to) & ~(PAGE - 1);
        var alias: usize = 0;
        const part = @min(size, page + PAGE - @intFromPtr(to));
        var current: c_int = undefined;
        var max: c_int = undefined;
        if (vm_remap(task, &alias, PAGE, 0, VM_FLAGS_ANYWHERE, task, page, 0, &current, &max, VM_INHERIT_NONE) != 0 or
            vm_protect(task, alias, PAGE, 0, VM_PROT_READ | VM_PROT_WRITE) != 0)
        {
            std.log.err("couldn't write code at 0x{x}", .{@intFromPtr(to)});
            return;
        }
        @memcpy(@as([*]u8, @ptrFromInt(alias + (@intFromPtr(to) - page)))[0..part], bytes[0..part]);
        _ = vm_deallocate(task, alias, PAGE);
        sys_icache_invalidate(to, part);
        to += part;
        bytes += part;
        size -= part;
    }
}

// replaces dobby's own, whose way of writing code ios 26 refuses
export fn DobbyCodePatch(address: *anyopaque, buffer: [*]u8, size: u32) c_int {
    const to: [*]u8 = @ptrCast(address);
    const first = @intFromPtr(to) & ~(PAGE - 1);
    const last = (@intFromPtr(to) + size -% 1) & ~(PAGE - 1);
    if (!attached or (queued == 0 and written(first) and written(last))) {
        write_code(to, buffer, size);
        return 0;
    }
    queue = @ptrCast(@alignCast(std.c.realloc(queue, (queued + 1) * @sizeOf(Write)) orelse return -1));
    const bytes: [*]u8 = @ptrCast(std.c.malloc(size) orelse return -1);
    @memcpy(bytes[0..size], buffer[0..size]);
    queue.?[queued] = .{ .to = to, .bytes = bytes, .size = size };
    queued += 1;
    return 0;
}

// the hooks scripts/ipa.ts wrote need no JIT: such a method starts with "b stub", and the stub
// (adrp x16 / ldr x16 / cbz x16 / br x16) jumps to its slot's address or, while it's 0, runs the method
var jit = false;

fn stub_of(code: [*]const u32) ?[*]const u32 {
    if (code[0] & 0xFC000000 != 0x14000000) return null;
    const offset: isize = @as(i32, @bitCast(code[0] << 6)) >> 6;
    const stub: [*]const u32 = @ptrFromInt(@intFromPtr(code) +% @as(usize, @bitCast(offset * 4)));
    return if (stub[0] & 0x9F00001F == 0x90000010 and stub[1] & 0xFFC003FF == 0xF9400210 and stub[2] == 0xB4000050 and
        stub[3] == 0xD61F0200) stub else null;
}

pub fn hook_code(code: ?*anyopaque, replace: ?*anyopaque, original: ?*?*anyopaque) c_int {
    const stub = stub_of(@ptrCast(@alignCast(code.?))) orelse
        return if (jit and phigrospp.long_enough(code)) DobbyHook(code, replace, original) else -1;
    const page: u64 = (stub[0] >> 29 & 3) | (stub[0] >> 5 & 0x7FFFF) << 2;
    const slot = (@intFromPtr(stub) & ~@as(usize, 0xFFF)) +% @as(usize, @bitCast(@as(i64, @bitCast(page << 43)) >> 31)) +%
        (stub[1] >> 10 & 0xFFF) * 8;
    if (original) |at| at.* = @ptrCast(@constCast(stub + 4));
    @as(*?*anyopaque, @ptrFromInt(slot)).* = replace;
    return 0;
}

// sys/sysctl.h's kinfo_proc, of which only kp_proc.p_flag is read
const kinfo_proc = extern struct {
    head: [32]u8 align(8),
    p_flag: c_int,
    tail: [612]u8,
};

fn traced() bool {
    var info = std.mem.zeroes(kinfo_proc);
    var size: usize = @sizeOf(kinfo_proc);
    const name = [_]c_int{ CTL_KERN, KERN_PROC, KERN_PROC_PID, std.c.getpid() };
    return std.c.sysctl(&name, 4, &info, &size, null, 0) == 0 and info.p_flag & P_TRACED != 0;
}

// the writes waiting are lost, as when the debugger left
fn drop() void {
    for (queue.?[0..queued]) |write| std.c.free(write.bytes);
    queued = 0;
}

pub fn flush_code() void {
    if (queued == 0) return;
    // the debugger can leave once the game started: hooks in new pages then wait for the next launch
    if (!traced()) {
        std.log.err("the debugger left, {d} code writes wait for the next launch", .{queued});
        return drop();
    }
    // {page, its first 8 bytes} for jit.py to write back as they are
    const table: [*][2]u64 = @ptrCast(@alignCast(std.c.malloc(2 * queued * @sizeOf([2]u64)) orelse return drop()));
    written_pages = @ptrCast(@alignCast(std.c.realloc(written_pages, (written_count + 2 * queued) * @sizeOf(usize)) orelse {
        std.c.free(table);
        return drop();
    }));
    var count: usize = 0;
    for (queue.?[0..queued]) |write| {
        const pages = [_]usize{ @intFromPtr(write.to) & ~(PAGE - 1), (@intFromPtr(write.to) + write.size -% 1) & ~(PAGE - 1) };
        for (pages) |page| {
            if (written(page)) continue;
            written_pages.?[written_count] = page;
            written_count += 1;
            table[count] = .{ page, @as(*const u64, @ptrFromInt(page)).* };
            count += 1;
        }
    }
    asm volatile ("brk #0xf00d"
        :
        : [x0] "{x0}" (table),
          [x1] "{x1}" (count),
        : .{ .memory = true });
    for (queue.?[0..queued]) |write| {
        write_code(write.to, write.bytes, write.size);
        std.c.free(write.bytes);
    }
    queued = 0;
    std.c.free(table);
}

var link: [1024]u8 = undefined;
var linked = false;

// TapTap's and discord's links come through the same notification
fn on_open_url(_: ?*anyopaque, key: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, info: ?*anyopaque) callconv(.c) void {
    var url: [link.len]u8 = undefined;
    if (CFStringGetCString(CFURLGetString(CFDictionaryGetValue(info, key)), &url, url.len, kCFStringEncodingUTF8) == 0 or
        !std.mem.startsWith(u8, &url, "phigrospp://")) return;
    link = url;
    linked = true;
}

// unity posts it on the main thread, before its first frame when the link starts the game: long before lua runs
fn watch_links() void {
    const name = CFStringCreateWithCString(null, "kUnityOnOpenURL", kCFStringEncodingUTF8);
    const key = CFStringCreateWithCString(null, "url", kCFStringEncodingUTF8);
    CFNotificationCenterAddObserver(CFNotificationCenterGetLocalCenter(), key, &on_open_url, name, null, 0);
}

pub fn boot_platform(root: [*]u8, size: usize) void {
    _ = snprintf(root, size, "%s/Documents/phigros++", std.c.getenv("HOME"));
    open_log(@ptrCast(root));
    watch_links();
    var flags: u32 = 0;
    _ = csops(std.c.getpid(), CS_OPS_STATUS, &flags, @sizeOf(u32));
    attached = traced();
    var version: [32]u8 = @splat(0);
    var length: usize = version.len;
    _ = std.c.sysctlbyname("kern.osproductversion", &version, &length, null, 0);
    jit = flags & CS_DEBUGGED != 0 and (attached or std.c.atoi(@ptrCast(&version)) < 26);
    found_il2cpp(RTLD_DEFAULT);
}

fn send(comptime T: type) T {
    return @ptrCast(&objc_msgSend);
}

// thermal() -> NSProcessInfo's thermal state on android's scale (0 none, 1 light, 3 severe, 4 critical)
fn l_thermal(L: ?*State) callconv(.c) c_int {
    const android = [_]c.lua_Integer{ 0, 1, 3, 4 };
    const info = send(*const fn (?*anyopaque, ?*anyopaque) callconv(.c) ?*anyopaque)(objc_getClass("NSProcessInfo"), sel_registerName("processInfo"));
    const state = send(*const fn (?*anyopaque, ?*anyopaque) callconv(.c) c_long)(info, sel_registerName("thermalState"));
    c.lua_pushinteger(L, android[@intCast(state & 3)]);
    return 1;
}

// opened() -> the phigrospp:// link the app was opened with or brought back by, given once
fn l_opened(L: ?*State) callconv(.c) c_int {
    if (!linked) return 0;
    linked = false;
    _ = c.lua_pushstring(L, &link);
    return 1;
}

// refreshRate() -> the screen's top rate (Hz), unity's Screen.currentResolution is stripped on ios
fn l_refresh_rate(L: ?*State) callconv(.c) c_int {
    const screen = send(*const fn (?*anyopaque, ?*anyopaque) callconv(.c) ?*anyopaque)(objc_getClass("UIScreen"), sel_registerName("mainScreen"));
    c.lua_pushinteger(L, send(*const fn (?*anyopaque, ?*anyopaque) callconv(.c) c_long)(screen, sel_registerName("maximumFramesPerSecond")));
    return 1;
}

// webp(bytes) -> a jpg of an image UIKit reads and unity doesn't (a webp), nothing when it can't read it either
fn l_webp(L: ?*State) callconv(.c) c_int {
    var size: usize = undefined;
    const bytes = c.luaL_checklstring(L, 1, &size);
    const data = send(*const fn (?*anyopaque, ?*anyopaque, ?*const anyopaque, c_ulong) callconv(.c) ?*anyopaque)(
        objc_getClass("NSData"),
        sel_registerName("dataWithBytes:length:"),
        bytes,
        size,
    );
    const image = send(*const fn (?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(.c) ?*anyopaque)(objc_getClass("UIImage"), sel_registerName("imageWithData:"), data);
    const jpg = if (image != null) UIImageJPEGRepresentation(image, 0.9) else null;
    if (jpg == null) return 0;
    _ = c.lua_pushlstring(
        L,
        send(*const fn (?*anyopaque, ?*anyopaque) callconv(.c) [*c]const u8)(jpg, sel_registerName("bytes")),
        send(*const fn (?*anyopaque, ?*anyopaque) callconv(.c) c_ulong)(jpg, sel_registerName("length")),
    );
    return 1;
}

// deviceId() -> 16 random bytes made once and kept in the keychain, which outlives the app. nothing when it's locked
fn l_device_id(L: ?*State) callconv(.c) c_int {
    const object = send(*const fn (?*anyopaque, ?*anyopaque) callconv(.c) ?*anyopaque);
    const set = send(*const fn (?*anyopaque, ?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(.c) void);
    const string = send(*const fn (?*anyopaque, ?*anyopaque, [*:0]const u8) callconv(.c) ?*anyopaque);
    const NSString = objc_getClass("NSString");
    const with = sel_registerName("stringWithUTF8String:");
    const put = sel_registerName("setObject:forKey:");
    const item = object(objc_getClass("NSMutableDictionary"), sel_registerName("dictionary"));
    set(item, put, kSecClassGenericPassword, kSecClass);
    set(item, put, string(NSString, with, "phigros++"), kSecAttrService);
    set(item, put, string(NSString, with, "device"), kSecAttrAccount);
    set(item, put, kCFBooleanTrue, kSecReturnData);
    var found: ?*anyopaque = null;
    if (SecItemCopyMatching(item, &found) == 0) {
        _ = c.lua_pushlstring(
            L,
            send(*const fn (?*anyopaque, ?*anyopaque) callconv(.c) [*c]const u8)(found, sel_registerName("bytes")),
            send(*const fn (?*anyopaque, ?*anyopaque) callconv(.c) c_ulong)(found, sel_registerName("length")),
        );
        CFRelease(found);
        return 1;
    }
    var id: [16]u8 = undefined;
    arc4random_buf(&id, id.len);
    const data = send(*const fn (?*anyopaque, ?*anyopaque, ?*const anyopaque, c_ulong) callconv(.c) ?*anyopaque)(
        objc_getClass("NSData"),
        sel_registerName("dataWithBytes:length:"),
        &id,
        id.len,
    );
    send(*const fn (?*anyopaque, ?*anyopaque, ?*anyopaque) callconv(.c) void)(item, sel_registerName("removeObjectForKey:"), kSecReturnData);
    set(item, put, data, kSecValueData);
    // ThisDeviceOnly keeps a restored backup from copying the id to another phone
    set(item, put, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, kSecAttrAccessible);
    if (SecItemAdd(item, null) != 0) return 0;
    _ = c.lua_pushlstring(L, &id, id.len);
    return 1;
}

/// whether the app is a developer's: `make ipa` says so in its Info.plist, phigros.tools never does
pub fn developing() bool {
    const key = CFStringCreateWithCString(null, "PhigrosppDev", kCFStringEncodingUTF8);
    defer CFRelease(key);
    return CFBundleGetValueForInfoDictionaryKey(CFBundleGetMainBundle(), key) != null;
}

pub fn open_platform(L: ?*State) void {
    open_effects(L);
    open_discord(L);
    swizzle_present();
    c.lua_pushcclosure(L, l_thermal, 0);
    c.lua_setfield(L, -2, "thermal");
    c.lua_pushcclosure(L, l_opened, 0);
    c.lua_setfield(L, -2, "opened");
    c.lua_pushcclosure(L, l_refresh_rate, 0);
    c.lua_setfield(L, -2, "refreshRate");
    c.lua_pushcclosure(L, l_webp, 0);
    c.lua_setfield(L, -2, "webp");
    c.lua_pushcclosure(L, l_device_id, 0);
    c.lua_setfield(L, -2, "deviceId");
    c.lua_pushcclosure(L, l_prompt, 0);
    c.lua_setfield(L, -2, "prompt");
    c.lua_pushcclosure(L, l_prompted, 0);
    c.lua_setfield(L, -2, "prompted");
}
