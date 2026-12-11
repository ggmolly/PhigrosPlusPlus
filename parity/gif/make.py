# the kinds the fan charts lack, written to made/: interlaced at every small height, no global palette, frames
# past the screen, every code size, full tables with and without clear, indices past the palette, >1024 frames
import os, random, struct

R = random.Random(1)
os.makedirs("made", exist_ok=True)

def lzw(pixels, min, reset=True):
    clear, out, acc = 1 << min, bytearray(), [0, 0]
    def emit(code):
        acc[0] |= code << acc[1]
        acc[1] += width
        while acc[1] >= 8:
            out.append(acc[0] & 255)
            acc[0] >>= 8
            acc[1] -= 8
    width, table, next = min + 1, {bytes([i]): i for i in range(clear)}, clear + 2
    emit(clear)
    s = bytes(pixels[:1])
    for p in pixels[1:]:
        t = s + bytes([p])
        if t in table:
            s = t
            continue
        emit(table[s])
        if next < 4096:
            table[t] = next
            next += 1
            if next == (1 << width) + 1 and width < 12:
                width += 1
        elif reset:
            emit(clear)
            width, table, next = min + 1, {bytes([i]): i for i in range(clear)}, clear + 2
        s = bytes([p])
    emit(table[s])
    emit(clear + 1)
    if acc[1]:
        out.append(acc[0] & 255)
    return bytes(out)

def blocks(data):
    return b"".join(bytes([len(data[i:i + 255])]) + data[i:i + 255] for i in range(0, len(data), 255)) + b"\0"

def palette(bits):
    return bytes(R.randrange(256) for _ in range(3 * (2 << bits)))

def rows(pixels, w, h):
    order = [y for start, step in ((0, 8), (4, 8), (2, 4), (1, 2)) for y in range(start, h, step)]
    return [p for y in order for p in pixels[y * w:(y + 1) * w]]

# frames: (x, y, w, h, local palette bits or None, interlaced, disposal, transparent or None, delay, colors used, min)
def gif(name, w, h, frames, glob=3, version=b"GIF89a", reset=True, cut=0):
    out = bytearray(version + struct.pack("<HH", w, h))
    out += bytes([0x80 | glob if glob is not None else 0, 0, 0]) + (palette(glob) if glob is not None else b"")
    for x, y, fw, fh, local, inter, disposal, transparent, delay, used, min in frames:
        out += b"\x21\xF9\x04" + bytes([disposal << 2 | (transparent is not None)]) + struct.pack("<H", delay)
        out += bytes([transparent or 0, 0])
        flags = (0x80 | local if local is not None else 0) | (0x40 if inter else 0)
        out += b"\x2C" + struct.pack("<HHHH", x, y, fw, fh) + bytes([flags])
        out += palette(local) if local is not None else b""
        pixels = [R.randrange(used) if R.random() < 0.3 else (i // 7) % used for i in range(fw * fh)]
        out += bytes([min]) + blocks(lzw(rows(pixels, fw, fh) if inter else pixels, min, reset))
    out += b"\x3B"
    open(f"made/{name}.gif", "wb").write(out[:len(out) - cut] if cut else out)

for h in range(1, 10):
    gif(f"interlaced{h}", 7, h, [(0, 0, 7, h, 2, True, 1, 3, 4, 8, 3), (1, 0, 5, h, None, True, 2, None, 7, 8, 3)])
gif("interlaced", 31, 37, [(0, 0, 31, 37, 7, True, 0, 9, 3, 256, 8), (3, 5, 20, 19, 1, True, 3, 0, 5, 4, 2)])
gif("noglobal", 40, 30, [(0, 0, 40, 30, b - 1, False, 1, None, 10, 2 << (b - 1), max(2, b)) for b in range(1, 9)], glob=None, version=b"GIF87a")
gif("nopalette", 16, 16, [(0, 0, 16, 16, None, False, 0, None, 10, 16, 4)], glob=None)
gif("outside", 50, 40, [(0, 0, 50, 40, None, False, 1, None, 3, 16, 4), (30, 25, 40, 30, 4, False, 2, 1, 3, 32, 5),
                        (45, 0, 20, 60, None, False, 3, None, 3, 16, 4), (60, 60, 5, 5, None, False, 2, None, 3, 16, 4),
                        (10, 10, 10, 10, None, False, 0, 2, 3, 16, 4)])
gif("pastpalette", 20, 20, [(0, 0, 20, 20, None, False, 0, None, 2, 256, 8)], glob=1)
gif("full", 300, 200, [(0, 0, 300, 200, 7, False, 0, None, 4, 256, 8)])
gif("deferred", 300, 200, [(0, 0, 300, 200, 7, False, 0, None, 4, 256, 8)], reset=False)
gif("still", 64, 48, [(0, 0, 64, 48, None, False, 0, None, 0, 16, 4)])
gif("cut", 64, 48, [(0, 0, 64, 48, None, False, 0, None, 0, 16, 4), (0, 0, 64, 48, None, False, 0, None, 0, 16, 4)], cut=200)
gif("frames1030", 4, 4, [(0, 0, 4, 4, None, False, 1, None, 1, 16, 4)] * 1030)
gif("shrunk", 333, 257, [(0, 0, 333, 257, None, False, 1, 5, 6, 16, 4)] + [(i % 333, i % 257, 3, 3, None, False, 1, None, 6, 16, 4) for i in range(299)])
