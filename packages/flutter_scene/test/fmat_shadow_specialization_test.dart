// The sun-shadow sampling `buildMaterials` compiles into an app's materials:
// every filter by default, or one filter and a cascade limit, with or
// without no-shadow twins.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:flutter_scene/scene.dart' show DirectionalShadowFilter;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks/hooks.dart';
// ignore: implementation_imports
import 'package:scene3d/src/fmat/build_materials.dart';
// ignore: implementation_imports
import 'package:scene3d/src/fmat/fmat.dart';
// ignore: implementation_imports
import 'package:scene3d/src/fmat/fmat_emitter.dart';
// ignore: implementation_imports
import 'package:scene3d/src/generated_assets/lighting_features.dart';
// ignore: implementation_imports
import 'package:scene_core/src/generated_assets/generated_assets.dart';
// ignore: implementation_imports
import 'package:scene_core/src/gpu/web/shader_bundle_generated.dart' as fb;

const _lit = '''
material {
  name: "Plain",
  shading_model: lit,
  environment_lighting: false,
  parameters: [
    { type: float, name: gain, default: 1.0 },
  ],
}

fragment {
  void Surface(inout MaterialInputs material) {
    material.base_color = vec4(vec3(material_params.gain), 1.0);
  }
}
''';

BuildInput _input(Directory root, Map<String, Object?> defines) {
  final builder = BuildInputBuilder()
    ..setupShared(
      packageRoot: root.uri,
      packageName: 'app',
      outputDirectoryShared: root.uri.resolve('build_out/shared/'),
      outputFile: root.uri.resolve('build_out/output.json'),
      userDefines: PackageUserDefines(
        workspacePubspec: PackageUserDefinesSource(
          defines: defines,
          basePath: root.uri.resolve('pubspec.yaml'),
        ),
      ),
    )
    ..setupBuildInput();
  builder.config.setupBuild(linkingEnabled: false);
  CodeAssetExtension(
    targetArchitecture: Architecture.arm64,
    targetOS: OS.android,
    linkModePreference: LinkModePreference.dynamic,
    android: AndroidCodeConfig(targetNdkApi: 21),
  ).setupBuildInput(builder);
  return builder.build();
}

