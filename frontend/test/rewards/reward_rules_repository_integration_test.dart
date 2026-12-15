import 'package:flutter_test/flutter_test.dart';
import 'package:plan_blind_box/data/local/local_database.dart';
import 'package:plan_blind_box/data/local/local_plan_repository.dart';
import 'package:plan_blind_box/data/today_api.dart';
import 'package:plan_blind_box/models/today_models.dart';
import 'package:plan_blind_box/mod_platform/package/reward_rules_package_payload.dart';
import 'package:plan_blind_box/rewards/reward_calculation_policy.dart';
import 'package:plan_blind_box/rewards/reward_rules_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late LocalDatabase database;
  late RewardRulesController controller;
  late TodayApi guestApi;
  late TodayApi signedInApi;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    database = LocalDatabase.forTesting(factory: databaseFactoryFfi);
    await database.initialize();
    controller = RewardRulesController()..setActiveOwner(-1);

    controller.activate(
      ownerId: -1,
      installationId: 'guest-reward-rules',
      modId: 'com.example.guest-reward-rules',
      version: '1.0.0',
      payload: _rules(
        coinByLevel: const [0, 7, 14, 21, 28, 35],
        expByLevel: const [0, 70, 140, 210, 280, 350],
        habitCoin: 6,
        habitExp: 13,
      ),
    );
    controller.activate(
      ownerId: -1000041,
      installationId: 'account-reward-rules',
      modId: 'com.example.account-reward-rules',
      version: '1.0.0',
      payload: _rules(
        coinByLevel: const [0, 20, 40, 60, 80, 100],
        expByLevel: const [0, 200, 400, 600, 800, 1000],
        habitCoin: 9,
        habitExp: 17,
      ),
    );

    guestApi = TodayApi(
      baseUrl: 'local://sqlite',
      userId: 1,
      repository: LocalPlanRepository(
        userId: 1,
        localDatabase: database,
        rewardPolicyProvider: controller,
      ),
    );
    signedInApi = TodayApi(
      baseUrl: 'local://sqlite',
      userId: -1000041,
      repository: LocalPlanRepository(
        userId: -1000041,
        localDatabase: database,
        rewardPolicyProvider: controller,
      ),
    );
    await guestApi.repository.ensureReady();
    await signedInApi.repository.ensureReady();
  });

  tearDown(() async {
    controller.dispose();
    await database.close();
  });

  test(
    'task completion and habit check-in use the enabled owner policy',
    () async {
      final guestTask = await _createAndCompleteTask(guestApi);
      final signedTask = await _createAndCompleteTask(signedInApi);

      expect(guestTask.reward.coin, 42);
      expect(guestTask.reward.exp, 420);
      expect(signedTask.reward.coin, 120);
      expect(signedTask.reward.exp, 1200);

      final guestTaskReward = await _rewardForTask(guestApi, guestTask.taskId);
      final signedTaskReward = await _rewardForTask(
        signedInApi,
        signedTask.taskId,
      );
      expect(guestTaskReward['coin'], 42);
      expect(guestTaskReward['exp'], 420);
      expect(signedTaskReward['coin'], 120);
      expect(signedTaskReward['exp'], 1200);

      final guestHabitReward = await _checkInHabit(guestApi, 'Guest habit');
      final signedHabitReward = await _checkInHabit(
        signedInApi,
        'Signed-in habit',
      );

      expect(guestHabitReward['coin'], 6);
      expect(guestHabitReward['exp'], 13);
      expect(signedHabitReward['coin'], 9);
      expect(signedHabitReward['exp'], 17);

      final db = await database.database;
      final guestBalance = await db.query(
        'user_assets',
        where: 'user_id = ?',
        whereArgs: [1],
        limit: 1,
      );
      final signedBalance = await db.query(
        'user_assets',
        where: 'user_id = ?',
        whereArgs: [-1000041],
        limit: 1,
      );
      expect(guestBalance.single['coin'], 48);
      expect(guestBalance.single['exp'], 433);
      expect(signedBalance.single['coin'], 129);
      expect(signedBalance.single['exp'], 1217);

      final guestLedger = await db.query(
        'asset_records',
        columns: ['action', 'asset_type', 'amount'],
        where: 'user_id = ?',
        whereArgs: [1],
        orderBy: 'record_id',
      );
      final signedLedger = await db.query(
        'asset_records',
        columns: ['action', 'asset_type', 'amount'],
        where: 'user_id = ?',
        whereArgs: [-1000041],
        orderBy: 'record_id',
      );
      expect(guestLedger, hasLength(4));
      expect(signedLedger, hasLength(4));
      expect(guestLedger.map((row) => row['amount']).toList(), [
        42,
        420,
        6,
        13,
      ]);
      expect(signedLedger.map((row) => row['amount']).toList(), [
        120,
        1200,
        9,
        17,
      ]);
    },
  );

  test('deactivating a profile immediately restores host defaults', () async {
    controller.deactivateOwner(-1);

    final task = await _createAndCompleteTask(guestApi);
    expect(task.reward.coin, 10);
    expect(task.reward.exp, 100);

    final habitReward = await _checkInHabit(guestApi, 'Default habit');
    expect(habitReward['coin'], 2);
    expect(habitReward['exp'], 5);
  });

  test('reward lookup is owner-scoped, not based on active UI owner', () async {
    controller.setActiveOwner(-1000041);

    final guestTask = await _createAndCompleteTask(guestApi);

    expect(guestTask.reward.coin, 42);
    expect(guestTask.reward.exp, 420);
  });

  test(
    'reward-policy failure rolls back task progress and asset writes',
    () async {
      final api = TodayApi(
        baseUrl: 'local://sqlite',
        userId: 1,
        repository: LocalPlanRepository(
          userId: 1,
          localDatabase: database,
          rewardPolicyProvider: _ThrowingRewardPolicyProvider(),
        ),
      );
      await api.repository.ensureReady();
      await api.createTask(
        title: 'Rollback task',
        note: '',
        targetCount: 1,
        importance: 2,
        difficulty: 3,
        categoryId: 0,
        recordRule: const {'mode': 'DEFAULT'},
      );
      final task = (await api.getAllTasks()).single;
      final taskId = (task['taskId'] as num).toInt();

      await expectLater(
        api.completeTask(taskId: taskId, actualCount: 1),
        throwsStateError,
      );

      final taskAfterFailure = await api.repository.getTask(taskId);
      expect(taskAfterFailure['status'], 'PENDING');
      final db = await database.database;
      expect(
        await db.query(
          'task_records',
          where: 'task_id = ?',
          whereArgs: [taskId],
        ),
        isEmpty,
      );
      expect(
        await db.query(
          'asset_records',
          where: 'user_id = ? AND action = ?',
          whereArgs: [1, 'TASK_COMPLETE'],
        ),
        isEmpty,
      );

      final habit = await api.repository.createHabit(
        name: 'Rollback habit',
        note: '',
        startDate: _businessDate(DateTime.now()),
        repeatRule: const {'type': 'DAILY'},
        importance: 3,
        difficulty: 3,
      );
      final habitId = (habit['habitId'] as num).toInt();
      await expectLater(api.checkInHabit(habitId), throwsStateError);
      expect(
        await db.query(
          'habit_records',
          where: 'habit_id = ?',
          whereArgs: [habitId],
        ),
        isEmpty,
      );
      expect(
        await db.query(
          'asset_records',
          where: 'user_id = ? AND action = ?',
          whereArgs: [1, 'HABIT_CHECK_IN'],
        ),
        isEmpty,
      );
    },
  );
}

