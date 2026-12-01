// BloomSettings.groupedPrefilter thresholds one bilinear tap per 2x2 group of
// source texels. A wide highlight blooms the same either way; one a single
// pixel wide, near the threshold, only blooms when every texel is read alone.
@TestOn('vm')
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart';

import 'support/gpu_available.dart';

// Twice the largest first bloom mip, so the prefilter reads 2x2 texels.
const int _size = 512;

/// The light bloom adds beside a bar [width] pixels wide.
Future<double> _glow({required double width, required bool grouped}) async {
  // One pixel of the view plane at the bar's distance.
  const pixel = 4.0 / _size;
  final scene = Scene()
    ..environment = EnvironmentMap.empty()
    ..toneMapping = ToneMappingMode.linear
    ..add(
      Node(
        mesh: Mesh(
          CuboidGeometry(Vector3(width * pixel, 8, 0.01)),
          UnlitMaterial()
            ..baseColorFactor = Vector4(1.6, 1.6, 1.6, 1)
            ..vertexColorWeight = 0,
        ),
      ),
    );
  scene.maxGpuFramesInFlight = 0;
  scene.antiAliasingMode = AntiAliasingMode.none;
  scene.postProcess.bloom
    ..enabled = true
    ..intensity = 1.0
    ..groupedPrefilter = grouped;
  late double glow;
  for (var frame = 0; frame < 2; frame++) {
    final recorder = ui.PictureRecorder();
    scene.render(
      PerspectiveCamera(
        fovRadiansY: 2 * math.atan(2 / 5),
        position: Vector3(0, 0, 5),
        target: Vector3.zero(),
      ),
      ui.Canvas(recorder),
      viewport: const ui.Rect.fromLTWH(0, 0, _size + 0.0, _size + 0.0),
      pixelRatio: 1.0,
    );
    final image = await recorder.endRecording().toImage(_size, _size);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    image.dispose();
    glow = 0;
    final edge = _size ~/ 2 + width ~/ 2 + 4;
    for (var x = edge; x < edge + 16; x++) {
      glow += bytes.getUint8((_size ~/ 2 * _size + x) * 4);
    }
  }
  scene.dispose();
  return glow / 16;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final noGpu = gpuAvailable()
      ? null
      : 'Requires a GPU device: --enable-impeller --enable-flutter-gpu.';

  setUpAll(() async {
    if (noGpu == null) await Scene.initializeStaticResources();
  });

  test('grouping keeps a wide highlight and drops a faint glint', () async {
    expect(BloomSettings().groupedPrefilter, isFalse);
    final wide = await _glow(width: 64, grouped: false);
    final wideGrouped = await _glow(width: 64, grouped: true);
    final glint = await _glow(width: 1, grouped: false);
    final glintGrouped = await _glow(width: 1, grouped: true);
    printOnFailure('$wide $wideGrouped, $glint $glintGrouped');
    expect(wide, greaterThan(10));
    expect(wideGrouped, closeTo(wide, wide * 0.05));
    expect(glint, greaterThan(0.5));
    expect(glintGrouped, lessThan(glint * 0.6));
  }, skip: noGpu);
}
