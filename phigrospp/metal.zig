//! a chart's shader effects on ios: gles.zig's passes in metal, in a command buffer of their own as unity presents
//! a frame (swizzled, which writes no code). metal takes no GLSL: glslang and SPIRV-Cross make it MSL first
const std = @import("std");
const c = @import("c");
const fx = @import("effects.zig");

const Id = ?*anyopaque;
const Sel = ?*anyopaque;
const nil: Id = null;
const Do = *const fn (Id, Sel) callconv(.c) void;

extern fn objc_msgSend() void;
extern fn sel_registerName(name: [*:0]const u8) Sel;
extern fn objc_getClass(name: [*:0]const u8) Id;
extern fn object_getClass(object: Id) Id;
extern fn class_getInstanceMethod(class: Id, selector: Sel) ?*anyopaque;
extern fn method_setImplementation(method: ?*anyopaque, implementation: Do) Do;
extern fn objc_autoreleasePoolPush() ?*anyopaque;
extern fn objc_autoreleasePoolPop(pool: ?*anyopaque) void;
extern fn strdup(text: [*c]const u8) ?[*:0]u8;

// objc_msgSend called as the method's own c function: arm64 passes variadic arguments elsewhere than fixed ones
fn send(comptime R: type, object: Id, selector: [*:0]const u8, args: anytype) R {
    const s = sel_registerName(selector);
    switch (args.len) {
        0 => return @as(*const fn (Id, Sel) callconv(.c) R, @ptrCast(&objc_msgSend))(object, s),
        1 => return @as(*const fn (Id, Sel, @TypeOf(args[0])) callconv(.c) R, @ptrCast(&objc_msgSend))(object, s, args[0]),
        2 => return @as(*const fn (Id, Sel, @TypeOf(args[0]), @TypeOf(args[1])) callconv(.c) R, @ptrCast(&objc_msgSend))(
            object,
            s,
            args[0],
            args[1],
        ),
        3 => return @as(
            *const fn (Id, Sel, @TypeOf(args[0]), @TypeOf(args[1]), @TypeOf(args[2])) callconv(.c) R,
            @ptrCast(&objc_msgSend),
        )(object, s, args[0], args[1], args[2]),
        4 => return @as(
            *const fn (Id, Sel, @TypeOf(args[0]), @TypeOf(args[1]), @TypeOf(args[2]), @TypeOf(args[3])) callconv(.c) R,
            @ptrCast(&objc_msgSend),
        )(object, s, args[0], args[1], args[2], args[3]),
        else => @compileError("send takes at most 4 arguments"),
    }
}

fn get(object: Id, selector: [*:0]const u8) Id {
    return send(Id, object, selector, .{});
}

fn number(object: Id, selector: [*:0]const u8) c_ulong {
    return send(c_ulong, object, selector, .{});
}

fn text(object: Id) [*:0]const u8 {
    return send([*:0]const u8, object, "UTF8String", .{});
}

const Viewport = extern struct { x: f64, y: f64, width: f64, height: f64, near: f64, far: f64 };

// metal's values: MTLTextureUsage (shader read, render target), MTLStorageModePrivate, MTLLoadAction,
// MTLStoreActionStore, MTLColorWriteMask, MTLPrimitiveTypeTriangleStrip, MTLSamplerMinMagFilterLinear...
const USAGE: c_ulong = 1 | 4;
const PRIVATE: c_ulong = 2;
const DONT_CARE: c_ulong = 0;
const LOAD: c_ulong = 1;
const STORE: c_ulong = 1;
const RGB: c_ulong = 0xE;
const ALL: c_ulong = 0xF;
const STRIP: c_ulong = 4;
const LINEAR: c_ulong = 1;
// ...MTLPipelineOptionArgumentInfo, MTLArgumentTypeBuffer and MTLDataType's floats
const ARGUMENT_INFO: c_ulong = 1;
const BUFFER = 0;
const FLOAT = 3;
const FLOAT2 = 4;
const FLOAT4 = 6;
const UNIFORMS = 4096; // the most bytes setFragmentBytes takes
const SAMPLERS = 16; // the textures a shader may read, each the screen (metal's most samplers)

