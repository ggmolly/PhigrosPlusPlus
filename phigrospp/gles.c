// a chart's shader effects on android: Phira's full-screen passes run over each frame on unity's render thread, before
// eglSwapBuffers shows it (android.c)
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <stdatomic.h>
#include <stdlib.h>

#include "effects.h"
#include "phigrospp.h"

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

// the render thread's own: the chart it draws, and the objects drawing it in the context they live in
typedef struct {
  Chart *chart;
  GLuint *programs;      // by source, 0 for one that doesn't compile
  GLint (*builtins)[3];  // where each program has time, screenSize and UVScale
  GLuint vertex, buffer, array, textures[2], framebuffers[2];
  int programs_count, width, height;  // the size of the targets, the stage's
} Gpu;
static Gpu gpu;
static _Atomic(EGLContext) built;  // the context of gpu's objects, none when there are none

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
  gpu.vertex = compile(GL_VERTEX_SHADER, VERTEX);
  for (int i = 0; i < c->source_count; i++) {
    GLuint program = gpu.programs[i] = linked(c->sources[i]);
    c->ready[i] = program;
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

// the screen's stage is copied into a target, then each pass reads the target the last one drew and draws into the
// other, the last one onto the screen. passes over the play area draw only there, global ones over the whole stage
static void draw(const Frame *f, int count, int width, int height) {
  const Chart *c = f->chart;
  Place p = place(f, width, height);
  int from = 0;
  if (width != gpu.width || p.rows != gpu.height) resize(width, p.rows);
  glBindFramebuffer(GL_READ_FRAMEBUFFER, 0);
  for (int i = 0; i <= p.boxed; i++) {
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, gpu.framebuffers[i]);
    glBlitFramebuffer(0, p.top, width, p.top + p.rows, 0, 0, width, p.rows, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    opaque(i);
  }
  glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_FALSE);
  glBindVertexArray(gpu.array);
  for (int i = 0; i < count; i++) {
    const float *values = c->frame + c->order[i];
    const Effect *e = &c->effects[(int)*values++ - 1];
    const GLint *builtin = gpu.builtins[e->source];
    bool last = i == count - 1;
    int x = e->global ? 0 : p.left;
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, last ? 0 : gpu.framebuffers[!from]);
    glBindTexture(GL_TEXTURE_2D, gpu.textures[from]);
    glViewport(x, last ? p.top : 0, width - 2 * x, p.rows);
    glUseProgram(gpu.programs[e->source]);
    for (int j = 0; j < e->count; j++) {
      const Uniform *u = &e->uniforms[j];
      if (u->size == 1) glUniform1fv(u->at, 1, values);
      else if (u->size == 2) glUniform2fv(u->at, 1, values);
      else glUniform4fv(u->at, 1, values);
      values += u->size;
    }
    glUniform1f(builtin[0], f->time);
    glUniform2f(builtin[1], (float)width, (float)p.rows);
    glUniform2f(builtin[2], (float)(width - 2 * x) / (float)width, 1);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    from = !from;
  }
}

void draw_effects(void *display, void *surface) {
  Frame f;
  if (!take_frame(&f)) return;
  EGLContext context = eglGetCurrentContext();
  bool mine = context != EGL_NO_CONTEXT && context == atomic_load(&built);
  gpu.chart = f.chart;
  if (f.fresh) {
    release(mine);
    free_chart(f.left);
    mine = false;
  }
  EGLint width, height;
  if (!f.chart || context == EGL_NO_CONTEXT || eglGetCurrentSurface(EGL_DRAW) != surface ||
      !eglQuerySurface(display, surface, EGL_WIDTH, &width) || !eglQuerySurface(display, surface, EGL_HEIGHT, &height))
    return;
  State s;
  save(&s);
  // objects made in another context are gone with it: unity made a new one
  if (!mine) {
    release(false);
    build(context);
  }
  int count = order(&f);
  if (count) draw(&f, count, width, height);
  restore(&s);
}

void lost_context(void *context) {
  EGLContext was = context;
  atomic_compare_exchange_strong(&built, &was, EGL_NO_CONTEXT);
}
