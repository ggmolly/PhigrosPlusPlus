// the lossless chart codec of chart-codec/ (whose README describes the format), a port of web/src/player/phc.ts: one
// path codes or decodes a chart, read from or written as the json the game reads
#include <math.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "lauxlib.h"
#include "phigrospp.h"
#include "tinf.h"

// phc.ts can't fuse a multiply and an add, so neither may this: the rounding would differ
#pragma STDC FP_CONTRACT OFF

#define CTX_SIZE 65  // 6-bit magnitude tree (nodes 1..63) + sign
#define MANT_SIZE (64 * 4)
#define CAP 24
#define K 4  // timed-list kinds: speed, move, rotate, alpha
#define FLAG_K 12
#define POS_CACHE 32
#define MAX_COUNT (1 << 24)  // lines and list items in all, past it a file is broken, not a chart
#define LEN(a) (int)(sizeof(a) / sizeof *(a))

// ---------------------------------------------------------------- probability layout (codec.py's channels)
typedef struct {
  int base, mant;
} Channel;

static int size;
static Channel STRUCT, RAW, TJUMP[K], DUR[K], TRAW[K], VJUMP[K][2], VAL[K][2], N_TYPE, N_TIME, N_POS, N_HOLDI,
    N_HOLDR, N_SPEED, N_FP, S_FP;
static int FLAGS, NOTE_FLAGS, N_PROBS;

static Channel chan(int nctx) {
  Channel c = {size, size + nctx * CTX_SIZE};
  size += nctx * CTX_SIZE + MANT_SIZE;
  return c;
}

// the same order as phc.ts, which decides every channel's place
static void layout(void) {
  if (size) return;
  STRUCT = chan(1);
  RAW = chan(1);
  for (int k = 0; k < K; k++) TJUMP[k] = chan(1);
  for (int k = 0; k < K; k++) DUR[k] = chan(CAP);
  for (int k = 0; k < K; k++) TRAW[k] = chan(1);
  for (int k = 0; k < K; k++) VJUMP[k][0] = chan(CAP), VJUMP[k][1] = chan(CAP);
  for (int k = 0; k < K; k++) VAL[k][0] = chan(4 * CAP * 2), VAL[k][1] = chan(4 * CAP * 2);
  N_TYPE = chan(5);
  N_TIME = chan(CAP);
  N_POS = chan(CAP);
  N_HOLDI = chan(CAP);
  N_HOLDR = chan(1);
  N_SPEED = chan(2);
  N_FP = chan(CAP);
  S_FP = chan(1);
  FLAGS = size;
  NOTE_FLAGS = FLAGS + K * FLAG_K;  // +0/1 integral hold time, +2/3 position cache hit, +8..39 cache index tree
  N_PROBS = FLAGS + K * FLAG_K + 40;
}

// ---------------------------------------------------------------- f32 helpers
static double bits_f64(uint32_t bits) {
  float f;
  memcpy(&f, &bits, 4);
  return f;
}

// rounds to f32 and gives its bits, non-finite or overflowing values give 0
static uint32_t f64_bits(double x) {
  if (!isfinite(x)) return 0;
  float f = (float)x;
  uint32_t bits;
  memcpy(&bits, &f, 4);
  return (bits & 0x7f800000) == 0x7f800000 ? 0 : bits;
}

// f32 bits to an integer ordered like the float (distinct for -0 and 0), and back
static int64_t ordf(uint32_t bits) { return bits < 0x80000000u ? bits : -1 - ((int64_t)bits - 0x80000000); }
static uint32_t unordf(int64_t o) { return (uint32_t)(o >= 0 ? o : -1 - o + 0x80000000); }

static int bucket(int64_t r) {
  uint64_t x = r < 0 ? -(uint64_t)r : (uint64_t)r;
  int n = 0;
  for (; x; x >>= 1) n++;
  return n;
}

static int capped(int64_t r, int cap) { return bucket(r) < cap ? bucket(r) : cap; }

// ---------------------------------------------------------------- range coder (LZMA-style, 16-bit adaptive probabilities)
#define PROB_ONE 65536
#define PROB_MIN 32
#define RATE_LIMIT 30
#define TOP (1u << 24)

// each function codes the value it's given when encoding, and returns the value coded
typedef struct {
  const uint8_t *buf;
  size_t pos, size;
  uint32_t range, code;
  // the encoder's: low passes 32 bits on a carry, which the bytes held back (cache, then held - 1 of 0xff) take
  uint64_t low, held;
  uint8_t cache;
  luaL_Buffer *out;  // encodes into it when set, else decodes buf
  int32_t *probs;    // probabilities of a 0 bit, then how many times each has been updated
  bool broken;
  int64_t items;  // lines and list items counted so far
} Coder;

static uint8_t next_byte(Coder *rc) { return rc->pos < rc->size ? rc->buf[rc->pos++] : 0; }

