// a chart's shader effects on android (extras.lua): Phira's full-screen passes run over each frame on unity's render
// thread, before eglSwapBuffers shows it (android.c), as phigros.tools draws them (web/src/player/effects.ts)
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#include "lauxlib.h"
#include "phigrospp.h"

#define HANDLE "phigrospp.effects"

// Phira's vertex shader (prpr/src/core/effect.rs) over a quad from (0, 0) to (1, 1): `uv` spans the part of the stage
// drawn over, (0, 0) at its bottom left
static const char *const VERTEX =
    "attribute vec2 position;\n"
    "uniform vec2 UVScale;\n"
    "varying vec2 uv;\n"
    "void main() {\n"
    "  gl_Position = vec4(position * 2.0 - 1.0, 0.0, 1.0);\n"
    "  uv = (position - 0.5) * UVScale + 0.5;\n"
    "}\n";
static const GLfloat QUAD[] = {0, 0, 1, 0, 0, 1, 1, 1};

typedef struct {
  char *name;
  int size;  // its floats: 1, 2 or 4
  GLint at;  // where it is in its program, set by the render thread
} Uniform;

typedef struct {
  int source, count, floats;  // its shader among the chart's, its uniforms and their floats
  bool global;
  Uniform *uniforms;
} Effect;

typedef struct {
  char **sources;
  Effect *effects;
  int source_count, count;
  float *frame;  // the render thread's copy of the last frame
} Chart;

// what lua hands the render thread, under the lock. the render thread takes a chart and frees it once left
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static struct {
  Chart *chart;  // the chart set last if the render thread didn't take it yet
  bool fresh;    // a chart was set or left since the render thread last took one
  int serial;    // the handle that may set frames: the last one made
  float *frame;  // for each effect on: its index from 1, then its uniforms' values
  size_t floats;
  // the chart's time in seconds, the play area's share of the screen's width and the stage's share of its height
  float time, area, stage;
} shared;
// the render thread has something to do: a chart to build or free, or effects on. all it reads otherwise
static atomic_bool pending;

// the render thread's own: the chart it draws, and the objects drawing it in the context they live in
typedef struct {
  Chart *chart;
  GLuint *programs;  // by source, 0 for one that doesn't compile
  GLint (*builtins)[3];  // where each program has time, screenSize and UVScale
  int *order;            // the offsets in the frame of the effects it runs, in the order they run
  GLuint vertex, buffer, array, textures[2], framebuffers[2];
  int programs_count, width, height;  // the size of the targets, the stage's
} Gpu;
static Gpu gpu;
static _Atomic(EGLContext) built;  // the context of gpu's objects, none when there are none

static void free_chart(Chart *c) {
  if (!c) return;
  for (int i = 0; i < c->source_count; i++) free(c->sources[i]);
  for (int i = 0; i < c->count; i++) {
    for (int j = 0; j < c->effects[i].count; j++) free(c->effects[i].uniforms[j].name);
    free(c->effects[i].uniforms);
  }
  free(c->sources);
  free(c->effects);
  free(c->frame);
  free(c);
}

// the GL state a pass changes, which unity keeps track of: saved before and put back after
static const GLenum SWITCHES[] = {GL_BLEND, GL_CULL_FACE, GL_DEPTH_TEST, GL_DITHER, GL_POLYGON_OFFSET_FILL,
                                  GL_RASTERIZER_DISCARD, GL_SAMPLE_ALPHA_TO_COVERAGE, GL_SAMPLE_COVERAGE,
                                  GL_SCISSOR_TEST, GL_STENCIL_TEST};
#define SWITCH_COUNT (sizeof SWITCHES / sizeof *SWITCHES)

typedef struct {
  GLint program, array, buffer, unpack, unit, texture, sampler, read, draw, viewport[4];
  GLboolean on[SWITCH_COUNT], mask[4];
  GLfloat clear[4];
} State;

