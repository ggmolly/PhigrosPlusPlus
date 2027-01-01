//! phigros++: lua 5.4 mod host for Phigros, loaded with the game (android.zig and ios.zig tell how)
//! found_il2cpp() waits for il2cpp_init, start() hooks a per-frame method, mods run in tick() on the main thread
const std = @import("std");
const builtin = @import("builtin");
const config = @import("config");
const coo = @import("coo");
const api = coo.api;
const c = api.c;
const say = @import("root").say;
const State = api.State;
const P = ?*anyopaque;
const ios = builtin.os.tag == .ios;

const PLATFORM = if (ios) "ios" else "android";
const THUNKS = config.thunks;

const open_sync = @import("sync.zig").open_sync;
const open_media = @import("media.zig").open_media;
const open_gif = @import("gif.zig").open_gif;
const samuelle = @import("samuelle/samuelle.zig");
const native = @import("native.zig");
const bundle_zig = @import("bundle.zig");
const Bundle = bundle_zig.Bundle;
const open_bundle = bundle_zig.open_bundle;
const next_file = bundle_zig.next_file;
// what differs by platform: finding il2cpp, hooking code and the platform's own lua functions
const platform = if (ios) @import("ios.zig") else @import("android.zig");
const boot_platform = platform.boot_platform;
const open_platform = platform.open_platform;
const hook_code = platform.hook_code;
const flush_code = platform.flush_code;
const developing = platform.developing;

extern fn snprintf(buffer: [*]u8, size: usize, format: [*:0]const u8, ...) c_int;
extern fn sleep(seconds: c_uint) c_uint;
extern fn strstr(text: [*:0]const u8, part: [*:0]const u8) ?[*:0]const u8;
extern fn pthread_mutexattr_init(attr: *MutexAttr) c_int;
extern fn pthread_mutexattr_settype(attr: *MutexAttr, kind: c_int) c_int;
extern fn pthread_mutex_init(mutex: *std.c.pthread_mutex_t, attr: *const MutexAttr) c_int;
// pthread_mutexattr_t is a long on android, 16 bytes on ios
const MutexAttr = extern struct { data: [16]u8 align(8) };
const PTHREAD_MUTEX_RECURSIVE: c_int = if (ios) 2 else 1;

// struct stat: std.c has it for ios only, this is bionic's on arm64
const Stat = if (ios) std.c.Stat else extern struct {
    dev: u64,
    ino: u64,
    mode: u32,
    nlink: u32,
    uid: u32,
    gid: u32,
    rdev: u64,
    pad1: u64,
    size: i64,
    blksize: i32,
    pad2: i32,
    blocks: i64,
    atim: std.c.timespec,
    mtim: std.c.timespec,
    ctim: std.c.timespec,
    unused: [2]u32,
};
extern fn stat(path: [*:0]const u8, buf: *Stat) c_int;

// the il2cpp functions, found by name once il2cpp_init ran
const Il2cpp = extern struct {
    domain_get: *const fn () callconv(.c) P,
    get_corlib: *const fn () callconv(.c) P,
    thread_attach: *const fn (P) callconv(.c) P,
    thread_current: *const fn () callconv(.c) P,
    thread_detach: *const fn (P) callconv(.c) void,
    domain_get_assemblies: *const fn (P, *usize) callconv(.c) [*]P,
    assembly_get_image: *const fn (P) callconv(.c) P,
    image_get_class_count: *const fn (P) callconv(.c) usize,
    image_get_class: *const fn (P, usize) callconv(.c) P,
    class_from_name: *const fn (P, [*:0]const u8, [*:0]const u8) callconv(.c) P,
    class_get_method_from_name: *const fn (P, [*:0]const u8, c_int) callconv(.c) P,
    class_get_name: *const fn (P) callconv(.c) [*c]const u8,
    class_get_namespace: *const fn (P) callconv(.c) [*c]const u8,
    class_get_declaring_type: *const fn (P) callconv(.c) P,
    class_get_parent: *const fn (P) callconv(.c) P,
    class_get_methods: *const fn (P, *P) callconv(.c) P,
    class_get_fields: *const fn (P, *P) callconv(.c) P,
    class_get_type: *const fn (P) callconv(.c) P,
    class_from_type: *const fn (P) callconv(.c) P,
    class_is_valuetype: *const fn (P) callconv(.c) bool,
    class_is_enum: *const fn (P) callconv(.c) bool,
    class_enum_basetype: *const fn (P) callconv(.c) P,
    class_has_attribute: *const fn (P, P) callconv(.c) bool,
    class_value_size: *const fn (P, ?*u32) callconv(.c) i32,
    class_get_element_class: *const fn (P) callconv(.c) P,
    class_is_assignable_from: *const fn (P, P) callconv(.c) bool,
    array_element_size: *const fn (P) callconv(.c) c_int,
    type_get_type: *const fn (P) callconv(.c) c_int,
    type_get_name: *const fn (P) callconv(.c) [*c]u8,
    type_is_byref: *const fn (P) callconv(.c) bool,
    type_get_object: *const fn (P) callconv(.c) P,
    method_get_name: *const fn (P) callconv(.c) [*c]const u8,
    method_get_param_count: *const fn (P) callconv(.c) u32,
    method_get_param: *const fn (P, u32) callconv(.c) P,
    method_get_param_name: *const fn (P, u32) callconv(.c) [*c]const u8,
    method_get_return_type: *const fn (P) callconv(.c) P,
    method_get_flags: *const fn (P, ?*u32) callconv(.c) u32,
    method_get_class: *const fn (P) callconv(.c) P,
    field_get_name: *const fn (P) callconv(.c) [*c]const u8,
    field_get_offset: *const fn (P) callconv(.c) usize,
    field_get_type: *const fn (P) callconv(.c) P,
    field_get_flags: *const fn (P) callconv(.c) c_int,
    field_get_parent: *const fn (P) callconv(.c) P,
    field_static_get_value: *const fn (P, P) callconv(.c) void,
    field_static_set_value: *const fn (P, P) callconv(.c) void,
    object_new: *const fn (P) callconv(.c) P,
    array_new: *const fn (P, usize) callconv(.c) P,
    object_get_class: *const fn (P) callconv(.c) P,
    object_unbox: *const fn (P) callconv(.c) P,
    object_get_virtual_method: *const fn (P, P) callconv(.c) P,
    runtime_invoke: *const fn (P, P, [*]P, *P) callconv(.c) P,
    runtime_class_init: *const fn (P) callconv(.c) void,
    string_new_len: *const fn ([*]const u8, u32) callconv(.c) P,
    gchandle_new: *const fn (P, bool) callconv(.c) usize,
    gchandle_free: *const fn (usize) callconv(.c) void,
    format_exception: *const fn (P, [*]u8, c_int) callconv(.c) void,
    gc_wbarrier_set_field: *const fn (P, P, P) callconv(.c) void,
    free: *const fn (P) callconv(.c) void,
};
const IL2CPP_NAMES = names: {
    const fields = @typeInfo(Il2cpp).@"struct".field_names;
    var all: [fields.len][*:0]const u8 = undefined;
    for (fields, &all) |field, *name| name.* = "il2cpp_" ++ field;
    break :names all;
};
var il2cpp: Il2cpp = undefined;

// Il2CppTypeEnum
const T = struct {
    const VOID = 0x01;
    const BOOLEAN = 0x02;
    const CHAR = 0x03;
    const I1 = 0x04;
    const U1 = 0x05;
    const I2 = 0x06;
    const U2 = 0x07;
    const I4 = 0x08;
    const U4 = 0x09;
    const I8 = 0x0a;
    const U8 = 0x0b;
    const R4 = 0x0c;
    const R8 = 0x0d;
    const STRING = 0x0e;
    const PTR = 0x0f;
    const VALUETYPE = 0x11;
    const CLASS = 0x12;
    const VAR = 0x13;
    const ARRAY = 0x14;
    const GENERICINST = 0x15;
    const I = 0x18;
    const U = 0x19;
    const FNPTR = 0x1b;
    const OBJECT = 0x1c;
    const SZARRAY = 0x1d;
    const MVAR = 0x1e;
};
const ATTR_ACCESS = 0x0007;
const ATTR_PUBLIC = 0x0006;
const ATTR_STATIC = 0x0010;
const ATTR_LITERAL = 0x0040;
const METHOD_VIRTUAL = 0x0040;
const MAX_ERRORS = 10; // a hook or event handler failing this many times gets disabled
const HEADER = 0x10; // sizeof(Il2CppObject)
const ARRAY_LENGTH = 0x18;
const ARRAY_DATA = 0x20;
const STRING_LENGTH = 0x10;
const STRING_CHARS = 0x14;

// zeroed stack memory: the il2cpp GC scans stacks, so object pointers kept here stay alive. the c took each value
// with alloca, here a call's values share this buffer and a call needing more is refused
const SCRATCH = 4096;
const Scratch = struct {
    bytes: [SCRATCH]u8 align(16) = undefined,
    used: usize = 0,

    fn take(s: *Scratch, L: ?*State, size: usize) [*]u8 {
        if (size > SCRATCH - s.used) fail(L, "values too large for the stack", .{});
        const n = @min(std.mem.alignForward(usize, @max(size, 8), 16), SCRATCH - s.used);
        const p = s.bytes[s.used..][0..n];
        @memset(p, 0);
        s.used += n;
        return p.ptr;
    }
};

// the instance fields of a class, static ones skipped
const Fields = struct {
    klass: P,
    iter: P = null,

    fn next(f: *Fields) P {
        while (il2cpp.class_get_fields(f.klass, &f.iter)) |field| {
            if (il2cpp.field_get_flags(field) & ATTR_STATIC == 0) return field;
        }
        return null;
    }
};

var domain: P = null;
var string_class: P = null;
var flags_class: P = null;
var single_class: P = null;
var il2cpp_handle: P = null;
var lock: std.c.pthread_mutex_t = .{};
var state: ?*State = null;
var root: [512]u8 = @splat(0);
var load_pending: std.atomic.Value(bool) = .init(false);
// bumped on each reload so calls that started under the old lua state are ignored
var generation: u32 = 1;
var busy: f64 = 0; // seconds spent holding the lock (lua and the bridge), for phigrospp.busy()
var started: f64 = 0;
var depth: c_int = 0;

fn seconds() f64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(f64, @floatFromInt(ts.sec)) + @as(f64, @floatFromInt(ts.nsec)) / 1e9;
}