static Coder coder(const uint8_t *buf, size_t size, luaL_Buffer *out) {
  layout();
  Coder rc = {buf, 0, size, 0xffffffff, 0, 0, 1, 0, out, calloc(2 * N_PROBS, sizeof(int32_t))};
  for (int i = 0; i < N_PROBS; i++) rc.probs[i] = PROB_ONE / 2;
  for (int i = 0; i < 5 && !out; i++) rc.code = (rc.code << 8) | next_byte(&rc);
  return rc;
}

static void shift(Coder *rc) {
  if (rc->low < 0xff000000u || rc->low >> 32) {
    uint8_t carry = rc->low >> 32, byte = rc->cache;
    do {
      luaL_addchar(rc->out, (char)(byte + carry));
      byte = 0xff;
    } while (--rc->held);
    rc->cache = rc->low >> 24 & 0xff;
  }
  rc->held++;
  rc->low = (rc->low & 0xffffff) << 8;
}

static void flush(Coder *rc) {
  for (int i = 0; i < 5; i++) shift(rc);
}

static void normalize(Coder *rc) {
  while (rc->range < TOP) {
    rc->range <<= 8;
    if (rc->out) shift(rc);
    else rc->code = (rc->code << 8) | next_byte(rc);
  }
}

static int bit(Coder *rc, int i, int b) {
  int32_t p = rc->probs[i], n = rc->probs[N_PROBS + i];
  uint32_t bound = (rc->range >> 16) * (uint32_t)p;
  if (rc->out ? !b : rc->code < bound) {
    rc->range = bound;
    b = 0;
  } else {
    if (rc->out) rc->low += bound;
    else rc->code -= bound;
    rc->range -= bound;
    b = 1;
  }
  normalize(rc);
  int32_t delta = b == 0 ? PROB_ONE - p : -p;
  int32_t step = abs(delta) / (n + 2);
  p = delta >= 0 ? p + step : p - step;
  rc->probs[i] = p < PROB_MIN ? PROB_MIN : p > PROB_ONE - PROB_MIN ? PROB_ONE - PROB_MIN : p;
  if (n < RATE_LIMIT) rc->probs[N_PROBS + i] = n + 1;
  return b;
}

static uint64_t direct(Coder *rc, int nbits, uint64_t value) {
  uint64_t out = 0;
  for (int k = nbits - 1; k >= 0; k--) {
    rc->range >>= 1;
    int b = rc->out ? value >> k & 1 : rc->code >= rc->range;
    if (b && rc->out) rc->low += rc->range;
    else if (b) rc->code -= rc->range;
    out = out * 2 + b;
    normalize(rc);
  }
  return out;
}

// a signed residual: magnitude bucket (6-bit tree), sign, 2 adaptive mantissa bits, then raw bits
static int64_t res(Coder *rc, Channel ch, int ctx, int64_t r) {
  int c = ch.base + ctx * CTX_SIZE, node = 1, b = bucket(r);
  for (int k = 5; k >= 0; k--) node = node * 2 + bit(rc, c + node, b >> k & 1);
  b = node - 64;
  if (b == 0) return 0;
  int neg = bit(rc, c + 64, r < 0), rest = b - 1, top = rest >= 2 ? 2 : rest, low = rest - top, mnode = 1;
  uint64_t m = (r < 0 ? -(uint64_t)r : (uint64_t)r) - ((uint64_t)1 << rest), hi = 0;
  for (int k = top - 1; k >= 0; k--) {
    int x = bit(rc, ch.mant + b * 4 + mnode, m >> low >> k & 1);
    mnode = mnode * 2 + x;
    hi = hi * 2 + x;
  }
  int64_t v = (int64_t)(((uint64_t)1 << rest) + (hi << low) + direct(rc, low, m));
  return neg ? -v : v;
}

static int64_t integer(Coder *rc, int64_t v) { return res(rc, STRUCT, 0, v); }
static uint32_t f32bits(Coder *rc, uint32_t v) { return unordf(res(rc, RAW, 0, ordf(v))); }

// a list length, a broken file gives empty lists to the end and decode raises the error once memory is freed
static int count(Coder *rc, int n) {
  int64_t v = integer(rc, n);
  if (v < 0 || (rc->items += v) > MAX_COUNT) rc->broken = true;
  return rc->broken ? 0 : (int)v;
}

// room for a list of n items when decoding, none and a broken file when memory runs out
static void *room(Coder *rc, int *n, size_t size) {
  void *p = calloc((size_t)*n + 1, size);
  if (!p) rc->broken = true, *n = 0;
  return p;
}

// ---------------------------------------------------------------- timed lists (speed + judge line events)
// lagrange extrapolation at t through the last order+1 knots, in float64 (codec.py's _predict)
static double predict(const double *ht, const double *hv, int hn, double t, int order) {
  int n = order + 1;
  double s = 0;
  for (int j = hn - n; j < hn; j++) {
    double w = hv[j];
    for (int m = hn - n; m < hn; m++) {
      if (m == j) continue;
      if (ht[j] == ht[m]) return hv[hn - 1];
      w = w * ((t - ht[m]) / (ht[j] - ht[m]));
    }
    s = s + w;
  }
  return s;
}

