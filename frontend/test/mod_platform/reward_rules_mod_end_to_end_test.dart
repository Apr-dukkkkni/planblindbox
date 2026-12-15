import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:plan_blind_box/data/local/local_database.dart';
import 'package:plan_blind_box/data/local/local_plan_repository.dart';
import 'package:plan_blind_box/data/today_api.dart';
import 'package:plan_blind_box/mod_platform/mod_platform_services.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_runtime_manager.dart';
import 'package:plan_blind_box/rewards/reward_rules_controller.dart';
import 'package:plan_blind_box/services/mod_registry.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _rewardRulesModId = 'com.example.p04brewardrules';
const _publisherId = 'com.example.p04brewardpublisher';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test(
    'real Reward Rules ZIP completes install, enable, disable and uninstall lifecycle',
    () async {
      final harness = await _RewardRulesHarness.create();
      addTearDown(harness.dispose);

      final installed = await _installRewardRulesZip(
        registry: harness.registry,
        modId: _rewardRulesModId,
        coinByLevel: const [0, 7, 14, 21, 28, 35],
        expByLevel: const [0, 70, 140, 210, 280, 350],
        habitCoin: 6,
        habitExp: 13,
      );

      expect(installed['enabled'], isFalse);
      expect(installed['packageHandlerKey'], 'content:reward_rules');
      expect(installed['grantedPermissions'], isEmpty);
      expect(
        harness.controller.rulesForOwner(harness.repository.modOwnerId),
        isNull,
      );

      final api = harness.createApi(harness.repository);
      final defaultTask = await _completeTask(api, 'default-before-enable');
      expect(defaultTask.coin, 10);
      expect(defaultTask.exp, 100);
      final defaultHabit = await _checkInHabit(api, 'default-before-enable');
      expect(defaultHabit.coin, 2);
      expect(defaultHabit.exp, 5);

      await harness.registry.setEnabled(_rewardRulesModId, true);
      final activeRules = harness.controller.rulesForOwner(
        harness.repository.modOwnerId,
      );
      expect(activeRules, isNotNull);
      expect(activeRules!.taskCompletionCoinByLevel[2], 14);
      expect(activeRules.habitCheckInCoin, 6);

      final modTask = await _completeTask(api, 'reward-mod-enabled');
      expect(modTask.coin, 42);
      expect(modTask.exp, 420);
      final modHabit = await _checkInHabit(api, 'reward-mod-enabled');
      expect(modHabit.coin, 6);
      expect(modHabit.exp, 13);

      await harness.registry.setEnabled(_rewardRulesModId, false);
      expect(
        harness.controller.rulesForOwner(harness.repository.modOwnerId),
        isNull,
      );
      final taskAfterDisable = await _completeTask(api, 'reward-mod-disabled');
      expect(taskAfterDisable.coin, 10);
      expect(taskAfterDisable.exp, 100);
      final habitAfterDisable = await _checkInHabit(api, 'reward-mod-disabled');
      expect(habitAfterDisable.coin, 2);
      expect(habitAfterDisable.exp, 5);

      await harness.registry.setEnabled(_rewardRulesModId, true);
      await harness.registry.uninstall(_rewardRulesModId);
      expect(
        harness.controller.rulesForOwner(harness.repository.modOwnerId),
        isNull,
      );
      expect(await harness.registry.list(), isEmpty);
      expect(
        await Directory(installed['packageDirectory'] as String).exists(),
        isFalse,
      );
      final taskAfterUninstall = await _completeTask(
        api,
        'reward-mod-uninstalled',
      );
      expect(taskAfterUninstall.coin, 10);
      expect(taskAfterUninstall.exp, 100);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  test(
    'enabled Reward Rules are restored from installed ZIP after restart',
    () async {
      final harness = await _RewardRulesHarness.create();
      addTearDown(harness.dispose);

      await _installRewardRulesZip(
        registry: harness.registry,
        modId: _rewardRulesModId,
        coinByLevel: const [0, 7, 14, 21, 28, 35],
        expByLevel: const [0, 70, 140, 210, 280, 350],
        habitCoin: 6,
        habitExp: 13,
      );
      await harness.registry.setEnabled(_rewardRulesModId, true);
      expect(
        harness.controller.rulesForOwner(harness.repository.modOwnerId),
        isNotNull,
      );

      final restartedController = RewardRulesController()
        ..setActiveOwner(harness.repository.modOwnerId);
      addTearDown(restartedController.dispose);
      final restartedRepository = LocalPlanRepository(
        userId: harness.repository.userId,
        localDatabase: harness.database,
        rewardPolicyProvider: restartedController,
      );
      await restartedRepository.ensureReady();
      final restartedServices = ModPlatformServices.standard(
        rewardRulesController: restartedController,
      );
      final restartedRegistry = ModRegistry(
        restartedRepository,
        packageServices: restartedServices,
      );

      final report = await restartedRegistry.restoreEnabledContents();
      expect(report.activatedModIds, contains(_rewardRulesModId));
      expect(report.failures, isEmpty);
      expect(
        restartedController.rulesForOwner(restartedRepository.modOwnerId),
        isNotNull,
      );
      expect(
        restartedController
            .rulesForOwner(restartedRepository.modOwnerId)!
            .taskCompletionCoinByLevel[2],
        14,
      );

      final restartedApi = harness.createApi(restartedRepository);
      final task = await _completeTask(restartedApi, 'reward-after-restart');
      expect(task.coin, 42);
      expect(task.exp, 420);
      final habit = await _checkInHabit(restartedApi, 'habit-after-restart');
      expect(habit.coin, 6);
      expect(habit.exp, 13);
    },
  );

  test(
    'Reward Rules packages and actual rewards remain isolated by owner',
    () async {
      final harness = await _RewardRulesHarness.create();
      addTearDown(harness.dispose);

      final secondUserId = _newIsolatedPackageTestUserId();
      final secondRepository = LocalPlanRepository(
        userId: secondUserId,
        localDatabase: harness.database,
        rewardPolicyProvider: harness.controller,
      );
      final databasePath = await getDatabasesPath();
      final secondPackageRoot = Directory(
        p.join(
          databasePath,
          'mod_packages',
          'owner_${secondRepository.modOwnerId}',
        ),
      );
      await _deleteDirectoryIfPresent(secondPackageRoot);
      harness.packageRoots.add(secondPackageRoot);
      await secondRepository.ensureReady();
      final secondRegistry = ModRegistry(
        secondRepository,
        packageServices: harness.services,
      );

      await _installRewardRulesZip(
        registry: harness.registry,
        modId: _rewardRulesModId,
        coinByLevel: const [0, 7, 14, 21, 28, 35],
        expByLevel: const [0, 70, 140, 210, 280, 350],
        habitCoin: 6,
        habitExp: 13,
      );
      await harness.registry.setEnabled(_rewardRulesModId, true);

      await _installRewardRulesZip(
        registry: secondRegistry,
        modId: _rewardRulesModId,
        coinByLevel: const [0, 20, 40, 60, 80, 100],
        expByLevel: const [0, 200, 400, 600, 800, 1000],
        habitCoin: 9,
        habitExp: 17,
      );
      await secondRegistry.setEnabled(_rewardRulesModId, true);

      final firstOwner = harness.repository.modOwnerId;
      final secondOwner = secondRepository.modOwnerId;
      expect(firstOwner, isNot(secondOwner));
      expect(harness.controller.rulesForOwner(firstOwner)!.habitCheckInCoin, 6);
      expect(
        harness.controller.rulesForOwner(secondOwner)!.habitCheckInCoin,
        9,
      );

      // The selected UI owner must not affect repository policy resolution.
      harness.controller.setActiveOwner(secondOwner);
      final firstApi = harness.createApi(harness.repository);
      final secondApi = harness.createApi(secondRepository);
      final firstTask = await _completeTask(firstApi, 'first-owner-task');
      final secondTask = await _completeTask(secondApi, 'second-owner-task');
      expect(firstTask.coin, 42);
      expect(firstTask.exp, 420);
      expect(secondTask.coin, 120);
      expect(secondTask.exp, 1200);

      final firstHabit = await _checkInHabit(firstApi, 'first-owner-habit');
      final secondHabit = await _checkInHabit(secondApi, 'second-owner-habit');
      expect(firstHabit.coin, 6);
      expect(firstHabit.exp, 13);
      expect(secondHabit.coin, 9);
      expect(secondHabit.exp, 17);

      await secondRegistry.uninstall(_rewardRulesModId);
      expect(harness.controller.rulesForOwner(secondOwner), isNull);
      expect(harness.controller.rulesForOwner(firstOwner)!.habitCheckInCoin, 6);
      final firstTaskAfterOtherOwnerUninstall = await _completeTask(
        firstApi,
        'first-owner-after-other-uninstall',
      );
      expect(firstTaskAfterOtherOwnerUninstall.coin, 42);
      expect(firstTaskAfterOtherOwnerUninstall.exp, 420);
    },
  );

  test(
    'tampered installed Reward Rules ZIP fails closed before activation',
    () async {
      final harness = await _RewardRulesHarness.create();
      addTearDown(harness.dispose);

      final installed = await _installRewardRulesZip(
        registry: harness.registry,
        modId: _rewardRulesModId,
        coinByLevel: const [0, 7, 14, 21, 28, 35],
        expByLevel: const [0, 70, 140, 210, 280, 350],
        habitCoin: 6,
        habitExp: 13,
      );
      final contentPath = p.join(
        installed['packageDirectory'] as String,
        'content',
        'reward-rules.json',
      );
      await File(contentPath).writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'taskCompletion': {
            'coinByLevel': [0, 1, 1, 1, 1, 1],
            'expByLevel': [0, 1, 1, 1, 1, 1],
          },
          'habitCheckIn': {'coin': 1, 'exp': 1},
        }),
      );

      await expectLater(
        harness.registry.setEnabled(_rewardRulesModId, true),
        throwsA(anything),
      );
      final current = (await harness.registry.list()).single;
      expect(current['enabled'], isFalse);
      expect(
        harness.controller.rulesForOwner(harness.repository.modOwnerId),
        isNull,
      );
    },
  );

  test(
    'global MOD shutdown clears Reward Rules without uninstalling it',
    () async {
      final harness = await _RewardRulesHarness.create();
      addTearDown(harness.dispose);

      await _installRewardRulesZip(
        registry: harness.registry,
        modId: _rewardRulesModId,
        coinByLevel: const [0, 7, 14, 21, 28, 35],
        expByLevel: const [0, 70, 140, 210, 280, 350],
        habitCoin: 6,
        habitExp: 13,
      );
      await harness.registry.setEnabled(_rewardRulesModId, true);
      expect(
        harness.controller.rulesForOwner(harness.repository.modOwnerId),
        isNotNull,
      );

      final disabledRuntime = ModRuntimeManager.forRepository(
        harness.repository,
        packageServices: harness.services,
        globalModsEnabled: () async => false,
      );
      await disabledRuntime.restoreEnabledContents();
      expect(
        harness.controller.rulesForOwner(harness.repository.modOwnerId),
        isNull,
      );
      expect((await harness.registry.list()).single['enabled'], isTrue);
      disabledRuntime.shutdown();

      final enabledRuntime = ModRuntimeManager.forRepository(
        harness.repository,
        packageServices: harness.services,
        globalModsEnabled: () async => true,
      );
      final report = await enabledRuntime.restoreEnabledContents();
      expect(report.activatedModIds, contains(_rewardRulesModId));
      expect(report.failures, isEmpty);
      expect(
        harness.controller
            .rulesForOwner(harness.repository.modOwnerId)!
            .taskCompletionCoinByLevel[2],
        14,
      );
      enabledRuntime.shutdown();
    },
  );
}

