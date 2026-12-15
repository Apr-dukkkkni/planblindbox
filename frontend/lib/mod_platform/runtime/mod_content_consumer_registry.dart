import 'mod_content_consumer.dart';

String? _exclusivityGroupOf(ModContentConsumer? consumer) => switch (consumer) {
  ModContentExclusiveConsumer exclusiveConsumer =>
    exclusiveConsumer.exclusivityGroup,
  _ => null,
};

/// Generic immutable dispatch table for host-owned content consumers.
///
/// The registry has no built-in consumer defaults. Concrete consumers are
/// registered by the host composition root for the current application build.
class ModContentConsumerRegistry {
  ModContentConsumerRegistry({
    required Iterable<ModContentConsumer> consumers,
  }) {
    final registered = <String, ModContentConsumer>{};
    for (final consumer in consumers) {
      final key = consumer.handlerKey;
      if (key.trim().isEmpty) {
        throw ArgumentError.value(key, 'consumer.handlerKey', '不能为空');
      }
      if (registered.containsKey(key)) {
        throw ArgumentError('重复注册 MOD Content Consumer：$key');
      }
      final exclusivityGroup = _exclusivityGroupOf(consumer);
      if (exclusivityGroup != null && exclusivityGroup.trim().isEmpty) {
        throw ArgumentError.value(
          exclusivityGroup,
          'consumer.exclusivityGroup',
          '不能为空',
        );
      }
      registered[key] = consumer;
    }
    _consumers = Map<String, ModContentConsumer>.unmodifiable(registered);
  }

  late final Map<String, ModContentConsumer> _consumers;

  Set<String> get registeredKeys => _consumers.keys.toSet();

  ModContentConsumer? resolveOrNull(String handlerKey) =>
      _consumers[handlerKey];

  /// Returns the optional account-scoped exclusivity group for a profile.
  String? exclusivityGroupForHandlerKey(String handlerKey) =>
      _exclusivityGroupOf(_consumers[handlerKey]);

  /// Clears owner-scoped projections even when installation rows are absent.
  /// Consumers without the optional hook retain per-installation cleanup.
  /// Attempt every scoped consumer before reporting a failure to the caller.
  Future<void> deactivateOwner(int ownerId) async {
    Object? firstError;
    for (final consumer in _consumers.values) {
      if (consumer case ModContentOwnerScopedConsumer scopedConsumer) {
        try {
          await scopedConsumer.deactivateOwner(ownerId);
        } catch (error) {
          firstError ??= error;
        }
      }
    }
    if (firstError != null) {
      throw StateError('一个或多个 MOD Consumer 账号级停用失败：$firstError');
    }
  }

  /// Deactivates through every registered consumer. This also cleans up stale
  /// host projections if a stored handler key was changed or removed.
  Future<void> deactivateInstallation(
    ModContentDeactivationContext context,
  ) async {
    Object? firstError;
    for (final consumer in _consumers.values) {
      try {
        await consumer.deactivate(context);
      } catch (error) {
        firstError ??= error;
      }
    }
    if (firstError != null) {
      throw StateError('一个或多个 MOD Consumer 停用失败：$firstError');
    }
  }
}