// an event as f32 bits: its times, then start -> end as a -> b (a2 -> b2 with shape), or a speed with its floor in b
typedef struct {
  uint32_t start, end, a, b, a2, b2;
  int shape;
} Timed;

// its values in the order of SP_KEYS for speed events, of EV_KEYS for the others
#define TIMED_FIELDS(e) {&(e)->start, &(e)->end, &(e)->a, &(e)->b, &(e)->a2, &(e)->b2}

static void code_timed(Coder *rc, int kind, int n, Timed *list) {
  int fl = FLAGS + kind * FLAG_K;
  uint32_t prev_end = 0, prev_v[2] = {0, 0};
  int64_t prev_dur = 0;
  int tflag = 1, dflag = 1, shp = 0, dctx = 0;
  double ht[2][4] = {{0}}, hv[2][4] = {{0}}, last[2][4] = {{0}}, pr[4];
  int hn[2] = {0, 0}, vctx[2] = {0, 0}, vsign[2] = {0, 0}, jctx[2] = {0, 0}, vflag[2] = {1, 1}, seen[2] = {0, 0};
  for (int i = 0; i < n; i++) {
    Timed *ev = &list[i];
    if (i == 0) {
      ev->start = unordf(res(rc, TJUMP[kind], 0, ordf(ev->start)));
    } else {
      tflag = bit(rc, fl + tflag, ev->start == prev_end);
      ev->start = tflag ? prev_end : unordf(ordf(prev_end) + res(rc, TJUMP[kind], 0, ordf(ev->start) - ordf(prev_end)));
    }
    // a whole duration goes as its step from the previous one, any other end as raw bits
    double ts = bits_f64(ev->start), d = bits_f64(ev->end) - ts;
    bool whole = d == floor(d) && d >= 0 && d < 4e9 && f64_bits(ts + d) == ev->end;
    dflag = bit(rc, fl + 2 + dflag, whole);
    if (dflag) {
      int64_t r = res(rc, DUR[kind], dctx, (whole ? (int64_t)d : 0) - prev_dur);
      dctx = capped(r, CAP - 1);
      prev_dur += r;
      ev->end = f64_bits(ts + (double)prev_dur);
    } else {
      ev->end = unordf(ordf(ev->start) + res(rc, TRAW[kind], 0, ordf(ev->end) - ordf(ev->start)));
    }
    prev_end = ev->end;
    double te = bits_f64(ev->end);
    // shape: speed events with floorPosition, judge line events with start2/end2
    shp = bit(rc, fl + 4 + shp, ev->shape);
    ev->shape = shp;
    int nch = kind == 0 ? 1 : shp ? 2 : 1;
    for (int c = 0; c < nch; c++) {
      if (kind == 0) {
        int64_t r = res(rc, VAL[kind][c], vctx[0], ordf(ev->a) - ordf(prev_v[0]));
        ev->a = unordf(ordf(prev_v[0]) + r);
        vctx[0] = capped(r, CAP - 1);
        prev_v[0] = ev->a;
        continue;
      }
      uint32_t va = c ? ev->a2 : ev->a;
      int cont = 0;
      if (seen[c]) {
        cont = bit(rc, fl + 6 + c * 2 + vflag[c], va == prev_v[c]);
        vflag[c] = cont;
      }
      if (cont) {
        va = prev_v[c];
      } else {
        int64_t r = res(rc, VJUMP[kind][c], jctx[c], ordf(va) - ordf(prev_v[c]));
        va = unordf(ordf(prev_v[c]) + r);
        jctx[c] = capped(r, CAP - 1);
        hn[c] = 0;
      }
      seen[c] = 1;
      double *kt = ht[c], *kv = hv[c];
      if (hn[c] == 0) {
        kt[0] = ts;
        kv[0] = bits_f64(va);
        hn[c] = 1;
      }
      int k = hn[c];
      for (int o = 0; o < 4; o++) pr[o] = o < k ? (o > 0 ? predict(kt, kv, k, te, o) : kv[k - 1]) : pr[o - 1];
      double *errs = last[c];
      int best = 0;
      for (int o = 1; o < 4; o++)
        if (errs[o] < errs[best]) best = o;
      uint32_t pb = f64_bits(pr[best]);
      int64_t r = res(rc, VAL[kind][c], (best * CAP + vctx[c]) * 2 + vsign[c], ordf(c ? ev->b2 : ev->b) - ordf(pb));
      uint32_t vb = unordf(ordf(pb) + r);
      vctx[c] = capped(r, CAP - 1);
      vsign[c] = r < 0;
      for (int o = 0; o < 4; o++) errs[o] = fabs((double)(ordf(vb) - ordf(f64_bits(pr[o]))));
      double y = bits_f64(vb);
      if (!(te > kt[hn[c] - 1])) {
        kt[0] = te;
        kv[0] = y;
        hn[c] = 1;
      } else {
        if (hn[c] == 4) {
          for (int m = 0; m < 3; m++) kt[m] = kt[m + 1], kv[m] = kv[m + 1];
          hn[c] = 3;
        }
        kt[hn[c]] = te;
        kv[hn[c]] = y;
        hn[c]++;
      }
      prev_v[c] = vb;
      if (c == 0) ev->a = va, ev->b = vb;
      else ev->a2 = va, ev->b2 = vb;
    }
  }
}

