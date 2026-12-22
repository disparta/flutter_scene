import 'dart:math' as math;
import 'dart:typed_data';

import 'package:scene3d/src/geometry/geometry.dart';
import 'package:scene3d/src/geometry/interleaved_layout.dart';
import 'package:scene3d/src/geometry/mesh_data.dart';
import 'package:scene3d/src/geometry/vertex_layout.dart';
import 'package:scene_core/src/base/foundation.dart';
import 'package:scene_core/src/gpu/gpu.dart' as gpu;
import 'package:vector_math/vector_math.dart' as vm;

/// Bytes per vertex in [CompactVertexGeometry]: `vec3 position` (12 B),
/// `float packed_normal_ao` (4 B: 8-bit oct X, 8-bit oct Y, 8-bit alpha/AO),
/// `float packed_color` (4 B: 8-bit gamma-2.0 R, G, B).
const int kCompactVertexBytes = 20;

/// Single-buffer vertex slot for [CompactVertexGeometry].
const VertexBufferDescriptor kCompactVertexBuffer = VertexBufferDescriptor(
  strideInBytes: kCompactVertexBytes,
  attributes: [
    VertexAttributeDescriptor(
      name: 'position',
      format: gpu.VertexFormat.float32x3,
    ),
    VertexAttributeDescriptor(
      name: 'packed_normal_ao',
      format: gpu.VertexFormat.float32,
      offsetInBytes: 12,
    ),
    VertexAttributeDescriptor(
      name: 'packed_color',
      format: gpu.VertexFormat.float32,
      offsetInBytes: 16,
    ),
  ],
);

/// Instance-rate transform buffer matching `SceneEncoder`'s 80-byte instance
/// record without requiring an active `instance_color` attribute in the shader.
const VertexBufferDescriptor kCompactInstanceTransformBuffer =
    VertexBufferDescriptor(
      strideInBytes: 80,
      stepMode: gpu.VertexStepMode.instance,
      attributes: [
        VertexAttributeDescriptor(
          name: 'model_transform_0',
          format: gpu.VertexFormat.float32x4,
        ),
        VertexAttributeDescriptor(
          name: 'model_transform_1',
          format: gpu.VertexFormat.float32x4,
          offsetInBytes: 16,
        ),
        VertexAttributeDescriptor(
          name: 'model_transform_2',
          format: gpu.VertexFormat.float32x4,
          offsetInBytes: 32,
        ),
        VertexAttributeDescriptor(
          name: 'model_transform_3',
          format: gpu.VertexFormat.float32x4,
          offsetInBytes: 48,
        ),
      ],
    );

/// Layout for movable or instanced [CompactVertexGeometry]: 20-byte vertex
/// stream at slot 0 plus the 80-byte instance-rate model transform at slot 1.
const VertexLayoutDescriptor kCompactVertexInstancedLayout =
    VertexLayoutDescriptor(
      buffers: [kCompactVertexBuffer, kCompactInstanceTransformBuffer],
    );

/// Layout for world-space static [CompactVertexGeometry]: only the single
/// 20-byte vertex stream at slot 0, with no instance buffer.
const VertexLayoutDescriptor kCompactVertexStaticLayout =
    VertexLayoutDescriptor(buffers: [kCompactVertexBuffer]);

