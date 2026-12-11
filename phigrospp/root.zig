//! the zig of libphigrospp, each file exporting the symbols the others call
const std = @import("std");
const builtin = @import("builtin");

comptime {
    _ = @import("coo");
    _ = @import("phigrospp.zig");
    _ = @import("gif.zig");
    _ = @import("effects.zig");
    _ = @import("sync.zig");
    _ = @import("bundle.zig");
    _ = @import("media.zig");
    if (builtin.os.tag == .ios) {
        _ = @import("ios.zig");
        _ = @import("metal.zig");
    } else {
        _ = @import("android.zig");
        _ = @import("gles.zig");
    }
}

pub const std_options: std.Options = .{ .logFn = log };

extern fn log_line(err: bool, format: [*:0]const u8, ...) void;
extern fn __android_log_write(priority: c_int, tag: [*:0]const u8, text: [*:0]const u8) c_int;
extern fn __android_log_print(priority: c_int, tag: [*:0]const u8, format: [*:0]const u8, ...) c_int;

/// a line as the c's LOGI or LOGE wrote it, printf's format and c arguments. nothing is copied, a lua string is
/// logged whole (on ios: log_line), "%s" alone goes to android's log as is
pub fn say(err: bool, comptime format: [*:0]const u8, args: anytype) void {
    const priority: c_int = if (err) 6 else 4;
    if (builtin.os.tag == .ios) {
        @call(.auto, log_line, .{ err, format } ++ args);
    } else if (comptime std.mem.eql(u8, std.mem.span(format), "%s")) {
        _ = __android_log_write(priority, "phigros++", args[0]);
    } else {
        _ = @call(.auto, __android_log_print, .{ priority, "phigros++", format } ++ args);
    }
}

// std.log's lines go where the c's LOGI and LOGE do, warnings and errors as LOGE. a line without arguments isn't copied
fn log(comptime level: std.log.Level, comptime _: @EnumLiteral(), comptime format: []const u8, args: anytype) void {
    const err = @backingInt(level) <= @backingInt(std.log.Level.warn);
    if (@typeInfo(@TypeOf(args)).@"struct".field_names.len == 0) return say(err, "%s", .{std.fmt.comptimePrint(format, .{})});
    var line: [4096]u8 = undefined;
    var writer: std.Io.Writer = .fixed(line[0 .. line.len - 1]);
    writer.print(format, args) catch {};
    line[writer.end] = 0;
    say(err, "%s", .{@as([*:0]const u8, @ptrCast(&line))});
}