// ---------------------------------------------------------------- notes
// the line's floor position at `tick`, integrating its speed events from t = 0 (codec.py's speed_floor)
static double speed_floor(const Timed *sp, int ns, double bpm, double tick) {
  if (ns == 0) return 0;
  double t = (tick * 1.875) / bpm, fp = 0, prev_s = 0, prev_v = 0;
  for (int i = 0; i < ns; i++) {
    double s = fmax(0, (bits_f64(sp[i].start) * 1.875) / bpm);
    if (i > 0) fp += (s - prev_s) * prev_v;
    double e = (bits_f64(sp[i].end) * 1.875) / bpm, v = bits_f64(sp[i].a);
    if (e >= t || i == ns - 1) return fp + (t - s) * v;
    prev_s = s;
    prev_v = v;
  }
  return fp;
}

// a note with its four floats as f32 bits
typedef struct {
  int64_t type, time;
  uint32_t pos, hold, speed, fp;
} Note;

static void code_notes(Coder *rc, int n, Note *notes, const Timed *sp, int ns, double bpm) {
  int64_t prev_type = 0, prev_time = 0, prev_hold = 0, r;
  uint32_t prev_pos = 0, prev_speed[2] = {0, 0}, cache[POS_CACHE] = {0};
  int c_time = 0, c_pos = 0, c_hold = 0, c_fp = 0, ncache = 0, hit = 0;
  for (int i = 0; i < n && !rc->broken; i++) {
    Note *q = &notes[i];
    q->type = prev_type + res(rc, N_TYPE, prev_type < 4 ? (int)prev_type : 4, q->type - prev_type);
    prev_type = q->type;
    if (q->type < 1 || q->type > 4) rc->broken = true;  // stops before a negative type picks a context outside N_TYPE
    r = res(rc, N_TIME, c_time, q->time - prev_time);
    q->time = prev_time + r;
    c_time = capped(r, CAP - 1);
    prev_time = q->time;
    // position: a hit in the move-to-front cache of recent positions, or a step from the previous one
    int idx = 0;
    while (rc->out && idx < ncache && cache[idx] != q->pos) idx++;
    hit = ncache > 0 ? bit(rc, NOTE_FLAGS + 2 + hit, idx < ncache) : 0;
    if (hit) {
      int node = 1;
      for (int k = 4; k >= 0; k--) node = node * 2 + bit(rc, NOTE_FLAGS + 8 + node - 1, idx >> k & 1);
      idx = node - 32;
      q->pos = cache[idx];
    } else {
      r = res(rc, N_POS, c_pos, ordf(q->pos) - ordf(prev_pos));
      q->pos = unordf(ordf(prev_pos) + r);
      c_pos = capped(r, CAP - 1);
      idx = ncache < POS_CACHE ? ncache : POS_CACHE - 1;
      if (ncache < POS_CACHE) ncache++;
    }
    for (int m = idx; m > 0; m--) cache[m] = cache[m - 1];
    cache[0] = q->pos;
    prev_pos = q->pos;
    // hold time: integral ticks (holds relative to the previous hold), else raw bits
    int is_hold = q->type == 3;
    double ticks = bits_f64(q->hold);
    bool whole = ticks == floor(ticks) && ticks < 4e9 && q->hold < 0x80000000u;
    if (bit(rc, NOTE_FLAGS + is_hold, whole)) {
      int64_t base = is_hold ? prev_hold : 0;
      r = res(rc, N_HOLDI, is_hold ? c_hold : CAP - 1, (whole ? (int64_t)ticks : 0) - base);
      if (is_hold) {
        c_hold = capped(r, CAP - 2);
        prev_hold = base + r;
      }
      q->hold = f64_bits((double)(base + r));
    } else {
      q->hold = unordf(res(rc, N_HOLDR, 0, ordf(q->hold)));
    }
    r = res(rc, N_SPEED, is_hold, ordf(q->speed) - ordf(prev_speed[is_hold]));
    q->speed = unordf(ordf(prev_speed[is_hold]) + r);
    prev_speed[is_hold] = q->speed;
    uint32_t pb = f64_bits(speed_floor(sp, ns, bpm, (double)q->time));
    r = res(rc, N_FP, c_fp, ordf(q->fp) - ordf(pb));
    q->fp = unordf(ordf(pb) + r);
    c_fp = capped(r, CAP - 1);
  }
}

