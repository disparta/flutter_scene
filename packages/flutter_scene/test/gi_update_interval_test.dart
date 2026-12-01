// GlobalIlluminationSettings.updateInterval solves the irradiance field on
// every Nth frame, and reducedPrepass leaves the depth prepass at ambient
// occlusion's size. The frame's own passes and textures show which is active.
@TestOn('vm')
library;

import 'dart:ui' as ui;

import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart';

import 'support/gpu_available.dart';

const int _size = 64;

Scene _room() {
  final material = PhysicallyBasedMaterial()..roughnessFactor = 1.0;
  final scene = Scene()
    ..environment = EnvironmentMap.empty()
    ..add(
      Node(
        localTransform: Matrix4.translation(Vector3(0, -1, 0)),
        mesh: Mesh(CuboidGeometry(Vector3(6, 0.2, 6)), material),
      ),
    )
    ..add(Node(mesh: Mesh(CuboidGeometry(Vector3.all(1)), material)))
    ..add(Node()..addComponent(DirectionalLightComponent(DirectionalLight())));
  // The interval is under test, not the frame pacing.
  scene.maxGpuFramesInFlight = 0;
  scene.renderQuality.adaptiveGlobalIllumination = false;
  scene.globalIllumination
    ..enabled = true
    ..volumeMode = IrradianceVolumeMode.fitScene
    ..resolution = Vector3(4, 4, 4);
  return scene;
}

Future<void> _frame(Scene scene) async {
  final recorder = ui.PictureRecorder();
  scene.render(
    PerspectiveCamera(position: Vector3(0, 2, 6), target: Vector3.zero()),
    ui.Canvas(recorder),
    viewport: const ui.Rect.fromLTWH(0, 0, _size + 0.0, _size + 0.0),
    pixelRatio: 1.0,
  );
  (await recorder.endRecording().toImage(_size, _size)).dispose();
}

/// Whether each of [count] frames, once the field has filled, ran [pass].
Future<List<bool>> _ran(Scene scene, String pass, int count) async {
  for (var i = 0; i < 40; i++) {
    await _frame(scene);
  }
  final ran = <bool>[];
  for (var i = 0; i < count; i++) {
    await _frame(scene);
    ran.add(
      scene.renderStats.latest!.views
          .expand((view) => view.passes)
          .any((p) => p.name == pass),
    );
  }
  return ran;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final noGpu = gpuAvailable()
      ? null
      : 'Requires a GPU device: --enable-impeller --enable-flutter-gpu.';

  setUpAll(() async {
    if (noGpu == null) await Scene.initializeStaticResources();
  });

  for (final (interval, solves) in [(1, 8), (4, 2)]) {
    test('updateInterval $interval solves $solves of 8 frames', () async {
      final scene = _room()..globalIllumination.updateInterval = interval;
      addTearDown(scene.dispose);
      for (final pass in ['IrradianceInjectPass', 'IrradianceBlendPass']) {
        final ran = await _ran(scene, pass, 8);
        expect(ran.where((r) => r), hasLength(solves), reason: '$pass $ran');
      }
    }, skip: noGpu);
  }

  test('reducedPrepass keeps the prepass at half size', () async {
    Scene.debugAllowRenderGraphCapture = true;
    addTearDown(() => Scene.debugAllowRenderGraphCapture = false);
    Future<Set<int>> depthWidths({required bool reduced}) async {
      final scene = _room()..globalIllumination.reducedPrepass = reduced;
      scene.ambientOcclusion
        ..enabled = true
        ..halfResolution = true;
      await _frame(scene);
      await _frame(scene);
      final capture = scene.captureRenderGraph();
      await _frame(scene);
      final result = await capture;
      scene.dispose();
      return {
        for (final r in result.resources)
          if (r.key == 'linear_depth') r.width,
      };
    }

    expect(await depthWidths(reduced: false), {_size});
    expect(await depthWidths(reduced: true), {_size ~/ 2});
  }, skip: noGpu);
}
