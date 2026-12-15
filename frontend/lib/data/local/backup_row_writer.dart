import 'package:sqflite/sqflite.dart';

import '../api_exception.dart';

/// Restores one account inside the caller's transaction. A backup ID is meaningful
/// only within its original table. Never look up a missing parent in this device's
/// tables, where the same number can belong to a guest or another account.
class BackupRowWriter {
  BackupRowWriter(this._txn);

  final Transaction _txn;
  final _ids = <String, Map<int, int>>{};
  final _taskTargets = <int, int>{};

  // Only device-local integer keys are regenerated. Account, sync, request,
  // static catalog and MOD namespace identifiers retain their original meaning.
  static const _keys = {
    'task_categories': 'category_id',
    'tasks': 'task_id',
    'task_records': 'task_record_id',
    'task_cycle_records': 'cycle_record_id',
    'habits': 'habit_id',
    'habit_records': 'habit_record_id',
    'time_records': 'time_record_id',
    'asset_records': 'record_id',
    'daily_sign_ins': 'sign_in_id',
    'collectible_acquisition_records': 'acquisition_record_id',
    'shop_open_records': 'open_id',
    'custom_product_categories': 'category_id',
    'custom_products': 'product_id',
    'custom_purchase_records': 'purchase_id',
    'custom_use_records': 'use_id',
  };

  static const _parents = {
    'tasks': ('category_id', 'task_categories'),
    'task_records': ('task_id', 'tasks'),
    'task_cycle_records': ('task_id', 'tasks'),
    'time_records': ('task_id', 'tasks'),
    'habit_records': ('habit_id', 'habits'),
    'custom_inventory': ('product_id', 'custom_products'),
    'custom_purchase_records': ('product_id', 'custom_products'),
    'custom_use_records': ('product_id', 'custom_products'),
  };

  Future<void> insert(String table, Map<String, Object?> source) async {
    final row = Map<String, Object?>.of(source);
    final key = _keys[table];
    final oldId = key == null ? null : row.remove(key);
    if (key != null &&
        (oldId is! int ||
            oldId < 1 ||
            _ids[table]?.containsKey(oldId) == true)) {
      throw ApiException('备份中的 $table 主键无效或重复', statusCode: 400);
    }

    final parent = _parents[table];
    if (parent != null) {
      final (column, parentTable) = parent;
      final id = row[column];
      if (id != null) {
        final mapped = _ids[parentTable]?[id];
        if (mapped == null) {
          throw ApiException(
            '备份中的 $table 缺少关联的 $parentTable 记录',
            statusCode: 400,
          );
        }
        row[column] = mapped;
      }
    }
    if (table == 'task_records') {
      row['target_count_snapshot'] ??= _taskTargets[row['task_id']];
    }
    if (table == 'core_sync_rescue') row.remove('rescue_id');

    // A historical ledger entry can outlive its source. In that case keep the
    // amount and date, but never point its optional link into another account.
    if (table == 'asset_records' ||
        table == 'collectible_acquisition_records') {
      final sourceTable = switch (row['source'] ?? row['source_type']) {
        'TASK' => 'tasks',
        'HABIT_RECORD' => 'habit_records',
        'CUSTOM_PRODUCT' => 'custom_products',
        'SHOP_OPEN' || 'SHOP_BOX' => 'shop_open_records',
        'DAILY_SIGN_IN' => 'daily_sign_ins',
        _ => null,
      };
      if (sourceTable != null) {
        row['source_id'] = _ids[sourceTable]?[row['source_id']];
      }
    }
    final newId = await _txn.insert(table, row);
    if (oldId is int) {
      (_ids[table] ??= {})[oldId] = newId;
      if (table == 'tasks') {
        _taskTargets[newId] = (row['target_count'] as int?) ?? 1;
      }
    }
  }
}