/// Single-VBO, 20-byte-per-vertex geometry for vertex-colored meshes with no
/// texture coordinates or tangents.
///
/// Replaces the engine's 72-byte, 6-stream unskinned layout with one 20-byte
/// interleaved stream:
///
/// * `position` (`vec3`, offset 0)
/// * `packed_normal_ao` (`float`, offset 12): exact 24-bit integer storing
///   octahedral normal X (bits 0..7), octahedral normal Y (bits 8..15), and
///   linear vertex color alpha / baked AO (bits 16..23).
/// * `packed_color` (`float`, offset 16): exact 24-bit integer storing
///   gamma-2.0 (`sqrt`) RGB in bits 0..7, 8..15, 16..23.
///
/// Because every packed value is an exact integer in `[0, 16777215]`, it passes
/// cleanly through IEEE-754 `float32` on every GPU without NaN or subnormal
/// hazards and requires no extra `flutter_gpu` vertex formats.
/// {@category Geometry}
class CompactVertexGeometry extends UnskinnedGeometry {
  CompactVertexGeometry.fromArrays({
    required Float32List positions,
    Float32List? normals,
    Float32List? colors,
    List<int>? indices,
    gpu.PrimitiveType primitiveType = gpu.PrimitiveType.triangle,
    vm.Aabb3? bounds,
    this.staticWorld = false,
  }) {
    if (positions.length % 3 != 0) {
      throw ArgumentError(
        'positions has ${positions.length} floats; expected a multiple of 3',
      );
    }
    final vertexCount = positions.length ~/ 3;
    this.primitiveType = primitiveType;
    setVertexLayout(
      staticWorld ? kCompactVertexStaticLayout : kCompactVertexInstancedLayout,
      bindsModelTransform: !staticWorld,
    );
    // The bounds, culling and every depth-style pass follow the vertices.
    if (staticWorld) vertexSpace = VertexSpace.world;

    if (bounds != null) {
      final center = (bounds.min + bounds.max) * 0.5;
      setLocalBounds(
        bounds,
        vm.Sphere.centerRadius(center, (bounds.max - center).length),
      );
    } else if (vertexCount > 0) {
      scanLocalBoundsFromPositions(positions, vertexCount);
    }

    final resolvedNormals =
        normals ??
        (vertexCount > 0 && primitiveType == gpu.PrimitiveType.triangle
            ? InterleavedLayoutAdapter.generateNormals(
                positions: positions,
                vertexCount: vertexCount,
                indices: indices,
              )
            : null);

    final packed = packCompactVertices(
      positions: positions,
      vertexCount: vertexCount,
      normals: resolvedNormals,
      colors: colors,
    );
    final packedIndices = indices == null
        ? null
        : InterleavedLayoutAdapter.packIndices(indices);
    final vertexBytes = packed.lengthInBytes;
    final indexBytes = packedIndices?.bytes.lengthInBytes ?? 0;

    final buffers = gpu.createGeometryBuffers(
      vertexBytes > 0 ? vertexBytes : 20,
      indexBytes,
    );
    if (vertexBytes > 0) {
      gpu.writeGeometryData(
        buffers.vertex,
        packed,
        destinationOffsetInBytes: 0,
      );
    }
    setVertices(
      gpu.BufferView(
        buffers.vertex,
        offsetInBytes: 0,
        lengthInBytes: vertexBytes,
      ),
      vertexCount,
    );
    if (packedIndices != null && indexBytes > 0) {
      final indexUpload = InterleavedLayoutAdapter.indexUploadView(
        packedIndices.bytes,
        is32Bit: packedIndices.is32Bit,
      );
      gpu.writeGeometryData(
        buffers.index,
        indexUpload,
        destinationOffsetInBytes: buffers.indexBaseOffset,
      );
      setIndices(
        gpu.BufferView(
          buffers.index,
          offsetInBytes: buffers.indexBaseOffset,
          lengthInBytes: indexBytes,
        ),
        packedIndices.is32Bit ? gpu.IndexType.int32 : gpu.IndexType.int16,
      );
    }
  }

  factory CompactVertexGeometry.fromMeshData(
    MeshData data, {
    bool staticWorld = false,
  }) => CompactVertexGeometry.fromArrays(
    positions: data.positions,
    normals: data.normals,
    colors: data.colors,
    indices: data.indices,
    primitiveType: data.primitiveType,
    staticWorld: staticWorld,
  );

  /// Whether vertices are already baked in world space and skip the
  /// instance-rate model transform buffer.
  final bool staticWorld;