// Phira's vertex shader as gles.zig's, upside down: the targets keep the stage's bottom row first, so that uv and
// gl_FragCoord read them as in GL. grab copies the screen's stage into a target, show a target back onto it
const BUILT_IN =
    \\#include <metal_stdlib>
    \\using namespace metal;
    \\struct Pass { float4 position [[position]]; float2 uv [[user(locn0)]]; };
    \\vertex Pass cover(uint id [[vertex_id]], constant float2 &scale [[buffer(0)]]) {
    \\  float2 p = float2(float(id & 1), float(id >> 1));
    \\  Pass out;
    \\  out.position = float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1);
    \\  out.uv = (p - 0.5) * scale + 0.5;
    \\  return out;
    \\}
    \\fragment float4 grab(Pass in [[stage_in]], texture2d<float> screen [[texture(0)]], constant uint2 &from [[buffer(0)]]) {
    \\  uint2 at = uint2(in.position.xy);
    \\  return float4(screen.read(uint2(from.x + at.x, screen.get_height() - from.y - 1 - at.y)).rgb, 1);
    \\}
    \\fragment float4 show(Pass in [[stage_in]], texture2d<float> stage [[texture(0)]], constant uint2 &to [[buffer(0)]]) {
    \\  uint2 at = uint2(in.position.xy);
    \\  return stage.read(uint2(at.x - to.x, stage.get_height() - 1 - (at.y - to.y)));
    \\}
    \\
;

// the render thread's own: the chart it draws and the objects drawing it, made for the screen's pixel format
const Gpu = struct {
    chart: [*c]fx.Chart = null,
    pipelines: [*]Id = undefined, // by source, nil for one that can't be made
    builtins: [*][3]c_int = undefined, // where each one's uniforms have time, screenSize and UVScale
    sizes: [*]c_ulong = undefined, // of each one's uniforms
    grab: Id = nil,
    show: Id = nil,
    sampler: Id = nil,
    targets: [2]Id = .{ nil, nil },
    format: c_ulong = 0,
    count: c_int = 0, // the pipelines
    width: c_int = 0, // the size of the targets
    height: c_int = 0,
    built: bool = false,
};
var gpu: Gpu = .{};

fn drop(object: Id) void {
    send(void, object, "release", .{});
}

fn why(@"error": Id) [*:0]const u8 {
    return text(get(@"error", "localizedDescription"));
}

fn string(chars: [*:0]const u8) Id {
    return send(Id, objc_getClass("NSString"), "stringWithUTF8String:", .{chars});
}

fn library(device: Id, source: [*:0]const u8) Id {
    var @"error": Id = nil;
    const made = send(Id, device, "newLibraryWithSource:options:error:", .{ string(source), nil, &@"error" });
    if (made == nil) std.log.err("a chart's shader is left out: {s}", .{why(@"error")});
    return made;
}

fn function(lib: Id, name: [*:0]const u8) Id {
    return send(Id, lib, "newFunctionWithName:", .{string(name)});
}

// fragment drawn over the quad, its reflection given when asked. nil when it can't be made
fn pipeline(device: Id, vertex: Id, fragment: Id, mask: c_ulong, reflection: ?*Id) Id {
    const described = get(objc_getClass("MTLRenderPipelineDescriptor"), "new");
    var @"error": Id = nil;
    send(void, described, "setVertexFunction:", .{vertex});
    send(void, described, "setFragmentFunction:", .{fragment});
    const color = send(Id, get(described, "colorAttachments"), "objectAtIndexedSubscript:", .{@as(c_ulong, 0)});
    send(void, color, "setPixelFormat:", .{gpu.format});
    send(void, color, "setWriteMask:", .{mask});
    const made = send(Id, device, "newRenderPipelineStateWithDescriptor:options:reflection:error:", .{
        described,
        if (reflection != null) ARGUMENT_INFO else 0,
        reflection,
        &@"error",
    });
    drop(described);
    if (made == nil) std.log.err("a chart's shader is left out: {s}", .{why(@"error")});
    return made;
}

