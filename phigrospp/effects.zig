//! a chart's shader effects handed from lua to the render thread, where gles.zig or metal.zig draws them
const std = @import("std");
const api = @import("coo").api;
const lua = api.c;

const HANDLE = "phigrospp.effects";

pub const Uniform = extern struct {
    name: [*c]u8,
    size: c_int, // its floats: 1, 2 or 4
    at: c_int, // where the backend sets it in its shader, -1 for nowhere
};

pub const Effect = extern struct {
    source: c_int, // its shader among the chart's
    count: c_int, // its uniforms
    floats: c_int, // and their floats
    global: bool,
    uniforms: [*c]Uniform,
};

pub const Chart = extern struct {
    sources: [*c][*c]u8, // GLSL on android, MSL on ios
    effects: [*c]Effect,
    ready: [*c]bool, // by source: whether the backend could make it, else its effects are left out
    order: [*c]c_int, // the offsets in frame of the effects a frame runs, in the order they run
    source_count: c_int,
    count: c_int,
    frame: [*c]f32, // the render thread's copy of the last frame
};

// a frame as take_frame gives it. fresh: the chart changed, so the backend drops what it made for the one before,
// then frees left
pub const Frame = extern struct {
    chart: [*c]Chart, // the chart to draw, none once lua closed it
    left: [*c]Chart,
    fresh: bool,
    floats: usize, // of chart.frame
    // the chart's time in seconds, the play area's share of the stage's width and where the stage is on the screen
    // (x, y, width, height from 0 to 1 from its bottom left)
    time: f32,
    area: f32,
    stage: [4]f32,
};

// where a frame with effects is drawn on a screen, in pixels: the stage's first column and row from the bottom left,
// its rows from the top, its size, the columns each side of the play area in it, and whether the passes start boxed in
// it (then what they leave of their targets is the screen)
pub const Place = extern struct { x: c_int, y: c_int, top: c_int, columns: c_int, rows: c_int, left: c_int, boxed: bool };
// the most shaders, effects or uniforms of an effect a chart may have, so every count and sum fits a c int
const MOST = 1 << 20;

extern fn strdup(text: [*c]const u8) ?[*:0]u8;

fn free(memory: anytype) void {
    std.c.free(@ptrCast(memory));
}

// what lua hands the render thread, under the lock. the render thread takes a chart and frees it once left
var lock: std.c.pthread_mutex_t = .{};
var shared: struct {
    chart: ?*Chart = null, // the chart set last if the render thread didn't take it yet
    fresh: bool = false, // a chart was set or left since the render thread last took one
    serial: c_int = 0, // the handle that may set frames: the last one made
    frame: ?[*]f32 = null, // for each effect on: its index from 1, then its uniforms' values
    floats: usize = 0,
    time: f32 = 0,
    area: f32 = 0,
    stage: [4]f32 = .{ 0, 0, 1, 1 },
} = .{};
// the render thread has something to do: a chart to build or free, or effects on. all it reads otherwise
var pending: std.atomic.Value(bool) = .init(false);
var drawn: ?*Chart = null; // the render thread's

pub fn free_chart(chart: ?*Chart) void {
    const ch = chart orelse return;
    for (0..@intCast(ch.source_count)) |i| free(ch.sources[i]);
    for (0..@intCast(ch.count)) |i| {
        for (0..@intCast(ch.effects[i].count)) |j| free(ch.effects[i].uniforms[j].name);
        free(ch.effects[i].uniforms);
    }
    free(ch.sources);
    free(ch.effects);
    free(ch.ready);
    free(ch.order);
    free(ch.frame);
    free(ch);
}

pub fn take_frame(f: *Frame) bool {
    if (!pending.load(.acquire)) return false;
    _ = std.c.pthread_mutex_lock(&lock);
    f.fresh = shared.fresh;
    f.left = null;
    if (f.fresh) {
        f.left = drawn;
        drawn = shared.chart;
        shared.chart = null;
        shared.fresh = false;
    }
    f.chart = drawn;
    f.floats = if (drawn != null) shared.floats else 0;
    if (f.floats != 0) @memcpy(drawn.?.frame[0..f.floats], shared.frame.?[0..f.floats]);
    f.time = shared.time;
    f.area = shared.area;
    f.stage = shared.stage;
    pending.store(f.floats > 0, .seq_cst);
    _ = std.c.pthread_mutex_unlock(&lock);
    return true;
}

// the effect a frame's value names from 1, null for none. a value out of range is refused before it becomes an int
fn named(ch: *const Chart, value: f32) ?usize {
    if (!(value >= 1 and value < @as(f64, @floatFromInt(ch.count)) + 1)) return null;
    const index: usize = @trunc(value);
    return index - 1;
}

