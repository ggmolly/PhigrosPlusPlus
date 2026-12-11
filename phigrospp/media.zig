//! decodes a song (opus in webm, ogg vorbis, or anything else the system reads) into samples for an AudioClip, since
//! the game has no audio decoder of its own. it runs on a thread so the game keeps drawing meanwhile
const std = @import("std");
const builtin = @import("builtin");
const api = @import("coo").api;
const c = api.c;
const State = api.State;
const Message = ?[*:0]const u8;

const DECODE_MT = "phigrospp.Decode";
// the most samples a song decodes to (20 minutes of 48 kHz stereo), as a file says how much to allocate
const MAX_SAMPLES = 20 * 60 * 48000 * 2;
const TOO_LONG = "longer than 20 minutes";
// what a decoder says of a file that isn't its own
const Other = error{Other};

const push_floats = @import("phigrospp.zig").push_floats;

const OpusDecoder = opaque {};
extern fn opus_decoder_create(fs: i32, channels: c_int, err: *c_int) ?*OpusDecoder;
extern fn opus_decode(st: *OpusDecoder, data: [*]const u8, len: i32, pcm: [*]i16, frame_size: c_int, fec: c_int) c_int;
extern fn opus_decoder_destroy(st: *OpusDecoder) void;

// tremor's OggVorbis_File is 864 bytes aligned on 8 on 64-bit targets, and only its address is used here
const OggVorbisFile = [864]u8;
const OvCallbacks = extern struct {
    read_func: *const fn (to: [*]u8, size: usize, count: usize, from: *[]const u8) callconv(.c) usize,
    seek_func: ?*const anyopaque = null,
    close_func: ?*const anyopaque = null,
    tell_func: ?*const anyopaque = null,
};
const VorbisInfo = extern struct { version: c_int, channels: c_int, rate: c_long };
const OV_HOLE = -3;
extern fn ov_open_callbacks(from: *[]const u8, vf: *align(8) OggVorbisFile, initial: ?[*]const u8, ibytes: c_long, callbacks: OvCallbacks) c_int;
extern fn ov_info(vf: *align(8) OggVorbisFile, link: c_int) *VorbisInfo;
extern fn ov_read(vf: *align(8) OggVorbisFile, buffer: [*]u8, length: c_int, bitstream: ?*c_int) c_long;
extern fn ov_clear(vf: *align(8) OggVorbisFile) c_int;

const Job = struct {
    thread: std.c.pthread_t = undefined,
    path: ?[*:0]u8 = null,
    err: Message = null,
    pcm: ?[*]i16 = null,
    samples: usize = 0,
    capacity: usize = 0,
    channels: i32 = 0,
    rate: i32 = 0,
    done: std.atomic.Value(bool) = .init(false),
    cancel: std.atomic.Value(bool) = .init(false),
    joined: bool = false,

    fn cancelled(job: *Job) bool {
        return job.cancel.load(.seq_cst);
    }

    fn join(job: *Job) void {
        if (job.joined) return;
        _ = std.c.pthread_join(job.thread, null);
        job.joined = true;
    }

    // __gc
    pub fn deinit(job: *Job) void {
        job.cancel.store(true, .seq_cst);
        job.join();
        std.c.free(job.pcm);
        std.c.free(job.path);
        job.pcm = null;
        job.path = null;
    }
};

// the first buffer, for the samples a file says it holds
fn reserve(job: *Job, samples: f64) Message {
    if (!(samples >= 0 and samples <= MAX_SAMPLES)) return TOO_LONG;
    job.capacity = @trunc(samples);
    job.pcm = @ptrCast(@alignCast(std.c.malloc(job.capacity * 2) orelse return "out of memory"));
    return null;
}

fn append(job: *Job, data: [*]const u8, size: usize) Message {
    const n = size / 2;
    if (n > MAX_SAMPLES - job.samples) return TOO_LONG;
    if (job.samples + n > job.capacity) {
        const capacity = (job.samples + n) * 2;
        job.pcm = @ptrCast(@alignCast(std.c.realloc(job.pcm, capacity * 2) orelse return "out of memory"));
        job.capacity = capacity;
    }
    @memcpy(@as([*]u8, @ptrCast(job.pcm.? + job.samples))[0 .. n * 2], data[0 .. n * 2]);
    job.samples += n;
    return null;
}

