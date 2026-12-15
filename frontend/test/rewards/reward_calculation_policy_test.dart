import 'package:flutter_test/flutter_test.dart';
import 'package:plan_blind_box/mod_platform/package/reward_rules_package_payload.dart';
import 'package:plan_blind_box/rewards/reward_calculation_policy.dart';

void main() {
  group('RewardCalculationPolicy', () {
    test('host defaults preserve the pre-MOD reward values', () {
      final policy = RewardCalculationPolicy.defaults();
      expect(policy.taskCompletionCoinByLevel, [0, 1, 2, 4, 8, 16]);
      expect(policy.taskCompletionExpByLevel, [0, 10, 20, 40, 80, 160]);
      expect(policy.habitCheckInCoin, 2);
      expect(policy.habitCheckInExp, 5);

      final packageDefaults = RewardRulesPackagePayload.defaults();
      expect(
        policy.taskCompletionCoinByLevel,
        packageDefaults.taskCompletionCoinByLevel,
      );
      expect(
        policy.taskCompletionExpByLevel,
        packageDefaults.taskCompletionExpByLevel,
      );
      expect(policy.habitCheckInCoin, packageDefaults.habitCheckInCoin);
      expect(policy.habitCheckInExp, packageDefaults.habitCheckInExp);
    });

    test('copies tables and prevents mutation through the source list', () {
      final coins = [0, 3, 6, 9, 12, 15];
      final policy = RewardCalculationPolicy(
        taskCompletionCoinByLevel: coins,
        taskCompletionExpByLevel: const [0, 30, 60, 90, 120, 150],
        habitCheckInCoin: 4,
        habitCheckInExp: 8,
      );
      coins[1] = 99;
      expect(policy.taskCoinForLevel(1), 3);
      expect(
        () => policy.taskCompletionCoinByLevel[1] = 88,
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('rejects invalid tables and values outside host limits', () {
      expect(
        () => RewardCalculationPolicy(
          taskCompletionCoinByLevel: const [0, 1],
          taskCompletionExpByLevel: const [0, 10, 20, 40, 80, 160],
          habitCheckInCoin: 2,
          habitCheckInExp: 5,
        ),
        throwsArgumentError,
      );
      expect(
        () => RewardCalculationPolicy(
          taskCompletionCoinByLevel: const [0, 251, 2, 4, 8, 16],
          taskCompletionExpByLevel: const [0, 10, 20, 40, 80, 160],
          habitCheckInCoin: 2,
          habitCheckInExp: 5,
        ),
        throwsArgumentError,
      );
      expect(
        () => RewardCalculationPolicy(
          taskCompletionCoinByLevel: const [0, 1, 2, 4, 8, 16],
          taskCompletionExpByLevel: const [0, 10, 20, 40, 80, 160],
          habitCheckInCoin: 501,
          habitCheckInExp: 5,
        ),
        throwsArgumentError,
      );
    });

    test('level lookup accepts only business levels one through five', () {
      final policy = RewardCalculationPolicy.defaults();
      expect(() => policy.taskCoinForLevel(0), throwsRangeError);
      expect(() => policy.taskExpForLevel(6), throwsRangeError);
    });
  });
}
