// a chart's shader effects handed from lua to the render thread, where gles.c or metal.c draws them
#include "effects.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#include "lauxlib.h"
#include "phigrospp.h"

#define HANDLE "phigrospp.effects"

// what lua hands the render thread, under the lock. the render thread takes a chart and frees it once left
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static struct {
  Chart *chart;  // the chart set last if the render thread didn't take it yet
  bool fresh;    // a chart was set or left since the render thread last took one
  int serial;    // the handle that may set frames: the last one made
  float *frame;  // for each effect on: its index from 1, then its uniforms' values
  size_t floats;
  float time, area, stage;
} shared;
// the render thread has something to do: a chart to build or free, or effects on. all it reads otherwise
static atomic_bool pending;
static Chart *drawn;  // the render thread's

void free_chart(Chart *c) {
  if (!c) return;
  for (int i = 0; i < c->source_count; i++) free(c->sources[i]);
  for (int i = 0; i < c->count; i++) {
    for (int j = 0; j < c->effects[i].count; j++) free(c->effects[i].uniforms[j].name);
    free(c->effects[i].uniforms);
  }
  free(c->sources);
  free(c->effects);
  free(c->ready);
  free(c->order);
  free(c->frame);
  free(c);
}

bool take_frame(Frame *f) {
  if (!atomic_load_explicit(&pending, memory_order_acquire)) return false;
  pthread_mutex_lock(&lock);
  f->fresh = shared.fresh, f->left = NULL;
  if (f->fresh) {
    f->left = drawn;
    drawn = shared.chart;
    shared.chart = NULL;
    shared.fresh = false;
  }
  f->chart = drawn;
  f->floats = drawn ? shared.floats : 0;
  if (f->floats) memcpy(drawn->frame, shared.frame, f->floats * sizeof *shared.frame);
  f->time = shared.time, f->area = shared.area, f->stage = shared.stage;
  atomic_store(&pending, f->floats > 0);
  pthread_mutex_unlock(&lock);
  return true;
}

// as Phira runs them: those over the play area, then the global ones, each kind in the chart's order. a frame cut
// short ends at its last whole effect
int order(const Frame *f) {
  const Chart *c = f->chart;
  int count = 0;
  for (int global = 0; global < 2; global++) {
    for (size_t i = 0; i < f->floats && count < c->count;) {
      int index = (int)c->frame[i] - 1;
      if (index < 0 || index >= c->count || (size_t)c->effects[index].floats >= f->floats - i) break;
      const Effect *e = &c->effects[index];
      if (e->global == global && c->ready[e->source]) c->order[count++] = (int)i;
      i += 1 + e->floats;
    }
  }
  return count;
}

// zoomed out, the stage is a band across the screen's middle (phigrospp.zoom), the play area a column across it
Place place(const Frame *f, int width, int height) {
  const Chart *c = f->chart;
  Place p = {.top = (int)(height * (1 - f->stage) / 2 + 0.5f), .left = (int)(width * (1 - f->area) / 2 + 0.5f)};
  p.rows = height - 2 * p.top;
  p.boxed = p.left > 0 && !c->effects[(int)c->frame[c->order[0]] - 1].global;
  return p;
}

// what sends a chart's frames to the render thread. it owns the chart it makes until it hands it over
typedef struct {
  int serial;
  Chart *made;
  size_t capacity;  // the floats of a frame with every effect on
  float *staged;    // a frame read from lua, before it's handed over
} Handle;

// the chart's effects are no more drawn, unless a newer handle took over
static int l_close(lua_State *L) {
  Handle *h = luaL_checkudata(L, 1, HANDLE);
  pthread_mutex_lock(&lock);
  if (h->serial && h->serial == shared.serial) {
    free_chart(shared.chart);
    shared.chart = NULL;
    shared.fresh = true;
    shared.floats = 0;
    atomic_store(&pending, true);
  }
  pthread_mutex_unlock(&lock);
  h->serial = 0;
  return 0;
}

static int l_gc(lua_State *L) {
  l_close(L);
  Handle *h = lua_touserdata(L, 1);
  free_chart(h->made);
  free(h->staged);
  return 0;
}

