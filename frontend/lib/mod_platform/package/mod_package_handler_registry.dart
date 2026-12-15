import 'mod_package_handler.dart';

/// Generic immutable dispatch table for package profile handlers.
///
/// This registry deliberately knows no built-in MOD business types. The host
/// composition root supplies the handlers supported by the current app build.
class ModPackageHandlerRegistry {
  ModPackageHandlerRegistry({required Iterable<ModPackageHandler> handlers}) {
    final registered = <String, ModPackageHandler>{};
    for (final handler in handlers) {
      final key = handler.key;
      if (key.trim().isEmpty) {
        throw ArgumentError.value(key, 'handler.key', '不能为空');
      }
      if (registered.containsKey(key)) {
        throw ArgumentError('重复注册 MOD Package Handler：$key');
      }
      registered[key] = handler;
    }
    _handlers = Map<String, ModPackageHandler>.unmodifiable(registered);
  }

  late final Map<String, ModPackageHandler> _handlers;

  Set<String> get registeredKeys => _handlers.keys.toSet();

  static String keyForManifest(Map<String, dynamic> manifest) {
    final type = manifest['type'];
    if (type == 'content') {
      final contentKind = manifest['contentKind'];
      if (contentKind is String && contentKind.isNotEmpty) {
        return 'content:$contentKind';
      }
    }
    if (type == 'app') {
      final runtime = manifest['runtime'];
      if (runtime is Map && runtime['type'] is String) {
        return 'app:${runtime['type']}';
      }
    }
    throw const FormatException('无法根据 Manifest 确定 MOD Package Handler');
  }

  ModPackageHandler resolve(Map<String, dynamic> manifest) {
    final key = keyForManifest(manifest);
    final handler = _handlers[key];
    if (handler == null) {
      throw FormatException('当前尚未注册 MOD Package Handler：$key');
    }
    return handler;
  }
}
