//! temporary (deleted at NJ): sync.zig gives tweetnacl's bytes and accepts exactly the signatures tweetnacl accepts
const std = @import("std");
const sync = @import("sync");
const c = @import("coo").api.c;
const Curve = std.crypto.ecc.Edwards25519;
const Ed25519 = std.crypto.sign.Ed25519;

extern fn tweet_open(m: [*]u8, mlen: *u64, sm: [*]const u8, n: u64, pk: *const [32]u8) c_int;
extern fn crypto_sign_ed25519_tweet_open(m: [*]u8, mlen: *u64, sm: [*]const u8, n: u64, pk: *const [32]u8) c_int;
extern fn crypto_sign_ed25519_tweet(sm: [*]u8, smlen: *u64, m: [*]const u8, n: u64, sk: *const [64]u8) c_int;
extern fn crypto_sign_ed25519_tweet_keypair(pk: *[32]u8, sk: *[64]u8) c_int;
extern fn crypto_scalarmult_curve25519_tweet(q: *[32]u8, n: *const [32]u8, p: *const [32]u8) c_int;
extern fn crypto_scalarmult_curve25519_tweet_base(q: *[32]u8, n: *const [32]u8) c_int;
extern fn crypto_hash_sha512_tweet(out: *[64]u8, m: [*]const u8, n: u64) c_int;

// crypto_sign_keypair draws its seed here: the seed given, as sync.c's keypair takes it
var drawn: [32]u8 = undefined;
export fn randombytes(out: [*]u8, n: u64) void {
    @memcpy(out[0..n], drawn[0..n]);
}

var failures: usize = 0;
fn expect(ok: bool, comptime what: []const u8, args: anytype) void {
    if (ok) return;
    failures += 1;
    if (failures < 20) std.debug.print("FAIL " ++ what ++ "\n", args);
}

fn hex(comptime n: usize, text: *const [2 * n]u8) [n]u8 {
    var bytes: [n]u8 = undefined;
    _ = std.fmt.hexToBytes(&bytes, text) catch unreachable;
    return bytes;
}

fn refKeys(seed: [32]u8) [64]u8 {
    var pk: [32]u8 = undefined;
    var sk: [64]u8 = undefined;
    drawn = seed;
    _ = crypto_sign_ed25519_tweet_keypair(&pk, &sk);
    return sk;
}

var buffer: [4096]u8 = undefined;
var opened: [4096]u8 = undefined;

fn refSign(seed: [32]u8, msg: []const u8) [64]u8 {
    const sk = refKeys(seed);
    var len: u64 = 0;
    _ = crypto_sign_ed25519_tweet(&buffer, &len, msg.ptr, msg.len, &sk);
    return buffer[0..64].*;
}

// counts per verdict, and where std's own verify and verifyStrict differ from tweetnacl's
var accepted: usize = 0;
var refused: usize = 0;
var std_differs: usize = 0;
var strict_differs: usize = 0;

// tweetnacl's verdict, which sync.verify and the exported open must both give, with the same message out
fn same(pk: [32]u8, msg: []const u8, sig: [64]u8) bool {
    @memcpy(buffer[0..64], &sig);
    @memcpy(buffer[64..][0..msg.len], msg);
    const n = msg.len + 64;
    var len: u64 = 0;
    var mine: [4096]u8 = @splat(0xaa);
    @memset(&opened, 0xaa);
    const ref = tweet_open(&opened, &len, &buffer, n, &pk) == 0;
    var mine_len: u64 = 0;
    const took = crypto_sign_ed25519_tweet_open(&mine, &mine_len, &buffer, n, &pk) == 0;
    expect(sync.verify(&pk, msg, &sig) == ref, "verify {x} {x}: tweetnacl {}", .{ pk, sig, ref });
    expect(took == ref and mine_len == len and std.mem.eql(u8, mine[0..msg.len], opened[0..msg.len]), "open {x}", .{pk});
    if (ref) accepted += 1 else refused += 1;
    const s: Ed25519.Signature = .fromBytes(sig);
    const key: ?Ed25519.PublicKey = Ed25519.PublicKey.fromBytes(pk) catch null;
    const loose = if (key) |k| if (s.verify(msg, k)) |_| true else |_| false else false;
    const strict = if (key) |k| if (s.verifyStrict(msg, k)) |_| true else |_| false else false;
    if (loose != ref) std_differs += 1;
    if (strict != ref) strict_differs += 1;
    return ref;
}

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

const L = hex(32, "edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010");

