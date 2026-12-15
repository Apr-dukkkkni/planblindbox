import '../runtime/mod_content_consumer_registry.dart';
import 'mod_package_handler_registry.dart';
import 'mod_package_validator.dart';

/// Generic package services shared by import, reload and content lifecycle paths.
///
/// This object contains only the already-composed dispatch registries and the
/// validator derived from them. Host-specific runtime projections belong to the
/// host composition layer, not to Package Core.
class ModPackageServices {
  ModPackageServices({
    required this.handlerRegistry,
    required this.consumerRegistry,
  }) : validator = ModPackageValidator(handlerRegistry: handlerRegistry) {
    final missingHandlers = consumerRegistry.registeredKeys.difference(
      handlerRegistry.registeredKeys,
    );
    if (missingHandlers.isNotEmpty) {
      final keys = missingHandlers.toList()..sort();
      throw ArgumentError('MOD Consumer 缺少对应 Package Handler：$keys');
    }
  }

  /// Registry containing the host-composed package handlers.
  final ModPackageHandlerRegistry handlerRegistry;

  /// Registry containing the host-composed consumers.
  final ModContentConsumerRegistry consumerRegistry;

  /// Validator shared by package installation and directory loading.
  final ModPackageValidator validator;
}