// also leaves texture unit 0 active without a sampler, nothing unpacked from a buffer and every switch off
static void save(State *s) {
  glGetIntegerv(GL_CURRENT_PROGRAM, &s->program);
  glGetIntegerv(GL_VERTEX_ARRAY_BINDING, &s->array);
  glGetIntegerv(GL_ARRAY_BUFFER_BINDING, &s->buffer);
  glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING, &s->unpack);
  glGetIntegerv(GL_ACTIVE_TEXTURE, &s->unit);
  glActiveTexture(GL_TEXTURE0);
  glGetIntegerv(GL_TEXTURE_BINDING_2D, &s->texture);
  glGetIntegerv(GL_SAMPLER_BINDING, &s->sampler);
  glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &s->read);
  glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &s->draw);
  glGetIntegerv(GL_VIEWPORT, s->viewport);
  glGetBooleanv(GL_COLOR_WRITEMASK, s->mask);
  glGetFloatv(GL_COLOR_CLEAR_VALUE, s->clear);
  for (size_t i = 0; i < SWITCH_COUNT; i++) {
    s->on[i] = glIsEnabled(SWITCHES[i]);
    glDisable(SWITCHES[i]);
  }
  glBindSampler(0, 0);
  glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
}

static void restore(const State *s) {
  for (size_t i = 0; i < SWITCH_COUNT; i++)
    if (s->on[i]) glEnable(SWITCHES[i]);
  glClearColor(s->clear[0], s->clear[1], s->clear[2], s->clear[3]);
  glColorMask(s->mask[0], s->mask[1], s->mask[2], s->mask[3]);
  glViewport(s->viewport[0], s->viewport[1], s->viewport[2], s->viewport[3]);
  glBindFramebuffer(GL_READ_FRAMEBUFFER, s->read);
  glBindFramebuffer(GL_DRAW_FRAMEBUFFER, s->draw);
  glBindSampler(0, s->sampler);
  glBindTexture(GL_TEXTURE_2D, s->texture);
  glActiveTexture(s->unit);
  glBindBuffer(GL_PIXEL_UNPACK_BUFFER, s->unpack);
  glBindBuffer(GL_ARRAY_BUFFER, s->buffer);
  glBindVertexArray(s->array);
  glUseProgram(s->program);
}

static GLuint compile(GLenum kind, const char *source) {
  GLuint shader = glCreateShader(kind);
  glShaderSource(shader, 1, &source, NULL);
  glCompileShader(shader);
  return shader;
}

// a chart's fragment shader with Phira's vertex shader, 0 when it doesn't compile or link: its effects are left out
static GLuint linked(const char *fragment) {
  GLuint shader = compile(GL_FRAGMENT_SHADER, fragment), program = glCreateProgram();
  GLint ok;
  char why[256] = "";
  glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
  if (ok) {
    glAttachShader(program, gpu.vertex);
    glAttachShader(program, shader);
    glBindAttribLocation(program, 0, "position");
    glLinkProgram(program);
    glGetProgramiv(program, GL_LINK_STATUS, &ok);
    if (!ok) glGetProgramInfoLog(program, sizeof why, NULL, why);
  } else {
    glGetShaderInfoLog(shader, sizeof why, NULL, why);
  }
  glDeleteShader(shader);
  if (ok) return program;
  LOGE("a chart's shader is left out: %s", why);
  glDeleteProgram(program);
  return 0;
}