// a hooked method lua calls runs inside the outer call, only the outer one is counted
fn enter_busy() void {
    depth += 1;
    if (depth == 1) started = seconds();
}
fn leave_busy() void {
    depth -= 1;
    if (depth == 0) busy += seconds() - started;
}

// whether this thread is attached, as a thread's key since zig's threadlocal needs the elf tls api 24 lacks
var attached: std.c.pthread_key_t = undefined;
fn ensure_attached() void {
    if (std.c.pthread_getspecific(attached) != null) return;
    if (il2cpp.thread_current() == null) _ = il2cpp.thread_attach(domain);
    _ = std.c.pthread_setspecific(attached, @ptrFromInt(1));
}

// raises a lua error, the c's luaL_error
fn fail(L: ?*State, comptime format: [*:0]const u8, args: anytype) noreturn {
    _ = @call(.auto, c.luaL_error, .{ L, format } ++ args);
    unreachable;
}

fn at(p: P) [*]u8 {
    return @ptrCast(p.?);
}
fn get(comptime V: type, p: [*]const u8) V {
    return std.mem.bytesToValue(V, p[0..@sizeOf(V)]);
}
fn put(comptime V: type, p: [*]u8, value: V) void {
    p[0..@sizeOf(V)].* = std.mem.toBytes(value);
}

const OBJECT_MT = "il2cpp.Object";
// weak table: object address -> its userdata, so one object always gives the same userdata
var cache_key: u8 = 0;

const Object = extern struct {
    obj: P,
    handle: usize, // the il2cpp GC doesn't scan the lua heap
};

// the class of `type` if it's a struct or an enum, else null
fn value_class(ty: P) P {
    const kind = il2cpp.type_get_type(ty);
    if (kind != T.VALUETYPE and kind != T.GENERICINST) return null;
    const klass = il2cpp.class_from_type(ty);
    return if (il2cpp.class_is_valuetype(klass)) klass else null;
}

fn is_ref(ty: P) bool {
    return switch (il2cpp.type_get_type(ty)) {
        T.STRING, T.CLASS, T.OBJECT, T.SZARRAY, T.ARRAY, T.VAR, T.MVAR => true,
        T.GENERICINST => value_class(ty) == null,
        else => false,
    };
}

fn type_size(ty: P) usize {
    switch (il2cpp.type_get_type(ty)) {
        T.BOOLEAN, T.I1, T.U1 => return 1,
        T.CHAR, T.I2, T.U2 => return 2,
        T.I4, T.U4, T.R4 => return 4,
        else => {},
    }
    const klass = value_class(ty);
    return if (klass != null) @as(usize, @bitCast(@as(isize, il2cpp.class_value_size(klass, null)))) else 8;
}

// writes into a managed object, through the GC write barrier for references
fn store(owner: P, slot: [*]u8, ty: P, value: [*]const u8) void {
    if (is_ref(ty)) {
        il2cpp.gc_wbarrier_set_field(owner, slot, get(P, value));
    } else {
        const size = type_size(ty);
        @memcpy(slot[0..size], value[0..size]);
    }
}

// luaL_addchar, a macro zig can't translate
fn add_char(b: *c.luaL_Buffer, char: u8) void {
    if (b.n >= b.size) _ = c.luaL_prepbuffsize(b, 1);
    b.b[b.n] = char;
    b.n += 1;
}

// a code point as utf-8, lone surrogates too as lua's "%U" does, returns its length
fn utf8(cp: u32, out: [*]u8) usize {
    if (cp < 0x80) {
        out[0] = @intCast(cp);
        return 1;
    }
    const n: usize = if (cp < 0x800) 2 else if (cp < 0x10000) 3 else 4;
    // the first byte starts with n one bits, the others with 10, each byte then takes the next bits of cp
    out[0] = @truncate((@as(u32, 0xFF00) >> @intCast(n)) | (cp >> @intCast(6 * (n - 1))));
    for (1..n) |j| out[j] = @truncate(0x80 | ((cp >> @intCast(6 * (n - 1 - j))) & 0x3F));
    return n;
}

fn push_string(L: ?*State, s: [*]const u8) void {
    const n: usize = @intCast(get(i32, s + STRING_LENGTH));
    const chars = s + STRING_CHARS;
    var b: c.luaL_Buffer = undefined;
    const out = c.luaL_buffinitsize(L, &b, 3 * n); // a utf-16 unit takes 3 utf-8 bytes at most
    var length: usize = 0;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        var cp: u32 = get(u16, chars + 2 * i);
        if (cp >= 0xD800 and cp < 0xDC00 and i + 1 < n) {
            const low = get(u16, chars + 2 * (i + 1));
            if (low >= 0xDC00 and low < 0xE000) { // utf-16 surrogate pair
                i += 1;
                cp = 0x10000 + ((cp - 0xD800) << 10) + (low - 0xDC00);
            }
        }
        length += utf8(cp, out + length);
    }
    c.luaL_pushresultsize(&b, length);
}

fn new_userdata(L: ?*State, obj: P) void {
    const o: *Object = @ptrCast(@alignCast(c.lua_newuserdatauv(L, @sizeOf(Object), 0)));
    o.obj = obj;
    o.handle = il2cpp.gchandle_new(obj, false);
    c.luaL_setmetatable(L, OBJECT_MT);
}

fn push_object(L: ?*State, obj: P) void {
    if (obj == null) return c.lua_pushnil(L);
    if (il2cpp.object_get_class(obj) == string_class) return push_string(L, at(obj));
    _ = c.lua_rawgetp(L, c.LUA_REGISTRYINDEX, &cache_key);
    if (c.lua_rawgetp(L, -1, obj) != c.LUA_TUSERDATA) {
        c.lua_settop(L, -2);
        new_userdata(L, obj);
        c.lua_pushvalue(L, -1);
        c.lua_rawsetp(L, -3, obj);
    }
    c.lua_remove(L, -2);
}

fn to_ptr(L: ?*State, i: c_int) P {
    switch (c.lua_type(L, i)) {
        c.LUA_TNONE, c.LUA_TNIL => return null,
        c.LUA_TUSERDATA => if (c.luaL_testudata(L, i, OBJECT_MT)) |o| return @as(*Object, @ptrCast(@alignCast(o))).obj,
        c.LUA_TSTRING => {
            var n: usize = 0;
            const s = c.lua_tolstring(L, i, &n);
            return il2cpp.string_new_len(s, @truncate(n));
        },
        else => {},
    }
    fail(L, "expected an il2cpp object, got %s", .{c.luaL_typename(L, i)});
}

fn check_object(L: ?*State, i: c_int) P {
    const obj = to_ptr(L, i);
    if (obj == null) fail(L, "bad argument #%d (expected an il2cpp object, got nil)", .{i});
    return obj;
}

// the object at i where C# wants one of class `klass`: another one would be read and written as if it were
fn to_object(L: ?*State, i: c_int, klass: P) P {
    const obj = to_ptr(L, i);
    if (obj != null and !il2cpp.class_is_assignable_from(klass, il2cpp.object_get_class(obj)))
        fail(L, "expected a %s, got a %s", .{ il2cpp.class_get_name(klass), il2cpp.class_get_name(il2cpp.object_get_class(obj)) });
    return obj;
}

fn check_self(L: ?*State, i: c_int, klass: P) P {
    _ = check_object(L, i);
    return to_object(L, i, klass);
}

fn check_array(L: ?*State, i: c_int) P {
    const obj = check_object(L, i);
    if (il2cpp.type_get_type(il2cpp.class_get_type(il2cpp.object_get_class(obj))) != T.SZARRAY)
        fail(L, "bad argument #%d (expected an array)", .{i});
    return obj;
}

fn check_light(L: ?*State, i: c_int) P {
    c.luaL_checktype(L, i, c.LUA_TLIGHTUSERDATA);
    return c.lua_touserdata(L, i);
}

fn push_value(L: ?*State, ty: P, p: [*]const u8) void {
    switch (il2cpp.type_get_type(ty)) {
        T.VOID => return c.lua_pushnil(L),
        T.BOOLEAN => return c.lua_pushboolean(L, p[0]),
        T.I1 => return c.lua_pushinteger(L, get(i8, p)),
        T.U1 => return c.lua_pushinteger(L, p[0]),
        T.I2 => return c.lua_pushinteger(L, get(i16, p)),
        T.CHAR, T.U2 => return c.lua_pushinteger(L, get(u16, p)),
        T.I4 => return c.lua_pushinteger(L, get(i32, p)),
        T.U4 => return c.lua_pushinteger(L, get(u32, p)),
        T.I8, T.U8, T.I, T.U, T.PTR, T.FNPTR => return c.lua_pushinteger(L, get(i64, p)),
        T.R4 => return c.lua_pushnumber(L, get(f32, p)),
        T.R8 => return c.lua_pushnumber(L, get(f64, p)),
        else => {},
    }
    const klass = value_class(ty);
    if (klass == null) {
        push_object(L, get(P, p));
    } else if (il2cpp.class_is_enum(klass)) {
        push_value(L, il2cpp.class_enum_basetype(klass), p);
    } else {
        c.lua_createtable(L, 0, 4); // vectors, colors and quaternions, the most common structs, fit without growing
        var fields: Fields = .{ .klass = klass };
        while (fields.next()) |field| {
            push_value(L, il2cpp.field_get_type(field), p + il2cpp.field_get_offset(field) - HEADER);
            c.lua_setfield(L, -2, il2cpp.field_get_name(field));
        }
    }
}

fn to_int(L: ?*State, i: c_int) i64 {
    if (c.lua_isboolean(L, i)) return c.lua_toboolean(L, i);
    if (c.lua_islightuserdata(L, i)) return @bitCast(@intFromPtr(c.lua_touserdata(L, i)));
    return c.luaL_checkinteger(L, i);
}

fn plain_table(L: ?*State, i: c_int) bool {
    if (!c.lua_istable(L, i)) return false;
    if (c.lua_getmetatable(L, i) == 0) return true;
    c.lua_settop(L, -2);
    return false;
}