// the members of the uniforms' block a pipeline's fragment function reads from buffer 0, and its size
fn block(reflection: Id, size: *c_ulong) Id {
    const arguments = get(reflection, "fragmentArguments");
    var i: c_ulong = 0;
    const n = number(arguments, "count");
    while (i < n) : (i += 1) {
        const argument = send(Id, arguments, "objectAtIndex:", .{i});
        if (number(argument, "type") == BUFFER and number(argument, "index") == 0) {
            size.* = number(argument, "bufferDataSize");
            return get(get(argument, "bufferStructType"), "members");
        }
    }
    size.* = 0;
    return nil;
}

// where a uniform of so many floats is in a block of size bytes, -1 when it isn't there as large or past what
// setFragmentBytes takes. SPIRV-Cross puts _ before a name metal has (noise)
fn member(members: Id, name: [*:0]const u8, floats: c_int, size: c_ulong) c_int {
    const @"type": c_ulong = switch (floats) {
        1 => FLOAT,
        2 => FLOAT2,
        else => FLOAT4,
    };
    var i: c_ulong = 0;
    const n = number(members, "count");
    while (i < n) : (i += 1) {
        const m = send(Id, members, "objectAtIndex:", .{i});
        const named = text(get(m, "name"));
        if (std.mem.orderZ(u8, named, name) == .eq or (named[0] == '_' and std.mem.orderZ(u8, named + 1, name) == .eq)) {
            const at = number(m, "offset");
            const end = @min(size, UNIFORMS);
            const fits = at < UNIFORMS and at + @as(c_ulong, @intCast(floats)) * 4 <= end;
            return if (number(m, "dataType") == @"type" and fits) @intCast(at) else -1;
        }
    }
    return -1;
}

// MSL out of SPIR-V for metal: its fragment function main0, uv in user(locn0), the uniforms' block in buffer 0 and the
// screen's texture and sampler at 0. null when it can't be made
fn cross(words: [*c]const c.SpvId, count: usize) ?[*:0]u8 {
    var context: c.spvc_context = null;
    var ir: c.spvc_parsed_ir = null;
    var compiler: c.spvc_compiler = null;
    var options: c.spvc_compiler_options = null;
    var made: [*c]const u8 = null;
    _ = c.spvc_context_create(&context);
    const ok = c.spvc_context_parse_spirv(context, words, count, &ir) == c.SPVC_SUCCESS and
        c.spvc_context_create_compiler(context, c.SPVC_BACKEND_MSL, ir, c.SPVC_CAPTURE_MODE_TAKE_OWNERSHIP, &compiler) == c.SPVC_SUCCESS and
        c.spvc_compiler_create_compiler_options(compiler, &options) == c.SPVC_SUCCESS and
        c.spvc_compiler_options_set_uint(options, c.SPVC_COMPILER_OPTION_MSL_VERSION, c.SPVC_MAKE_MSL_VERSION(2, 0, 0)) == c.SPVC_SUCCESS and
        c.spvc_compiler_install_compiler_options(compiler, options) == c.SPVC_SUCCESS and
        c.spvc_compiler_compile(compiler, &made) == c.SPVC_SUCCESS;
    const msl = if (ok) strdup(made) else null;
    if (!ok) std.log.err("a chart's shader is left out: {s}", .{std.mem.span(c.spvc_context_get_last_error_string(context))});
    c.spvc_context_destroy(context);
    return msl;
}

var started = false;

