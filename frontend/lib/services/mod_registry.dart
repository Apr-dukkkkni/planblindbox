import 'dart:convert';

import '../data/local/local_plan_repository.dart';
import '../mod_platform/storage/mod_platform_store.dart';
import '../mod_platform/runtime/mod_runtime_session.dart';
import '../mod_platform/runtime/mod_content_manager.dart';
import '../mod_platform/package/mod_package_models.dart';
import '../mod_platform/package/mod_package_importer_stub.dart'
    if (dart.library.io) '../mod_platform/package/mod_package_importer_io.dart'
    as package_importer;
import '../mod_platform/package/mod_package_services.dart';
import '../mod_platform/package/mod_package_handler_registry.dart';

/// Host-owned MOD registry backed by normalized, account-scoped tables.
/// Package data is revalidated before host consumers receive it; third-party
/// executable code is never loaded by this registry.
class ModRegistry {
  ModRegistry(
    LocalPlanRepository repository, {
    ModRuntimeSessionManager? sessionManager,
    required ModPackageServices packageServices,
  }) : _store = ModPlatformStore(
         database: repository.localDatabase,
         ownerId: repository.modOwnerId,
       ),
       _sessionManager = sessionManager ?? ModRuntimeSessionManager.instance,
       _packageServices = packageServices;

  final ModPlatformStore _store;
  final ModRuntimeSessionManager _sessionManager;
  final ModPackageServices _packageServices;
  late final ModContentManager _contentManager = ModContentManager(
    ownerId: ownerId,
    consumerRegistry: _packageServices.consumerRegistry,
    loadPackage: loadV1PackageContents,
  );
  // 必须与 frontend/pubspec.yaml 的主版本同步；当前应用版本 0.1.0+1。
  static const hostVersion = '0.1.0';
  static const allowedPermissions = {'tasks.create'};
  static const maxMods = 30;
  static const maxManifestBytes = 64 * 1024;

  Future<List<Map<String, dynamic>>> list() => _store.listInstallations();

  int get ownerId => _store.ownerId;

  Future<List<Map<String, dynamic>>> audit() => _store.auditEvents();

  /// Checks registry policy before the ZIP installer replaces an on-disk package.
  /// V1 packages are catalogued but remain disabled and receive no grants.
  Future<void> validateV1PackageInstall(ModValidatedPackage package) async {
    final manifest = package.manifest;
    if (manifest['manifestVersion'] != 1 ||
        package.handlerKey !=
            ModPackageHandlerRegistry.keyForManifest(manifest)) {
      throw const FormatException('V1 MOD 包类型与已验证的 Package Handler 不一致');
    }
    final id = manifest['id'] as String;
    final version = manifest['version'] as String;
    final publisherId =
        (manifest['publisher'] as Map<String, dynamic>)['id'] as String;
    final installed = await list();
    final current = installed.where((item) => item['id'] == id).toList();
    if (current.isEmpty && installed.length >= maxMods) {
      throw const FormatException('最多安装 30 个 Mod');
    }
    if (current.isNotEmpty && current.first['publisherId'] != publisherId) {
      throw const FormatException('Publisher ID 与当前安装不一致；请先卸载旧 MOD 再安装');
    }
    if (current.isNotEmpty &&
        _compareSemVer(version, current.first['version'] as String) <= 0) {
      throw const FormatException('升级版本必须高于当前已安装版本');
    }
  }

  /// Re-reads the installed V1 package from disk and verifies every file.
  /// Consumers receive fresh validated payloads, never cached DB content.
  Future<ModValidatedPackage> loadV1PackageContents(
    Map<String, dynamic> installation,
  ) async {
    if (installation['isV1Package'] != true) {
      throw const FormatException('指定安装记录不是 V1 MOD 包');
    }

    final package = await package_importer.loadV1PackageContents(
      ownerId: ownerId,
      installation: installation,
      validator: _packageServices.validator,
    );
    final expectedHandlerKey = ModPackageHandlerRegistry.keyForManifest(
      package.manifest,
    );
    final storedHandlerKey = installation['packageHandlerKey'];
    if (package.handlerKey != expectedHandlerKey ||
        (storedHandlerKey != null &&
            (storedHandlerKey is! String ||
                storedHandlerKey != package.handlerKey))) {
      throw const FormatException('磁盘 Package Handler 与宿主安装记录不匹配');
    }
    return package;
  }

  /// Prepares a V1 ZIP import using the application-wide package validator.
  Future<ModPackageImportSession> prepareV1PackageImport({
    required List<int> bytes,
  }) {
    return package_importer.prepareV1PackageImport(
      bytes: bytes,
      ownerId: ownerId,
      validator: _packageServices.validator,
    );
  }