Future<({int taskId, EarnedReward reward})> _createAndCompleteTask(
  TodayApi api,
) async {
  await api.createTask(
    title: 'Reward Rules integration task',
    note: '',
    targetCount: 1,
    importance: 2,
    difficulty: 4,
    categoryId: 0,
    recordRule: const {'mode': 'DEFAULT'},
  );
  final task = (await api.getAllTasks()).single;
  final taskId = (task['taskId'] as num).toInt();
  final reward = await api.completeTask(taskId: taskId, actualCount: 1);
  return (taskId: taskId, reward: reward);
}

Future<Map<String, dynamic>> _rewardForTask(TodayApi api, int taskId) async {
  // The completion response is also asserted by the ledger and balances in
  // the integration test; query the task-specific transaction via its source.
  final db = await api.repository.localDatabase.database;
  final rows = await db.query(
    'asset_records',
    columns: ['asset_type', 'amount'],
    where: 'user_id = ? AND action = ? AND source_id = ?',
    whereArgs: [api.userId, 'TASK_COMPLETE', taskId],
  );
  return {
    for (final row in rows)
      row['asset_type'].toString().toLowerCase(): row['amount'],
  };
}

Future<Map<String, dynamic>> _checkInHabit(TodayApi api, String name) async {
  final habit = await api.repository.createHabit(
    name: name,
    note: '',
    startDate: _businessDate(DateTime.now()),
    repeatRule: const {'type': 'DAILY'},
    importance: 3,
    difficulty: 3,
  );
  final habitId = (habit['habitId'] as num).toInt();
  final result = await api.checkInHabit(habitId);
  return {'coin': result.coin, 'exp': result.exp};
}

class _ThrowingRewardPolicyProvider implements RewardCalculationPolicyProvider {
  @override
  RewardCalculationPolicy policyForOwner(int ownerId) {
    throw StateError('injected reward policy failure');
  }
}

RewardRulesPackagePayload _rules({
  required List<int> coinByLevel,
  required List<int> expByLevel,
  required int habitCoin,
  required int habitExp,
}) => RewardRulesPackagePayload.fromJson({
  'schemaVersion': 1,
  'taskCompletion': {'coinByLevel': coinByLevel, 'expByLevel': expByLevel},
  'habitCheckIn': {'coin': habitCoin, 'exp': habitExp},
});

String _businessDate(DateTime now) {
  final date = now.hour < 5 ? now.subtract(const Duration(days: 1)) : now;
  return date.toIso8601String().substring(0, 10);
}