// Phira's GLSL ES 1.00 as MSL (to free), null when it can't be. glslang takes it as GLSL 1.40 under vulkan's relaxed
// rules, which keep varying and gl_FragColor and make its loose uniforms one block
fn translated(glsl: [*c]const u8) ?[*:0]u8 {
    const PREFIX = "#version 140\n#define texture2D texture\n#line 1\n";
    if (!started) started = c.glslang_initialize_process() != 0;
    const source = std.mem.span(glsl);
    const code: [*]u8 = @ptrCast(std.c.malloc(PREFIX.len + source.len + 1) orelse return null);
    @memcpy(code[0..PREFIX.len], PREFIX);
    const body = code[PREFIX.len..][0..source.len];
    @memcpy(body, source);
    code[PREFIX.len + source.len] = 0;
    // the chart's own #version lines become spaces wherever they are (comments may come first), as does a BOM
    if (std.mem.startsWith(u8, body, "\xef\xbb\xbf")) @memset(body[0..3], ' ');
    var line: usize = 0;
    while (true) {
        line = std.mem.findNonePos(u8, body, line, "\n \t") orelse body.len;
        if (line < body.len and body[line] == '#') {
            const word = std.mem.findNonePos(u8, body, line + 1, " \t") orelse body.len;
            if (std.mem.startsWith(u8, body[word..], "version"))
                @memset(body[line .. std.mem.findAnyPos(u8, body, line, "\r\n") orelse body.len], ' ');
        }
        line = std.mem.findScalarPos(u8, body, line, '\n') orelse break;
    }
    const rules = c.GLSLANG_MSG_SPV_RULES_BIT | c.GLSLANG_MSG_VULKAN_RULES_BIT;
    const input = std.mem.zeroInit(c.glslang_input_t, .{
        .language = c.GLSLANG_SOURCE_GLSL,
        .stage = c.GLSLANG_STAGE_FRAGMENT,
        .client = c.GLSLANG_CLIENT_VULKAN,
        .client_version = c.GLSLANG_TARGET_VULKAN_1_0,
        .target_language = c.GLSLANG_TARGET_SPV,
        .target_language_version = c.GLSLANG_TARGET_SPV_1_0,
        .code = code,
        .default_version = 140,
        .default_profile = c.GLSLANG_NO_PROFILE,
        .messages = rules,
        .resource = c.glslang_default_resource(),
    });
    const shader = c.glslang_shader_create(&input);
    const program = c.glslang_program_create();
    var msl: ?[*:0]u8 = null;
    c.glslang_shader_set_options(shader, c.GLSLANG_SHADER_AUTO_MAP_BINDINGS | c.GLSLANG_SHADER_AUTO_MAP_LOCATIONS |
        c.GLSLANG_SHADER_VULKAN_RULES_RELAXED);
    if (c.glslang_shader_preprocess(shader, &input) == 0 or c.glslang_shader_parse(shader, &input) == 0) {
        std.log.err("a chart's shader is left out: {s}", .{std.mem.span(c.glslang_shader_get_info_log(shader))});
    } else {
        c.glslang_program_add_shader(program, shader);
        if (c.glslang_program_link(program, rules) == 0 or c.glslang_program_map_io(program) == 0) {
            std.log.err("a chart's shader is left out: {s}", .{std.mem.span(c.glslang_program_get_info_log(program))});
        } else {
            c.glslang_program_SPIRV_generate(program, c.GLSLANG_STAGE_FRAGMENT);
            msl = cross(c.glslang_program_SPIRV_get_ptr(program), c.glslang_program_SPIRV_get_size(program));
        }
    }
    c.glslang_program_delete(program);
    c.glslang_shader_delete(shader);
    std.c.free(code);
    return msl;
}

fn array(comptime T: type, count: c_int) [*]T {
    return @ptrCast(@alignCast(std.c.calloc(@intCast(count), @sizeOf(T)).?));
}