  /// Whether the current platform supports V1 ZIP installation.
  bool get supportsV1ZipInstall => package_importer.supportsV1ZipInstall;

  Future<void> beginV1PackageFileTransaction(
    ModPackageFileTransaction transaction,
  ) {
    return _store.beginPackageFileTransaction(
      transactionId: transaction.transactionId,
      modId: transaction.modId,
      operation: transaction.operation,
      targetPath: transaction.targetPath,
      stagingPath: transaction.stagingPath,
      backupPath: transaction.backupPath,
      hadExistingTarget: transaction.hadExistingTarget,
    );
  }

  Future<void> markV1PackageFilesCommitted(String transactionId) =>
      _store.markPackageFilesCommitted(transactionId);

  Future<String?> v1PackageFileTransactionState(String transactionId) =>
      _store.packageFileTransactionState(transactionId);

  Future<void> completeV1PackageFileTransaction(String transactionId) =>
      _store.completePackageFileTransaction(transactionId);

  /// Reconciles interrupted filesystem operations for this account before any
  /// enabled package is restored or a new V1 operation is started.
  Future<void> recoverV1PackageFileTransactions() async {
    final pending = await _store.pendingPackageFileTransactions();
    for (final transaction in pending) {
      await package_importer.recoverV1PackageFileTransaction(
        ownerId: ownerId,
        transaction: transaction,
      );
      await _store.completePackageFileTransaction(
        transaction['transaction_id']! as String,
      );
    }
  }

  /// Persists a validated V1 package as a disabled catalog entry. The stored
  /// manifest is a host-owned registry projection; sourceManifest preserves
  /// the exact validated V1 fields without coercing them into the legacy schema.
  Future<void> installV1Package({
    required ModValidatedPackage package,
    required String modId,
    required String version,
    required String packageDirectory,
    required String archiveSha256,
    String? filesystemTransactionId,
  }) async {
    if (package.manifest['id'] != modId ||
        package.manifest['version'] != version ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(archiveSha256)) {
      throw const FormatException('安装结果与 V1 Manifest 身份或摘要不匹配');
    }
    if (filesystemTransactionId == null) {
      await recoverV1PackageFileTransactions();
    }
    await validateV1PackageInstall(package);
    final existing = (await list()).where((item) => item['id'] == modId);
    if (existing.isNotEmpty) {
      _sessionManager.terminateInstallation(
        existing.first['installationId'] as String,
      );
      await _contentManager.deactivateInstallation(existing.first);
    }
    final manifest = package.manifest;
    final localizedNames = Map<String, dynamic>.from(manifest['name'] as Map);
    final name = _selectLocalizedName(localizedNames);
    final permissionObjects = (manifest['permissions'] as List)
        .cast<Map<String, dynamic>>();
    final declaredPermissions = permissionObjects
        .map((permission) => permission['capability'] as String)
        .toList(growable: false);
    final dependencies = (manifest['dependencies'] as List? ?? const [])
        .cast<String>();
    final internalRecord = <String, dynamic>{
      'schemaVersion': 1,
      'manifestVersion': 1,
      'isV1Package': true,
      'runtimeReady': false,
      'id': modId,
      'name': name,
      'nameLocales': localizedNames,
      'version': version,
      'description': manifest['description'] ?? '',
      'publisher': Map<String, dynamic>.from(manifest['publisher'] as Map),
      // Keep the full V1 permission objects. The scope/required metadata is
      // part of the authorization contract and must not be flattened away.
      'permissions': permissionObjects,
      'declaredPermissions': declaredPermissions,

      'dependencies': dependencies,

      // Keep the legacy projection for the existing task-template Runtime.
      // New package profiles consume the generic handler key and payload.
      'taskTemplates': package.payload is ModTaskTemplateDocument
          ? package.taskTemplates.templates
          : const <Map<String, dynamic>>[],

      'packageHandlerKey': package.handlerKey,
      'packagePayload': package.payload.toJson(),
      'requiredCapabilitiesToEnable':
          (package.payload.requiredCapabilitiesToEnable.toList()..sort()),

      'contentKind': manifest['contentKind'],
      'runtime': Map<String, dynamic>.from(manifest['runtime'] as Map),

      'packageDirectory': packageDirectory,
      'packageSha256': archiveSha256,
      'fileDigests': package.fileDigests,
      'sourceManifest': manifest,
    };
    final publisherId =
        (manifest['publisher'] as Map<String, dynamic>)['id'] as String;
    final profile =
        declaredPermissions.any((capability) => capability.startsWith('host.'))
        ? 'host_integrated_offline'
        : declaredPermissions.any(
            (capability) =>
                capability == 'network.fetch' ||
                capability.startsWith('mods.message.'),
          )
        ? 'standalone_networked'
        : 'standalone_offline';

    await _store.installOrUpgrade(
      modId: modId,
      publisherId: publisherId,
      version: version,
      manifestJson: jsonEncode(internalRecord),
      effectiveProfile: profile,
      grantedPermissions: const <String>{},
      packageSha256: archiveSha256,
      storageQuotaBytes: 0,
      enabledAfterInstall: false,
      filesystemTransactionId: filesystemTransactionId,
    );
  }

