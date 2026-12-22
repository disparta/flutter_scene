// What the two shaders that resolve to display color without the full resolve
// shader share: flutter_scene_resolve_fast.frag and
// flutter_scene_sky_gradient_ldr.frag. The color maths of
// flutter_scene_resolve.frag for exposed color, grading that uses only white
// balance, brightness, contrast (linear working space) and saturation, the AgX
// operator, and the display encode, at mediump with the toe's pow() only for
// pixels in the toe. gradingFitsFastResolve in resolve_info.dart says when that
// is all a frame needs.
//
// The block is the full shader's, member for member, so packResolveInfo
// serves all three (a test holds them in step).

uniform ResolveInfo {
  float exposure;
  // 0 = PBR Neutral, 1 = ACES, 2 = Reinhard, 3 = linear, 4 = AgX.
  float tone_mapping_mode;
  // 1.0 -> flip V when sampling scene_color. The scene color is a
  // render-to-texture target, and its sampled Y orientation differs by
  // backend (the OpenGL ES backend's FBO is bottom-up); the Dart side
  // sets this so the resolved image is upright everywhere. Flutter GPU
  // exposes no way to do this in the shader (no backend macro).
  float flip_y;
  // 1.0 -> apply the color grading controls below.
  float grading_enabled;

  float brightness;
  float contrast;
  float saturation;
  float temperature;

  float tint;
  float _pad0;
  float _pad1;
  float _pad2;

  // Only the xyz channels are used; w is padding.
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
  float dither_enabled;
  float _pad5;

  float bloom_enabled;
  float bloom_intensity;
  // Surface debug view. x: 1 when a view is active, so its display-referred
  // pixels copy through untouched (no exposure, tone mapping, or display
  // encoding). y: the split as a fraction of the width, negative for the
  // whole viewport; pixels at or right of it are the view.
  float debug_view_active;
  float debug_view_split;

  vec4 agx_params;

  // x: grading-LUT blend, 0 disables. y: the cube edge length (the strip
  // texture is y*y wide and y tall). zw: reserved.
  vec4 lut_params;

  // xyz: CPU-computed Bradford/LMS white balance gain, w: vibrance.
  vec4 white_balance_vibrance;
  // x: contrast pivot, y: working space (0 linear, 1 log, 2 display sRGB),
  // z: split toning balance, w: split toning strength.
  vec4 grading_space_pivot;
  // xyz: shadows tint, w: shadowsStart.
  vec4 smh_shadows;
  // xyz: midtones tint, w: shadowsEnd.
  vec4 smh_midtones;
  // xyz: highlights tint, w: highlightsStart.
  vec4 smh_highlights;
  // xyz: split toning shadows RGB, w: highlightsEnd.
  vec4 split_shadows;
  // xyz: split toning highlights RGB, w: reserved.
  vec4 split_highlights;
  // xy: vignette center, z: vignette roundness, w: reserved.
  vec4 vignette_extra;
  // xyz: vignette linear RGB tint, w: reserved.
  vec4 vignette_color;
}
resolve_info;

// AgX with the AllenWP curve, as AgXToneMapping in tone_mapping.glsl. The
// toe (below the crossover) is the only part that needs pow(); the shoulder
// is rational.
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

// The sRGB encode without pow(): within a third of an 8-bit step of the
// exact curve above its linear segment, which is kept exact.
vec3 LinearToSRGBFast(vec3 color) {
  vec3 s1 = sqrt(color);
  vec3 s2 = sqrt(s1);
  vec3 s3 = sqrt(s2);
  vec3 curve = 0.585122381 * s1 + 0.783140355 * s2 - 0.368262736 * s3;
  return mix(color * 12.92, curve, step(0.0031308, color));
}

// Linear HDR color to display-encoded color. The scene color is not
// pre-exposed, so exposure brings it into range in float32 before the mediump
// maths.
vec3 DisplayFast(highp vec3 linear_color) {
  highp vec3 exposed = linear_color * resolve_info.exposure;
  vec3 color = min(exposed, vec3(1024.0));
  if (resolve_info.grading_enabled > 0.5) {
    // ApplyColorGrading with every control past these neutral.
    color *= resolve_info.white_balance_vibrance.rgb * resolve_info.brightness;
    float pivot = resolve_info.grading_space_pivot.x;
    color = max((color - pivot) * resolve_info.contrast + pivot, vec3(0.0));
    float luma = dot(color, vec3(0.2126, 0.7152, 0.0722));
    color = max(mix(vec3(luma), color, resolve_info.saturation), vec3(0.0));
  }
  return LinearToSRGBFast(AgXFast(color, resolve_info.agx_params));
}
