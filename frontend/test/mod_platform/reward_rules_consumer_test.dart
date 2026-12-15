import 'package:flutter_test/flutter_test.dart';
import 'package:plan_blind_box/mod_platform/mod_platform_services.dart';
import 'package:plan_blind_box/mod_platform/package/mod_package_models.dart';
import 'package:plan_blind_box/mod_platform/package/reward_rules_package_payload.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_consumer.dart';
import 'package:plan_blind_box/mod_platform/runtime/mod_content_manager.dart';
import 'package:plan_blind_box/mod_platform/runtime/reward_rules_consumer.dart';
import 'package:plan_blind_box/rewards/reward_rules_controller.dart';

void main() {
  group('RewardRulesConsumer', () {
    late RewardRulesController controller;
    late RewardRulesConsumer consumer;

    setUp(() {
      controller = RewardRulesController();
      consumer = RewardRulesConsumer(controller);
    });

    tearDown(() {
      controller.dispose();
    });

    test('publishes validated rules through the generic content manager', () async {
      final services = ModPlatformServices.standard(
        rewardRulesController: controller,
      );
      controller.setActiveOwner(41);
      final package = _validatedPackage();
      final installation = _installation(
        ownerId: 41,
        installationId: 'reward-install-1',
        updatedAt: '2026-12-01T10:00:00.000Z',
      );
      final manager = ModContentManager(
        ownerId: 41,
        consumerRegistry: services.consumerRegistry,
        loadPackage: (_) async => package,
      );

      expect(services.handlerRegistry.registeredKeys, contains('content:reward_rules'));
      expect(services.consumerRegistry.resolveOrNull('content:reward_rules'), isA<RewardRulesConsumer>());
      expect(
        services.consumerRegistry.exclusivityGroupForHandlerKey('content:reward_rules'),
        'progression.reward_rules',
      );
      expect(await manager.activateInstallation(installation), isTrue);
      expect(controller.activeProfile?.ownerId, 41);
      expect(controller.activeProfile?.installationId, 'reward-install-1');
      expect(controller.activeRules.taskCompletionCoinByLevel[1], 7);
      expect(controller.activeRules.habitCheckInExp, 13);

      await manager.deactivateInstallation(installation);
      expect(controller.activeProfile, isNull);
      expect(controller.activeRules.taskCompletionCoinByLevel[1], 1);
    });

    test('owner-scoped cleanup removes only that owner contribution', () async {
      await consumer.activate(_activationContext(ownerId: 41, installationId: 'owner-41'));
      await consumer.activate(_activationContext(ownerId: 52, installationId: 'owner-52'));

      await consumer.deactivateOwner(41);

      expect(controller.rulesForOwner(41), isNull);
      expect(controller.rulesForOwner(52)?.taskCompletionCoinByLevel[1], 7);
      await consumer.deactivateOwner(41);
    });

    test('rejects mismatched handler key and payload type', () async {
      final wrongHandler = ModValidatedPackage(
        manifest: _manifest(),
        fileDigests: const {},
        payload: _payload(),
        handlerKey: 'content:theme',
      );
      final context = ModContentActivationContext(
        ownerId: 41,
        installation: _installation(ownerId: 41, installationId: 'wrong-handler'),
        package: wrongHandler,
      );

      await expectLater(consumer.activate(context), throwsA(isA<FormatException>()));
      expect(controller.rulesForOwner(41), isNull);
    });

    test('rejects a non-Reward-Rules payload under the Reward Rules key', () async {
      final wrongPayload = ModValidatedPackage(
        manifest: _manifest(),
        fileDigests: const {},
        payload: _NonRewardPayload(),
        handlerKey: 'content:reward_rules',
      );
      final context = ModContentActivationContext(
        ownerId: 41,
        installation: _installation(ownerId: 41, installationId: 'wrong-payload'),
        package: wrongPayload,
      );

      await expectLater(consumer.activate(context), throwsA(isA<FormatException>()));
      expect(controller.rulesForOwner(41), isNull);
    });

    test('service composition registers consumer only when controller supplied', () {
      final withoutController = ModPlatformServices.standard();
      expect(
        withoutController.consumerRegistry.resolveOrNull('content:reward_rules'),
        isNull,
      );

      final withController = ModPlatformServices.standard(
        rewardRulesController: controller,
      );
      expect(
        withController.consumerRegistry.resolveOrNull('content:reward_rules'),
        isA<RewardRulesConsumer>(),
      );
    });
  });
}

ModValidatedPackage _validatedPackage() => ModValidatedPackage(
  manifest: _manifest(),
  fileDigests: const {},
  payload: _payload(),
  handlerKey: 'content:reward_rules',
);

Map<String, dynamic> _manifest() => {
  'id': 'com.example.rewardrules',
  'version': '1.0.0',
  'publisher': {'id': 'com.example.publisher'},
};

RewardRulesPackagePayload _payload() =>
    RewardRulesPackagePayload.fromJson({
      'schemaVersion': 1,
      'taskCompletion': {
        'coinByLevel': [0, 7, 2, 4, 8, 16],
        'expByLevel': [0, 10, 20, 40, 80, 160],
      },
      'habitCheckIn': {'coin': 6, 'exp': 13},
    });

Map<String, dynamic> _installation({
  required int ownerId,
  required String installationId,
  String updatedAt = '2026-12-01T10:00:00.000Z',
}) => {
  'ownerId': ownerId,
  'isV1Package': true,
  'status': 'installed',
  'enabled': true,
  'installationId': installationId,
  'installedModId': 'com.example.rewardrules',
  'installedVersion': '1.0.0',
  'packageHandlerKey': 'content:reward_rules',
  'publisherId': 'com.example.publisher',
  'updatedAt': updatedAt,
  'grantedPermissions': const <String>[],
};

ModContentActivationContext _activationContext({
  required int ownerId,
  required String installationId,
}) => ModContentActivationContext(
  ownerId: ownerId,
  installation: _installation(
    ownerId: ownerId,
    installationId: installationId,
  ),
  package: _validatedPackage(),
);

class _NonRewardPayload extends ModPackagePayload {
  @override
  Map<String, dynamic> toJson() => const <String, dynamic>{};
}