class _RewardRulesHarness {
  _RewardRulesHarness({
    required this.database,
    required this.repository,
    required this.controller,
    required this.services,
    required this.registry,
    required this.packageRoots,
  });

  final LocalDatabase database;
  final LocalPlanRepository repository;
  final RewardRulesController controller;
  final ModPlatformServices services;
  final ModRegistry registry;
  final List<Directory> packageRoots;

  static Future<_RewardRulesHarness> create({int? userId}) async {
    // Avoid sharing owner_41 package files with other test files running in
    // parallel. Every harness receives an isolated owner namespace.
    final effectiveUserId = userId ?? _newIsolatedPackageTestUserId();
    final database = LocalDatabase.forTesting(factory: databaseFactoryFfi);
    await database.initialize();
    final controller = RewardRulesController();
    final repository = LocalPlanRepository(
      userId: effectiveUserId,
      localDatabase: database,
      rewardPolicyProvider: controller,
    );
    await repository.ensureReady();
    controller.setActiveOwner(repository.modOwnerId);

    final services = ModPlatformServices.standard(
      rewardRulesController: controller,
    );
    final registry = ModRegistry(repository, packageServices: services);

    final databasePath = await getDatabasesPath();
    final packageRoots = <Directory>[
      Directory(
        p.join(databasePath, 'mod_packages', 'owner_${repository.modOwnerId}'),
      ),
    ];
    for (final root in packageRoots) {
      await _deleteDirectoryIfPresent(root);
    }

    return _RewardRulesHarness(
      database: database,
      repository: repository,
      controller: controller,
      services: services,
      registry: registry,
      packageRoots: packageRoots,
    );
  }

