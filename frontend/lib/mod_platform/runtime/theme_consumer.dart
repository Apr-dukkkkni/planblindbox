import '../../theme/theme_controller.dart';
import '../package/theme_package_payload.dart';
import 'mod_content_consumer.dart';

/// Host-owned adapter that publishes a validated Theme Profile to the
/// account-scoped ThemeController. It never executes package code or changes
/// Flutter widgets directly.
class ThemeConsumer
    implements
        ModContentConsumer,
        ModContentExclusiveConsumer,
        ModContentOwnerScopedConsumer {
  ThemeConsumer(this._controller);

  final ThemeController _controller;

  @override
  String get handlerKey => 'content:theme';

  @override
  String get exclusivityGroup => 'appearance.theme';

  @override
  Future<void> activate(ModContentActivationContext context) async {
    if (context.handlerKey != handlerKey ||
        context.payload is! ThemePackagePayload) {
      throw const FormatException(
        'ThemeConsumer 收到不匹配的 Package Handler 或 Payload',
      );
    }

    final payload = context.payload as ThemePackagePayload;
    _controller.activate(
      ownerId: context.ownerId,
      installationId: context.installationId,
      modId: context.modId,
      version: context.version,
      tokens: payload.tokens,
      updatedAt: context.updatedAt,
    );
  }

  @override
  Future<void> deactivateOwner(int ownerId) async {
    _controller.deactivateOwner(ownerId);
  }

  @override
  Future<void> deactivate(ModContentDeactivationContext context) async {
    _controller.deactivate(
      ownerId: context.ownerId,
      installationId: context.installationId,
    );
  }
}
