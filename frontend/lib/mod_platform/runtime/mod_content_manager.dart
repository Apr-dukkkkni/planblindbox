import '../package/mod_package_models.dart';
import 'mod_content_consumer.dart';
import 'mod_content_consumer_registry.dart';

/// Loads and validates an installed package immediately before dispatching it
/// to its host-owned Content Consumer.
typedef ModInstalledPackageLoader =
    Future<ModValidatedPackage> Function(Map<String, dynamic> installation);

class ModContentManager {
  ModContentManager({
    required this.ownerId,
    required ModContentConsumerRegistry consumerRegistry,
    required ModInstalledPackageLoader loadPackage,
  }) : _consumerRegistry = consumerRegistry,
       _loadPackage = loadPackage;

  final int ownerId;
  final ModContentConsumerRegistry _consumerRegistry;
  final ModInstalledPackageLoader _loadPackage;

  /// Returns false when this valid package profile has no consumer registered
  /// yet. Such packages can remain catalogued/enabled without being activated.
  Future<bool> activateInstallation(Map<String, dynamic> installation) async {
    if (installation['isV1Package'] != true ||
        installation['status'] != 'installed' ||
        installation['enabled'] != true) {
      throw const FormatException('只有已启用的 V1 安装记录可以激活');
    }

    final handlerKey = _handlerKeyForInstallation(installation);
    if (handlerKey == null) {
      throw const FormatException('V1 安装记录缺少 Package Handler Key');
    }
    final consumer = _consumerRegistry.resolveOrNull(handlerKey);
    if (consumer == null) return false;

    final package = await _loadPackage(installation);
    _validateProjection(installation, package, handlerKey);
    _requireEnableCapabilities(installation, package);

    final context = ModContentActivationContext(
      ownerId: ownerId,
      installation: installation,
      package: package,
    );
    try {
      await consumer.activate(context);
    } catch (_) {
      // A partially applied consumer must not remain visible after failure.
      try {
        await consumer.deactivate(
          ModContentDeactivationContext(
            ownerId: ownerId,
            installation: installation,
          ),
        );
      } catch (_) {
        // Preserve the activation error; the host restore report records it.
      }
      rethrow;
    }
    return true;
  }

  /// Deactivation is intentionally possible without trusting package files.
  /// Every consumer receives the request so stale projections are also cleared.
  Future<void> deactivateInstallation(Map<String, dynamic> installation) =>
      _consumerRegistry.deactivateInstallation(
        ModContentDeactivationContext(
          ownerId: ownerId,
          installation: installation,
        ),
      );

  /// Clears all owner-scoped projections without loading package files.
  Future<void> deactivateOwner() => _consumerRegistry.deactivateOwner(ownerId);

  String? _handlerKeyForInstallation(Map<String, dynamic> installation) {
    final stored = installation['packageHandlerKey'];
    if (stored != null) {
      if (stored is String && stored.isNotEmpty) return stored;
      throw const FormatException('V1 安装记录的 Package Handler Key 格式无效');
    }

    // Compatibility for early V1 installation projections that predate the
    // generic packageHandlerKey field.
    final contentKind = installation['contentKind'];
    if (contentKind is String && contentKind.isNotEmpty) {
      return 'content:$contentKind';
    }
    final runtime = installation['runtime'];
    if (runtime is Map && runtime['type'] is String) {
      return 'app:${runtime['type']}';
    }
    return null;
  }

  void _validateProjection(
    Map<String, dynamic> installation,
    ModValidatedPackage package,
    String handlerKey,
  ) {
    final publisher = package.manifest['publisher'];
    final publisherId = publisher is Map ? publisher['id'] : null;
    final storedHandlerKey = installation['packageHandlerKey'];
    if (package.handlerKey != handlerKey ||
        (storedHandlerKey is String &&
            storedHandlerKey != package.handlerKey) ||
        package.manifest['id'] != installation['installedModId'] ||
        package.manifest['version'] != installation['installedVersion'] ||
        publisherId != installation['publisherId']) {
      throw const FormatException('Package 与宿主安装记录不匹配，拒绝激活');
    }
  }

  void _requireEnableCapabilities(
    Map<String, dynamic> installation,
    ModValidatedPackage package,
  ) {
    final required = <String>{...package.payload.requiredCapabilitiesToEnable};
    final permissions = package.manifest['permissions'];
    if (permissions is List) {
      for (final permission in permissions) {
        if (permission is Map &&
            permission['required'] == true &&
            permission['capability'] is String) {
          required.add(permission['capability'] as String);
        }
      }
    }
    final grants = (installation['grantedPermissions'] as List? ?? const [])
        .whereType<String>()
        .toSet();
    final missing = required.difference(grants);
    if (missing.isNotEmpty) {
      final names = missing.toList()..sort();
      throw StateError('激活 MOD 前缺少用户授权：$names');
    }
  }
}

class ModContentRestoreReport {
  const ModContentRestoreReport({
    this.activatedModIds = const [],
    this.unhandledModIds = const [],
    this.failures = const {},
  });

  final List<String> activatedModIds;
  final List<String> unhandledModIds;
  final Map<String, String> failures;
}