// matroska elements: the masters listed are entered, any other element is skipped
const EBML = 0x1A45DFA3;
const SEGMENT = 0x18538067;
const INFO = 0x1549A966;
const TRACKS = 0x1654AE6B;
const TRACK = 0xAE;
const CLUSTER = 0x1F43B675;
const GROUP = 0xA0;
const SCALE = 0x2AD7B1;
const DURATION = 0x4489;
const NUMBER = 0xD7;
const CODEC = 0x86;
const SIMPLE_BLOCK = 0xA3;
const BLOCK = 0xA1;
const PRIVATE = 0x63A2;

// an ebml number at bytes[at], its first byte's leading zeros tell its length. ids keep the length bit, sizes don't
fn vint(bytes: []const u8, at: *usize, id: bool, value: *u64) bool {
    if (at.* >= bytes.len or bytes[at.*] == 0) return false;
    const n: usize = @clz(bytes[at.*]) + 1;
    if (bytes.len - at.* < n) return false;
    value.* = if (id) bytes[at.*] else bytes[at.*] & (@as(u64, 0xFF) >> @intCast(n));
    for (bytes[at.* + 1 .. at.* + n]) |byte| value.* = value.* << 8 | byte;
    at.* += n;
    return true;
}

// decodes opus in webm in the process with libopus, the system's decoder is much slower on android. the encoder's
// first pre-skip samples are dropped, as players do
fn webm(job: *Job, file: []const u8) Other!Message {
    var head: ?[]const u8 = null; // OpusHead: "OpusHead", version, channels, pre-skip (u16le)...
    var id: u64 = 0;
    var size: u64 = 0;
    var number: u64 = 0;
    var track: u64 = 0;
    var scale: u64 = 1000000;
    var duration: f64 = 0; // in units of scale nanoseconds
    var skip: usize = 0;
    var decoder: ?*OpusDecoder = null;
    var frame: [5760 * 2]i16 = undefined; // 120 ms at 48 kHz, the longest an opus packet decodes to
    var why: Message = null;
    var at: usize = 0;
    var first = true;
    while (at < file.len and why == null and !job.cancelled()) : (first = false) {
        const read = vint(file, &at, true, &id) and vint(file, &at, false, &size);
        if (first and (!read or id != EBML)) return error.Other;
        if (!read) {
            why = "broken webm";
        } else if (id == SEGMENT or id == INFO or id == TRACKS or id == TRACK or id == CLUSTER or id == GROUP) {
            continue;
        } else if (size > file.len - at) {
            // also catches a leaf of unknown size, all ones
            why = "broken webm";
        }
        if (why != null) break;
        const packet = at + size;
        const data = file[at..packet];
        at = packet;
        var value: u64 = 0; // big endian, for the numbers below
        if (size <= 8) for (data) |byte| {
            value = value << 8 | byte;
        };
        if (id == NUMBER) {
            number = value;
        } else if (id == SCALE) {
            scale = value;
        } else if (id == DURATION and size == 4) {
            duration = @as(f32, @bitCast(@as(u32, @truncate(value))));
        } else if (id == DURATION and size == 8) {
            duration = @bitCast(value);
        } else if (id == CODEC and std.mem.eql(u8, data, "A_OPUS")) {
            track = number;
        } else if (id == PRIVATE and size >= 19 and std.mem.startsWith(u8, data, "OpusHead")) {
            head = data;
        } else if (id == SIMPLE_BLOCK or id == BLOCK) {
            if (decoder == null) {
                if (track == 0 or head == null) return error.Other;
                var err: c_int = 0;
                job.channels = head.?[9];
                job.rate = 48000;
                if (job.channels > 2) {
                    why = "more than 2 channels";
                } else if (opus_decoder_create(48000, job.channels, &err)) |created| {
                    decoder = created;
                    skip = @as(usize, head.?[10] | @as(u16, head.?[11]) << 8) * @as(usize, @intCast(job.channels));
                    why = reserve(job, (duration * @as(f64, @floatFromInt(scale)) / 1e9 * 48000 + 5760) * @as(f64, @floatFromInt(job.channels)));
                } else {
                    why = "opus failed";
                }
            }
            // the block's track, a 16-bit time and flags, then the packet when it isn't laced
            var block: usize = 0;
            if (why != null or !vint(data, &block, false, &number) or number != track) continue;
            if (data.len - block < 3 or data[block + 2] & 0x06 != 0) {
                why = "laced webm blocks";
                break;
            }
            block += 3;
            const length = std.math.cast(i32, data.len - block) orelse {
                why = "broken opus packet";
                break;
            };
            const got = opus_decode(decoder.?, data[block..].ptr, length, &frame, 5760, 0);
            if (got < 0) {
                why = "broken opus packet";
                break;
            }
            const samples = @as(usize, @intCast(got)) * @as(usize, @intCast(job.channels));
            const drop = @min(skip, samples);
            skip -= drop;
            why = append(job, @ptrCast(frame[drop..samples].ptr), (samples - drop) * 2);
        }
    }
    if (decoder) |d| opus_decoder_destroy(d);
    return why orelse if (decoder != null) null else "no audio";
}