// handle:frame(time, values, n, area, stage): the chart's time in seconds, its effects on as values[1..n] (for each its
// index, then its uniforms' floats), the play area's share of the screen's width and the stage's of its height
static int l_frame(lua_State *L) {
  Handle *h = luaL_checkudata(L, 1, HANDLE);
  float time = (float)luaL_checknumber(L, 2);
  luaL_checktype(L, 3, LUA_TTABLE);
  lua_Integer n = luaL_checkinteger(L, 4);
  float area = (float)luaL_checknumber(L, 5), stage = (float)luaL_checknumber(L, 6);
  luaL_argcheck(L, n >= 0 && (size_t)n <= h->capacity, 4, "more values than the effects have");
  for (lua_Integer i = 0; i < n; i++) {
    lua_rawgeti(L, 3, i + 1);
    h->staged[i] = (float)lua_tonumber(L, -1);
    lua_pop(L, 1);
  }
  pthread_mutex_lock(&lock);
  if (h->serial == shared.serial) {
    memcpy(shared.frame, h->staged, n * sizeof *h->staged);
    shared.floats = n, shared.time = time, shared.area = area, shared.stage = stage;
    atomic_store(&pending, n > 0 || shared.fresh);
  }
  pthread_mutex_unlock(&lock);
  return 0;
}

// effects(sources, effects): a chart's shaders (GLSL on android, MSL on ios) and its effects in its order, each
// { source = its shader's index, global = true or false, uniforms = { { name, floats (1, 2 or 4) }, ... } }. gives
// their handle
static int l_effects(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  luaL_checktype(L, 2, LUA_TTABLE);
  Handle *h = lua_newuserdatauv(L, sizeof *h, 0);
  *h = (Handle){.made = calloc(1, sizeof(Chart))};
  luaL_setmetatable(L, HANDLE);
  Chart *c = h->made;
  c->source_count = (int)lua_rawlen(L, 1), c->count = (int)lua_rawlen(L, 2);
  c->sources = calloc(c->source_count, sizeof *c->sources);
  c->ready = calloc(c->source_count, sizeof *c->ready);
  c->effects = calloc(c->count, sizeof *c->effects);
  c->order = malloc(c->count * sizeof *c->order);
  for (int i = 0; i < c->source_count; i++) {
    lua_rawgeti(L, 1, i + 1);
    c->sources[i] = strdup(luaL_checkstring(L, -1));
    lua_pop(L, 1);
  }
  for (int i = 0; i < c->count; i++) {
    Effect *e = &c->effects[i];
    lua_rawgeti(L, 2, i + 1);
    lua_getfield(L, -1, "source");
    e->source = (int)luaL_checkinteger(L, -1) - 1;
    luaL_argcheck(L, e->source >= 0 && e->source < c->source_count, 2, "an effect names no shader");
    lua_getfield(L, -2, "global");
    e->global = lua_toboolean(L, -1);
    lua_getfield(L, -3, "uniforms");
    e->count = (int)lua_rawlen(L, -1);
    e->uniforms = calloc(e->count, sizeof *e->uniforms);
    for (int j = 0; j < e->count; j++) {
      Uniform *u = &e->uniforms[j];
      lua_rawgeti(L, -1, j + 1);
      lua_rawgeti(L, -1, 2);
      u->size = (int)luaL_checkinteger(L, -1);
      luaL_argcheck(L, u->size == 1 || u->size == 2 || u->size == 4, 2, "a uniform is 1, 2 or 4 floats");
      lua_rawgeti(L, -2, 1);
      u->name = strdup(luaL_checkstring(L, -1));
      e->floats += u->size;
      lua_pop(L, 3);
    }
    lua_pop(L, 4);
    h->capacity += 1 + e->floats;
  }
  c->frame = malloc(h->capacity * sizeof *c->frame);
  h->staged = malloc(h->capacity * sizeof *h->staged);
  float *frame = malloc(h->capacity * sizeof *frame), *old;
  pthread_mutex_lock(&lock);
  free_chart(shared.chart);
  old = shared.frame;
  shared.chart = c, shared.frame = frame, shared.floats = 0, shared.fresh = true;
  h->serial = ++shared.serial;
  atomic_store(&pending, true);
  pthread_mutex_unlock(&lock);
  h->made = NULL;
  free(old);
  return 1;
}

void open_effects(lua_State *L) {
  luaL_newmetatable(L, HANDLE);
  lua_pushcfunction(L, l_gc);
  lua_setfield(L, -2, "__gc");
  lua_createtable(L, 0, 2);
  lua_pushcfunction(L, l_frame);
  lua_setfield(L, -2, "frame");
  lua_pushcfunction(L, l_close);
  lua_setfield(L, -2, "close");
  lua_setfield(L, -2, "__index");
  lua_pop(L, 1);
  lua_pushcfunction(L, l_effects);
  lua_setfield(L, -2, "effects");
}
