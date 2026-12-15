import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plan_blind_box/mod_platform/mod_platform_services.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_directory_loader.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_installer.dart';
import 'package:plan_blind_box/mod_platform/package/reward_rules_package_payload.dart';

void main() {
  group('RewardRulesPackageHandler production profile', () {
    test('registers the handler without prematurely registering a consumer', () {
      final services = ModPlatformServices.standard();

      expect(
        services.handlerRegistry.registeredKeys,
        contains('content:reward_rules'),
      );
      expect(
        services.consumerRegistry.registeredKeys,
        isNot(contains('content:reward_rules')),
      );
    });

    test('accepts the V1 profile and returns an immutable typed payload', () {
      final package = ModPlatformServices.standard().validator.validate(
        _rewardRulesFiles(),
      );

      expect(package.handlerKey, 'content:reward_rules');
      expect(package.payload, isA<RewardRulesPackagePayload>());
      final payload = package.payload as RewardRulesPackagePayload;
      expect(payload.taskCompletionCoinByLevel, [0, 1, 2, 4, 8, 16]);
      expect(payload.taskCompletionExpByLevel, [0, 10, 20, 40, 80, 160]);
      expect(payload.habitCheckInCoin, 2);
      expect(payload.habitCheckInExp, 5);
      expect(payload.requiredCapabilitiesToEnable, isEmpty);
      expect(
        () => payload.taskCompletionCoinByLevel[1] = 99,
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('supports bounded custom values and serializes losslessly', () {
      final document = _validDocument();
      final task = document['taskCompletion'] as Map<String, dynamic>;
      task['coinByLevel'] = [0, 3, 6, 9, 12, 15];
      task['expByLevel'] = [0, 15, 30, 45, 60, 75];
      final habit = document['habitCheckIn'] as Map<String, dynamic>;
      habit['coin'] = 7;
      habit['exp'] = 13;

      final payload = RewardRulesPackagePayload.fromJson(document);
      final restored = RewardRulesPackagePayload.fromJson(
        jsonDecode(jsonEncode(payload.toJson())),
      );

      expect(restored.toJson(), payload.toJson());
    });

    test('rejects unsupported schema versions and unknown top-level fields', () {
      for (final version in <Object>[0, 2, 1.0, '1']) {
        final document = _validDocument()..['schemaVersion'] = version;
        expect(
          () => _validate(document: document),
          throwsA(isA<FormatException>()),
          reason: 'schemaVersion=$version must be rejected',
        );
      }

      final extra = _validDocument()..['script'] = 'return 999999';
      expect(
        () => _validate(document: extra),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects missing or unknown nested rule fields', () {
      final missing = _validDocument();
      (missing['taskCompletion'] as Map<String, dynamic>).remove('expByLevel');
      expect(
        () => _validate(document: missing),
        throwsA(isA<FormatException>()),
      );

      final extra = _validDocument();
      (extra['habitCheckIn'] as Map<String, dynamic>)['multiplier'] = 2;
      expect(
        () => _validate(document: extra),
        throwsA(isA<FormatException>()),
      );
    });

    test('requires exactly six integer levels with reserved level zero', () {
      final invalidTables = <List<Object>>[
        [0, 1, 2, 3, 4],
        [0, 1, 2, 3, 4, 5, 6],
        [1, 1, 2, 3, 4, 5],
        [0, -1, 2, 3, 4, 5],
        [0, 1, 2, 3, 4, 251],
        [0, 1, 2, 3, 4, 1.0],
        [0, 1, 2, 3, 4, true],
      ];

      for (final table in invalidTables) {
        final document = _validDocument();
        (document['taskCompletion'] as Map<String, dynamic>)['coinByLevel'] =
            table;
        expect(
          () => _validate(document: document),
          throwsA(isA<FormatException>()),
          reason: 'Invalid coin table must be rejected: $table',
        );
      }
    });

    test('rejects out-of-range EXP and habit reward values', () {
      final invalidExp = _validDocument();
      (invalidExp['taskCompletion'] as Map<String, dynamic>)['expByLevel'] = [
        0,
        10,
        20,
        30,
        40,
        2501,
      ];
      expect(
        () => _validate(document: invalidExp),
        throwsA(isA<FormatException>()),
      );

      for (final invalidValue in <Object>[-1, 501, 1.5, true, '5']) {
        final document = _validDocument();
        (document['habitCheckIn'] as Map<String, dynamic>)['coin'] =
            invalidValue;
        expect(
          () => _validate(document: document),
          throwsA(isA<FormatException>()),
          reason: 'Invalid habit coin must be rejected: $invalidValue',
        );
      }

      final invalidHabitExp = _validDocument();
      (invalidHabitExp['habitCheckIn'] as Map<String, dynamic>)['exp'] = 5001;
      expect(
        () => _validate(document: invalidHabitExp),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects any requested host permission', () {
      final files = _rewardRulesFiles(
        permissions: [
          {
            'capability': 'host.tasks.create',
            'required': false,
            'reason': 'Reward rules are data-only and need no host API.',
          },
        ],
      );
      expect(
        () => ModPlatformServices.standard().validator.validate(files),
        throwsA(isA<FormatException>()),
      );
    });

    test('requires the exact runtime API version and entrypoint', () {
      for (final files in [
        _rewardRulesFiles(runtimeApiVersion: '2'),
        _rewardRulesFiles(entrypoint: 'content/other.json'),
      ]) {
        expect(
          () => ModPlatformServices.standard().validator.validate(files),
          throwsA(isA<FormatException>()),
        );
      }
    });

    test('rejects Reward Rules documents larger than 16 KiB', () {
      final oversized = List<String>.filled(16 * 1024 + 1, ' ').join();
      expect(
        () => ModPlatformServices.standard().validator.validate(
          _rewardRulesFiles(rawContent: oversized),
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects extra files and duplicate JSON keys', () {
      expect(
        () => ModPlatformServices.standard().validator.validate(
          _rewardRulesFiles(
            extraFiles: {'content/extra.json': utf8.encode('{}')},
          ),
        ),
        throwsA(isA<FormatException>()),
      );

      const duplicate =
          '{"schemaVersion":1,"schemaVersion":1,"taskCompletion":'
          '{"coinByLevel":[0,1,2,4,8,16],"expByLevel":[0,10,20,40,80,160]},'
          '"habitCheckIn":{"coin":2,"exp":5}}';
      expect(
        () => ModPlatformServices.standard().validator.validate(
          _rewardRulesFiles(rawContent: duplicate),
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('installs a real ZIP and reloads it through the production registry',
        () async {
      final temp = await Directory.systemTemp.createTemp('pb-reward-rules-');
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
      final installed = await installer.installBytes(
        _zip(_rewardRulesFiles()),
      );

      expect(installed.package.handlerKey, 'content:reward_rules');
      expect(installed.package.payload, isA<RewardRulesPackagePayload>());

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

      expect(reloaded.handlerKey, 'content:reward_rules');
      expect(reloaded.payload, isA<RewardRulesPackagePayload>());
      expect(
        (reloaded.payload as RewardRulesPackagePayload).toJson(),
        (installed.package.payload as RewardRulesPackagePayload).toJson(),
      );
    });
  });
}

void _validate({Map<String, dynamic>? document}) {
  ModPlatformServices.standard().validator.validate(
    _rewardRulesFiles(document: document),
  );
}

Map<String, dynamic> _validDocument() => <String, dynamic>{
  'schemaVersion': 1,
  'taskCompletion': <String, dynamic>{
    'coinByLevel': [0, 1, 2, 4, 8, 16],
    'expByLevel': [0, 10, 20, 40, 80, 160],
  },
  'habitCheckIn': <String, dynamic>{'coin': 2, 'exp': 5},
};

Map<String, List<int>> _rewardRulesFiles({
  Map<String, dynamic>? document,
  String? rawContent,
  String runtimeApiVersion = '1',
  String entrypoint = 'content/reward-rules.json',
  List<Map<String, dynamic>> permissions = const <Map<String, dynamic>>[],
  Map<String, List<int>> extraFiles = const <String, List<int>>{},
}) {
  final manifest = <String, dynamic>{
    'manifestVersion': 1,
    'id': 'com.example.reward-rules',
    'version': '1.0.0',
    'name': {'en': 'Example Reward Rules'},
    'description': 'A bounded, data-only Reward Rules Profile V1 package.',
    'publisher': {'id': 'com.example.publisher'},
    'type': 'content',
    'contentKind': 'reward_rules',
    'runtime': {
      'type': 'declarative',
      'apiVersion': runtimeApiVersion,
      'entrypoint': entrypoint,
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

  final files = <String, List<int>>{
    'manifest.json': utf8.encode(jsonEncode(manifest)),
    entrypoint: utf8.encode(rawContent ?? jsonEncode(document ?? _validDocument())),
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

List<int> _zip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return ZipEncoder().encodeBytes(archive);
}
