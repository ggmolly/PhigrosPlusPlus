// a chart's shader effects (extras.lua): effects.c takes them from lua, a backend draws them over each frame on the
// render thread as phigros.tools does (web/src/player/effects.ts): gles.c on android, metal.c on ios
#include <stdbool.h>
#include <stddef.h>

typedef struct {
  char *name;
  int size;  // its floats: 1, 2 or 4
  int at;    // where the backend sets it in its shader, -1 for nowhere
} Uniform;

typedef struct {
  int source, count, floats;  // its shader among the chart's, its uniforms and their floats
  bool global;
  Uniform *uniforms;
} Effect;

typedef struct {
  char **sources;  // GLSL on android, MSL on ios
  Effect *effects;
  bool *ready;  // by source: whether the backend could make it, else its effects are left out
  int *order;   // the offsets in frame of the effects a frame runs, in the order they run
  int source_count, count;
  float *frame;  // the render thread's copy of the last frame
} Chart;

// a frame as take_frame gives it. fresh: the chart changed, so the backend drops what it made for the one before,
// then frees left
typedef struct {
  Chart *chart, *left;  // the chart to draw, none once lua closed it
  bool fresh;
  size_t floats;  // of chart->frame
  // the chart's time in seconds, the play area's share of the screen's width and the stage's share of its height
  float time, area, stage;
} Frame;

// false when there's nothing to do: no chart to make or drop, no effect on
bool take_frame(Frame *f);
void free_chart(Chart *c);
// puts the frame's effects that are ready in chart->order, gives how many
int order(const Frame *f);

// where a frame with effects is drawn on a screen: the stage's rows down from the top and how many, the columns left
// of the play area, and whether the passes start boxed in it (then what they leave of their targets is the screen)
typedef struct {
  int top, rows, left;
  bool boxed;
} Place;
Place place(const Frame *f, int width, int height);
