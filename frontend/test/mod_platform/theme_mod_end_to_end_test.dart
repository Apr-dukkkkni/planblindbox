import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:plan_blind_box/auth/auth_api.dart';
import 'package:plan_blind_box/auth/auth_session.dart';
import 'package:plan_blind_box/config/api_config.dart';
import 'package:plan_blind_box/config/local_account_identity.dart';
import 'package:plan_blind_box/data/local/local_database.dart';
import 'package:plan_blind_box/data/local/local_plan_repository.dart';
import 'package:plan_blind_box/data/today_api.dart';
import 'package:plan_blind_box/mod_platform/mod_platform_services.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_runtime_manager.dart';
import 'package:plan_blind_box/mod_platform/runtime/theme_consumer.dart';
import 'package:plan_blind_box/screens/mod_management_page.dart';
import 'package:plan_blind_box/services/mod_registry.dart';
import 'package:plan_blind_box/theme/app_theme.dart';
import 'package:plan_blind_box/theme/theme_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _themeModId = 'com.example.p03dtheme';
const _publisherId = 'com.example.p03dpublisher';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  testWidgets(
    'real Theme ZIP installs disabled, changes Material theme, disables and uninstalls',
    (tester) async {
      final harness = await _createWidgetHarness(tester);
      addTearDown(() => _disposeWidgetHarness(tester, harness));

      await tester.pumpWidget(
        _ThemeHarness(controller: harness.themeController),
      );
      expect(_visibleCanvas(tester), AppThemeColors.defaults.canvas);

      final installed = await _runWidgetIo(
        tester,
        () => _installThemeZip(
          registry: harness.registry,
          modId: _themeModId,
          forest: '#123456',
          canvas: '#101112',
        ),
      );
      expect(installed['enabled'], isFalse);
      expect(harness.themeController.activeTheme, isNull);
      expect(installed['packageHandlerKey'], 'content:theme');
      expect(installed['grantedPermissions'], isEmpty);

      await _runWidgetAction(
        tester,
        () => harness.registry.setEnabled(_themeModId, true),
      );
      await tester.pumpAndSettle();
      expect(harness.themeController.activeTheme?.modId, _themeModId);
      expect(_visibleCanvas(tester), const Color(0xFF101112));
      expect(_visiblePrimary(tester), const Color(0xFF123456));

      await _runWidgetAction(
        tester,
        () => harness.registry.setEnabled(_themeModId, false),
      );
      await tester.pumpAndSettle();
      expect(harness.themeController.activeTheme, isNull);
      expect(_visibleCanvas(tester), AppThemeColors.defaults.canvas);

      await _runWidgetAction(tester, () async {
        await harness.registry.setEnabled(_themeModId, true);
        await harness.registry.uninstall(_themeModId);
      });
      await tester.pumpAndSettle();
      expect(harness.themeController.activeTheme, isNull);
      final packageDirectory = Directory(
        installed['packageDirectory'] as String,
      );
      final packageExists = await _runWidgetIo(tester, packageDirectory.exists);
      final remaining = await _runWidgetIo(tester, harness.registry.list);
      expect(packageExists, isFalse);
      expect(remaining, isEmpty);
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  testWidgets(
    'guest local partition resolves to MOD owner -1 and applies its theme',
    (tester) async {
      final harness = await _createWidgetHarness(
        tester,
        userId: ApiConfig.userId,
      );
      addTearDown(() => _disposeWidgetHarness(tester, harness));

      expect(harness.repository.modOwnerId, -1);
      expect(LocalAccountIdentity.modOwnerIdForLocalUser(ApiConfig.userId), -1);
      expect(harness.themeController.activeOwnerId, -1);

      await tester.pumpWidget(
        _ThemeHarness(controller: harness.themeController),
      );
      expect(_visibleCanvas(tester), AppThemeColors.defaults.canvas);

      await _runWidgetIo(
        tester,
        () => _installThemeZip(
          registry: harness.registry,
          modId: _themeModId,
          forest: '#654321',
          canvas: '#121314',
        ),
      );
      await _runWidgetAction(
        tester,
        () => harness.registry.setEnabled(_themeModId, true),
      );
      await tester.pumpAndSettle();

      expect(harness.themeController.activeTheme?.ownerId, -1);
      expect(harness.themeController.activeTheme?.tokens['forest'], '#654321');
      expect(_visibleCanvas(tester), const Color(0xFF121314));
      expect(_visiblePrimary(tester), const Color(0xFF654321));
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );

  testWidgets('MOD management enables a theme without task-create approval', (
    tester,
  ) async {
    final harness = await _createWidgetHarness(tester);
    addTearDown(() => _disposeWidgetHarness(tester, harness));

    await _runWidgetIo(
      tester,
      () => _installThemeZip(
        registry: harness.registry,
        modId: _themeModId,
        forest: '#456789',
        canvas: '#303132',
      ),
    );

    final authApi = AuthApi(baseUrl: 'http://localhost');
    final auth = AuthSession(authApi);
    addTearDown(auth.dispose);
    addTearDown(authApi.dispose);
    final api = TodayApi(
      baseUrl: 'local://sqlite',
      userId: harness.repository.userId,
      repository: harness.repository,
    );
    addTearDown(api.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: ModManagementPage(
          api: api,
          auth: auth,
          packageServices: harness.packageServices,
        ),
      ),
    );
    await _pumpUntil(
      tester,
      () => find.byType(SwitchListTile).evaluate().isNotEmpty,
      description: 'MOD 管理列表加载完成',
    );

    expect(find.text('授权并启用任务创建'), findsNothing);
    expect(find.textContaining('V1 主题包'), findsOneWidget);
    final tile = tester.widget<SwitchListTile>(
      find.byType(SwitchListTile).first,
    );
    expect(tile.value, isFalse);
    expect(tile.onChanged, isNotNull);

    await tester.tap(find.byType(Switch).first);
    await _pumpUntil(
      tester,
      () =>
          (harness.themeController.activeTheme?.modId == _themeModId &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty) ||
          find.textContaining('操作失败').evaluate().isNotEmpty,
      description: '主题 Consumer 完成激活和管理列表刷新',
    );
    await tester.pumpAndSettle();
    expect(harness.themeController.activeTheme?.modId, _themeModId);
    expect(harness.themeController.activeTheme?.tokens['forest'], '#456789');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test(
    'enabled theme is restored from installed ZIP after controller recreation',
    () async {
      final harness = await _ThemeModHarness.create();
      addTearDown(harness.dispose);

      await _installThemeZip(
        registry: harness.registry,
        modId: _themeModId,
        forest: '#345678',
        canvas: '#202122',
      );
      await harness.registry.setEnabled(_themeModId, true);
      expect(harness.themeController.activeTheme?.tokens['forest'], '#345678');

      final restartedController = ThemeController()
        ..setActiveOwner(harness.repository.modOwnerId);
      addTearDown(restartedController.dispose);
      final restartedServices = ModPlatformServices.standard(
        additionalConsumers: [ThemeConsumer(restartedController)],
      );
      final restartedRegistry = ModRegistry(
        harness.repository,
        packageServices: restartedServices,
      );

      final report = await restartedRegistry.restoreEnabledContents();
      expect(report.activatedModIds, contains(_themeModId));
      expect(report.failures, isEmpty);
      expect(restartedController.activeTheme?.modId, _themeModId);
      expect(restartedController.activeTheme?.tokens['forest'], '#345678');
    },
  );

  test('theme packages remain isolated across local accounts', () async {
    final harness = await _ThemeModHarness.create();
    addTearDown(harness.dispose);

    await _installThemeZip(
      registry: harness.registry,
      modId: _themeModId,
      forest: '#123456',
      canvas: '#111111',
    );
    await harness.registry.setEnabled(_themeModId, true);
    expect(harness.themeController.activeTheme?.tokens['forest'], '#123456');

    final secondRepository = LocalPlanRepository(
      userId: harness.secondAccountUserId,
      localDatabase: harness.database,
    );
    await secondRepository.ensureReady();
    final secondRegistry = ModRegistry(
      secondRepository,
      packageServices: harness.packageServices,
    );
    await _installThemeZip(
      registry: secondRegistry,
      modId: _themeModId,
      forest: '#ABCDEF',
      canvas: '#222222',
    );
    await secondRegistry.setEnabled(_themeModId, true);

    harness.themeController.setActiveOwner(secondRepository.modOwnerId);
    expect(harness.themeController.activeTheme?.tokens['forest'], '#ABCDEF');
    harness.themeController.setActiveOwner(harness.repository.modOwnerId);
    expect(harness.themeController.activeTheme?.tokens['forest'], '#123456');

    await secondRegistry.uninstall(_themeModId);
    harness.themeController.setActiveOwner(secondRepository.modOwnerId);
    expect(harness.themeController.activeTheme, isNull);
    harness.themeController.setActiveOwner(harness.repository.modOwnerId);
    expect(harness.themeController.activeTheme?.tokens['forest'], '#123456');
  });

  test('tampered installed Theme ZIP fails closed before activation', () async {
    final harness = await _ThemeModHarness.create();
    addTearDown(harness.dispose);

    final installed = await _installThemeZip(
      registry: harness.registry,
      modId: _themeModId,
      forest: '#123456',
      canvas: '#101112',
    );
    final themeFile = File(
      p.join(installed['packageDirectory'] as String, 'content', 'theme.json'),
    );
    await themeFile.writeAsString(
      jsonEncode({
        'schemaVersion': 1,
        'tokens': _themeTokens(forest: '#FFFFFF'),
      }),
    );

    await expectLater(
      harness.registry.setEnabled(_themeModId, true),
      throwsA(anything),
    );
    final current = (await harness.registry.list()).single;
    expect(current['enabled'], isFalse);
    expect(harness.themeController.activeTheme, isNull);
  });

  test(
    'global MOD shutdown clears active theme without uninstalling it',
    () async {
      final harness = await _ThemeModHarness.create();
      addTearDown(harness.dispose);

      await _installThemeZip(
        registry: harness.registry,
        modId: _themeModId,
        forest: '#123456',
        canvas: '#101112',
      );
      await harness.registry.setEnabled(_themeModId, true);
      expect(harness.themeController.activeTheme, isNotNull);

      final disabledRuntime = ModRuntimeManager.forRepository(
        harness.repository,
        packageServices: harness.packageServices,
        globalModsEnabled: () async => false,
      );
      await disabledRuntime.restoreEnabledContents();
      expect(harness.themeController.activeTheme, isNull);
      expect((await harness.registry.list()).single['enabled'], isTrue);
      disabledRuntime.shutdown();

      final enabledRuntime = ModRuntimeManager.forRepository(
        harness.repository,
        packageServices: harness.packageServices,
        globalModsEnabled: () async => true,
      );
      final report = await enabledRuntime.restoreEnabledContents();
      expect(report.activatedModIds, contains(_themeModId));
      expect(harness.themeController.activeTheme?.modId, _themeModId);
      enabledRuntime.shutdown();
    },
  );
}

Future<_ThemeModHarness> _createWidgetHarness(
  WidgetTester tester, {
  int? userId,
}) async {
  final harness = await tester.runAsync(
    () => _ThemeModHarness.create(userId: userId),
  );
  if (harness == null) {
    throw StateError('Widget test 未能在真实异步区域初始化 MOD 测试环境');
  }
  return harness;
}

Future<void> _disposeWidgetHarness(
  WidgetTester tester,
  _ThemeModHarness harness,
) async {
  await tester.runAsync(harness.dispose);
}

Future<T> _runWidgetIo<T extends Object>(
  WidgetTester tester,
  Future<T> Function() action,
) async {
  final result = await tester.runAsync(action);
  if (result == null) {
    throw StateError('Widget test 的真实异步操作未返回结果');
  }
  return result;
}

Future<void> _runWidgetAction(
  WidgetTester tester,
  Future<void> Function() action,
) async {
  await tester.runAsync(action);
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String description,
  int maxFrames = 80,
  Duration frameStep = const Duration(milliseconds: 50),
}) async {
  for (var frame = 0; frame < maxFrames; frame++) {
    if (condition()) return;
    await tester.runAsync(() async {
      await Future<void>.delayed(frameStep);
    });
    await tester.pump();
  }
  fail('等待 $description 超时（${maxFrames * frameStep.inMilliseconds}ms）');
}

class _ThemeModHarness {
  _ThemeModHarness({
    required this.database,
    required this.repository,
    required this.packageServices,
    required this.registry,
    required this.themeController,
    required this.ownerOnePackageRoot,
    required this.ownerTwoPackageRoot,
    required this.secondAccountUserId,
  });

  final LocalDatabase database;
  final LocalPlanRepository repository;
  final ModPlatformServices packageServices;
  final ModRegistry registry;
  final ThemeController themeController;
  final Directory ownerOnePackageRoot;
  final Directory ownerTwoPackageRoot;
  final int secondAccountUserId;

  static Future<_ThemeModHarness> create({int? userId}) async {
    // Each harness gets a distinct package owner so parallel test files never
    // delete or overwrite one another's package directory. The explicit guest
    // test still passes ApiConfig.userId and therefore keeps MOD owner -1.
    final effectiveUserId = userId ?? _newIsolatedPackageTestUserId();
    final database = LocalDatabase.forTesting(factory: databaseFactoryFfi);
    await database.initialize();
    final repository = LocalPlanRepository(
      userId: effectiveUserId,
      localDatabase: database,
    );
    await repository.ensureReady();

    final themeController = ThemeController()
      ..setActiveOwner(repository.modOwnerId);
    final packageServices = ModPlatformServices.standard(
      additionalConsumers: [ThemeConsumer(themeController)],
    );
    final registry = ModRegistry(repository, packageServices: packageServices);

    final databasePath = await getDatabasesPath();
    // Use a unique second account ID so repeated/local parallel test runs
    // never contend for a stale owner_42 installation directory on Windows.
    var secondAccountUserId = _newIsolatedPackageTestUserId();
    if (secondAccountUserId == effectiveUserId) secondAccountUserId++;
    final ownerOnePackageRoot = Directory(
      p.join(databasePath, 'mod_packages', 'owner_${repository.modOwnerId}'),
    );
    final ownerTwoPackageRoot = Directory(
      p.join(databasePath, 'mod_packages', 'owner_$secondAccountUserId'),
    );
    for (final root in [ownerOnePackageRoot, ownerTwoPackageRoot]) {
      await _deleteDirectoryIfPresent(root);
    }

    return _ThemeModHarness(
      database: database,
      repository: repository,
      packageServices: packageServices,
      registry: registry,
      themeController: themeController,
      ownerOnePackageRoot: ownerOnePackageRoot,
      ownerTwoPackageRoot: ownerTwoPackageRoot,
      secondAccountUserId: secondAccountUserId,
    );
  }

  Future<void> dispose() async {
    themeController.dispose();
    await database.close();
    for (final root in [ownerOnePackageRoot, ownerTwoPackageRoot]) {
      await _deleteDirectoryIfPresent(root);
    }
  }
}

Future<Map<String, dynamic>> _installThemeZip({
  required ModRegistry registry,
  required String modId,
  required String forest,
  required String canvas,
}) async {
  final bytes = _zip(_themeFiles(modId: modId, forest: forest, canvas: canvas));
  final session = await registry.prepareV1PackageImport(bytes: bytes);
  expect(session.preview.handlerKey, 'content:theme');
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

Map<String, List<int>> _themeFiles({
  required String modId,
  required String forest,
  required String canvas,
}) {
  final manifest = <String, dynamic>{
    'manifestVersion': 1,
    'id': modId,
    'version': '1.0.0',
    'name': {'en': 'P0-3D Integration Theme'},
    'description': 'End-to-end test Theme Profile package.',
    'publisher': {'id': _publisherId},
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
        'tokens': _themeTokens(forest: forest, canvas: canvas),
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

Map<String, String> _themeTokens({
  String forest = '#25493E',
  String canvas = '#F7F8F3',
}) => <String, String>{
  'canvas': canvas,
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
};

List<int> _zip(Map<String, List<int>> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return ZipEncoder().encodeBytes(archive);
}

Color _visibleCanvas(WidgetTester tester) =>
    tester.widget<ColoredBox>(find.byKey(const ValueKey('theme-canvas'))).color;

Color _visiblePrimary(WidgetTester tester) => tester
    .widget<ColoredBox>(find.byKey(const ValueKey('theme-primary')))
    .color;

class _ThemeHarness extends StatelessWidget {
  const _ThemeHarness({required this.controller});

  final ThemeController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => MaterialApp(
      theme: buildTheme(themeTokens: controller.activeTheme?.tokens),
      home: Builder(
        builder: (context) => Scaffold(
          body: Column(
            children: [
              ColoredBox(
                key: const ValueKey('theme-canvas'),
                color: context.appThemeColors.canvas,
                child: const SizedBox(width: 20, height: 20),
              ),
              ColoredBox(
                key: const ValueKey('theme-primary'),
                color: context.appThemeColors.forest,
                child: const SizedBox(width: 20, height: 20),
              ),
            ],
          ),
        ),
      ),
    ),
  );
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