fn readBytes(to: [*]u8, size: usize, count: usize, from: *[]const u8) callconv(.c) usize {
    const n = @min(from.len / size, count);
    @memcpy(to[0 .. n * size], from.*[0 .. n * size]);
    from.* = from.*[n * size ..];
    return n;
}

// decodes ogg vorbis in the process with tremor: ios doesn't read it and android's decoder is much slower
fn vorbis(job: *Job, file: []const u8) Other!Message {
    var bytes = file;
    var vf: OggVorbisFile align(8) = undefined;
    if (ov_open_callbacks(&bytes, &vf, null, 0, .{ .read_func = readBytes }) != 0) return error.Other;
    const info = ov_info(&vf, -1);
    job.channels = info.channels;
    job.rate = @truncate(info.rate);
    var buffer: [16384]u8 = undefined;
    var why: Message = null;
    var got: c_long = 1;
    while (why == null and got != 0 and !job.cancelled()) {
        got = ov_read(&vf, &buffer, buffer.len, null);
        if (got > 0) {
            why = append(job, &buffer, @intCast(got));
        } else if (got != 0 and got != OV_HOLE) {
            why = "broken vorbis"; // a hole is data lost in the file: what follows plays
        }
    }
    _ = ov_clear(&vf);
    return why;
}

const system = if (builtin.os.tag == .ios) ios else android;

const ios = struct {
    const AudioFile = opaque {};
    const Description = extern struct {
        mSampleRate: f64 = 0,
        mFormatID: u32 = 0,
        mFormatFlags: u32 = 0,
        mBytesPerPacket: u32 = 0,
        mFramesPerPacket: u32 = 0,
        mBytesPerFrame: u32 = 0,
        mChannelsPerFrame: u32 = 0,
        mBitsPerChannel: u32 = 0,
        mReserved: u32 = 0,
    };
    const Buffer = extern struct { mNumberChannels: u32, mDataByteSize: u32, mData: *anyopaque };
    const BufferList = extern struct { mNumberBuffers: u32, mBuffers: [1]Buffer };
    const FILE_DATA_FORMAT = fourcc("ffmt");
    const CLIENT_DATA_FORMAT = fourcc("cfmt");
    const LINEAR_PCM = fourcc("lpcm");
    const SIGNED_INTEGER = 1 << 2;
    const PACKED = 1 << 3;
    extern fn CFURLCreateFromFileSystemRepresentation(allocator: ?*anyopaque, buffer: [*]const u8, len: isize, directory: u8) ?*anyopaque;
    extern fn CFRelease(cf: *anyopaque) void;
    extern fn ExtAudioFileOpenURL(url: *anyopaque, file: *?*AudioFile) i32;
    extern fn ExtAudioFileGetProperty(file: *AudioFile, id: u32, size: *u32, data: *anyopaque) i32;
    extern fn ExtAudioFileSetProperty(file: *AudioFile, id: u32, size: u32, data: *const anyopaque) i32;
    extern fn ExtAudioFileRead(file: *AudioFile, frames: *u32, data: *BufferList) i32;
    extern fn ExtAudioFileDispose(file: *AudioFile) i32;

    fn fourcc(comptime code: *const [4]u8) u32 {
        return std.mem.readInt(u32, code, .big);
    }

    // any other format through the system's decoder, as 16-bit samples
    fn decode(job: *Job, fd: c_int, size: usize) Message {
        _ = fd;
        _ = size;
        const path = std.mem.span(job.path.?);
        const url = CFURLCreateFromFileSystemRepresentation(null, path.ptr, @intCast(path.len), 0) orelse return "unreadable file";
        var opened: ?*AudioFile = null;
        const status = ExtAudioFileOpenURL(url, &opened);
        CFRelease(url);
        if (status != 0) return "unreadable file";
        const file = opened.?;
        var buffer: [4096 * 8]i16 = undefined;
        var in: Description = .{};
        var n: u32 = @sizeOf(Description);
        var why: Message = if (ExtAudioFileGetProperty(file, FILE_DATA_FORMAT, &n, &in) != 0) "unreadable file" else null;
        const channels = in.mChannelsPerFrame;
        // a buffer holds a frame at least, the rate is an i32
        if (why == null and !(channels > 0 and channels <= buffer.len and in.mSampleRate > 0 and in.mSampleRate <= std.math.maxInt(i32)))
            why = "unreadable file";
        const bytes: u32 = 2 * @as(u32, @min(channels, buffer.len));
        const out: Description = .{
            .mSampleRate = in.mSampleRate, .mFormatID = LINEAR_PCM, .mChannelsPerFrame = channels,
            .mFormatFlags = SIGNED_INTEGER | PACKED, .mBitsPerChannel = 16,
            .mFramesPerPacket = 1, .mBytesPerFrame = bytes, .mBytesPerPacket = bytes,
        };
        if (why == null and ExtAudioFileSetProperty(file, CLIENT_DATA_FORMAT, @sizeOf(Description), &out) != 0)
            why = "decoder failed";
        if (why == null) {
            job.channels = @intCast(channels);
            job.rate = @trunc(in.mSampleRate);
        }
        var frames: u32 = 1;
        while (why == null and frames != 0 and !job.cancelled()) {
            frames = @sizeOf(@TypeOf(buffer)) / bytes;
            var list: BufferList = .{ .mNumberBuffers = 1, .mBuffers = .{.{ .mNumberChannels = channels, .mDataByteSize = frames * bytes, .mData = &buffer }} };
            why = if (ExtAudioFileRead(file, &frames, &list) != 0) "broken audio" else append(job, @ptrCast(&buffer), frames * bytes);
        }
        _ = ExtAudioFileDispose(file);
        return why;
    }
};

