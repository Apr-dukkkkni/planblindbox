import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:plan_blind_box/data/local/local_database.dart';
import 'package:plan_blind_box/data/local/local_plan_repository.dart';
import 'package:plan_blind_box/mod_platform/mod_platform_services.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_consumer.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_manager.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_consumer_registry.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_runtime_manager.dart';
import 'package:plan_blind_box/mod_platform/runtime/task_template_contribution_store.dart';
import 'package:plan_blind_box/mod_platform/runtime/task_template_consumer.dart';
import 'package:plan_blind_box/mod_platform/runtime/theme_consumer.dart';
import 'package:plan_blind_box/theme/theme_controller.dart';
import 'package:plan_blind_box/services/mod_registry.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late LocalDatabase database;
  late LocalPlanRepository repository;
  late ModPlatformServices packageServices;
  late ModRegistry registry;
  late ModRuntimeManager runtime;
  late Directory packageDirectory;
  late Directory themePackageDirectory;
  late Directory alternateThemePackageDirectory;
  late ThemeController themeController;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    database = LocalDatabase.forTesting(factory: databaseFactoryFfi);
    await database.initialize();
    repository = LocalPlanRepository(userId: 41, localDatabase: database);
    await repository.ensureReady();
    themeController = ThemeController()..setActiveOwner(repository.modOwnerId);
    packageServices = ModPlatformServices.standard(
      additionalConsumers: [ThemeConsumer(themeController)],
    );
    packageDirectory = Directory(
      p.join(
        await getDatabasesPath(),
        'mod_packages',
        'owner_${repository.modOwnerId}',
        'com.example.consumer',
      ),
    );
    if (await packageDirectory.exists()) {
      await packageDirectory.delete(recursive: true);
    }
    themePackageDirectory = Directory(
      p.join(
        await getDatabasesPath(),
        'mod_packages',
        'owner_${repository.modOwnerId}',
        'com.example.theme',
      ),
    );
    if (await themePackageDirectory.exists()) {
      await themePackageDirectory.delete(recursive: true);
    }
    alternateThemePackageDirectory = Directory(
      p.join(
        await getDatabasesPath(),
        'mod_packages',
        'owner_${repository.modOwnerId}',
        'com.example.themealt',
      ),
    );
    if (await alternateThemePackageDirectory.exists()) {
      await alternateThemePackageDirectory.delete(recursive: true);
    }
    registry = ModRegistry(repository, packageServices: packageServices);
    runtime = ModRuntimeManager.forRepository(
      repository,
      packageServices: packageServices,
    );
  });

  tearDown(() async {
    runtime.shutdown();
    themeController.dispose();
    await database.close();
    if (await packageDirectory.exists()) {
      await packageDirectory.delete(recursive: true);
    }
    if (await themePackageDirectory.exists()) {
      await themePackageDirectory.delete(recursive: true);
    }
    if (await alternateThemePackageDirectory.exists()) {
      await alternateThemePackageDirectory.delete(recursive: true);
    }
  });

  Future<void> install({String version = '1.0.0'}) async {
    final files = _taskTemplateFiles(version: version);
    final package = packageServices.validator.validate(files);
    for (final entry in files.entries) {
      final output = File(
        p.joinAll([packageDirectory.path, ...entry.key.split('/')]),
      );
      await output.parent.create(recursive: true);
      await output.writeAsBytes(entry.value, flush: true);
    }
    await registry.installV1Package(
      package: package,
      modId: 'com.example.consumer',
      version: version,
      packageDirectory: packageDirectory.path,
      archiveSha256: sha256.convert(utf8.encode('archive:$version')).toString(),
    );
  }

  Future<void> installTheme({
    String modId = 'com.example.theme',
    String forest = '#25493E',
  }) async {
    final directory = modId == 'com.example.theme'
        ? themePackageDirectory
        : alternateThemePackageDirectory;
    final files = _themeFiles(modId: modId, forest: forest);
    final package = packageServices.validator.validate(files);
    for (final entry in files.entries) {
      final output = File(p.joinAll([directory.path, ...entry.key.split('/')]));
      await output.parent.create(recursive: true);
      await output.writeAsBytes(entry.value, flush: true);
    }
    await registry.installV1Package(
      package: package,
      modId: modId,
      version: '1.0.0',
      packageDirectory: directory.path,
      archiveSha256: sha256
          .convert(utf8.encode('theme-archive:$modId'))
          .toString(),
    );
  }

  test('ThemeConsumer activates, restores, disables and uninstalls a real V1 '
      'profile', () async {
    await installTheme();
    expect(themeController.activeTheme, isNull);
    final disabled = (await registry.list()).single;
    expect(disabled['enabled'], isFalse);

    await registry.setEnabled('com.example.theme', true);
    expect(themeController.activeTheme?.ownerId, repository.modOwnerId);
    expect(themeController.activeTheme?.modId, 'com.example.theme');
    expect(themeController.activeTheme?.tokens['forest'], '#25493E');

    final report = await registry.restoreEnabledContents();
    expect(report.activatedModIds, contains('com.example.theme'));
    expect(themeController.activeTheme?.tokens['forest'], '#25493E');

    await registry.setEnabled('com.example.theme', false);
    expect(themeController.activeTheme, isNull);

    await registry.uninstall('com.example.theme');
    expect(await themePackageDirectory.exists(), isFalse);
    expect(themeController.activeTheme, isNull);
  });

  test(
    'enabling a new theme disables the previous theme for the same owner',
    () async {
      await installTheme();
      await installTheme(modId: 'com.example.themealt', forest: '#123456');

      await registry.setEnabled('com.example.theme', true);
      expect(themeController.activeTheme?.modId, 'com.example.theme');

      await registry.setEnabled('com.example.themealt', true);
      final installations = await registry.list();
      final first = installations.firstWhere(
        (item) => item['id'] == 'com.example.theme',
      );
      final second = installations.firstWhere(
        (item) => item['id'] == 'com.example.themealt',
      );

      expect(first['enabled'], isFalse);
      expect(second['enabled'], isTrue);
      expect(themeController.activeTheme?.modId, 'com.example.themealt');
      expect(themeController.activeTheme?.tokens['forest'], '#123456');
    },
  );

  test('startup restore reconciles legacy duplicate enabled themes', () async {
    await installTheme();
    await installTheme(modId: 'com.example.themealt', forest: '#123456');

    final catalogOnlyServices = ModPlatformServices.standard(
      registerTaskTemplateConsumer: false,
    );
    final catalogOnlyRegistry = ModRegistry(
      repository,
      packageServices: catalogOnlyServices,
    );
    await catalogOnlyRegistry.setEnabled('com.example.theme', true);
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await catalogOnlyRegistry.setEnabled('com.example.themealt', true);

    final restoringServices = ModPlatformServices.standard(
      registerTaskTemplateConsumer: false,
      additionalConsumers: [ThemeConsumer(themeController)],
    );
    final restoringRegistry = ModRegistry(
      repository,
      packageServices: restoringServices,
    );
    final report = await restoringRegistry.restoreEnabledContents();

    final installations = await restoringRegistry.list();
    final first = installations.firstWhere(
      (item) => item['id'] == 'com.example.theme',
    );
    final second = installations.firstWhere(
      (item) => item['id'] == 'com.example.themealt',
    );
    expect(report.activatedModIds, contains('com.example.themealt'));
    expect(first['enabled'], isFalse);
    expect(second['enabled'], isTrue);
    expect(themeController.activeTheme?.modId, 'com.example.themealt');
  });

  test(
    'failed theme replacement restores the previous enabled theme',
    () async {
      await installTheme();
      await installTheme(modId: 'com.example.themealt', forest: '#123456');
      await registry.setEnabled('com.example.theme', true);

      await File(
        p.join(alternateThemePackageDirectory.path, 'content', 'theme.json'),
      ).writeAsString('{"schemaVersion":1,"tokens":{}}');

      await expectLater(
        registry.setEnabled('com.example.themealt', true),
        throwsA(isA<FormatException>()),
      );

      final installations = await registry.list();
      final first = installations.firstWhere(
        (item) => item['id'] == 'com.example.theme',
      );
      final second = installations.firstWhere(
        (item) => item['id'] == 'com.example.themealt',
      );
      expect(first['enabled'], isTrue);
      expect(second['enabled'], isFalse);
      expect(themeController.activeTheme?.modId, 'com.example.theme');
      expect(themeController.activeTheme?.tokens['forest'], '#25493E');
    },
  );

  test(
    'TaskTemplateConsumer publishes verified templates and deactivates idempotently',
    () async {
      await install();
      final installed = (await registry.list()).single;
      await registry.grantPermission(
        'com.example.consumer',
        'host.tasks.create',
      );

      final templates = packageServices.taskTemplateContributions.listForOwner(
        repository.modOwnerId,
      );
      expect(templates, hasLength(1));
      expect(templates.single['title'], '每周阅读');
      expect(templates.single['modId'], 'com.example.consumer');
      expect(templates.single['installationId'], installed['installationId']);

      final discoverable = await runtime.listAvailableTaskTemplates();
      expect(discoverable, hasLength(1));
      final instance = await runtime.start('com.example.consumer');
      expect(
        await runtime.taskPayload(instance, 0),
        containsPair('title', '每周阅读'),
      );
      runtime.stop(instance);

      await registry.setEnabled('com.example.consumer', false);
      expect(
        packageServices.taskTemplateContributions.listForOwner(
          repository.modOwnerId,
        ),
        isEmpty,
      );

      // A repeated deactivation is safe and does not recreate the contribution.
      await registry.setEnabled('com.example.consumer', false);
      expect(
        packageServices.taskTemplateContributions.listForOwner(
          repository.modOwnerId,
        ),
        isEmpty,
      );
    },
  );

  test('re-enable and startup restore are idempotent', () async {
    await install();
    await registry.grantPermission('com.example.consumer', 'host.tasks.create');

    await registry.setEnabled('com.example.consumer', false);
    await registry.setEnabled('com.example.consumer', true);
    final firstRestore = await registry.restoreEnabledContents();
    final secondRestore = await registry.restoreEnabledContents();

    expect(firstRestore.activatedModIds, ['com.example.consumer']);
    expect(secondRestore.activatedModIds, ['com.example.consumer']);
    expect(secondRestore.failures, isEmpty);
    expect(
      packageServices.taskTemplateContributions.listForOwner(
        repository.modOwnerId,
      ),
      hasLength(1),
    );
  });

  test(
    'global MOD shutdown deactivates contributions without uninstalling',
    () async {
      await install();
      await registry.grantPermission(
        'com.example.consumer',
        'host.tasks.create',
      );

      final globallyDisabledRuntime = ModRuntimeManager.forRepository(
        repository,
        packageServices: packageServices,
        globalModsEnabled: () async => false,
      );
      await globallyDisabledRuntime.restoreEnabledContents();

      expect(
        packageServices.taskTemplateContributions.listForOwner(
          repository.modOwnerId,
        ),
        isEmpty,
      );
      expect((await registry.list()).single['enabled'], isTrue);

      globallyDisabledRuntime.shutdown();
      await runtime.restoreEnabledContents();
      expect(
        packageServices.taskTemplateContributions.listForOwner(
          repository.modOwnerId,
        ),
        hasLength(1),
      );
    },
  );

  test(
    'Content Manager independently enforces Manifest and Payload grants',
    () async {
      final package = packageServices.validator.validate(_taskTemplateFiles());
      final manager = ModContentManager(
        ownerId: repository.modOwnerId,
        consumerRegistry: packageServices.consumerRegistry,
        loadPackage: (_) async => package,
      );
      final installation = <String, dynamic>{
        'isV1Package': true,
        'status': 'installed',
        'enabled': true,
        'packageHandlerKey': 'content:task_template',
        'installedModId': 'com.example.consumer',
        'installedVersion': '1.0.0',
        'publisherId': 'publisher.example',
        'installationId': 'consumer-test-installation',
        'name': '阅读贡献',
        'effectiveProfile': 'host_integrated_offline',
        'grantedPermissions': <String>[],
      };

      await expectLater(
        manager.activateInstallation(installation),
        throwsA(isA<StateError>()),
      );
      expect(
        packageServices.taskTemplateContributions.listForOwner(
          repository.modOwnerId,
        ),
        isEmpty,
      );
    },
  );

  test(
    'required capability is checked again before consumer activation',
    () async {
      await install();
      await expectLater(
        registry.setEnabled('com.example.consumer', true),
        throwsA(isA<StateError>()),
      );
      expect((await registry.list()).single['enabled'], isFalse);
      expect(
        packageServices.taskTemplateContributions.listForOwner(
          repository.modOwnerId,
        ),
        isEmpty,
      );
    },
  );

  test('revoking a required permission deactivates the contribution', () async {
    await install();
    await registry.grantPermission('com.example.consumer', 'host.tasks.create');
    expect(
      packageServices.taskTemplateContributions.listForOwner(
        repository.modOwnerId,
      ),
      hasLength(1),
    );

    await registry.revokePermission(
      'com.example.consumer',
      'host.tasks.create',
    );
    expect((await registry.list()).single['enabled'], isFalse);
    expect(
      packageServices.taskTemplateContributions.listForOwner(
        repository.modOwnerId,
      ),
      isEmpty,
    );
  });

  test(
    'consumer activation failure rolls the installation back to disabled',
    () async {
      await install();
      await registry.grantPermission(
        'com.example.consumer',
        'host.tasks.create',
      );
      await registry.setEnabled('com.example.consumer', false);

      // Tampering with the installed package must fail the disk digest check.
      await File(
        p.join(packageDirectory.path, 'content', 'task-templates.json'),
      ).writeAsString('{"schemaVersion":1,"templates":[]}');
      await expectLater(
        registry.setEnabled('com.example.consumer', true),
        throwsA(isA<FormatException>()),
      );

      final installation = (await registry.list()).single;
      expect(installation['enabled'], isFalse);
      expect(
        packageServices.taskTemplateContributions.listForOwner(
          repository.modOwnerId,
        ),
        isEmpty,
      );
    },
  );

  test(
    'uninstall removes the active host contribution before deleting the record',
    () async {
      await install();
      await registry.grantPermission(
        'com.example.consumer',
        'host.tasks.create',
      );
      expect(
        packageServices.taskTemplateContributions.listForOwner(
          repository.modOwnerId,
        ),
        hasLength(1),
      );

      await registry.uninstall('com.example.consumer');
      expect(await registry.list(), isEmpty);
      expect(await packageDirectory.exists(), isFalse);
      expect(
        packageServices.taskTemplateContributions.listForOwner(
          repository.modOwnerId,
        ),
        isEmpty,
      );
    },
  );

  test('owner cleanup clears orphan contributions but preserves other owners',
      () async {
    final owner = repository.modOwnerId;
    final otherOwner = owner + 1;
    final contributions = packageServices.taskTemplateContributions;
    for (final id in [owner, otherOwner]) {
      contributions.activate(
        ownerId: id,
        installationId: 'orphan-template',
        modId: 'com.example.orphan',
        modName: 'Orphan template',
        publisherId: 'publisher.example',
        version: '1.0.0',
        effectiveProfile: 'host_integrated_offline',
        templates: [<String, dynamic>{'title': 'Orphan'}],
      );
      themeController.activate(
        ownerId: id,
        installationId: 'orphan-theme',
        modId: 'com.example.orphantheme',
        version: '1.0.0',
        tokens: {'forest': '#25493E'},
      );
    }
    expect(await registry.list(), isEmpty);
    expect(contributions.listForOwner(owner), hasLength(1));
    expect(themeController.activeTheme, isNotNull);

    await registry.deactivateAllContents();
    await registry.deactivateAllContents();

    expect(contributions.listForOwner(owner), isEmpty);
    expect(themeController.themeForOwner(owner), isNull);
    expect(contributions.listForOwner(otherOwner), hasLength(1));
    expect(themeController.themeForOwner(otherOwner), isNotNull);
    expect(await registry.list(), isEmpty);
  });

  test('owner cleanup preserves installed settings and permits restore',
      () async {
    await install();
    await installTheme();
    await registry.grantPermission('com.example.consumer', 'host.tasks.create');
    await registry.setEnabled('com.example.theme', true);
    final before = await registry.list();
    final owner = repository.modOwnerId;
    expect(packageServices.taskTemplateContributions.listForOwner(owner),
        hasLength(1));
    expect(themeController.activeTheme, isNotNull);

    await registry.deactivateAllContents();
    expect(packageServices.taskTemplateContributions.listForOwner(owner),
        isEmpty);
    expect(themeController.activeTheme, isNull);
    expect(await registry.list(), equals(before));
    expect(await packageDirectory.exists(), isTrue);
    expect(await themePackageDirectory.exists(), isTrue);

    final report = await registry.restoreEnabledContents();
    expect(report.failures, isEmpty);
    expect(report.activatedModIds,
        unorderedEquals(['com.example.consumer', 'com.example.theme']));
    expect(packageServices.taskTemplateContributions.listForOwner(owner),
        hasLength(1));
    expect(themeController.activeTheme, isNotNull);
  });

  test('owner cleanup runs even when installation lookup fails', () async {
    final owner = repository.modOwnerId;
    themeController.activate(
      ownerId: owner,
      installationId: 'orphan-theme',
      modId: 'com.example.orphantheme',
      version: '1.0.0',
      tokens: {'forest': '#25493E'},
    );
    final failingRegistry = _FailingListRegistry(
      repository,
      packageServices: packageServices,
    );
    await expectLater(
      failingRegistry.deactivateAllContents(),
      throwsA(isA<StateError>()),
    );
    expect(themeController.themeForOwner(owner), isNull);
  });

  test('consumer registry rejects duplicate handler keys', () {
    final contributions = TaskTemplateContributionStore();
    expect(
      () => ModContentConsumerRegistry(
        consumers: [
          TaskTemplateConsumer(contributions),
          _DuplicateTaskTemplateConsumer(),
        ],
      ),
      throwsArgumentError,
    );
  });
}

