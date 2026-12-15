/// Host-domain reward calculation values consumed inside LocalPlanRepository.
///
/// This type deliberately knows nothing about MOD packages, manifests, or
/// handlers. The Reward Rules controller projects validated package data into
/// this bounded host contract; the repository remains the sole owner of
/// reward calculation and SQLite asset-ledger writes.
class RewardCalculationPolicy {
  RewardCalculationPolicy({
    required List<int> taskCompletionCoinByLevel,
    required List<int> taskCompletionExpByLevel,
    required this.habitCheckInCoin,
    required this.habitCheckInExp,
  }) : taskCompletionCoinByLevel =
           List<int>.unmodifiable(taskCompletionCoinByLevel),
       taskCompletionExpByLevel =
           List<int>.unmodifiable(taskCompletionExpByLevel) {
    _validateLevelTable(
      this.taskCompletionCoinByLevel,
      field: 'taskCompletionCoinByLevel',
      maximum: maxCoinPerLevel,
    );
    _validateLevelTable(
      this.taskCompletionExpByLevel,
      field: 'taskCompletionExpByLevel',
      maximum: maxExpPerLevel,
    );
    if (habitCheckInCoin < 0 || habitCheckInCoin > maxHabitCheckInCoin) {
      throw ArgumentError.value(
        habitCheckInCoin,
        'habitCheckInCoin',
        'must be between 0 and $maxHabitCheckInCoin',
      );
    }
    if (habitCheckInExp < 0 || habitCheckInExp > maxHabitCheckInExp) {
      throw ArgumentError.value(
        habitCheckInExp,
        'habitCheckInExp',
        'must be between 0 and $maxHabitCheckInExp',
      );
    }
  }

  static const int levelTableLength = 6;
  static const int maxCoinPerLevel = 250;
  static const int maxExpPerLevel = 2500;
  static const int maxHabitCheckInCoin = 500;
  static const int maxHabitCheckInExp = 5000;

  static const List<int> defaultCoinByLevel = [0, 1, 2, 4, 8, 16];
  static const List<int> defaultExpByLevel = [0, 10, 20, 40, 80, 160];

  factory RewardCalculationPolicy.defaults() => RewardCalculationPolicy(
    taskCompletionCoinByLevel: defaultCoinByLevel,
    taskCompletionExpByLevel: defaultExpByLevel,
    habitCheckInCoin: 2,
    habitCheckInExp: 5,
  );

  final List<int> taskCompletionCoinByLevel;
  final List<int> taskCompletionExpByLevel;
  final int habitCheckInCoin;
  final int habitCheckInExp;

  int taskCoinForLevel(int level) => _levelValue(
    taskCompletionCoinByLevel,
    level,
  );

  int taskExpForLevel(int level) => _levelValue(
    taskCompletionExpByLevel,
    level,
  );

  static int _levelValue(List<int> values, int level) {
    if (level < 1 || level > 5) {
      throw RangeError.range(level, 1, 5, 'level');
    }
    return values[level];
  }

  static void _validateLevelTable(
    List<int> values, {
    required String field,
    required int maximum,
  }) {
    if (values.length != levelTableLength || values.first != 0) {
      throw ArgumentError('$field must contain six values and start with 0');
    }
    for (var index = 0; index < values.length; index++) {
      final value = values[index];
      if (value < 0 || value > maximum) {
        throw ArgumentError(
          '$field[$index] must be between 0 and $maximum',
        );
      }
    }
  }
}

/// Supplies an effective policy for a concrete MOD owner partition.
///
/// Implementations must resolve by the provided owner ID rather than by a
/// globally selected UI account, so background operations cannot use another
/// account's active profile.
abstract interface class RewardCalculationPolicyProvider {
  RewardCalculationPolicy policyForOwner(int ownerId);
}
