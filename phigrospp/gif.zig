//! decodes a GIF for a chart line drawn as one (extras.lua), since unity reads only png and jpg: every frame as a
//! browser shows it (palettes, transparency, disposal), laid out in one RGBA atlas the game uploads once
const std = @import("std");
const api = @import("coo").api;
const c = api.c;

// the atlas' largest side, which every gpu the game runs on takes
const SIDE = 4096;
// the most pixels of a GIF's screen (16 MB as RGBA), past it nothing is drawn
const CANVAS = 1 << 22;
// past either only the first frame is kept. WORK also caps the pixels decoded, against tiny files of huge frames
const FRAMES = 1024;
const WORK = 1 << 28;

const Frame = struct {
    x: u32 = 0,
    y: u32 = 0,
    width: u32 = 0,
    height: u32 = 0,
    colors: u32 = 0,
    delay: u32 = 0,
    disposal: u8 = 0,
    transparent: i16 = -1,
    interlaced: bool = false,
    palette: []const u8 = &.{},
    // where its LZW code size is, then sub-blocks
    data: usize = 0,
};

const Gif = struct {
    bytes: []const u8,
    at: usize,
    palette: []const u8 = &.{},
    width: u32,
    height: u32,
    colors: u32 = 0,
};

fn u16At(bytes: []const u8, at: usize) u32 {
    return @as(u32, bytes[at]) | @as(u32, bytes[at + 1]) << 8;
}

fn skipBlocks(bytes: []const u8, start: usize) usize {
    var at = start;
    while (at < bytes.len and bytes[at] != 0) {
        if (bytes.len - at <= bytes[at]) return bytes.len;
        at += @as(usize, bytes[at]) + 1;
    }
    return if (at < bytes.len) at + 1 else bytes.len;
}

// the next image with what its Graphic Control Extension says, null past the last. as the converter's length()
// (mods/fancharts/rpe.lua), an image whose data is cut short still counts
fn nextFrame(g: *Gif) ?Frame {
    const b = g.bytes;
    var f: Frame = .{};
    while (g.at < b.len) {
        const p = g.at;
        if (b[p] == 0x21 and b.len - p >= 2) {
            if (b[p + 1] == 0xF9 and b.len - p >= 7) {
                f.delay = u16At(b, p + 4) * 10;
                f.disposal = b[p + 3] >> 2 & 7;
                f.transparent = if (b[p + 3] & 1 != 0) b[p + 6] else -1;
            }
            g.at = skipBlocks(b, p + 2);
        } else if (b[p] == 0x2C and b.len - p >= 11) {
            f.x = u16At(b, p + 1);
            f.y = u16At(b, p + 3);
            f.width = u16At(b, p + 5);
            f.height = u16At(b, p + 7);
            f.interlaced = b[p + 9] & 0x40 != 0;
            f.palette = g.palette;
            f.colors = g.colors;
            f.data = p + 10;
            if (b[p + 9] & 0x80 != 0) {
                f.colors = @as(u32, 2) << @intCast(b[p + 9] & 7);
                if (b.len - f.data <= 3 * f.colors) return null;
                f.palette = b[f.data..][0 .. 3 * f.colors];
                f.data += 3 * f.colors;
            }
            g.at = skipBlocks(b, f.data + 1);
            return f;
        } else {
            return null;
        }
    }
    return null;
}

// where a frame's next pixel goes: rows in order, or in the four passes of an interlaced image
const Pen = struct {
    f: *const Frame,
    canvas: []u8,
    width: u32,
    height: u32,
    x: u32 = 0,
    y: u32 = 0,
    pass: u32 = 0,
    budget: *i64,
};

const START = [4]u32{ 0, 4, 2, 1 };
const STEP = [4]u32{ 8, 8, 4, 2 };

// false once the frame is full or the budget spent
fn put(p: *Pen, index: u8) bool {
    const f = p.f;
    const x = f.x + p.x;
    const y = f.y + p.y;
    if (x < p.width and y < p.height and index != f.transparent and index < f.colors) {
        const to = p.canvas[(@as(usize, y) * p.width + x) * 4 ..][0..4];
        to[0..3].* = f.palette[@as(usize, index) * 3 ..][0..3].*;
        to[3] = 255;
    }
    p.x += 1;
    if (p.x == f.width) {
        p.x = 0;
        if (!f.interlaced) {
            p.y += 1;
        } else {
            // the next row of this pass, or the first row of the next pass that has one
            p.y += STEP[p.pass];
            while (p.y >= f.height) {
                p.pass += 1;
                if (p.pass == 4) break;
                p.y = START[p.pass];
            }
        }
    }
    if (p.y >= f.height or p.pass >= 4) return false;
    p.budget.* -= 1;
    return p.budget.* > 0;
}