  TodayApi createApi(LocalPlanRepository targetRepository) => TodayApi(
    baseUrl: 'local://sqlite',
    userId: targetRepository.userId,
    repository: targetRepository,
  );

  Future<void> dispose() async {
    controller.dispose();
    await database.close();
    for (final root in packageRoots) {
      await _deleteDirectoryIfPresent(root);
    }
  }
}

Future<Map<String, dynamic>> _installRewardRulesZip({
  required ModRegistry registry,
  required String modId,
  required List<int> coinByLevel,
  required List<int> expByLevel,
  required int habitCoin,
  required int habitExp,
  String version = '1.0.0',
}) async {
  final bytes = _zip(
    _rewardRulesFiles(
      modId: modId,
      version: version,
      coinByLevel: coinByLevel,
      expByLevel: expByLevel,
      habitCoin: habitCoin,
      habitExp: habitExp,
    ),
  );
  final session = await registry.prepareV1PackageImport(bytes: bytes);
  expect(session.preview.handlerKey, 'content:reward_rules');
  expect(session.preview.payload.requiredCapabilitiesToEnable, isEmpty);
  await registry.validateV1PackageInstall(session.preview);

  final result = await session.install();
  await registry.installV1Package(
    package: result.package,
    modId: result.modId,
    version: result.version,
    packageDirectory: result.installDirectoryPath,
    archiveSha256: result.archiveSha256,
  );
  return (await registry.list()).singleWhere((item) => item['id'] == modId);
}

