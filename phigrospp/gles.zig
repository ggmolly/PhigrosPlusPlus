//! a chart's shader effects on android: Phira's full-screen passes run over each frame on unity's render thread,
//! before eglSwapBuffers shows it (android.zig)
const std = @import("std");
const c = @import("c");
const fx = @import("effects.zig");

// Phira's vertex shader (prpr/src/core/effect.rs) over a quad from (0, 0) to (1, 1): `uv` spans the part of the stage
// drawn over, (0, 0) at its bottom left
const VERTEX =
    \\attribute vec2 position;
    \\uniform vec2 UVScale;
    \\varying vec2 uv;
    \\void main() {
    \\  gl_Position = vec4(position * 2.0 - 1.0, 0.0, 1.0);
    \\  uv = (position - 0.5) * UVScale + 0.5;
    \\}
    \\
;
const QUAD = [_]c.GLfloat{ 0, 0, 1, 0, 0, 1, 1, 1 };

// the render thread's own: the chart it draws, and the objects drawing it in the context they live in
var gpu: struct {
    chart: ?*fx.Chart = null,
    programs: ?[*]c.GLuint = null, // by source, 0 for one that doesn't compile
    builtins: ?[*][3]c.GLint = null, // where each program has time, screenSize and UVScale
    vertex: c.GLuint = 0,
    buffer: c.GLuint = 0,
    array: c.GLuint = 0,
    textures: [2]c.GLuint = @splat(0),
    framebuffers: [2]c.GLuint = @splat(0),
    programs_count: usize = 0,
    width: c_int = 0, // the size of the targets, the stage's
    height: c_int = 0,
} = .{};
var built: std.atomic.Value(c.EGLContext) = .init(null); // the context of gpu's objects, none when there are none

// the GL state a pass changes, which unity keeps track of: saved before and put back after
const SWITCHES = [_]c.GLenum{
    c.GL_BLEND,          c.GL_CULL_FACE,            c.GL_DEPTH_TEST,               c.GL_DITHER,          c.GL_POLYGON_OFFSET_FILL,
    c.GL_RASTERIZER_DISCARD, c.GL_SAMPLE_ALPHA_TO_COVERAGE, c.GL_SAMPLE_COVERAGE, c.GL_SCISSOR_TEST, c.GL_STENCIL_TEST,
};

const State = struct {
    program: c.GLint,
    array: c.GLint,
    buffer: c.GLint,
    unpack: c.GLint,
    unit: c.GLint,
    texture: c.GLint,
    sampler: c.GLint,
    read: c.GLint,
    draw: c.GLint,
    viewport: [4]c.GLint,
    on: [SWITCHES.len]c.GLboolean,
    mask: [4]c.GLboolean,
    clear: [4]c.GLfloat,
};

// also leaves texture unit 0 active without a sampler, nothing unpacked from a buffer and every switch off
fn save(s: *State) void {
    c.glGetIntegerv(c.GL_CURRENT_PROGRAM, &s.program);
    c.glGetIntegerv(c.GL_VERTEX_ARRAY_BINDING, &s.array);
    c.glGetIntegerv(c.GL_ARRAY_BUFFER_BINDING, &s.buffer);
    c.glGetIntegerv(c.GL_PIXEL_UNPACK_BUFFER_BINDING, &s.unpack);
    c.glGetIntegerv(c.GL_ACTIVE_TEXTURE, &s.unit);
    c.glActiveTexture(c.GL_TEXTURE0);
    c.glGetIntegerv(c.GL_TEXTURE_BINDING_2D, &s.texture);
    c.glGetIntegerv(c.GL_SAMPLER_BINDING, &s.sampler);
    c.glGetIntegerv(c.GL_READ_FRAMEBUFFER_BINDING, &s.read);
    c.glGetIntegerv(c.GL_DRAW_FRAMEBUFFER_BINDING, &s.draw);
    c.glGetIntegerv(c.GL_VIEWPORT, &s.viewport);
    c.glGetBooleanv(c.GL_COLOR_WRITEMASK, &s.mask);
    c.glGetFloatv(c.GL_COLOR_CLEAR_VALUE, &s.clear);
    for (SWITCHES, &s.on) |switch_, *on| {
        on.* = c.glIsEnabled(switch_);
        c.glDisable(switch_);
    }
    c.glBindSampler(0, 0);
    c.glBindBuffer(c.GL_PIXEL_UNPACK_BUFFER, 0);
}

fn restore(s: *const State) void {
    for (SWITCHES, s.on) |switch_, on| if (on != 0) c.glEnable(switch_);
    c.glClearColor(s.clear[0], s.clear[1], s.clear[2], s.clear[3]);
    c.glColorMask(s.mask[0], s.mask[1], s.mask[2], s.mask[3]);
    c.glViewport(s.viewport[0], s.viewport[1], s.viewport[2], s.viewport[3]);
    c.glBindFramebuffer(c.GL_READ_FRAMEBUFFER, @bitCast(s.read));
    c.glBindFramebuffer(c.GL_DRAW_FRAMEBUFFER, @bitCast(s.draw));
    c.glBindSampler(0, @bitCast(s.sampler));
    c.glBindTexture(c.GL_TEXTURE_2D, @bitCast(s.texture));
    c.glActiveTexture(@bitCast(s.unit));
    c.glBindBuffer(c.GL_PIXEL_UNPACK_BUFFER, @bitCast(s.unpack));
    c.glBindBuffer(c.GL_ARRAY_BUFFER, @bitCast(s.buffer));
    c.glBindVertexArray(@bitCast(s.array));
    c.glUseProgram(@bitCast(s.program));
}

