//! a bundle is a "phigros++ <native> <version> <platform>:<game>... patch:<platform>:<version>..." line, the size of its
//! files, then their raw deflate: "<path>\n<size>\n<bytes>" per file. a downloaded one (phigros++/bundle) runs only signed
//! by the release key, for this game, newer than the built-in one and when the app was patched with the release its patch
//! word names or a later one. native is for the apps before 1.15.0 (scripts/bundle.sh)
const std = @import("std");
const builtin = @import("builtin");
const config = @import("config");
const api = @import("coo").api;
const c = api.c;
const State = c.lua_State;

const PLATFORM = if (builtin.os.tag == .ios) "ios" else "android";
const GAME = PLATFORM ++ ":" ++ config.game;
const PATCH = "patch:" ++ PLATFORM ++ ":";
const BUILTIN = @embedFile("phigrospp.bundle");
const RELEASE_KEY = key: {
    const hex = std.mem.trim(u8, @embedFile("release.pub"), " \n");
    var bytes: [hex.len / 2]u8 = undefined;
    _ = std.fmt.hexToBytes(&bytes, hex) catch @compileError("release.pub isn't hex");
    break :key bytes;
};
// a downloaded bundle and the files it inflates to are refused past these (today 235 KB and 720 KB)
const MAX_BUNDLE = 16 << 20;
const MAX_FILES = 32 << 20;

/// the files of a bundle not read yet
pub const Bundle = extern struct {
    at: [*]const u8,
    end: [*]const u8,

    fn rest(b: Bundle) []const u8 {
        return b.at[0 .. @intFromPtr(b.end) - @intFromPtr(b.at)];
    }
};

// a version as a C string of at most 31 bytes, as the C's char[32]
const Version = [32]u8;

const crypto_sign_ed25519_tweet_open = @import("sync.zig").crypto_sign_ed25519_tweet_open;
extern fn fopen(path: [*:0]const u8, mode: [*:0]const u8) ?*anyopaque;
extern fn fseek(f: *anyopaque, offset: c_long, whence: c_int) c_int;
extern fn ftell(f: *anyopaque) c_long;
extern fn rewind(f: *anyopaque) void;
extern fn fread(data: [*]u8, size: usize, n: usize, f: *anyopaque) usize;
extern fn fclose(f: *anyopaque) c_int;

var patched: i64 = 0; // the version of the built-in bundle, the one the game was patched with, as a number
var running: i64 = 0; // the version of the bundle in use

// strtoul in base 10 over text, which ends where the C's zero would be: its value (ULONG_MAX past it), where it
// stopped (0 when there are no digits) and whether its digits fit 32 bits
fn strtoul(text: []const u8) struct { value: u64, end: usize, small: bool } {
    var i: usize = 0;
    while (i < text.len and std.ascii.isWhitespace(text[i])) i += 1;
    const negative = i < text.len and text[i] == '-';
    if (i < text.len and (text[i] == '-' or text[i] == '+')) i += 1;
    const digits = i;
    var value: u64 = 0;
    var over = false;
    while (i < text.len and std.ascii.isDigit(text[i])) : (i += 1) {
        const mul = @mulWithOverflow(value, 10);
        const add = @addWithOverflow(mul[0], text[i] - '0');
        over = over or mul[1] != 0 or add[1] != 0;
        value = add[0];
    }
    if (i == digits) return .{ .value = 0, .end = 0, .small = true };
    if (over) return .{ .value = std.math.maxInt(u64), .end = i, .small = false };
    return .{ .value = if (negative) 0 -% value else value, .end = i, .small = value <= std.math.maxInt(u32) };
}

// sscanf of a format of %u, %c and plain bytes: the number of conversions made. a %u past 32 bits stops it
fn scan(text: []const u8, comptime format: []const u8, out: []u32) usize {
    var i: usize = 0;
    var n: usize = 0;
    comptime var f = 0;
    inline while (f < format.len) : (f += 1) {
        if (format[f] != '%') {
            if (i >= text.len or text[i] != format[f]) return n;
            i += 1;
        } else {
            f += 1;
            if (format[f] == 'c') {
                if (i >= text.len) return n;
                i += 1;
            } else {
                const parsed = strtoul(text[i..]);
                if (parsed.end == 0 or !parsed.small) return n;
                out[n] = @truncate(parsed.value);
                i += parsed.end;
            }
            n += 1;
        }
    }
    return n;
}

// "1.2.3" as 1002003999 and "1.2.3-beta.4" as 1002003004, so a beta comes before its release. 0 when it isn't a
// version
fn number(version: []const u8) i64 {
    var v = [4]u32{ 0, 0, 0, 999 };
    const n = scan(version, "%u.%u.%u%c", &v);
    if (n == 4 and (scan(version, "%u.%u.%u-beta.%u%c", &v) != 4 or v[3] >= 999)) return 0;
    return if (n >= 3) ((@as(i64, v[0]) * 1000 + v[1]) * 1000 + v[2]) * 1000 + v[3] else 0;
}

