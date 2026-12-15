import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_directory_loader.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_installer.dart';
import 'package:plan_blind_box/mod_platform/mod_platform_services.dart';
import 'package:plan_blind_box/mod_platform/package/theme_package_payload.dart';

void main() {
  group('ThemePackageHandler production profile', () {
    test('is registered by the standard application package services', () {
      final services = ModPlatformServices.standard();

      expect(
        services.handlerRegistry.registeredKeys,
        containsAll(<String>{
          'content:task_template',
          'content:theme',
          'content:reward_rules',
        }),
      );
      expect(
        services.consumerRegistry.registeredKeys,
        contains('content:task_template'),
      );
      expect(
        services.consumerRegistry.registeredKeys,
        isNot(contains('content:theme')),
      );
    });

    test(
      'accepts a valid V1 theme and produces an immutable typed payload',
      () {
        final services = ModPlatformServices.standard();
        final package = services.validator.validate(_themeFiles());

        expect(package.handlerKey, 'content:theme');
        expect(package.payload, isA<ThemePackagePayload>());
        final payload = package.payload as ThemePackagePayload;
        expect(payload.tokens, _validTokens());
        expect(payload.requiredCapabilitiesToEnable, isEmpty);
        expect(
          () => payload.tokens['forest'] = '#000000',
          throwsA(isA<UnsupportedError>()),
        );
      },
    );

    test('canonicalizes accepted lowercase colors to uppercase', () {
      final tokens = _validTokens()..['forest'] = '#abcdef';
      final package = ModPlatformServices.standard().validator.validate(
        _themeFiles(tokens: tokens),
      );

      expect(
        (package.payload as ThemePackagePayload).tokens['forest'],
        '#ABCDEF',
      );
    });

    test('rejects a missing theme token', () {
      final tokens = _validTokens()..remove('canvas');
      expect(
        () => _validateTheme(tokens: tokens),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects an unknown theme token', () {
      final tokens = _validTokens()..['unexpected'] = '#112233';
      expect(
        () => _validateTheme(tokens: tokens),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects invalid color formats and non-string colors', () {
      for (final invalidColor in <Object>[
        '#FFF',
        '#GG1122',
        '#11223344',
        'red',
        123,
      ]) {
        final tokens = _validTokens()..['forest'] = invalidColor;
        expect(
          () => _validateTheme(tokens: tokens),
          throwsA(isA<FormatException>()),
          reason: 'Invalid color should be rejected: $invalidColor',
        );
      }
    });

    test('rejects unsupported or non-integer schema versions', () {
      for (final version in <Object>[0, 2, 1.0, '1']) {
        expect(
          () => _validateTheme(schemaVersion: version),
          throwsA(isA<FormatException>()),
          reason: 'Unsupported schema version should be rejected: $version',
        );
      }
    });

    test('rejects unknown top-level fields', () {
      expect(
        () => _validateTheme(extraTopLevel: true),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects duplicate JSON object keys at every object depth', () {
      final tokensJson = jsonEncode(_validTokens());
      final duplicateTopLevel =
          '{"schemaVersion":1,"schemaVersion":1,"tokens":$tokensJson}';
      final duplicateNestedTokens = tokensJson.replaceFirst(
        '"canvas":"#F7F8F3"',
        '"canvas":"#F7F8F3","canvas":"#F7F8F3"',
      );
      final duplicateNested =
          '{"schemaVersion":1,"tokens":$duplicateNestedTokens}';

      for (final rawContent in [duplicateTopLevel, duplicateNested]) {
        expect(
          () => _validateTheme(rawContent: rawContent),
          throwsA(isA<FormatException>()),
        );
      }
    });

    test('rejects files outside the declared Theme Profile inventory', () {
      expect(
        () => _validateTheme(
          extraFiles: {'content/extra.json': utf8.encode('{}')},
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('theme requires no host capabilities', () {
      final services = ModPlatformServices.standard();
      final package = services.validator.validate(_themeFiles());
      final permissions = package.manifest['permissions'] as List;

      expect(permissions, isEmpty);
      expect(package.payload.requiredCapabilitiesToEnable, isEmpty);
    });

    test('rejects a theme Manifest that requests any host capability', () {
      final files = _themeFiles(
        permissions: [
          {
            'capability': 'host.tasks.create',
            'required': false,
            'reason': 'Not permitted for a data-only theme package.',
          },
        ],
      );

      expect(
        () => ModPlatformServices.standard().validator.validate(files),
        throwsA(isA<FormatException>()),
      );
    });

    test('payload serialization and deserialization preserve all tokens', () {
      final services = ModPlatformServices.standard();
      final package = services.validator.validate(_themeFiles());
      final payload = package.payload as ThemePackagePayload;
      final serialized = jsonEncode(payload.toJson());
      final restored = ThemePackagePayload.fromJson(jsonDecode(serialized));

      expect(restored.tokens, payload.tokens);
      expect(restored.toJson(), payload.toJson());
    });

    test('requires the Theme Profile runtime API version 1', () {
      final files = _themeFiles(runtimeApiVersion: '2');
      expect(
        () => ModPlatformServices.standard().validator.validate(files),
        throwsA(isA<FormatException>()),
      );
    });

    test(
      'installs a real ZIP and reloads it through the production registry',
      () async {
        final temp = await Directory.systemTemp.createTemp('pb-theme-profile-');
        addTearDown(() async {
          if (await temp.exists()) await temp.delete(recursive: true);
        });

        final services = ModPlatformServices.standard();
        final installationRoot = Directory(
          '${temp.path}${Platform.pathSeparator}installed',
        );
        final installer = ModPackageInstaller(
          installationRoot: installationRoot,
          validator: services.validator,
        );
        final installed = await installer.installBytes(_zip(_themeFiles()));

        expect(installed.package.handlerKey, 'content:theme');
        expect(installed.package.payload, isA<ThemePackagePayload>());
        expect(
          File(
            '${installed.installDirectoryPath}${Platform.pathSeparator}'
            'content${Platform.pathSeparator}theme.json',
          ).existsSync(),
          isTrue,
        );

        final installation = <String, dynamic>{
          'isV1Package': true,
          'manifestVersion': 1,
          'installedModId': installed.modId,
          'installedVersion': installed.version,
          'publisherId': 'com.example.publisher',
          'packageDirectory': installed.installDirectoryPath,
          'fileDigests': installed.package.fileDigests,
          'sourceManifest': installed.package.manifest,
        };
        final reloaded = await ModPackageDirectoryLoader(
          installationRoot: installationRoot,
          validator: services.validator,
        ).load(installation);

        expect(reloaded.handlerKey, 'content:theme');
        expect(reloaded.payload, isA<ThemePackagePayload>());
        expect(
          (reloaded.payload as ThemePackagePayload).tokens,
          (installed.package.payload as ThemePackagePayload).tokens,
        );
      },
    );
  });
}

void _validateTheme({
  Map<String, Object>? tokens,
  Object schemaVersion = 1,
  bool extraTopLevel = false,
  String? rawContent,
  Map<String, List<int>> extraFiles = const <String, List<int>>{},
}) {
  final services = ModPlatformServices.standard();
  services.validator.validate(
    _themeFiles(
      tokens: tokens,
      schemaVersion: schemaVersion,
      extraTopLevel: extraTopLevel,
      rawContent: rawContent,
      extraFiles: extraFiles,
    ),
  );
}

Map<String, List<int>> _themeFiles({
  Map<String, Object>? tokens,
  Object schemaVersion = 1,
  bool extraTopLevel = false,
  String? rawContent,
  Map<String, List<int>> extraFiles = const <String, List<int>>{},
  String runtimeApiVersion = '1',
  List<Map<String, dynamic>> permissions = const <Map<String, dynamic>>[],
}) {
  final manifest = <String, dynamic>{
    'manifestVersion': 1,
    'id': 'com.example.theme',
    'version': '1.0.0',
    'name': {'en': 'Example Theme'},
    'description': 'A data-only Theme Profile V1 package.',
    'publisher': {'id': 'com.example.publisher'},
    'type': 'content',
    'contentKind': 'theme',
    'runtime': {
      'type': 'declarative',
      'apiVersion': runtimeApiVersion,
      'entrypoint': 'content/theme.json',
    },
    'compatibility': {
      'hostApi': '^1.0.0',
      'platforms': ['android'],
    },
    'ui': {
      'allowedModes': ['modal'],
      'defaultMode': 'modal',
    },
    'storage': {
      'local': {'enabled': false, 'quotaMiB': 0, 'persistent': false},
    },
    'permissions': permissions,
    'dependencies': <Map<String, dynamic>>[],
  };

  final contentDocument = <String, dynamic>{
    'schemaVersion': schemaVersion,
    'tokens': tokens ?? _validTokens(),
  };
  if (extraTopLevel) contentDocument['unexpected'] = true;

  final files = <String, List<int>>{
    'manifest.json': utf8.encode(jsonEncode(manifest)),
    'content/theme.json': utf8.encode(
      rawContent ?? jsonEncode(contentDocument),
    ),
    ...extraFiles,
  };
  files['integrity.json'] = utf8.encode(
    jsonEncode({
      'algorithm': 'SHA-256',
      'files': {
        for (final entry in files.entries)
          entry.key: sha256.convert(entry.value).toString(),
      },
    }),
  );
  return files;
}

Map<String, Object> _validTokens() => <String, Object>{
  'canvas': '#F7F8F3',
  'surface': '#FFFFFF',
  'inputSurface': '#F7F8F5',
  'forest': '#25493E',
  'deepForest': '#193B32',
  'leaf': '#6B9A79',
  'paleGreen': '#E5F0E5',
  'ink': '#23392E',
  'muted': '#78877B',
  'amber': '#EFAE5F',
  'paleAmber': '#FFF2DB',
  'rose': '#C6514A',
  'paleRose': '#FFECE9',
  'border': '#EBEEE6',
};

List<int> _zip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return ZipEncoder().encodeBytes(archive);
}
