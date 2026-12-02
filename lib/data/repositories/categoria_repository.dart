import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../database/database_helper.dart';
import '../models/categoria.dart';
import '../../core/utils/sync_identity.dart';
import '../../core/utils/sync_snapshot.dart';
import '../../core/services/sync_service.dart';

class CategoriaRepository {
  final DatabaseHelper databaseHelper;
  final SyncService syncService;

  CategoriaRepository({
    DatabaseHelper? databaseHelper,
    SyncService? syncService,
  }) : databaseHelper = databaseHelper ?? DatabaseHelper.instance,
       syncService = syncService ?? SyncService();

  Future<List<Categoria>> obtenerCategorias({required String ownerUid}) async {
    _requireOwner(ownerUid);
    final db = await databaseHelper.database;

    var resultado = await db.query(
      'categorias',
      where: 'owner_uid = ?',
      whereArgs: [ownerUid],
      orderBy: 'nombre ASC',
    );

    if (resultado.isEmpty) {
      await db.transaction((txn) async {
        final existentes = await txn.query(
          'categorias',
          columns: ['id'],
          where: 'owner_uid = ?',
          whereArgs: [ownerUid],
          limit: 1,
        );
        if (existentes.isNotEmpty) return;

        const defaults = [
          ('Alimentación', 'restaurant'),
          ('Transporte', 'directions_car'),
          ('Salud', 'medical_services'),
          ('Entretenimiento', 'movie'),
          ('Educación', 'school'),
          ('Otros', 'category'),
        ];
        for (final (nombre, icono) in defaults) {
          final syncId = stableSyncId(ownerUid, 'default:$nombre');
          final row = {
            'owner_uid': ownerUid,
            'sync_id': syncId,
            'nombre': nombre,
            'icono': icono,
          };
          final localId = await txn.insert(
            'categorias',
            row,
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          await _enqueue(
            txn,
            uid: ownerUid,
            operation: 'crear',
            localId: localId,
            data: row,
          );
        }
      });

      resultado = await db.query(
        'categorias',
        where: 'owner_uid = ?',
        whereArgs: [ownerUid],
        orderBy: 'nombre ASC',
      );
    }

    _requireOwner(ownerUid);
    return resultado.map((map) => Categoria.fromMap(map)).toList();
  }

  Future<void> sincronizarDesdeFirestore({required String ownerUid}) async {
    _requireOwner(ownerUid);
    final remoto = await syncService.firestoreService.obtenerColeccion(
      'categorias',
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
            'categorias',
            columns: ['id'],
            where: 'owner_uid = ? AND sync_id = ?',
            whereArgs: [ownerUid, syncId],
            limit: 1,
          );
          if (local.isEmpty) {
            await txn.delete(
              'sync_conflicts',
              where: 'uid = ? AND entidad = ? AND sync_id = ?',
              whereArgs: [ownerUid, 'categoria', syncId],
            );
            return;
          }
          final localId = local.single['id'] as int;
          final pending = await txn.query(
            'sync_outbox',
            columns: ['id'],
            where: 'uid = ? AND entidad = ? AND registro_id = ?',
            whereArgs: [ownerUid, 'categoria', localId],
            limit: 1,
          );
          final expenses = await txn.query(
            'gastos',
            columns: ['id'],
            where: 'owner_uid = ? AND categoria_id = ?',
            whereArgs: [ownerUid, localId],
            limit: 1,
          );
          final budgets = await txn.query(
            'presupuestos',
            columns: ['id'],
            where: 'owner_uid = ? AND categoria_id = ?',
            whereArgs: [ownerUid, localId],
            limit: 1,
          );
          if (pending.isNotEmpty || expenses.isNotEmpty || budgets.isNotEmpty) {
            await txn.insert('sync_conflicts', {
              'uid': ownerUid,
              'entidad': 'categoria',
              'sync_id': syncId,
              'remote_snapshot': encodeSyncSnapshot(data),
              'motivo': pending.isNotEmpty
                  ? 'Eliminación remota frente a cambios locales pendientes.'
                  : 'La categoría remota está en uso por registros locales.',
              'creado_en': DateTime.now().toIso8601String(),
            }, conflictAlgorithm: ConflictAlgorithm.replace);
            return;
          }
          await txn.delete(
            'categorias',
            where: 'id = ? AND owner_uid = ?',
            whereArgs: [localId, ownerUid],
          );
          await txn.delete(
            'sync_conflicts',
            where: 'uid = ? AND entidad = ? AND sync_id = ?',
            whereArgs: [ownerUid, 'categoria', syncId],
          );
        });
        continue;
      }
      final nombre = data['nombre'] as String?;
      final icono = data['icono'] as String?;
      if (nombre == null || icono == null) continue;
      await db.transaction((txn) async {
        final local = await txn.query(
          'categorias',
          where: 'owner_uid = ? AND sync_id = ?',
          whereArgs: [ownerUid, syncId],
          limit: 1,
        );
        if (local.isNotEmpty) {
          final localId = local.first['id'] as int;
          final pending = await txn.query(
            'sync_outbox',
            where: 'uid = ? AND entidad = ? AND registro_id = ?',
            whereArgs: [ownerUid, 'categoria', localId],
            limit: 1,
          );
          if (pending.isNotEmpty) return;
          await txn.update(
            'categorias',
            {'nombre': nombre, 'icono': icono},
            where: 'id = ? AND owner_uid = ?',
            whereArgs: [localId, ownerUid],
          );
        } else {
          await txn.insert('categorias', {
            'owner_uid': ownerUid,
            'sync_id': syncId,
            'nombre': nombre,
            'icono': icono,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        await txn.delete(
          'sync_conflicts',
          where: 'uid = ? AND entidad = ? AND sync_id = ?',
          whereArgs: [ownerUid, 'categoria', syncId],
        );
      });
    }
    _requireOwner(ownerUid);
  }

  Future<int> crearCategoria(
    Categoria categoria, {
    required String ownerUid,
  }) async {
    _requireOwner(ownerUid);
    final db = await databaseHelper.database;

    final datos = categoria.toMap()..remove('id');
    datos['owner_uid'] = ownerUid;
    datos['sync_id'] = categoria.syncId ?? newSyncId();

    datos['sync_id'] ??= newSyncId();
    final id = await db.transaction((txn) async {
      final localId = await txn.insert(
        'categorias',
        datos,
        conflictAlgorithm: ConflictAlgorithm.abort,
      );
      await _enqueue(
        txn,
        uid: ownerUid,
        operation: 'crear',
        localId: localId,
        data: datos,
      );
      return localId;
    });
    _kickSync(ownerUid);
    return id;
  }

  Future<int> actualizarCategoria(
    Categoria categoria, {
    required String ownerUid,
  }) async {
    _requireOwner(ownerUid);
    if (categoria.id == null) {
      throw ArgumentError('La categoría necesita un ID para actualizarse');
    }
    if (categoria.syncId == null) {
      throw StateError('La categoría no tiene una identidad sincronizable');
    }

    final db = await databaseHelper.database;
    final datos = categoria.toMap()..remove('id');
    datos['owner_uid'] = ownerUid;
    datos['sync_id'] = categoria.syncId;

    final updated = await db.transaction((txn) async {
      final count = await txn.update(
        'categorias',
        datos,
        where: 'id = ? AND owner_uid = ?',
        whereArgs: [categoria.id, ownerUid],
      );
      if (count > 0) {
        await _enqueue(
          txn,
          uid: ownerUid,
          operation: 'actualizar',
          localId: categoria.id!,
          data: datos,
        );
      }
      return count;
    });
    if (updated > 0) _kickSync(ownerUid);
    return updated;
  }

  Future<int> eliminarCategoria(int id, {required String ownerUid}) async {
    _requireOwner(ownerUid);
    final db = await databaseHelper.database;
    final deleted = await db.transaction((txn) async {
      final rows = await txn.query(
        'categorias',
        where: 'id = ? AND owner_uid = ?',
        whereArgs: [id, ownerUid],
        limit: 1,
      );
      if (rows.isEmpty) return 0;
      final refs = await txn.query(
        'gastos',
        columns: ['id'],
        where: 'categoria_id = ? AND owner_uid = ?',
        whereArgs: [id, ownerUid],
        limit: 1,
      );
      final budgetRefs = await txn.query(
        'presupuestos',
        columns: ['id'],
        where: 'categoria_id = ? AND owner_uid = ?',
        whereArgs: [id, ownerUid],
        limit: 1,
      );
      if (refs.isNotEmpty || budgetRefs.isNotEmpty) {
        throw StateError(
          'No se puede eliminar una categoría que tiene gastos o presupuestos asociados.',
        );
      }
      final row = rows.first;
      final count = await txn.delete(
        'categorias',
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

  void _requireOwner(String uid) {
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      throw StateError(
        'La sesión no coincide con el propietario de la categoría.',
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
      'entidad': 'categoria',
      'operacion': operation,
      'registro_id': localId,
      'datos': jsonEncode(data),
      'creado_en': DateTime.now().toIso8601String(),
    });
  }
}