// the chart's pipelines and what its passes draw with
fn build(device: Id, format: c_ulong) void {
    const chart = gpu.chart;
    gpu.format = format;
    gpu.built = true;
    gpu.count = chart.*.source_count;
    gpu.pipelines = array(Id, chart.*.source_count);
    gpu.builtins = array([3]c_int, chart.*.source_count);
    gpu.sizes = array(c_ulong, chart.*.source_count);
    const own = library(device, BUILT_IN);
    const quad = function(own, "cover");
    const grab = function(own, "grab");
    const show = function(own, "show");
    gpu.grab = pipeline(device, quad, grab, ALL, null);
    gpu.show = pipeline(device, quad, show, RGB, null);
    for (0..@intCast(chart.*.source_count)) |i| {
        const msl = translated(chart.*.sources[i]);
        const shader = if (msl) |m| library(device, m) else nil;
        const fragment = if (shader != nil) function(shader, "main0") else nil;
        var reflection: Id = nil;
        std.c.free(@ptrCast(msl));
        var made = if (fragment != nil) pipeline(device, quad, fragment, RGB, &reflection) else nil;
        var size: c_ulong = undefined;
        const members = block(reflection, &size);
        if (made != nil and size > UNIFORMS) {
            std.log.err("a chart's shader is left out: its uniforms take {d} bytes", .{size});
            drop(made);
            made = nil;
        }
        gpu.pipelines[i] = made;
        gpu.sizes[i] = size;
        chart.*.ready[i] = made != nil;
        gpu.builtins[i][0] = member(members, "time", 1, size);
        gpu.builtins[i][1] = member(members, "screenSize", 2, size);
        gpu.builtins[i][2] = member(members, "UVScale", 2, size);
        for (chart.*.effects[0..@intCast(chart.*.count)]) |*e| {
            if (e.source != i) continue;
            for (e.uniforms[0..@intCast(e.count)]) |*u| u.at = member(members, u.name, u.size, size);
        }
        drop(fragment);
        drop(shader);
    }
    drop(quad);
    drop(grab);
    drop(show);
    drop(own);
    const sampling = get(objc_getClass("MTLSamplerDescriptor"), "new");
    send(void, sampling, "setMinFilter:", .{LINEAR});
    send(void, sampling, "setMagFilter:", .{LINEAR});
    gpu.sampler = send(Id, device, "newSamplerStateWithDescriptor:", .{sampling});
    drop(sampling);
}

fn release() void {
    if (!gpu.built) return;
    for (gpu.pipelines[0..@intCast(gpu.count)]) |p| drop(p);
    drop(gpu.grab);
    drop(gpu.show);
    drop(gpu.sampler);
    drop(gpu.targets[0]);
    drop(gpu.targets[1]);
    std.c.free(@ptrCast(gpu.pipelines));
    std.c.free(@ptrCast(gpu.builtins));
    std.c.free(@ptrCast(gpu.sizes));
    gpu = .{ .chart = gpu.chart };
}

// c's conversion of an int to unsigned long
fn ulong(value: c_int) c_ulong {
    return @bitCast(@as(c_long, value));
}

fn resize(device: Id, width: c_int, height: c_int) void {
    const described = send(Id, objc_getClass("MTLTextureDescriptor"), "texture2DDescriptorWithPixelFormat:width:height:mipmapped:", .{
        gpu.format,
        ulong(width),
        ulong(height),
        false,
    });
    send(void, described, "setUsage:", .{USAGE});
    send(void, described, "setStorageMode:", .{PRIVATE});
    for (&gpu.targets) |*target| {
        drop(target.*);
        target.* = send(Id, device, "newTextureWithDescriptor:", .{described});
    }
    gpu.width = width;
    gpu.height = height;
}

// one pass of drawing over the viewport of target, reading from, with its fragment bytes
fn pass(buffer: Id, target: Id, load: c_ulong, drawing: Id, v: Viewport, scale: f32, from: Id, bytes: *const anyopaque, size: c_ulong) void {
    const described = get(objc_getClass("MTLRenderPassDescriptor"), "renderPassDescriptor");
    const color = send(Id, get(described, "colorAttachments"), "objectAtIndexedSubscript:", .{@as(c_ulong, 0)});
    send(void, color, "setTexture:", .{target});
    send(void, color, "setLoadAction:", .{load});
    send(void, color, "setStoreAction:", .{STORE});
    const encoder = send(Id, buffer, "renderCommandEncoderWithDescriptor:", .{described});
    const uv = [2]f32{ scale, 1 };
    send(void, encoder, "setRenderPipelineState:", .{drawing});
    send(void, encoder, "setViewport:", .{v});
    send(void, encoder, "setVertexBytes:length:atIndex:", .{ @as(*const anyopaque, &uv), @as(c_ulong, @sizeOf(@TypeOf(uv))), @as(c_ulong, 0) });
    // a shader's other samplers read the screen too, as they do in GL where every sampler starts on unit 0
    for (0..SAMPLERS) |i| {
        send(void, encoder, "setFragmentTexture:atIndex:", .{ from, @as(c_ulong, i) });
        send(void, encoder, "setFragmentSamplerState:atIndex:", .{ gpu.sampler, @as(c_ulong, i) });
    }
    if (size != 0) send(void, encoder, "setFragmentBytes:length:atIndex:", .{ bytes, size, @as(c_ulong, 0) });
    send(void, encoder, "drawPrimitives:vertexStart:vertexCount:", .{ STRIP, @as(c_ulong, 0), @as(c_ulong, 4) });
    send(void, encoder, "endEncoding", .{});
}

