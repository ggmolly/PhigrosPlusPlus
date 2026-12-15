//! the zig of libphigrospp: phigrospp.zig hooks il2cpp and runs the mods, importing the files it reaches
const std = @import("std");
const builtin = @import("builtin");

comptime {
    _ = @import("coo");
    _ = @import("phigrospp.zig");
}

pub const std_options: std.Options = .{ .logFn = log };

extern fn log_line(err: bool, format: [*:0]const u8, ...) void;
extern fn __android_log_write(priority: c_int, tag: [*:0]const u8, text: [*:0]const u8) c_int;
extern fn __android_log_print(priority: c_int, tag: [*:0]const u8, format: [*:0]const u8, ...) c_int;
extern fn snprintf(buffer: [*]u8, size: usize, format: [*:0]const u8, ...) c_int;
extern fn fprintf(file: *std.c.FILE, format: [*:0]const u8, ...) c_int;
extern fn setvbuf(file: *std.c.FILE, buffer: ?[*]u8, mode: c_int, size: usize) c_int;
extern fn rename(from: [*:0]const u8, to: [*:0]const u8) c_int;

/// log.txt in the phigros++ folder, with every line: reading the system log needs a computer and a cable. log.c writes
/// ios's lines in it
pub var log_file: ?*std.c.FILE = null;
comptime {
    @export(&log_file, .{ .name = "log_file", .visibility = .hidden });
}

/// opens root's log.txt, the last launch's kept as log.old.txt for when it crashed
pub fn open_log(root: [*:0]const u8) void {
    _ = std.c.mkdir(root, 0o755);
    var path: [1024]u8 = undefined;
    var old: [1024]u8 = undefined;
    _ = snprintf(&path, path.len, "%s/log.txt", root);
    _ = snprintf(&old, old.len, "%s/log.old.txt", root);
    _ = rename(@ptrCast(&path), @ptrCast(&old));
    log_file = std.c.fopen(@ptrCast(&path), "w");
    if (log_file) |file| _ = setvbuf(file, null, 1, 0); // _IOLBF: each line is written once it ends
}

/// a line as the c's LOGI or LOGE wrote it, printf's format and c arguments. nothing is copied, a lua string is
/// logged whole (on ios: log_line), "%s" alone goes to android's log as is
pub fn say(err: bool, comptime format: [*:0]const u8, args: anytype) void {
    const priority: c_int = if (err) 6 else 4;
    if (builtin.os.tag == .ios) {
        @call(.auto, log_line, .{ err, format } ++ args);
        return;
    }
    const mark: [*:0]const u8 = if (err) "E " else "";
    if (comptime std.mem.eql(u8, std.mem.span(format), "%s")) {
        _ = __android_log_write(priority, "phigros++", args[0]);
        if (log_file) |file| _ = fprintf(file, "%s%s\n", mark, args[0]);
    } else {
        _ = @call(.auto, __android_log_print, .{ priority, "phigros++", format } ++ args);
        if (log_file) |file| {
            var line: [4096]u8 = undefined;
            _ = @call(.auto, snprintf, .{ &line, line.len, format } ++ args);
            _ = fprintf(file, "%s%s\n", mark, @as([*:0]const u8, @ptrCast(&line)));
        }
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