const android = struct {
    const Extractor = opaque {};
    const Format = opaque {};
    const Codec = opaque {};
    const BufferInfo = extern struct { offset: i32, size: i32, presentationTimeUs: i64, flags: u32 };
    const END_OF_STREAM = 4;
    const OUTPUT_FORMAT_CHANGED = -2;
    const WAIT_US = 1000; // for an output buffer of android's decoder, its input side never waits so it always has work
    extern const AMEDIAFORMAT_KEY_MIME: [*:0]const u8;
    extern const AMEDIAFORMAT_KEY_CHANNEL_COUNT: [*:0]const u8;
    extern const AMEDIAFORMAT_KEY_SAMPLE_RATE: [*:0]const u8;
    extern const AMEDIAFORMAT_KEY_DURATION: [*:0]const u8;
    extern fn AMediaExtractor_new() *Extractor;
    extern fn AMediaExtractor_delete(e: *Extractor) c_int;
    extern fn AMediaExtractor_setDataSourceFd(e: *Extractor, fd: c_int, offset: i64, length: i64) c_int;
    extern fn AMediaExtractor_getTrackCount(e: *Extractor) usize;
    extern fn AMediaExtractor_getTrackFormat(e: *Extractor, i: usize) *Format;
    extern fn AMediaExtractor_selectTrack(e: *Extractor, i: usize) c_int;
    extern fn AMediaExtractor_readSampleData(e: *Extractor, buffer: ?[*]u8, capacity: usize) isize;
    extern fn AMediaExtractor_getSampleTime(e: *Extractor) i64;
    extern fn AMediaExtractor_advance(e: *Extractor) bool;
    extern fn AMediaFormat_getString(f: *Format, name: [*:0]const u8, out: *?[*:0]const u8) bool;
    extern fn AMediaFormat_getInt32(f: *Format, name: [*:0]const u8, out: *i32) bool;
    extern fn AMediaFormat_getInt64(f: *Format, name: [*:0]const u8, out: *i64) bool;
    extern fn AMediaFormat_delete(f: *Format) c_int;
    extern fn AMediaCodec_createDecoderByType(mime: [*:0]const u8) ?*Codec;
    extern fn AMediaCodec_configure(codec: *Codec, format: *const Format, surface: ?*anyopaque, crypto: ?*anyopaque, flags: u32) c_int;
    extern fn AMediaCodec_start(codec: *Codec) c_int;
    extern fn AMediaCodec_stop(codec: *Codec) c_int;
    extern fn AMediaCodec_delete(codec: *Codec) c_int;
    extern fn AMediaCodec_dequeueInputBuffer(codec: *Codec, timeout_us: i64) isize;
    extern fn AMediaCodec_getInputBuffer(codec: *Codec, i: usize, size: *usize) ?[*]u8;
    extern fn AMediaCodec_queueInputBuffer(codec: *Codec, i: usize, offset: i64, size: usize, time: u64, flags: u32) c_int;
    extern fn AMediaCodec_dequeueOutputBuffer(codec: *Codec, info: *BufferInfo, timeout_us: i64) isize;
    extern fn AMediaCodec_getOutputBuffer(codec: *Codec, i: usize, size: *usize) ?[*]u8;
    extern fn AMediaCodec_releaseOutputBuffer(codec: *Codec, i: usize, render: bool) c_int;
    extern fn AMediaCodec_getOutputFormat(codec: *Codec) *Format;

    fn codec(job: *Job, extractor: *Extractor, format: *Format, mime: [*:0]const u8) Message {
        const decoder = AMediaCodec_createDecoderByType(mime) orelse return "no decoder";
        var err: Message = if (AMediaCodec_configure(decoder, format, null, null, 0) != 0 or AMediaCodec_start(decoder) != 0) "decoder failed" else null;
        var input = true;
        var output = true;
        while (err == null and output and !job.cancelled()) {
            const i = if (input) AMediaCodec_dequeueInputBuffer(decoder, 0) else -1;
            if (i >= 0) {
                var size: usize = 0;
                const buffer = AMediaCodec_getInputBuffer(decoder, @intCast(i), &size);
                const read = AMediaExtractor_readSampleData(extractor, buffer, size);
                input = read >= 0;
                const time: u64 = if (input) @bitCast(AMediaExtractor_getSampleTime(extractor)) else 0;
                _ = AMediaCodec_queueInputBuffer(decoder, @intCast(i), 0, if (input) @intCast(read) else 0, time, if (input) 0 else END_OF_STREAM);
                _ = AMediaExtractor_advance(extractor);
            }
            var info: BufferInfo = undefined;
            const o = AMediaCodec_dequeueOutputBuffer(decoder, &info, if (i >= 0) 0 else WAIT_US);
            if (o >= 0) {
                var size: usize = 0;
                const buffer = AMediaCodec_getOutputBuffer(decoder, @intCast(o), &size);
                const fits = info.offset >= 0 and info.size >= 0 and @as(usize, @intCast(info.offset)) + @as(usize, @intCast(info.size)) <= size;
                err = if (buffer == null or !fits) "decoder failed" else append(job, buffer.? + @as(usize, @intCast(info.offset)), @intCast(info.size));
                _ = AMediaCodec_releaseOutputBuffer(decoder, @intCast(o), false);
                output = info.flags & END_OF_STREAM == 0;
            } else if (o == OUTPUT_FORMAT_CHANGED) {
                // the decoder's own channel count and rate are the ones its samples have
                const out = AMediaCodec_getOutputFormat(decoder);
                var encoding: i32 = 2; // AudioFormat.ENCODING_PCM_16BIT
                _ = AMediaFormat_getInt32(out, AMEDIAFORMAT_KEY_CHANNEL_COUNT, &job.channels);
                _ = AMediaFormat_getInt32(out, AMEDIAFORMAT_KEY_SAMPLE_RATE, &job.rate);
                _ = AMediaFormat_getInt32(out, "pcm-encoding", &encoding);
                if (encoding != 2) err = "the decoder doesn't give 16-bit samples";
                _ = AMediaFormat_delete(out);
            }
        }
        _ = AMediaCodec_stop(decoder);
        _ = AMediaCodec_delete(decoder);
        return err;
    }

    // decodes the first audio track
    fn run(job: *Job, extractor: *Extractor) Message {
        var format: *Format = undefined;
        var mime: ?[*:0]const u8 = null;
        var i: usize = 0;
        const n = AMediaExtractor_getTrackCount(extractor);
        while (i < n and mime == null) : (i += 1) {
            format = AMediaExtractor_getTrackFormat(extractor, i);
            if (AMediaFormat_getString(format, AMEDIAFORMAT_KEY_MIME, &mime) and std.mem.startsWith(u8, std.mem.span(mime.?), "audio/")) {
                _ = AMediaExtractor_selectTrack(extractor, i);
            } else {
                mime = null;
                _ = AMediaFormat_delete(format);
            }
        }
        const audio = mime orelse return "no audio track";
        var duration: i64 = 0;
        _ = AMediaFormat_getInt32(format, AMEDIAFORMAT_KEY_CHANNEL_COUNT, &job.channels);
        _ = AMediaFormat_getInt32(format, AMEDIAFORMAT_KEY_SAMPLE_RATE, &job.rate);
        _ = AMediaFormat_getInt64(format, AMEDIAFORMAT_KEY_DURATION, &duration);
        const samples = @as(f64, @floatFromInt(duration)) / 1000000.0 * @as(f64, @floatFromInt(job.rate)) * @as(f64, @floatFromInt(job.channels));
        const err = reserve(job, samples + 4096) orelse codec(job, extractor, format, audio);
        _ = AMediaFormat_delete(format);
        return err;
    }

    // any other format through android's decoder, keeping the 16-bit samples it gives
    fn decode(job: *Job, fd: c_int, size: usize) Message {
        const extractor = AMediaExtractor_new();
        const err = if (AMediaExtractor_setDataSourceFd(extractor, fd, 0, @intCast(size)) != 0) "unreadable file" else run(job, extractor);
        _ = AMediaExtractor_delete(extractor);
        return err;
    }
};

