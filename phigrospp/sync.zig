//! what syncing with phigros.tools needs: randomness, sha-512, ed25519 keys and signatures (also checking the signed
//! chart manifests and the bundle), and x25519 for pairing a device. all keys and hashes are lua strings of raw bytes.
//! std.crypto gives tweetnacl's bytes, verify is tweetnacl's own as std's refuses keys and signatures it accepts
const std = @import("std");
const api = @import("coo").api;
const c = api.c;
const Curve = std.crypto.ecc.Edwards25519;
const Sha512 = std.crypto.hash.sha2.Sha512;
const X25519 = std.crypto.dh.X25519;

extern fn arc4random_buf(buf: ?*anyopaque, n: usize) void;

/// the public key of a seed, and the seed's sha-512 with its scalar clamped (crypto_sign_keypair's)
pub const Keys = struct { public: [32]u8, hash: [64]u8 };

pub fn keypair(seed: *const [32]u8) Keys {
    var keys: Keys = undefined;
    Sha512.hash(seed, &keys.hash, .{});
    Curve.scalar.clamp(keys.hash[0..32]);
    keys.public = base(keys.hash[0..32].*);
    return keys;
}

// tweetnacl's scalarbase then pack, which gives the neutral point's bytes where std refuses it
fn base(s: [32]u8) [32]u8 {
    return (Curve.basePoint.mul(s) catch Curve.identityElement).toBytes();
}

/// crypto_sign's 64 byte signature
pub fn sign(seed: *const [32]u8, message: []const u8) [64]u8 {
    const keys = keypair(seed);
    var hash: [64]u8 = undefined;
    var sha = Sha512.init(.{});
    sha.update(keys.hash[32..]);
    sha.update(message);
    sha.final(&hash);
    const nonce = Curve.scalar.reduce64(hash);
    var signature: [64]u8 = undefined;
    signature[0..32].* = base(nonce);
    sha = Sha512.init(.{});
    sha.update(signature[0..32]);
    sha.update(&keys.public);
    sha.update(message);
    sha.final(&hash);
    signature[32..].* = Curve.scalar.mulAdd(Curve.scalar.reduce64(hash), keys.hash[0..32].*, nonce);
    return signature;
}

// unpackneg's point: any y on the curve, canonical or not, x = 0 with the sign bit set too (std refuses only that)
fn key(public: *const [32]u8) error{InvalidEncoding}!Curve {
    var cleared = public.*;
    cleared[31] &= 0x7f;
    return Curve.fromBytes(public.*) catch Curve.fromBytes(cleared);
}

// tweetnacl's scalarmult: double and add over all 256 bits, in variable time as every value here is public
fn mul(p: Curve, s: [32]u8) Curve {
    var q = Curve.identityElement;
    var i: usize = 256;
    while (i > 0) {
        i -= 1;
        q = q.dbl();
        if ((s[i >> 3] >> @truncate(i)) & 1 != 0) q = q.add(p);
    }
    return q;
}

// crypto_sign_open's check once the key decoded: cofactorless, S taken whole (S >= L too), R compared as bytes
fn check(a: Curve, public: *const [32]u8, message: []const u8, signature: *const [64]u8) bool {
    var hash: [64]u8 = undefined;
    var sha = Sha512.init(.{});
    sha.update(signature[0..32]);
    sha.update(public);
    sha.update(message);
    sha.final(&hash);
    const r = mul(a.neg(), Curve.scalar.reduce64(hash)).add(mul(Curve.basePoint, signature[32..].*));
    return std.crypto.timing_safe.eql([32]u8, r.toBytes(), signature[0..32].*);
}

/// whether crypto_sign_open takes the signature
pub fn verify(public: *const [32]u8, message: []const u8, signature: *const [64]u8) bool {
    const a = key(public) catch return false;
    return check(a, public, message, signature);
}

/// crypto_scalarmult, of the base point when public is null: a low-order point gives 32 zero bytes as in tweetnacl
pub fn x25519(secret: *const [32]u8, public: ?*const [32]u8) [32]u8 {
    const point = if (public) |p| p.* else @as([32]u8, .{9} ++ @as([31]u8, @splat(0)));
    return X25519.scalarmult(secret.*, point) catch @splat(0);
}

// tweetnacl's crypto_sign_open, which bundle.zig calls: m holds the n - 64 bytes of the message when it returns 0
export fn crypto_sign_ed25519_tweet_open(m: [*]u8, mlen: *u64, sm: [*]const u8, n: u64, pk: *const [32]u8) c_int {
    mlen.* = std.math.maxInt(u64);
    if (n < 64) return -1;
    const a = key(pk) catch return -1;
    const message = sm[64..n];
    if (!check(a, pk, message, sm[0..64])) {
        @memset(m[0..message.len], 0);
        return -1;
    }
    std.mem.copyForwards(u8, m[0..message.len], message);
    mlen.* = message.len;
    return 0;
}

fn checkBytes(L: ?*c.lua_State, i: c_int, comptime size: usize) *const [size]u8 {
    const s = api.bytes(L, i);
    if (s.len != size) _ = c.luaL_argerror(L, i, "wrong length");
    return s[0..size];
}

fn l_random(L: ?*c.lua_State) callconv(.c) c_int {
    const n: usize = @bitCast(c.luaL_checkinteger(L, 1));
    var b: c.luaL_Buffer = undefined;
    arc4random_buf(c.luaL_buffinitsize(L, &b, n), n);
    c.luaL_pushresultsize(&b, n);
    return 1;
}

fn l_sha512(L: ?*c.lua_State) callconv(.c) c_int {
    var out: [64]u8 = undefined;
    Sha512.hash(api.bytes(L, 1), &out, .{});
    api.pushBytes(L, &out);
    return 1;
}

// keypair(seed) -> public key
fn l_keypair(L: ?*c.lua_State) callconv(.c) c_int {
    api.pushBytes(L, &keypair(checkBytes(L, 1, 32)).public);
    return 1;
}

// sign(seed, message) -> the 64 byte signature
fn l_sign(L: ?*c.lua_State) callconv(.c) c_int {
    const seed = checkBytes(L, 1, 32);
    api.pushBytes(L, &sign(seed, api.bytes(L, 2)));
    return 1;
}

// verify(public key, message, signature) -> whether the signature is the key's
fn l_verify(L: ?*c.lua_State) callconv(.c) c_int {
    const public = checkBytes(L, 1, 32);
    const signature = checkBytes(L, 3, 64);
    c.lua_pushboolean(L, @intFromBool(verify(public, api.bytes(L, 2), signature)));
    return 1;
}

// x25519(secret) -> public key, x25519(secret, public) -> shared secret
fn l_x25519(L: ?*c.lua_State) callconv(.c) c_int {
    const secret = checkBytes(L, 1, 32);
    api.pushBytes(L, &x25519(secret, if (c.lua_type(L, 2) <= c.LUA_TNIL) null else checkBytes(L, 2, 32)));
    return 1;
}

// adds crypto to the table on top of the stack
export fn open_sync(L: ?*c.lua_State) void {
    c.luaL_checkversion_(L, c.LUA_VERSION_NUM, c.LUAL_NUMSIZES);
    c.lua_createtable(L, 0, 6);
    api.set(L, "random", l_random);
    api.set(L, "sha512", l_sha512);
    api.set(L, "keypair", l_keypair);
    api.set(L, "sign", l_sign);
    api.set(L, "verify", l_verify);
    api.set(L, "x25519", l_x25519);
    c.lua_setfield(L, -2, "crypto");
}
