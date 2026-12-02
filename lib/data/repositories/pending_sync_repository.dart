
import 'dart:convert';

import 'package:sqflite_sqlcipher/sqflite.dart';

import '../database/database_helper.dart';

class PendingSyncRepository {
  final DatabaseHelper databaseHelper;

  PendingSyncRepository({
    DatabaseHelper? databaseHelper,
  }) : databaseHelper = databaseHelper ?? DatabaseHelper.instance;

  Future<int> agregar({
    required String uid,
    required String entidad,
    required String operacion,
    required int registroId,
    Map<String, dynamic>? datos,
  }) async {
    final db = await databaseHelper.database;

    return db.insert(
      'sync_outbox',
      {
        'uid': uid,
        'entidad': entidad,
        'operacion': operacion,
        'registro_id': registroId,
        'datos': datos == null ? null : jsonEncode(datos),
        'creado_en': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> obtenerPendientes({
    required String uid,
  }) async {
    final db = await databaseHelper.database;

    final registros = await db.query(
      'sync_outbox',
      where: 'uid = ?',
      whereArgs: [uid],
      orderBy: 'id ASC',
    );

    return registros.map((registro) {
      final resultado = Map<String, dynamic>.from(registro);
      final datosJson = resultado['datos'] as String?;

      resultado['datos'] = datosJson == null
          ? null
          : jsonDecode(datosJson) as Map<String, dynamic>;

      return resultado;
    }).toList();
  }

  Future<int> eliminar(int id, {required String uid}) async {
    final db = await databaseHelper.database;

    return db.delete(
      'sync_outbox',
      where: 'id = ? AND uid = ?',
      whereArgs: [id, uid],
    );
  }

  Future<int> contarPendientes({
    required String uid,
  }) async {
    final db = await databaseHelper.database;

    final resultado = await db.rawQuery(
      'SELECT COUNT(*) AS total FROM sync_outbox WHERE uid = ?',
      [uid],
    );

    return Sqflite.firstIntValue(resultado) ?? 0;
  }
}