const Blocks = struct {
    bytes: []const u8,
    at: usize,
    left: u8 = 0,
};

fn nextByte(b: *Blocks) ?u8 {
    if (b.left == 0) {
        if (b.at >= b.bytes.len or b.bytes[b.at] == 0) return null;
        b.left = b.bytes[b.at];
        b.at += 1;
    }
    if (b.at >= b.bytes.len) return null;
    b.left -= 1;
    b.at += 1;
    return b.bytes[b.at - 1];
}

// a frame's LZW codes drawn as palette indices until its end, its last pixel or a code that can't be
fn draw(p: *Pen, bytes: []const u8, data: usize) void {
    const min = bytes[data];
    if (min < 2 or min > 8 or p.f.width == 0 or p.f.height == 0) return;
    var b: Blocks = .{ .bytes = bytes, .at = data + 1 };
    // prefix[k] < k for every code k made, so a chain ends below clear within stack's length
    var prefix: [4096]u16 = undefined;
    var suffix: [4096]u8 = undefined;
    var stack: [4097]u8 = undefined;
    const clear = @as(u16, 1) << @intCast(min);
    var next: u16 = clear + 2;
    var width: u5 = @intCast(min + 1);
    var prev: ?u16 = null;
    var first: u8 = 0;
    var n: u5 = 0;
    var bits: u32 = 0;
    while (true) {
        while (n < width) : (n += 8) {
            const byte = nextByte(&b) orelse return;
            bits |= @as(u32, byte) << n;
        }
        const code: u16 = @intCast(bits & ((@as(u32, 1) << width) - 1));
        bits >>= width;
        n -= width;
        if (code == clear) {
            next = clear + 2;
            width = @intCast(min + 1);
            prev = null;
            continue;
        }
        if (code == clear + 1 or code > next or (prev == null and code >= clear)) return;
        const last = prev orelse {
            prev = code;
            first = @intCast(code);
            if (!put(p, first)) return;
            continue;
        };
        var k = code;
        var top: usize = 0;
        // a code not in the table yet is the previous string and its own first index
        if (code == next) {
            stack[top] = first;
            top += 1;
            k = last;
        }
        while (k >= clear) : (k = prefix[k]) {
            stack[top] = suffix[k];
            top += 1;
        }
        first = @intCast(k);
        stack[top] = first;
        top += 1;
        while (top > 0) {
            top -= 1;
            if (!put(p, stack[top])) return;
        }
        if (next < 4096) {
            prefix[next] = last;
            suffix[next] = first;
            next += 1;
            if (next == @as(u32, 1) << width and width < 12) width += 1;
        }
        prev = code;
    }
}

// the canvas into frame i's cell of the atlas, shrunk k times by averaging, rows from the bottom as unity reads them
fn place(canvas: []const u8, width: u32, height: u32, k: u32, atlas: []u8, across: u32, cw: u32, ch: u32, i: u32) void {
    const columns = across / cw;
    const cell = (@as(usize, i / columns) * ch * across + @as(usize, i % columns) * cw) * 4;
    for (0..ch) |y| {
        var to = cell + (ch - 1 - y) * across * 4;
        if (k == 1) {
            @memcpy(atlas[to..][0 .. width * 4], canvas[y * width * 4 ..][0 .. width * 4]);
            continue;
        }
        for (0..cw) |x| {
            // colours weighted by their alpha, so transparent pixels don't darken an edge
            var sum = [4]u32{ 0, 0, 0, 0 };
            var n: u32 = 0;
            var sy = y * k;
            while (sy < y * k + k and sy < height) : (sy += 1) {
                var sx = x * k;
                while (sx < x * k + k and sx < width) : ({
                    sx += 1;
                    n += 1;
                }) {
                    const from = canvas[(sy * width + sx) * 4 ..][0..4];
                    for (0..3) |j| sum[j] += @as(u32, from[j]) * from[3];
                    sum[3] += from[3];
                }
            }
            for (0..3) |j| atlas[to + j] = if (sum[3] != 0) @intCast(sum[j] / sum[3]) else 0;
            atlas[to + 3] = @intCast(sum[3] / n);
            to += 4;
        }
    }
}

