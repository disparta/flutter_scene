import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CompactVertexGeometry packing', () {
    test('round-trips unit normals and alpha/AO within 8-bit tolerance', () {
      final normals = Float32List.fromList([
        0, 1, 0, // up
        0, -1, 0, // down
        1, 0, 0, // +x
        0, 0, -1, // -z (south pole)
        0.57735027, 0.57735027, 0.57735027, // diagonal +
        -0.57735027, -0.57735027, -0.57735027, // diagonal -
      ]);
      final colors = Float32List.fromList([
        0.02, 0.05, 0.01, 0.25, // dark linear color + glossy alpha
        0.5, 0.8, 0.2, 0.75, // mid linear color + matte AO
        1.0, 1.0, 1.0, 1.0, // white
        0.0, 0.0, 0.0, 0.0, // black
        0.18, 0.36, 0.72, 0.5, // mixed
        0.9, 0.1, 0.04, 0.92, // mixed
      ]);
      final positions = Float32List(6 * 3);
      for (var i = 0; i < 18; i++) {
        positions[i] = i * 0.5 - 3.0;
      }

      final packed = CompactVertexGeometry.packCompactVertices(
        positions: positions,
        vertexCount: 6,
        normals: normals,
        colors: colors,
      );
      expect(packed.length, 6 * 5);

      for (var v = 0; v < 6; v++) {
        expect(packed[v * 5], closeTo(positions[v * 3], 1e-6));
        expect(packed[v * 5 + 1], closeTo(positions[v * 3 + 1], 1e-6));
        expect(packed[v * 5 + 2], closeTo(positions[v * 3 + 2], 1e-6));

        final (nx, ny, nz, a) = CompactVertexGeometry.unpackNormalAo(
          packed[v * 5 + 3],
        );
        final dot =
            nx * normals[v * 3] +
            ny * normals[v * 3 + 1] +
            nz * normals[v * 3 + 2];
        expect(dot, greaterThan(0.999), reason: 'normal $v');
        expect(a, closeTo(colors[v * 4 + 3], 1 / 255 + 1e-4));

        final (r, g, b) = CompactVertexGeometry.unpackColor(packed[v * 5 + 4]);
        // Gamma-2.0 packing error in sqrt space is <= 0.5 / 255.
        expect(math.sqrt(r), closeTo(math.sqrt(colors[v * 4]), 0.6 / 255));
        expect(math.sqrt(g), closeTo(math.sqrt(colors[v * 4 + 1]), 0.6 / 255));
        expect(math.sqrt(b), closeTo(math.sqrt(colors[v * 4 + 2]), 0.6 / 255));
      }
    });
  });

  group('Scene.canDirectToDisplay', () {
    bool check({
      bool requested = true,
      bool captureLinearColor = false,
      bool debugActive = false,
      bool enableMsaa = false,
      bool captureOpaqueColor = false,
      bool displayReferredActive = false,
      bool wantSsr = false,
      bool wantGodRays = false,
      bool wantDof = false,
      bool hasBeforeTonemapEffects = false,
      bool enableTaa = false,
      bool autoExposureEnabled = false,
      bool bloomEnabled = false,
      bool wantSceneColorHistory = false,
      bool hasHdrCustomPasses = false,
    }) => Scene.canDirectToDisplay(
      requested: requested,
      captureLinearColor: captureLinearColor,
      debugActive: debugActive,
      enableMsaa: enableMsaa,
      captureOpaqueColor: captureOpaqueColor,
      displayReferredActive: displayReferredActive,
      wantSsr: wantSsr,
      wantGodRays: wantGodRays,
      wantDof: wantDof,
      hasBeforeTonemapEffects: hasBeforeTonemapEffects,
      enableTaa: enableTaa,
      autoExposureEnabled: autoExposureEnabled,
      bloomEnabled: bloomEnabled,
      wantSceneColorHistory: wantSceneColorHistory,
      hasHdrCustomPasses: hasHdrCustomPasses,
    );

    test(
      'allows direct display when requested and no HDR feature is active',
      () {
        expect(check(), isTrue);
        expect(check(requested: false), isFalse);
      },
    );

    test('falls back to HDR whenever an HDR feature is active', () {
      expect(check(captureLinearColor: true), isFalse);
      expect(check(debugActive: true), isFalse);
      expect(check(enableMsaa: true), isFalse);
      expect(check(captureOpaqueColor: true), isFalse);
      expect(check(displayReferredActive: true), isFalse);
      expect(check(wantSsr: true), isFalse);
      expect(check(wantGodRays: true), isFalse);
      expect(check(wantDof: true), isFalse);
      expect(check(hasBeforeTonemapEffects: true), isFalse);
      expect(check(enableTaa: true), isFalse);
      expect(check(autoExposureEnabled: true), isFalse);
      expect(check(bloomEnabled: true), isFalse);
      expect(check(wantSceneColorHistory: true), isFalse);
      expect(check(hasHdrCustomPasses: true), isFalse);
    });
  });
}
