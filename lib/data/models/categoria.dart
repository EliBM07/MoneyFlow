
class Categoria {
  final int? id;
  final String? ownerUid;
  final String? syncId;
  final String nombre;
  final String icono;

  Categoria({
    this.id,
    this.ownerUid,
    this.syncId,
    required this.nombre,
    required this.icono,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'owner_uid': ownerUid,
      'sync_id': syncId,
      'nombre': nombre,
      'icono': icono,
    };
  }

  factory Categoria.fromMap(Map<String, dynamic> map) {
    return Categoria(
      id: map['id'] as int?,
      ownerUid: map['owner_uid'] as String?,
      syncId: map['sync_id'] as String?,
      nombre: map['nombre'] as String,
      icono: map['icono'] as String,
    );
  }
}