// the signature with S + L, when it still fits in 256 bits
fn plusL(sig: [64]u8) ?[64]u8 {
    var r = sig;
    var carry: u16 = 0;
    for (r[32..], L) |*b, l| {
        carry += @as(u16, b.*) + l;
        b.* = @truncate(carry);
        carry >>= 8;
    }
    return if (carry == 0) r else null;
}

fn sha(msg: []const u8) [64]u8 {
    var h: [64]u8 = undefined;
    _ = crypto_hash_sha512_tweet(&h, msg.ptr, msg.len);
    return h;
}

fn hram(r: [32]u8, pk: [32]u8, msg: []const u8) [32]u8 {
    var h: [64]u8 = undefined;
    var s = std.crypto.hash.sha2.Sha512.init(.{});
    s.update(&r);
    s.update(&pk);
    s.update(msg);
    s.final(&h);
    return Curve.scalar.reduce64(h);
}

pub fn main() void {
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();

    // rfc 8032 7.1: tests 1 to 3 and SHA(abc)
    const rfc8032 = [_]struct { seed: [32]u8, pk: [32]u8, msg: []const u8, sig: [64]u8 }{
        .{ .seed = hex(32, "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60"), .pk = hex(32, "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"), .msg = "", .sig = hex(64, "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b") },
        .{ .seed = hex(32, "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb"), .pk = hex(32, "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c"), .msg = &hex(1, "72"), .sig = hex(64, "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00") },
        .{ .seed = hex(32, "c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7"), .pk = hex(32, "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025"), .msg = &hex(2, "af82"), .sig = hex(64, "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a") },
        .{ .seed = hex(32, "833fe62409237b9d62ec77587520911e9a759cec1d19755b7da901b96dca3d42"), .pk = hex(32, "ec172b93ad5e563bf4932c70e1245034c35467ef2efd4d64ebf819683467e2bf"), .msg = &hex(64, "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"), .sig = hex(64, "dc2a4459e7369633a52b1bf277839a00201009a3efbf3ecb69bea2186c26b58909351fc9ac90b3ecfdfbc7c66431e0303dca179c138ac17ad9bef1177331a704") },
    };
    for (rfc8032) |v| {
        expect(std.mem.eql(u8, &sync.keypair(&v.seed).public, &v.pk) and std.mem.eql(u8, refKeys(v.seed)[32..], &v.pk), "rfc8032 key {x}", .{v.pk});
        expect(std.mem.eql(u8, &sync.sign(&v.seed, v.msg), &v.sig) and std.mem.eql(u8, &refSign(v.seed, v.msg), &v.sig), "rfc8032 sig {x}", .{v.pk});
        expect(same(v.pk, v.msg, v.sig), "rfc8032 verify {x}", .{v.pk});
    }

    // rfc 7748 5.2 and 6.1, then 1000 iterations
    const rfc7748 = [_][3][32]u8{
        .{ hex(32, "a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4"), hex(32, "e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c"), hex(32, "c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552") },
        .{ hex(32, "4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4169e7918ba0d"), hex(32, "e5210f12786811d3f4b7959d0538ae2c31dbe7106fc03c3efc4cd549c715a493"), hex(32, "95cbde9476e8907d7aade45cb4b873f88b595a68799fa152e6f8f7647aac7957") },
        .{ hex(32, "77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"), hex(32, "0900000000000000000000000000000000000000000000000000000000000000"), hex(32, "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a") },
        .{ hex(32, "5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb"), hex(32, "0900000000000000000000000000000000000000000000000000000000000000"), hex(32, "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f") },
        .{ hex(32, "77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"), hex(32, "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f"), hex(32, "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742") },
    };
    for (rfc7748) |v| {
        var ref: [32]u8 = undefined;
        _ = crypto_scalarmult_curve25519_tweet(&ref, &v[0], &v[1]);
        expect(std.mem.eql(u8, &sync.x25519(&v[0], &v[1]), &v[2]) and std.mem.eql(u8, &ref, &v[2]), "rfc7748 {x}", .{v[2]});
    }
    expect(std.mem.eql(u8, &sync.x25519(&rfc7748[2][0], null), &rfc7748[2][2]), "rfc7748 base", .{});
    var k: [32]u8 = rfc7748[2][1];
    var u = k;
    for (0..1000) |i| {
        const next = sync.x25519(&k, &u);
        u = k;
        k = next;
        if (i == 0) expect(std.mem.eql(u8, &k, &hex(32, "422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079")), "rfc7748 1 iteration", .{});
    }
    expect(std.mem.eql(u8, &k, &hex(32, "684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51")), "rfc7748 1000 iterations", .{});

    // 1000 random seeds and messages
    var plus_l: usize = 0;
    for (0..1000) |_| {
        var seed: [32]u8 = undefined;
        random.bytes(&seed);
        var msg_buf: [300]u8 = undefined;
        const msg = msg_buf[0..random.uintAtMost(usize, msg_buf.len)];
        random.bytes(msg);
        const pk = sync.keypair(&seed).public;
        expect(std.mem.eql(u8, &pk, refKeys(seed)[32..]), "keypair {x}", .{seed});
        const sig = sync.sign(&seed, msg);
        expect(std.mem.eql(u8, &sig, &refSign(seed, msg)), "sign {x}", .{seed});
        expect(same(pk, msg, sig), "own signature {x}", .{seed});
        if (plusL(sig)) |s| {
            plus_l += 1;
            expect(same(pk, msg, s), "S + L {x}", .{seed});
        }
        var flipped = sig;
        flipped[random.uintLessThan(usize, 64)] ^= @as(u8, 1) << random.int(u3);
        _ = same(pk, msg, flipped);
        if (msg.len > 0) {
            msg[random.uintLessThan(usize, msg.len)] ^= 1;
            _ = same(pk, msg, sig);
        }
        var other: [32]u8 = undefined;
        random.bytes(&other);
        _ = same(other, msg, sig);
        expect(std.mem.eql(u8, &sync.x25519(&seed, null), &blk: {
            var r: [32]u8 = undefined;
            _ = crypto_scalarmult_curve25519_tweet_base(&r, &seed);
            break :blk r;
        }), "x25519 base {x}", .{seed});
        var ref: [32]u8 = undefined;
        _ = crypto_scalarmult_curve25519_tweet(&ref, &seed, &other);
        expect(std.mem.eql(u8, &sync.x25519(&seed, &other), &ref), "x25519 {x} {x}", .{ seed, other });
        var h: [64]u8 = undefined;
        std.crypto.hash.sha2.Sha512.hash(msg, &h, .{});
        expect(std.mem.eql(u8, &h, &sha(msg)), "sha512", .{});
    }
    std.debug.print("random: {} signatures took with S + L\n", .{plus_l});

    // x25519's low-order points (libsodium's list), with the high bit set too: 32 zero bytes from both
    const low = [_][32]u8{
        @splat(0),
        hex(32, "0100000000000000000000000000000000000000000000000000000000000000"),
        hex(32, "e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800"),
        hex(32, "5f9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f1157"),
        hex(32, "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f"),
        hex(32, "edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f"),
        hex(32, "eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f"),
    };
    for (low) |point| for ([_]u8{ 0, 0x80 }) |high| for (0..8) |_| {
        var p = point;
        p[31] |= high;
        var secret: [32]u8 = undefined;
        random.bytes(&secret);
        var ref: [32]u8 = undefined;
        _ = crypto_scalarmult_curve25519_tweet(&ref, &secret, &p);
        const zero: [32]u8 = @splat(0);
        expect(std.mem.eql(u8, &sync.x25519(&secret, &p), &zero) and std.mem.eql(u8, &ref, &zero), "x25519 low order {x}", .{p});
    };

    // "taming the many eddsas" (std's own vectors): each class against tweetnacl
    const taming = [_][3][]const u8{
        .{ "8c93255d71dcab10e8f379c26200f3c7bd5f09d9bc3068d3ef4edeb4853022b6", "c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac03fa", "c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a0000000000000000000000000000000000000000000000000000000000000000" },
        .{ "9bd9f44f4dcc75bd531b56b2cd280b0bb38fc1cd6d1230e14861d861de092e79", "c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac03fa", "f7badec5b8abeaf699583992219b7b223f1df3fbbea919844e3f7c554a43dd43a5bb704786be79fc476f91d3f3f89b03984d8068dcf1bb7dfc6637b45450ac04" },
        .{ "aebf3f2601a0c8c5d39cc7d8911642f740b78168218da8471772b35f9d35b9ab", "f7badec5b8abeaf699583992219b7b223f1df3fbbea919844e3f7c554a43dd43", "c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac03fa8c4bd45aecaca5b24fb97bc10ac27ac8751a7dfe1baff8b953ec9f5833ca260e" },
        .{ "9bd9f44f4dcc75bd531b56b2cd280b0bb38fc1cd6d1230e14861d861de092e79", "cdb267ce40c5cd45306fa5d2f29731459387dbf9eb933b7bd5aed9a765b88d4d", "9046a64750444938de19f227bb80485e92b83fdb4b6506c160484c016cc1852f87909e14428a7a1d62e9f22f3d3ad7802db02eb2e688b6c52fcd6648a98bd009" },
        .{ "e47d62c63f830dc7a6851a0b1f33ae4bb2f507fb6cffec4011eaccd55b53f56c", "cdb267ce40c5cd45306fa5d2f29731459387dbf9eb933b7bd5aed9a765b88d4d", "160a1cb0dc9c0258cd0a7d23e94d8fa878bcb1925f2c64246b2dee1796bed5125ec6bc982a269b723e0668e540911a9a6a58921d6925e434ab10aa7940551a09" },
        .{ "e47d62c63f830dc7a6851a0b1f33ae4bb2f507fb6cffec4011eaccd55b53f56c", "cdb267ce40c5cd45306fa5d2f29731459387dbf9eb933b7bd5aed9a765b88d4d", "21122a84e0b5fca4052f5b1235c80a537878b38f3142356b2c2384ebad4668b7e40bc836dac0f71076f9abe3a53f9c03c1ceeeddb658d0030494ace586687405" },
        .{ "85e241a07d148b41e47d62c63f830dc7a6851a0b1f33ae4bb2f507fb6cffec40", "442aad9f089ad9e14647b1ef9099a1ff4798d78589e66f28eca69c11f582a623", "e96f66be976d82e60150baecff9906684aebb1ef181f67a7189ac78ea23b6c0e547f7690a0e2ddcd04d87dbc3490dc19b3b3052f7ff0538cb68afb369ba3a514" },
        .{ "85e241a07d148b41e47d62c63f830dc7a6851a0b1f33ae4bb2f507fb6cffec40", "442aad9f089ad9e14647b1ef9099a1ff4798d78589e66f28eca69c11f582a623", "8ce5b96c8f26d0ab6c47958c9e68b937104cd36e13c33566acd2fe8d38aa19427e71f98a473474f2f13f06f97c20d58cc3f54b8bd0d272f42b695dd7e89a8c22" },
        .{ "9bedc267423725d473888631ebf45988bad3db83851ee85c85e241a07d148b41", "f7badec5b8abeaf699583992219b7b223f1df3fbbea919844e3f7c554a43dd43", "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff03be9678ac102edcd92b0210bb34d7428d12ffc5df5f37e359941266a4e35f0f" },
        .{ "9bedc267423725d473888631ebf45988bad3db83851ee85c85e241a07d148b41", "f7badec5b8abeaf699583992219b7b223f1df3fbbea919844e3f7c554a43dd43", "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffca8c5b64cd208982aa38d4936621a4775aa233aa0505711d8fdcfdaa943d4908" },
        .{ "e96b7021eb39c1a163b6da4e3093dcd3f21387da4cc4572be588fafae23c155b", "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff", "a9d55260f765261eb9b84e106f665e00b867287a761990d7135963ee0a7d59dca5bb704786be79fc476f91d3f3f89b03984d8068dcf1bb7dfc6637b45450ac04" },
        .{ "39a591f5321bbe07fd5a23dc2f39d025d74526615746727ceefd6e82ae65c06f", "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff", "a9d55260f765261eb9b84e106f665e00b867287a761990d7135963ee0a7d59dca5bb704786be79fc476f91d3f3f89b03984d8068dcf1bb7dfc6637b45450ac04" },
    };
    std.debug.print("taming:", .{});
    for (taming) |v| std.debug.print(" {}", .{same(hex(32, v[1][0..64]), &hex(32, v[0][0..64]), hex(64, v[2][0..128]))});
    std.debug.print("\n", .{});

    // the 8 small-order points, each in every encoding tweetnacl decodes (y + p below 2^255, x = 0 with the sign
    // bit set), as keys with signatures made to pass the cofactorless check
    const q8 = Curve.fromBytes(hex(32, "26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05")) catch unreachable;
    var torsion: [8]Curve = undefined;
    torsion[0] = Curve.identityElement;
    for (1..8) |i| torsion[i] = torsion[i - 1].add(q8);
    const eight = torsion[7].add(q8);
    expect(!(torsion[4].x.isZero() and torsion[4].y.equivalent(torsion[4].z)) and eight.x.isZero() and eight.y.equivalent(eight.z), "q8 has order 8", .{});
    const p = hex(32, "edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f");
    var encodings: usize = 0;
    for (torsion) |t| {
        const canonical = t.toBytes();
        var forms: [4][32]u8 = undefined;
        var n: usize = 0;
        forms[n] = canonical;
        n += 1;
        var y = canonical;
        y[31] &= 0x7f;
        if (std.mem.readInt(u256, &y, .little) < 19) {
            var big: [32]u8 = undefined;
            std.mem.writeInt(u256, &big, std.mem.readInt(u256, &y, .little) + std.mem.readInt(u256, &p, .little), .little);
            big[31] |= canonical[31] & 0x80;
            forms[n] = big;
            n += 1;
        }
        if (t.x.isZero()) for (0..n) |i| {
            forms[n + i] = forms[i];
            forms[n + i][31] ^= 0x80;
        };
        if (t.x.isZero()) n *= 2;
        for (forms[0..n]) |pk| {
            encodings += 1;
            var took: usize = 0;
            var took_plus_l: usize = 0;
            for (0..64) |_| {
                var s: [32]u8 = undefined;
                random.bytes(&s);
                const r = mul(Curve.basePoint, s).sub(torsion[random.uintLessThan(usize, 8)]).toBytes();
                var msg: [32]u8 = undefined;
                random.bytes(&msg);
                const sig = r ++ s;
                if (same(pk, &msg, sig)) took += 1;
                if (plusL(sig)) |big| if (same(pk, &msg, big)) {
                    took_plus_l += 1;
                };
            }
            std.debug.print("small order {x}: {} of 64 taken, {} with S + L\n", .{ pk, took, took_plus_l });
            expect(took > 0, "nothing taken for {x}", .{pk});
        }
    }

    // keys of mixed order (a + small-order point), signed so that only a cofactorless check can tell
    for (0..200) |_| {
        var seed: [32]u8 = undefined;
        random.bytes(&seed);
        const keys = sync.keypair(&seed);
        const t = torsion[1 + random.uintLessThan(usize, 7)];
        const pk = ((Curve.fromBytes(keys.public) catch unreachable).add(t)).toBytes();
        var nonce: [64]u8 = undefined;
        random.bytes(&nonce);
        const rs = Curve.scalar.reduce64(nonce);
        const r = mul(Curve.basePoint, rs).add(torsion[random.uintLessThan(usize, 8)]).toBytes();
        var msg: [32]u8 = undefined;
        random.bytes(&msg);
        _ = same(pk, &msg, r ++ Curve.scalar.mulAdd(hram(r, pk, &msg), keys.hash[0..32].*, rs));
    }

    // open's short input, then the lua functions
    var len: u64 = 0;
    expect(crypto_sign_ed25519_tweet_open(&opened, &len, &buffer, 63, &p) == -1 and len == std.math.maxInt(u64), "short open", .{});
    const L_ = c.luaL_newstate();
    c.luaL_openlibs(L_);
    c.lua_createtable(L_, 0, 0);
    sync_open(L_);
    c.lua_setglobal(L_, "phigrospp");
    const script =
        \\local c = phigrospp.crypto
        \\assert(#c.random(16) == 16 and c.random(0) == "" and c.random(16) ~= c.random(16))
        \\local seed = ("s"):rep(32)
        \\local pk, sig = c.keypair(seed), c.sign(seed, "hi")
        \\assert(#pk == 32 and #sig == 64 and c.verify(pk, "hi", sig) and not c.verify(pk, "ho", sig))
        \\assert(c.x25519(seed) == c.x25519(seed, "\9" .. ("\0"):rep(31)) and c.x25519(seed, nil) == c.x25519(seed))
        \\assert(c.x25519(seed, ("\0"):rep(32)) == ("\0"):rep(32))
        \\assert(c.sha512("abc"):byte(1) == 0xdd and #c.sha512("") == 64)
        \\local function fails(pattern, f, ...) local ok, e = pcall(f, ...) assert(not ok and e:find(pattern), e) end
        \\fails("#1 .*wrong length", c.keypair, "x")
        \\fails("#1 .*wrong length", c.sign, "x", "m")
        \\fails("#2 .*string expected", c.sign, seed)
        \\fails("#3 .*wrong length", c.verify, pk, "m", "y")
        \\fails("#2 .*string expected", c.verify, pk, nil, sig)
        \\fails("#2 .*wrong length", c.x25519, seed, "x")
        \\fails("#1 .*number expected", c.random, "x")
        \\fails("", c.random, -1)
    ;
    if (c.luaL_loadstring(L_, script) != 0 or c.lua_pcallk(L_, 0, 0, 0, 0, null) != 0) {
        expect(false, "lua: {s}", .{c.lua_tolstring(L_, -1, null)});
    }
    c.lua_close(L_);

    std.debug.print("verdicts: {} taken, {} refused, {} small-order encodings; std.verify differs from tweetnacl on {}, verifyStrict on {}\n", .{ accepted, refused, encodings, std_differs, strict_differs });
    std.debug.print("{s}: {} failures\n", .{ if (failures == 0) "PASS" else "FAIL", failures });
    if (failures != 0) std.process.exit(1);
}

extern fn open_sync(L: ?*c.lua_State) void;
const sync_open = open_sync;
