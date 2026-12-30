#include <flutter/runtime_effect.glsl>

uniform vec2 size;
uniform float phase;
uniform float level;
uniform float night;
uniform float opacity;
out vec4 fragColor;

// Interference between three travelling wave fronts concentrates light
// on the floor. A filled pool has no visible edge or drain vortex, so
// leave the curl, radial wave and waterline work to transitions only.
void main() {
  if (level <= 0.) {
    fragColor = vec4(0.);
    return;
  }
  vec2 p = FlutterFragCoord().xy / size;
  float ratio = size.y / size.x;
  float t = phase * 6.2831853;
  vec2 coord = vec2(p.x, p.y * ratio) * 7.;
  float wet = 1.;
  float crest = 0.;
  float ripple = 0.;
  if (level < 1.) {
    vec2 drain = (p - vec2(.901,.932)) * vec2(1.,ratio);
    float d = length(drain);
    float flow = 4. * level * (1. - level);
    float swirl = sin(d*119. + t*5. - 14.*level);
    float edge = 1.07 - 1.16*level + sin(p.x*7.+t*3.)*.011
      + .005*sin(p.x*24.-t*4.) + flow*(.23*(.5-p.x) + .025*swirl);
    float depth = p.y - edge;
    if (depth < -.05) {
      fragColor = vec4(0.);
      return;
    }
    wet = smoothstep(-.005,.006,depth);
    crest = exp(-abs(depth)*170.);
    ripple = flow*exp(-d*7.)*(.5+.5*swirl);
    coord += flow*(drain*mat2(.35,1.0,-1.0,.35))/(.12+d*3.);
  }
  vec2 a = coord + .34*sin(coord.yx*vec2(2.,2.4)+vec2(t,-t));
  a += .21*cos(a.yx*2.6+t*2.);
  float x = sin(a.x*3.1+1.1*sin(a.y*2.3+t));
  float y = cos(a.y*3.+.8*sin(a.x*3.3-t));
  float z = sin((a.x+a.y)*2.1+t);
  float light = min(abs(x+.48*y),abs(y+.53*z));
  float streak = .55*exp(-21.*light)+.34*exp(-7.*light);
  vec3 lightColor=mix(vec3(.70,.82,.86),vec3(.855,.918,.943),p.y);
  vec3 darkColor=mix(vec3(.084,.192,.24),vec3(.137,.248,.305),p.y);
  vec3 color=mix(lightColor,darkColor,night);
  color+=(.030-.018*night)*(x+y*.55+z*.45);
  color+=vec3(.94,1.,1.)*(streak*(.14-.075*night)+ripple*.21+crest*.28);
  // Blend the glass tint in the same pass as the water. Both channels of
  // premultiplied output must receive the same factor, including the crest.
  float alpha=clamp(wet*.89+crest*.5,0.,1.)*opacity;
  fragColor=vec4(clamp(color,0.,1.)*alpha,alpha);
}
