// Evaluates the world-space irradiance field once per pixel of the depth
// prepass, so the lit shader reads one texel instead of the probes
// around every fragment it shades (overdraw included).
//
// The target holds two panels side by side so the lit shader reaches both
// through its one occlusion sampler: the left half is a copy of the
// occlusion chain's output (white when the chain is off), the right half is
// the field's E(n)/pi at the prepass surface, premultiplied by a validity
// flag in alpha. Background texels write zero, which lets a bilinear read
// that straddles a silhouette normalize by alpha instead of darkening.

// The lit shader's defaults, so the shared receiver computes at the same
// precision here as it does there.
precision mediump float;
precision highp int;

#include <view_projection.glsl>
#include <irradiance_field.glsl>

uniform ScreenFieldInfo {
  // xy: the projection scale (see view_projection.glsl). z: the far plane,
  // past which a texel is background.
  highp vec4 proj;
  // xyz: world-space camera position.
  highp vec4 camera_position;
  // The camera basis in xyz. camera_right.w and camera_up.w are the NDC
  // position of the view axis; camera_forward.w is 1 for an orthographic
  // camera.
  highp vec4 camera_right;
  highp vec4 camera_up;
  highp vec4 camera_forward;
  // The lit shader's five irradiance-field vectors, same layout and names so
  // the shared receiver reads them unchanged.
  highp vec4 gi_grid;
  highp vec4 gi_anchor;
  highp vec4 gi_counts;
  highp vec4 gi_atlas;
  highp vec4 gi_visibility;
}
frag_info;

uniform highp sampler2D linear_depth_normal;
uniform highp sampler2D irradiance_field;
uniform sampler2D occlusion;

#include <irradiance_receiver.glsl>

in vec2 v_uv;

out vec4 frag_color;

vec3 DecodeViewNormal(vec2 e) {
  vec3 n = vec3(e.x, e.y, 1.0 - abs(e.x) - abs(e.y));
  if (n.z < 0.0) {
    n.xy = (1.0 - abs(n.yx)) * ProbeOctSign(n.xy);
  }
  return normalize(n);
}

// The light the field gives the prepass surface at uv, or zero where the
// prepass drew nothing.
vec4 FieldPanel(vec2 uv) {
  highp vec4 depth_normal = textureLod(linear_depth_normal, uv, 0.0);
  highp float depth = depth_normal.r;
  bool orthographic = frag_info.camera_forward.w > 0.5;
  if ((!orthographic && depth <= 0.0) || depth >= frag_info.proj.z) {
    return vec4(0.0);
  }

  // The prepass writes planar view depth with the eye at the origin looking
  // down +z, so the lateral offsets follow from the projection.
  highp vec3 view_position = ViewPositionFromUv(
      uv, depth, frag_info.proj.xy,
      vec3(frag_info.camera_right.w, frag_info.camera_up.w,
           frag_info.camera_forward.w));
  highp vec3 world_position = frag_info.camera_position.xyz +
                              frag_info.camera_right.xyz * view_position.x +
                              frag_info.camera_up.xyz * view_position.y +
                              frag_info.camera_forward.xyz * view_position.z;
  vec3 view_normal = DecodeViewNormal(depth_normal.gb);
  vec3 world_normal = normalize(frag_info.camera_right.xyz * view_normal.x +
                                frag_info.camera_up.xyz * view_normal.y +
                                frag_info.camera_forward.xyz * view_normal.z);
  vec3 view = orthographic
      ? -frag_info.camera_forward.xyz
      : normalize(frag_info.camera_position.xyz - world_position);

  highp vec3 irradiance = vec3(0.0);
  if (IrradianceFieldCoverage(world_position) > 0.0) {
    if (IrradianceFieldUsesSh()) {
      irradiance = SampleIrradianceFieldSh(world_position, world_normal, view);
    } else {
      irradiance = SampleIrradianceField(world_position, world_normal, view);
    }
  }
  return vec4(irradiance, 1.0);
}

void main() {
  bool field_panel = v_uv.x >= 0.5;
  vec2 uv = vec2((v_uv.x - (field_panel ? 0.5 : 0.0)) * 2.0, v_uv.y);
  if (field_panel) {
    frag_color = FieldPanel(uv);
  } else {
    frag_color = textureLod(occlusion, uv, 0.0);
  }
}