/// What one build shipped: the defines its index lists, and each fragment
/// entry's OpenGL ES source.
typedef _Built = ({List<String> defines, Map<String, String> gles});

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('fs_shadow_spec');
    void write(String path, String contents) => (File.fromUri(
      root.uri.resolve(path),
    )..parent.createSync(recursive: true)).writeAsStringSync(contents);
    write(
      'pubspec.yaml',
      'name: app\nflutter:\n  assets:\n    - $generatedAssetsEntry\n',
    );
    write('assets/plain.fmat', _lit);
    write(
      '.dart_tool/package_config.json',
      jsonEncode({
        'configVersion': 2,
        'packages': [
          {
            'name': 'scene3d',
            'rootUri':
                '${Directory.current.absolute.uri.resolve('../scene3d/')}',
            'packageUri': 'lib/',
          },
        ],
      }),
    );
  });
  tearDown(() => root.deleteSync(recursive: true));

  _Built shipped() {
    final files = Directory.fromUri(
      root.uri.resolve('$generatedAssetsDirectory/'),
    ).listSync(recursive: true).whereType<File>().toList();
    final index =
        jsonDecode(
              files
                  .singleWhere((f) => f.path.endsWith('.index.json'))
                  .readAsStringSync(),
            )
            as Map;
    final bundle = fb.ShaderBundle(
      files
          .singleWhere((f) => f.path.endsWith('.shaderbundle'))
          .readAsBytesSync(),
    );
    return (
      defines: (index['defines']! as List).cast<String>(),
      gles: {
        for (final shader in bundle.shaders!)
          shader.name!: utf8.decode(
            shader.openglEs!.shader!,
            allowMalformed: true,
          ),
      },
    );
  }

  int shadowReads(String gles) =>
      RegExp(r'textureLod\w*\(shadow_map').allMatches(gles).length;

  test(
    'hook user-defines pick the filter, the cascades and the twins',
    () async {
      await buildMaterials(
        buildInput: _input(root, const {
          'flutter_scene_directional_shadow_filter': 'bilinear',
          'flutter_scene_max_shadow_cascades': 1,
          'flutter_scene_shadow_variants': true,
        }),
        buildOutput: BuildOutputBuilder(),
      );
      final built = shipped();
      expect(built.defines, [
        '$kShadowFilterDefine ${DirectionalShadowFilter.bilinear.index}',
        '$kShadowCascadesDefine 1',
      ]);
      expect(shadowReads(built.gles['Plain']!), 0);
      // One bilinear tap, and the translucent casters' tint.
      expect(shadowReads(built.gles['PlainShadow']!), 13);
      expect(
        built.gles['PlainShadow'],
        isNot(contains('light_space_matrix[1]')),
      );
    },
  );

  test('softnessShadowOffset lifts the receiver and drops the slope', () async {
    Future<_Built> built(Map<String, Object?> defines, {bool? argument}) async {
      await buildMaterials(
        buildInput: _input(root, defines),
        buildOutput: BuildOutputBuilder(),
        directionalShadowFilter: 'bilinearPcf',
        maxShadowCascades: 1,
        softnessShadowOffset: argument,
      );
      final result = shipped();
      Directory.fromUri(
        root.uri.resolve('$generatedAssetsDirectory/'),
      ).deleteSync(recursive: true);
      return result;
    }

    const define = {'flutter_scene_softness_shadow_offset': true};
    final plain = await built(const {});
    final offset = await built(define);
    expect(plain.defines, isNot(contains(kSoftnessShadowOffsetDefine)));
    expect(offset.defines, contains(kSoftnessShadowOffsetDefine));
    // The spot shadows keep the other clamp of a slope to two tile depths.
    final slopeClamp = RegExp(r'vec2\(-2\.0\), vec2\(2\.0\)');
    int slopes(_Built built) =>
        slopeClamp.allMatches(built.gles['Plain']!).length;
    expect(slopes(offset), slopes(plain) - 1);
    final liftCap = RegExp(r'min\(.*, 8\.0\)');
    expect(plain.gles['Plain'], isNot(contains(liftCap)));
    expect(offset.gles['Plain'], contains(liftCap));
    expect(
      shadowReads(offset.gles['Plain']!),
      shadowReads(plain.gles['Plain']!),
    );
    // The argument wins over the user-define.
    final off = await built(define, argument: false);
    expect(off.gles['Plain'], plain.gles['Plain']);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('without them every filter and cascade stays in one entry', () async {
    await buildMaterials(
      buildInput: _input(root, const {}),
      buildOutput: BuildOutputBuilder(),
    );
    final built = shipped();
    expect(built.defines, isEmpty);
    expect(built.gles, isNot(contains('PlainShadow')));
    expect(shadowReads(built.gles['Plain']!), greaterThan(20));
    expect(built.gles['Plain'], contains('light_space_matrix[3]'));
  });

  test('every filter and cascade count compiles, arguments first', () async {
    final reads = <String, int>{};
    for (final (i, filter) in kDirectionalShadowFilterNames.indexed) {
      await buildMaterials(
        buildInput: _input(root, const {
          'flutter_scene_directional_shadow_filter': 'rotatedPoisson',
        }),
        buildOutput: BuildOutputBuilder(),
        directionalShadowFilter: filter,
        maxShadowCascades: 1 + i % 4,
      );
      final built = shipped();
      expect(built.defines.first, '$kShadowFilterDefine $i');
      reads[filter] = shadowReads(built.gles['Plain']!);
      Directory.fromUri(
        root.uri.resolve('$generatedAssetsDirectory/'),
      ).deleteSync(recursive: true);
    }
    expect(reads['bilinear'], lessThan(reads['bilinearPcf']!));
    expect(reads['vsm'], lessThan(reads['bilinearPcf']!));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('the variants an app gets keep the choice', () {
    final compiled = compileFmat(_lit, fileName: 'plain.fmat');
    final sampling = shadowSamplingDefines(
      filter: 'bilinearPcf',
      maxCascades: 1,
      softnessOffset: true,
    );
    final variants = emitFragmentShaderVariants(
      compiled,
      generateShadowVariant: true,
      shadowSampling: sampling,
    );
    expect(variants.keys, unorderedEquals(['Plain', 'PlainShadow']));
    for (final define in sampling) {
      expect(variants['PlainShadow'], contains('#define $define\n'));
    }
    expect(variants['Plain'], contains('#define FLUTTER_SCENE_SKIP_SHADOWS'));
    expect(
      variants['PlainShadow'],
      isNot(contains('#define FLUTTER_SCENE_SKIP_SHADOWS')),
    );
  });

  test('the hook-side filter names follow the enum', () {
    expect(kDirectionalShadowFilterNames, [
      for (final filter in DirectionalShadowFilter.values) filter.name,
    ]);
    expect(() => shadowFilterIndex('soft'), throwsArgumentError);
    expect(() => shadowSamplingDefines(maxCascades: 5), throwsRangeError);
    // A light could never draw with a filter the engine left out.
    expect(
      () => shadowSamplingDefines(
        filter: 'bilinear',
        compiledOut: {LightingFeature.bilinearShadows},
      ),
      throwsArgumentError,
    );
  });
}
