import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'mod_package_models.dart';
import 'mod_package_validator.dart';
import 'mod_package_zip_preflight.dart';

/// Installs validated V1 MOD packages into a caller-owned root.
/// The ZIP is validated fully before the current installation is replaced.
/// No permissions are granted and no MOD code is executed by this class.
class ModPackageInstaller {
  ModPackageInstaller({
    required Directory installationRoot,
    required ModPackageValidator validator,
    ModPackageZipPreflight? preflight,
    Random? random,
  }) : _requestedRoot = installationRoot,
       _validator = validator,
       _preflight = preflight ?? const ModPackageZipPreflight(),
       _random = random ?? Random.secure();

  final Directory _requestedRoot;
  final ModPackageValidator _validator;
  final ModPackageZipPreflight _preflight;
  final Random _random;

  /// Validates a ZIP without writing anything. Import flows use this to show
  /// package metadata and check registry policy before replacing installed files.
  ModValidatedPackage validateBytes(List<int> archiveBytes) =>
      _decodeAndValidate(archiveBytes).package;

  ({Map<String, List<int>> files, ModValidatedPackage package})
  _decodeAndValidate(List<int> archiveBytes) {
    if (archiveBytes.isEmpty ||
        archiveBytes.length > ModPackageLimits.maxArchiveBytes) {
      throw const FormatException('ZIP 文件为空或超过 50 MiB');
    }
    final bytes = archiveBytes is Uint8List
        ? archiveBytes
        : Uint8List.fromList(archiveBytes);

    // Inspect the central directory first. This bounds declared expansion
    // before the ZIP decoder is allowed to inflate any entry.
    final metadata = _preflight.inspect(bytes);
    final decodedArchive = ZipDecoder().decodeBytes(bytes, verify: true);
    final files = <String, List<int>>{};
    final decodedNames = <String>{};
    for (final entry in decodedArchive.files) {
      if (entry.isSymbolicLink || entry.symbolicLink != null) {
        throw FormatException('不允许符号链接：${entry.name}');
      }
      if (entry.isDirectory) continue;
      final name = entry.name;
      if (!decodedNames.add(name.toLowerCase())) {
        throw FormatException('ZIP 存在重复文件名：$name');
      }
      final declared = metadata
          .where((item) => !item.isDirectory && item.name == name)
          .toList(growable: false);
      if (declared.length != 1) {
        throw FormatException('ZIP 解码条目与中央目录不一致：$name');
      }
      final content = entry.readBytes();
      if (content == null ||
          content.length != declared.single.uncompressedSize ||
          content.length > ModPackageLimits.maxFileBytes) {
        throw FormatException('ZIP 文件长度不一致：$name');
      }
      files[name] = content;
    }
    final expectedFileNames = metadata
        .where((item) => !item.isDirectory)
        .map((item) => item.name.toLowerCase())
        .toSet();
    if (files.length != expectedFileNames.length ||
        !files.keys
            .map((name) => name.toLowerCase())
            .toSet()
            .containsAll(expectedFileNames)) {
      throw const FormatException('ZIP 解码结果与中央目录文件清单不一致');
    }
    return (files: files, package: _validator.validate(files));
  }

