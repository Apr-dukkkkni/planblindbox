import 'mod_package_models.dart';

/// Immutable, data-only Reward Rules Profile V1 payload.
///
/// The payload contains bounded lookup tables only. It cannot express formulas,
/// scripts, conditions, database operations, or executable code. The host keeps
/// ownership of reward calculation, asset mutation, and ledger transactions.
class RewardRulesPackagePayload extends ModPackagePayload {
  RewardRulesPackagePayload._({
    required List<int> coinByLevel,
    required List<int> expByLevel,
    required this.habitCheckInCoin,
    required this.habitCheckInExp,
  }) : taskCompletionCoinByLevel = List<int>.unmodifiable(coinByLevel),
       taskCompletionExpByLevel = List<int>.unmodifiable(expByLevel);

  static const int currentSchemaVersion = 1;

  /// Existing host defaults, retained when no Reward Rules MOD is active.
  static const List<int> defaultCoinByLevel = <int>[0, 1, 2, 4, 8, 16];
  static const List<int> defaultExpByLevel = <int>[0, 10, 20, 40, 80, 160];
  static const int defaultHabitCheckInCoin = 2;
  static const int defaultHabitCheckInExp = 5;

  /// Each task dimension contributes at most 250 coins / 2,500 EXP. A task
  /// completion combines importance and difficulty, so the host-enforced
  /// per-event maximum is 500 coins / 5,000 EXP.
  static const int maxCoinPerLevel = 250;
  static const int maxExpPerLevel = 2500;
  static const int maxHabitCheckInCoin = 500;
  static const int maxHabitCheckInExp = 5000;

  /// Index zero is reserved and must remain zero; business levels are 1..5.
  static const int levelTableLength = 6;

  /// Host defaults preserve the reward values that predate Reward Rules MODs.
  factory RewardRulesPackagePayload.defaults() =>
      RewardRulesPackagePayload._(
        coinByLevel: defaultCoinByLevel,
        expByLevel: defaultExpByLevel,
        habitCheckInCoin: defaultHabitCheckInCoin,
        habitCheckInExp: defaultHabitCheckInExp,
      );

  final List<int> taskCompletionCoinByLevel;
  final List<int> taskCompletionExpByLevel;
  final int habitCheckInCoin;
  final int habitCheckInExp;

  factory RewardRulesPackagePayload.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        !_hasExactKeys(value, const {
          'schemaVersion',
          'taskCompletion',
          'habitCheckIn',
        })) {
      throw const FormatException(
        '奖励规则文档必须且只能包含 schemaVersion、taskCompletion 和 habitCheckIn',
      );
    }

    final schemaVersion = value['schemaVersion'];
    if (schemaVersion is! int || schemaVersion != currentSchemaVersion) {
      throw const FormatException('奖励规则 schemaVersion 必须为整数 1');
    }

    final taskCompletion = value['taskCompletion'];
    if (taskCompletion is! Map<String, dynamic> ||
        !_hasExactKeys(taskCompletion, const {
          'coinByLevel',
          'expByLevel',
        })) {
      throw const FormatException(
        'taskCompletion 必须且只能包含 coinByLevel 和 expByLevel',
      );
    }

    final habitCheckIn = value['habitCheckIn'];
    if (habitCheckIn is! Map<String, dynamic> ||
        !_hasExactKeys(habitCheckIn, const {'coin', 'exp'})) {
      throw const FormatException('habitCheckIn 必须且只能包含 coin 和 exp');
    }

    final coinByLevel = _readLevelTable(
      taskCompletion['coinByLevel'],
      field: 'taskCompletion.coinByLevel',
      maximum: maxCoinPerLevel,
    );
    final expByLevel = _readLevelTable(
      taskCompletion['expByLevel'],
      field: 'taskCompletion.expByLevel',
      maximum: maxExpPerLevel,
    );

    final habitCoin = _readBoundedInt(
      habitCheckIn['coin'],
      field: 'habitCheckIn.coin',
      minimum: 0,
      maximum: maxHabitCheckInCoin,
    );
    final habitExp = _readBoundedInt(
      habitCheckIn['exp'],
      field: 'habitCheckIn.exp',
      minimum: 0,
      maximum: maxHabitCheckInExp,
    );

    return RewardRulesPackagePayload._(
      coinByLevel: coinByLevel,
      expByLevel: expByLevel,
      habitCheckInCoin: habitCoin,
      habitCheckInExp: habitExp,
    );
  }

  static List<int> _readLevelTable(
    Object? value, {
    required String field,
    required int maximum,
  }) {
    if (value is! List || value.length != levelTableLength) {
      throw FormatException('$field 必须是长度为 $levelTableLength 的整数数组');
    }

    final result = <int>[];
    for (var index = 0; index < value.length; index++) {
      result.add(
        _readBoundedInt(
          value[index],
          field: '$field[$index]',
          minimum: 0,
          maximum: maximum,
        ),
      );
    }
    if (result.first != 0) {
      throw FormatException('$field[0] 必须为 0，等级从 1 开始');
    }
    return List<int>.unmodifiable(result);
  }

  static int _readBoundedInt(
    Object? value, {
    required String field,
    required int minimum,
    required int maximum,
  }) {
    if (value is! int || value < minimum || value > maximum) {
      throw FormatException('$field 必须是 $minimum～$maximum 范围内的整数');
    }
    return value;
  }

  static bool _hasExactKeys(Map<String, dynamic> value, Set<String> expected) {
    return value.length == expected.length &&
        value.keys.toSet().containsAll(expected);
  }

  @override
  Set<String> get requiredCapabilitiesToEnable => const <String>{};

  @override
  Map<String, dynamic> toJson() => Map<String, dynamic>.unmodifiable({
    'schemaVersion': currentSchemaVersion,
    'taskCompletion': Map<String, dynamic>.unmodifiable({
      'coinByLevel': List<int>.of(taskCompletionCoinByLevel),
      'expByLevel': List<int>.of(taskCompletionExpByLevel),
    }),
    'habitCheckIn': Map<String, dynamic>.unmodifiable({
      'coin': habitCheckInCoin,
      'exp': habitCheckInExp,
    }),
  });
}
