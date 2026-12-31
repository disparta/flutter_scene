@TestOn('vm')
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_scene/scene.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vector_math/vector_math.dart' as vm;

import 'support/gpu_available.dart';

const int _size = 32;

// Two frames of [scene] on a canvas, and the passes the second one ran.
Future<({Uint8List pixels, List<String> passes})> _render(
  Scene scene, {
  vm.Vector3? target,
}) async {
  // Frames recorded in one go would otherwise wait for the first one's GPU.
  scene.maxGpuFramesInFlight = 0;
  late ui.Picture picture;
  for (var frame = 0; frame < 2; frame++) {
    final recorder = ui.PictureRecorder();
    scene.render(
      PerspectiveCamera(
        position: vm.Vector3(0, 0, 5),
        target: target ?? vm.Vector3.zero(),
      ),
      ui.Canvas(recorder),
      viewport: const ui.Rect.fromLTWH(0, 0, _size + 0.0, _size + 0.0),
      pixelRatio: 1.0,
    );
    picture = recorder.endRecording();
  }
  final image = await picture.toImage(_size, _size);
  final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  image.dispose();
  return (
    pixels: bytes.buffer.asUint8List(),
    passes: [
      for (final view in scene.renderStats.latest!.views)
        for (final pass in view.passes) pass.name,
    ],
  );
}

String _resolveInfoBlock(String file) {
  final source = File('shaders/$file').readAsStringSync();
  final start = source.indexOf('uniform ResolveInfo {');
  return source.substring(start, source.indexOf('resolve_info;', start));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final noGpu = gpuAvailable()
      ? null
      : 'Requires a GPU device: --enable-impeller --enable-flutter-gpu.';

  setUpAll(() async {
    if (noGpu == null) await Scene.initializeStaticResources();
  });

  test('the lean shaders declare the resolve shader\'s own block', () {
    expect(
      _resolveInfoBlock('resolve_fast.glsl'),
      _resolveInfoBlock('flutter_scene_resolve.frag'),
    );
  });

  group('Scene.directToDisplay', () {
    Scene skyScene() => Scene()
      ..antiAliasingMode = AntiAliasingMode.none
      ..toneMapping = ToneMappingMode.agx
      ..exposure = 1.3
      ..skybox = Skybox(GradientSkySource());

    test('draws the gradient sky as the resolve pass would', () async {
      for (final graded in [false, true]) {
        final scene = skyScene();
        addTearDown(scene.dispose);
        scene.postProcess.colorGrading
          ..enabled = graded
          ..temperature = 0.35
          ..tint = 0.1
          ..contrast = 1.08
          ..saturation = 1.15
          ..brightness = 0.95;
        final resolved = await _render(scene);
        expect(resolved.passes, contains('ResolvePass'));
        scene.directToDisplay = true;
        final direct = await _render(scene);
        expect(direct.passes, isNot(contains('ResolvePass')));
        for (var i = 0; i < resolved.pixels.length; i++) {
          expect(
            direct.pixels[i],
            closeTo(resolved.pixels[i], 3),
            reason: 'graded $graded, byte $i',
          );
        }
      }
    }, skip: noGpu);

    test('goes back to the HDR path while a frame needs it', () async {
      final scene = skyScene()..directToDisplay = true;
      addTearDown(scene.dispose);
      expect((await _render(scene)).passes, isNot(contains('ResolvePass')));
      scene.postProcess.bloom.enabled = true;
      expect((await _render(scene)).passes, contains('ResolvePass'));
      scene.postProcess.bloom.enabled = false;
      // Nor does the sky's direct shader have every grading control.
      scene.postProcess.colorGrading
        ..enabled = true
        ..vibrance = 0.5;
      expect((await _render(scene)).passes, contains('ResolvePass'));
      scene.postProcess.colorGrading.enabled = false;
      expect((await _render(scene)).passes, isNot(contains('ResolvePass')));
      // A display step after the scene keeps the LDR target, off the resolve.
      scene.antiAliasingMode = AntiAliasingMode.fxaa;
      final fxaa = await _render(scene);
      expect(fxaa.passes, isNot(contains('ResolvePass')));
      expect(fxaa.passes, contains('FxaaPass'));
    }, skip: noGpu);
  });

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