  /// Builds and validates a staging directory without replacing the current
  /// installation. The caller must persist the returned transaction journal
  /// before invoking commitFiles().
  Future<ModPackageFileTransaction> prepareInstallTransaction(
    List<int> archiveBytes,
  ) async {
    final decoded = _decodeAndValidate(archiveBytes);
    final files = decoded.files;
    final validated = decoded.package;
    final bytes = archiveBytes is Uint8List
        ? archiveBytes
        : Uint8List.fromList(archiveBytes);
    final manifest = validated.manifest;
    final modId = manifest['id'] as String;
    final version = manifest['version'] as String;
    final archiveSha256 = sha256.convert(bytes).toString();

    final root = await _prepareRoot();
    final transactionId = _newTransactionId();
    final target = Directory(p.join(root.path, modId));
    final staging = Directory(p.join(root.path, '.staging-$transactionId'));
    final backup = Directory(p.join(root.path, '.backup-$transactionId'));
    final targetType = await FileSystemEntity.type(
      target.path,
      followLinks: false,
    );
    if (targetType == FileSystemEntityType.link ||
        (targetType != FileSystemEntityType.notFound &&
            targetType != FileSystemEntityType.directory)) {
      throw const FormatException('安装目标不是普通目录，拒绝覆盖');
    }
    final hadExistingTarget = targetType == FileSystemEntityType.directory;

    var stagingCreated = false;
    try {
      await staging.create();
      stagingCreated = true;
      for (final entry in files.entries) {
        final outputPath = p.joinAll([staging.path, ...entry.key.split('/')]);
        final output = File(outputPath);
        await output.parent.create(recursive: true);
        await output.writeAsBytes(entry.value, flush: true);
      }

      // Re-read staged bytes before any public path is changed.
      final stagedFiles = <String, List<int>>{};
      for (final entry in files.keys) {
        stagedFiles[entry] = await File(
          p.joinAll([staging.path, ...entry.split('/')]),
        ).readAsBytes();
      }
      _validator.validate(stagedFiles);
    } catch (_) {
      if (stagingCreated) await _deleteDirectoryIfPresent(staging);
      rethrow;
    }

    final result = ModPackageInstallResult(
      modId: modId,
      version: version,
      installDirectoryPath: target.path,
      archiveSha256: archiveSha256,
      package: validated,
    );
    var committed = false;

    return ModPackageFileTransaction(
      transactionId: transactionId,
      modId: modId,
      operation: 'install',
      targetPath: target.path,
      stagingPath: staging.path,
      backupPath: backup.path,
      hadExistingTarget: hadExistingTarget,
      installResult: result,
      commitFiles: () async {
        if (committed) return;
        final currentType = await FileSystemEntity.type(
          target.path,
          followLinks: false,
        );
        final backupType = await FileSystemEntity.type(
          backup.path,
          followLinks: false,
        );
        if (hadExistingTarget) {
          if (currentType != FileSystemEntityType.directory ||
              backupType != FileSystemEntityType.notFound) {
            throw const FileSystemException('安装目标在事务提交前发生变化');
          }
          await _renameDirectoryWithRetry(target, backup.path);
        } else if (currentType != FileSystemEntityType.notFound ||
            backupType != FileSystemEntityType.notFound) {
          throw const FileSystemException('安装目标在事务提交前已存在');
        }
        try {
          await _renameDirectoryWithRetry(staging, target.path);
          committed = true;
        } catch (_) {
          if (hadExistingTarget && await backup.exists()) {
            await _renameDirectoryWithRetry(backup, target.path);
          }
          rethrow;
        }
      },
      rollback: () async {
        final backupType = await FileSystemEntity.type(
          backup.path,
          followLinks: false,
        );
        if (backupType == FileSystemEntityType.link ||
            (backupType != FileSystemEntityType.notFound &&
                backupType != FileSystemEntityType.directory)) {
          throw const FileSystemException('安装备份不是普通目录，拒绝回滚');
        }
        if (backupType == FileSystemEntityType.directory) {
          await _deleteDirectoryIfPresent(target);
          await _renameDirectoryWithRetry(backup, target.path);
        } else if (!hadExistingTarget) {
          // A first install can only have moved staging to target after the
          // staging path disappeared. Do not delete an unexpected target while
          // the staging directory still exists.
          if (!await staging.exists()) {
            await _deleteDirectoryIfPresent(target);
          }
        } else if (!await target.exists()) {
          throw const FileSystemException('原安装目录和备份均不存在，无法安全回滚');
        }
        await _deleteDirectoryIfPresent(staging);
        committed = false;
      },
      finalize: () async {
        await _deleteDirectoryIfPresent(backup);
        await _deleteDirectoryIfPresent(staging);
      },
    );
  }

  /// Convenience path for callers without a database transaction journal.
  /// Production V1 imports use prepareInstallTransaction() and the host-owned
  /// SQLite journal instead.
  Future<ModPackageInstallResult> installBytes(List<int> archiveBytes) async {
    final transaction = await prepareInstallTransaction(archiveBytes);
    try {
      await transaction.commitFiles();
    } catch (_) {
      await transaction.rollback();
      rethrow;
    }
    final result = transaction.installResult!;
    try {
      await transaction.finalize();
    } catch (_) {
      // The public package path is already committed. A caller with a durable
      // journal can retry backup cleanup during startup recovery.
    }
    return result;
  }

