#version 100
precision mediump float;

varying lowp vec2 uv;
uniform vec2 screenSize;
uniform sampler2D screenTexture;

uniform float size; // %10.0%

void main() {
  vec4 c = texture2D(screenTexture, uv);
  float brightest = dot(c, c);
  vec2 pixel_size = 1.0 / screenSize;
  float r = min(size, 64.0);
  for (float i = 0.0; i < 128.0; i++) {
    float x = i - r;
    if (x >= r) break;
    for (float j = 0.0; j < 128.0; j++) {
      float y = j - r;
      if (y >= r) break;
      if (x * x + y * y > r * r) continue;
      vec4 new_c = texture2D(screenTexture, uv + pixel_size * vec2(x, y));
      float new_length = dot(new_c, new_c);
      if (new_length > brightest) {
        brightest = new_length;
        c = new_c;
      }
    }
  }
  gl_FragColor = c;
}