// a plain lua list passed where C# wants an array becomes a new array
fn to_array(L: ?*State, i: c_int, ty: P, s: *Scratch) P {
    const element = il2cpp.class_get_element_class(il2cpp.class_from_type(ty));
    const element_type = il2cpp.class_get_type(element);
    const size = type_size(element_type);
    const n = c.lua_rawlen(L, i);
    const array = il2cpp.array_new(element, n);
    const value = s.take(L, size);
    const mark = s.used;
    for (0..n) |j| {
        @memset(value[0..size], 0);
        _ = c.lua_rawgeti(L, i, @intCast(j + 1));
        to_value(L, -1, element_type, value, s);
        s.used = mark;
        c.lua_settop(L, -2);
        const slot = at(array) + ARRAY_DATA + j * @as(usize, @intCast(il2cpp.array_element_size(il2cpp.object_get_class(array))));
        store(array, slot, element_type, value);
    }
    return array;
}

// struct fields come by name ({x = 1}) or in declaration order ({1, 2}), missing ones stay 0
fn to_struct(L: ?*State, index: c_int, klass: P, p: [*]u8, s: *Scratch) void {
    const i = c.lua_absindex(L, index);
    if (c.luaL_testudata(L, i, OBJECT_MT) != null) {
        const size: usize = @intCast(il2cpp.class_value_size(klass, null));
        const obj = check_object(L, i);
        if (il2cpp.object_get_class(obj) != klass) fail(L, "expected a %s", .{il2cpp.class_get_name(klass)});
        @memcpy(p[0..size], at(il2cpp.object_unbox(obj))[0..size]);
        return;
    }
    if (!c.lua_istable(L, i)) fail(L, "expected a table for %s, got %s", .{ il2cpp.class_get_name(klass), c.luaL_typename(L, i) });
    var position: i64 = 0;
    var fields: Fields = .{ .klass = klass };
    while (fields.next()) |field| {
        position += 1;
        if (c.lua_getfield(L, i, il2cpp.field_get_name(field)) == c.LUA_TNIL) {
            c.lua_settop(L, -2);
            _ = c.lua_rawgeti(L, i, position);
        }
        if (!c.lua_isnil(L, -1))
            to_value(L, -1, il2cpp.field_get_type(field), p + il2cpp.field_get_offset(field) - HEADER, s);
        c.lua_settop(L, -2);
    }
}

// whether an enum names a value, or its bits for a [Flags] one: unity looks its tables up with enums it doesn't check.
// 0 is what a struct made without it holds
fn in_enum(klass: P, value: u64) bool {
    if (value == 0) return true;
    var bits: u64 = 0;
    var iter: P = null;
    while (il2cpp.class_get_fields(klass, &iter)) |field| {
        if (il2cpp.field_get_flags(field) & ATTR_LITERAL == 0) continue;
        var named: u64 = 0;
        il2cpp.field_static_get_value(field, &named);
        if (named == value) return true;
        bits |= named;
    }
    return value & ~bits == 0 and il2cpp.class_has_attribute(klass, flags_class);
}

fn to_value(L: ?*State, i: c_int, ty: P, p: [*]u8, s: *Scratch) void {
    const kind = il2cpp.type_get_type(ty);
    switch (kind) {
        T.BOOLEAN => return put(u8, p, @intCast(c.lua_toboolean(L, i))),
        T.I1, T.U1 => return put(i8, p, @truncate(to_int(L, i))),
        T.CHAR, T.I2, T.U2 => return put(i16, p, @truncate(to_int(L, i))),
        T.I4, T.U4 => return put(i32, p, @truncate(to_int(L, i))),
        T.I8, T.U8, T.I, T.U, T.PTR, T.FNPTR => return put(i64, p, to_int(L, i)),
        T.R4 => return put(f32, p, @floatCast(c.luaL_checknumber(L, i))),
        T.R8 => return put(f64, p, c.luaL_checknumber(L, i)),
        else => {},
    }
    const klass = value_class(ty);
    if (il2cpp.type_get_type(ty) == T.SZARRAY and plain_table(L, i)) {
        put(P, p, to_array(L, i, ty, s));
    } else if (klass == null) {
        put(P, p, to_object(L, i, il2cpp.class_from_type(ty)));
    } else if (il2cpp.class_is_enum(klass)) {
        var value: u64 = 0;
        const base = il2cpp.class_enum_basetype(klass);
        to_value(L, i, base, @ptrCast(&value), s);
        if (!in_enum(klass, value)) fail(L, "%s has no value %I", .{ il2cpp.class_get_name(klass), to_int(L, i) });
        to_value(L, i, base, p, s);
    } else {
        to_struct(L, i, klass, p, s);
    }
}

fn set_string(L: ?*State, key: [*:0]const u8, value: [*c]const u8) void {
    _ = c.lua_pushstring(L, value);
    c.lua_setfield(L, -2, key);
}

fn set_bool(L: ?*State, key: [*:0]const u8, value: bool) void {
    c.lua_pushboolean(L, @intFromBool(value));
    c.lua_setfield(L, -2, key);
}

fn set_pointer(L: ?*State, key: [*:0]const u8, value: P) void {
    if (value == null) return;
    c.lua_pushlightuserdata(L, value);
    c.lua_setfield(L, -2, key);
}

fn push_full_name(L: ?*State, klass: P) void {
    const outer = il2cpp.class_get_declaring_type(klass);
    const ns = il2cpp.class_get_namespace(klass);
    if (outer != null) {
        push_full_name(L, outer);
        _ = c.lua_pushfstring(L, "%s.%s", c.lua_tolstring(L, -1, null), il2cpp.class_get_name(klass));
        c.lua_remove(L, -2);
    } else if (ns != null and ns[0] != 0) {
        _ = c.lua_pushfstring(L, "%s.%s", ns, il2cpp.class_get_name(klass));
    } else {
        _ = c.lua_pushstring(L, il2cpp.class_get_name(klass));
    }
}

// classes() -> { ["Namespace.Outer.Inner"] = class }
fn l_classes(L: ?*State) callconv(.c) c_int {
    c.lua_createtable(L, 0, 0);
    var count: usize = 0;
    const assemblies = il2cpp.domain_get_assemblies(domain, &count);
    for (assemblies[0..count]) |assembly| {
        const image = il2cpp.assembly_get_image(assembly);
        for (0..il2cpp.image_get_class_count(image)) |j| {
            const klass = il2cpp.image_get_class(image, j);
            push_full_name(L, klass);
            c.lua_pushvalue(L, -1);
            if (c.lua_rawget(L, -3) == c.LUA_TNIL) { // first definition wins
                c.lua_settop(L, -2);
                c.lua_pushlightuserdata(L, klass);
                c.lua_rawset(L, -3);
            } else {
                c.lua_settop(L, -3);
            }
        }
    }
    return 1;
}

fn l_classinfo(L: ?*State) callconv(.c) c_int {
    const klass = check_light(L, 1);
    c.lua_createtable(L, 0, 0);
    push_full_name(L, klass);
    c.lua_setfield(L, -2, "fullname");
    set_pointer(L, "parent", il2cpp.class_get_parent(klass));
    set_bool(L, "valuetype", il2cpp.class_is_valuetype(klass));
    set_bool(L, "enum", il2cpp.class_is_enum(klass));
    return 1;
}

fn push_type_info(L: ?*State, ty: P) void {
    const name = il2cpp.type_get_name(ty);
    c.lua_createtable(L, 0, 0);
    set_string(L, "type", name);
    il2cpp.free(name);
    c.lua_pushinteger(L, il2cpp.type_get_type(ty));
    c.lua_setfield(L, -2, "kind");
    set_bool(L, "byref", il2cpp.type_is_byref(ty));
    set_bool(L, "ref", is_ref(ty));
    set_pointer(L, "class", il2cpp.class_from_type(ty));
}

// methods(class, name?) declared on the class itself (not its parents)
fn l_methods(L: ?*State) callconv(.c) c_int {
    const klass = check_light(L, 1);
    const asked = api.optBytes(L, 2);
    c.lua_createtable(L, 0, 0);
    var iter: P = null;
    var n: i64 = 1;
    while (il2cpp.class_get_methods(klass, &iter)) |method| {
        if (asked) |name| if (!std.mem.eql(u8, name, std.mem.span(il2cpp.method_get_name(method)))) continue;
        const flags = il2cpp.method_get_flags(method, null);
        const count = il2cpp.method_get_param_count(method);
        c.lua_createtable(L, 0, 0);
        set_pointer(L, "ptr", method);
        set_string(L, "name", il2cpp.method_get_name(method));
        set_bool(L, "static", flags & ATTR_STATIC != 0);
        set_bool(L, "public", flags & ATTR_ACCESS == ATTR_PUBLIC);
        c.lua_createtable(L, @bitCast(count), 0);
        for (0..count) |i| {
            push_type_info(L, il2cpp.method_get_param(method, @intCast(i)));
            set_string(L, "name", il2cpp.method_get_param_name(method, @intCast(i)));
            c.lua_rawseti(L, -2, @intCast(i + 1));
        }
        c.lua_setfield(L, -2, "params");
        push_type_info(L, il2cpp.method_get_return_type(method));
        c.lua_setfield(L, -2, "ret");
        c.lua_rawseti(L, -2, n);
        n += 1;
    }
    return 1;
}

// fields(class, name?) declared on the class itself (not its parents)
fn l_fields(L: ?*State) callconv(.c) c_int {
    const klass = check_light(L, 1);
    const asked = api.optBytes(L, 2);
    c.lua_createtable(L, 0, 0);
    var iter: P = null;
    var n: i64 = 1;
    while (il2cpp.class_get_fields(klass, &iter)) |field| {
        if (asked) |name| if (!std.mem.eql(u8, name, std.mem.span(il2cpp.field_get_name(field)))) continue;
        push_type_info(L, il2cpp.field_get_type(field));
        set_pointer(L, "ptr", field);
        set_string(L, "name", il2cpp.field_get_name(field));
        c.lua_pushinteger(L, @bitCast(il2cpp.field_get_offset(field)));
        c.lua_setfield(L, -2, "offset");
        set_bool(L, "static", il2cpp.field_get_flags(field) & ATTR_STATIC != 0);
        set_bool(L, "public", il2cpp.field_get_flags(field) & ATTR_ACCESS == ATTR_PUBLIC);
        c.lua_rawseti(L, -2, n);
        n += 1;
    }
    return 1;
}