fn slice(version: *const Version) []const u8 {
    return std.mem.sliceTo(version, 0);
}

// reads the header line and its version, and unless any is set, why the bundle can't run here (null when it can)
fn header(b: *Bundle, version: *Version, any: bool) ?[*:0]const u8 {
    const rest = b.rest();
    const newline = std.mem.indexOfScalar(u8, rest, '\n') orelse return "not a Phigros++ bundle";
    if (newline >= 256) return "not a Phigros++ bundle";
    // the C read it as a C string
    const line = rest[0 .. std.mem.indexOfScalar(u8, rest[0..newline], 0) orelse newline];
    b.at += newline + 1;
    var words = std.mem.tokenizeScalar(u8, line, ' ');
    const magic = words.next();
    _ = words.next();
    const v = words.next() orelse return "not a Phigros++ bundle";
    if (!std.mem.eql(u8, magic.?, "phigros++") or number(v) == 0) return "not a Phigros++ bundle";
    const kept = @min(v.len, version.len - 1);
    @memcpy(version[0..kept], v[0..kept]);
    version[kept] = 0;
    if (any) return null;
    var game = false;
    var patch: i64 = std.math.maxInt(i64);
    while (words.next()) |word| {
        if (std.mem.eql(u8, word, GAME)) game = true;
        if (std.mem.cutPrefix(u8, word, PATCH)) |oldest| patch = number(oldest);
    }
    if (!game) return "made for other versions of the game";
    return if (patch > patched) "made for a newer app" else null;
}

pub fn next_file(b: *Bundle, path: *[*]const u8, path_size: *usize, data: *[*]const u8, size: *usize) bool {
    const rest = b.rest();
    const newline = std.mem.indexOfScalar(u8, rest, '\n') orelse return false;
    const parsed = strtoul(rest[newline + 1 ..]);
    const end = newline + 1 + parsed.end;
    if (end >= rest.len or rest[end] != '\n' or parsed.value > rest.len - end - 1) return false;
    path.* = b.at;
    path_size.* = newline;
    data.* = b.at + end + 1;
    size.* = @intCast(parsed.value);
    b.at += end + 1 + size.*;
    return true;
}

// replaces the deflated files after b's header by a userdata of them on the stack, null when it could
fn inflate(L: ?*State, b: *Bundle) ?[*:0]const u8 {
    const rest = b.rest();
    const parsed = strtoul(rest);
    if (parsed.end >= rest.len or rest[parsed.end] != '\n' or parsed.value > MAX_FILES) return "damaged";
    const n: usize = @intCast(parsed.value);
    const files: [*]u8 = @ptrCast(c.lua_newuserdatauv(L, n + 1, 0));
    files[n] = 0; // next_file of the C reads sizes up to it
    var in: std.Io.Reader = .fixed(rest[parsed.end + 1 ..]);
    var out: std.Io.Writer = .fixed(files[0..n]);
    // no window of its own: the decompressor reads its matches back from the files, and fails past their size
    var decompress: std.compress.flate.Decompress = .init(&in, .raw, &.{});
    while (true) _ = decompress.reader.stream(&out, .unlimited) catch |err| switch (err) {
        error.EndOfStream => break,
        error.ReadFailed, error.WriteFailed => return "damaged",
    };
    if (out.end != n) return "damaged";
    b.* = .{ .at = files, .end = files + n };
    return null;
}

// why a downloaded bundle can't replace the running one, null when it can: its files are then in b, read from a
// userdata left on the stack
fn check(L: ?*State, data: []const u8, version: *Version, b: *Bundle) ?[*:0]const u8 {
    if (data.len > MAX_BUNDLE) return "too large";
    const message = std.heap.c_allocator.alloc(u8, data.len + 1) catch return "not enough memory";
    var n: u64 = 0;
    var why: ?[*:0]const u8 = "wrong signature";
    if (crypto_sign_ed25519_tweet_open(message.ptr, &n, data.ptr, data.len, &RELEASE_KEY) == 0) {
        message[n] = 0;
        b.* = .{ .at = message.ptr, .end = message.ptr + n };
        why = header(b, version, false);
        if (why == null and number(slice(version)) <= running) why = "not newer";
        if (why == null) why = inflate(L, b);
    }
    std.heap.c_allocator.free(message);
    return why;
}

// check(data) -> the version of a downloaded bundle that can replace the running one, or nil and why not
fn l_check(L: ?*State) callconv(.c) c_int {
    const data = api.bytes(L, 1);
    var version: Version = undefined;
    var b: Bundle = undefined;
    const why = check(L, data, &version, &b);
    _ = c.lua_pushstring(L, if (why == null) &version else null);
    _ = c.lua_pushstring(L, why);
    return 2;
}

