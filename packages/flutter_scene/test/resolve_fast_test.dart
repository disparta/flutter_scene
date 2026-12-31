// The lean resolve shader: when ResolvePass picks it, and that it draws what
// the full one does.
@TestOn('vm')
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: implementation_imports
import 'package:scene3d/src/render/resolve_pass.dart';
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

  bool fast(
    void Function(PostProcessSettings settings) change, {
    ToneMappingMode mode = ToneMappingMode.agx,
    bool debug = false,
    bool bloom = false,
    bool autoExposure = false,
  }) {
    final settings = PostProcessSettings();
    change(settings);
    return ResolvePass.resolvesFast(
      toneMappingMode: mode,
      settings: settings,
      debugViewActive: debug,
      bloom: bloom,
      autoExposure: autoExposure,
    );
  }

  test('the lean shader takes the frames that need nothing it lacks', () {
    expect(fast((_) {}), isTrue);
    expect(
      fast(
        (s) => s.colorGrading
          ..enabled = true
          ..temperature = 0.3
          ..tint = -0.2
          ..brightness = 1.1
          ..contrast = 1.08
          ..contrastPivot = 0.2
          ..saturation = 1.2,
      ),
      isTrue,
    );
    // A control only counts while grading runs.
    expect(fast((s) => s.colorGrading.vibrance = 0.5), isTrue);
  });

  test('anything else gets the full shader', () {
    for (final mode in ToneMappingMode.values) {
      expect(fast((_) {}, mode: mode), mode == ToneMappingMode.agx);
    }
    expect(fast((_) {}, debug: true), isFalse);
    expect(fast((_) {}, bloom: true), isFalse);
    expect(fast((_) {}, autoExposure: true), isFalse);
    for (final change in <void Function(PostProcessSettings)>[
      (s) => s.dither = true,
      (s) => s.vignette.enabled = true,
      (s) => s.filmGrain.enabled = true,
      (s) => s.chromaticAberration.enabled = true,
    ]) {
      expect(fast(change), isFalse);
    }
    for (final change in <void Function(ColorGradingSettings)>[
      (g) => g.lift = vm.Vector3(0.1, 0, 0),
      (g) => g.gamma = vm.Vector3(1, 1.1, 1),
      (g) => g.gain = vm.Vector3(1, 1, 0.9),
      (g) => g.shadows = vm.Vector3(1.1, 1, 1),
      (g) => g.midtones = vm.Vector3(1.1, 1, 1),
      (g) => g.highlights = vm.Vector3(1.1, 1, 1),
      (g) => g.vibrance = 0.2,
      (g) => g.splitToningStrength = 0.3,
      (g) => g.workingSpace = ColorGradingSpace.log,
      (g) => g.workingSpace = ColorGradingSpace.srgb,
    ]) {
      expect(
        fast((s) {
          s.colorGrading.enabled = true;
          change(s.colorGrading);
        }),
        isFalse,
      );
    }
  });

  test('both shaders resolve a frame alike', () async {
    for (final graded in [false, true]) {
      final scene = Scene()
        ..antiAliasingMode = AntiAliasingMode.none
        ..toneMapping = ToneMappingMode.agx
        ..exposure = 1.2
        ..skybox = Skybox(GradientSkySource());
      addTearDown(scene.dispose);
      scene.postProcess.colorGrading
        ..enabled = graded
        ..temperature = 0.35
        ..tint = 0.1
        ..contrast = 1.08
        ..saturation = 1.15;
      final lean = await _render(scene);
      // A vignette of no strength changes nothing but the shader.
      scene.postProcess.vignette
        ..enabled = true
        ..intensity = 0;
      final full = await _render(scene);
      for (var i = 0; i < full.length; i++) {
        expect(lean[i], closeTo(full[i], 2), reason: 'graded $graded, byte $i');
      }
    }
  }, skip: noGpu);
}
