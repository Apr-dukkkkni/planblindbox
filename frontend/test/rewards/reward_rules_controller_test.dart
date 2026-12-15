import 'package:flutter_test/flutter_test.dart';
import 'package:plan_blind_box/mod_platform/package/reward_rules_package_payload.dart';
import 'package:plan_blind_box/rewards/reward_rules_controller.dart';

void main() {
  group('RewardRulesController', () {
    late RewardRulesController controller;

    setUp(() {
      controller = RewardRulesController();
    });

    tearDown(() {
      controller.dispose();
    });

    test('uses the existing host reward values when no MOD is active', () {
      expect(controller.activeRules.taskCompletionCoinByLevel, [0, 1, 2, 4, 8, 16]);
      expect(controller.activeRules.taskCompletionExpByLevel, [0, 10, 20, 40, 80, 160]);
      expect(controller.activeRules.habitCheckInCoin, 2);
      expect(controller.activeRules.habitCheckInExp, 5);
      expect(controller.rulesForOwner(41), isNull);
    });

    test('isolates profiles by owner and switches the active owner', () {
      controller.setActiveOwner(41);
      controller.activate(
        ownerId: 41,
        installationId: 'owner-41-reward',
        modId: 'com.example.reward',
        version: '1.0.0',
        payload: _rules(coinLevelOne: 7),
      );
      expect(controller.activeProfile?.ownerId, 41);
      expect(controller.activeRules.taskCompletionCoinByLevel[1], 7);

      controller.setActiveOwner(52);
      expect(controller.activeProfile, isNull);
      expect(controller.activeRules.taskCompletionCoinByLevel[1], 1);
      controller.activate(
        ownerId: 52,
        installationId: 'owner-52-reward',
        modId: 'com.example.reward',
        version: '1.0.0',
        payload: _rules(coinLevelOne: 9),
      );
      expect(controller.activeRules.taskCompletionCoinByLevel[1], 9);

      controller.setActiveOwner(41);
      expect(controller.activeProfile?.installationId, 'owner-41-reward');
      expect(controller.activeRules.taskCompletionCoinByLevel[1], 7);
    });

    test('newest enabled profile wins independent of restore order', () {
      controller.setActiveOwner(41);
      controller.activate(
        ownerId: 41,
        installationId: 'newer-reward',
        modId: 'com.example.newer',
        version: '1.0.0',
        payload: _rules(coinLevelOne: 12),
        updatedAt: '2026-12-01T10:02:00.000Z',
      );
      controller.activate(
        ownerId: 41,
        installationId: 'older-reward',
        modId: 'com.example.older',
        version: '1.0.0',
        payload: _rules(coinLevelOne: 3),
        updatedAt: '2026-12-01T10:01:00.000Z',
      );

      expect(controller.activeProfile?.installationId, 'newer-reward');
      expect(controller.activeRules.taskCompletionCoinByLevel[1], 12);
    });

    test('stale deactivation cannot remove a newer profile', () {
      controller.setActiveOwner(41);
      controller.activate(
        ownerId: 41,
        installationId: 'current-reward',
        modId: 'com.example.reward',
        version: '1.0.0',
        payload: _rules(coinLevelOne: 11),
        updatedAt: '2026-12-01T10:02:00.000Z',
      );

      controller.deactivate(ownerId: 41, installationId: 'old-reward');

      expect(controller.activeProfile?.installationId, 'current-reward');
      expect(controller.activeRules.taskCompletionCoinByLevel[1], 11);
    });

    test('owner cleanup is idempotent and does not affect other accounts', () {
      controller.setActiveOwner(41);
      controller.activate(
        ownerId: 41,
        installationId: 'owner-41-reward',
        modId: 'com.example.reward',
        version: '1.0.0',
        payload: _rules(coinLevelOne: 7),
      );
      controller.activate(
        ownerId: 52,
        installationId: 'owner-52-reward',
        modId: 'com.example.reward',
        version: '1.0.0',
        payload: _rules(coinLevelOne: 9),
      );

      controller.deactivateOwner(41);
      controller.deactivateOwner(41);

      expect(controller.activeProfile, isNull);
      expect(controller.rulesForOwner(41), isNull);
      expect(controller.rulesForOwner(52)?.taskCompletionCoinByLevel[1], 9);
    });

    test('unchanged activation is idempotent', () {
      controller.setActiveOwner(41);
      var notifications = 0;
      controller.addListener(() => notifications++);
      final payload = _rules(coinLevelOne: 8);

      controller.activate(
        ownerId: 41,
        installationId: 'same-installation',
        modId: 'com.example.reward',
        version: '1.0.0',
        payload: payload,
        updatedAt: '2026-12-01T10:00:00.000Z',
      );
      final afterFirstActivation = notifications;
      controller.activate(
        ownerId: 41,
        installationId: 'same-installation',
        modId: 'com.example.reward',
        version: '1.0.0',
        payload: payload,
        updatedAt: '2026-12-01T10:00:00.000Z',
      );

      expect(notifications, afterFirstActivation);
    });
  });
}

RewardRulesPackagePayload _rules({required int coinLevelOne}) =>
    RewardRulesPackagePayload.fromJson({
      'schemaVersion': 1,
      'taskCompletion': {
        'coinByLevel': [0, coinLevelOne, 2, 4, 8, 16],
        'expByLevel': [0, 10, 20, 40, 80, 160],
      },
      'habitCheckIn': {'coin': 2, 'exp': 5},
    });