  static String _selectLocalizedName(Map<String, dynamic> names) {
    for (final locale in const ['zh-CN', 'zh-Hans', 'zh', 'en']) {
      final value = names[locale];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    for (final value in names.values) {
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    throw const FormatException('V1 Manifest 缺少可用名称');
  }

  static int _compareSemVer(String left, String right) {
    String withoutBuild(String value) => value.split('+').first;
    final a = withoutBuild(left).split('-');
    final b = withoutBuild(right).split('-');
    final av = a.first.split('.').map(int.parse).toList();
    final bv = b.first.split('.').map(int.parse).toList();
    for (var i = 0; i < 3; i++) {
      final comparison = av[i].compareTo(bv[i]);
      if (comparison != 0) return comparison;
    }
    if (a.length == 1 && b.length > 1) return 1;
    if (a.length > 1 && b.length == 1) return -1;
    if (a.length == 1 && b.length == 1) return 0;
    final ap = a[1].split('.');
    final bp = b[1].split('.');
    for (var i = 0; i < ap.length && i < bp.length; i++) {
      final an = int.tryParse(ap[i]);
      final bn = int.tryParse(bp[i]);
      final comparison = an != null && bn != null
          ? an.compareTo(bn)
          : an != null
          ? -1
          : bn != null
          ? 1
          : ap[i].compareTo(bp[i]);
      if (comparison != 0) return comparison;
    }
    return ap.length.compareTo(bp.length);
  }

  /// No code loading; only a host-defined task-template contribution is supported.
  Map<String, dynamic> parseManifest(String raw) {
    if (utf8.encode(raw).length > maxManifestBytes) {
      throw const FormatException('清单不能超过 64 KB');
    }
    final value = jsonDecode(raw);
    if (value is! Map) throw const FormatException('清单必须是 JSON 对象');
    final manifest = Map<String, dynamic>.from(value);
    const keys = {
      'schemaVersion',
      'id',
      'name',
      'version',
      'description',
      'permissions',
      'dependencies',
      'taskTemplates',
      'minHostVersion',
    };
    if (manifest.keys.any((k) => !keys.contains(k))) {
      throw const FormatException('存在未知字段或不受支持的扩展能力');
    }
    if (manifest['schemaVersion'] != 1) {
      throw const FormatException('仅支持 schemaVersion = 1');
    }
    final id = manifest['id'];
    final name = manifest['name'];
    final version = manifest['version'];
    if (id is! String ||
        !RegExp(r'^[a-z][a-z0-9]*(\.[a-z][a-z0-9-]*)+$').hasMatch(id) ||
        id.length > 100) {
      throw const FormatException('id 必须使用反向域名格式，例如 com.example.study');
    }
    if (name is! String || name.trim().isEmpty || name.length > 60) {
      throw const FormatException('名称不能为空且最长 60 字符');
    }
    if (version is! String ||
        !RegExp(r'^\d{1,6}\.\d{1,6}\.\d{1,6}$').hasMatch(version)) {
      throw const FormatException('版本必须为 major.minor.patch');
    }
    final minHostVersion = manifest['minHostVersion'];
    if (minHostVersion != null) {
      if (minHostVersion is! String ||
          !RegExp(r'^\d{1,6}\.\d{1,6}\.\d{1,6}$').hasMatch(minHostVersion)) {
        throw const FormatException('minHostVersion 必须为 x.y.z，且每段最多 6 位');
      }
      if (_compareVersions(hostVersion, minHostVersion) < 0) {
        throw FormatException(
          '此 Mod 需要应用版本 $minHostVersion 或更高，当前为 $hostVersion',
        );
      }
    }
    final description = manifest['description'] ?? '';
    if (description is! String || description.length > 300) {
      throw const FormatException('描述最长 300 字符');
    }
    final perms = manifest['permissions'] ?? <dynamic>[];
    final deps = manifest['dependencies'] ?? <dynamic>[];
    final templates = manifest['taskTemplates'] ?? <dynamic>[];
    if (perms is! List ||
        perms.length > 10 ||
        perms.any((p) => p is! String || !allowedPermissions.contains(p)) ||
        perms.toSet().length != perms.length) {
      throw const FormatException('包含不支持或重复的权限');
    }
    if (deps is! List ||
        deps.length > 10 ||
        deps.any(
          (d) =>
              d is! String ||
              d == id ||
              !RegExp(r'^[a-z][a-z0-9]*(\.[a-z][a-z0-9-]*)+$').hasMatch(d),
        ) ||
        deps.toSet().length != deps.length) {
      throw const FormatException('依赖必须是其他 Mod 的 ID，不得重复');
    }
    if (templates is! List || templates.length > 20) {
      throw const FormatException('最多只能声明 20 个任务模板');
    }
    if (templates.isNotEmpty && !perms.contains('tasks.create')) {
      throw const FormatException('任务模板必须声明 tasks.create 权限');
    }
    final cleanTemplates = <Map<String, dynamic>>[];
    for (final rawTemplate in templates) {
      if (rawTemplate is! Map) throw const FormatException('模板应为对象');
      final item = Map<String, dynamic>.from(rawTemplate);
      if (item.keys.any(
        (k) => !{
          'title',
          'note',
          'targetCount',
          'importance',
          'difficulty',
        }.contains(k),
      )) {
        throw const FormatException('任务模板存在未知字段');
      }
      final title = item['title'];
      final note = item['note'] ?? '';
      final target = item['targetCount'] ?? 1;
      final importance = item['importance'] ?? 3;
      final difficulty = item['difficulty'] ?? 3;
      if (title is! String ||
          title.trim().isEmpty ||
          title.length > 100 ||
          note is! String ||
          note.length > 500 ||
          target is! int ||
          target < 1 ||
          target > 999 ||
          importance is! int ||
          importance < 1 ||
          importance > 5 ||
          difficulty is! int ||
          difficulty < 1 ||
          difficulty > 5) {
        throw const FormatException('任务模板参数不合法');
      }
      cleanTemplates.add({
        'title': title.trim(),
        'note': note,
        'targetCount': target,
        'importance': importance,
        'difficulty': difficulty,
      });
    }
    return {
      'schemaVersion': 1,
      'id': id,
      'name': name.trim(),
      'version': version,
      'description': description,
      if (minHostVersion != null) 'minHostVersion': minHostVersion,
      'permissions': List<String>.from(perms),
      'dependencies': List<String>.from(deps),
      'taskTemplates': cleanTemplates,
    };
  }

  static int _compareVersions(String x, String y) {
    final a = x.split('.').map(int.parse).toList();
    final b = y.split('.').map(int.parse).toList();
    for (var i = 0; i < 3; i++) {
      final c = a[i].compareTo(b[i]);
      if (c != 0) return c;
    }
    return 0;
  }

  Future<void> install(
    String raw, {
    required Set<String> grantedPermissions,
  }) async {
    await recoverV1PackageFileTransactions();
    final manifest = parseManifest(raw);
    final declared = (manifest['permissions'] as List).cast<String>().toSet();
    if (!declared.containsAll(grantedPermissions)) {
      throw const FormatException('授权不能超出声明权限');
    }
    final old = await list();
    final id = manifest['id'] as String;
    final current = old.where((m) => m['id'] == id).toList();
    if (current.isEmpty && old.length >= maxMods) {
      throw const FormatException('最多安装 30 个 Mod');
    }
    if (current.isNotEmpty && current.first['isV1Package'] == true) {
      throw const FormatException('不能使用旧版 JSON 清单覆盖 V1 内容包；请先卸载 V1 包');
    }
    if (current.isNotEmpty) {
      final comparison = _compareVersions(
        manifest['version'] as String,
        current.first['version'] as String,
      );
      final restored = current.first['status'] == 'requires_reauthorization';
      if (comparison < 0 || (comparison == 0 && !restored)) {
        throw const FormatException('升级版本必须高于当前已安装版本');
      }
    }
    for (final dep in (manifest['dependencies'] as List).cast<String>()) {
      if (!old.any((m) => m['id'] == dep && m['enabled'] == true)) {
        throw FormatException('缺少已启用的依赖：$dep');
      }
    }

    // Reject an upgrade that would introduce a dependency cycle.
    final graph = <String, List<String>>{
      for (final m in old)
        m['id'] as String: (m['dependencies'] as List).cast<String>(),
      id: (manifest['dependencies'] as List).cast<String>(),
    };
    bool reaches(String start, String target, Set<String> seen) {
      if (start == target) return true;
      if (!seen.add(start)) return false;
      for (final dep in graph[start] ?? const <String>[]) {
        if (reaches(dep, target, seen)) return true;
      }
      return false;
    }

    for (final dep in graph[id]!) {
      if (reaches(dep, id, <String>{})) {
        throw const FormatException('依赖关系形成循环');
      }
    }

    // An upgrade must never leave a previous Runtime Session alive.
    if (current.isNotEmpty) {
      _sessionManager.terminateInstallation(
        current.first['installationId'] as String,
      );
    }

    // Legacy task creation is a host business operation, so it is offline-only.
    final profile = declared.contains('tasks.create')
        ? 'host_integrated_offline'
        : 'standalone_offline';
    await _store.installOrUpgrade(
      modId: id,
      publisherId: 'local.legacy',
      version: manifest['version'] as String,
      manifestJson: jsonEncode(manifest),
      effectiveProfile: profile,
      grantedPermissions: grantedPermissions.intersection(declared),
      storageQuotaBytes: 0,
    );
  }

  String? _exclusiveGroupForInstallation(Map<String, dynamic> installation) {
    if (installation['isV1Package'] != true) return null;
    final storedKey = installation['packageHandlerKey'];
    final String? handlerKey;
    if (storedKey != null) {
      if (storedKey is! String || storedKey.isEmpty) {
        throw const FormatException('V1 安装记录的 Package Handler Key 无效');
      }
      handlerKey = storedKey;
    } else {
      final contentKind = installation['contentKind'];
      handlerKey = contentKind is String && contentKind.isNotEmpty
          ? 'content:$contentKind'
          : null;
    }
    if (handlerKey == null) return null;
    return _packageServices.consumerRegistry.exclusivityGroupForHandlerKey(
      handlerKey,
    );
  }

  Future<void> _enableWithExclusiveConflicts(
    String id,
    List<Map<String, dynamic>> conflicts,
  ) async {
    final touchedConflicts = <Map<String, dynamic>>[];
    var targetEnableAttempted = false;
    try {
      for (final conflict in conflicts) {
        final conflictId = conflict['id'] as String;
        touchedConflicts.add(conflict);
        await _contentManager.deactivateInstallation(conflict);
        await _store.setEnabled(conflictId, false);
      }

      targetEnableAttempted = true;
      await _store.setEnabled(id, true);
      final updated = (await list()).firstWhere((item) => item['id'] == id);
      await _contentManager.deactivateInstallation(updated);
      final handled = await _contentManager.activateInstallation(updated);
      if (!handled) {
        throw StateError('互斥 MOD 缺少对应的 Content Consumer：$id');
      }
    } catch (error, stackTrace) {
      final rollbackErrors = <String>[];
      final currentTarget = (await list())
          .where((item) => item['id'] == id)
          .toList(growable: false);
      if (targetEnableAttempted &&
          currentTarget.isNotEmpty &&
          currentTarget.first['enabled'] == true) {
        try {
          await _contentManager.deactivateInstallation(currentTarget.first);
        } catch (rollbackError) {
          rollbackErrors.add('$id 停用失败：$rollbackError');
        }
        try {
          await _store.setEnabled(id, false);
        } catch (rollbackError) {
          rollbackErrors.add('$id 状态回滚失败：$rollbackError');
        }
      }

      for (final conflict in touchedConflicts.reversed) {
        final conflictId = conflict['id'] as String;
        try {
          final currentConflict = (await list())
              .where((item) => item['id'] == conflictId)
              .toList(growable: false);
          if (currentConflict.isEmpty) {
            throw StateError('互斥 MOD 安装记录已不存在');
          }
          if (currentConflict.first['enabled'] != true) {
            await _store.setEnabled(conflictId, true);
          }
          final restored = (await list()).firstWhere(
            (item) => item['id'] == conflictId,
          );
          final handled = await _contentManager.activateInstallation(restored);
          if (!handled) {
            throw StateError('互斥 MOD 缺少对应的 Content Consumer');
          }
        } catch (rollbackError) {
          rollbackErrors.add('$conflictId 恢复失败：$rollbackError');
        }
      }

      if (rollbackErrors.isNotEmpty) {
        throw StateError('启用互斥 MOD 失败：$error；回滚异常：${rollbackErrors.join('；')}');
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> setEnabled(String id, bool enabled) async {
    await recoverV1PackageFileTransactions();
    final mods = await list();
    final index = mods.indexWhere((m) => m['id'] == id);
    if (index == -1) throw StateError('Mod 未安装');
    final installation = mods[index];
    final isV1Package = installation['isV1Package'] == true;

    if (enabled && isV1Package) {
      final missingGrants = missingCapabilitiesToEnable(installation);
      if (missingGrants.isNotEmpty) {
        final missingList = missingGrants.toList()..sort();
        throw StateError('启用 V1 MOD 前必须先授权：$missingList');
      }
    }
    if (!enabled &&
        mods.any(
          (m) =>
              m['enabled'] == true &&
              m['id'] != id &&
              (m['dependencies'] as List).contains(id),
        )) {
      throw StateError('其他已启用 Mod 依赖此 Mod，不能禁用');
    }
    if (enabled) {
      for (final dep in (installation['dependencies'] as List).cast<String>()) {
        if (!mods.any((m) => m['id'] == dep && m['enabled'] == true)) {
          throw StateError('依赖 $dep 未启用');
        }
      }

      final exclusiveGroup = _exclusiveGroupForInstallation(installation);
      final conflicts = exclusiveGroup == null
          ? <Map<String, dynamic>>[]
          : mods
                .where((candidate) {
                  return candidate['id'] != id &&
                      candidate['enabled'] == true &&
                      _exclusiveGroupForInstallation(candidate) ==
                          exclusiveGroup;
                })
                .toList(growable: false);
      if (conflicts.isNotEmpty) {
        final conflictIds = conflicts.map((item) => item['id']).toSet();
        final targetDependencies = installation['dependencies'];
        if (targetDependencies is List &&
            targetDependencies.any(conflictIds.contains)) {
          throw StateError('目标互斥 MOD 依赖当前已启用 MOD，不能自动替换');
        }
        final hasEnabledDependents = mods.any((candidate) {
          if (candidate['enabled'] != true ||
              conflictIds.contains(candidate['id'])) {
            return false;
          }
          final dependencies = candidate['dependencies'];
          return dependencies is List && dependencies.any(conflictIds.contains);
        });
        if (hasEnabledDependents) {
          throw StateError('当前互斥 MOD 被其他已启用 MOD 依赖，不能自动替换');
        }
        await _enableWithExclusiveConflicts(id, conflicts);
        return;
      }

      await _store.setEnabled(id, true);
      if (isV1Package) {
        final updated = (await list()).firstWhere((item) => item['id'] == id);
        try {
          await _contentManager.deactivateInstallation(updated);
          await _contentManager.activateInstallation(updated);
        } catch (_) {
          // A consumer failure must never leave a package enabled but partially
          // applied. Attempt both rollback operations even if one fails.
          try {
            await _store.setEnabled(id, false);
          } catch (_) {}
          try {
            await _contentManager.deactivateInstallation(updated);
          } catch (_) {}
          rethrow;
        }
      }
      return;
    }

    _sessionManager.terminateInstallation(
      installation['installationId'] as String,
    );
    Object? deactivationError;
    if (isV1Package) {
      try {
        await _contentManager.deactivateInstallation(installation);
      } catch (error) {
        deactivationError = error;
      }
    }
    try {
      await _store.setEnabled(id, false);
    } catch (_) {
      // Compensate only when teardown completed successfully. If a consumer
      // failed to deactivate, keep the Runtime session terminated and fail closed.
      if (isV1Package &&
          installation['enabled'] == true &&
          deactivationError == null) {
        await _contentManager.activateInstallation(installation);
      }
      rethrow;
    }
    if (deactivationError != null) {
      throw StateError('MOD 已禁用，但内容 Consumer 清理失败：$deactivationError');
    }
  }

  Future<void> uninstall(String id, {bool keepData = false}) async {
    await recoverV1PackageFileTransactions();
    final mods = await list();
    if (!mods.any((m) => m['id'] == id)) throw StateError('Mod 未安装');
    if (mods.any(
      (m) => m['id'] != id && (m['dependencies'] as List).contains(id),
    )) {
      throw StateError('仍有 Mod 依赖此 Mod，不能卸载');
    }
    final installation = mods.firstWhere((mod) => mod['id'] == id);
    final isV1Package = installation['isV1Package'] == true;
    _sessionManager.terminateInstallation(
      installation['installationId'] as String,
    );

    if (!isV1Package) {
      await _store.uninstall(id, keepData: keepData);
      return;
    }

    if (!supportsV1ZipInstall ||
        installation['status'] == 'requires_reauthorization') {
      // Web cannot own native package directories. A backup-restored record
      // also has no trusted package-file binding, so remove only its disabled
      // database projection rather than touching an unverified path.
      await _contentManager.deactivateInstallation(installation);
      await _store.uninstall(id, keepData: keepData);
      return;
    }

    await _contentManager.deactivateInstallation(installation);
    ModPackageFileTransaction? fileTransaction;
    var journalCreated = false;
    try {
      fileTransaction = await package_importer.prepareV1PackageUninstall(
        ownerId: ownerId,
        modId: id,
        packageDirectory: installation['packageDirectory'] as String,
      );
      await beginV1PackageFileTransaction(fileTransaction);
      journalCreated = true;
      await fileTransaction.commitFiles();
      await markV1PackageFilesCommitted(fileTransaction.transactionId);
      await _store.uninstall(
        id,
        keepData: keepData,
        filesystemTransactionId: fileTransaction.transactionId,
      );
      // Once SQLite is committed, backup cleanup is best-effort. The durable
      // journal remains if cleanup fails and startup recovery will retry it.
      try {
        await fileTransaction.finalize();
        await completeV1PackageFileTransaction(fileTransaction.transactionId);
      } catch (_) {
        // Database and filesystem state are committed; retain journal.
      }
    } catch (_) {
      final tx = fileTransaction;
      if (tx != null) {
        final state = journalCreated
            ? await v1PackageFileTransactionState(tx.transactionId)
            : null;
        if (state == 'database_committed') {
          // The uninstall is committed. Never restore files against a deleted
          // database record; leave cleanup for startup recovery.
          try {
            await tx.finalize();
            await completeV1PackageFileTransaction(tx.transactionId);
          } catch (_) {
            // The durable journal remains for startup recovery.
          }
          return;
        }
        try {
          await tx.rollback();
          if (journalCreated) {
            await completeV1PackageFileTransaction(tx.transactionId);
          }
        } catch (_) {
          // Preserve the journal so the next startup can retry recovery.
        }
      }
      if (installation['enabled'] == true) {
        try {
          await _contentManager.activateInstallation(installation);
        } catch (_) {
          // Keep the Runtime disabled if restoration itself fails.
        }
      }
      rethrow;
    }
  }

  /// Removes active host contributions before the package directory is
  /// replaced by an upgrade. The replacement is still installed disabled.
  Future<void> prepareV1PackageReplacement(
    ModValidatedPackage incomingPackage,
  ) async {
    final id = incomingPackage.manifest['id'];
    if (id is! String) throw const FormatException('V1 MOD ID 无效');
    final existing = (await list()).where((item) => item['id'] == id);
    if (existing.isEmpty) return;
    _sessionManager.terminateInstallation(
      existing.first['installationId'] as String,
    );
    await _contentManager.deactivateInstallation(existing.first);
  }

  /// Restores enabled V1 content contributions after application startup or
  /// account activation. Each package is independently reloaded and verified;
  /// one broken package does not prevent unrelated packages from restoring.
  Future<ModContentRestoreReport> restoreEnabledContents() async {
    await recoverV1PackageFileTransactions();
    final activated = <String>[];
    final unhandled = <String>[];
    final failures = <String, String>{};
    final activatedExclusiveGroups = <String>{};
    final installations = await list();

    for (final installation in installations) {
      if (installation['isV1Package'] != true) continue;
      final id = installation['id'] as String;
      if (installation['enabled'] != true ||
          installation['status'] != 'installed') {
        try {
          await _contentManager.deactivateInstallation(installation);
        } catch (error) {
          failures[id] = error.toString();
        }
        continue;
      }

      final dependencies = (installation['dependencies'] as List? ?? const [])
          .whereType<String>();
      final dependenciesReady = dependencies.every(
        (dependencyId) => installations.any(
          (candidate) =>
              candidate['id'] == dependencyId &&
              candidate['enabled'] == true &&
              candidate['status'] == 'installed',
        ),
      );
      if (!dependenciesReady) {
        try {
          await _contentManager.deactivateInstallation(installation);
        } catch (error) {
          failures[id] = error.toString();
          continue;
        }
        failures[id] = 'MOD 依赖未安装或未启用';
        continue;
      }

      final String? exclusiveGroup;
      try {
        exclusiveGroup = _exclusiveGroupForInstallation(installation);
      } catch (error) {
        failures[id] = error.toString();
        continue;
      }
      if (exclusiveGroup != null &&
          activatedExclusiveGroups.contains(exclusiveGroup)) {
        final hasEnabledDependents = installations.any((candidate) {
          if (candidate['enabled'] != true || candidate['id'] == id) {
            return false;
          }
          final dependencies = candidate['dependencies'];
          return dependencies is List && dependencies.contains(id);
        });
        if (hasEnabledDependents) {
          failures[id] = '互斥组已有优先 MOD，且当前 MOD 被依赖，无法自动停用';
          continue;
        }
        try {
          await _contentManager.deactivateInstallation(installation);
          await _store.setEnabled(id, false);
        } catch (error) {
          failures[id] = '互斥组冲突 MOD 自动停用失败：$error';
        }
        continue;
      }

      try {
        // Reconcile from a clean host projection so stale contributions cannot
        // survive a changed handler key, version or consumer registration.
        await _contentManager.deactivateInstallation(installation);
        final handled = await _contentManager.activateInstallation(
          installation,
        );
        if (handled) {
          activated.add(id);
          if (exclusiveGroup != null) {
            activatedExclusiveGroups.add(exclusiveGroup);
          }
        } else {
          unhandled.add(id);
        }
      } catch (error) {
        try {
          await _contentManager.deactivateInstallation(installation);
        } catch (_) {
          // Preserve the original activation failure for diagnostics.
        }
        failures[id] = error.toString();
      }
    }

    return ModContentRestoreReport(
      activatedModIds: List<String>.unmodifiable(activated),
      unhandledModIds: List<String>.unmodifiable(unhandled),
      failures: Map<String, String>.unmodifiable(failures),
    );
  }

  /// Disables all in-memory host contributions without changing installed
  /// records, user grants or the global MOD setting.
  Future<void> deactivateAllContents() async {
    Object? firstError;
    try {
      final installations = await list();
      for (final installation in installations) {
        if (installation['isV1Package'] != true) continue;
        try {
          await _contentManager.deactivateInstallation(installation);
        } catch (error) {
          firstError ??= error;
        }
      }
    } catch (error) {
      // Owner-scoped cleanup must still run when listing installations fails.
      firstError ??= error;
    }
    try {
      await _contentManager.deactivateOwner();
    } catch (error) {
      firstError ??= error;
    }
    if (firstError != null) {
      throw StateError('停用 MOD 内容贡献失败：$firstError');
    }
  }

  Set<String> missingCapabilitiesToEnable(Map<String, dynamic> installation) {
    final grants = (installation['grantedPermissions'] as List? ?? const [])
        .whereType<String>()
        .toSet();
    return _requiredCapabilitiesToEnable(installation).difference(grants);
  }

  Set<String> _requiredCapabilitiesToEnable(Map<String, dynamic> installation) {
    final requiredCapabilities = <String>{};

    final explicit = installation['requiredCapabilitiesToEnable'];

    if (explicit is List) {
      requiredCapabilities.addAll(explicit.whereType<String>());
    } else if (installation['contentKind'] == 'task_template') {
      // Compatibility for V1 installations created before the generic payload
      // projection was introduced.
      requiredCapabilities.add('host.tasks.create');
    }

    final permissions = installation['permissions'];

    if (permissions is List) {
      for (final permission in permissions) {
        if (permission is Map &&
            permission['required'] == true &&
            permission['capability'] is String) {
          requiredCapabilities.add(permission['capability'] as String);
        }
      }
    }

    return requiredCapabilities;
  }

  /// Explicit user authorization. Platform/admin approval is intentionally
  /// separate and is checked by ModPermissionPolicy at Host API invocation.
  Future<void> grantPermission(String id, String capability) async {
    await recoverV1PackageFileTransactions();
    final mods = await list();
    final matches = mods.where((mod) => mod['id'] == id);
    if (matches.isEmpty) throw StateError('Mod 未安装');
    final mod = matches.single;
    final permissions = mod['permissions'];
    var declared = false;
    if (permissions is List) {
      for (final item in permissions) {
        if (item == capability) {
          declared = true;
          break;
        }
        if (item is Map && item['capability'] == capability) {
          declared = true;
          break;
        }
      }
    }
    if (!declared) throw StateError('Mod 未声明此 capability');

    await _store.grantPermission(id, capability);
    if (mod['isV1Package'] == true) {
      final updated = (await list()).firstWhere((item) => item['id'] == id);
      final required = _requiredCapabilitiesToEnable(updated);
      // Preserve the existing task-template opt-in behavior while making it
      // generic for future package profiles with required capabilities.
      if (required.isNotEmpty && missingCapabilitiesToEnable(updated).isEmpty) {
        await setEnabled(id, true);
      }
    }
  }

  Future<void> revokePermission(String id, String capability) async {
    await recoverV1PackageFileTransactions();
    final matches = (await list()).where((mod) => mod['id'] == id);
    if (matches.isEmpty) throw StateError('Mod 未安装');
    final installation = matches.first;
    final isV1Package = installation['isV1Package'] == true;
    _sessionManager.terminateInstallation(
      installation['installationId'] as String,
    );
    Object? deactivationError;
    if (isV1Package) {
      try {
        await _contentManager.deactivateInstallation(installation);
      } catch (error) {
        deactivationError = error;
      }
    }
    try {
      await _store.revokePermission(id, capability);
    } catch (_) {
      if (isV1Package &&
          installation['enabled'] == true &&
          deactivationError == null) {
        await _contentManager.activateInstallation(installation);
      }
      rethrow;
    }
    if (deactivationError != null) {
      throw StateError('权限已撤销，但 MOD 内容 Consumer 清理失败：$deactivationError');
    }
  }

  Future<List<Map<String, dynamic>>> taskTemplates() async {
    final result = <Map<String, dynamic>>[];
    for (final mod in await list()) {
      if (mod['enabled'] != true ||
          !(mod['grantedPermissions'] as List).contains('tasks.create')) {
        continue;
      }
      for (final template in mod['taskTemplates'] as List) {
        result.add({
          ...Map<String, dynamic>.from(template as Map),
          'modId': mod['id'],
          'modName': mod['name'],
          'installationId': mod['installationId'],
          'publisherId': mod['publisherId'],
          'effectiveProfile': mod['effectiveProfile'],
        });
      }
    }
    return result;
  }
}
