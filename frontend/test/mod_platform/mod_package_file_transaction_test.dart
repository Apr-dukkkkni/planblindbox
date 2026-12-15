import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:plan_blind_box/data/local/local_database.dart';
import 'package:plan_blind_box/mod_platform/storage/mod_platform_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late LocalDatabase database;
  late ModPlatformStore store;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    database = LocalDatabase.forTesting(factory: databaseFactoryFfi);
    await database.initialize();
    store = ModPlatformStore(database: database, ownerId: 41);
  });

  tearDown(() async {
    await database.close();
  });

  test('schema version 8 migrates the package transaction journal', () async {
    final directory = await Directory.systemTemp.createTemp(
      'pb-mod-transaction-migration-',
    );
    final path = p.join(directory.path, 'legacy.db');
    final legacy = LocalDatabase.forTesting(
      factory: databaseFactoryFfi,
      path: path,
    );
    await legacy.initialize();
    final legacyDb = await legacy.database;
    await legacyDb.execute('DROP TABLE mod_package_fs_transactions');
    await legacyDb.setVersion(8);
    await legacy.close();

    final migrated = LocalDatabase.forTesting(
      factory: databaseFactoryFfi,
      path: path,
    );
    await migrated.initialize();
    final migratedDb = await migrated.database;
    expect(await migratedDb.getVersion(), LocalDatabase.schemaVersion);
    final tables = await migratedDb.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table'",
    );
    expect(
      tables.any((row) => row['name'] == 'mod_package_fs_transactions'),
      isTrue,
    );
    await migrated.close();
    await directory.delete(recursive: true);
  });

  test('install row and database_committed journal state commit atomically',
      () async {
    const transactionId = '1733000000000000-a1b2c3d4';
    await store.beginPackageFileTransaction(
      transactionId: transactionId,
      modId: 'com.example.atomic',
      operation: 'install',
      targetPath: '/packages/owner_41/com.example.atomic',
      stagingPath: '/packages/owner_41/.staging-$transactionId',
      backupPath: '/packages/owner_41/.backup-$transactionId',
      hadExistingTarget: false,
    );
    await store.markPackageFilesCommitted(transactionId);

    await store.installOrUpgrade(
      modId: 'com.example.atomic',
      publisherId: 'publisher.example',
      version: '1.0.0',
      manifestJson: jsonEncode({
        'id': 'com.example.atomic',
        'version': '1.0.0',
      }),
      effectiveProfile: 'standalone_offline',
      grantedPermissions: const <String>{},
      enabledAfterInstall: false,
      filesystemTransactionId: transactionId,
    );

    expect(await store.packageFileTransactionState(transactionId),
        'database_committed');
    expect((await store.listInstallations()).single['id'],
        'com.example.atomic');
  });

  test('pending package transactions are isolated by owner', () async {
    final otherStore = ModPlatformStore(database: database, ownerId: 42);
    await store.beginPackageFileTransaction(
      transactionId: '1733000000000010-a1b2c3d4',
      modId: 'com.example.sharedid',
      operation: 'install',
      targetPath: '/packages/owner_41/com.example.sharedid',
      stagingPath: '/packages/owner_41/.staging-1733000000000010-a1b2c3d4',
      backupPath: '/packages/owner_41/.backup-1733000000000010-a1b2c3d4',
      hadExistingTarget: false,
    );
    await otherStore.beginPackageFileTransaction(
      transactionId: '1733000000000011-a1b2c3d4',
      modId: 'com.example.sharedid',
      operation: 'install',
      targetPath: '/packages/owner_42/com.example.sharedid',
      stagingPath: '/packages/owner_42/.staging-1733000000000011-a1b2c3d4',
      backupPath: '/packages/owner_42/.backup-1733000000000011-a1b2c3d4',
      hadExistingTarget: false,
    );

    expect((await store.pendingPackageFileTransactions()).single['owner_id'],
        41);
    expect((await otherStore.pendingPackageFileTransactions()).single['owner_id'],
        42);
  });

  test('failed SQLite install leaves journal files_committed for rollback',
      () async {
    const transactionId = '1733000000000001-a1b2c3d4';
    final db = await database.database;
    await store.beginPackageFileTransaction(
      transactionId: transactionId,
      modId: 'com.example.atomicfail',
      operation: 'install',
      targetPath: '/packages/owner_41/com.example.atomicfail',
      stagingPath: '/packages/owner_41/.staging-$transactionId',
      backupPath: '/packages/owner_41/.backup-$transactionId',
      hadExistingTarget: false,
    );
    await store.markPackageFilesCommitted(transactionId);
    await db.execute('''CREATE TRIGGER fail_mod_install
      BEFORE INSERT ON mod_installations
      BEGIN SELECT RAISE(ABORT, 'forced install failure'); END''');

    await expectLater(
      store.installOrUpgrade(
        modId: 'com.example.atomicfail',
        publisherId: 'publisher.example',
        version: '1.0.0',
        manifestJson: jsonEncode({
          'id': 'com.example.atomicfail',
          'version': '1.0.0',
        }),
        effectiveProfile: 'standalone_offline',
        grantedPermissions: const <String>{},
        filesystemTransactionId: transactionId,
      ),
      throwsA(anything),
    );

    expect(await store.packageFileTransactionState(transactionId),
        'files_committed');
    expect(await store.listInstallations(), isEmpty);
    await db.execute('DROP TRIGGER fail_mod_install');
  });

  test('uninstall row deletion and database_committed state are atomic',
      () async {
    await store.installOrUpgrade(
      modId: 'com.example.atomicremove',
      publisherId: 'publisher.example',
      version: '1.0.0',
      manifestJson: jsonEncode({
        'id': 'com.example.atomicremove',
        'version': '1.0.0',
      }),
      effectiveProfile: 'standalone_offline',
      grantedPermissions: const <String>{},
      enabledAfterInstall: false,
    );

    const transactionId = '1733000000000002-a1b2c3d4';
    await store.beginPackageFileTransaction(
      transactionId: transactionId,
      modId: 'com.example.atomicremove',
      operation: 'uninstall',
      targetPath: '/packages/owner_41/com.example.atomicremove',
      backupPath: '/packages/owner_41/.backup-$transactionId',
      hadExistingTarget: true,
    );
    await store.markPackageFilesCommitted(transactionId);
    await store.uninstall(
      'com.example.atomicremove',
      filesystemTransactionId: transactionId,
    );

    expect(await store.packageFileTransactionState(transactionId),
        'database_committed');
    expect(await store.listInstallations(), isEmpty);
  });

  test('failed SQLite uninstall preserves installation and journal state',
      () async {
    await store.installOrUpgrade(
      modId: 'com.example.atomicremovefail',
      publisherId: 'publisher.example',
      version: '1.0.0',
      manifestJson: jsonEncode({
        'id': 'com.example.atomicremovefail',
        'version': '1.0.0',
      }),
      effectiveProfile: 'standalone_offline',
      grantedPermissions: const <String>{},
      enabledAfterInstall: false,
    );
    const transactionId = '1733000000000003-a1b2c3d4';
    final db = await database.database;
    await store.beginPackageFileTransaction(
      transactionId: transactionId,
      modId: 'com.example.atomicremovefail',
      operation: 'uninstall',
      targetPath: '/packages/owner_41/com.example.atomicremovefail',
      backupPath: '/packages/owner_41/.backup-$transactionId',
      hadExistingTarget: true,
    );
    await store.markPackageFilesCommitted(transactionId);
    await db.execute('''CREATE TRIGGER fail_mod_uninstall
      BEFORE DELETE ON mod_storage_metadata
      BEGIN SELECT RAISE(ABORT, 'forced uninstall failure'); END''');

    await expectLater(
      store.uninstall(
        'com.example.atomicremovefail',
        filesystemTransactionId: transactionId,
      ),
      throwsA(anything),
    );

    expect(await store.packageFileTransactionState(transactionId),
        'files_committed');
    expect((await store.listInstallations()).single['id'],
        'com.example.atomicremovefail');
    await db.execute('DROP TRIGGER fail_mod_uninstall');
  });
}
