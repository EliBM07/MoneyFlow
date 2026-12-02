import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../database/database_helper.dart';
import '../models/presupuesto.dart';
import '../../core/utils/sync_identity.dart';
import '../../core/utils/sync_snapshot.dart';
import '../../core/services/sync_service.dart';

class PresupuestoRepository {
  final DatabaseHelper databaseHelper;
  final SyncService syncService;

  PresupuestoRepository({
    DatabaseHelper? databaseHelper,
    SyncService? syncService,
  }) : databaseHelper = databaseHelper ?? DatabaseHelper.instance,
       syncService = syncService ?? SyncService();

  // Obtener todos los presupuestos.
  Future<List<Presupuesto>> obtenerPresupuestos({
    required String ownerUid,
  }) async {
    _requireOwner(ownerUid);
    final db = await databaseHelper.database;

    final resultado = await db.query(
      'presupuestos',
      where: 'owner_uid = ?',
      whereArgs: [ownerUid],
      orderBy: 'fecha_inicio DESC',
    );

    _requireOwner(ownerUid);
    return resultado.map((map) => Presupuesto.fromMap(map)).toList();
  }

  Future<void> sincronizarDesdeFirestore({required String ownerUid}) async {
    _requireOwner(ownerUid);
    final remoto = await syncService.firestoreService.obtenerColeccion(
      'presupuestos',
    );
    final db = await databaseHelper.database;
    for (final data in remoto) {
      _requireOwner(ownerUid);
      final syncId =
          data['sync_id'] as String? ?? data['documentId'] as String?;
      if (syncId == null) continue;
      if (data['deleted'] == true) {
        await db.transaction((txn) async {
          final local = await txn.query(
            'presupuestos',
            columns: ['id'],
            where: 'owner_uid = ? AND sync_id = ?',
            whereArgs: [ownerUid, syncId],
            limit: 1,
          );
          if (local.isEmpty) {
            await txn.delete(
              'sync_conflicts',
              where: 'uid = ? AND entidad = ? AND sync_id = ?',
              whereArgs: [ownerUid, 'presupuesto', syncId],
            );
            return;
          }
          final localId = local.single['id'] as int;
          final pending = await txn.query(
            'sync_outbox',
            columns: ['id'],
            where: 'uid = ? AND entidad = ? AND registro_id = ?',
            whereArgs: [ownerUid, 'presupuesto', localId],
            limit: 1,
          );
          if (pending.isNotEmpty) {
            await txn.insert('sync_conflicts', {
              'uid': ownerUid,
              'entidad': 'presupuesto',
              'sync_id': syncId,
              'remote_snapshot': encodeSyncSnapshot(data),
              'motivo':
                  'Eliminación remota frente a cambios locales pendientes.',
              'creado_en': DateTime.now().toIso8601String(),
            }, conflictAlgorithm: ConflictAlgorithm.replace);
            return;
          }
          await txn.delete(
            'presupuestos',
            where: 'id = ? AND owner_uid = ?',
            whereArgs: [localId, ownerUid],
          );
          await txn.delete(
            'sync_conflicts',
            where: 'uid = ? AND entidad = ? AND sync_id = ?',
            whereArgs: [ownerUid, 'presupuesto', syncId],
          );
        });
        continue;
      }
      final categorySyncId = data['categoria_sync_id'] as String?;
      if (categorySyncId == null) continue;
      await db.transaction((txn) async {
        final categories = await txn.query(
          'categorias',
          columns: ['id'],
          where: 'owner_uid = ? AND sync_id = ?',
          whereArgs: [ownerUid, categorySyncId],
          limit: 1,
        );
        if (categories.isEmpty) return;
        final existing = await txn.query(
          'presupuestos',
          where: 'owner_uid = ? AND sync_id = ?',
          whereArgs: [ownerUid, syncId],
          limit: 1,
        );
        final localId = existing.isEmpty ? null : existing.first['id'] as int;
        if (localId != null) {
          final pending = await txn.query(
            'sync_outbox',
            where: 'uid = ? AND entidad = ? AND registro_id = ?',
            whereArgs: [ownerUid, 'presupuesto', localId],
            limit: 1,
          );
          if (pending.isNotEmpty) return;
        }
        final dataMap = {
          'owner_uid': ownerUid,
          'sync_id': syncId,
          'categoria_id': categories.first['id'],
          'limite': (data['limite'] as num).toDouble(),
          'fecha_inicio': data['fecha_inicio'] as String,
          'fecha_fin': data['fecha_fin'] as String,
        };
        if (localId == null) {
          await txn.insert(
            'presupuestos',
            dataMap,
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        } else {
          await txn.update(
            'presupuestos',
            dataMap,
            where: 'id = ? AND owner_uid = ?',
            whereArgs: [localId, ownerUid],
          );
        }
        await txn.delete(
          'sync_conflicts',
          where: 'uid = ? AND entidad = ? AND sync_id = ?',
          whereArgs: [ownerUid, 'presupuesto', syncId],
        );
      });
    }
    _requireOwner(ownerUid);
  }

  // Crear presupuesto.
  Future<int> crearPresupuesto(
    Presupuesto presupuesto, {
    required String ownerUid,
  }) async {
    _requireOwner(ownerUid);
    final db = await databaseHelper.database;

    final datos = presupuesto.toMap()..remove('id');
    datos['owner_uid'] = ownerUid;
    datos['sync_id'] = presupuesto.syncId ?? newSyncId();
    final id = await db.transaction((txn) async {
      final category = await txn.query(
        'categorias',
        columns: ['sync_id'],
        where: 'id = ? AND owner_uid = ?',
        whereArgs: [presupuesto.categoriaId, ownerUid],
        limit: 1,
      );
      if (category.isEmpty) {
        throw StateError('La categoría no pertenece al usuario actual.');
      }
      final syncData = Map<String, dynamic>.from(datos)
        ..['categoria_sync_id'] = category.first['sync_id'];
      final localId = await txn.insert(
        'presupuestos',
        datos,
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
      await _enqueue(
        txn,
        uid: ownerUid,
        operation: 'crear',
        localId: localId,
        data: syncData,
      );
      return localId;
    });
    _kickSync(ownerUid);
    return id;
  }

  // Actualizar presupuesto.
  Future<int> actualizarPresupuesto(
    Presupuesto presupuesto, {
    required String ownerUid,
  }) async {
    _requireOwner(ownerUid);
    if (presupuesto.id == null) {
      throw ArgumentError('El presupuesto necesita un ID');
    }
    if (presupuesto.syncId == null) {
      throw StateError('El presupuesto no tiene una identidad sincronizable');
    }

    final db = await databaseHelper.database;
    final datos = presupuesto.toMap()..remove('id');
    datos['owner_uid'] = ownerUid;
    datos['sync_id'] = presupuesto.syncId;

    final updated = await db.transaction((txn) async {
      final category = await txn.query(
        'categorias',
        columns: ['sync_id'],
        where: 'id = ? AND owner_uid = ?',
        whereArgs: [presupuesto.categoriaId, ownerUid],
        limit: 1,
      );
      if (category.isEmpty) {
        throw StateError('La categoría no pertenece al usuario actual.');
      }
      final syncData = Map<String, dynamic>.from(datos)
        ..['categoria_sync_id'] = category.first['sync_id'];
      final count = await txn.update(
        'presupuestos',
        datos,
        where: 'id = ? AND owner_uid = ?',
        whereArgs: [presupuesto.id, ownerUid],
      );
      if (count > 0) {
        await _enqueue(
          txn,
          uid: ownerUid,
          operation: 'actualizar',
          localId: presupuesto.id!,
          data: syncData,
        );
      }
      return count;
    });
    if (updated > 0) _kickSync(ownerUid);
    return updated;
  }

  // Eliminar presupuesto.
  Future<int> eliminarPresupuesto(int id, {required String ownerUid}) async {
    _requireOwner(ownerUid);
    final db = await databaseHelper.database;
    final deleted = await db.transaction((txn) async {
      final rows = await txn.query(
        'presupuestos',
        where: 'id = ? AND owner_uid = ?',
        whereArgs: [id, ownerUid],
        limit: 1,
      );
      if (rows.isEmpty) return 0;
      final row = rows.first;
      final count = await txn.delete(
        'presupuestos',
        where: 'id = ? AND owner_uid = ?',
        whereArgs: [id, ownerUid],
      );
      if (count > 0) {
        await _enqueue(
          txn,
          uid: ownerUid,
          operation: 'eliminar',
          localId: id,
          data: {'sync_id': row['sync_id']},
        );
      }
      return count;
    });
    if (deleted > 0) _kickSync(ownerUid);
    return deleted;
  }

  // Calcular cuánto se ha gastado en una categoría.
  Future<double> calcularGastado({
    required String ownerUid,
    required int categoriaId,
    required DateTime fechaInicio,
    required DateTime fechaFin,
  }) async {
    _requireOwner(ownerUid);
    final db = await databaseHelper.database;

    final resultado = await db.rawQuery(
      '''
      SELECT COALESCE(SUM(monto), 0) AS total
      FROM gastos
      WHERE categoria_id = ?
      AND owner_uid = ?
      AND fecha >= ?
      AND fecha <= ?
      ''',
      [
        categoriaId,
        ownerUid,
        fechaInicio.toIso8601String(),
        fechaFin.toIso8601String(),
      ],
    );

    _requireOwner(ownerUid);
    return (resultado.first['total'] as num).toDouble();
  }

  void _requireOwner(String uid) {
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      throw StateError(
        'La sesión no coincide con el propietario del presupuesto.',
      );
    }
  }

  void _kickSync(String uid) {
    if (FirebaseAuth.instance.currentUser?.uid == uid) {
      syncService.sincronizarPendientes();
    }
  }

  Future<void> _enqueue(
    DatabaseExecutor txn, {
    required String uid,
    required String operation,
    required int localId,
    required Map<String, dynamic> data,
  }) async {
    await txn.insert('sync_outbox', {
      'uid': uid,
      'entidad': 'presupuesto',
      'operacion': operation,
      'registro_id': localId,
      'datos': jsonEncode(data),
      'creado_en': DateTime.now().toIso8601String(),
    });
  }
}
