// GlobalIlluminationSettings.screenSpaceReceiver evaluates the irradiance
// field at the depth prepass and has the lit shader read that. The picture
// must match the per-fragment receiver's, under either receiver and with
// ambient occlusion on or off, and the frame's passes show which one ran.
@TestOn('vm')
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart';

import 'support/gpu_available.dart';

const int _size = 96;

PhysicallyBasedMaterial _matte(Vector4 color) => PhysicallyBasedMaterial()
  ..baseColorFactor = color
  ..vertexColorWeight = 0
  ..roughnessFactor = 1.0
  ..metallicFactor = 0.0;

Node _slab(Vector3 size, Vector3 at, Vector4 color) => Node(
  localTransform: Matrix4.translation(at),
  mesh: Mesh(CuboidGeometry(size), _matte(color)),
);

/// A white floor and box beside a red wall the sun lights, so the bounce
/// tints them.
Future<({Uint8List pixels, Set<String> passes})> _render({
  required bool screen,
  required IrradianceFieldReceiver receiver,
  required bool occlusion,
  double intensity = 4.0,
}) async {
  final scene = Scene()
    ..environment = EnvironmentMap.empty()
    ..add(_slab(Vector3(6, 0.4, 6), Vector3(0, -1.2, 0), Vector4(1, 1, 1, 1)))
    ..add(_slab(Vector3(0.4, 4, 6), Vector3(-3, 1, 0), Vector4(1, 0, 0, 1)))
    ..add(_slab(Vector3.all(1), Vector3(0, -0.5, 0), Vector4(1, 1, 1, 1)))
    ..add(
      Node()..addComponent(
        DirectionalLightComponent.aimed(
          DirectionalLight(intensity: 4),
          Vector3(-1, -0.4, 0)..normalize(),
        ),
      ),
    );
  scene.maxGpuFramesInFlight = 0;
  scene.renderQuality.adaptiveGlobalIllumination = false;
  scene.ambientOcclusion.enabled = occlusion;
  scene.globalIllumination
    ..enabled = true
    ..volumeMode = IrradianceVolumeMode.fitScene
    ..resolution = Vector3(6, 6, 6)
    ..intensity = intensity
    ..hysteresis = 0.5
    ..receiver = receiver
    ..screenSpaceReceiver = screen;
  late Uint8List pixels;
  for (var frame = 0; frame < 24; frame++) {
    final recorder = ui.PictureRecorder();
    scene.render(
      PerspectiveCamera(position: Vector3(2, 2, 5), target: Vector3.zero()),
      ui.Canvas(recorder),
      viewport: const ui.Rect.fromLTWH(0, 0, _size + 0.0, _size + 0.0),
      pixelRatio: 1.0,
    );
    final image = await recorder.endRecording().toImage(_size, _size);
    pixels = (await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    ))!.buffer.asUint8List();
    image.dispose();
  }
  final passes = {
    for (final view in scene.renderStats.latest!.views)
      for (final pass in view.passes) pass.name,
  };
  scene.dispose();
  return (pixels: pixels, passes: passes);
}

double _meanDifference(Uint8List a, Uint8List b) {
  var sum = 0;
  for (var i = 0; i < a.length; i++) {
    sum += (a[i] - b[i]).abs();
  }
  return sum / a.length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final noGpu = gpuAvailable()
      ? null
      : 'Requires a GPU device: --enable-impeller --enable-flutter-gpu.';

  setUpAll(() async {
    if (noGpu == null) await Scene.initializeStaticResources();
  });

  for (final receiver in [
    IrradianceFieldReceiver.full,
    IrradianceFieldReceiver.sphericalHarmonics,
  ]) {
    for (final occlusion in [false, true]) {
      test('${receiver.name}, occlusion $occlusion: same light', () async {
        final surface = await _render(
          screen: false,
          receiver: receiver,
          occlusion: occlusion,
        );
        final screen = await _render(
          screen: true,
          receiver: receiver,
          occlusion: occlusion,
        );
        final unlit = await _render(
          screen: false,
          receiver: receiver,
          occlusion: occlusion,
          intensity: 0,
        );
        expect(surface.passes, isNot(contains('IrradianceScreenPass')));
        expect(screen.passes, contains('IrradianceScreenPass'));
        final bounce = _meanDifference(surface.pixels, unlit.pixels);
        final change = _meanDifference(surface.pixels, screen.pixels);
        printOnFailure('bounce $bounce, change $change');
        expect(bounce, greaterThan(2));
        expect(change, lessThan(bounce * 0.15));
      }, skip: noGpu);
    }
  }
}
