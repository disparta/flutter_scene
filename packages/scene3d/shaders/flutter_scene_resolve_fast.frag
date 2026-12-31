// The resolve pass for the frames that use none of its optional effects:
// exposure, the color grading resolve_fast.glsl applies, the AgX tone mapping
// operator and display encoding. ResolvePass picks it over
// flutter_scene_resolve.frag when the frame has no chromatic aberration,
// bloom, auto exposure, vignette, film grain, dither, grading LUT or debug
// view.
//
// The full shader spends nine pow() a pixel (grading gamma, the AgX toe and
// the sRGB encode) and carries every disabled effect behind a uniform
// branch, in float32. On a budget GPU that is the largest single cost of a
// frame that draws nothing else: a Mali-G52 MC1 spends 19 ms of a 1080p
// frame in the AgX and grading maths alone. Here the color maths run at
// mediump, the toe's pow() runs only for pixels with a channel in the toe,
// and the display encode is three square roots.
#define FLUTTER_SCENE_DEFAULT_FLOAT_PRECISION mediump
precision mediump float;
precision highp int;

#include <resolve_fast.glsl>

uniform sampler2D scene_color;

in highp vec2 v_uv;

out vec4 frag_color;

void main() {
  highp vec2 uv =
      resolve_info.flip_y > 0.5 ? vec2(v_uv.x, 1.0 - v_uv.y) : v_uv;
  highp vec4 hdr = texture(scene_color, uv);
  float alpha = hdr.a;
  vec3 mapped = DisplayFast(alpha > 0.0 ? hdr.rgb / alpha : vec3(0.0));
  frag_color = vec4(mapped * alpha, alpha);
}