// calls method on obj (ignored when static) with the lua values from index `first` on, then pushes its result and the
// final values of ref/out parameters
fn invoke(L: ?*State, called: P, obj: P, first: c_int) c_int {
    var method = called;
    const flags = il2cpp.method_get_flags(method, null);
    const self = if (flags & ATTR_STATIC != 0) null else obj;
    if (flags & METHOD_VIRTUAL != 0) {
        const actual = il2cpp.object_get_virtual_method(self, method);
        if (actual != null) method = actual;
    }
    const count: usize = il2cpp.method_get_param_count(method);
    var s: Scratch = .{};
    const params: [*]P = @ptrCast(@alignCast(s.take(L, (count + 1) * @sizeOf(P))));
    const values: [*][*]u8 = @ptrCast(@alignCast(s.take(L, (count + 1) * @sizeOf(P))));
    const types: [*]P = @ptrCast(@alignCast(s.take(L, (count + 1) * @sizeOf(P))));
    for (0..count) |i| {
        const ty = il2cpp.method_get_param(method, @intCast(i));
        types[i] = ty;
        values[i] = s.take(L, type_size(ty));
        to_value(L, first + @as(c_int, @intCast(i)), ty, values[i], &s);
        // runtime_invoke takes references as is and everything else (or any ref/out) by address
        params[i] = if (il2cpp.type_is_byref(ty) or !is_ref(ty)) values[i] else get(P, values[i]);
    }
    var exception: P = null;
    // a struct's own method takes its address, not the object it's boxed in, whose class it would read and write
    const boxed = self != null and il2cpp.class_is_valuetype(il2cpp.method_get_class(method));
    const result = il2cpp.runtime_invoke(method, if (boxed) il2cpp.object_unbox(self) else self, params, &exception);
    if (exception != null) {
        var message: [1024]u8 = undefined;
        il2cpp.format_exception(exception, &message, message.len);
        message[message.len - 1] = 0; // strncpy leaves a message this long unterminated
        fail(L, "%s", .{&message});
    }

    const ret = il2cpp.method_get_return_type(method);
    if (is_ref(ret)) {
        push_object(L, result);
    } else if (result != null) {
        push_value(L, ret, at(il2cpp.object_unbox(result))); // value types come back boxed
    } else {
        c.lua_pushnil(L);
    }
    var results: c_int = 1;
    for (0..count) |i| {
        if (il2cpp.type_is_byref(types[i])) {
            push_value(L, types[i], values[i]);
            results += 1;
        }
    }
    return results;
}

// invoke(method, self, ...) -> result, then the final values of ref/out parameters
fn l_invoke(L: ?*State) callconv(.c) c_int {
    const method = check_light(L, 1);
    const static = il2cpp.method_get_flags(method, null) & ATTR_STATIC != 0;
    return invoke(L, method, if (static) null else check_self(L, 2, il2cpp.method_get_class(method)), 3);
}

fn static_field(field: P) bool {
    if (il2cpp.field_get_flags(field) & ATTR_STATIC == 0) return false;
    il2cpp.runtime_class_init(il2cpp.field_get_parent(field));
    return true;
}

// pushes the value of a field of obj, obj is ignored for a static field
fn get_field(L: ?*State, field: P, obj: P) void {
    const ty = il2cpp.field_get_type(field);
    if (!static_field(field)) return push_value(L, ty, at(obj) + il2cpp.field_get_offset(field));
    var s: Scratch = .{};
    const value = s.take(L, type_size(ty));
    il2cpp.field_static_get_value(field, value);
    push_value(L, ty, value);
}

// sets a field of obj (ignored for a static field) to the lua value at `from`
fn set_field(L: ?*State, field: P, obj: P, from: c_int) void {
    // il2cpp gives a constant the place of the class's first static field
    if (il2cpp.field_get_flags(field) & ATTR_LITERAL != 0) fail(L, "%s is a constant", .{il2cpp.field_get_name(field)});
    const ty = il2cpp.field_get_type(field);
    var s: Scratch = .{};
    const value = s.take(L, type_size(ty));
    to_value(L, from, ty, value, &s);
    if (static_field(field)) {
        il2cpp.field_static_set_value(field, if (is_ref(ty)) get(P, value) else value);
    } else {
        store(obj, at(obj) + il2cpp.field_get_offset(field), ty, value);
    }
}

fn field_owner(L: ?*State, field: P) P {
    return if (il2cpp.field_get_flags(field) & ATTR_STATIC != 0) null else check_self(L, 2, il2cpp.field_get_parent(field));
}

// getfield(field, self), self is ignored for static fields
fn l_getfield(L: ?*State) callconv(.c) c_int {
    const field = check_light(L, 1);
    get_field(L, field, field_owner(L, field));
    return 1;
}

// setfield(field, self, value)
fn l_setfield(L: ?*State) callconv(.c) c_int {
    const field = check_light(L, 1);
    set_field(L, field, field_owner(L, field), 3);
    return 0;
}

// obj.key and obj.key = value: how a key of a class is read or written is found once by the prelude's
// find(class, key), then kept in cache[class][key]. cache and find are these metamethods' upvalues, then a mod's own
fn find_access(L: ?*State, klass: P) c_int {
    const own: c_int = if (samuelle.from_mod(L)) 2 else 0;
    if (samuelle.held and own != 0) fail(L, "a dialog that isn't for mods is open", .{});
    if (c.lua_rawgetp(L, c.lua_upvalueindex(1 + own), klass) == c.LUA_TTABLE) {
        c.lua_pushvalue(L, 2);
        const kind = c.lua_rawget(L, -2);
        if (kind > c.LUA_TBOOLEAN) return kind; // false is a key the class doesn't have, find tells it
    }
    c.lua_pushvalue(L, c.lua_upvalueindex(2 + own));
    c.lua_pushlightuserdata(L, klass);
    c.lua_pushvalue(L, 2);
    c.lua_callk(L, 2, 1, 0, null);
    return c.lua_type(L, -1);
}

// only objects have this metatable, so the userdata is one
fn object_at(L: ?*State) P {
    return @as(*Object, @ptrCast(@alignCast(c.lua_touserdata(L, 1)))).obj orelse fail(L, "the object is gone", .{});
}

// a field (light userdata) is read here, a getter (its method's table) called here, a method is the value
fn object_index(L: ?*State) callconv(.c) c_int {
    if (c.lua_isinteger(L, 2) != 0) return l_aget(L);
    const obj = object_at(L);
    switch (find_access(L, il2cpp.object_get_class(obj))) {
        c.LUA_TLIGHTUSERDATA => get_field(L, c.lua_touserdata(L, -1), obj),
        c.LUA_TTABLE => {
            _ = c.lua_getfield(L, -1, "ptr");
            return invoke(L, c.lua_touserdata(L, -1), obj, c.lua_gettop(L) + 1);
        },
        else => {},
    }
    return 1;
}

// a field (light userdata) is written here, else the setter is called with obj and the value
fn object_newindex(L: ?*State) callconv(.c) c_int {
    if (c.lua_isinteger(L, 2) != 0) return l_aset(L);
    const obj = object_at(L);
    if (find_access(L, il2cpp.object_get_class(obj)) == c.LUA_TLIGHTUSERDATA) {
        set_field(L, c.lua_touserdata(L, -1), obj, 3);
    } else {
        c.lua_pushvalue(L, 1);
        c.lua_pushvalue(L, 3);
        c.lua_callk(L, 2, 0, 0, null);
    }
    return 0;
}

// index(cache, find, mods' cache, mods' find) and newindex(the same) -> the __index and __newindex of objects
fn l_index(L: ?*State) callconv(.c) c_int {
    c.lua_settop(L, 4);
    c.lua_pushcclosure(L, object_index, 4);
    return 1;
}
fn l_newindex(L: ?*State) callconv(.c) c_int {
    c.lua_settop(L, 4);
    c.lua_pushcclosure(L, object_newindex, 4);
    return 1;
}

// UnityEngine.Object, where it keeps the address of its native object (0 once destroyed) and its op_Implicit
var unity_object: P = null;
var cached_ptr: usize = 0;
var op_implicit: P = null;

// alive(obj): false for nil, true for anything but a Unity object, else what op_Implicit says. it's true when the
// native object is there, read here, else Unity looks the object up by its id
fn l_alive(L: ?*State) callconv(.c) c_int {
    const obj = to_ptr(L, 1);
    if (obj == null or !il2cpp.class_is_assignable_from(unity_object, il2cpp.object_get_class(obj)) or
        get(usize, at(obj) + cached_ptr) != 0)
    {
        c.lua_pushboolean(L, @intFromBool(obj != null));
        return 1;
    }
    var args = [_]P{obj};
    var exception: P = null;
    const result = il2cpp.runtime_invoke(op_implicit, null, &args, &exception);
    if (exception != null) {
        c.lua_pushboolean(L, 0);
        return 1;
    }
    c.lua_pushboolean(L, at(il2cpp.object_unbox(result))[0]);
    return 1;
}

fn l_new(L: ?*State) callconv(.c) c_int {
    push_object(L, il2cpp.object_new(check_light(L, 1)));
    return 1;
}

fn l_classof(L: ?*State) callconv(.c) c_int {
    const obj = to_ptr(L, 1);
    if (obj == null) return 0;
    c.lua_pushlightuserdata(L, il2cpp.object_get_class(obj));
    return 1;
}

fn l_typeof(L: ?*State) callconv(.c) c_int {
    push_object(L, il2cpp.type_get_object(il2cpp.class_get_type(check_light(L, 1))));
    return 1;
}

fn l_assignable(L: ?*State) callconv(.c) c_int {
    const klass = check_light(L, 1);
    c.lua_pushboolean(L, @intFromBool(il2cpp.class_is_assignable_from(klass, check_light(L, 2))));
    return 1;
}

// a System.String object, where passing a lua string would only give a copy
fn l_string(L: ?*State) callconv(.c) c_int {
    const s = api.bytes(L, 1);
    new_userdata(L, il2cpp.string_new_len(s.ptr, @truncate(s.len)));
    return 1;
}

// bytes(System.Byte class, s) -> byte[] of the lua string, unbytes(byte[]) -> the lua string
fn l_bytes(L: ?*State) callconv(.c) c_int {
    const byte = check_light(L, 1);
    const s = api.bytes(L, 2);
    const array = il2cpp.array_new(byte, s.len);
    @memcpy((at(array) + ARRAY_DATA)[0..s.len], s);
    push_object(L, array);
    return 1;
}

// a new float[] pushed on the stack, for code that fills it (media.zig)
pub fn push_floats(L: ?*State, n: usize) [*]f32 {
    const array = il2cpp.array_new(single_class, n);
    push_object(L, array);
    return @ptrCast(@alignCast(at(array) + ARRAY_DATA));
}