  /// Packs [positions], [normals], and linear [colors] into the 20-byte
  /// (5-float) compact interleaved layout.
  @visibleForTesting
  static Float32List packCompactVertices({
    required Float32List positions,
    required int vertexCount,
    Float32List? normals,
    Float32List? colors,
  }) {
    final out = Float32List(vertexCount * 5);
    for (var v = 0; v < vertexCount; v++) {
      final o = v * 5;
      out[o] = positions[v * 3];
      out[o + 1] = positions[v * 3 + 1];
      out[o + 2] = positions[v * 3 + 2];

      double nx = 0.0, ny = 0.0, nz = 1.0;
      if (normals != null) {
        nx = normals[v * 3];
        ny = normals[v * 3 + 1];
        nz = normals[v * 3 + 2];
      }
      final l1 = nx.abs() + ny.abs() + nz.abs();
      var ox = l1 > 1e-8 ? nx / l1 : 0.0;
      var oy = l1 > 1e-8 ? ny / l1 : 0.0;
      if (nz < 0.0) {
        final sx = ox >= 0.0 ? 1.0 : -1.0;
        final sy = oy >= 0.0 ? 1.0 : -1.0;
        final tx = (1.0 - oy.abs()) * sx;
        final ty = (1.0 - ox.abs()) * sy;
        ox = tx;
        oy = ty;
      }
      final qx = ((ox * 0.5 + 0.5) * 255.0).round().clamp(0, 255);
      final qy = ((oy * 0.5 + 0.5) * 255.0).round().clamp(0, 255);

      double r = 1.0, g = 1.0, b = 1.0, a = 1.0;
      if (colors != null) {
        r = colors[v * 4];
        g = colors[v * 4 + 1];
        b = colors[v * 4 + 2];
        a = colors[v * 4 + 3];
      }
      final qa = (a * 255.0).round().clamp(0, 255);
      final qr = (math.sqrt(r.clamp(0.0, 1.0)) * 255.0).round().clamp(0, 255);
      final qg = (math.sqrt(g.clamp(0.0, 1.0)) * 255.0).round().clamp(0, 255);
      final qb = (math.sqrt(b.clamp(0.0, 1.0)) * 255.0).round().clamp(0, 255);

      out[o + 3] = (qx | (qy << 8) | (qa << 16)).toDouble();
      out[o + 4] = (qr | (qg << 8) | (qb << 16)).toDouble();
    }
    return out;
  }

  /// Decodes a packed normal+alpha float back into `(nx, ny, nz, a)` matching
  /// the GLSL unpack math, for unit tests.
  @visibleForTesting
  static (double, double, double, double) unpackNormalAo(double packed) {
    final p = (packed + 0.5).floor();
    final ox = (p & 255) * (2.0 / 255.0) - 1.0;
    final oy = ((p >> 8) & 255) * (2.0 / 255.0) - 1.0;
    final a = ((p >> 16) & 255) / 255.0;
    var x = ox;
    var y = oy;
    final z = 1.0 - x.abs() - y.abs();
    if (z < 0.0) {
      final t = -z;
      x += x >= 0.0 ? -t : t;
      y += y >= 0.0 ? -t : t;
    }
    final len = math.sqrt(x * x + y * y + z * z);
    final inv = len > 0 ? 1.0 / len : 0.0;
    return (x * inv, y * inv, z * inv, a);
  }

  /// Decodes a packed gamma-2.0 RGB float back into linear `(r, g, b)`.
  @visibleForTesting
  static (double, double, double) unpackColor(double packed) {
    final p = (packed + 0.5).floor();
    final r = (p & 255) / 255.0;
    final g = ((p >> 8) & 255) / 255.0;
    final b = ((p >> 16) & 255) / 255.0;
    return (r * r, g * g, b * b);
  }

  @override
  @internal
  bool get isReadable => false;
}