  String _newTransactionId() =>
      '${DateTime.now().microsecondsSinceEpoch}-'
      '${_random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0')}';

  Future<void> _deleteDirectoryIfPresent(Directory directory) async {
    final type = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) return;
    if (type != FileSystemEntityType.directory) {
      throw FileSystemException('事务目录不是普通目录，拒绝删除', directory.path);
    }
    await directory.delete(recursive: true);
  }

  Future<ModPackageInstallResult> installFile(File archiveFile) async {
    final length = await archiveFile.length();
    if (length <= 0 || length > ModPackageLimits.maxArchiveBytes) {
      throw const FormatException('ZIP 文件大小无效或超过 50 MiB');
    }
    return installBytes(await archiveFile.readAsBytes());
  }

  /// Windows file scanners/indexers can briefly hold a newly-written staging
  /// directory open. Retry only transient Windows access/sharing violations;
  /// all other filesystem errors still fail immediately.
  Future<Directory> _renameDirectoryWithRetry(
    Directory source,
    String destinationPath,
  ) => renameModPackageDirectoryWithRetry(source, destinationPath);

  Future<Directory> _prepareRoot() async {
    await _requestedRoot.create(recursive: true);
    final canonical = await _requestedRoot.resolveSymbolicLinks();
    return Directory(canonical);
  }
}

/// Retries only transient Windows sharing/permission locks during atomic
/// directory renames. Other filesystem errors fail immediately.
Future<Directory> renameModPackageDirectoryWithRetry(
  Directory source,
  String destinationPath,
) async {
  const retryDelays = <Duration>[
    Duration(milliseconds: 50),
    Duration(milliseconds: 100),
    Duration(milliseconds: 200),
    Duration(milliseconds: 400),
    Duration(milliseconds: 800),
  ];
  for (var attempt = 0; ; attempt++) {
    try {
      return await source.rename(destinationPath);
    } on FileSystemException catch (error) {
      final errorCode = error.osError?.errorCode;
      final transientWindowsLock =
          Platform.isWindows && const {5, 32, 33}.contains(errorCode);
      if (!transientWindowsLock || attempt >= retryDelays.length) rethrow;
      await Future<void>.delayed(retryDelays[attempt]);
    }
  }
}

