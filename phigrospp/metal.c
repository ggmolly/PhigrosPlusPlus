// a chart's shader effects on ios: gles.c's passes in metal, drawn in a command buffer of their own as unity presents
// a frame (swizzled, which writes no code). metal takes no GLSL: glslang and SPIRV-Cross make it MSL first
#include <dlfcn.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "effects.h"
#include "glslang/Include/glslang_c_interface.h"
#include "glslang/Public/resource_limits_c.h"
#include "phigrospp.h"
#include "spirv_cross_c.h"

void *objc_autoreleasePoolPush(void);
void objc_autoreleasePoolPop(void *pool);

#define SEND(type, object, selector, ...) ((type)objc_msgSend)((id)(object), sel_registerName(selector), ##__VA_ARGS__)
typedef void (*Do)(id, SEL);
typedef id (*Get)(id, SEL);
typedef id (*GetAt)(id, SEL, unsigned long);
typedef id (*With)(id, SEL, id);
typedef unsigned long (*Number)(id, SEL);
typedef bool (*Bool)(id, SEL);
typedef const char *(*Text)(id, SEL);
typedef void (*Set)(id, SEL, id);
typedef void (*SetNumber)(id, SEL, unsigned long);
typedef void (*SetBool)(id, SEL, bool);
typedef void (*SetAt)(id, SEL, id, unsigned long);
typedef void (*Bytes)(id, SEL, const void *, unsigned long, unsigned long);

typedef struct {
  double x, y, width, height, near, far;
} Viewport;
typedef void (*SetViewport)(id, SEL, Viewport);

// metal's values: MTLTextureUsage (shader read, render target), MTLStorageModePrivate, MTLLoadAction,
// MTLStoreActionStore, MTLColorWriteMask, MTLPrimitiveTypeTriangleStrip, MTLSamplerMinMagFilterLinear...
enum { USAGE = 1 | 4, PRIVATE = 2, DONT_CARE = 0, LOAD = 1, STORE = 1, RGB = 0xE, ALL = 0xF, STRIP = 4, LINEAR = 1 };
// ...MTLPipelineOptionArgumentInfo, MTLArgumentTypeBuffer and MTLDataType's floats
enum { ARGUMENT_INFO = 1, BUFFER = 0, FLOAT = 3, FLOAT2 = 4, FLOAT4 = 6 };
#define UNIFORMS 4096  // the most bytes setFragmentBytes takes
#define SAMPLERS 16    // the textures a shader may read, each the screen (metal's most samplers)

// Phira's vertex shader as gles.c's, upside down: the targets keep the stage's bottom row first, so that uv and
// gl_FragCoord read them as in GL. grab copies the screen's stage into a target, show a target back onto it
static const char *const BUILT_IN =
    "#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "struct Pass { float4 position [[position]]; float2 uv [[user(locn0)]]; };\n"
    "vertex Pass cover(uint id [[vertex_id]], constant float2 &scale [[buffer(0)]]) {\n"
    "  float2 p = float2(float(id & 1), float(id >> 1));\n"
    "  Pass out;\n"
    "  out.position = float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1);\n"
    "  out.uv = (p - 0.5) * scale + 0.5;\n"
    "  return out;\n"
    "}\n"
    "fragment float4 grab(Pass in [[stage_in]], texture2d<float> screen [[texture(0)]], constant uint &top "
    "[[buffer(0)]]) {\n"
    "  uint2 at = uint2(in.position.xy);\n"
    "  return float4(screen.read(uint2(at.x, screen.get_height() - top - 1 - at.y)).rgb, 1);\n"
    "}\n"
    "fragment float4 show(Pass in [[stage_in]], texture2d<float> stage [[texture(0)]], constant uint &top "
    "[[buffer(0)]]) {\n"
    "  uint2 at = uint2(in.position.xy);\n"
    "  return stage.read(uint2(at.x, stage.get_height() - 1 - (at.y - top)));\n"
    "}\n";

// the render thread's own: the chart it draws and the objects drawing it, made for the screen's pixel format
typedef struct {
  Chart *chart;
  id *pipelines;         // by source, nil for one that can't be made
  int (*builtins)[3];    // where each one's uniforms have time, screenSize and UVScale
  unsigned long *sizes;  // of each one's uniforms
  id grab, show, sampler, targets[2];
  unsigned long format;
  int count, width, height;  // the pipelines, the size of the targets
  bool built;
} Gpu;
static Gpu gpu;

static void drop(id object) { SEND(Do, object, "release"); }