fn put(bytes: *[UNIFORMS]u8, at: c_int, values: [*]const f32, floats: c_int) void {
    if (at >= 0) @memcpy(bytes[@intCast(at)..][0 .. @as(usize, @intCast(floats)) * 4], std.mem.sliceAsBytes(values[0..@intCast(floats)]));
}

fn viewport(x: c_int, y: c_int, width: c_int, height: c_int) Viewport {
    return .{ .x = @floatFromInt(x), .y = @floatFromInt(y), .width = @floatFromInt(width), .height = @floatFromInt(height), .near = 0, .far = 1 };
}

// the screen's stage is copied into a target, then each pass reads the target the last one drew and draws into the
// other, and the last target is shown. passes over the play area draw only there, global ones over the whole stage
fn draw(buffer: Id, screen: Id, f: *const fx.Frame, count: c_int, width: c_int, height: c_int) void {
    const chart = f.chart;
    const p = fx.place(f, width, height);
    const grabbed = [2]c_uint{ @bitCast(p.x), @bitCast(p.y) };
    const shown = [2]c_uint{ @bitCast(p.x), @bitCast(p.top) };
    var from: usize = 0;
    if (p.columns != gpu.width or p.rows != gpu.height) resize(get(screen, "device"), p.columns, p.rows);
    for (0..@as(usize, @intFromBool(p.boxed)) + 1) |i|
        pass(buffer, gpu.targets[i], DONT_CARE, gpu.grab, viewport(0, 0, p.columns, p.rows), 1, screen, &grabbed, @sizeOf(@TypeOf(grabbed)));
    for (chart.*.order[0..@intCast(count)]) |at| {
        var values = chart.*.frame + @as(usize, @intCast(at));
        const e = &chart.*.effects[@as(usize, @trunc(values[0])) - 1];
        values += 1;
        const builtin = &gpu.builtins[@intCast(e.source)];
        const x: c_int = if (e.global) 0 else p.left;
        const size = [2]f32{ @floatFromInt(p.columns), @floatFromInt(p.rows) };
        const scale = [2]f32{ @as(f32, @floatFromInt(p.columns - 2 * x)) / @as(f32, @floatFromInt(p.columns)), 1 };
        const block_size = gpu.sizes[@intCast(e.source)];
        var bytes: [UNIFORMS]u8 = undefined;
        @memset(bytes[0..block_size], 0);
        for (e.uniforms[0..@intCast(e.count)]) |u| {
            put(&bytes, u.at, values, u.size);
            values += @intCast(u.size);
        }
        put(&bytes, builtin[0], @ptrCast(&f.time), 1);
        put(&bytes, builtin[1], &size, 2);
        put(&bytes, builtin[2], &scale, 2);
        pass(buffer, gpu.targets[1 - from], LOAD, gpu.pipelines[@intCast(e.source)], viewport(x, 0, p.columns - 2 * x, p.rows), scale[0], gpu.targets[from], &bytes, block_size);
        from = 1 - from;
    }
    pass(buffer, screen, LOAD, gpu.show, viewport(p.x, p.top, p.columns, p.rows), 1, gpu.targets[from], &shown, @sizeOf(@TypeOf(shown)));
}

