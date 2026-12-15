import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../data/today_api.dart';
import '../mod_platform/package/mod_package_services.dart';
import 'mod_registry.dart';

/// Imports legacy JSON manifests and V1 declarative content ZIP packages.
/// V1 packages are installed disabled; each profile declares its own required
/// capabilities before its host-owned Consumer can be activated.
class ModImportFlow {
  static Future<bool> import(
    BuildContext context,
    TodayApi api, {
    required ModPackageServices packageServices,
  }) async {
    final registry = ModRegistry(
      api.repository,
      packageServices: packageServices,
    );
    try {
      final selection = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json', 'zip'],
        withData: true,
        allowMultiple: false,
      );
      if (!context.mounted || selection == null || selection.files.isEmpty) {
        return false;
      }
      final selected = selection.files.single;
      final bytes = selected.bytes;
      if (bytes == null || bytes.isEmpty) {
        throw const FormatException('无法读取 Mod 文件');
      }
      if (selected.extension?.toLowerCase() == 'zip') {
        return await _importV1Package(
          context,
          registry,
          bytes,
          globalModsEnabled: () async =>
              await api.repository.getAppSetting('mods.enabled.v1') != 'false',
        );
      }
      return await _importLegacyJson(context, registry, bytes);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('导入 Mod 失败：$e')));
      }
      return false;
    }
  }

  static Future<bool> _importLegacyJson(
    BuildContext context,
    ModRegistry registry,
    List<int> bytes,
  ) async {
    if (bytes.length > ModRegistry.maxManifestBytes) {
      throw const FormatException('Mod 清单不能超过 64 KB');
    }
    final raw = utf8.decode(bytes, allowMalformed: false);
    final manifest = registry.parseManifest(raw);
    final permissions = (manifest['permissions'] as List).cast<String>();
    final granted = <String>{};
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text('导入 ${manifest['name']}？'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${manifest['id']} · v${manifest['version']}'),
                const SizedBox(height: 8),
                Text(manifest['description'] as String),
                const SizedBox(height: 10),
                const Text('以下权限必须由你主动授权；模板不会自动创建任务。'),
                for (final permission in permissions)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: granted.contains(permission),
                    title: Text(
                      permission == 'tasks.create' ? '创建任务' : permission,
                    ),
                    onChanged: (checked) => update(() {
                      if (checked == true) {
                        granted.add(permission);
                      } else {
                        granted.remove(permission);
                      }
                    }),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('确认导入'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !context.mounted) return false;
    await registry.install(raw, grantedPermissions: granted);
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已安装：${manifest['name']}')));
    }
    return true;
  }

  static Future<bool> _importV1Package(
    BuildContext context,
    ModRegistry registry,
    List<int> bytes, {
    required Future<bool> Function() globalModsEnabled,
  }) async {
    // Native platforms use the dart:io installer; Web uses a fail-closed stub.
    // Platform-specific installation is encapsulated by ModRegistry.
    if (!registry.supportsV1ZipInstall) {
      throw UnsupportedError('当前平台暂不支持安装 ZIP 内容包');
    }

    await registry.recoverV1PackageFileTransactions();
    final importSession = await registry.prepareV1PackageImport(bytes: bytes);
    final preview = importSession.preview;
    await registry.validateV1PackageInstall(preview);
    if (!context.mounted) return false;
    final manifest = preview.manifest;
    final names = Map<String, dynamic>.from(manifest['name'] as Map);
    final displayName = _localizedName(names);
    final publisherId =
        (manifest['publisher'] as Map<String, dynamic>)['id'] as String;
    final permissionObjects = (manifest['permissions'] as List)
        .cast<Map<String, dynamic>>();
    final permissions = permissionObjects
        .map((permission) => permission['capability'] as String)
        .toList(growable: false);
    final requiredCapabilities = <String>{
      ...preview.payload.requiredCapabilitiesToEnable,
      for (final permission in permissionObjects)
        if (permission['required'] == true) permission['capability'] as String,
    }.toList()..sort();
    final activationNotice = requiredCapabilities.isEmpty
        ? '该内容包不申请宿主业务权限。安装后保持禁用，可在 MOD 管理中手动启用。'
        : '安装后保持禁用；启用前必须明确授予所需权限：${requiredCapabilities.join(', ')}。平台管理员审批（如适用）仍然独立生效。';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('安装 $displayName？'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${manifest['id']} · v${manifest['version']}'),
              const SizedBox(height: 8),
              Text('Publisher 声明：$publisherId（尚未验证发布者签名身份）'),
              Text(manifest['description'] as String? ?? ''),
              const SizedBox(height: 12),
              const Text('这是 Manifest V1 声明式内容包。当前只安装并登记内容，不启动 Runtime。'),
              const SizedBox(height: 8),
              Text(
                '声明的权限（本次不会授予）：${permissions.isEmpty ? '无' : permissions.join(', ')}',
              ),
              const SizedBox(height: 8),
              Text(activationNotice),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('仅安装内容包'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return false;

    // Build and validate staging first; no public directory or active consumer
    // is changed until the durable transaction can be started.
    final prepareTransaction = importSession.prepareTransaction;
    if (prepareTransaction == null) {
      throw UnsupportedError('当前 ZIP 导入适配器未提供可恢复文件事务');
    }
    final fileTransaction = await prepareTransaction();
    var journalCreated = false;
    try {
      await registry.beginV1PackageFileTransaction(fileTransaction);
      journalCreated = true;
      await registry.prepareV1PackageReplacement(preview);
      await fileTransaction.commitFiles();
      await registry.markV1PackageFilesCommitted(
        fileTransaction.transactionId,
      );
      final result = fileTransaction.installResult;
      if (result == null) {
        throw StateError('安装文件事务缺少已验证的安装结果');
      }
      await registry.installV1Package(
        package: result.package,
        modId: result.modId,
        version: result.version,
        packageDirectory: result.installDirectoryPath,
        archiveSha256: result.archiveSha256,
        filesystemTransactionId: fileTransaction.transactionId,
      );
      // SQLite and journal state are now committed atomically. Backup cleanup
      // is best-effort; startup recovery will finish it if the process exits.
      try {
        await fileTransaction.finalize();
        await registry.completeV1PackageFileTransaction(
          fileTransaction.transactionId,
        );
      } catch (_) {
        // Keep the database_committed journal for deterministic recovery.
      }
    } catch (_) {
      final state = journalCreated
          ? await registry.v1PackageFileTransactionState(
              fileTransaction.transactionId,
            )
          : null;
      if (state == 'database_committed') {
        // Never roll back files after the installation projection committed.
        try {
          await fileTransaction.finalize();
          await registry.completeV1PackageFileTransaction(
            fileTransaction.transactionId,
          );
        } catch (_) {
          // The durable journal remains for the next startup.
        }
      } else {
        try {
          await fileTransaction.rollback();
          if (journalCreated) {
            await registry.completeV1PackageFileTransaction(
              fileTransaction.transactionId,
            );
          }
        } catch (_) {
          // Preserve a journal if rollback is incomplete; recovery is fail-closed.
        }
        if (await globalModsEnabled()) {
          await registry.restoreEnabledContents();
        }
        rethrow;
      }
    }
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已安装并保持禁用：$displayName')));
    }
    return true;
  }

  static String _localizedName(Map<String, dynamic> names) {
    for (final locale in const ['zh-CN', 'zh-Hans', 'zh', 'en']) {
      final value = names[locale];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    for (final value in names.values) {
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return '未命名 MOD';
  }
}