fn decode(arg: ?*anyopaque) callconv(.c) ?*anyopaque {
    const job: *Job = @ptrCast(@alignCast(arg));
    const fd = std.c.open(job.path.?, .{ .CLOEXEC = true });
    const end = if (fd < 0) -1 else std.c.lseek(fd, 0, std.c.SEEK.END);
    const data = if (end < 0) std.c.MAP_FAILED else std.c.mmap(null, @intCast(end), .{ .READ = true }, .{ .TYPE = .PRIVATE }, fd, 0);
    if (data == std.c.MAP_FAILED) {
        job.err = "can't open the file";
    } else {
        const file = @as([*]const u8, @ptrCast(data))[0..@intCast(end)];
        job.err = webm(job, file) catch vorbis(job, file) catch system.decode(job, fd, file.len);
        if (job.cancelled()) {
            job.err = "cancelled";
            std.c.free(job.pcm);
            job.pcm = null;
        }
        _ = std.c.munmap(@alignCast(data), file.len);
    }
    if (fd >= 0) _ = std.c.close(fd);
    job.done.store(true, .seq_cst);
    return null;
}

// decode(path) -> a job, job:poll() -> nothing while it runs, then a float[] of the interleaved samples, the channel
// count and the sample rate (once, the samples are freed then). job:cancel() stops it without waiting for its thread
fn l_decode(L: ?*State) callconv(.c) c_int {
    const path = c.luaL_checklstring(L, 1, null);
    // its __gc has no thread to join until one starts
    const job = api.userdata(L, Job, DECODE_MT, .{ .joined = true });
    job.path = @ptrCast(std.c.strdup(@ptrCast(path)) orelse return api.raise(L, "not enough memory"));
    if (std.c.pthread_create(&job.thread, null, decode, job) != .SUCCESS) return c.luaL_error(L, "can't start decoding %s", path);
    job.joined = false;
    return 1;
}