fn l_unbytes(L: ?*State) callconv(.c) c_int {
    const array = at(check_array(L, 1));
    if (il2cpp.array_element_size(il2cpp.object_get_class(array)) != 1) fail(L, "expected an array of bytes", .{});
    _ = c.lua_pushlstring(L, array + ARRAY_DATA, get(usize, array + ARRAY_LENGTH));
    return 1;
}

fn array_slot(L: ?*State, array: P, i: i64, ty: *P) [*]u8 {
    const length = get(usize, at(array) + ARRAY_LENGTH);
    if (i < 0 or @as(usize, @intCast(i)) >= length)
        fail(L, "index %d out of range (length %d)", .{ @as(c_int, @truncate(i)), @as(c_int, @truncate(@as(isize, @bitCast(length)))) });
    const klass = il2cpp.object_get_class(array);
    ty.* = il2cpp.class_get_type(il2cpp.class_get_element_class(klass));
    return at(array) + ARRAY_DATA + @as(usize, @intCast(i)) * @as(usize, @intCast(il2cpp.array_element_size(klass)));
}

fn l_alen(L: ?*State) callconv(.c) c_int {
    c.lua_pushinteger(L, @bitCast(get(usize, at(check_array(L, 1)) + ARRAY_LENGTH)));
    return 1;
}

// aget(array, i), 0-based like C#
fn l_aget(L: ?*State) callconv(.c) c_int {
    var ty: P = null;
    const array = check_array(L, 1);
    const slot = array_slot(L, array, c.luaL_checkinteger(L, 2), &ty);
    push_value(L, ty, slot);
    return 1;
}

fn l_aset(L: ?*State) callconv(.c) c_int {
    var ty: P = null;
    const array = check_array(L, 1);
    const slot = array_slot(L, array, c.luaL_checkinteger(L, 2), &ty);
    var s: Scratch = .{};
    const value = s.take(L, type_size(ty));
    to_value(L, 3, ty, value, &s);
    store(array, slot, ty, value);
    return 0;
}

fn object_gc(L: ?*State) callconv(.c) c_int {
    const o = api.check(L, 1, Object, OBJECT_MT);
    if (o.handle != 0) il2cpp.gchandle_free(o.handle);
    o.* = .{ .obj = null, .handle = 0 }; // another finalizer can still reach it
    return 0;
}

fn object_eq(L: ?*State) callconv(.c) c_int {
    const a = to_ptr(L, 1);
    c.lua_pushboolean(L, @intFromBool(a == to_ptr(L, 2)));
    return 1;
}

extern fn arc4random_buf(buffer: [*]u8, size: usize) void;
var address_seed: u64 = 0;

// two objects are told apart without giving their addresses
fn object_tostring(L: ?*State) callconv(.c) c_int {
    const obj = check_object(L, 1);
    if (address_seed == 0) arc4random_buf(@ptrCast(&address_seed), @sizeOf(u64));
    push_full_name(L, il2cpp.object_get_class(obj));
    const hash: u32 = @truncate(std.hash.Wyhash.hash(address_seed, std.mem.asBytes(&obj)));
    _ = c.lua_pushfstring(L, "%s: %d", c.lua_tolstring(L, -1, null), hash);
    return 1;
}

const object_methods = [_]c.luaL_Reg{
    .{ .name = "__gc", .func = &object_gc },
    .{ .name = "__eq", .func = &object_eq },
    .{ .name = "__tostring", .func = &object_tostring },
    .{ .name = null, .func = null },
};

// how arm64 passes a value: in x registers (int, small struct), v registers (float, hfa) or by address (big)
const Kind = enum { none, int, float, hfa, small, big };
const Abi = struct { kind: Kind = .none, count: u32 = 0, element: u32 = 0, size: u32 = 0 };

// homogeneous float aggregate: a struct made only of floats, or only of doubles
fn hfa(klass: P, element: *u32, count: *u32) bool {
    var fields: Fields = .{ .klass = klass };
    while (fields.next()) |field| {
        const ty = il2cpp.field_get_type(field);
        const kind = il2cpp.type_get_type(ty);
        const inner = value_class(ty);
        if (kind == T.R4 or kind == T.R8) {
            const size: u32 = if (kind == T.R4) 4 else 8;
            if (element.* != 0 and element.* != size) return false;
            element.* = size;
            count.* += 1;
        } else if (inner == null or il2cpp.class_is_enum(inner) or !hfa(inner, element, count)) {
            return false;
        }
    }
    return true;
}

fn classify(ty: P) Abi {
    var abi: Abi = .{ .kind = .int, .count = 1, .element = 8, .size = 8 };
    const kind = il2cpp.type_get_type(ty);
    const klass = value_class(ty);
    if (il2cpp.type_is_byref(ty)) return abi;
    if (kind == T.VOID) {
        abi.kind = .none;
    } else if (kind == T.R4) {
        abi.kind = .float;
        abi.element = 4;
    } else if (kind == T.R8) {
        abi.kind = .float;
    } else if (klass != null and !il2cpp.class_is_enum(klass)) {
        var element: u32 = 0;
        var count: u32 = 0;
        abi.size = @intCast(il2cpp.class_value_size(klass, null));
        if (hfa(klass, &element, &count) and count >= 1 and count <= 4) {
            abi = .{ .kind = .hfa, .count = count, .element = element, .size = abi.size };
        } else {
            abi.kind = if (abi.size <= 16) .small else .big;
        }
    }
    return abi;
}

// targets stay hooked for the whole process, a reload only drops the lua hooks
// so a call still running can never jump into freed code
const Target = struct {
    code: P = null,
    method: P = null, // null for the frame tick
    is_static: bool = false,
    struct_self: bool = false,
    count: u32 = 0,
    self_type: P = null,
    ret: P = null,
    types: [*]P = undefined,
    ret_abi: Abi = .{},
    abis: [*]Abi = undefined,
    // active lua hooks, read without the lock so calls nobody hooks stay cheap
    befores: c_int = 0,
    afters: c_int = 0,
    skips: c_int = 0,

    fn hooked(t: *const Target) bool {
        return @atomicLoad(c_int, &t.befores, .monotonic) != 0 or @atomicLoad(c_int, &t.afters, .monotonic) != 0 or
            @atomicLoad(c_int, &t.skips, .monotonic) != 0;
    }
};

extern const phigrospp_thunks: [THUNKS + config.callbacks][8]u8;
var phigrospp_originals: [THUNKS]P = @splat(null);
var targets: [THUNKS]Target = undefined;
var target_count: usize = 0;

const Hook = struct {
    id: c.lua_Integer, // its place in hooks, plus MAX_HOOKS for each hook made before: one that's gone is never another's
    target: usize,
    active: bool,
    before: c_int, // registry refs or LUA_NOREF
    after: c_int,
    skip: c_int,
    errors: c_int,
    mods: bool, // a mod's (samuelle.hook)
};

const MAX_HOOKS = 1024;
const CALLER = 256; // from the saved registers to the caller's stack (thunks.S)
const KEPT = 256; // the places of hooks and of targets mods leave to the core
var hooks: [MAX_HOOKS]Hook = undefined;
var hook_count: usize = 0;
var hooks_made: usize = 0;

/// whether a method is as long as what dobby writes over its start, up to 16 bytes: a shorter one, whose code leaves
/// before, would lose the start of the next method
pub fn long_enough(code: P) bool {
    const ops: [*]const u32 = @ptrCast(@alignCast(code.?));
    for (ops[0..3]) |op| {
        if (op == 0xD65F03C0 or op & 0xFFFFFC1F == 0xD61F0000 or op & 0xFC000000 == 0x14000000) return false; // ret, br, b
    }
    return true;
}

fn target_for(code: P, method: P) ?usize {
    for (targets[0..target_count], 0..) |*t, i| if (t.code == code) return i;
    if (target_count >= THUNKS) return null;
    const index = target_count;
    const t = &targets[index];
    t.* = .{ .code = code, .method = method };
    if (method != null) {
        const klass = il2cpp.method_get_class(method);
        t.is_static = il2cpp.method_get_flags(method, null) & ATTR_STATIC != 0;
        t.struct_self = !t.is_static and il2cpp.class_is_valuetype(klass);
        t.self_type = il2cpp.class_get_type(klass);
        t.count = il2cpp.method_get_param_count(method);
        const n = @as(usize, t.count) + 1;
        const types: ?[*]P = @ptrCast(@alignCast(std.c.malloc(n * @sizeOf(P))));
        const abis: ?[*]Abi = @ptrCast(@alignCast(std.c.malloc(n * @sizeOf(Abi))));
        if (types == null or abis == null) {
            std.c.free(@ptrCast(types));
            std.c.free(@ptrCast(abis));
            return null;
        }
        t.types = types.?;
        t.abis = abis.?;
        for (0..t.count) |i| {
            t.types[i] = il2cpp.method_get_param(method, @intCast(i));
            t.abis[i] = classify(t.types[i]);
        }
        t.ret = il2cpp.method_get_return_type(method);
        t.ret_abi = classify(t.ret);
    }
    if (hook_code(code, @constCast(&phigrospp_thunks[index]), &phigrospp_originals[index]) != 0) {
        if (method != null) {
            std.c.free(@ptrCast(t.types));
            std.c.free(@ptrCast(t.abis));
        }
        return null;
    }
    target_count += 1;
    return index;
}

fn count_hook(hook: *const Hook, delta: c_int) void {
    const t = &targets[hook.target];
    t.befores += if (hook.before != c.LUA_NOREF) delta else 0;
    t.afters += if (hook.after != c.LUA_NOREF) delta else 0;
    t.skips += if (hook.skip != c.LUA_NOREF) delta else 0;
}

// v register i of the saved q0-q7
fn vreg(v: [*]u8, i: usize) [*]u8 {
    return v + 16 * i;
}

// copies an hfa out of (or back into) consecutive v registers, one element per register
fn gather(to: [*]u8, v: [*]const u8, abi: Abi) void {
    for (0..abi.count) |j| @memcpy(to[j * abi.element ..][0..abi.element], v[16 * j ..][0..abi.element]);
}
fn scatter(v: [*]u8, from: [*]const u8, abi: Abi) void {
    for (0..abi.count) |j| @memcpy(v[16 * j ..][0..abi.element], from[j * abi.element ..][0..abi.element]);
}

