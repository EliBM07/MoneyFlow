import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import 'package:moneyflow/data/database/database_helper.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'v5 plaintext database migrates to encrypted SQLite without loss',
    (tester) async {
      final name =
          'moneyflow_test_migration_${DateTime.now().microsecondsSinceEpoch}.db';
      final helper = DatabaseHelper.forTesting(name);
      final path = p.join(await getDatabasesPath(), name);
      final documents = await getApplicationDocumentsDirectory();
      final legacyReceipt = File(
        p.join(documents.path, 'moneyflow_legacy_receipt_test.jpg'),
      );
      const receiptBytes = <int>[255, 216, 255, 217];

      try {
        await legacyReceipt.writeAsBytes(receiptBytes, flush: true);
        final legacy = await openDatabase(
          path,
          version: 5,
          onConfigure: (db) async => db.execute('PRAGMA foreign_keys = ON'),
          onCreate: (db, version) async {
            await db.execute('''
            CREATE TABLE categorias (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              nombre TEXT NOT NULL,
              icono TEXT NOT NULL
            )
          ''');
            await db.execute('''
            CREATE TABLE gastos (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              titulo TEXT NOT NULL,
              monto REAL NOT NULL,
              descripcion TEXT NOT NULL DEFAULT '',
              categoria_id INTEGER NOT NULL,
              fecha TEXT NOT NULL,
              imagen_comprobante TEXT,
              FOREIGN KEY (categoria_id) REFERENCES categorias(id)
            )
          ''');
            await db.execute('''
            CREATE TABLE presupuestos (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              categoria_id INTEGER NOT NULL,
              limite REAL NOT NULL,
              fecha_inicio TEXT NOT NULL,
              fecha_fin TEXT NOT NULL,
              FOREIGN KEY (categoria_id) REFERENCES categorias(id)
            )
          ''');
            await db.execute('''
            CREATE TABLE pendientes_sync (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              entidad TEXT NOT NULL,
              operacion TEXT NOT NULL,
              registro_id INTEGER NOT NULL,
              datos TEXT,
              creado_en TEXT NOT NULL,
              uid TEXT NOT NULL DEFAULT ''
            )
          ''');
          },
        );
        final categoryId = await legacy.insert('categorias', {
          'nombre': 'Histórica',
          'icono': 'category',
        });
        await legacy.insert('gastos', {
          'titulo': 'Gasto conservado',
          'monto': 123.45,
          'descripcion': 'Migración de prueba',
          'categoria_id': categoryId,
          'fecha': '2026-11-30T12:00:00.000',
          'imagen_comprobante': legacyReceipt.path,
        });
        await legacy.insert('presupuestos', {
          'categoria_id': categoryId,
          'limite': 800,
          'fecha_inicio': '2026-11-01T00:00:00.000',
          'fecha_fin': '2026-11-30T23:59:59.000',
        });
        await legacy.insert('pendientes_sync', {
          'entidad': 'gasto',
          'operacion': 'crear',
          'registro_id': 1,
          'datos': '{"titulo":"Pendiente histórica"}',
          'creado_en': '2026-11-30T12:00:00.000',
          'uid': '',
        });
        await legacy.insert('pendientes_sync', {
          'entidad': 'categoria',
          'operacion': 'actualizar',
          'registro_id': categoryId,
          'datos': '{"nombre":"Histórica"}',
          'creado_en': '2026-11-30T12:05:00.000',
          'uid': 'historical-user-a',
        });
        await legacy.close();

        expect(await _hasPlainSQLiteHeader(path), isTrue);

        final encrypted = await helper.database;
        expect(await _count(encrypted, 'categorias'), 1);
        expect(await _count(encrypted, 'gastos'), 1);
        expect(await _count(encrypted, 'presupuestos'), 1);
        expect(await _count(encrypted, 'pendientes_sync'), 2);
        expect(await _count(encrypted, 'pendientes_sync_cuarentena'), 1);
        expect(await _count(encrypted, 'sync_outbox'), 1);
        expect(await _count(encrypted, 'sync_conflicts'), 0);
        expect(await _count(encrypted, 'comprobantes_migracion_cleanup'), 0);

        final migratedQueue = (await encrypted.query('sync_outbox')).single;
        expect(migratedQueue['uid'], 'historical-user-a');
        expect(migratedQueue['operacion'], 'actualizar');

        final category = (await encrypted.query('categorias')).single;
        final expense = (await encrypted.query('gastos')).single;
        expect(
          category['owner_uid'],
          isNull,
          reason: 'Unknown historical owner must stay unassigned.',
        );
        expect(category['sync_id'], isNotNull);
        expect(expense['owner_uid'], isNull);
        final migratedReceipt = expense['imagen_comprobante'] as String;
        expect(migratedReceipt, startsWith('data:image/jpeg;base64,'));
        expect(base64Decode(migratedReceipt.split(',').last), receiptBytes);
        expect(await legacyReceipt.exists(), isFalse);
        expect(expense['categoria_id'], category['id']);

        final integrity = await encrypted.rawQuery('PRAGMA integrity_check');
        expect(integrity.single.values.single, 'ok');
        expect(await _hasCipherVersion(encrypted), isTrue);
        expect(await _hasPlainSQLiteHeader(path), isFalse);
        await helper.close();

        final reopened = await helper.database;
        expect(await _count(reopened, 'gastos'), 1);
        expect(await _hasCipherVersion(reopened), isTrue);
      } finally {
        await helper.deleteForTesting();
        if (await legacyReceipt.exists()) await legacyReceipt.delete();
      }
    },
  );

  testWidgets('new database is encrypted from creation', (tester) async {
    final name =
        'moneyflow_test_new_${DateTime.now().microsecondsSinceEpoch}.db';
    final helper = DatabaseHelper.forTesting(name);
    final path = p.join(await getDatabasesPath(), name);
    try {
      final database = await helper.database;
      expect(await _hasCipherVersion(database), isTrue);
      expect(await _count(database, 'gastos'), 0);
      expect(await _count(database, 'sync_outbox'), 0);
      expect(await _count(database, 'sync_conflicts'), 0);
      expect(await _hasPlainSQLiteHeader(path), isFalse);
    } finally {
      await helper.deleteForTesting();
    }
  });
}

Future<int> _count(Database db, String table) async {
  final rows = await db.rawQuery('SELECT COUNT(*) AS total FROM $table');
  return (rows.single['total'] as num).toInt();
}

Future<bool> _hasCipherVersion(Database db) async {
  final rows = await db.rawQuery('PRAGMA cipher_version');
  return rows.isNotEmpty && rows.single.values.first != null;
}

Future<bool> _hasPlainSQLiteHeader(String path) async {
  final file = File(path);
  if (!await file.exists()) return false;
  final header = await file
      .openRead(0, 16)
      .fold<List<int>>(<int>[], (bytes, chunk) => bytes..addAll(chunk));
  return ascii.decode(header, allowInvalid: true) == 'SQLite format 3\u0000';
}