fn compile(kind: c.GLenum, source: [*c]const u8) c.GLuint {
    const shader = c.glCreateShader(kind);
    c.glShaderSource(shader, 1, &source, null);
    c.glCompileShader(shader);
    return shader;
}

// a chart's fragment shader with Phira's vertex shader, 0 when it doesn't compile or link: its effects are left out
fn linked(fragment: [*c]const u8) c.GLuint {
    const shader = compile(c.GL_FRAGMENT_SHADER, fragment);
    const program = c.glCreateProgram();
    var ok: c.GLint = undefined;
    var why = std.mem.zeroes([256]u8);
    c.glGetShaderiv(shader, c.GL_COMPILE_STATUS, &ok);
    if (ok != 0) {
        c.glAttachShader(program, gpu.vertex);
        c.glAttachShader(program, shader);
        c.glBindAttribLocation(program, 0, "position");
        c.glLinkProgram(program);
        c.glGetProgramiv(program, c.GL_LINK_STATUS, &ok);
        if (ok == 0) c.glGetProgramInfoLog(program, why.len, null, &why);
    } else {
        c.glGetShaderInfoLog(shader, why.len, null, &why);
    }
    c.glDeleteShader(shader);
    if (ok != 0) return program;
    std.log.err("a chart's shader is left out: {s}", .{std.mem.sliceTo(&why, 0)});
    c.glDeleteProgram(program);
    return 0;
}

// the chart's programs and what its passes draw with, in the current context
fn build(context: c.EGLContext) void {
    const ch = gpu.chart.?;
    const sources: usize = @intCast(ch.source_count);
    gpu.programs_count = sources;
    gpu.programs = @ptrCast(@alignCast(std.c.calloc(sources, @sizeOf(c.GLuint))));
    gpu.builtins = @ptrCast(@alignCast(std.c.calloc(sources, @sizeOf([3]c.GLint))));
    gpu.vertex = compile(c.GL_VERTEX_SHADER, VERTEX);
    for (0..sources) |i| {
        const program = linked(ch.sources[i]);
        gpu.programs.?[i] = program;
        ch.ready[i] = program != 0;
        if (program == 0) continue;
        gpu.builtins.?[i][0] = c.glGetUniformLocation(program, "time");
        gpu.builtins.?[i][1] = c.glGetUniformLocation(program, "screenSize");
        gpu.builtins.?[i][2] = c.glGetUniformLocation(program, "UVScale");
    }
    for (0..@intCast(ch.count)) |i| {
        const e = &ch.effects[i];
        const program = gpu.programs.?[@intCast(e.source)];
        for (0..@intCast(e.count)) |j|
            e.uniforms[j].at = if (program != 0) c.glGetUniformLocation(program, e.uniforms[j].name) else -1;
    }
    c.glGenBuffers(1, &gpu.buffer);
    c.glGenVertexArrays(1, &gpu.array);
    c.glBindVertexArray(gpu.array);
    c.glBindBuffer(c.GL_ARRAY_BUFFER, gpu.buffer);
    c.glBufferData(c.GL_ARRAY_BUFFER, @sizeOf(@TypeOf(QUAD)), &QUAD, c.GL_STATIC_DRAW);
    c.glEnableVertexAttribArray(0);
    c.glVertexAttribPointer(0, 2, c.GL_FLOAT, c.GL_FALSE, 0, null);
    c.glGenTextures(2, &gpu.textures);
    c.glGenFramebuffers(2, &gpu.framebuffers);
    for (gpu.textures) |texture| {
        c.glBindTexture(c.GL_TEXTURE_2D, texture);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_LINEAR);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, c.GL_CLAMP_TO_EDGE);
        c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, c.GL_CLAMP_TO_EDGE);
    }
    built.store(context, .seq_cst);
}

// drops gpu's objects: deleted when they're in the current context, else they're gone with theirs
fn release(current: bool) void {
    if (current) {
        for (0..gpu.programs_count) |i| c.glDeleteProgram(gpu.programs.?[i]);
        c.glDeleteShader(gpu.vertex);
        c.glDeleteBuffers(1, &gpu.buffer);
        c.glDeleteVertexArrays(1, &gpu.array);
        c.glDeleteTextures(2, &gpu.textures);
        c.glDeleteFramebuffers(2, &gpu.framebuffers);
    }
    std.c.free(gpu.programs);
    std.c.free(gpu.builtins);
    const chart = gpu.chart;
    gpu = .{ .chart = chart };
    built.store(null, .seq_cst);
}