static const char *why(id error) { return SEND(Text, SEND(Get, error, "localizedDescription"), "UTF8String"); }

static id string(const char *text) {
  typedef id (*String)(id, SEL, const char *);
  return SEND(String, objc_getClass("NSString"), "stringWithUTF8String:", text);
}

static id library(id device, const char *source) {
  typedef id (*Compile)(id, SEL, id, id, id *);
  id error = nil, made = SEND(Compile, device, "newLibraryWithSource:options:error:", string(source), nil, &error);
  if (!made) LOGE("a chart's shader is left out: %s", why(error));
  return made;
}

static id function(id library, const char *name) { return SEND(With, library, "newFunctionWithName:", string(name)); }

// fragment drawn over the quad, its reflection given when asked. nil when it can't be made
static id pipeline(id device, id vertex, id fragment, unsigned long mask, id *reflection) {
  typedef id (*Make)(id, SEL, id, unsigned long, id *, id *);
  id described = SEND(Get, objc_getClass("MTLRenderPipelineDescriptor"), "new"), error = nil;
  SEND(Set, described, "setVertexFunction:", vertex);
  SEND(Set, described, "setFragmentFunction:", fragment);
  id color = SEND(GetAt, SEND(Get, described, "colorAttachments"), "objectAtIndexedSubscript:", 0);
  SEND(SetNumber, color, "setPixelFormat:", gpu.format);
  SEND(SetNumber, color, "setWriteMask:", mask);
  id made = SEND(Make, device, "newRenderPipelineStateWithDescriptor:options:reflection:error:", described,
                 reflection ? ARGUMENT_INFO : 0, reflection, &error);
  drop(described);
  if (!made) LOGE("a chart's shader is left out: %s", why(error));
  return made;
}

// the members of the uniforms' block a pipeline's fragment function reads from buffer 0, and its size
static id block(id reflection, unsigned long *size) {
  id arguments = SEND(Get, reflection, "fragmentArguments");
  for (unsigned long i = 0, n = SEND(Number, arguments, "count"); i < n; i++) {
    id argument = SEND(GetAt, arguments, "objectAtIndex:", i);
    if (SEND(Number, argument, "type") == BUFFER && SEND(Number, argument, "index") == 0) {
      *size = SEND(Number, argument, "bufferDataSize");
      return SEND(Get, SEND(Get, argument, "bufferStructType"), "members");
    }
  }
  *size = 0;
  return nil;
}

// where a uniform of so many floats is in the block, -1 when it isn't there as large. SPIRV-Cross puts _ before a
// name metal has (noise)
static int member(id members, const char *name, int floats) {
  static const unsigned long TYPES[] = {[1] = FLOAT, [2] = FLOAT2, [4] = FLOAT4};
  for (unsigned long i = 0, n = SEND(Number, members, "count"); i < n; i++) {
    id m = SEND(GetAt, members, "objectAtIndex:", i);
    const char *named = SEND(Text, SEND(Get, m, "name"), "UTF8String");
    if (strcmp(named, name) == 0 || (named[0] == '_' && strcmp(named + 1, name) == 0))
      return SEND(Number, m, "dataType") == TYPES[floats] ? (int)SEND(Number, m, "offset") : -1;
  }
  return -1;
}

// MSL out of SPIR-V for metal: its fragment function main0, uv in user(locn0), the uniforms' block in buffer 0 and the
// screen's texture and sampler at 0. NULL when it can't be made
static char *cross(const SpvId *words, size_t count) {
  spvc_context context;
  spvc_parsed_ir ir;
  spvc_compiler compiler;
  spvc_compiler_options options;
  const char *made = NULL;
  spvc_context_create(&context);
  bool ok = spvc_context_parse_spirv(context, words, count, &ir) == SPVC_SUCCESS &&
            spvc_context_create_compiler(context, SPVC_BACKEND_MSL, ir, SPVC_CAPTURE_MODE_TAKE_OWNERSHIP, &compiler) ==
                SPVC_SUCCESS &&
            spvc_compiler_create_compiler_options(compiler, &options) == SPVC_SUCCESS &&
            spvc_compiler_options_set_uint(options, SPVC_COMPILER_OPTION_MSL_VERSION, SPVC_MAKE_MSL_VERSION(2, 0, 0)) ==
                SPVC_SUCCESS &&
            spvc_compiler_install_compiler_options(compiler, options) == SPVC_SUCCESS &&
            spvc_compiler_compile(compiler, &made) == SPVC_SUCCESS;
  char *msl = ok ? strdup(made) : NULL;
  if (!ok) LOGE("a chart's shader is left out: %s", spvc_context_get_last_error_string(context));
  spvc_context_destroy(context);
  return msl;
}

