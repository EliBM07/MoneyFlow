
class Gasto {
  final int? id;
  final String? ownerUid;
  final String? syncId;
  final String? remoteLegacyId;
  final String titulo;
  final double monto;
  final String descripcion;
  final int categoriaId;
  final DateTime fecha;
  final String? imagenComprobante;

  Gasto({
    this.id,
    this.ownerUid,
    this.syncId,
    this.remoteLegacyId,
    required this.titulo,
    required this.monto,
    required this.descripcion,
    required this.categoriaId,
    required this.fecha,
    this.imagenComprobante,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'owner_uid': ownerUid,
      'sync_id': syncId,
      'remote_legacy_id': remoteLegacyId,
      'titulo': titulo,
      'monto': monto,
      'descripcion': descripcion,
      'categoria_id': categoriaId,
      'fecha': fecha.toIso8601String(),
      'imagen_comprobante': imagenComprobante,
    };
  }

  factory Gasto.fromMap(Map<String, dynamic> map) {
    return Gasto(
      id: map['id'] as int?,
      ownerUid: map['owner_uid'] as String?,
      syncId: map['sync_id'] as String?,
      remoteLegacyId: map['remote_legacy_id'] as String?,
      titulo: map['titulo'] as String,
      monto: (map['monto'] as num).toDouble(),
      descripcion: map['descripcion'] as String,
      categoriaId: map['categoria_id'] as int,
      fecha: DateTime.parse(map['fecha'] as String),
      imagenComprobante:
      map['imagen_comprobante'] as String?,
    );
  }
}