// the chart's programs and what its passes draw with, in the current context
static void build(EGLContext context) {
  Chart *c = gpu.chart;
  gpu.programs_count = c->source_count;
  gpu.programs = calloc(c->source_count, sizeof *gpu.programs);
  gpu.builtins = calloc(c->source_count, sizeof *gpu.builtins);
  gpu.order = malloc(c->count * sizeof *gpu.order);
  gpu.vertex = compile(GL_VERTEX_SHADER, VERTEX);
  for (int i = 0; i < c->source_count; i++) {
    GLuint program = gpu.programs[i] = linked(c->sources[i]);
    if (!program) continue;
    gpu.builtins[i][0] = glGetUniformLocation(program, "time");
    gpu.builtins[i][1] = glGetUniformLocation(program, "screenSize");
    gpu.builtins[i][2] = glGetUniformLocation(program, "UVScale");
  }
  for (int i = 0; i < c->count; i++) {
    Effect *e = &c->effects[i];
    for (int j = 0; j < e->count; j++)
      e->uniforms[j].at = gpu.programs[e->source] ? glGetUniformLocation(gpu.programs[e->source], e->uniforms[j].name) : -1;
  }
  glGenBuffers(1, &gpu.buffer);
  glGenVertexArrays(1, &gpu.array);
  glBindVertexArray(gpu.array);
  glBindBuffer(GL_ARRAY_BUFFER, gpu.buffer);
  glBufferData(GL_ARRAY_BUFFER, sizeof QUAD, QUAD, GL_STATIC_DRAW);
  glEnableVertexAttribArray(0);
  glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, NULL);
  glGenTextures(2, gpu.textures);
  glGenFramebuffers(2, gpu.framebuffers);
  for (int i = 0; i < 2; i++) {
    glBindTexture(GL_TEXTURE_2D, gpu.textures[i]);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  }
  atomic_store(&built, context);
}

// drops gpu's objects: deleted when they're in the current context, else they're gone with theirs
static void release(bool current) {
  if (current) {
    for (int i = 0; i < gpu.programs_count; i++) glDeleteProgram(gpu.programs[i]);
    glDeleteShader(gpu.vertex);
    glDeleteBuffers(1, &gpu.buffer);
    glDeleteVertexArrays(1, &gpu.array);
    glDeleteTextures(2, gpu.textures);
    glDeleteFramebuffers(2, gpu.framebuffers);
  }
  free(gpu.programs);
  free(gpu.builtins);
  free(gpu.order);
  gpu = (Gpu){.chart = gpu.chart};
  atomic_store(&built, EGL_NO_CONTEXT);
}

// a target's alpha is 1, as Phira's targets have none: passes leave it
static void opaque(int i) {
  glBindFramebuffer(GL_DRAW_FRAMEBUFFER, gpu.framebuffers[i]);
  glColorMask(GL_FALSE, GL_FALSE, GL_FALSE, GL_TRUE);
  glClearColor(0, 0, 0, 1);
  glClear(GL_COLOR_BUFFER_BIT);
}

static void resize(int width, int height) {
  gpu.width = width, gpu.height = height;
  for (int i = 0; i < 2; i++) {
    glBindTexture(GL_TEXTURE_2D, gpu.textures[i]);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, width, height, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, gpu.framebuffers[i]);
    glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, gpu.textures[i], 0);
    opaque(i);
  }
}

// puts the frame's effects that compiled in gpu.order as Phira runs them: those over the play area, then the global
// ones, each kind in the chart's order. a frame cut short ends at its last whole effect
static int order(const float *frame, size_t floats) {
  const Chart *c = gpu.chart;
  int count = 0;
  for (int global = 0; global < 2; global++) {
    for (size_t i = 0; i < floats && count < c->count;) {
      int index = (int)frame[i] - 1;
      if (index < 0 || index >= c->count || (size_t)c->effects[index].floats >= floats - i) break;
      const Effect *e = &c->effects[index];
      if (e->global == global && gpu.programs[e->source]) gpu.order[count++] = (int)i;
      i += 1 + e->floats;
    }
  }
  return count;
}