// ni/nv: next free x and v register, an argument that doesn't fit is on the stack and shows as nil
fn push_register_arg(L: ?*State, ty: P, abi: Abi, x: [*]u64, v: [*]u8, ni: *usize, nv: *usize) void {
    const words = if (abi.kind == .small) (abi.size + 7) / 8 else 1;
    var tmp: [64]u8 = undefined;
    if (abi.kind == .float or abi.kind == .hfa) {
        if (nv.* + abi.count > 8) {
            nv.* = 8;
            c.lua_pushnil(L);
            return;
        }
        gather(&tmp, vreg(v, nv.*), abi);
        nv.* += abi.count;
        push_value(L, ty, &tmp);
    } else if (ni.* + words > 8) {
        ni.* = 8;
        c.lua_pushnil(L);
    } else {
        const by_address = abi.kind == .big or il2cpp.type_is_byref(ty);
        push_value(L, ty, if (by_address) @ptrFromInt(x[ni.*]) else @ptrCast(&x[ni.*]));
        ni.* += words;
    }
}

fn push_args(L: ?*State, t: *const Target, x: [*]u64, v: [*]u8) c_int {
    var ni: usize = 0;
    var nv: usize = 0;
    var n: c_int = 0;
    if (!t.is_static) {
        if (t.struct_self) push_value(L, t.self_type, @ptrFromInt(x[0])) else push_object(L, @ptrFromInt(x[0]));
        ni = 1;
        n = 1;
    }
    for (0..t.count) |i| {
        push_register_arg(L, t.types[i], t.abis[i], x, v, &ni, &nv);
        n += 1;
    }
    return n;
}

// big structs are returned through the address the caller passed in x8
fn return_slot(abi: Abi, x: [*]u64, v: [*]u8, x8: u64, tmp: [*]u8) [*]u8 {
    switch (abi.kind) {
        .float, .hfa => {
            gather(tmp, v, abi);
            return tmp;
        },
        .big => return @ptrFromInt(x8),
        .none, .int, .small => return @ptrCast(x),
    }
}

const ReturnSlot = struct {
    target: *Target,
    x: [*]u64,
    v: [*]u8,
    x8: u64,
};

// (value, slot): replaces the hooked method's result, run protected since a wrong type raises
fn l_write_return(L: ?*State) callconv(.c) c_int {
    const r: *ReturnSlot = @ptrCast(@alignCast(c.lua_touserdata(L, 2)));
    const abi = r.target.ret_abi;
    var tmp: [64]u8 = @splat(0);
    if (abi.kind == .none) return 0;
    const slot = return_slot(abi, r.x, r.v, r.x8, &tmp);
    if (abi.kind != .big) @memset(slot[0..if (abi.kind == .small and abi.size > 8) 16 else 8], 0);
    var s: Scratch = .{};
    to_value(L, 1, r.target.ret, slot, &s);
    if (abi.kind == .float or abi.kind == .hfa) scatter(r.v, &tmp, abi);
    return 0;
}

fn traceback(L: ?*State) callconv(.c) c_int {
    c.luaL_traceback(L, L, c.lua_tolstring(L, 1, null), 1);
    return 1;
}

// frees the hook's slot for the next l_hook
fn drop_hook(hook: *Hook) void {
    count_hook(hook, -1);
    hook.active = false;
    c.luaL_unref(state, c.LUA_REGISTRYINDEX, hook.before);
    c.luaL_unref(state, c.LUA_REGISTRYINDEX, hook.after);
    c.luaL_unref(state, c.LUA_REGISTRYINDEX, hook.skip);
}

fn hook_error(hook: *Hook) void {
    if (hook.errors >= MAX_ERRORS) return;
    const method = targets[hook.target].method;
    const text = c.lua_tolstring(state, -1, null);
    say(true, "hook %s.%s: %s", .{
        il2cpp.class_get_name(il2cpp.method_get_class(method)),
        il2cpp.method_get_name(method),
        text,
    });
    // what a mod brought doesn't disable a hook of the core, see provoked() in prelude.lua
    const provoked = !hook.mods and for ([_][*:0]const u8{ "stack overflow", "error in error handling", "\n\t..." }) |sign| {
        if (strstr(text, sign) != null) break true;
    } else false;
    if (hook.active and !provoked) {
        hook.errors += 1;
        if (hook.errors < MAX_ERRORS) return;
        // one of the core that skips keeps something from happening, which a mod making it fail could want: it goes on
        const guard = !hook.mods and hook.skip != c.LUA_NOREF;
        std.log.err("too many errors, {s}", .{if (guard) "not told anymore" else "hook disabled"});
        if (!guard) drop_hook(hook);
    }
}

// c called callback n (ffi.lua): lua answers with the image of what goes back, zeroes without an answer. it may be a
// thread of the system's, which il2cpp forgets after since it can end at any time
fn answer_call(n: usize, image: *[native.IMAGE]u8) void {
    _ = std.c.pthread_mutex_lock(&lock);
    enter_busy();
    var size: usize = 0;
    if (state) |L| {
        const foreign = il2cpp.thread_current() == null;
        ensure_attached();
        const top = c.lua_gettop(L);
        _ = c.lua_rawgetp(L, c.LUA_REGISTRYINDEX, &native.handler_key);
        c.lua_pushinteger(L, @intCast(n));
        _ = c.lua_pushlstring(L, image, image.len);
        c.lua_pushinteger(L, @bitCast(@intFromPtr(image) + CALLER));
        if (c.lua_pcallk(L, 3, 1, 0, 0, null) == c.LUA_OK) {
            const answer = c.lua_tolstring(L, -1, &size);
            if (size == image.len) image.* = answer[0..image.len].*;
        }
        c.lua_settop(L, top);
        if (foreign) {
            il2cpp.thread_detach(il2cpp.thread_current());
            _ = std.c.pthread_setspecific(attached, null);
        }
    }
    if (size != image.len) image.* = @splat(0);
    leave_busy();
    _ = std.c.pthread_mutex_unlock(&lock);
}

// called by thunks.S before the original, slot kept until phigrospp_leave: [args table ref, x8, generation with the
// argument count above it]. true when a skip hook asked to skip the original
fn phigrospp_enter(id: usize, x: [*]u64, v: [*]u8, slot: *[3]u64) callconv(.c) bool {
    if (id >= THUNKS) {
        answer_call(id - THUNKS, @ptrCast(x));
        return true;
    }
    const t = &targets[id];
    var skip = false;
    slot[0] = 0;
    if (t.method == null) {
        tick();
        return false;
    }
    if (!t.hooked()) return false;
    _ = std.c.pthread_mutex_lock(&lock);
    enter_busy();
    if (state) |L| {
        ensure_attached();
        const top = c.lua_gettop(L);
        c.lua_pushcclosure(L, traceback, 0);
        const handler = top + 1;
        if (t.afters != 0) {
            const n = push_args(L, t, x, v);
            c.lua_createtable(L, n, 0);
            c.lua_rotate(L, -n - 1, 1);
            var i = n;
            while (i >= 1) : (i -= 1) c.lua_rawseti(L, -i - 1, i);
            slot[0] = @intCast(c.luaL_ref(L, c.LUA_REGISTRYINDEX));
            slot[1] = x[8];
            slot[2] = @as(u64, @intCast(n)) << 32 | generation;
        }
        var i: usize = 0;
        while (t.befores != 0 and i < hook_count) : (i += 1) {
            const hook = &hooks[i];
            if (!hook.active or hook.target != id or hook.before == c.LUA_NOREF) continue;
            _ = c.lua_rawgeti(L, c.LUA_REGISTRYINDEX, hook.before);
            if (c.lua_pcallk(L, push_args(L, t, x, v), 0, handler, 0, null) != c.LUA_OK) hook_error(hook);
            c.lua_settop(L, handler);
        }
        // a skip hook returning true keeps the original from running, it returns zero. a failing one skips too, since
        // skip hooks exist to keep something from happening
        i = 0;
        while (t.skips != 0 and i < hook_count and !skip) : (i += 1) {
            const hook = &hooks[i];
            if (!hook.active or hook.target != id or hook.skip == c.LUA_NOREF) continue;
            _ = c.lua_rawgeti(L, c.LUA_REGISTRYINDEX, hook.skip);
            if (c.lua_pcallk(L, push_args(L, t, x, v), 1, handler, 0, null) != c.LUA_OK) {
                hook_error(hook);
                skip = true;
            } else {
                skip = c.lua_toboolean(L, -1) != 0;
            }
            c.lua_settop(L, handler);
        }
        if (skip) {
            if (t.ret_abi.kind == .big) @memset(@as([*]u8, @ptrFromInt(x[8]))[0..t.ret_abi.size], 0);
            @memset(x[0..2], 0);
            @memset(v[0 .. 4 * 16], 0);
            if (slot[0] != 0) c.luaL_unref(L, c.LUA_REGISTRYINDEX, @intCast(slot[0]));
            slot[0] = 0;
        }
        c.lua_settop(L, top);
    }
    leave_busy();
    _ = std.c.pthread_mutex_unlock(&lock);
    return skip;
}

// called by thunks.S after the original, x and v now hold its return registers
fn phigrospp_leave(id: usize, x: [*]u64, v: [*]u8, slot: *[3]u64) callconv(.c) void {
    if (slot[0] == 0) return;
    _ = std.c.pthread_mutex_lock(&lock);
    enter_busy();
    if (state != null and @as(u32, @truncate(slot[2])) == generation) {
        const L = state;
        const t = &targets[id];
        // counted in phigrospp_enter: lua_rawlen would stop at a nil argument
        const ref: c_int = @intCast(slot[0]);
        const n: c_int = @intCast(slot[2] >> 32);
        const top = c.lua_gettop(L);
        var tmp: [64]u8 = undefined;
        ensure_attached();
        c.lua_pushcclosure(L, traceback, 0);
        const handler = top + 1;
        var i: usize = 0;
        while (i < hook_count) : (i += 1) {
            const hook = &hooks[i];
            if (!hook.active or hook.target != id or hook.after == c.LUA_NOREF) continue;
            _ = c.lua_rawgeti(L, c.LUA_REGISTRYINDEX, hook.after);
            _ = c.lua_rawgeti(L, c.LUA_REGISTRYINDEX, ref);
            for (1..@intCast(n + 1)) |j| _ = c.lua_rawgeti(L, handler + 2, @intCast(j));
            c.lua_remove(L, handler + 2);
            // an earlier hook may have replaced the result, so it's read again for each one
            if (t.ret_abi.kind == .none) c.lua_pushnil(L) else push_value(L, t.ret, return_slot(t.ret_abi, x, v, slot[1], &tmp));
            if (c.lua_pcallk(L, n + 1, 1, handler, 0, null) != c.LUA_OK) {
                hook_error(hook);
            } else if (!c.lua_isnil(L, -1)) {
                var target: ReturnSlot = .{ .target = t, .x = x, .v = v, .x8 = slot[1] };
                c.lua_pushcclosure(L, l_write_return, 0);
                c.lua_rotate(L, -2, 1);
                c.lua_pushlightuserdata(L, &target);
                if (c.lua_pcallk(L, 2, 0, handler, 0, null) != c.LUA_OK) hook_error(hook);
            }
            c.lua_settop(L, handler);
        }
        c.luaL_unref(L, c.LUA_REGISTRYINDEX, ref);
        c.lua_settop(L, top);
    }
    leave_busy();
    _ = std.c.pthread_mutex_unlock(&lock);
}

