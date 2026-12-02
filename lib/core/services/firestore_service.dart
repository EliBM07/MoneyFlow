
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class FirestoreService {
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  FirestoreService({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  })  : _firestore = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance;

  String get _uid {
    final user = _auth.currentUser;

    if (user == null) {
      throw Exception('No hay un usuario autenticado');
    }

    return user.uid;
  }

  CollectionReference<Map<String, dynamic>> get _gastos =>
      _firestore
          .collection('users')
          .doc(_uid)
          .collection('gastos');

  // CREATE
  Future<void> guardarGasto({
    required int localId,
    required Map<String, dynamic> datos,
  }) async {
    await _gastos.doc(localId.toString()).set({
      ...datos,
      'localId': localId,
      'uid': _uid,
      'actualizadoEn': FieldValue.serverTimestamp(),
    });
  }

  Future<List<Map<String, dynamic>>> obtenerGastos() async {
    final resultado = await _gastos.get();

    return resultado.docs.map((doc) {
      return {
        ...doc.data(),
        'documentId': doc.id,
      };
    }).toList();
  }


  Future<void> actualizarGasto({
    required int localId,
    required Map<String, dynamic> datos,
  }) async {
    await _gastos.doc(localId.toString()).set({
      ...datos,
      'localId': localId,
      'uid': _uid,
      'actualizadoEn': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> eliminarGasto(int localId) async {
    await _gastos.doc(localId.toString()).delete();
  }
}
