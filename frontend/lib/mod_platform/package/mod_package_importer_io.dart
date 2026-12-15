import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'mod_package_directory_loader.dart';
import 'mod_package_installer.dart';
import 'mod_package_models.dart';
import 'mod_package_validator.dart';

bool get supportsV1ZipInstall => true;

Future<ModPackageImportSession> prepareV1PackageImport({
  required List<int> bytes,
  required int ownerId,
  required ModPackageValidator validator,
}) async {
  final databasePath = await getDatabasesPath();
  final installer = ModPackageInstaller(
    installationRoot: Directory(
      p.join(databasePath, 'mod_packages', 'owner_$ownerId'),
    ),
    validator: validator,
  );
  final preview = installer.validateBytes(bytes);
  return ModPackageImportSession(
    preview: preview,
    // Kept for existing platform adapter callers and installer tests.
    install: () => installer.installBytes(bytes),
    prepareTransaction: () => installer.prepareInstallTransaction(bytes),
  );
}

/// Prepares an owner-scoped directory quarantine for an uninstall. The
/// directory is not moved until the host has persisted its SQLite journal.
Future<ModPackageFileTransaction> prepareV1PackageUninstall({
  required int ownerId,
  required String modId,
  required String packageDirectory,
}) async {
  if (!_validModId(modId)) {
    throw const FormatException('MOD ID 无效，拒绝卸载安装目录');
  }
  final databasePath = await getDatabasesPath();
  final root = Directory(
    p.join(databasePath, 'mod_packages', 'owner_$ownerId'),
  );
  if (!await root.exists()) {
    throw const FileSystemException('MOD 安装根目录不存在，拒绝卸载');
  }
  final canonicalRoot = await root.resolveSymbolicLinks();
  final expectedTarget = p.normalize(p.join(canonicalRoot, modId));
  final actualTarget = p.normalize(p.absolute(packageDirectory));
  if (actualTarget != expectedTarget) {
    throw const FormatException('安装目录与 MOD 身份不匹配，拒绝卸载');
  }
  if (await FileSystemEntity.type(
        expectedTarget,
        followLinks: false,
      ) !=
      FileSystemEntityType.directory) {
    throw const FormatException('安装目录不存在或不是普通目录，拒绝卸载');
  }
  final transactionId = _newFileTransactionId();
  final backup = p.join(canonicalRoot, '.backup-$transactionId');
  if (await FileSystemEntity.type(backup, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw const FileSystemException('卸载备份目录已存在');
  }
  var moved = false;
  return ModPackageFileTransaction(
    transactionId: transactionId,
    modId: modId,
    operation: 'uninstall',
    targetPath: expectedTarget,
    backupPath: backup,
    hadExistingTarget: true,
    commitFiles: () async {
      if (moved) return;
      if (await FileSystemEntity.type(
            expectedTarget,
            followLinks: false,
          ) !=
          FileSystemEntityType.directory ||
          await FileSystemEntity.type(backup, followLinks: false) !=
              FileSystemEntityType.notFound) {
        throw const FileSystemException('卸载目标在事务提交前发生变化');
      }
      await renameModPackageDirectoryWithRetry(Directory(expectedTarget), backup);
      moved = true;
    },
    rollback: () async {
      final backupType = await FileSystemEntity.type(
        backup,
        followLinks: false,
      );
      final targetType = await FileSystemEntity.type(
        expectedTarget,
        followLinks: false,
      );
      if (backupType == FileSystemEntityType.directory) {
        if (targetType != FileSystemEntityType.notFound) {
          throw const FileSystemException('卸载回滚时目标目录已被占用');
        }
        await renameModPackageDirectoryWithRetry(Directory(backup), expectedTarget);
      } else if (targetType != FileSystemEntityType.directory) {
        throw const FileSystemException('卸载原目录和备份均不存在，无法回滚');
      }
      moved = false;
    },
    finalize: () async {
      await _deleteOrdinaryDirectoryIfPresent(backup);
    },
  );
}

/// Reconciles one durable journal entry after process restart. Paths are
/// re-derived from the owner root and validated against the persisted values;
/// database state decides whether to roll back or finalize the file operation.
Future<void> recoverV1PackageFileTransaction({
  required int ownerId,
  required Map<String, dynamic> transaction,
}) async {
  final databasePath = await getDatabasesPath();
  await recoverModPackageFileTransaction(
    installationRoot: Directory(
      p.join(databasePath, 'mod_packages', 'owner_$ownerId'),
    ),
    ownerId: ownerId,
    transaction: transaction,
  );
}

String _newFileTransactionId() {
  final random = Random.secure();
  return '${DateTime.now().microsecondsSinceEpoch}-'
      '${random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0')}';
}

bool _validModId(String value) =>
    RegExp(r'^[a-z][a-z0-9]*(\.[a-z][a-z0-9-]*)+$').hasMatch(value);

Future<void> _deleteOrdinaryDirectoryIfPresent(String path) async {
  final type = await FileSystemEntity.type(path, followLinks: false);
  if (type == FileSystemEntityType.notFound) return;
  if (type != FileSystemEntityType.directory) {
    throw FileSystemException('事务路径不是普通目录，拒绝删除', path);
  }
  await Directory(path).delete(recursive: true);
}

/// Legacy non-transactional deletion retained for compatibility. New V1
/// uninstall flows must use prepareV1PackageUninstall().
@Deprecated('Use prepareV1PackageUninstall and the SQLite file-transaction journal.')
Future<void> deleteV1PackageDirectory({
  required int ownerId,
  required String modId,
  required String packageDirectory,
}) async {
  if (!RegExp(r'^[a-z][a-z0-9]*(\.[a-z][a-z0-9-]*)+$').hasMatch(modId)) {
    throw const FormatException('MOD ID 无效，拒绝删除安装目录');
  }
  final databasePath = await getDatabasesPath();
  final root = Directory(
    p.join(databasePath, 'mod_packages', 'owner_$ownerId'),
  );
  if (!await root.exists()) return;
  final canonicalRoot = await root.resolveSymbolicLinks();
  final expected = p.normalize(p.join(canonicalRoot, modId));
  final actual = p.normalize(packageDirectory);
  if (actual != expected) {
    throw const FormatException('安装目录与 MOD 身份不匹配，拒绝删除');
  }
  final type = await FileSystemEntity.type(actual, followLinks: false);
  if (type == FileSystemEntityType.notFound) return;
  if (type != FileSystemEntityType.directory) {
    throw const FormatException('安装目录不是普通目录，拒绝删除');
  }
  await Directory(actual).delete(recursive: true);
}

/// Reloads an installed V1 package from its owner-scoped directory and
/// verifies disk bytes against both integrity.json and the registry projection.
Future<ModValidatedPackage> loadV1PackageContents({
  required int ownerId,
  required Map<String, dynamic> installation,
  required ModPackageValidator validator,
}) async {
  final databasePath = await getDatabasesPath();
  final root = Directory(
    p.join(databasePath, 'mod_packages', 'owner_$ownerId'),
  );
  return ModPackageDirectoryLoader(
    installationRoot: root,
    validator: validator,
  ).load(installation);
}
