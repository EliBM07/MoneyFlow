import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class FirestoreService {
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  FirestoreService({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : _firestore = firestore ?? FirebaseFirestore.instance,
      _auth = auth ?? FirebaseAuth.instance;

  String get _uid {
    final user = _auth.currentUser;

    if (user == null) {
      throw Exception('No hay un usuario autenticado');
    }

    return user.uid;
  }

  CollectionReference<Map<String, dynamic>> get _gastos =>
      _firestore.collection('users').doc(_uid).collection('gastos');

  CollectionReference<Map<String, dynamic>> _collection(String entity) =>
      _firestore.collection('users').doc(_uid).collection(entity);

  Future<void> guardarCategoria({
    required String syncId,
    required Map<String, dynamic> data,
  }) async {
    final uid = _uid;
    if (syncId.isEmpty) throw StateError('Categoría sin sync_id.');
    final collection = _collection('categorias');
    final remoteData = Map<String, dynamic>.from(data)
      ..remove('owner_uid')
      ..remove('id');
    await collection.doc(syncId).set({
      ...remoteData,
      'sync_id': syncId,
      'uid': uid,
      'deleted': false,
      'actualizadoEn': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    if (_auth.currentUser?.uid != uid) {
      throw StateError('La cuenta cambió durante la escritura.');
    }
  }

  Future<void> eliminarCategoria(String syncId) async {
    final uid = _uid;
    await _collection('categorias').doc(syncId).set({
      'sync_id': syncId,
      'uid': uid,
      'deleted': true,
      'actualizadoEn': FieldValue.serverTimestamp(),
    });
    if (_auth.currentUser?.uid != uid) {
      throw StateError('La cuenta cambió durante la eliminación.');
    }
  }

  Future<void> guardarPresupuesto({
    required String syncId,
    required Map<String, dynamic> data,
  }) async {
    final uid = _uid;
    if (syncId.isEmpty || data['categoria_sync_id'] == null) {
      throw StateError('Presupuesto sin identidad o categoría sincronizable.');
    }
    final remoteData = Map<String, dynamic>.from(data)
      ..remove('owner_uid')
      ..remove('id')
      ..remove('categoria_id');
    await _collection('presupuestos').doc(syncId).set({
      ...remoteData,
      'sync_id': syncId,
      'uid': uid,
      'deleted': false,
      'actualizadoEn': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    if (_auth.currentUser?.uid != uid) {
      throw StateError('La cuenta cambió durante la escritura.');
    }
  }

  Future<void> eliminarPresupuesto(String syncId) async {
    final uid = _uid;
    await _collection('presupuestos').doc(syncId).set({
      'sync_id': syncId,
      'uid': uid,
      'deleted': true,
      'actualizadoEn': FieldValue.serverTimestamp(),
    });
    if (_auth.currentUser?.uid != uid) {
      throw StateError('La cuenta cambió durante la eliminación.');
    }
  }

  // CREATE
  Future<void> guardarGasto({
    required int localId,
    required Map<String, dynamic> datos,
  }) async {
    final uid = _uid;
    final collection = _gastos;
    final legacyId = datos['remote_legacy_id'] as String?;
    final syncId = datos['sync_id'] as String?;
    if (syncId == null || syncId.isEmpty) {
      throw StateError(
        'El gasto no tiene sync_id; se rechaza la escritura remota.',
      );
    }
    final remoteData = Map<String, dynamic>.from(datos)
      ..remove('id')
      ..remove('owner_uid')
      ..remove('remote_legacy_id')
      ..remove('categoria_id')
      ..remove('imagen_comprobante');
    await collection.doc(syncId).set({
      ...remoteData,
      'categoria_sync_id': datos['categoria_sync_id'],
      'legacy_document_id': legacyId,
      'uid': uid,
      'deleted': false,
      'actualizadoEn': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    if (legacyId != null && legacyId != syncId) {
      await collection.doc(legacyId).set({
        'legacy_document_id': legacyId,
        'superseded_by_sync_id': syncId,
        'uid': uid,
        'deleted': true,
        'actualizadoEn': FieldValue.serverTimestamp(),
      });
    }
    if (_auth.currentUser?.uid != uid) {
      throw StateError('La cuenta cambió durante la escritura remota.');
    }
  }

  Future<List<Map<String, dynamic>>> obtenerGastos() async {
    final uid = _uid;
    final collection = _gastos;
    final resultado = await collection.get();
    if (_auth.currentUser?.uid != uid) {
      throw StateError('La cuenta cambió durante la descarga.');
    }

    return resultado.docs.map((doc) {
      return {...doc.data(), 'documentId': doc.id};
    }).toList();
  }

  Future<List<Map<String, dynamic>>> obtenerColeccion(String nombre) async {
    final uid = _uid;
    final resultado = await _collection(nombre).get();
    if (_auth.currentUser?.uid != uid) {
      throw StateError('La cuenta cambió durante la descarga.');
    }
    return resultado.docs
        .map((doc) => {...doc.data(), 'documentId': doc.id})
        .toList();
  }

  Future<void> actualizarGasto({
    required int localId,
    required Map<String, dynamic> datos,
  }) async {
    await guardarGasto(localId: localId, datos: datos);
  }

  Future<void> eliminarGasto(
    int localId, {
    String? syncId,
    String? remoteLegacyId,
  }) async {
    final uid = _uid;
    final collection = _gastos;
    if (syncId == null || syncId.isEmpty) {
      if (remoteLegacyId == null) {
        throw StateError('No se puede eliminar remotamente sin sync_id.');
      }
      await collection.doc(remoteLegacyId).set({
        'legacy_document_id': remoteLegacyId,
        'uid': uid,
        'deleted': true,
        'actualizadoEn': FieldValue.serverTimestamp(),
      });
    } else {
      await collection.doc(syncId).set({
        'sync_id': syncId,
        'uid': uid,
        'deleted': true,
        'actualizadoEn': FieldValue.serverTimestamp(),
      });
      if (remoteLegacyId != null && remoteLegacyId != syncId) {
        await collection.doc(remoteLegacyId).set({
          'legacy_document_id': remoteLegacyId,
          'uid': uid,
          'deleted': true,
          'actualizadoEn': FieldValue.serverTimestamp(),
        });
      }
    }
    if (_auth.currentUser?.uid != uid) {
      throw StateError('La cuenta cambió durante la eliminación remota.');
    }
  }
}