// the drawables the effects were drawn over, until metal presents them: a frame's present may come while the one
// before is still on its way, and taking it for a frame of unity's would draw over it and present it again forever
var passing: [4]std.atomic.Value(Id) = @splat(.init(nil));

// takes a drawable out of passing, true when it was there
fn passed(drawable: Id) bool {
    for (&passing) |*slot| {
        if (slot.cmpxchgStrong(drawable, nil, .seq_cst, .seq_cst) == null) return true;
    }
    return false;
}

// puts a drawable in passing, false when it's full
fn pass_on(drawable: Id) bool {
    for (&passing) |*slot| {
        if (slot.cmpxchgStrong(nil, drawable, .seq_cst, .seq_cst) == null) return true;
    }
    return false;
}

// draws the effects over a drawable in a command buffer of unity's queue, true when they were (it then presents it)
fn effects(queue: Id, drawable: Id) bool {
    var f: fx.Frame = undefined;
    if (!fx.take_frame(&f)) return false;
    const pool = objc_autoreleasePoolPush();
    if (f.fresh) {
        release();
        fx.free_chart(f.left);
    }
    gpu.chart = f.chart;
    const screen = get(drawable, "texture");
    const format = number(screen, "pixelFormat");
    var count: c_int = 0;
    // unity's drawables are only drawn to: the layer's next ones can be read too
    if (f.chart != null and send(bool, screen, "isFramebufferOnly", .{})) {
        send(void, get(drawable, "layer"), "setFramebufferOnly:", .{false});
    } else if (f.chart != null) {
        if (gpu.built and gpu.format != format) release();
        if (!gpu.built) build(get(screen, "device"), format);
        count = fx.order(&f);
    }
    if (count != 0 and !pass_on(drawable)) count = 0;
    if (count != 0) {
        const buffer = get(queue, "commandBuffer");
        draw(buffer, screen, &f, count, @truncate(@as(c_long, @bitCast(number(screen, "width")))), @truncate(@as(c_long, @bitCast(number(screen, "height")))));
        send(void, buffer, "presentDrawable:", .{drawable});
        send(void, buffer, "commit", .{});
    }
    objc_autoreleasePoolPop(pool);
    return count != 0;
}

// unity 2022 commits a frame, then presents its drawable once it's scheduled: the effects are drawn there in a command
// buffer of their own, after the frame's on the queue it last committed to
var real_commit: Do = undefined;
var real_present: Do = undefined;
var committed: std.atomic.Value(Id) = .init(nil);

fn commit(buffer: Id, selector: Sel) callconv(.c) void {
    committed.store(get(buffer, "commandQueue"), .monotonic);
    real_commit(buffer, selector);
}

fn present(drawable: Id, selector: Sel) callconv(.c) void {
    const queue = committed.load(.monotonic);
    // the present of a drawable the effects were drawn over is the real one
    if (passed(drawable) or queue == nil or !effects(queue, drawable))
        real_present(drawable, selector);
}

var done = false;

pub const RTLD_DEFAULT: *anyopaque = @ptrFromInt(@as(usize, @bitCast(@as(isize, -2))));

// the command buffers' class is only known by making one
pub fn swizzle_present() void {
    if (done) return;
    done = true;
    const symbol = std.c.dlsym(RTLD_DEFAULT, "MTLCreateSystemDefaultDevice").?;
    const system_device: *const fn () callconv(.c) Id = @ptrCast(@alignCast(symbol));
    const pool = objc_autoreleasePoolPush();
    const device = system_device();
    const queue = get(device, "newCommandQueue");
    var method = class_getInstanceMethod(object_getClass(get(queue, "commandBuffer")), sel_registerName("commit"));
    real_commit = method_setImplementation(method, &commit);
    method = class_getInstanceMethod(objc_getClass("CAMetalDrawable"), sel_registerName("present"));
    real_present = method_setImplementation(method, &present);
    drop(queue);
    drop(device);
    objc_autoreleasePoolPop(pool);
}