// a target's alpha is 1, as Phira's targets have none: passes leave it
fn opaque_(i: usize) void {
    c.glBindFramebuffer(c.GL_DRAW_FRAMEBUFFER, gpu.framebuffers[i]);
    c.glColorMask(c.GL_FALSE, c.GL_FALSE, c.GL_FALSE, c.GL_TRUE);
    c.glClearColor(0, 0, 0, 1);
    c.glClear(c.GL_COLOR_BUFFER_BIT);
}

fn resize(width: c_int, height: c_int) void {
    gpu.width = width;
    gpu.height = height;
    for (0..2) |i| {
        c.glBindTexture(c.GL_TEXTURE_2D, gpu.textures[i]);
        c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_RGBA8, width, height, 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, null);
        c.glBindFramebuffer(c.GL_DRAW_FRAMEBUFFER, gpu.framebuffers[i]);
        c.glFramebufferTexture2D(c.GL_DRAW_FRAMEBUFFER, c.GL_COLOR_ATTACHMENT0, c.GL_TEXTURE_2D, gpu.textures[i], 0);
        opaque_(i);
    }
}

// the screen's stage is copied into a target, then each pass reads the target the last one drew and draws into the
// other, the last one onto the screen. passes over the play area draw only there, global ones over the whole stage
fn draw(f: *const fx.Frame, count: usize, width: c_int, height: c_int) void {
    const ch: *const fx.Chart = f.chart;
    const p = fx.place(f, width, height);
    var from: usize = 0;
    if (p.columns != gpu.width or p.rows != gpu.height) resize(p.columns, p.rows);
    c.glBindFramebuffer(c.GL_READ_FRAMEBUFFER, 0);
    for (0..@as(usize, @intFromBool(p.boxed)) + 1) |i| {
        c.glBindFramebuffer(c.GL_DRAW_FRAMEBUFFER, gpu.framebuffers[i]);
        c.glBlitFramebuffer(p.x, p.y, p.x + p.columns, p.y + p.rows, 0, 0, p.columns, p.rows, c.GL_COLOR_BUFFER_BIT, c.GL_NEAREST);
        opaque_(i);
    }
    c.glColorMask(c.GL_TRUE, c.GL_TRUE, c.GL_TRUE, c.GL_FALSE);
    c.glBindVertexArray(gpu.array);
    for (0..count) |i| {
        var values: [*]const f32 = ch.frame + @as(usize, @intCast(ch.order[i]));
        // order() took only frames naming an effect from 1 to the chart's count
        const index: usize = @trunc(values[0]);
        values += 1;
        const e = &ch.effects[index - 1];
        const source: usize = @intCast(e.source);
        const builtin = gpu.builtins.?[source];
        const last = i == count - 1;
        const x = if (e.global) 0 else p.left;
        c.glBindFramebuffer(c.GL_DRAW_FRAMEBUFFER, if (last) 0 else gpu.framebuffers[1 - from]);
        c.glBindTexture(c.GL_TEXTURE_2D, gpu.textures[from]);
        if (last) c.glViewport(p.x + x, p.y, p.columns - 2 * x, p.rows) else c.glViewport(x, 0, p.columns - 2 * x, p.rows);
        c.glUseProgram(gpu.programs.?[source]);
        for (0..@intCast(e.count)) |j| {
            const u = &e.uniforms[j];
            if (u.size == 1) c.glUniform1fv(u.at, 1, values) else if (u.size == 2) c.glUniform2fv(u.at, 1, values) else c.glUniform4fv(u.at, 1, values);
            values += @as(usize, @intCast(u.size));
        }
        c.glUniform1f(builtin[0], f.time);
        c.glUniform2f(builtin[1], @floatFromInt(p.columns), @floatFromInt(p.rows));
        c.glUniform2f(builtin[2], @as(f32, @floatFromInt(p.columns - 2 * x)) / @as(f32, @floatFromInt(p.columns)), 1);
        c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);
        from = 1 - from;
    }
}

pub fn draw_effects(display: ?*anyopaque, surface: ?*anyopaque) void {
    var f: fx.Frame = undefined;
    if (!fx.take_frame(&f)) return;
    const context = c.eglGetCurrentContext();
    var mine = context != null and context == built.load(.seq_cst);
    gpu.chart = f.chart;
    if (f.fresh) {
        release(mine);
        fx.free_chart(f.left);
        mine = false;
    }
    var width: c.EGLint = undefined;
    var height: c.EGLint = undefined;
    if (f.chart == null or context == null or c.eglGetCurrentSurface(c.EGL_DRAW) != surface or
        c.eglQuerySurface(display, surface, c.EGL_WIDTH, &width) == 0 or c.eglQuerySurface(display, surface, c.EGL_HEIGHT, &height) == 0)
        return;
    var s: State = undefined;
    save(&s);
    // objects made in another context are gone with it: unity made a new one
    if (!mine) {
        release(false);
        build(context);
    }
    const count = fx.order(&f);
    if (count != 0) draw(&f, @intCast(count), width, height);
    restore(&s);
}

pub fn lost_context(context: ?*anyopaque) void {
    _ = built.cmpxchgStrong(context, null, .seq_cst, .seq_cst);
}
