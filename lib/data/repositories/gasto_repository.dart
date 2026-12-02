import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../database/database_helper.dart';
import '../models/gasto.dart';
import '../../core/services/sync_service.dart';
import '../../core/utils/sync_identity.dart';
import '../../core/utils/sync_snapshot.dart';

class GastoRepository {
  final DatabaseHelper databaseHelper;
  final SyncService syncService;

  GastoRepository({DatabaseHelper? databaseHelper, SyncService? syncService})
    : databaseHelper = databaseHelper ?? DatabaseHelper.instance,
      syncService = syncService ?? SyncService();

  // CREATE
  Future<int> crearGasto(Gasto gasto, {required String ownerUid}) async {
    _requireCurrentOwner(ownerUid);
    final db = await databaseHelper.database;
    final datos = gasto.toMap()
      ..remove('id')
      ..['owner_uid'] = ownerUid
      ..['sync_id'] = gasto.syncId ?? newSyncId();

    final id = await db.transaction((txn) async {
      final categoria = await txn.query(
        'categorias',
        columns: ['id', 'sync_id'],
        where: 'id = ? AND owner_uid = ?',
        whereArgs: [gasto.categoriaId, ownerUid],
        limit: 1,
      );
      if (categoria.isEmpty) {
        throw StateError('La categoría no pertenece al usuario actual.');
      }
      final syncData = Map<String, dynamic>.from(datos)
        ..['categoria_sync_id'] = categoria.first['sync_id'];
      final insertedId = await txn.insert(
        'gastos',
        datos,
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
      await _enqueue(
        txn,
        uid: ownerUid,
        operation: 'crear',
        localId: insertedId,
        data: syncData,
      );
      return insertedId;
    });
    if (syncService.auth.currentUser?.uid == ownerUid) {
      syncService.sincronizarPendientes();
    }

    return id;
  }

  // READ: Consultar gastos locales.
  Future<List<Gasto>> obtenerGastos({required String ownerUid}) async {
    _requireCurrentOwner(ownerUid);
    final db = await databaseHelper.database;

    final resultado = await db.query(
      'gastos',
      where: 'owner_uid = ?',
      whereArgs: [ownerUid],
      orderBy: 'fecha DESC, id DESC',
    );

    _requireCurrentOwner(ownerUid);
    return resultado.map((map) => Gasto.fromMap(map)).toList();
  }

  // READ: Consultar un gasto por ID.
  Future<Gasto?> obtenerGastoPorId(int id, {required String ownerUid}) async {
    _requireCurrentOwner(ownerUid);
    final db = await databaseHelper.database;

    final resultado = await db.query(
      'gastos',
      where: 'id = ? AND owner_uid = ?',
      whereArgs: [id, ownerUid],
      limit: 1,
    );

    _requireCurrentOwner(ownerUid);
    if (resultado.isEmpty) return null;

    return Gasto.fromMap(resultado.first);
  }

  // Descargar gastos de Firestore y guardarlos en SQLite.
  Future<void> sincronizarDesdeFirestore({required String ownerUid}) async {
    _requireCurrentOwner(ownerUid);
    final db = await databaseHelper.database;

    try {
      final gastosNube = await syncService.firestoreService.obtenerGastos();
      final remoteLiveSyncIds = gastosNube
          .where((data) => data['deleted'] != true)
          .map(
            (data) =>
                data['sync_id'] as String? ?? data['documentId'] as String?,
          )
          .whereType<String>()
          .toSet();

      for (final datos in gastosNube) {
        _requireCurrentOwner(ownerUid);
        final documentId = datos['documentId'] as String?;
        if (documentId == null) continue;
        if (datos['deleted'] == true) {
          final supersededBy = datos['superseded_by_sync_id'] as String?;
          if (supersededBy != null &&
              remoteLiveSyncIds.contains(supersededBy)) {
            continue;
          }
          final syncId = datos['sync_id'] as String?;
          final legacyId = datos['legacy_document_id'] as String? ?? documentId;
          final rows = await db.query(
            'gastos',
            where: syncId != null
                ? 'owner_uid = ? AND sync_id = ?'
                : 'owner_uid = ? AND remote_legacy_id = ?',
            whereArgs: [ownerUid, syncId ?? legacyId],
            limit: 1,
          );
          if (rows.isEmpty) continue;
          final local = rows.single;
          final localId = local['id'] as int;
          final localSyncId = local['sync_id'] as String;
          final pending = await db.query(
            'sync_outbox',
            columns: ['id'],
            where: 'uid = ? AND entidad = ? AND registro_id = ?',
            whereArgs: [ownerUid, 'gasto', localId],
            limit: 1,
          );
          if (pending.isNotEmpty) {
            await db.insert('sync_conflicts', {
              'uid': ownerUid,
              'entidad': 'gasto',
              'sync_id': localSyncId,
              'remote_snapshot': encodeSyncSnapshot(datos),
              'motivo':
                  'Eliminación remota frente a cambios locales pendientes.',
              'creado_en': DateTime.now().toIso8601String(),
            }, conflictAlgorithm: ConflictAlgorithm.replace);
            continue;
          }
          await db.transaction((txn) async {
            await txn.delete(
              'gastos',
              where: 'id = ? AND owner_uid = ?',
              whereArgs: [localId, ownerUid],
            );
            await txn.delete(
              'sync_conflicts',
              where: 'uid = ? AND entidad = ? AND sync_id = ?',
              whereArgs: [ownerUid, 'gasto', localSyncId],
            );
          });
          continue;
        }
        final categorySyncId = datos['categoria_sync_id'] as String?;
        // Never map a remote numeric category ID to a device-local row. Those
        // IDs can collide across devices and point at a different category.
        if (categorySyncId == null) continue;
        final categorias = await db.query(
          'categorias',
          columns: ['id'],
          where: 'sync_id = ? AND owner_uid = ?',
          whereArgs: [categorySyncId, ownerUid],
          limit: 1,
        );
        if (categorias.isEmpty) continue;

        final remoteSyncId = datos['sync_id'] as String?;
        final remoteLegacyId =
            datos['legacy_document_id'] as String? ??
            (remoteSyncId == null ? documentId : null);
        final existingRows = await db.query(
          'gastos',
          where: remoteLegacyId != null
              ? 'owner_uid = ? AND remote_legacy_id = ?'
              : 'owner_uid = ? AND sync_id = ?',
          whereArgs: [ownerUid, remoteLegacyId ?? remoteSyncId],
          limit: 1,
        );
        final existing = existingRows.isEmpty ? null : existingRows.first;
        final existingLocalId = existing?['id'] as int?;

        if (existingLocalId != null) {
          final pendientes = await db.query(
            'sync_outbox',
            where: 'entidad = ? AND registro_id = ? AND uid = ?',
            whereArgs: ['gasto', existingLocalId, ownerUid],
            limit: 1,
          );

          if (pendientes.isNotEmpty) continue;
        }

        final gasto = Gasto(
          id: existingLocalId,
          ownerUid: ownerUid,
          syncId:
              existing?['sync_id'] as String? ?? remoteSyncId ?? newSyncId(),
          remoteLegacyId: remoteLegacyId,
          titulo: datos['titulo'] as String,
          monto: (datos['monto'] as num).toDouble(),
          descripcion: datos['descripcion'] as String? ?? '',
          categoriaId: categorias.first['id'] as int,
          fecha: DateTime.parse(datos['fecha'] as String),
          imagenComprobante: existing?['imagen_comprobante'] as String?,
        );

        if (existing != null) {
          await db.update(
            'gastos',
            gasto.toMap()..remove('id'),
            where: 'id = ? AND owner_uid = ?',
            whereArgs: [existingLocalId, ownerUid],
          );
        } else {
          await db.insert(
            'gastos',
            gasto.toMap()..remove('id'),
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        await db.delete(
          'sync_conflicts',
          where: 'uid = ? AND entidad = ? AND sync_id = ?',
          whereArgs: [ownerUid, 'gasto', gasto.syncId],
        );
      }
      _requireCurrentOwner(ownerUid);
    } catch (e) {
      debugPrint('Error al descargar gastos de Firestore: $e');
      rethrow;
    }
  }

  // UPDATE
  Future<int> actualizarGasto(Gasto gasto, {required String ownerUid}) async {
    _requireCurrentOwner(ownerUid);
    if (gasto.id == null) {
      throw ArgumentError('El gasto necesita un ID para actualizarse');
    }
    if (gasto.syncId == null) {
      throw StateError('El gasto no tiene una identidad sincronizable');
    }

    final db = await databaseHelper.database;
    final datos = gasto.toMap()..remove('id');
    datos['owner_uid'] = ownerUid;
    datos['sync_id'] = gasto.syncId;

    final resultado = await db.transaction((txn) async {
      final categoria = await txn.query(
        'categorias',
        columns: ['id', 'sync_id'],
        where: 'id = ? AND owner_uid = ?',
        whereArgs: [gasto.categoriaId, ownerUid],
        limit: 1,
      );
      if (categoria.isEmpty) {
        throw StateError('La categoría no pertenece al usuario actual.');
      }
      final syncData = Map<String, dynamic>.from(datos)
        ..['categoria_sync_id'] = categoria.first['sync_id'];
      final updated = await txn.update(
        'gastos',
        datos,
        where: 'id = ? AND owner_uid = ?',
        whereArgs: [gasto.id, ownerUid],
      );
      if (updated > 0) {
        await _enqueue(
          txn,
          uid: ownerUid,
          operation: 'actualizar',
          localId: gasto.id!,
          data: syncData,
        );
      }
      return updated;
    });

    if (resultado > 0 && syncService.auth.currentUser?.uid == ownerUid) {
      syncService.sincronizarPendientes();
    }

    return resultado;
  }

  // DELETE
  Future<int> eliminarGasto(int id, {required String ownerUid}) async {
    _requireCurrentOwner(ownerUid);
    final db = await databaseHelper.database;

    final resultado = await db.transaction((txn) async {
      final rows = await txn.query(
        'gastos',
        where: 'id = ? AND owner_uid = ?',
        whereArgs: [id, ownerUid],
        limit: 1,
      );
      if (rows.isEmpty) return 0;
      final row = rows.first;
      final deleted = await txn.delete(
        'gastos',
        where: 'id = ? AND owner_uid = ?',
        whereArgs: [id, ownerUid],
      );
      if (deleted > 0) {
        await _enqueue(
          txn,
          uid: ownerUid,
          operation: 'eliminar',
          localId: id,
          data: {
            'sync_id': row['sync_id'],
            'remote_legacy_id': row['remote_legacy_id'],
          },
        );
      }
      return deleted;
    });
    if (resultado > 0 && syncService.auth.currentUser?.uid == ownerUid) {
      syncService.sincronizarPendientes();
    }

    return resultado;
  }

  void _requireCurrentOwner(String ownerUid) {
    if (syncService.auth.currentUser?.uid != ownerUid) {
      throw StateError(
        'La sesión actual no coincide con el propietario del dato',
      );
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
      'entidad': 'gasto',
      'operacion': operation,
      'registro_id': localId,
      'datos': jsonEncode(data),
      'creado_en': DateTime.now().toIso8601String(),
    });
  }
}