fn l_poll(L: ?*State) callconv(.c) c_int {
    const job = api.check(L, 1, Job, DECODE_MT);
    if (!job.done.load(.seq_cst)) return 0;
    job.join();
    if (job.err) |err| return c.luaL_error(L, "%s: %s", job.path.?, err);
    const pcm = job.pcm orelse return c.luaL_error(L, "%s: already polled", job.path.?);
    const out = push_floats(L, job.samples);
    for (pcm[0..job.samples], out[0..job.samples]) |sample, *float| float.* = @as(f32, @floatFromInt(sample)) / 32768.0;
    std.c.free(job.pcm);
    job.pcm = null;
    c.lua_pushinteger(L, job.channels);
    c.lua_pushinteger(L, job.rate);
    return 3;
}

fn l_cancel(L: ?*State) callconv(.c) c_int {
    const job = api.check(L, 1, Job, DECODE_MT);
    job.cancel.store(true, .seq_cst);
    if (job.done.load(.seq_cst)) {
        job.join();
        std.c.free(job.pcm);
        job.pcm = null;
    }
    return 0;
}

pub fn open_media(L: ?*State) void {
    api.class(L, Job, DECODE_MT, &.{ .{ .name = "poll", .function = l_poll }, .{ .name = "cancel", .function = l_cancel } });
    api.set(L, "decode", l_decode);
}
