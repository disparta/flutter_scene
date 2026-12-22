// Gradient sky rendered directly into a display-referred LDR target: runs the
// same sky gradient + sun disk as flutter_scene_sky_gradient.frag, then applies
// exposure, color grading, AgX tone mapping and sRGB encoding inline (matching
// flutter_scene_resolve_fast.frag) so ScenePass can skip the HDR target and
// ResolvePass on low-end GPUs.
#define FLUTTER_SCENE_DEFAULT_FLOAT_PRECISION mediump
precision mediump float;
precision highp int;

uniform GradientSkyInfo {
  vec4 zenith_color;
  vec4 horizon_color;
  vec4 ground_color;
  // xyz = direction toward the sun (world), w = sun disk sharpness exponent.
  vec4 sun_direction;
  // rgb = sun disk color (linear HDR).
  vec4 sun_color;
}
sky_info;

#include <resolve_fast.glsl>

in vec3 v_ray;

out vec4 frag_color;

void main() {
  vec3 dir = normalize(v_ray);
  highp vec3 color;
  if (dir.y >= 0.0) {
    color = mix(sky_info.horizon_color.rgb, sky_info.zenith_color.rgb,
                sqrt(dir.y));
  } else {
    color = mix(sky_info.horizon_color.rgb, sky_info.ground_color.rgb,
                sqrt(-dir.y));
  }
  float s = max(dot(dir, normalize(sky_info.sun_direction.xyz)), 0.0);
  color += sky_info.sun_color.rgb * pow(s, sky_info.sun_direction.w);
  color += sky_info.sun_color.rgb * (0.15 * pow(s, 8.0));

  frag_color = vec4(DisplayFast(color), 1.0);
}
