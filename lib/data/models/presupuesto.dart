
class Presupuesto {
  final int? id;
  final String? ownerUid;
  final String? syncId;
  final int categoriaId;
  final double limite;
  final DateTime fechaInicio;
  final DateTime fechaFin;

  Presupuesto({
    this.id,
    this.ownerUid,
    this.syncId,
    required this.categoriaId,
    required this.limite,
    required this.fechaInicio,
    required this.fechaFin,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'owner_uid': ownerUid,
      'sync_id': syncId,
      'categoria_id': categoriaId,
      'limite': limite,
      'fecha_inicio': fechaInicio.toIso8601String(),
      'fecha_fin': fechaFin.toIso8601String(),
    };
  }

  factory Presupuesto.fromMap(Map<String, dynamic> map) {
    return Presupuesto(
      id: map['id'] as int?,
      ownerUid: map['owner_uid'] as String?,
      syncId: map['sync_id'] as String?,
      categoriaId: map['categoria_id'] as int,
      limite: (map['limite'] as num).toDouble(),
      fechaInicio: DateTime.parse(map['fecha_inicio'] as String),
      fechaFin: DateTime.parse(map['fecha_fin'] as String),
    );
  }
}
