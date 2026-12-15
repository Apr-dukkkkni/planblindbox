import '../../rewards/reward_rules_controller.dart';
import '../package/reward_rules_package_payload.dart';
import 'mod_content_consumer.dart';

/// Publishes validated Reward Rules data to the host-owned account controller.
///
/// It never calculates rewards, changes balances, writes SQLite, or receives a
/// database handle. The host reward repository reads the controller through
/// the narrow RewardCalculationPolicyProvider contract.
class RewardRulesConsumer
    implements
        ModContentConsumer,
        ModContentExclusiveConsumer,
        ModContentOwnerScopedConsumer {
  RewardRulesConsumer(this._controller);

  final RewardRulesController _controller;

  @override
  String get handlerKey => 'content:reward_rules';

  @override
  String get exclusivityGroup => 'progression.reward_rules';

  @override
  Future<void> activate(ModContentActivationContext context) async {
    if (context.handlerKey != handlerKey ||
        context.payload is! RewardRulesPackagePayload) {
      throw const FormatException(
        'RewardRulesConsumer 收到不匹配的 Package Handler 或 Payload',
      );
    }

    _controller.activate(
      ownerId: context.ownerId,
      installationId: context.installationId,
      modId: context.modId,
      version: context.version,
      payload: context.payload as RewardRulesPackagePayload,
      updatedAt: context.updatedAt,
    );
  }

  @override
  Future<void> deactivate(ModContentDeactivationContext context) async {
    _controller.deactivate(
      ownerId: context.ownerId,
      installationId: context.installationId,
    );
  }

  @override
  Future<void> deactivateOwner(int ownerId) async {
    _controller.deactivateOwner(ownerId);
  }
}