// as Phira runs them: those over the play area, then the global ones, each kind in the chart's order. a frame cut
// short ends at its last whole effect
pub fn order(f: *const Frame) c_int {
    const ch: *Chart = f.chart;
    var count: c_int = 0;
    for ([_]bool{ false, true }) |global| {
        var i: usize = 0;
        while (i < f.floats and count < ch.count) {
            const index = named(ch, ch.frame[i]) orelse break;
            const e = &ch.effects[index];
            const floats: usize = @intCast(e.floats);
            if (floats >= f.floats - i) break;
            if (e.global == global and ch.ready[@intCast(e.source)]) {
                ch.order[@intCast(count)] = @intCast(i);
                count += 1;
            }
            i += 1 + floats;
        }
    }
    return count;
}

fn pixel(share: f32, size: c_int) c_int {
    return @trunc(share * @as(f32, @floatFromInt(size)) + 0.5);
}

// the stage is the screen, a band across its middle zoomed out (phigrospp.zoom) or a part of it (phigrospp.viewport),
// the play area a column across the stage
pub fn place(f: *const Frame, width: c_int, height: c_int) Place {
    const ch: *const Chart = f.chart;
    const s = f.stage;
    const x = pixel(s[0], width);
    const y = pixel(s[1], height);
    const columns = pixel(s[0] + s[2], width) - x;
    const rows = pixel(s[1] + s[3], height) - y;
    const left = pixel((1 - f.area) / 2, columns);
    return .{ .x = x, .y = y, .top = height - y - rows, .columns = columns, .rows = rows, .left = left, .boxed = left > 0 and !ch.effects[named(ch, ch.frame[@intCast(ch.order[0])]).?].global };
}

// what sends a chart's frames to the render thread. it owns the chart it makes until it hands it over
const Handle = struct {
    serial: c_int,
    made: ?*Chart,
    capacity: usize, // the floats of a frame with every effect on
};

// the chart's effects are no more drawn, unless a newer handle took over
fn close(L: ?*lua.lua_State) callconv(.c) c_int {
    const h = api.check(L, 1, Handle, HANDLE);
    _ = std.c.pthread_mutex_lock(&lock);
    if (h.serial != 0 and h.serial == shared.serial) {
        free_chart(shared.chart);
        shared.chart = null;
        shared.fresh = true;
        shared.floats = 0;
        pending.store(true, .seq_cst);
    }
    _ = std.c.pthread_mutex_unlock(&lock);
    h.serial = 0;
    return 0;
}

fn gc(L: ?*lua.lua_State) callconv(.c) c_int {
    _ = close(L);
    const h: *Handle = @ptrCast(@alignCast(lua.lua_touserdata(L, 1)));
    free_chart(h.made);
    return 0;
}

// handle:frame(time, values, n, area, x, y, width, height): the chart's time in seconds, its effects on as the n floats
// at values (stage:uniforms of coo: for each its index, then its uniforms' floats), the play area's share of the
// stage's width and where the stage is on the screen (from 0 to 1 from its bottom left)
fn frame(L: ?*lua.lua_State) callconv(.c) c_int {
    const h = api.check(L, 1, Handle, HANDLE);
    const time: f32 = @floatCast(lua.luaL_checknumber(L, 2));
    lua.luaL_checktype(L, 3, lua.LUA_TLIGHTUSERDATA);
    const values: ?[*]const f32 = @ptrCast(@alignCast(lua.lua_touserdata(L, 3)));
    const n = lua.luaL_checkinteger(L, 4);
    const area: f32 = @floatCast(lua.luaL_checknumber(L, 5));
    var stage: [4]f32 = undefined;
    for (&stage, 6..) |*v, i| v.* = @floatCast(lua.luaL_checknumber(L, @intCast(i)));
    if (!(n >= 0 and n <= h.capacity)) return lua.luaL_argerror(L, 4, "more values than the effects have");
    const floats: usize = @intCast(n);
    _ = std.c.pthread_mutex_lock(&lock);
    if (h.serial == shared.serial) {
        if (floats != 0) @memcpy(shared.frame.?[0..floats], values.?[0..floats]);
        shared.floats = floats;
        shared.time = time;
        shared.area = area;
        shared.stage = stage;
        pending.store(floats > 0 or shared.fresh, .seq_cst);
    }
    _ = std.c.pthread_mutex_unlock(&lock);
    return 0;
}

// the length of the table at i, refused past MOST
fn length(L: ?*lua.lua_State, i: c_int, arg: c_int) c_int {
    const n = lua.lua_rawlen(L, i);
    if (n > MOST) _ = lua.luaL_argerror(L, arg, "too many shaders, effects or uniforms");
    return @intCast(n);
}

// memory a chart owns, raising when there's none left (the c went on with null)
fn owned(L: ?*lua.lua_State, memory: ?*anyopaque) *anyopaque {
    return memory orelse {
        _ = lua.luaL_error(L, "not enough memory");
        unreachable;
    };
}

