//! the zig of libphigrospp: each file exports the c symbols of the .c of the same name, listed in build.zig's PORTED
const std = @import("std");
const builtin = @import("builtin");
// old.<name>: -Dold named it, its .c is built in place of its .zig
const old = @import("old");

comptime {
    _ = @import("coo");
    if (!old.gif) _ = @import("gif.zig");
    if (!old.effects) _ = @import("effects.zig");
    if (builtin.os.tag != .ios and !old.gles) _ = @import("gles.zig");
    if (!old.sync) _ = @import("sync.zig");
    if (!old.bundle) _ = @import("bundle.zig");
    if (builtin.os.tag == .ios and !old.metal) _ = @import("metal.zig");
    if (!old.media) _ = @import("media.zig");
    if (builtin.os.tag != .ios and !old.android) _ = @import("android.zig");
    if (builtin.os.tag == .ios and !old.ios) _ = @import("ios.zig");
    if (!old.phigrospp) _ = @import("phigrospp.zig");
}

pub const std_options: std.Options = .{ .logFn = log };

extern fn log_line(err: bool, format: [*:0]const u8, ...) void;
extern fn __android_log_write(priority: c_int, tag: [*:0]const u8, text: [*:0]const u8) c_int;

// std.log's lines go where the c's LOGI and LOGE do, warnings and errors as LOGE
fn log(comptime level: std.log.Level, comptime _: @EnumLiteral(), comptime format: []const u8, args: anytype) void {
    var line: [4096]u8 = undefined;
    var writer: std.Io.Writer = .fixed(line[0 .. line.len - 1]);
    writer.print(format, args) catch {};
    line[writer.end] = 0;
    const text: [*:0]const u8 = @ptrCast(&line);
    const err = @backingInt(level) <= @backingInt(std.log.Level.warn);
    if (builtin.os.tag == .ios) log_line(err, "%s", text) else _ = __android_log_write(if (err) 6 else 4, "phigros++", text);
}