// the screen's stage is copied into a target, then each pass reads the target the last one drew and draws into the
// other, the last one onto the screen. passes over the play area draw only there, global ones over the whole stage
static void draw(const float *frame, int count, float time, float area, float stage, int width, int height) {
  const Chart *c = gpu.chart;
  // zoomed out, the stage is a band across the screen's middle (phigrospp.zoom), the play area a column across it
  int top = (int)(height * (1 - stage) / 2 + 0.5f), rows = height - 2 * top;
  int left = (int)(width * (1 - area) / 2 + 0.5f);
  bool boxed = left > 0 && !c->effects[(int)frame[gpu.order[0]] - 1].global;
  int from = 0;
  if (width != gpu.width || rows != gpu.height) resize(width, rows);
  // with a box, what a pass leaves of its target must be the screen too
  glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
  for (int i = 0; i <= boxed; i++) {
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, gpu.framebuffers[i]);
    glBlitFramebuffer(0, top, width, top + rows, 0, 0, width, rows, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    opaque(i);
  }
  glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_FALSE);
  glBindVertexArray(gpu.array);
  for (int i = 0; i < count; i++) {
    const float *values = frame + gpu.order[i];
    const Effect *e = &c->effects[(int)*values++ - 1];
    const GLint *builtin = gpu.builtins[e->source];
    bool last = i == count - 1;
    int x = e->global ? 0 : left;
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, last ? 0 : gpu.framebuffers[!from]);
    glBindTexture(GL_TEXTURE_2D, gpu.textures[from]);
    glViewport(x, last ? top : 0, width - 2 * x, rows);
    glUseProgram(gpu.programs[e->source]);
    for (int j = 0; j < e->count; j++) {
      const Uniform *u = &e->uniforms[j];
      if (u->size == 1) glUniform1fv(u->at, 1, values);
      else if (u->size == 2) glUniform2fv(u->at, 1, values);
      else glUniform4fv(u->at, 1, values);
      values += u->size;
    }
    glUniform1f(builtin[0], time);
    glUniform2f(builtin[1], (float)width, (float)rows);
    glUniform2f(builtin[2], (float)(width - 2 * x) / (float)width, 1);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    from = !from;
  }
}

void draw_effects(void *display, void *surface) {
  if (!atomic_load_explicit(&pending, memory_order_acquire)) return;
  EGLContext context = eglGetCurrentContext();
  bool mine = context != EGL_NO_CONTEXT && context == atomic_load(&built);
  Chart *left = NULL;
  pthread_mutex_lock(&lock);
  bool fresh = shared.fresh;
  if (fresh) {
    left = gpu.chart;
    gpu.chart = shared.chart;
    shared.chart = NULL;
    shared.fresh = false;
  }
  size_t floats = gpu.chart ? shared.floats : 0;
  if (floats) memcpy(gpu.chart->frame, shared.frame, floats * sizeof *shared.frame);
  float time = shared.time, area = shared.area, stage = shared.stage;
  atomic_store(&pending, floats > 0);
  pthread_mutex_unlock(&lock);
  if (fresh) {
    release(mine);
    free_chart(left);
    mine = false;
  }
  EGLint width, height;
  if (!gpu.chart || context == EGL_NO_CONTEXT || eglGetCurrentSurface(EGL_DRAW) != surface ||
      !eglQuerySurface(display, surface, EGL_WIDTH, &width) || !eglQuerySurface(display, surface, EGL_HEIGHT, &height))
    return;
  State s;
  save(&s);
  // objects made in another context are gone with it: unity made a new one
  if (!mine) {
    release(false);
    build(context);
  }
  int count = order(gpu.chart->frame, floats);
  if (count) draw(gpu.chart->frame, count, time, area, stage, width, height);
  restore(&s);
}

void lost_context(void *context) {
  EGLContext was = context;
  atomic_compare_exchange_strong(&built, &was, EGL_NO_CONTEXT);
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

// effects(sources, effects): a chart's shaders (GLSL texts) and its effects in its order, each { source = its
// shader's index, global = true or false, uniforms = { { name, floats (1, 2 or 4) }, ... } }. gives their handle
static int l_effects(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  luaL_checktype(L, 2, LUA_TTABLE);
  Handle *h = lua_newuserdatauv(L, sizeof *h, 0);
  *h = (Handle){.made = calloc(1, sizeof(Chart))};
  luaL_setmetatable(L, HANDLE);
  Chart *c = h->made;
  c->source_count = (int)lua_rawlen(L, 1), c->count = (int)lua_rawlen(L, 2);
  c->sources = calloc(c->source_count, sizeof *c->sources);
  c->effects = calloc(c->count, sizeof *c->effects);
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