// Phira's GLSL ES 1.00 as MSL (to free), NULL when it can't be. glslang takes it as GLSL 1.40 under vulkan's relaxed
// rules, which keep varying and gl_FragColor and make its loose uniforms one block
static char *translated(const char *glsl) {
  static bool started;
  if (!started) started = glslang_initialize_process();
  char *code;
  if (asprintf(&code, "#version 140\n#define texture2D texture\n#line 1\n%s", glsl) < 0) return NULL;
  // the chart's own #version lines become spaces wherever they are (comments may come first), as does a BOM
  char *body = strstr(code, "#line 1\n") + 8;
  if (strncmp(body, "\xef\xbb\xbf", 3) == 0) memset(body, ' ', 3);
  for (char *line = body; line; line = strchr(line, '\n')) {
    line += strspn(line, "\n \t");
    if (*line == '#' && strncmp(line + 1 + strspn(line + 1, " \t"), "version", 7) == 0)
      memset(line, ' ', strcspn(line, "\r\n"));
  }
  const glslang_messages_t rules = GLSLANG_MSG_SPV_RULES_BIT | GLSLANG_MSG_VULKAN_RULES_BIT;
  const glslang_input_t input = {
      .language = GLSLANG_SOURCE_GLSL, .stage = GLSLANG_STAGE_FRAGMENT, .client = GLSLANG_CLIENT_VULKAN,
      .client_version = GLSLANG_TARGET_VULKAN_1_0, .target_language = GLSLANG_TARGET_SPV,
      .target_language_version = GLSLANG_TARGET_SPV_1_0, .code = code, .default_version = 140,
      .default_profile = GLSLANG_NO_PROFILE, .messages = rules, .resource = glslang_default_resource()};
  glslang_shader_t *shader = glslang_shader_create(&input);
  glslang_program_t *program = glslang_program_create();
  char *msl = NULL;
  glslang_shader_set_options(shader, GLSLANG_SHADER_AUTO_MAP_BINDINGS | GLSLANG_SHADER_AUTO_MAP_LOCATIONS |
                                         GLSLANG_SHADER_VULKAN_RULES_RELAXED);
  if (!glslang_shader_preprocess(shader, &input) || !glslang_shader_parse(shader, &input)) {
    LOGE("a chart's shader is left out: %s", glslang_shader_get_info_log(shader));
  } else {
    glslang_program_add_shader(program, shader);
    if (!glslang_program_link(program, rules) || !glslang_program_map_io(program)) {
      LOGE("a chart's shader is left out: %s", glslang_program_get_info_log(program));
    } else {
      glslang_program_SPIRV_generate(program, GLSLANG_STAGE_FRAGMENT);
      msl = cross(glslang_program_SPIRV_get_ptr(program), glslang_program_SPIRV_get_size(program));
    }
  }
  glslang_program_delete(program);
  glslang_shader_delete(shader);
  free(code);
  return msl;
}

// the chart's pipelines and what its passes draw with
static void build(id device, unsigned long format) {
  Chart *c = gpu.chart;
  gpu.format = format, gpu.built = true, gpu.count = c->source_count;
  gpu.pipelines = calloc(c->source_count, sizeof *gpu.pipelines);
  gpu.builtins = calloc(c->source_count, sizeof *gpu.builtins);
  gpu.sizes = calloc(c->source_count, sizeof *gpu.sizes);
  id own = library(device, BUILT_IN), quad = function(own, "cover"), grab = function(own, "grab"),
     show = function(own, "show");
  gpu.grab = pipeline(device, quad, grab, ALL, NULL);
  gpu.show = pipeline(device, quad, show, RGB, NULL);
  for (int i = 0; i < c->source_count; i++) {
    char *msl = translated(c->sources[i]);
    id shader = msl ? library(device, msl) : nil, fragment = shader ? function(shader, "main0") : nil, reflection = nil;
    free(msl);
    id made = fragment ? pipeline(device, quad, fragment, RGB, &reflection) : nil;
    unsigned long size;
    id members = block(reflection, &size);
    if (made && size > UNIFORMS) {
      LOGE("a chart's shader is left out: its uniforms take %lu bytes", size);
      drop(made);
      made = nil;
    }
    gpu.pipelines[i] = made, gpu.sizes[i] = size, c->ready[i] = made;
    gpu.builtins[i][0] = member(members, "time", 1);
    gpu.builtins[i][1] = member(members, "screenSize", 2);
    gpu.builtins[i][2] = member(members, "UVScale", 2);
    for (int j = 0; j < c->count; j++) {
      Effect *e = &c->effects[j];
      if (e->source != i) continue;
      for (int k = 0; k < e->count; k++) e->uniforms[k].at = member(members, e->uniforms[k].name, e->uniforms[k].size);
    }
    drop(fragment);
    drop(shader);
  }
  drop(quad);
  drop(grab);
  drop(show);
  drop(own);
  id sampling = SEND(Get, objc_getClass("MTLSamplerDescriptor"), "new");
  SEND(SetNumber, sampling, "setMinFilter:", LINEAR);
  SEND(SetNumber, sampling, "setMagFilter:", LINEAR);
  gpu.sampler = SEND(With, device, "newSamplerStateWithDescriptor:", sampling);
  drop(sampling);
}