Map<String, List<int>> _rewardRulesFiles({
  required String modId,
  required String version,
  required List<int> coinByLevel,
  required List<int> expByLevel,
  required int habitCoin,
  required int habitExp,
}) {
  final manifest = <String, dynamic>{
    'manifestVersion': 1,
    'id': modId,
    'version': version,
    'name': {'en': 'Reward Rules End-to-End'},
    'description': 'End-to-end Reward Rules profile package.',
    'publisher': {'id': _publisherId},
    'type': 'content',
    'contentKind': 'reward_rules',
    'runtime': {
      'type': 'declarative',
      'apiVersion': '1',
      'entrypoint': 'content/reward-rules.json',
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
    'content/reward-rules.json': utf8.encode(
      jsonEncode({
        'schemaVersion': 1,
        'taskCompletion': {
          'coinByLevel': coinByLevel,
          'expByLevel': expByLevel,
        },
        'habitCheckIn': {'coin': habitCoin, 'exp': habitExp},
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

List<int> _zip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return ZipEncoder().encodeBytes(archive);
}

Future<({int coin, int exp})> _completeTask(TodayApi api, String title) async {
  await api.createTask(
    title: title,
    note: '',
    targetCount: 1,
    importance: 2,
    difficulty: 4,
    categoryId: 0,
    recordRule: const {'mode': 'DEFAULT'},
  );
  final task = (await api.getAllTasks()).firstWhere(
    (item) => item['title'] == title,
  );
  final taskId = (task['taskId'] as num).toInt();
  final reward = await api.completeTask(taskId: taskId, actualCount: 1);
  return (coin: reward.coin, exp: reward.exp);
}

Future<({int coin, int exp})> _checkInHabit(TodayApi api, String name) async {
  final habit = await api.repository.createHabit(
    name: name,
    note: '',
    startDate: (await api.getToday()).date,
    repeatRule: const {'type': 'DAILY'},
    importance: 3,
    difficulty: 3,
  );
  final habitId = (habit['habitId'] as num).toInt();
  final reward = await api.checkInHabit(habitId);
  return (coin: reward.coin, exp: reward.exp);
}

int _lastGeneratedIsolatedTestUserId = 0;

int _newIsolatedPackageTestUserId() {
  final now = DateTime.now().microsecondsSinceEpoch;
  if (now > _lastGeneratedIsolatedTestUserId) {
    _lastGeneratedIsolatedTestUserId = now;
  } else {
    _lastGeneratedIsolatedTestUserId++;
  }
  return _lastGeneratedIsolatedTestUserId;
}

Future<void> _deleteDirectoryIfPresent(Directory directory) async {
  try {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  } on FileSystemException {
    // Another cleanup may have removed the path after exists() returned.
    // Ignore only that race; preserve real permission or I/O failures.
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      rethrow;
    }
  }
}
