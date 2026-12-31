// The sky draws after the opaque phase, only where nothing covered it.
@TestOn('vm')
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'support/gpu_available.dart';

const int _size = 32;

Future<Uint8List> _render(Scene scene) async {
  final recorder = ui.PictureRecorder();
  scene.render(
    PerspectiveCamera(position: vm.Vector3(0, 0, 5)),
    ui.Canvas(recorder),
    viewport: const ui.Rect.fromLTWH(0, 0, _size + 0.0, _size + 0.0),
    pixelRatio: 1.0,
  );
  final image = await recorder.endRecording().toImage(_size, _size);
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  image.dispose();
  return bytes.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final noGpu = gpuAvailable()
      ? null
      : 'Requires a GPU device: --enable-impeller --enable-flutter-gpu.';

  setUpAll(() async {
    if (noGpu == null) await Scene.initializeStaticResources();
  });

  test('the sky drawn after the opaque phase stays behind it', () async {
    final scene = Scene()
      ..antiAliasingMode = AntiAliasingMode.none
      ..skybox = Skybox(
        GradientSkySource(
          zenithColor: vm.Vector3(0, 0, 1),
          horizonColor: vm.Vector3(0, 0, 1),
          groundColor: vm.Vector3(0, 0, 1),
          sunColor: vm.Vector3.zero(),
        ),
      );
    addTearDown(scene.dispose);
    scene.add(
      Node(
        mesh: Mesh(
          CuboidGeometry(vm.Vector3.all(1.5)),
          UnlitMaterial()..baseColorFactor = vm.Vector4(1, 0, 0, 1),
        ),
      ),
    );
    final glass = UnlitMaterial()
      ..alphaMode = AlphaMode.blend
      ..baseColorFactor = vm.Vector4(0, 0.5, 0, 0.5);
    scene.add(
      Node(
        mesh: Mesh(CuboidGeometry(vm.Vector3(20, 1, 0.1)), glass),
        localTransform: vm.Matrix4.translation(vm.Vector3(0, 2.2, 0)),
      ),
    );
    final pixels = await _render(scene);
    (int, int, int) at(int x, int y) {
      final i = (y * _size + x) * 4;
      return (pixels[i], pixels[i + 1], pixels[i + 2]);
    }

    final cube = at(_size ~/ 2, _size ~/ 2);
    expect(cube.$1, greaterThan(cube.$3 + 60), reason: '$cube');
    final sky = at(2, _size ~/ 2);
    expect(sky.$3, greaterThan(sky.$1 + 60), reason: '$sky');
    // The blended bar lies over the sky, so both show.
    final bar = [for (var y = 0; y < _size ~/ 2; y++) at(2, y)];
    expect(
      bar.any((c) => c.$2 > sky.$2 + 20 && c.$3 > c.$1 + 20),
      isTrue,
      reason: '$bar',
    );
  }, skip: noGpu);
}