// ---------------------------------------------------------------- chart
typedef struct {
  int shape, sizes[6];  // sizes: speed events, notes above and below, move, rotate and alpha events
  int64_t counts[3];
  uint32_t bpm;
  Timed *sp, *ev[3];
  Note *notes[2];
} Line;

typedef struct {
  int64_t version, notes;
  int shape, nlines;  // shape 1 with a note count, 2 with an empty blockAreaList
  uint32_t offset;
  Line *lines;
} Chart;

// codec.py's code_header, code_lines and code_body, allocating the lists when decoding
static void code_chart(Coder *rc, Chart *m) {
  m->version = integer(rc, m->version);
  m->shape = (int)integer(rc, m->shape);
  if (m->shape == 1) m->notes = integer(rc, m->notes);
  m->offset = f32bits(rc, m->offset);
  m->nlines = count(rc, m->nlines);
  if (!rc->out) m->lines = room(rc, &m->nlines, sizeof *m->lines);
  for (int j = 0; j < m->nlines; j++) {
    Line *l = &m->lines[j];
    l->shape = (int)integer(rc, l->shape);
    if (l->shape == 1)
      for (int k = 0; k < 3; k++) l->counts[k] = integer(rc, l->counts[k]);
    l->bpm = f32bits(rc, l->bpm);
    for (int k = 0; k < 6; k++) l->sizes[k] = count(rc, l->sizes[k]);
  }
  for (int j = 0; j < m->nlines; j++) {
    Line *l = &m->lines[j];
    int *n = l->sizes;
    if (!rc->out) {
      l->sp = room(rc, &n[0], sizeof(Timed));
      for (int k = 0; k < 2; k++) l->notes[k] = room(rc, &n[1 + k], sizeof(Note));
      for (int k = 0; k < 3; k++) l->ev[k] = room(rc, &n[3 + k], sizeof(Timed));
    }
    code_timed(rc, 0, n[0], l->sp);
    double bpm = bits_f64(l->bpm);
    // the rare speed floor positions, predicted from the integrated speed at the event's start
    for (int e = 0; e < n[0]; e++) {
      Timed *s = &l->sp[e];
      if (!s->shape) continue;
      uint32_t pb = f64_bits(speed_floor(l->sp, n[0], bpm, bits_f64(s->start)));
      s->b = unordf(ordf(pb) + res(rc, S_FP, 0, ordf(s->b) - ordf(pb)));
    }
    for (int k = 0; k < 2; k++) code_notes(rc, n[1 + k], l->notes[k], l->sp, n[0], bpm);
    for (int k = 0; k < 3; k++) code_timed(rc, k + 1, n[3 + k], l->ev[k]);
  }
}

static void free_chart(Chart *m) {
  for (int j = 0; j < m->nlines; j++) {
    Line *l = &m->lines[j];
    free(l->sp);
    for (int k = 0; k < 2; k++) free(l->notes[k]);
    for (int k = 0; k < 3; k++) free(l->ev[k]);
  }
  free(m->lines);
}

// ---------------------------------------------------------------- json
static const char *const CHART_KEYS[] = {"formatVersion", "offset", "judgeLineList", "numOfNotes", "blockAreaList"};
static const char *const LINE_KEYS[] = {"bpm", "speedEvents", "notesAbove", "notesBelow", "judgeLineMoveEvents",
    "judgeLineRotateEvents", "judgeLineDisappearEvents", "numOfNotes", "numOfNotesAbove", "numOfNotesBelow"};
static const char *const SP_KEYS[] = {"startTime", "endTime", "value", "floorPosition"};
static const char *const EV_KEYS[] = {"startTime", "endTime", "start", "end", "start2", "end2"};
static const char *const NOTE_KEYS[] = {"type", "time", "positionX", "holdTime", "speed", "floorPosition"};

static void put_float(luaL_Buffer *b, const char *key, uint32_t bits) {
  char s[64];
  snprintf(s, sizeof s, "\"%s\":%.9g,", key, bits_f64(bits));
  luaL_addstring(b, s);
}

static void put_int(luaL_Buffer *b, const char *key, int64_t n) {
  char s[64];
  snprintf(s, sizeof s, "\"%s\":%lld,", key, (long long)n);
  luaL_addstring(b, s);
}

static void put_list(luaL_Buffer *b, const char *key) {
  luaL_addchar(b, '"');
  luaL_addstring(b, key);
  luaL_addstring(b, "\":[");
}

// drops the comma after the last member of an object or list
static void end(luaL_Buffer *b, const char *end) {
  if (luaL_bufflen(b) && luaL_buffaddr(b)[luaL_bufflen(b) - 1] == ',') luaL_buffsub(b, 1);
  luaL_addstring(b, end);
}