static void release(void) {
  if (!gpu.built) return;
  for (int i = 0; i < gpu.count; i++) drop(gpu.pipelines[i]);
  drop(gpu.grab);
  drop(gpu.show);
  drop(gpu.sampler);
  drop(gpu.targets[0]);
  drop(gpu.targets[1]);
  free(gpu.pipelines);
  free(gpu.builtins);
  free(gpu.sizes);
  gpu = (Gpu){.chart = gpu.chart};
}

static void resize(id device, int width, int height) {
  typedef id (*Describe)(id, SEL, unsigned long, unsigned long, unsigned long, bool);
  id described = SEND(Describe, objc_getClass("MTLTextureDescriptor"), "texture2DDescriptorWithPixelFormat:width:height:mipmapped:",
                      gpu.format, width, height, false);
  SEND(SetNumber, described, "setUsage:", USAGE);
  SEND(SetNumber, described, "setStorageMode:", PRIVATE);
  for (int i = 0; i < 2; i++) {
    drop(gpu.targets[i]);
    gpu.targets[i] = SEND(With, device, "newTextureWithDescriptor:", described);
  }
  gpu.width = width, gpu.height = height;
}

// one pass of drawing over the viewport of target, reading from, with its fragment bytes
static void pass(id buffer, id target, unsigned long load, id drawing, Viewport v, float scale, id from,
                 const void *bytes, unsigned long size) {
  id described = SEND(Get, objc_getClass("MTLRenderPassDescriptor"), "renderPassDescriptor");
  id color = SEND(GetAt, SEND(Get, described, "colorAttachments"), "objectAtIndexedSubscript:", 0);
  SEND(Set, color, "setTexture:", target);
  SEND(SetNumber, color, "setLoadAction:", load);
  SEND(SetNumber, color, "setStoreAction:", STORE);
  id encoder = SEND(With, buffer, "renderCommandEncoderWithDescriptor:", described);
  float uv[] = {scale, 1};
  SEND(Set, encoder, "setRenderPipelineState:", drawing);
  SEND(SetViewport, encoder, "setViewport:", v);
  SEND(Bytes, encoder, "setVertexBytes:length:atIndex:", uv, sizeof uv, 0);
  // a shader's other samplers read the screen too, as they do in GL where every sampler starts on unit 0
  for (int i = 0; i < SAMPLERS; i++) {
    SEND(SetAt, encoder, "setFragmentTexture:atIndex:", from, i);
    SEND(SetAt, encoder, "setFragmentSamplerState:atIndex:", gpu.sampler, i);
  }
  if (size) SEND(Bytes, encoder, "setFragmentBytes:length:atIndex:", bytes, size, 0);
  ((void (*)(id, SEL, unsigned long, unsigned long, unsigned long))objc_msgSend)(
      encoder, sel_registerName("drawPrimitives:vertexStart:vertexCount:"), STRIP, 0, 4);
  SEND(Do, encoder, "endEncoding");
}

static void put(unsigned char *bytes, int at, const float *values, int floats) {
  if (at >= 0) memcpy(bytes + at, values, floats * sizeof *values);
}