/// Recovers one journaled package filesystem operation. This helper accepts
/// an explicit root so recovery behavior can be tested without platform paths.
Future<void> recoverModPackageFileTransaction({
  required Directory installationRoot,
  required int ownerId,
  required Map<String, dynamic> transaction,
}) async {
  if (transaction['owner_id'] != ownerId) {
    throw const FormatException('MOD 文件事务账号不匹配');
  }
  final transactionId = transaction['transaction_id'];
  final modId = transaction['mod_id'];
  final operation = transaction['operation'];
  final state = transaction['state'];
  final stagingValue = transaction['staging_path'];
  final targetValue = transaction['target_path'];
  final backupValue = transaction['backup_path'];
  if (transactionId is! String ||
      !RegExp(r'^[0-9]+-[a-f0-9]{8}$').hasMatch(transactionId) ||
      modId is! String ||
      !RegExp(r'^[a-z][a-z0-9]*(\.[a-z][a-z0-9-]*)+$').hasMatch(modId) ||
      !const {'install', 'uninstall'}.contains(operation) ||
      !const {'prepared', 'files_committed', 'database_committed'}.contains(
        state,
      ) ||
      targetValue is! String ||
      backupValue is! String ||
      (operation == 'install' && stagingValue is! String) ||
      (operation == 'uninstall' && stagingValue != null)) {
    throw const FormatException('MOD 文件事务记录无效');
  }
  await installationRoot.create(recursive: true);
  final canonicalRoot = await installationRoot.resolveSymbolicLinks();
  final target = p.normalize(p.join(canonicalRoot, modId));
  final staging = p.join(canonicalRoot, '.staging-$transactionId');
  final backup = p.join(canonicalRoot, '.backup-$transactionId');
  final targetPath = targetValue;
  final backupPath = backupValue;
  final stagingPath = operation == 'install' ? stagingValue as String : null;
  if (!p.isAbsolute(targetPath) ||
      !p.isAbsolute(backupPath) ||
      p.normalize(targetPath) != target ||
      p.normalize(backupPath) != backup ||
      (stagingPath != null &&
          (!p.isAbsolute(stagingPath) || p.normalize(stagingPath) != staging))) {
    throw const FormatException('MOD 文件事务路径与账号安装目录不匹配');
  }
  final hadExistingValue = transaction['had_existing_target'];
  if (hadExistingValue != 0 && hadExistingValue != 1) {
    throw const FormatException('MOD 文件事务原目录标记无效');
  }
  final hadExisting = hadExistingValue == 1;
  if (operation == 'uninstall' && !hadExisting) {
    throw const FormatException('卸载事务必须包含原安装目录');
  }

  if (state == 'database_committed') {
    if (operation == 'install' &&
        await FileSystemEntity.type(target, followLinks: false) !=
            FileSystemEntityType.directory) {
      throw const FileSystemException('数据库已提交，但新 MOD 安装目录缺失');
    }
    if (operation == 'uninstall' &&
        await FileSystemEntity.type(target, followLinks: false) !=
            FileSystemEntityType.notFound) {
      throw const FileSystemException('数据库已卸载，但 MOD 目标目录仍存在');
    }
    await _recoverDeleteOrdinaryDirectory(backup);
    await _recoverDeleteOrdinaryDirectory(staging);
    return;
  }

  if (operation == 'install') {
    final backupType = await FileSystemEntity.type(
      backup,
      followLinks: false,
    );
    final targetType = await FileSystemEntity.type(
      target,
      followLinks: false,
    );
    final stagingType = await FileSystemEntity.type(
      staging,
      followLinks: false,
    );
    if (backupType == FileSystemEntityType.directory) {
      if (targetType != FileSystemEntityType.notFound &&
          targetType != FileSystemEntityType.directory) {
        throw const FileSystemException('回滚目标不是普通目录');
      }
      await _recoverDeleteOrdinaryDirectory(target);
      await renameModPackageDirectoryWithRetry(Directory(backup), target);
    } else if (hadExisting) {
      if (targetType != FileSystemEntityType.directory) {
        throw const FileSystemException('原 MOD 安装目录和备份均不存在，无法恢复');
      }
    } else {
      if (stagingType == FileSystemEntityType.directory) {
        if (targetType != FileSystemEntityType.notFound) {
          throw const FileSystemException('首次安装回滚发现未预期的目标目录');
        }
      } else if (targetType == FileSystemEntityType.directory) {
        await _recoverDeleteOrdinaryDirectory(target);
      } else if (targetType != FileSystemEntityType.notFound) {
        throw const FileSystemException('首次安装回滚目标类型异常');
      }
    }
    await _recoverDeleteOrdinaryDirectory(staging);
  } else {
    final backupType = await FileSystemEntity.type(
      backup,
      followLinks: false,
    );
    final targetType = await FileSystemEntity.type(
      target,
      followLinks: false,
    );
    if (backupType == FileSystemEntityType.directory) {
      if (targetType != FileSystemEntityType.notFound) {
        throw const FileSystemException('卸载恢复目标目录已被占用');
      }
      await renameModPackageDirectoryWithRetry(Directory(backup), target);
    } else if (targetType != FileSystemEntityType.directory) {
      throw const FileSystemException('卸载原目录和备份均不存在，无法恢复');
    }
  }
}

Future<void> _recoverDeleteOrdinaryDirectory(String path) async {
  final type = await FileSystemEntity.type(path, followLinks: false);
  if (type == FileSystemEntityType.notFound) return;
  if (type != FileSystemEntityType.directory) {
    throw FileSystemException('事务路径不是普通目录，拒绝删除', path);
  }
  await Directory(path).delete(recursive: true);
}