// with all the keys of its kind, the game reads 0 for the floorPosition or start2/end2 an event doesn't have
static void put_timed(luaL_Buffer *b, const char *key, Timed *list, int n, int kind) {
  put_list(b, key);
  for (int e = 0; e < n; e++) {
    uint32_t *f[] = TIMED_FIELDS(&list[e]);
    luaL_addchar(b, '{');
    for (int k = 0; k < (kind ? 6 : 4); k++) put_float(b, (kind ? EV_KEYS : SP_KEYS)[k], *f[k]);
    end(b, "},");
  }
  end(b, "],");
}

static void put_notes(luaL_Buffer *b, const char *key, const Note *list, int n) {
  put_list(b, key);
  for (int i = 0; i < n; i++) {
    const Note *q = &list[i];
    luaL_addchar(b, '{');
    put_int(b, "type", q->type);
    put_int(b, "time", q->time);
    put_float(b, "positionX", q->pos);
    put_float(b, "holdTime", q->hold);
    put_float(b, "speed", q->speed);
    put_float(b, "floorPosition", q->fp);
    end(b, "},");
  }
  end(b, "],");
}

// the chart as the game reads it, without the note counts it computes itself
static void put_chart(luaL_Buffer *b, const Chart *m) {
  luaL_addchar(b, '{');
  put_int(b, "formatVersion", m->version);
  put_float(b, "offset", m->offset);
  put_list(b, "judgeLineList");
  for (int j = 0; j < m->nlines; j++) {
    Line *l = &m->lines[j];
    luaL_addchar(b, '{');
    put_float(b, "bpm", l->bpm);
    put_timed(b, LINE_KEYS[1], l->sp, l->sizes[0], 0);
    for (int k = 0; k < 2; k++) put_notes(b, LINE_KEYS[2 + k], l->notes[k], l->sizes[1 + k]);
    for (int k = 0; k < 3; k++) put_timed(b, LINE_KEYS[4 + k], l->ev[k], l->sizes[3 + k], 1);
    end(b, "},");
  }
  end(b, "]}");
}

// after its first error, peek gives 0 and every read stops where it is
typedef struct {
  const char *p, *end;
  bool bad;
} Reader;

static char peek(Reader *r) {
  while (r->p < r->end && (*r->p == ' ' || *r->p == '\t' || *r->p == '\n' || *r->p == '\r')) r->p++;
  return r->bad || r->p == r->end ? 0 : *r->p;
}

static bool eat(Reader *r, char c) {
  if (peek(r) != c) return false;
  r->p++;
  return true;
}

static void expect(Reader *r, char c) {
  if (!eat(r, c)) r->bad = true;
}

static bool word(Reader *r, const char *w) {
  size_t n = strlen(w);
  if ((size_t)(r->end - r->p) < n || memcmp(r->p, w, n)) return false;
  r->p += n;
  return true;
}

// a string's text without its quotes, its escapes left as they are
static const char *read_string(Reader *r, size_t *n) {
  expect(r, '"');
  const char *s = r->p;
  while (!r->bad && r->p < r->end && *r->p != '"') r->p += *r->p == '\\' ? 2 : 1;
  if (r->p >= r->end) r->bad = true, r->p = r->end;  // an escape may have stepped past it
  *n = r->bad ? 0 : (size_t)(r->p++ - s);
  return s;
}

// to the nearest double like JSON.parse, as strtod does but without the hex, inf and nan it also takes
static double read_number(Reader *r) {
  char c = peek(r), *e;
  if (c != '-' && (c < '0' || c > '9')) {
    r->bad = true;
    return 0;
  }
  double x = strtod(r->p, &e);
  if (e == r->p || strspn(r->p, "0123456789+-.eE") < (size_t)(e - r->p)) r->bad = true;
  r->p = e;
  return x;
}

static uint32_t read_f32(Reader *r) {
  float f = (float)read_number(r);
  uint32_t bits;
  memcpy(&bits, &f, 4);
  if (!isfinite(f)) r->bad = true;
  return bits;
}

static int64_t read_int(Reader *r) {
  double x = read_number(r);
  if (x != floor(x) || fabs(x) > 9007199254740992.0) r->bad = true;
  return r->bad ? 0 : (int64_t)x;
}

// skips a value, gives how many items it has when it's a list or an object
static int skip(Reader *r, int depth) {
  char open = peek(r);
  int n = 0;
  size_t len;
  if (open == '"') {
    read_string(r, &len);
  } else if (open == '[' || open == '{') {
    r->p++;
    if (depth > 64) r->bad = true;
    // '[' + 2 is ']' and '{' + 2 is '}'
    if (!eat(r, open + 2)) {
      do {
        if (open == '{') read_string(r, &len), expect(r, ':');
        skip(r, depth + 1);
        n++;
      } while (eat(r, ','));
      expect(r, open + 2);
    }
  } else if (!word(r, "true") && !word(r, "false") && !word(r, "null")) {
    read_number(r);
  }
  return n;
}

