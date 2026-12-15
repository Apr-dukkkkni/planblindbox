import '../package/mod_package_models.dart';

const _consumerVisibleInstallationFields = <String>{
  'enabled',
  'effectiveProfile',
  'installationId',
  'installedModId',
  'installedVersion',
  'name',
  'packageHandlerKey',
  'publisherId',
  'status',
  'updatedAt',
};

Map<String, dynamic> _consumerSafeInstallation(
  Map<String, dynamic> installation,
) => Map<String, dynamic>.unmodifiable({
  for (final key in _consumerVisibleInstallationFields)
    if (installation.containsKey(key)) key: installation[key],
});

/// Context supplied to a host-owned consumer after the installed package has
/// been reloaded from disk and passed Manifest, digest and profile validation.
///
/// Consumers receive only an allowlisted installation projection and a
/// data-only Payload. They never receive ZIP bytes, package paths, file digests,
/// a database handle, or a permission-granting API.
class ModContentActivationContext {
  ModContentActivationContext({
    required this.ownerId,
    required Map<String, dynamic> installation,
    required ModValidatedPackage package,
  }) : installation = _consumerSafeInstallation(installation),
       manifest = Map<String, dynamic>.unmodifiable(package.manifest),
       handlerKey = package.handlerKey,
       payload = package.payload;

  final int ownerId;
  final Map<String, dynamic> installation;
  final Map<String, dynamic> manifest;
  final String handlerKey;
  final ModPackagePayload payload;

  String get installationId => _requiredString('installationId');
  String get modId => _requiredString('installedModId');
  String get version => _requiredString('installedVersion');

  /// Host-generated installation timestamp used for deterministic consumer
  /// precedence. It is optional for compatibility with early V1 projections.
  String? get updatedAt {
    final value = installation['updatedAt'];
    return value is String ? value : null;
  }

  String _requiredString(String key) {
    final value = installation[key];
    if (value is! String || value.isEmpty) {
      throw FormatException('MOD 安装记录缺少 $key');
    }
    return value;
  }
}

/// Minimal identity context used to undo a previous activation. Deactivation
/// deliberately does not need to trust or reload the package payload.
class ModContentDeactivationContext {
  ModContentDeactivationContext({
    required this.ownerId,
    required Map<String, dynamic> installation,
  }) : installation = _consumerSafeInstallation(installation);

  final int ownerId;
  final Map<String, dynamic> installation;

  String get installationId {
    final value = installation['installationId'];
    if (value is! String || value.isEmpty) {
      throw const FormatException('MOD 安装实例 ID 无效');
    }
    return value;
  }
}

/// Host-owned adapter that makes one validated package profile effective.
///
/// Implementations must be idempotent: activating the same installation and
/// version more than once must not duplicate effects, and deactivation must be
/// safe when the installation was not active. A consumer must ignore an
/// installation owned by another handler key.
abstract interface class ModContentConsumer {
  /// Matches the package handler key, e.g. `content:task_template`.
  String get handlerKey;

  Future<void> activate(ModContentActivationContext context);

  Future<void> deactivate(ModContentDeactivationContext context);
}

/// Optional lifecycle hook for consumers that maintain owner-scoped state.
/// Implementations must clear all contributions for this owner, including
/// projections with no remaining installation record. The operation must be
/// idempotent and must not affect other owners or persist enable/grant changes.
abstract interface class ModContentOwnerScopedConsumer {
  Future<void> deactivateOwner(int ownerId);
}

/// Optional policy implemented by consumers whose profiles are mutually
/// exclusive within one account. The registry uses this host-owned policy to
/// prevent two installations in the same group from remaining enabled.
abstract interface class ModContentExclusiveConsumer {
  /// Stable group key, e.g. `appearance.theme`.
  String get exclusivityGroup;
}