// the screen's stage is copied into a target, then each pass reads the target the last one drew and draws into the
// other, and the last target is shown. passes over the play area draw only there, global ones over the whole stage
static void draw(id buffer, id screen, const Frame *f, int count, int width, int height) {
  const Chart *c = f->chart;
  Place p = place(f, width, height);
  unsigned top = (unsigned)p.top;
  int from = 0;
  if (width != gpu.width || p.rows != gpu.height) resize(SEND(Get, screen, "device"), width, p.rows);
  for (int i = 0; i <= p.boxed; i++)
    pass(buffer, gpu.targets[i], DONT_CARE, gpu.grab, (Viewport){0, 0, width, p.rows, 0, 1}, 1, screen, &top,
         sizeof top);
  for (int i = 0; i < count; i++) {
    const float *values = c->frame + c->order[i];
    const Effect *e = &c->effects[(int)*values++ - 1];
    const int *builtin = gpu.builtins[e->source];
    int x = e->global ? 0 : p.left;
    float size[] = {(float)width, (float)p.rows}, scale[] = {(float)(width - 2 * x) / (float)width, 1};
    unsigned char bytes[UNIFORMS];
    memset(bytes, 0, gpu.sizes[e->source]);
    for (int j = 0; j < e->count; j++) {
      put(bytes, e->uniforms[j].at, values, e->uniforms[j].size);
      values += e->uniforms[j].size;
    }
    put(bytes, builtin[0], &f->time, 1);
    put(bytes, builtin[1], size, 2);
    put(bytes, builtin[2], scale, 2);
    pass(buffer, gpu.targets[!from], LOAD, gpu.pipelines[e->source], (Viewport){x, 0, width - 2 * x, p.rows, 0, 1},
         scale[0], gpu.targets[from], bytes, gpu.sizes[e->source]);
    from = !from;
  }
  pass(buffer, screen, LOAD, gpu.show, (Viewport){0, p.top, width, p.rows, 0, 1}, 1, gpu.targets[from], &top,
       sizeof top);
}

// the drawable the effects were drawn over, until metal presents it
static _Atomic(id) passing;

// draws the effects over a drawable in a command buffer of unity's queue, true when they were (it then presents it)
static bool effects(id queue, id drawable) {
  Frame f;
  if (!take_frame(&f)) return false;
  void *pool = objc_autoreleasePoolPush();
  if (f.fresh) {
    release();
    free_chart(f.left);
  }
  gpu.chart = f.chart;
  id screen = SEND(Get, drawable, "texture");
  unsigned long format = SEND(Number, screen, "pixelFormat");
  int count = 0;
  // unity's drawables are only drawn to: the layer's next ones can be read too
  if (f.chart && SEND(Bool, screen, "isFramebufferOnly")) {
    SEND(SetBool, SEND(Get, drawable, "layer"), "setFramebufferOnly:", false);
  } else if (f.chart) {
    if (gpu.built && gpu.format != format) release();
    if (!gpu.built) build(SEND(Get, screen, "device"), format);
    count = order(&f);
  }
  if (count) {
    id buffer = SEND(Get, queue, "commandBuffer");
    draw(buffer, screen, &f, count, (int)SEND(Number, screen, "width"), (int)SEND(Number, screen, "height"));
    atomic_store(&passing, drawable);
    SEND(Set, buffer, "presentDrawable:", drawable);
    SEND(Do, buffer, "commit");
  }
  objc_autoreleasePoolPop(pool);
  return count;
}

// unity 2022 commits a frame, then presents its drawable once it's scheduled: the effects are drawn there in a command
// buffer of their own, after the frame's on the queue it last committed to
static Do real_commit, real_present;
static _Atomic(id) committed;

static void commit(id buffer, SEL selector) {
  atomic_store_explicit(&committed, SEND(Get, buffer, "commandQueue"), memory_order_relaxed);
  real_commit(buffer, selector);
}

static void present(id drawable, SEL selector) {
  id queue = atomic_load_explicit(&committed, memory_order_relaxed), ours = drawable;
  // the present of a drawable the effects were drawn over is the real one
  if (atomic_compare_exchange_strong(&passing, &ours, nil) || !queue || !effects(queue, drawable))
    real_present(drawable, selector);
}

// the command buffers' class is only known by making one
void swizzle_present(void) {
  static bool done;
  if (done) return;
  done = true;
  id (*system_device)(void) = dlsym(RTLD_DEFAULT, "MTLCreateSystemDefaultDevice");
  void *pool = objc_autoreleasePoolPush();
  id device = system_device(), queue = SEND(Get, device, "newCommandQueue");
  Method method = class_getInstanceMethod(object_getClass(SEND(Get, queue, "commandBuffer")), sel_registerName("commit"));
  real_commit = (Do)method_setImplementation(method, (IMP)commit);
  method = class_getInstanceMethod(objc_getClass("CAMetalDrawable"), sel_registerName("present"));
  real_present = (Do)method_setImplementation(method, (IMP)present);
  drop(queue);
  drop(device);
  objc_autoreleasePoolPop(pool);
}
