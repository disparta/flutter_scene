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

uniform ResolveInfo {
  float exposure;
  float tone_mapping_mode;
  float flip_y;
  float grading_enabled;

  float brightness;
  float contrast;
  float saturation;
  float temperature;

  float tint;
  float _pad0;
  float _pad1;
  float _pad2;

  vec4 lift;
  vec4 gamma;
  vec4 gain;

  float chromatic_aberration_enabled;
  float chromatic_aberration_intensity;
  float time;
  float _pad3;

  float vignette_enabled;
  float vignette_intensity;
  float vignette_radius;
  float vignette_smoothness;

  float grain_enabled;
  float grain_intensity;
  float _pad4;
  float _pad5;

  float bloom_enabled;
  float bloom_intensity;
  float debug_view_active;
  float debug_view_split;

  vec4 agx_params;
  vec4 lut_params;
}
resolve_info;

in vec3 v_ray;

out vec4 frag_color;

vec3 AgXFast(vec3 color, vec4 params) {
  const float kCrossover = 0.18;
  const float kShoulderMax = 1.0 - kCrossover;
  const mat3 kInset = mat3(
      0.544814746488245, 0.140416948464053, 0.0888104196149096,
      0.373787398372697, 0.754137554567394, 0.178871756420858,
      0.0813978551390581, 0.105445496968552, 0.732317823964232);
  const mat3 kOutset = mat3(
      1.96488741169489, -0.299313364904742, -0.164352742528393,
      -0.855988495690215, 1.32639796461980, -0.238183969428088,
      -0.108898916004672, -0.0270845997150571, 1.40253671195648);
  vec3 x = kInset * max(color, vec3(0.0));
  vec3 s = x - kCrossover;
  vec3 slope_s = params.z * s;
  vec3 curve =
      slope_s * (1.0 + s / params.w) / (1.0 + slope_s / kShoulderMax) +
      kCrossover;
  if (any(lessThan(x, vec3(kCrossover)))) {
    vec3 p = pow(x, vec3(params.x));
    curve = mix(curve, p / (p + params.y), lessThan(x, vec3(kCrossover)));
  }
  return clamp(kOutset * min(curve, vec3(1.0)), 0.0, 1.0);
}

vec3 LinearToSRGBFast(vec3 color) {
  vec3 s1 = sqrt(color);
  vec3 s2 = sqrt(s1);
  vec3 s3 = sqrt(s2);
  vec3 curve = 0.585122381 * s1 + 0.783140355 * s2 - 0.368262736 * s3;
  return mix(color * 12.92, curve, step(0.0031308, color));
}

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

  vec3 c = min(color * resolve_info.exposure, vec3(1024.0));
  if (resolve_info.grading_enabled > 0.5) {
    c *= vec3(1.0 + resolve_info.temperature * 0.2,
              1.0 + resolve_info.tint * 0.2,
              1.0 - resolve_info.temperature * 0.2) *
         resolve_info.brightness;
    const float kMidGray = 0.18;
    c = max((c - kMidGray) * resolve_info.contrast + kMidGray, vec3(0.0));
    float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
    c = mix(vec3(luma), c, resolve_info.saturation);
  }
  vec3 mapped = LinearToSRGBFast(AgXFast(c, resolve_info.agx_params));
  frag_color = vec4(mapped, 1.0);
}