// gif(bytes, still, upload) -> width, frame width and height in the atlas, delays (ms), nothing if unreadable. upload(
// pixels, size, width, height) gets the RGBA atlas during the call: frame i at column i % columns, row i // columns
fn gif(L: ?*c.lua_State) callconv(.c) c_int {
    const bytes = api.bytes(L, 1);
    const still = c.lua_toboolean(L, 2) != 0;
    c.luaL_checktype(L, 3, c.LUA_TFUNCTION);
    if (bytes.len < 13 or !std.mem.eql(u8, bytes[0..4], "GIF8")) return 0;
    var g: Gif = .{ .bytes = bytes, .at = 13, .width = u16At(bytes, 6), .height = u16At(bytes, 8) };
    if (bytes[10] & 0x80 != 0) {
        g.colors = @as(u32, 2) << @intCast(bytes[10] & 7);
        if (bytes.len - g.at < 3 * g.colors) return 0;
        g.palette = bytes[g.at..][0 .. 3 * g.colors];
        g.at += 3 * g.colors;
    }
    if (g.width == 0 or g.height == 0 or g.width > SIDE or g.height > SIDE or g.width * g.height > CANVAS) return 0;
    const images = g.at;
    var delays: [FRAMES]u32 = undefined;
    var n: usize = 0;
    while (nextFrame(&g)) |f| : (n += 1) {
        if (n < FRAMES) delays[n] = f.delay;
    }
    if (n == 0) return 0;
    const pixels: usize = g.width * g.height;
    if (still or n > FRAMES or n * pixels > WORK) n = 1;

    var k: u32 = 1;
    var cw: u32 = undefined;
    var ch: u32 = undefined;
    var columns: u32 = undefined;
    var rows: u32 = undefined;
    while (true) : (k += 1) {
        cw = (g.width + k - 1) / k;
        ch = (g.height + k - 1) / k;
        columns = SIDE / cw;
        rows = (@as(u32, @intCast(n)) + columns - 1) / columns;
        if (rows * ch <= SIDE) break;
    }
    const across = @min(@as(u32, @intCast(n)), columns) * cw;
    const high = rows * ch;
    const canvas: ?[*]u8 = @ptrCast(std.c.calloc(pixels, 4));
    const saved: ?[*]u8 = if (n > 1) @ptrCast(std.c.malloc(pixels * 4)) else null;
    const atlas: ?[*]u8 = @ptrCast(std.c.calloc(across, @as(usize, high) * 4));
    if (canvas == null or (n > 1 and saved == null) or atlas == null) {
        std.c.free(canvas);
        std.c.free(saved);
        std.c.free(atlas);
        return 0;
    }
    const screen = canvas.?[0 .. pixels * 4];
    const cells = atlas.?[0 .. @as(usize, across) * high * 4];
    g.at = images;
    var budget: i64 = WORK;
    var i: u32 = 0;
    while (i < n) : (i += 1) {
        const f = nextFrame(&g) orelse break;
        const restore = f.disposal == 3 and i + 1 < n;
        if (restore) @memcpy(saved.?[0 .. pixels * 4], screen);
        var pen: Pen = .{ .f = &f, .canvas = screen, .width = g.width, .height = g.height, .budget = &budget };
        draw(&pen, bytes, f.data);
        place(screen, g.width, g.height, k, cells, across, cw, ch, i);
        if (restore) {
            @memcpy(screen, saved.?[0 .. pixels * 4]);
        } else if (f.disposal == 2) {
            const right = @min(f.x + f.width, g.width);
            var y = f.y;
            while (y < f.y + f.height and y < g.height) : (y += 1) {
                if (f.x < right) @memset(screen[(@as(usize, y) * g.width + f.x) * 4 .. (@as(usize, y) * g.width + right) * 4], 0);
            }
        }
    }
    std.c.free(canvas);
    std.c.free(saved);

    c.lua_pushvalue(L, 3);
    c.lua_pushlightuserdata(L, atlas);
    c.lua_pushinteger(L, @intCast(cells.len));
    c.lua_pushinteger(L, across);
    c.lua_pushinteger(L, high);
    const failed = c.lua_pcallk(L, 4, 0, 0, 0, null);
    std.c.free(atlas);
    if (failed != c.LUA_OK) return c.lua_error(L);
    c.lua_pushinteger(L, g.width);
    c.lua_pushinteger(L, cw);
    c.lua_pushinteger(L, ch);
    c.lua_createtable(L, @intCast(n), 0);
    for (delays[0..n], 1..) |delay, at| {
        c.lua_pushinteger(L, delay);
        c.lua_rawseti(L, -2, @intCast(at));
    }
    return 4;
}

export fn open_gif(L: ?*c.lua_State) void {
    api.set(L, "gif", gif);
}
