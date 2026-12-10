// decodes a GIF for a chart line drawn as one (extras.lua), since unity reads only png and jpg: every frame as a
// browser shows it (palettes, transparency, disposal), laid out in one RGBA atlas the game uploads once
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "lauxlib.h"
#include "phigrospp.h"

#define SIDE 4096         // the atlas' largest side, which every gpu the game runs on takes
#define CANVAS (1 << 22)  // the most pixels of a GIF's screen (16 MB as RGBA), past it nothing is drawn
// past either only the first frame is kept. WORK also caps the pixels decoded, against tiny files of huge frames
#define FRAMES 1024
#define WORK (1 << 28)

typedef struct {
  int x, y, width, height, colors, delay, disposal, transparent;
  bool interlaced;
  const uint8_t *palette, *data;  // data: its LZW code size, then sub-blocks
} Frame;

typedef struct {
  const uint8_t *at, *end, *palette;
  int width, height, colors;
} Gif;

static int u16(const uint8_t *p) { return p[0] | p[1] << 8; }

static const uint8_t *skip_blocks(const uint8_t *at, const uint8_t *end) {
  while (at < end && *at) {
    if (end - at <= *at) return end;
    at += *at + 1;
  }
  return at < end ? at + 1 : end;
}

// the next image with what its Graphic Control Extension says, false past the last. as the converter's length()
// (mods/fancharts/rpe.lua), an image whose data is cut short still counts
static bool next_frame(Gif *g, Frame *f) {
  *f = (Frame){.transparent = -1};
  while (g->at < g->end) {
    const uint8_t *p = g->at;
    if (*p == 0x21 && g->end - p >= 2) {
      if (p[1] == 0xF9 && g->end - p >= 7) {
        f->delay = u16(p + 4) * 10;
        f->disposal = p[3] >> 2 & 7;
        f->transparent = p[3] & 1 ? p[6] : -1;
      }
      g->at = skip_blocks(p + 2, g->end);
    } else if (*p == 0x2C && g->end - p >= 11) {
      f->x = u16(p + 1), f->y = u16(p + 3), f->width = u16(p + 5), f->height = u16(p + 7);
      f->interlaced = p[9] & 0x40;
      f->palette = g->palette, f->colors = g->colors, f->data = p + 10;
      if (p[9] & 0x80) {
        f->colors = 2 << (p[9] & 7);
        f->palette = f->data;
        if (g->end - f->data <= 3 * f->colors) return false;
        f->data += 3 * f->colors;
      }
      g->at = skip_blocks(f->data + 1, g->end);
      return true;
    } else {
      return false;
    }
  }
  return false;
}

// where a frame's next pixel goes: rows in order, or in the four passes of an interlaced image
typedef struct {
  const Frame *f;
  uint8_t *canvas;
  int width, height, x, y, pass;
  int64_t *budget;
} Pen;

static const int START[] = {0, 4, 2, 1}, STEP[] = {8, 8, 4, 2};

// false once the frame is full or the budget spent
static bool put(Pen *p, int index) {
  const Frame *f = p->f;
  int x = f->x + p->x, y = f->y + p->y;
  if (x < p->width && y < p->height && index != f->transparent && index < f->colors) {
    uint8_t *to = p->canvas + ((size_t)y * p->width + x) * 4;
    memcpy(to, f->palette + index * 3, 3);
    to[3] = 255;
  }
  if (++p->x == f->width) {
    p->x = 0;
    if (!f->interlaced) {
      p->y++;
    } else {
      // the next row of this pass, or the first row of the next pass that has one
      for (p->y += STEP[p->pass]; p->y >= f->height && ++p->pass < 4;) p->y = START[p->pass];
    }
  }
  return p->y < f->height && p->pass < 4 && --*p->budget > 0;
}

typedef struct {
  const uint8_t *at, *end;
  int left;
} Blocks;

static int next_byte(Blocks *b) {
  if (!b->left) {
    if (b->at >= b->end || !*b->at) return -1;
    b->left = *b->at++;
  }
  if (b->at >= b->end) return -1;
  b->left--;
  return *b->at++;
}

// a frame's LZW codes drawn as palette indices until its end, its last pixel or a code that can't be
static void draw(Pen *p, const uint8_t *data, const uint8_t *end) {
  int min = *data;
  if (min < 2 || min > 8 || !p->f->width || !p->f->height) return;
  Blocks b = {data + 1, end, 0};
  uint16_t prefix[4096];
  uint8_t suffix[4096], stack[4097];
  int clear = 1 << min, next = clear + 2, width = min + 1, prev = -1, first = 0, n = 0;
  uint32_t bits = 0;
  for (;;) {
    for (; n < width; n += 8) {
      int byte = next_byte(&b);
      if (byte < 0) return;
      bits |= (uint32_t)byte << n;
    }
    int code = bits & ((1 << width) - 1);
    bits >>= width;
    n -= width;
    if (code == clear) {
      next = clear + 2, width = min + 1, prev = -1;
      continue;
    }
    if (code == clear + 1 || code > next || (prev < 0 && code >= clear)) return;
    int c = code, top = 0;
    if (prev < 0) {
      prev = first = code;
      if (!put(p, code)) return;
      continue;
    }
    // a code not in the table yet is the previous string and its own first index
    if (code == next) stack[top++] = first, c = prev;
    for (; c >= clear; c = prefix[c]) stack[top++] = suffix[c];
    stack[top++] = first = c;
    while (top)
      if (!put(p, stack[--top])) return;
    if (next < 4096) {
      prefix[next] = prev, suffix[next++] = first;
      if (next == 1 << width && width < 12) width++;
    }
    prev = code;
  }
}

