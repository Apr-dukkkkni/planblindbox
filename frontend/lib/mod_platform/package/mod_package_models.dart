/// Limits shared by all PlanBlindBox package profiles.
/// ZIP-level limits must also be enforced while streaming/decompressing entries.
class ModPackageLimits {
  ModPackageLimits._();

  static const int maxArchiveBytes = 50 * 1024 * 1024;
  static const int maxExpandedBytes = 100 * 1024 * 1024;
  static const int maxFileBytes = 20 * 1024 * 1024;
  static const int maxFiles = 256;
  static const int maxManifestBytes = 64 * 1024;
  static const int maxIntegrityBytes = 64 * 1024;
  static const int maxTaskTemplates = 20;
}

/// Base type for validated, data-only payloads produced by package handlers.
/// Payloads are serialized into the host-owned installation projection; they
/// never contain executable Dart objects or third-party code.
abstract class ModPackagePayload {
  Map<String, dynamic> toJson();

  /// Additional grants that must exist before this package can be enabled.
  /// Manifest permissions marked `required: true` are enforced separately.
  Set<String> get requiredCapabilitiesToEnable => const <String>{};
}

class ModTaskTemplateDocument extends ModPackagePayload {
  ModTaskTemplateDocument({required List<Map<String, dynamic>> templates})
    : templates = List<Map<String, dynamic>>.unmodifiable(
        templates.map((item) => Map<String, dynamic>.unmodifiable(item)),
      );

  final List<Map<String, dynamic>> templates;

  @override
  Set<String> get requiredCapabilitiesToEnable => const {'host.tasks.create'};

  @override
  Map<String, dynamic> toJson() => {
    'schemaVersion': 1,
    'templates': [
      for (final template in templates) Map<String, dynamic>.from(template),
    ],
  };
}

ModPackagePayload _resolvePayload(
  ModPackagePayload? payload,
  ModTaskTemplateDocument? taskTemplates,
) {
  final resolved = payload ?? taskTemplates;
  if (resolved == null) {
    throw ArgumentError('Either payload or taskTemplates must be provided.');
  }
  return resolved;
}

/// A package after common archive checks and its registered handler validation.
class ModValidatedPackage {
  ModValidatedPackage({
    required this.manifest,
    required this.fileDigests,
    ModPackagePayload? payload,
    ModTaskTemplateDocument? taskTemplates,
    String? handlerKey,
  }) : payload = _resolvePayload(payload, taskTemplates),
       handlerKey = handlerKey ?? 'content:task_template';

  final Map<String, dynamic> manifest;
  final ModPackagePayload payload;
  final String handlerKey;
  final Map<String, String> fileDigests;

  /// Compatibility accessor for the existing task-template Runtime.
  /// Other package profiles must consume [payload] through their own handler.
  ModTaskTemplateDocument get taskTemplates {
    final value = payload;
    if (value is! ModTaskTemplateDocument) {
      throw StateError('当前 MOD Package Payload 不是 task_template');
    }
    return value;
  }
}

/// Platform-neutral result returned after a validated package is committed.
class ModPackageInstallResult {
  const ModPackageInstallResult({
    required this.modId,
    required this.version,
    required this.installDirectoryPath,
    required this.archiveSha256,
    required this.package,
  });

  final String modId;
  final String version;
  final String installDirectoryPath;
  final String archiveSha256;
  final ModValidatedPackage package;
}

/// A recoverable filesystem half of a package install or uninstall.
///
/// The host persists [transactionId] and the paths in SQLite before calling
/// [commitFiles]. It then commits the matching installation row and marks the
/// journal database-committed in one SQLite transaction. [rollback] is used
/// before that database commit; [finalize] removes quarantined backup files
/// after it.
class ModPackageFileTransaction {
  ModPackageFileTransaction({
    required this.transactionId,
    required this.modId,
    required this.operation,
    required this.targetPath,
    required this.backupPath,
    required this.hadExistingTarget,
    this.stagingPath,
    this.installResult,
    required Future<void> Function() commitFiles,
    required Future<void> Function() rollback,
    required Future<void> Function() finalize,
  }) : _commitFiles = commitFiles,
       _rollback = rollback,
       _finalize = finalize;

  final String transactionId;
  final String modId;
  final String operation;
  final String targetPath;
  final String? stagingPath;
  final String backupPath;
  final bool hadExistingTarget;
  final ModPackageInstallResult? installResult;
  final Future<void> Function() _commitFiles;
  final Future<void> Function() _rollback;
  final Future<void> Function() _finalize;

  Future<void> commitFiles() => _commitFiles();
  Future<void> rollback() => _rollback();
  Future<void> finalize() => _finalize();
}

/// Preview plus deferred commit used by the platform-specific import adapter.
/// Production host flows use [prepareTransaction] so SQLite can journal the
/// filesystem operation before it replaces an installed package. [install] is
/// retained as a convenience API for low-level installer callers.
class ModPackageImportSession {
  const ModPackageImportSession({
    required this.preview,
    required this.install,
    this.prepareTransaction,
  });

  final ModValidatedPackage preview;
  final Future<ModPackageInstallResult> Function() install;
  final Future<ModPackageFileTransaction> Function()? prepareTransaction;
}
