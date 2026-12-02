import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../core/utils/sync_identity.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();

  final String _databaseFileName;
  Database? _database;
  Future<Database>? _opening;
  static const _storage = FlutterSecureStorage();
  String get _activeKeyName => 'moneyflow.sqlite.$_databaseFileName.key';
  String get _pendingKeyName =>
      'moneyflow.sqlite.$_databaseFileName.pending_key';

  DatabaseHelper._init() : _databaseFileName = 'moneyflow.db';

  /// Creates an isolated database helper for on-device migration tests.
  DatabaseHelper.forTesting(String databaseFileName)
    : _databaseFileName = databaseFileName {
    if (!databaseFileName.startsWith('moneyflow_test_')) {
      throw ArgumentError.value(
        databaseFileName,
        'databaseFileName',
        'Test databases must use the moneyflow_test_ prefix.',
      );
    }
  }

  Future<Database> get database async {
    if (_database != null) return _database!;
    final currentOpening = _opening ??= _initDB();
    try {
      _database = await currentOpening;
      return _database!;
    } finally {
      if (identical(_opening, currentOpening)) _opening = null;
    }
  }

  Future<Database> _initDB() async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, _databaseFileName);
    final activeKey = await _storage.read(key: _activeKeyName);
    final pendingKey = await _storage.read(key: _pendingKeyName);

    if (activeKey != null) {
      final database = await _openFile(path, password: activeKey);
      await _assertCipher(database);
      await _promoteKey(activeKey);
      await _cleanupMigratedReceiptFiles(database);
      await _removeBackup(path);
      return database;
    }
    final key = pendingKey ?? _newDatabaseKey();
    if (pendingKey == null) {
      await _storage.write(key: _pendingKeyName, value: key);
    }
    if (!await File(path).exists()) {
      await _recoverInterruptedMigration(path, key);
    }
    if (await File(path).exists()) {
      final encrypted = await _tryOpenEncrypted(path, key);
      if (encrypted != null) {
        await _promoteKey(key);
        await _cleanupMigratedReceiptFiles(encrypted);
        await _removeBackup(path);
        await _removeMigrationArtifacts(path);
        return encrypted;
      }
      if (await File('$path.encryption-backup').exists()) {
        await _restoreBackup(path);
      }
      await _removeMigrationArtifacts(path);
      return _encryptExistingDatabase(path, key);
    }

    final database = await _openFile(path, password: key);
    await _assertCipher(database);
    await _checkIntegrity(database);
    await _promoteKey(key);
    return database;
  }

  Future<Database> _openFile(String path, {String? password}) async {
    return openDatabase(
      path,
      password: password,
      version: 10,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: _createDB,
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('''
            UPDATE categorias
            SET nombre = REPLACE(nombre, 'ÃƒÆ’Ã‚Â³', 'Ã³')
          ''');
        }

        if (oldVersion < 3) {
          await _createPendingSyncTable(db);
        }

        if (oldVersion < 4) {
          await db.execute('''
            ALTER TABLE pendientes_sync
            ADD COLUMN uid TEXT NOT NULL DEFAULT ''
          ''');
        }
        if (oldVersion < 5) {
          await db.execute('''
          ALTER TABLE gastos
          ADD COLUMN imagen_comprobante TEXT
          ''');
        }
        if (oldVersion < 6) {
          await _upgradeToVersion6(db);
        }
        if (oldVersion < 7) {
          await _upgradeToVersion7(db);
        }
        if (oldVersion < 8) {
          await _upgradeToVersion8(db);
        }
        if (oldVersion < 9) {
          await _upgradeToVersion9(db);
        }
        if (oldVersion < 10) {
          await _upgradeToVersion10(db);
        }
      },
      onOpen: (db) async {
        await db.rawQuery('PRAGMA journal_mode = DELETE');
      },
    );
  }

  Future<Database> _encryptExistingDatabase(String path, String key) async {
    await _createBackup(path);
    final tempPath = '$path.encrypted-temp';
    await _deleteDatabaseFiles(tempPath);
    Database? sourceDatabase;
    Database? encryptedDatabase;
    Map<String, int>? originalRowCounts;
    try {
      // Upgrade the legacy schema, then export it to a separately encrypted file.
      sourceDatabase = await _openFile(path);
      await _assertCipher(sourceDatabase);
      await _checkIntegrity(sourceDatabase);
      originalRowCounts = await _countRows(sourceDatabase);
      await sourceDatabase.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      await sourceDatabase.rawQuery('PRAGMA journal_mode = DELETE');
      final escapedPath = tempPath.replaceAll("'", "''");
      await sourceDatabase.execute(
        "ATTACH DATABASE '$escapedPath' AS encrypted KEY '$key'",
      );
      await sourceDatabase.rawQuery('PRAGMA encrypted.journal_mode = DELETE');
      await sourceDatabase.rawQuery("SELECT sqlcipher_export('encrypted')");
      await sourceDatabase.rawQuery('PRAGMA encrypted.user_version = 10');
      await sourceDatabase.execute('DETACH DATABASE encrypted');
      await sourceDatabase.close();
      sourceDatabase = null;

      encryptedDatabase = await _openFile(tempPath, password: key);
      await _assertCipher(encryptedDatabase);
      await _checkIntegrity(encryptedDatabase);
      final copiedRowCounts = await _countRows(encryptedDatabase);
      if (!_sameRowCounts(originalRowCounts, copiedRowCounts)) {
        throw StateError(
          'El conteo de filas difiere después de exportar la base cifrada.',
        );
      }
      await encryptedDatabase.close();
      encryptedDatabase = null;

      final migrationPath = '$path.plain-migration';
      await _deleteDatabaseFiles(migrationPath);
      await _renameDatabaseFiles(path, migrationPath);
      await _renameDatabaseFiles(tempPath, path);

      encryptedDatabase = await _openFile(path, password: key);
      await _assertCipher(encryptedDatabase);
      await _checkIntegrity(encryptedDatabase);
      final installedRowCounts = await _countRows(encryptedDatabase);
      if (!_sameRowCounts(originalRowCounts, installedRowCounts)) {
        throw StateError(
          'El conteo de filas difiere en la base cifrada instalada.',
        );
      }
    } catch (_) {
      await sourceDatabase?.close();
      await encryptedDatabase?.close();
      final migrationPath = '$path.plain-migration';
      if (await File(migrationPath).exists()) {
        await _deleteDatabaseFiles(path);
        await _renameDatabaseFiles(migrationPath, path);
      } else if (await File('$path.encryption-backup').exists()) {
        await _restoreBackup(path);
      }
      await _deleteDatabaseFiles(tempPath);
      rethrow;
    }
    // Keep the backup and pending key if secure storage fails here. The next
    // launch can reopen the encrypted file with the pending key and finish.
    await _promoteKey(key);
    await _cleanupMigratedReceiptFiles(encryptedDatabase);
    await _removeBackup(path);
    await _removeMigrationArtifacts(path);
    return encryptedDatabase;
  }

  Future<Database?> _tryOpenEncrypted(String path, String key) async {
    Database? database;
    try {
      database = await _openFile(path, password: key);
      await _assertCipher(database);
      await _checkIntegrity(database);
      return database;
    } catch (_) {
      await database?.close();
      return null;
    }
  }

  Future<void> _assertCipher(Database database) async {
    final result = await database.rawQuery('PRAGMA cipher_version');
    if (result.isEmpty || result.first.values.first == null) {
      throw StateError(
        'El motor SQLite abierto no confirmó soporte de SQLCipher.',
      );
    }
  }

  Future<void> _checkIntegrity(Database database) async {
    final rows = await database.rawQuery('PRAGMA integrity_check');
    final result = rows.isEmpty ? null : rows.first.values.first?.toString();
    if (result != 'ok') {
      throw StateError('La validación de integridad de SQLite falló: $result');
    }
  }

  Future<void> _promoteKey(String key) async {
    await _storage.write(key: _activeKeyName, value: key);
    await _storage.delete(key: _pendingKeyName);
  }

  String _newDatabaseKey() {
    final random = Random.secure();
    return List<int>.generate(
      32,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> _createBackup(String path) async {
    if (!await File(path).exists()) return;
    for (final suffix in ['', '-wal', '-shm']) {
      final source = File('$path$suffix');
      final backup = File('$path.encryption-backup$suffix');
      if (await source.exists() && !await backup.exists()) {
        await source.copy(backup.path);
      }
    }
  }

  Future<void> _restoreBackup(String path) async {
    for (final suffix in ['', '-wal', '-shm']) {
      final backup = File('$path.encryption-backup$suffix');
      final destination = File('$path$suffix');
      if (await backup.exists()) {
        await backup.copy(destination.path);
      } else if (await destination.exists()) {
        await destination.delete();
      }
    }
  }

  Future<void> _removeBackup(String path) async {
    for (final suffix in ['', '-wal', '-shm']) {
      final backup = File('$path.encryption-backup$suffix');
      if (await backup.exists()) await backup.delete();
    }
  }

  Future<void> _recoverInterruptedMigration(String path, String key) async {
    final tempPath = '$path.encrypted-temp';
    if (await File(tempPath).exists()) {
      final encrypted = await _tryOpenEncrypted(tempPath, key);
      if (encrypted != null) {
        await encrypted.close();
        await _renameDatabaseFiles(tempPath, path);
        return;
      }
    }
    final migrationPath = '$path.plain-migration';
    if (await File(migrationPath).exists()) {
      await _renameDatabaseFiles(migrationPath, path);
      return;
    }
    if (await File('$path.encryption-backup').exists()) {
      await _restoreBackup(path);
    }
  }

  Future<void> _renameDatabaseFiles(String from, String to) async {
    for (final suffix in ['', '-wal', '-shm']) {
      final source = File('$from$suffix');
      if (await source.exists()) await source.rename('$to$suffix');
    }
  }

  Future<void> _deleteDatabaseFiles(String path) async {
    for (final suffix in ['', '-wal', '-shm']) {
      final file = File('$path$suffix');
      if (await file.exists()) await file.delete();
    }
  }

  Future<Map<String, int>> _countRows(Database database) async {
    const tables = [
      'categorias',
      'gastos',
      'presupuestos',
      'pendientes_sync',
      'pendientes_sync_cuarentena',
      'sync_outbox',
      'sync_conflicts',
      'comprobantes_migracion_cleanup',
    ];
    final counts = <String, int>{};
    for (final table in tables) {
      final result = await database.rawQuery(
        'SELECT COUNT(*) AS total FROM $table',
      );
      counts[table] = (result.first['total'] as num).toInt();
    }
    return counts;
  }

  bool _sameRowCounts(Map<String, int>? left, Map<String, int> right) {
    if (left == null || left.length != right.length) return false;
    return left.entries.every((entry) => right[entry.key] == entry.value);
  }

  Future<void> _removeMigrationArtifacts(String path) async {
    await _removeBackup(path);
    await _deleteDatabaseFiles('$path.encrypted-temp');
    await _deleteDatabaseFiles('$path.plain-migration');
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE categorias (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        owner_uid TEXT NOT NULL,
        sync_id TEXT NOT NULL UNIQUE,
        nombre TEXT NOT NULL,
        icono TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE gastos (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        owner_uid TEXT NOT NULL,
        sync_id TEXT NOT NULL UNIQUE,
        remote_legacy_id TEXT,
        titulo TEXT NOT NULL,
        monto REAL NOT NULL CHECK(monto > 0),
        descripcion TEXT NOT NULL DEFAULT '',
        categoria_id INTEGER NOT NULL,
        fecha TEXT NOT NULL,
        imagen_comprobante TEXT,
        FOREIGN KEY (categoria_id)
          REFERENCES categorias(id)
          ON DELETE RESTRICT
      )
    ''');

    await db.execute('''
      CREATE TABLE presupuestos (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        owner_uid TEXT NOT NULL,
        sync_id TEXT NOT NULL UNIQUE,
        categoria_id INTEGER NOT NULL,
        limite REAL NOT NULL CHECK(limite > 0),
        fecha_inicio TEXT NOT NULL,
        fecha_fin TEXT NOT NULL,
        FOREIGN KEY (categoria_id)
          REFERENCES categorias(id)
          ON DELETE CASCADE,
        CHECK(fecha_fin >= fecha_inicio)
      )
    ''');

    await db.execute('''
      CREATE UNIQUE INDEX idx_gastos_owner_legacy_id
      ON gastos(owner_uid, remote_legacy_id)
      WHERE remote_legacy_id IS NOT NULL
    ''');

    await _createSyncOutboxTable(db);

    await _createSyncConflictsTable(db);

    await _createPendingSyncQuarantineTable(db);

    await _createReceiptCleanupTable(db);
  }

  Future<void> _createPendingSyncTable(DatabaseExecutor db) async {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS pendientes_sync (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      entidad TEXT NOT NULL,
      operacion TEXT NOT NULL,
      registro_id INTEGER NOT NULL,
      datos TEXT,
      creado_en TEXT NOT NULL
    )
  ''');
  }

  Future<void> _createSyncOutboxTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_outbox (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entidad TEXT NOT NULL,
        operacion TEXT NOT NULL,
        registro_id INTEGER NOT NULL,
        datos TEXT,
        creado_en TEXT NOT NULL,
        uid TEXT NOT NULL CHECK(trim(uid) != ''),
        intentos INTEGER NOT NULL DEFAULT 0,
        ultimo_error TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sync_outbox_uid_id ON sync_outbox(uid, id)',
    );
  }

  Future<void> _createSyncConflictsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_conflicts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uid TEXT NOT NULL,
        entidad TEXT NOT NULL,
        sync_id TEXT NOT NULL,
        remote_snapshot TEXT NOT NULL,
        motivo TEXT NOT NULL,
        creado_en TEXT NOT NULL,
        UNIQUE(uid, entidad, sync_id)
      )
    ''');
  }

  Future<void> _createPendingSyncQuarantineTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS pendientes_sync_cuarentena (
        pending_id_original INTEGER PRIMARY KEY,
        entidad TEXT NOT NULL,
        operacion TEXT NOT NULL,
        registro_id INTEGER NOT NULL,
        datos TEXT,
        creado_en TEXT NOT NULL,
        uid_original TEXT NOT NULL,
        motivo TEXT NOT NULL,
        cuarentenado_en TEXT NOT NULL
      )
    ''');
  }

  Future<void> _createReceiptCleanupTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS comprobantes_migracion_cleanup (
        path TEXT PRIMARY KEY
      )
    ''');
  }

  Future<void> _upgradeToVersion8(DatabaseExecutor db) async {
    await _createReceiptCleanupTable(db);
    final documents = await getApplicationDocumentsDirectory();
    final documentsRoot = p.normalize(p.absolute(documents.path));
    final expenses = await db.query(
      'gastos',
      columns: ['id', 'imagen_comprobante'],
      where: 'imagen_comprobante IS NOT NULL AND imagen_comprobante != ?',
      whereArgs: [''],
    );
    for (final expense in expenses) {
      final originalPath = expense['imagen_comprobante'] as String;
      if (originalPath.startsWith('data:image/')) continue;
      final normalized = p.normalize(p.absolute(originalPath));
      if (!p.isWithin(documentsRoot, normalized)) continue;
      final receipt = File(normalized);
      if (!await receipt.exists()) continue;
      final bytes = await receipt.readAsBytes();
      final encoded = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      await db.update(
        'gastos',
        {'imagen_comprobante': encoded},
        where: 'id = ?',
        whereArgs: [expense['id']],
      );
      await db.insert('comprobantes_migracion_cleanup', {
        'path': normalized,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  Future<void> _upgradeToVersion9(DatabaseExecutor db) async {
    await _createSyncOutboxTable(db);
    // Keep the legacy table as a non-destructive archive. Only operations with
    // a verified owner enter the active queue; empty-UID rows stay quarantined.
    await db.execute('''
      INSERT OR IGNORE INTO sync_outbox (
        id, entidad, operacion, registro_id, datos, creado_en, uid,
        intentos, ultimo_error
      )
      SELECT id, entidad, operacion, registro_id, datos, creado_en, uid,
        intentos, ultimo_error
      FROM pendientes_sync
      WHERE uid IS NOT NULL AND trim(uid) != ''
    ''');
  }

  Future<void> _upgradeToVersion10(DatabaseExecutor db) async {
    await _createSyncConflictsTable(db);
  }

  Future<void> _cleanupMigratedReceiptFiles(Database database) async {
    final rows = await database.query('comprobantes_migracion_cleanup');
    if (rows.isEmpty) return;
    final documents = await getApplicationDocumentsDirectory();
    final documentsRoot = p.normalize(p.absolute(documents.path));
    for (final row in rows) {
      final path = p.normalize(p.absolute(row['path'] as String));
      if (p.isWithin(documentsRoot, path)) {
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
      await database.delete(
        'comprobantes_migracion_cleanup',
        where: 'path = ?',
        whereArgs: [row['path']],
      );
    }
  }

  Future<void> _upgradeToVersion6(DatabaseExecutor db) async {
    await db.execute('ALTER TABLE categorias ADD COLUMN owner_uid TEXT');
    await db.execute('ALTER TABLE categorias ADD COLUMN sync_id TEXT');
    await db.execute('ALTER TABLE gastos ADD COLUMN owner_uid TEXT');
    await db.execute('ALTER TABLE gastos ADD COLUMN sync_id TEXT');
    await db.execute('ALTER TABLE gastos ADD COLUMN remote_legacy_id TEXT');
    await db.execute('ALTER TABLE presupuestos ADD COLUMN owner_uid TEXT');
    await db.execute('ALTER TABLE presupuestos ADD COLUMN sync_id TEXT');

    await _backfillSyncIds(db, 'categorias');
    await _backfillSyncIds(db, 'gastos');
    await _backfillSyncIds(db, 'presupuestos');

    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_categorias_sync_id
      ON categorias(sync_id) WHERE sync_id IS NOT NULL
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_gastos_sync_id
      ON gastos(sync_id) WHERE sync_id IS NOT NULL
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_presupuestos_sync_id
      ON presupuestos(sync_id) WHERE sync_id IS NOT NULL
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_gastos_owner_legacy_id
      ON gastos(owner_uid, remote_legacy_id)
      WHERE owner_uid IS NOT NULL AND remote_legacy_id IS NOT NULL
    ''');

    await _createPendingSyncQuarantineTable(db);
    await db.execute('''
      INSERT OR IGNORE INTO pendientes_sync_cuarentena (
        pending_id_original, entidad, operacion, registro_id, datos,
        creado_en, uid_original, motivo, cuarentenado_en
      )
      SELECT id, entidad, operacion, registro_id, datos, creado_en, uid,
        'La operación heredada no tiene un UID propietario verificable',
        strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
      FROM pendientes_sync
      WHERE uid IS NULL OR trim(uid) = ''
    ''');
  }

  Future<void> _upgradeToVersion7(DatabaseExecutor db) async {
    await db.execute(
      'ALTER TABLE pendientes_sync ADD COLUMN intentos INTEGER NOT NULL DEFAULT 0',
    );
    await db.execute(
      'ALTER TABLE pendientes_sync ADD COLUMN ultimo_error TEXT',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pendientes_sync_uid_id ON pendientes_sync(uid, id)',
    );
  }

  Future<void> _backfillSyncIds(DatabaseExecutor db, String table) async {
    final rows = await db.query(table, columns: ['id', 'sync_id']);
    for (final row in rows) {
      if (row['sync_id'] != null) continue;
      await db.update(
        table,
        {'sync_id': newSyncId()},
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
  }

  Future<void> close() async {
    final opening = _opening;
    if (opening != null) await opening;
    final db = _database;
    _database = null;
    if (db != null) await db.close();
  }

  /// Removes only an isolated test database and its test-only key material.
  Future<void> deleteForTesting() async {
    if (!_databaseFileName.startsWith('moneyflow_test_')) {
      throw StateError('Refusing to delete a non-test MoneyFlow database.');
    }
    await close();
    final path = p.join(await getDatabasesPath(), _databaseFileName);
    await _deleteDatabaseFiles(path);
    await _removeMigrationArtifacts(path);
    await _storage.delete(key: _activeKeyName);
    await _storage.delete(key: _pendingKeyName);
  }
}