// the index in keys of an object's next member, -1 after its last. a key it doesn't know or has seen is an error
static int key(Reader *r, const char *const *keys, int n, unsigned *seen) {
  if (eat(r, '}')) return -1;
  if (*seen) expect(r, ',');
  size_t len;
  const char *s = read_string(r, &len);
  expect(r, ':');
  for (int k = 0; k < n && !r->bad; k++) {
    if (strlen(keys[k]) != len || memcmp(keys[k], s, len) || *seen >> k & 1) continue;
    *seen |= 1u << k;
    return k;
  }
  r->bad = true;
  return -1;
}

typedef void Item(Reader *r, void *item, int kind);

// n counts the items as they're read, so that free_chart also frees a list read halfway
static void *list(Reader *r, int *n, size_t size, Item *item, int kind) {
  char *a = NULL;
  expect(r, '[');
  if (!eat(r, ']')) {
    do {
      if (!(*n & (*n - 1))) a = realloc(a, (*n ? 2 * *n : 1) * size);  // grows at each power of two
      memset(a + *n * size, 0, size);
      item(r, a + (*n)++ * size, kind);
    } while (eat(r, ','));
    expect(r, ']');
  }
  return a;
}

// a speed event (kind 0) or a judge line event, of shape 1 when it has all the keys of its kind
static void read_timed(Reader *r, void *item, int kind) {
  Timed *e = item;
  uint32_t *f[] = TIMED_FIELDS(e);
  unsigned seen = 0, all = kind ? 0x3f : 0xf;
  expect(r, '{');
  for (int k; (k = key(r, kind ? EV_KEYS : SP_KEYS, kind ? 6 : 4, &seen)) >= 0;) *f[k] = read_f32(r);
  e->shape = seen == all;
  if (seen != all && seen != (kind ? 0xf : 0x7)) r->bad = true;
}

static void read_note(Reader *r, void *item, int kind) {
  Note *q = item;
  uint32_t *f[] = {&q->pos, &q->hold, &q->speed, &q->fp};
  unsigned seen = 0;
  expect(r, '{');
  for (int k; (k = key(r, NOTE_KEYS, LEN(NOTE_KEYS), &seen)) >= 0;) {
    if (k == 0) q->type = read_int(r);
    else if (k == 1) q->time = read_int(r);
    else *f[k - 2] = read_f32(r);
  }
  if (seen != 0x3f || q->type < 1 || q->type > 4) r->bad = true;
}

static void read_line(Reader *r, void *item, int kind) {
  Line *l = item;
  unsigned seen = 0;
  expect(r, '{');
  for (int k; (k = key(r, LINE_KEYS, LEN(LINE_KEYS), &seen)) >= 0;) {
    if (k == 0) l->bpm = read_f32(r);
    else if (k == 1) l->sp = list(r, &l->sizes[0], sizeof(Timed), read_timed, 0);
    else if (k < 4) l->notes[k - 2] = list(r, &l->sizes[k - 1], sizeof(Note), read_note, 0);
    else if (k < 7) l->ev[k - 4] = list(r, &l->sizes[k - 1], sizeof(Timed), read_timed, 1);
    else l->counts[k - 7] = read_int(r);
  }
  l->shape = seen == 0x3ff;
  if (seen != 0x3ff && seen != 0x7f) r->bad = true;
}

// the chart, and the text of its block areas when it has some
static void read_chart(Reader *r, Chart *m, const char **blocks, size_t *nblocks) {
  unsigned seen = 0;
  expect(r, '{');
  for (int k; (k = key(r, CHART_KEYS, LEN(CHART_KEYS), &seen)) >= 0;) {
    if (k == 0) m->version = read_int(r);
    else if (k == 1) m->offset = read_f32(r);
    else if (k == 2) m->lines = list(r, &m->nlines, sizeof(Line), read_line, 0);
    else if (k == 3) m->notes = read_int(r);
    else if (peek(r) != '[') r->bad = true;
    else {
      *blocks = r->p;
      *nblocks = skip(r, 0) ? (size_t)(r->p - *blocks) : 0;
    }
  }
  m->shape = seen & 8 ? 1 : seen & 16 && !*nblocks ? 2 : 0;
  peek(r);
  if ((seen & 7) != 7 || r->p != r->end) r->bad = true;
}

// ---------------------------------------------------------------- container
static size_t varint(const uint8_t *buf, size_t size, size_t *at) {
  size_t n = 0;
  for (int shift = 0; *at < size && shift < 64; shift += 7) {
    uint8_t b = buf[(*at)++];
    n |= (size_t)(b & 0x7f) << shift;
    if (b < 0x80) break;
  }
  return n;
}

static void put_varint(luaL_Buffer *b, size_t n) {
  for (; n > 127; n >>= 7) luaL_addchar(b, (char)((n & 0x7f) | 0x80));
  luaL_addchar(b, (char)n);
}

