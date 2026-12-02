import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../../data/database/database_helper.dart';
import 'firestore_service.dart';

class SyncService {
  final DatabaseHelper databaseHelper;
  final FirestoreService firestoreService;
  final FirebaseAuth auth;
  final Connectivity connectivity;

  bool _sincronizando = false;

  SyncService({
    DatabaseHelper? databaseHelper,
    FirestoreService? firestoreService,
    FirebaseAuth? auth,
    Connectivity? connectivity,
  }) : databaseHelper = databaseHelper ?? DatabaseHelper.instance,
       firestoreService = firestoreService ?? FirestoreService(),
       auth = auth ?? FirebaseAuth.instance,
       connectivity = connectivity ?? Connectivity();

  Future<bool> get _hayConexion async {
    final estados = await connectivity.checkConnectivity();
    return estados.any((estado) => estado != ConnectivityResult.none);
  }

  Future<void> agregarPendiente({
    required String entidad,
    required String operacion,
    required int registroId,
    Map<String, dynamic>? datos,
  }) async {
    final usuario = auth.currentUser;

    if (usuario == null) {
      throw Exception('No hay usuario autenticado');
    }

    final db = await databaseHelper.database;

    await db.insert('sync_outbox', {
      'entidad': entidad,
      'operacion': operacion,
      'registro_id': registroId,
      'datos': datos == null ? null : jsonEncode(datos),
      'creado_en': DateTime.now().toIso8601String(),
      'uid': usuario.uid,
    });

    await sincronizarPendientes();
  }

  Future<void> sincronizarPendientes() async {
    if (_sincronizando) return;

    final usuario = auth.currentUser;

    if (usuario == null) return;

    if (!await _hayConexion || auth.currentUser?.uid != usuario.uid) return;

    _sincronizando = true;

    try {
      final db = await databaseHelper.database;

      final pendientes = await db.query(
        'sync_outbox',
        where: 'uid = ?',
        whereArgs: [usuario.uid],
        orderBy: 'id ASC',
      );
      pendientes.sort((a, b) {
        int prioridad(Object? entidad) => switch (entidad) {
          'categoria' => 0,
          'gasto' => 1,
          'presupuesto' => 2,
          _ => 3,
        };
        return prioridad(a['entidad']).compareTo(prioridad(b['entidad']));
      });

      for (final pendiente in pendientes) {
        if (auth.currentUser?.uid != usuario.uid) break;

        try {
          final entidad = pendiente['entidad'] as String;
          final operacion = pendiente['operacion'] as String;
          final registroId = pendiente['registro_id'] as int;

          final datosJson = pendiente['datos'] as String?;

          final datos = datosJson == null
              ? <String, dynamic>{}
              : Map<String, dynamic>.from(jsonDecode(datosJson) as Map);

          switch (entidad) {
            case 'gasto':
              switch (operacion) {
                case 'crear':
                case 'actualizar':
                  await firestoreService.guardarGasto(
                    localId: registroId,
                    datos: datos,
                  );
                case 'eliminar':
                  await firestoreService.eliminarGasto(
                    registroId,
                    syncId: datos['sync_id'] as String?,
                    remoteLegacyId: datos['remote_legacy_id'] as String?,
                  );
                default:
                  throw StateError(
                    'Operación de gasto desconocida: $operacion',
                  );
              }
            case 'categoria':
              if (operacion == 'eliminar') {
                await firestoreService.eliminarCategoria(
                  datos['sync_id'] as String,
                );
              } else if (operacion == 'crear' || operacion == 'actualizar') {
                await firestoreService.guardarCategoria(
                  syncId: datos['sync_id'] as String,
                  data: datos,
                );
              } else {
                throw StateError(
                  'Operación de categoría desconocida: $operacion',
                );
              }
            case 'presupuesto':
              if (operacion == 'eliminar') {
                await firestoreService.eliminarPresupuesto(
                  datos['sync_id'] as String,
                );
              } else if (operacion == 'crear' || operacion == 'actualizar') {
                await firestoreService.guardarPresupuesto(
                  syncId: datos['sync_id'] as String,
                  data: datos,
                );
              } else {
                throw StateError(
                  'Operación de presupuesto desconocida: $operacion',
                );
              }
            default:
              throw StateError('Entidad desconocida: $entidad');
          }

          await db.delete(
            'sync_outbox',
            where: 'id = ? AND uid = ?',
            whereArgs: [pendiente['id'], usuario.uid],
          );
        } catch (e) {
          debugPrint('Pendiente ${pendiente['id']} no sincronizado: $e');
          await db.rawUpdate(
            'UPDATE sync_outbox SET intentos = intentos + 1, ultimo_error = ? WHERE id = ? AND uid = ?',
            ['$e', pendiente['id'], usuario.uid],
          );
          break;
        }
      }
    } catch (e) {
      debugPrint('Error en sincronización: $e');
    } finally {
      _sincronizando = false;
    }
  }
}