Map<String, List<int>> _themeFiles({
  required String modId,
  required String forest,
}) {
  final manifest = <String, dynamic>{
    'manifestVersion': 1,
    'id': modId,
    'version': '1.0.0',
    'name': {'zh-CN': '主题测试', 'en': 'Theme test'},
    'description': 'Theme Consumer lifecycle test',
    'publisher': {'id': 'publisher.example'},
    'type': 'content',
    'contentKind': 'theme',
    'runtime': {
      'type': 'declarative',
      'apiVersion': '1',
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
    'permissions': <Map<String, dynamic>>[],
    'dependencies': <String>[],
  };
  final files = <String, List<int>>{
    'manifest.json': utf8.encode(jsonEncode(manifest)),
    'content/theme.json': utf8.encode(
      jsonEncode({
        'schemaVersion': 1,
        'tokens': <String, String>{
          'canvas': '#F7F8F3',
          'surface': '#FFFFFF',
          'inputSurface': '#F7F8F5',
          'forest': forest,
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
        },
      }),
    ),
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

Map<String, List<int>> _taskTemplateFiles({String version = '1.0.0'}) {
  final manifest = <String, dynamic>{
    'manifestVersion': 1,
    'id': 'com.example.consumer',
    'version': version,
    'name': {'zh-CN': '阅读贡献', 'en': 'Reading contribution'},
    'description': 'Consumer lifecycle test',
    'publisher': {'id': 'publisher.example'},
    'type': 'content',
    'contentKind': 'task_template',
    'runtime': {
      'type': 'declarative',
      'apiVersion': '1',
      'entrypoint': 'content/task-templates.json',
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
    'permissions': [
      {
        'capability': 'host.tasks.create',
        'required': true,
        'reason': 'Create tasks from selected templates',
      },
    ],
    'dependencies': <String>[],
  };
  final files = <String, List<int>>{
    'manifest.json': utf8.encode(jsonEncode(manifest)),
    'content/task-templates.json': utf8.encode(
      jsonEncode({
        'schemaVersion': 1,
        'templates': [
          {
            'title': '每周阅读',
            'note': '读完一本书',
            'targetCount': 7,
            'importance': 3,
            'difficulty': 2,
          },
        ],
      }),
    ),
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

class _DuplicateTaskTemplateConsumer implements ModContentConsumer {
  @override
  String get handlerKey => 'content:task_template';

  @override
  Future<void> activate(ModContentActivationContext context) async {}

  @override
  Future<void> deactivate(ModContentDeactivationContext context) async {}
}

class _FailingListRegistry extends ModRegistry {
  _FailingListRegistry(super.repository, {required super.packageServices});

  @override
  Future<List<Map<String, dynamic>>> list() async {
    throw StateError('installation lookup failed');
  }
}