// adds a deflated text, which says its size first
static void add_inflated(lua_State *L, luaL_Buffer *b, const uint8_t *data, size_t n, size_t at) {
  unsigned int size = (unsigned int)varint(data, n, &at);
  char *text = luaL_prepbuffsize(b, size);
  if (tinf_uncompress(text, &size, data + at, (unsigned int)(n - at)) != TINF_OK) luaL_error(L, "broken .phc file");
  luaL_addsize(b, size);
}

// pushes the chart's json. modes 2 and 4 carry a patch that only restores how some numbers were written in the raw
// text, the values don't need it. modes 5 and 6 are another mode's chart then a deflated text: the chart's block
// areas, glued to its json (5), or its extras' json, pushed after it (6)
static int decode(lua_State *L, const uint8_t *data, size_t n) {
  size_t at = 1;
  int mode = n ? data[0] : -1;
  size_t length = n ? n - 1 : 0;
  if (mode == 5 || mode == 6) {
    length = varint(data, n, &at);
    if (length > n - at || !length || data[at] >= mode) return luaL_error(L, "broken .phc file");
    decode(L, data + at, length);
    luaL_Buffer b;
    luaL_buffinit(L, &b);
    if (mode == 5) {
      size_t chart;
      const char *json = lua_tolstring(L, -2, &chart);
      luaL_addlstring(&b, json, chart - 1);  // without its closing brace, which ends the tail
    }
    add_inflated(L, &b, data, n, at + length);
    luaL_pushresult(&b);
    return mode - 4;
  }
  if (mode == 2 || mode == 4) {
    length = varint(data, n, &at);
    if (length > n - at) length = n - at;
  } else if (mode != 1 && mode != 3) {
    return luaL_error(L, "unsupported .phc mode %d", mode);
  }
  Coder rc = coder(data + at, length, NULL);
  Chart m = {0};
  code_chart(&rc, &m);
  free(rc.probs);
  if (rc.broken) {
    free_chart(&m);
    return luaL_error(L, "broken .phc file");
  }
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  put_chart(&b, &m);
  free_chart(&m);
  luaL_pushresult(&b);
  return 1;
}

// phc(data) -> the chart's json, and its extras' json when it has some
static int l_phc(lua_State *L) {
  size_t n;
  const uint8_t *data = (const uint8_t *)luaL_checklstring(L, 1, &n);
  return decode(L, data, n);
}

// replaces the file and the text on top with the file in `mode`: its length, the file, then the text's length and
// the text as stored deflate blocks (a last-block flag, the length and its complement, then the bytes)
static void wrap(lua_State *L, int mode) {
  size_t ninner, ntail;
  const char *inner = lua_tolstring(L, -2, &ninner), *tail = lua_tolstring(L, -1, &ntail);
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  luaL_addchar(&b, mode);
  put_varint(&b, ninner);
  luaL_addlstring(&b, inner, ninner);
  put_varint(&b, ntail);
  do {
    size_t k = ntail < 65535 ? ntail : 65535;
    char head[] = {k == ntail, (char)k, (char)(k >> 8), (char)~k, (char)(~k >> 8)};
    luaL_addlstring(&b, head, 5);
    luaL_addlstring(&b, tail, k);
    tail += k;
    ntail -= k;
  } while (ntail);
  luaL_pushresult(&b);
  lua_copy(L, -1, -3);
  lua_pop(L, 2);
}

// tophc(json, extras) -> the chart's .phc file: mode 1, in mode 5 with the text of its block areas when it has
// some, then in mode 6 with its extras' json when given
static int l_tophc(lua_State *L) {
  size_t n, nblocks = 0;
  const char *json = luaL_checklstring(L, 1, &n), *blocks = NULL;
  lua_settop(L, 2);  // the results pushed below must never be taken for the extras
  if (!lua_isnil(L, 2)) luaL_checkstring(L, 2);
  Reader r = {json, json + n};
  Chart m = {0};
  read_chart(&r, &m, &blocks, &nblocks);
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  luaL_addchar(&b, 1);
  Coder rc = coder(NULL, 0, &b);
  if (!r.bad) code_chart(&rc, &m), flush(&rc);
  free(rc.probs);
  free_chart(&m);
  if (r.bad || rc.broken) return luaL_error(L, "bad chart json at byte %d", (int)(r.p - json));
  luaL_pushresult(&b);
  if (nblocks) {
    luaL_buffinit(L, &b);
    luaL_addstring(&b, ",\"blockAreaList\":");
    luaL_addlstring(&b, blocks, nblocks);
    luaL_addchar(&b, '}');
    luaL_pushresult(&b);
    wrap(L, 5);
  }
  if (!lua_isnil(L, 2)) {
    lua_pushvalue(L, 2);
    wrap(L, 6);
  }
  return 1;
}

void open_phc(lua_State *L) {
  lua_pushcfunction(L, l_phc);
  lua_setfield(L, -2, "phc");
  lua_pushcfunction(L, l_tophc);
  lua_setfield(L, -2, "tophc");
}
