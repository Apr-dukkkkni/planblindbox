import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:plan_blind_box/data/api_exception.dart';
import 'package:plan_blind_box/data/custom_shop_api.dart';
import 'package:plan_blind_box/data/local/collectible_assets.dart';
import 'package:plan_blind_box/data/local/local_database.dart';
import 'package:plan_blind_box/data/local/local_plan_repository.dart';
import 'package:plan_blind_box/services/core_sync_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const owner = -1000042;

LocalPlanRepository repo(LocalDatabase db, [int user = owner]) =>
    LocalPlanRepository(userId: user, localDatabase: db);

Future<int> task(LocalPlanRepository r, String name, int target) async {
  final category = (await r.getTaskCategories()).first['categoryId'] as int;
  await r.createTask(
    title: name,
    note: '',
    targetCount: target,
    importance: 3,
    difficulty: 3,
    categoryId: category,
    recordRule: const {'mode': 'DEFAULT'},
  );
  return (await r.getAllTasks()).single['taskId'] as int;
}

Future<int> habit(LocalPlanRepository r) async {
  final h = await r.createHabit(
    name: '阅读',
    note: '',
    startDate: (await r.getToday())['date'] as String,
    repeatRule: const {'type': 'DAILY'},
    importance: 3,
    difficulty: 3,
  );
  return h['habitId'] as int;
}