comptime {
    @export(&phigrospp_originals, .{ .name = "phigrospp_originals", .visibility = .hidden });
    @export(&phigrospp_enter, .{ .name = "phigrospp_enter", .visibility = .hidden });
    @export(&phigrospp_leave, .{ .name = "phigrospp_leave", .visibility = .hidden });
}

fn optional_function(L: ?*State, i: c_int) c_int {
    if (c.lua_isnoneornil(L, i)) return c.LUA_NOREF;
    c.luaL_checktype(L, i, c.LUA_TFUNCTION);
    c.lua_pushvalue(L, i);
    return c.luaL_ref(L, c.LUA_REGISTRYINDEX);
}

// hook(method, before, after, skip, whether it's a mod's) -> id
fn l_hook(L: ?*State) callconv(.c) c_int {
    const method = check_light(L, 1);
    const code = @as(*const P, @ptrCast(@alignCast(method))).*; // MethodInfo.methodPointer
    if (code == null) fail(L, "%s has no code (abstract or generic?)", .{il2cpp.method_get_name(method)});
    // the first free slot, so hooks made and dropped over and over (replays) never run out
    var id: usize = 0;
    while (id < hook_count and hooks[id].active) id += 1;
    const mods = c.lua_toboolean(L, 5) != 0;
    const kept: usize = if (mods) KEPT else 0;
    if (id + kept >= MAX_HOOKS or target_count + kept >= THUNKS) fail(L, "too many hooks", .{});
    const target = target_for(code, method) orelse fail(L, "couldn't hook %s", .{il2cpp.method_get_name(method)});
    if (targets[target].method == null) fail(L, "%s is used by Phigros++ itself", .{il2cpp.method_get_name(method)});
    const before = optional_function(L, 2);
    const after = optional_function(L, 3);
    const skip = optional_function(L, 4);
    hooks[id] = .{ .id = @intCast(hooks_made * MAX_HOOKS + id), .target = target, .active = true, .before = before, .after = after, .skip = skip, .errors = 0, .mods = mods };
    hooks_made += 1;
    count_hook(&hooks[id], 1);
    if (id == hook_count) hook_count += 1;
    c.lua_pushinteger(L, hooks[id].id);
    return 1;
}

fn l_unhook(L: ?*State) callconv(.c) c_int {
    const id = c.luaL_checkinteger(L, 1);
    const slot: usize = @intCast(@mod(id, MAX_HOOKS));
    if (slot < hook_count and hooks[slot].active and hooks[slot].id == id) drop_hook(&hooks[slot]);
    return 0;
}

fn l_print(L: ?*State) callconv(.c) c_int {
    const n = c.lua_gettop(L); // before luaL_buffinit, which pushes a placeholder
    var b: c.luaL_Buffer = undefined;
    c.luaL_buffinit(L, &b);
    var i: c_int = 1;
    while (i <= n) : (i += 1) {
        if (i > 1) add_char(&b, '\t');
        _ = c.luaL_tolstring(L, i, null);
        c.luaL_addvalue(&b);
    }
    c.luaL_pushresult(&b);
    say(false, "%s", .{c.lua_tolstring(L, -1, null)});
    return 0;
}

// the next frame builds a new lua state, from the bundle phigros++/bundle may now hold
fn l_reload(_: ?*State) callconv(.c) c_int {
    load_pending.store(true, .monotonic);
    return 0;
}

fn l_now(L: ?*State) callconv(.c) c_int {
    c.lua_pushnumber(L, seconds());
    return 1;
}

fn l_busy(L: ?*State) callconv(.c) c_int {
    c.lua_pushnumber(L, busy);
    return 1;
}

// dev() -> whether this is a developer's device, whose computer sends lua running as the core does
fn l_dev(L: ?*State) callconv(.c) c_int {
    c.lua_pushboolean(L, @intFromBool(developing()));
    return 1;
}

const raw_functions = [_]c.luaL_Reg{
    .{ .name = "classes", .func = &l_classes },       .{ .name = "classinfo", .func = &l_classinfo },
    .{ .name = "methods", .func = &l_methods },       .{ .name = "fields", .func = &l_fields },
    .{ .name = "invoke", .func = &l_invoke },         .{ .name = "getfield", .func = &l_getfield },
    .{ .name = "setfield", .func = &l_setfield },     .{ .name = "new", .func = &l_new },
    .{ .name = "classof", .func = &l_classof },       .{ .name = "typeof", .func = &l_typeof },
    .{ .name = "assignable", .func = &l_assignable }, .{ .name = "string", .func = &l_string },
    .{ .name = "alen", .func = &l_alen },             .{ .name = "aget", .func = &l_aget },
    .{ .name = "aset", .func = &l_aset },             .{ .name = "bytes", .func = &l_bytes },
    .{ .name = "unbytes", .func = &l_unbytes },       .{ .name = "hook", .func = &l_hook },
    .{ .name = "unhook", .func = &l_unhook },         .{ .name = "alive", .func = &l_alive },
    .{ .name = "index", .func = &l_index },           .{ .name = "newindex", .func = &l_newindex },
    .{ .name = null, .func = null },
};

// runs the function under the top `nargs` values, logging any error
fn run(nargs: c_int, what: []const u8) bool {
    const L = state;
    const base = c.lua_gettop(L) - nargs;
    c.lua_pushcclosure(L, traceback, 0);
    c.lua_rotate(L, base, 1);
    const ok = c.lua_pcallk(L, nargs, 0, base, 0, null) == c.LUA_OK;
    if (!ok) say(true, "%.*s: %s", .{ @as(c_int, @intCast(what.len)), what.ptr, c.lua_tolstring(L, -1, null) });
    c.lua_settop(L, base - 1);
    return ok;
}

fn emit(event: [:0]const u8) void {
    if (c.lua_getglobal(state, "__phigrospp_emit") != c.LUA_TFUNCTION) {
        c.lua_settop(state, -2);
        return;
    }
    _ = c.lua_pushstring(state, event);
    _ = run(1, event);
}

fn unload() void {
    if (state == null) return;
    emit("unload");
    for (targets[0..target_count]) |*t| {
        t.befores = 0;
        t.afters = 0;
        t.skips = 0;
    }
    hook_count = 0;
    generation +%= 1;
    c.lua_close(state);
    state = null;
}

// the mod a name in mods/ is: a folder, or a .lua file without its extension. names starting with _ or . are
// skipped
fn mod_name(name: []const u8) ?[]const u8 {
    const dot = std.mem.lastIndexOfScalar(u8, name, '.');
    if (name.len > 0 and (name[0] == '.' or name[0] == '_')) return null;
    if (dot) |d| if (!std.mem.eql(u8, name[d..], ".lua")) return null;
    return name[0 .. dot orelse name.len];
}

const MAX_MODS = samuelle.MAX_MODS;
// the names read from mods/, kept for the sort as the folder's entries go with closedir (the c's strndup)
var folder_names: [MAX_MODS][256]u8 = undefined;

