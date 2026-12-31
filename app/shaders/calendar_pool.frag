#include <flutter/runtime_effect.glsl>

uniform vec2 size;
uniform float sheen;
uniform float tilt;
uniform vec2 touch;
uniform float elapsed;
out vec4 fragColor;

// Two crossed wave trains refract the floor light. The current touch bends
// the nearest band in step with the ellipse drawn on the surface above it.
void main() {
  vec2 px = FlutterFragCoord().xy;
  vec2 p = px * (7. / size.x);
  float a = tilt * .26;
  if (elapsed < 1.) {
    vec2 q = (px - touch * size) * vec2(1., 1.45);
    float d = length(q);
    float radius = 6. + 92. * elapsed * (2. - elapsed);
    float f = (d - radius) * .093;
    p += (q / (1. + d)) * (.29 * (1. - elapsed) * f / (.3 + f*f));
  }
  p += .34 * sin(p.yx * vec2(2., 2.4) + vec2(a, -a));
  p += .18 * cos(p.yx * 2.8 - a);
  float x = sin(p.x * 3.1 + 1.1*sin(p.y * 2.3 + a));
  float y = cos(p.y * 3. + .8*sin(p.x * 3.3 - a));
  float z = sin((p.x + p.y) * 2.1 + a);
  float line = min(abs(x + .48*y), abs(y + .53*z));
  float bright = sheen * (.61 / (1. + 420.*line*line)
                         + .37 / (1. + 60.*line*line));
  fragColor = vec4(bright);
}