Future<void> seed(LocalDatabase store, int user) async {
  final r = repo(store, user);
  final id = await task(r, '任务$user', 1);
  await r.completeTask(taskId: id, actualCount: 1);
  await r.checkInHabit(await habit(r));
  final db = await store.database;
  await db.rawUpdate('UPDATE user_assets SET coin=300 WHERE user_id=?', [user]);
  await db.rawInsert(
    '''INSERT INTO time_records
    (user_id,task_id,title,category,start_time,end_time,duration_minutes,record_date,create_time,update_time)
    VALUES (?,?,'阅读','学习','2026-01-01T09:00','2026-01-01T09:30',30,'2026-01-01','t','t')''',
    [user, id],
  );
  await db.rawInsert(
    '''INSERT INTO task_cycle_records
    (task_id,cycle_start_date,cycle_end_date,target_count,create_time,update_time)
    VALUES (?,'2026-01-01','2026-01-02',1,'t','t')''',
    [id],
  );
  final shop = CustomShopApi(userId: user, database: store);
  await shop.createCategory('学习');
  final product = await shop.saveProduct(
    name: '休息',
    description: '',
    imageBase64: null,
    priceCoin: 1,
    stock: 2,
    kind: 'CONSUMABLE',
    categoryName: '学习',
  );
  await shop.purchase(productId: product, requestId: 'purchase-1');
  await shop.consume(product);
  await r.recordServerSignIn(
    businessDate: '2026-01-01',
    streakDay: 1,
    totalWater: 5,
  );
  await db.rawUpdate(
    "UPDATE shop_rewards SET enabled=0 WHERE asset_type <> 'COLLECTIBLE'",
  );
  await r.openBox(boxId: 1, requestId: '9747578a-8acd-4a36-96e6-4d1b2895742f');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);
  late Directory dir;
  late LocalDatabase first, second;
  LocalDatabase device(String name) => LocalDatabase.forTesting(
    factory: databaseFactoryFfi,
    path: p.join(dir.path, name),
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pbb-backup-');
    first = device('a.db');
    second = device('b.db');
  });
  tearDown(() async {
    await first.close();
    await second.close();
    await dir.delete(recursive: true);
  });

  test('跨设备恢复重映射各表主键、业务关联和流水，保留游客及同步 UUID', () async {
    await seed(first, owner);
    await seed(second, 1);
    final backup = await repo(first).exportBackupJson();
    final db = await second.database;
    final guestBefore = (await db.query('tasks')).single;
    final sourceUuid = (await (await first.database).query(
      'tasks',
    )).single['sync_uuid'];
    for (int n = 0; n < 2; n++) {
      await repo(second).restoreBackupJson(backup);
      expect((await db.query('tasks', where: 'user_id=1')).single, guestBefore);
      expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
      final tasks = await db.rawQuery(
        '''SELECT t.task_id,t.sync_uuid FROM tasks t
        JOIN task_categories c ON c.category_id=t.category_id AND c.user_id=t.user_id
        JOIN task_records r ON r.task_id=t.task_id
        JOIN task_cycle_records y ON y.task_id=t.task_id
        JOIN time_records z ON z.task_id=t.task_id AND z.user_id=t.user_id
        WHERE t.user_id=?''',
        [owner],
      );
      expect(tasks.single['sync_uuid'], sourceUuid);
      expect(tasks.single['task_id'], isNot(guestBefore['task_id']));
      final products = await db.rawQuery(
        '''SELECT p.product_id FROM custom_products p
        JOIN custom_inventory i ON i.product_id=p.product_id AND i.user_id=p.user_id
        JOIN custom_purchase_records b ON b.product_id=p.product_id AND b.user_id=p.user_id
        JOIN custom_use_records u ON u.product_id=p.product_id AND u.user_id=p.user_id
        WHERE p.user_id=?''',
        [owner],
      );
      final checkin = (await db.rawQuery(
        '''SELECT r.habit_record_id FROM habit_records r
        JOIN habits h ON h.habit_id=r.habit_id WHERE h.user_id=?''',
        [owner],
      )).single;
      final opened = (await db.rawQuery(
        '''SELECT o.open_id FROM shop_open_records o
        JOIN collectible_acquisition_records a ON a.source_id=o.open_id AND a.user_id=o.user_id
        WHERE o.user_id=?''',
        [owner],
      )).single;
      final ledger = await db.query(
        'asset_records',
        where: 'user_id=?',
        whereArgs: [owner],
      );
      final links = {for (final row in ledger) row['source']: row['source_id']};
      expect(links, containsPair('TASK', tasks.single['task_id']));
      expect(links, containsPair('HABIT_RECORD', checkin['habit_record_id']));
      expect(
        links,
        containsPair('CUSTOM_PRODUCT', products.single['product_id']),
      );
      expect(links, containsPair('SHOP_OPEN', opened['open_id']));
      expect(await db.query('daily_sign_ins'), hasLength(2));
    }
  });

  test('损坏备份无法借用游客主键，恢复中途失败回滚整个账号', () async {
    await task(repo(first), '来源', 2);
    await repo(first).completeTask(taskId: 1, actualCount: 1);
    await task(repo(second, 1), '游客', 2);
    await task(repo(second), '保留账号', 3);
    final db = await second.database;
    final before = await db.query('tasks', orderBy: 'task_id');
    final backup = jsonDecode(await repo(first).exportBackupJson());
    backup['tables']['tasks'].clear();
    await expectLater(
      repo(second).restoreBackupJson(jsonEncode(backup)),
      throwsA(isA<ApiException>()),
    );
    expect(await db.query('tasks', orderBy: 'task_id'), before);
    expect(await db.query('task_records'), isEmpty);
  });

  test('跨午夜按同一业务日打卡，05:00 才开启下一次奖励', () async {
    var now = DateTime(2026, 12, 31, 23, 59);
    final r = LocalPlanRepository(
      userId: owner,
      localDatabase: first,
      clock: () => now,
    );
    final id = await habit(r);
    now = DateTime(2027, 1, 1, 0, 1);
    expect((await r.getToday())['date'], '2026-12-31');
    expect((await r.checkInHabit(id))['recordDate'], '2026-12-31');
    now = DateTime(2027, 1, 1, 4, 59);
    expect((await r.getToday())['habits'].single['checkedInToday'], true);
    await expectLater(r.checkInHabit(id), throwsA(isA<ApiException>()));
    now = DateTime(2027, 1, 1, 5);
    final nextDay = await r.getToday();
    expect(nextDay['date'], '2027-01-01');
    expect(nextDay['habits'].single['checkedInToday'], false);
    expect((await r.checkInHabit(id))['recordDate'], '2027-01-01');
    expect((await r.getHabitCheckInStats(id))['currentStreak'], 2);
    final db = await first.database;
    final ledger = await db.rawQuery(
      '''
      SELECT h.record_date, a.asset_type, a.amount
      FROM asset_records a JOIN habit_records h ON h.habit_record_id = a.source_id
      WHERE a.source = 'HABIT_RECORD' AND a.user_id = ?
    ''',
      [owner],
    );
    expect(
      ledger,
      unorderedEquals([
        for (final date in ['2026-12-31', '2027-01-01']) ...[
          {'record_date': date, 'asset_type': 'COIN', 'amount': 2},
          {'record_date': date, 'asset_type': 'EXP', 'amount': 5},
        ],
      ]),
    );
  });

  test('暂停后无记录不计入应打卡，真实打卡在日历和月历中保留', () async {
    final r = repo(first);
    final id = await habit(r);
    final date = (await r.getToday())['date'] as String;
    Future<Map> day() async =>
        ((await r.getCalendarMonth(DateTime.parse(date)))['days'] as List)
                .singleWhere((v) => v['date'] == date)
            as Map;
    await r.setHabitPaused(id, paused: true);
    expect((await r.getToday())['habits'], isEmpty);
    expect((await r.getCalendarDay(date))['habits'], isEmpty);
    expect((await day())['requiredHabits'], 0);
    await r.setHabitPaused(id, paused: false);
    await r.checkInHabit(id);
    await r.setHabitPaused(id, paused: true);
    expect((await r.getCalendarDay(date))['habits'].single['checkedIn'], true);
    expect((await day())['requiredHabits'], 1);
    expect((await day())['habitCheckIns'], 1);
  });

  test('任务目标改动不回写历史，快照经增量同步后仍保留', () async {
    final r = repo(first);
    final id = await task(r, '阅读', 3);
    final progress = await r.completeTask(taskId: id, actualCount: 1);
    final date = DateTime.parse(
      progress['recordDate'] as String,
    ).subtract(const Duration(days: 1)).toIso8601String().split('T').first;
    await (await first.database).rawUpdate(
      'UPDATE task_records SET record_date=?',
      [date],
    );
    await r.updateTask(
      taskId: id,
      title: '阅读',
      note: '',
      targetCount: 9,
      importance: 3,
      difficulty: 3,
      categoryId: 0,
      recordRule: const {'mode': 'DEFAULT'},
    );
    expect((await r.getCalendarDay(date))['tasks'].single['targetCount'], 3);
    expect((await r.getTask(id))['targetCount'], 9);
    final change = (await CoreSyncStore(
      owner,
      database: first,
    ).nextMutation())!;
    await CoreSyncStore(owner, database: second).applyPage([
      {
        'type': change.type,
        'id': change.uuid,
        'revision': 1,
        'deleted': false,
        'payload': jsonDecode(change.payloadJson!),
      },
    ], 1);
    expect(
      (await repo(second).getCalendarDay(date))['tasks'].single['targetCount'],
      3,
    );
  });

  test('V9 数据库升级和 V9 旧备份恢复都以原任务目标初始化快照', () async {
    final r = repo(first);
    final id = await task(r, '阅读', 5);
    await r.completeTask(taskId: id, actualCount: 1);
    final db = await first.database;
    await db.execute(
      'ALTER TABLE task_records DROP COLUMN target_count_snapshot',
    );
    await db.setVersion(9);
    final backup = await r.exportBackupJson();
    await first.close();
    await repo(second).restoreBackupJson(backup);
    for (final store in [first, second]) {
      final upgraded = await store.database;
      expect(await upgraded.getVersion(), 10);
      expect(
        (await upgraded.query('task_records')).single['target_count_snapshot'],
        5,
      );
      expect((await upgraded.query('core_sync_runtime')).single['enabled'], 1);
    }
  });

  test('图鉴 12 个数据库路径全部能从 Flutter 资源包读取 PNG', () async {
    final rows = await (await first.database).query('collectible_items');
    final files = rows
        .map((r) => collectibleAssetPath(r['image_path'] as String))
        .toSet();
    expect(files, hasLength(12));
    for (final file in files) {
      final bytes = await rootBundle.load(file);
      expect(bytes.getUint32(0), 0x89504e47, reason: file);
    }
  });
}