// the canvas into frame i's cell of the atlas, shrunk k times by averaging, rows from the bottom as unity reads them
static void place(const uint8_t *canvas, int width, int height, int k, uint8_t *atlas, int across, int cw, int ch,
                  int i) {
  int columns = across / cw;
  uint8_t *cell = atlas + ((size_t)(i / columns) * ch * across + (size_t)(i % columns) * cw) * 4;
  for (int y = 0; y < ch; y++) {
    uint8_t *to = cell + (size_t)(ch - 1 - y) * across * 4;
    if (k == 1) {
      memcpy(to, canvas + (size_t)y * width * 4, (size_t)width * 4);
      continue;
    }
    for (int x = 0; x < cw; x++, to += 4) {
      // colours weighted by their alpha, so transparent pixels don't darken an edge
      uint32_t sum[4] = {0}, n = 0;
      for (int sy = y * k; sy < y * k + k && sy < height; sy++)
        for (int sx = x * k; sx < x * k + k && sx < width; sx++, n++) {
          const uint8_t *from = canvas + ((size_t)sy * width + sx) * 4;
          for (int c = 0; c < 3; c++) sum[c] += from[c] * from[3];
          sum[3] += from[3];
        }
      for (int c = 0; c < 3; c++) to[c] = sum[3] ? sum[c] / sum[3] : 0;
      to[3] = sum[3] / n;
    }
  }
}

// gif(bytes, still, upload) -> width, frame width and height in the atlas, delays (ms), nothing if unreadable. upload(
// pixels, size, width, height) gets the RGBA atlas during the call: frame i at column i % columns, row i // columns
static int l_gif(lua_State *L) {
  size_t size;
  const uint8_t *bytes = (const uint8_t *)luaL_checklstring(L, 1, &size);
  bool still = lua_toboolean(L, 2);
  luaL_checktype(L, 3, LUA_TFUNCTION);
  if (size < 13 || memcmp(bytes, "GIF8", 4)) return 0;
  Gif g = {bytes + 13, bytes + size, NULL, u16(bytes + 6), u16(bytes + 8), 0};
  if (bytes[10] & 0x80) {
    g.colors = 2 << (bytes[10] & 7);
    g.palette = g.at;
    if (g.end - g.at < 3 * g.colors) return 0;
    g.at += 3 * g.colors;
  }
  if (!g.width || !g.height || g.width > SIDE || g.height > SIDE || g.width * g.height > CANVAS)
    return 0;
  const uint8_t *images = g.at;
  int delays[FRAMES], n = 0;
  for (Frame f; next_frame(&g, &f); n++)
    if (n < FRAMES) delays[n] = f.delay;
  if (!n) return 0;
  int64_t pixels = (int64_t)g.width * g.height;
  if (still || n > FRAMES || n * pixels > WORK) n = 1;

  int k = 1, cw, ch, columns, rows;
  for (;; k++) {
    cw = (g.width + k - 1) / k, ch = (g.height + k - 1) / k;
    columns = SIDE / cw, rows = (n + columns - 1) / columns;
    if (rows * ch <= SIDE) break;
  }
  int across = (n < columns ? n : columns) * cw, high = rows * ch;
  uint8_t *canvas = calloc(pixels, 4), *saved = n > 1 ? malloc(pixels * 4) : NULL, *atlas = calloc(across, high * 4);
  if (!canvas || (n > 1 && !saved) || !atlas) {
    free(canvas), free(saved), free(atlas);
    return 0;
  }
  g.at = images;
  int64_t budget = WORK;
  Frame f;
  for (int i = 0; i < n && next_frame(&g, &f); i++) {
    bool restore = f.disposal == 3 && i + 1 < n;
    if (restore) memcpy(saved, canvas, pixels * 4);
    Pen pen = {&f, canvas, g.width, g.height, 0, 0, 0, &budget};
    draw(&pen, f.data, g.end);
    place(canvas, g.width, g.height, k, atlas, across, cw, ch, i);
    if (restore) {
      memcpy(canvas, saved, pixels * 4);
    } else if (f.disposal == 2) {
      for (int y = f.y; y < f.y + f.height && y < g.height; y++)
        for (int x = f.x; x < f.x + f.width && x < g.width; x++) memset(canvas + ((size_t)y * g.width + x) * 4, 0, 4);
    }
  }
  free(canvas);
  free(saved);

  lua_pushvalue(L, 3);
  lua_pushlightuserdata(L, atlas);
  lua_pushinteger(L, (lua_Integer)across * high * 4);
  lua_pushinteger(L, across);
  lua_pushinteger(L, high);
  int failed = lua_pcall(L, 4, 0, 0);
  free(atlas);
  if (failed) return lua_error(L);
  lua_pushinteger(L, g.width);
  lua_pushinteger(L, cw);
  lua_pushinteger(L, ch);
  lua_createtable(L, n, 0);
  for (int i = 0; i < n; i++) {
    lua_pushinteger(L, delays[i]);
    lua_rawseti(L, -2, i + 1);
  }
  return 4;
}

void open_gif(lua_State *L) {
  lua_pushcfunction(L, l_gif);
  lua_setfield(L, -2, "gif");
}