// effects(sources, effects): a chart's shaders (GLSL on android, MSL on ios) and its effects in its order, each
// { source = its shader's index, global = true or false, uniforms = { { name, floats (1, 2 or 4) }, ... } }. gives
// their handle. counts are set once what they count exists, so __gc frees a chart left halfway
fn effects(L: ?*lua.lua_State) callconv(.c) c_int {
    lua.luaL_checktype(L, 1, lua.LUA_TTABLE);
    lua.luaL_checktype(L, 2, lua.LUA_TTABLE);
    const h: *Handle = @ptrCast(@alignCast(lua.lua_newuserdatauv(L, @sizeOf(Handle), 0)));
    h.* = .{ .serial = 0, .made = null, .capacity = 0 };
    lua.luaL_setmetatable(L, HANDLE);
    h.made = @ptrCast(@alignCast(owned(L, std.c.calloc(1, @sizeOf(Chart)))));
    const ch = h.made.?;
    const source_count = length(L, 1, 1);
    const count = length(L, 2, 2);
    const n_sources: usize = @intCast(source_count);
    const n_effects: usize = @intCast(count);
    ch.sources = @ptrCast(@alignCast(owned(L, std.c.calloc(n_sources, @sizeOf(?[*:0]u8)))));
    ch.ready = @ptrCast(@alignCast(owned(L, std.c.calloc(n_sources, @sizeOf(bool)))));
    ch.source_count = source_count;
    ch.effects = @ptrCast(@alignCast(owned(L, std.c.calloc(n_effects, @sizeOf(Effect)))));
    ch.order = @ptrCast(@alignCast(owned(L, std.c.malloc(n_effects * @sizeOf(c_int)))));
    ch.count = count;
    for (0..n_sources) |i| {
        _ = lua.lua_rawgeti(L, 1, @intCast(i + 1));
        ch.sources[i] = @ptrCast(@alignCast(owned(L, strdup(lua.luaL_checklstring(L, -1, null)))));
        lua.lua_settop(L, -2);
    }
    for (0..n_effects) |i| {
        const e = &ch.effects[i];
        _ = lua.lua_rawgeti(L, 2, @intCast(i + 1));
        _ = lua.lua_getfield(L, -1, "source");
        const source = lua.luaL_checkinteger(L, -1);
        if (!(source >= 1 and source <= source_count)) _ = lua.luaL_argerror(L, 2, "an effect names no shader");
        e.source = @intCast(source - 1);
        _ = lua.lua_getfield(L, -2, "global");
        e.global = lua.lua_toboolean(L, -1) != 0;
        _ = lua.lua_getfield(L, -3, "uniforms");
        const uniforms = length(L, -1, 2);
        e.uniforms = @ptrCast(@alignCast(owned(L, std.c.calloc(@intCast(uniforms), @sizeOf(Uniform)))));
        e.count = uniforms;
        for (0..@intCast(uniforms)) |j| {
            const u = &e.uniforms[j];
            _ = lua.lua_rawgeti(L, -1, @intCast(j + 1));
            _ = lua.lua_rawgeti(L, -1, 2);
            const size = lua.luaL_checkinteger(L, -1);
            if (size != 1 and size != 2 and size != 4) _ = lua.luaL_argerror(L, 2, "a uniform is 1, 2 or 4 floats");
            u.size = @intCast(size);
            _ = lua.lua_rawgeti(L, -2, 1);
            u.name = @ptrCast(@alignCast(owned(L, strdup(lua.luaL_checklstring(L, -1, null)))));
            e.floats += u.size;
            lua.lua_settop(L, -4);
        }
        lua.lua_settop(L, -5);
        h.capacity += 1 + @as(usize, @intCast(e.floats));
    }
    ch.frame = @ptrCast(@alignCast(owned(L, std.c.malloc(h.capacity * @sizeOf(f32)))));
    const fresh: [*]f32 = @ptrCast(@alignCast(owned(L, std.c.malloc(h.capacity * @sizeOf(f32)))));
    _ = std.c.pthread_mutex_lock(&lock);
    free_chart(shared.chart);
    const old = shared.frame;
    shared.chart = ch;
    shared.frame = fresh;
    shared.floats = 0;
    shared.fresh = true;
    shared.serial += 1;
    h.serial = shared.serial;
    pending.store(true, .seq_cst);
    _ = std.c.pthread_mutex_unlock(&lock);
    h.made = null;
    free(old);
    return 1;
}

pub fn open_effects(L: ?*lua.lua_State) void {
    _ = lua.luaL_newmetatable(L, HANDLE);
    api.set(L, "__gc", gc);
    lua.lua_createtable(L, 0, 2);
    api.set(L, "frame", frame);
    api.set(L, "close", close);
    lua.lua_setfield(L, -2, "__index");
    lua.lua_settop(L, -2);
    api.set(L, "effects", effects);
}