// the mods of phigros++/mods/ and of the bundle, in name order
fn load_mods(bundle: Bundle, dev: bool) void {
    var dir: [600]u8 = undefined;
    var names: [MAX_MODS][]const u8 = undefined;
    var count: usize = 0;
    _ = snprintf(&dir, dir.len, "%s/mods", &root);
    if (std.c.opendir(@ptrCast(&dir))) |d| {
        while (std.c.readdir(d)) |entry| {
            const name = std.mem.sliceTo(&entry.name, 0);
            if (count == MAX_MODS) continue;
            const mod = mod_name(name) orelse continue;
            if (mod.len > folder_names[count].len) continue; // longer than a file name can be
            @memcpy(folder_names[count][0..mod.len], mod);
            names[count] = folder_names[count][0..mod.len];
            count += 1;
        }
        _ = std.c.closedir(d);
    }
    const own = count;
    var files = bundle;
    var file: [*]const u8 = undefined;
    var file_size: usize = 0;
    var data: [*]const u8 = undefined;
    var size: usize = 0;
    while (next_file(&files, &file, &file_size, &data, &size)) {
        if (file_size <= 5 or !std.mem.eql(u8, file[0..5], "mods/")) continue;
        const rest = file[5..file_size];
        if (count == MAX_MODS) continue;
        const mod = mod_name(rest[0 .. std.mem.indexOfScalar(u8, rest, '/') orelse rest.len]) orelse continue;
        for (names[0..own]) |name| {
            if (dev and std.mem.eql(u8, name, mod)) samuelle.trust(name);
        }
        names[count] = mod;
        count += 1;
    }
    // the c's qsort with strcmp: a total order, so any sort gives the same list. 256 names at most
    std.sort.insertion([]const u8, names[0..count], {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);
    // through require, so a mod another one already required runs only once
    for (names[0..count], 0..) |name, i| {
        if (i > 0 and std.mem.eql(u8, name, names[i - 1])) continue;
        _ = c.lua_getglobal(state, "require");
        api.pushBytes(state, name);
        if (run(1, name)) std.log.info("loaded {s}", .{name});
    }
}

fn load() void {
    var path: [600]u8 = undefined;
    const dev = developing();
    const reloaded = state != null;
    unload();
    const L = c.luaL_newstate();
    state = L;
    c.luaL_openlibs(L);
    c.lua_pushcclosure(L, l_print, 0);
    c.lua_setglobal(L, "print");
    c.lua_pushcclosure(L, l_now, 0);
    c.lua_setglobal(L, "now");
    c.lua_createtable(L, 0, 10);
    set_string(L, "root", &root);
    set_string(L, "platform", PLATFORM);
    api.set(L, "reload", l_reload);
    api.set(L, "busy", l_busy);
    api.set(L, "dev", l_dev);
    set_bool(L, "reloaded", reloaded);
    open_sync(L);
    coo.open(L.?);
    open_media(L);
    open_gif(L);
    open_platform(L);
    native.open(L);
    samuelle.open(L);
    samuelle.reset(std.mem.sliceTo(&root, 0));
    const bundle = open_bundle(L, @ptrCast(&root), dev);
    c.lua_setglobal(L, "phigrospp");

    _ = c.luaL_newmetatable(L, OBJECT_MT); // the prelude adds __index, __newindex and __len
    c.luaL_setfuncs(L, &object_methods, 0);
    c.lua_settop(L, -2);
    c.lua_createtable(L, 0, 0);
    c.lua_createtable(L, 0, 0);
    set_string(L, "__mode", "v");
    _ = c.lua_setmetatable(L, -2);
    c.lua_rawsetp(L, c.LUA_REGISTRYINDEX, &cache_key);

    c.lua_createtable(L, 0, raw_functions.len - 1);
    c.luaL_setfuncs(L, &raw_functions, 0);
    c.lua_pushinteger(L, MAX_ERRORS);
    c.lua_setfield(L, -2, "max_errors");
    _ = c.lua_getfield(L, c.LUA_REGISTRYINDEX, OBJECT_MT);
    c.lua_setfield(L, -2, "object_mt");
    c.lua_setglobal(L, "__il2cpp");

    _ = c.lua_getglobal(L, "package");
    _ = c.lua_pushfstring(L, "%s/mods/?.lua;%s/mods/?/init.lua", &root, &root);
    c.lua_setfield(L, -2, "path");
    c.lua_settop(L, -2);

    // the bundle's core/<name>.lua in order. on a developer's device the same file in the phigros++ folder replaces it,
    // to work on it without reinstalling
    var files = bundle;
    var file: [*]const u8 = undefined;
    var file_size: usize = 0;
    var source: [*]const u8 = undefined;
    var size: usize = 0;
    while (next_file(&files, &file, &file_size, &source, &size)) {
        if (file_size < 10 or !std.mem.eql(u8, file[0..5], "core/") or !std.mem.eql(u8, file[file_size - 4 .. file_size], ".lua")) continue;
        var name: [64]u8 = undefined;
        const length = @min(file_size - 9, name.len - 1);
        @memcpy(name[0..length], file[5..][0..length]);
        name[length] = 0;
        _ = snprintf(&path, path.len, "%s/core/%s.lua", &root, &name);
        var status: c_int = if (dev) c.luaL_loadfilex(L, &path, "t") else c.LUA_ERRFILE;
        if (status == c.LUA_ERRFILE) {
            if (dev) c.lua_settop(L, -2);
            _ = c.lua_pushfstring(L, "=%s", &name);
            status = c.luaL_loadbufferx(L, source, size, c.lua_tolstring(L, -1, null), "t");
            c.lua_remove(L, -2);
        }
        if (status != c.LUA_OK) say(true, "%s", .{c.lua_tolstring(L, -1, null)});
        if (status != c.LUA_OK or !run(0, name[0..length])) {
            c.lua_close(L);
            state = null;
            // a mod can bring it with what it leaves behind, and the save would go on without its guard
            if (reloaded and !dev) std.c._exit(1);
            return;
        }
    }
    load_mods(bundle, dev);
    emit("load");
}

const FNV_PRIME = 1099511628211;

fn signature(dir: [*:0]const u8, levels: c_int) u64 {
    var hash: u64 = 1469598103934665603; // fnv-1a over names, mtimes and sizes
    const d = std.c.opendir(dir) orelse return hash;
    while (std.c.readdir(d)) |entry| {
        var path: [1024]u8 = undefined;
        var st: Stat = undefined;
        const name: [*:0]const u8 = @ptrCast(&entry.name);
        _ = snprintf(&path, path.len, "%s/%s", dir, name);
        if (name[0] == '.' or stat(@ptrCast(&path), &st) != 0) continue;
        for (std.mem.span(name)) |char| hash = (hash ^ char) *% FNV_PRIME;
        const mtime = if (ios) st.mtimespec.sec else st.mtim.sec;
        hash = (hash ^ @as(u64, @bitCast(@as(i64, mtime)))) *% FNV_PRIME;
        hash = (hash ^ @as(u64, @bitCast(@as(i64, st.size)))) *% FNV_PRIME;
        if (st.mode & 0o170000 == 0o040000 and levels > 0) hash ^= signature(@ptrCast(&path), levels - 1) *% 31;
    }
    _ = std.c.closedir(d);
    return hash;
}

fn tick() void {
    _ = std.c.pthread_mutex_lock(&lock);
    enter_busy();
    // a mod can make unity redraw while its lua runs: a reload there would free the state it runs in
    if (depth == 1) {
        ensure_attached();
        // not under a held dialog: the new state's mods would find it before it's gone
        if (load_pending.load(.monotonic) and !samuelle.held) {
            load_pending.store(false, .monotonic);
            load();
        }
        if (state != null) emit("update");
        flush_code();
    }
    leave_busy();
    _ = std.c.pthread_mutex_unlock(&lock);
}

// only mods/ and core/, so mods can write their own files (like settings) next to them
fn watched() u64 {
    var path: [600]u8 = undefined;
    _ = snprintf(&path, path.len, "%s/core", &root);
    const hash = signature(@ptrCast(&path), 1);
    _ = snprintf(&path, path.len, "%s/mods", &root);
    return hash ^ signature(@ptrCast(&path), 1) *% 31;
}

fn watch_files(_: ?*anyopaque) callconv(.c) ?*anyopaque {
    var last = watched();
    while (true) {
        _ = sleep(1);
        const now = watched();
        if (now != last) {
            std.log.info("files changed, reloading", .{});
            load_pending.store(true, .monotonic);
        }
        last = now;
    }
}

fn find_class(namespace: [*:0]const u8, class_name: [*:0]const u8) P {
    var count: usize = 0;
    const assemblies = il2cpp.domain_get_assemblies(domain, &count);
    for (assemblies[0..count]) |assembly| {
        const klass = il2cpp.class_from_name(il2cpp.assembly_get_image(assembly), namespace, class_name);
        if (klass != null) return klass;
    }
    return null;
}

fn find_method(namespace: [*:0]const u8, class_name: [*:0]const u8, method_name: [*:0]const u8) P {
    const klass = find_class(namespace, class_name);
    const method = if (klass != null) il2cpp.class_get_method_from_name(klass, method_name, 0) else null;
    return if (method != null) @as(*const P, @ptrCast(@alignCast(method))).* else null;
}

fn start() void {
    var found: [IL2CPP_NAMES.len]P = undefined;
    var missing: c_int = 0;
    for (IL2CPP_NAMES, &found) |name, *function| {
        function.* = std.c.dlsym(il2cpp_handle, name);
        if (function.* == null) {
            std.log.err("missing {s}", .{std.mem.span(name)});
            missing += 1;
        }
    }
    if (missing != 0) return;
    @as(*[IL2CPP_NAMES.len]P, @ptrCast(&il2cpp)).* = found;
    domain = il2cpp.domain_get();
    ensure_attached();
    string_class = il2cpp.object_get_class(il2cpp.string_new_len("", 0));
    flags_class = il2cpp.class_from_name(il2cpp.get_corlib(), "System", "FlagsAttribute");
    single_class = il2cpp.class_from_name(il2cpp.get_corlib(), "System", "Single");
    unity_object = find_class("UnityEngine", "Object");
    op_implicit = il2cpp.class_get_method_from_name(unity_object, "op_Implicit", 1);
    var fields: Fields = .{ .klass = unity_object };
    while (fields.next()) |field| {
        if (std.mem.eql(u8, std.mem.span(il2cpp.field_get_name(field)), "m_CachedPtr")) cached_ptr = il2cpp.field_get_offset(field);
    }
    if (cached_ptr == 0) return std.log.err("UnityEngine.Object has no m_CachedPtr, mods won't load", .{});

    // per-frame methods on the main thread, in every scene: the first one found drives tick()
    const ticks = [_][3][*:0]const u8{
        .{ "UnityEngine.UI", "CanvasUpdateRegistry", "PerformUpdate" },
        .{ "UnityEngine.EventSystems", "EventSystem", "Update" },
    };
    for (ticks) |per_frame| {
        const code = find_method(per_frame[0], per_frame[1], per_frame[2]);
        if (code == null) continue;
        if (target_for(code, null) == null) {
            std.log.err("couldn't hook {s}.{s}", .{ std.mem.span(per_frame[1]), std.mem.span(per_frame[2]) });
            return;
        }
        flush_code();
        var thread: std.c.pthread_t = undefined;
        _ = std.c.pthread_create(&thread, null, watch_files, null);
        load_pending.store(true, .monotonic);
        std.log.info("Phigros++ ready, ticking on {s}.{s}, mods in {s}/mods", .{
            std.mem.span(per_frame[1]), std.mem.span(per_frame[2]), std.mem.sliceTo(&root, 0),
        });
        return;
    }
    std.log.err("no per-frame method found, mods won't load", .{});
}

var original_il2cpp_init: ?*const fn ([*c]const u8) callconv(.c) c_int = null;

fn hooked_il2cpp_init(domain_name: [*c]const u8) callconv(.c) c_int {
    const result = original_il2cpp_init.?(domain_name);
    start();
    return result;
}

pub fn found_il2cpp(handle: P) void {
    il2cpp_handle = handle;
    const init = std.c.dlsym(handle, "il2cpp_init");
    if (init == null or hook_code(init, @ptrCast(@constCast(&hooked_il2cpp_init)), @ptrCast(&original_il2cpp_init)) != 0)
        std.log.err("couldn't hook il2cpp_init", .{});
    flush_code();
}

fn boot() callconv(.c) void {
    var attr: MutexAttr = undefined;
    _ = pthread_mutexattr_init(&attr);
    _ = pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    _ = pthread_mutex_init(&lock, &attr);
    _ = std.c.pthread_key_create(&attached, null);
    boot_platform(&root, root.len);
}

// __attribute__((constructor)): the loader runs boot as it maps the library
const constructor: *const fn () callconv(.c) void = &boot;
comptime {
    @export(&constructor, .{
        .name = "phigrospp_boot",
        .section = if (ios) "__DATA,__mod_init_func,mod_init_funcs" else ".init_array",
        .visibility = .hidden,
    });
}