// a require searcher for the bundle's mods, chunks named @bundle/mods/... so mods find their files with
// phigrospp.read. its upvalue is the bundle's files
fn search(L: ?*State) callconv(.c) c_int {
    const name = c.luaL_checklstring(L, 1, null);
    inline for (.{ "mods/%s.lua", "mods/%s/init.lua" }) |form| {
        const path = c.lua_pushfstring(L, form, name);
        if (c.lua_getfield(L, c.lua_upvalueindex(1), path) == c.LUA_TSTRING) {
            var size: usize = 0;
            const source = c.lua_tolstring(L, -1, &size);
            const chunk = c.lua_pushfstring(L, "@bundle/%s", path);
            if (c.luaL_loadbufferx(L, source, size, chunk, "t") != c.LUA_OK) return c.lua_error(L);
            _ = c.lua_pushstring(L, chunk + 1);
            return 2;
        }
        c.lua_settop(L, -3);
    }
    _ = c.lua_pushfstring(L, "no built-in mod '%s'", name);
    return 1;
}

// the downloaded bundle, its size bounded, and how much of it could be read
fn load(f: *anyopaque) error{ TooLarge, OutOfMemory }!struct { []u8, usize } {
    _ = fseek(f, 0, 2);
    const size = ftell(f);
    if (size < 0 or size > MAX_BUNDLE) return error.TooLarge;
    const data = try std.heap.c_allocator.alloc(u8, @intCast(size));
    rewind(f);
    return .{ data, fread(data.ptr, 1, data.len, f) };
}

// the bundle to run: phigros++/bundle when it can replace the built-in one. sets version, app (the built-in
// version), game, check and bundle (its files by path) on the table on top of the stack
pub fn open_bundle(L: ?*State, root: [*:0]const u8, dev: bool) Bundle {
    var app: Version = undefined;
    var version: Version = undefined;
    var buffer: [600]u8 = undefined;
    var bundle: Bundle = .{ .at = BUILTIN, .end = @as([*]const u8, BUILTIN) + BUILTIN.len };
    _ = header(&bundle, &app, true);
    patched = number(slice(&app));
    running = patched;
    version = app;

    const path = std.mem.printSentinel(&buffer, "{s}/bundle", .{std.mem.span(root)}, 0) catch unreachable; // root is a char[512]
    if (fopen(path, "rb")) |f| {
        const data = load(f);
        _ = fclose(f);
        const top = c.lua_gettop(L);
        var downloaded: Bundle = undefined;
        var why: ?[*:0]const u8 = undefined;
        if (data) |read| {
            why = check(L, read[0][0..read[1]], &version, &downloaded);
            std.heap.c_allocator.free(read[0]);
        } else |err| why = switch (err) {
            error.TooLarge => "too large",
            error.OutOfMemory => "not enough memory",
        };
        if (why) |reason| {
            std.log.err("{s}: {s}, running the built-in one", .{ path, reason });
            c.lua_settop(L, top);
            version = app;
        } else {
            bundle = downloaded;
            running = number(slice(&version));
        }
    }
    const builtin_one = running == patched;
    if (builtin_one) _ = inflate(L, &bundle);
    _ = c.luaL_ref(L, c.LUA_REGISTRYINDEX); // keeps the userdata holding the files
    std.log.info("Phigros++ {s}, {s}", .{ slice(&version), if (builtin_one) "built in" else "downloaded" });

    _ = c.lua_pushstring(L, &version);
    c.lua_setfield(L, -2, "version");
    _ = c.lua_pushstring(L, &app);
    c.lua_setfield(L, -2, "app");
    _ = c.lua_pushlstring(L, config.game.ptr, config.game.len);
    c.lua_setfield(L, -2, "game");
    c.lua_pushcclosure(L, l_check, 0);
    c.lua_setfield(L, -2, "check");

    c.lua_createtable(L, 0, 0);
    var files = bundle;
    var file: [*]const u8 = undefined;
    var data: [*]const u8 = undefined;
    var file_size: usize = 0;
    var size: usize = 0;
    while (next_file(&files, &file, &file_size, &data, &size)) {
        _ = c.lua_pushlstring(L, file, file_size);
        _ = c.lua_pushlstring(L, data, size);
        c.lua_rawset(L, -3);
    }
    // before the searcher for files, after it on a developer's device: phigros++/mods/ then overrides the built-in mods
    const place: c.lua_Integer = if (dev) 3 else 2;
    _ = c.lua_getglobal(L, "package");
    _ = c.lua_getfield(L, -1, "searchers");
    var i: c.lua_Integer = @intCast(c.lua_rawlen(L, -1));
    while (i >= place) : (i -= 1) {
        _ = c.lua_rawgeti(L, -1, i);
        c.lua_rawseti(L, -2, i + 1);
    }
    c.lua_pushvalue(L, -3);
    c.lua_pushcclosure(L, search, 1);
    c.lua_rawseti(L, -2, place);
    c.lua_settop(L, -3);
    c.lua_setfield(L, -2, "bundle");
    return bundle;
}
