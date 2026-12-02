import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyflow/core/utils/sync_identity.dart';
import 'package:moneyflow/core/utils/sync_snapshot.dart';
import 'package:moneyflow/data/models/gasto.dart';

void main() {
  test('sync IDs are UUID v4 values and do not repeat in a sample', () {
    final ids = List<String>.generate(1000, (_) => newSyncId());
    final uuidV4 = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );

    expect(ids.every(uuidV4.hasMatch), isTrue);
    expect(ids.toSet(), hasLength(ids.length));
  });

  test('stable identities converge for one account and differ by account', () {
    final first = stableSyncId('uid-a', 'default:Alimentación');
    expect(first, stableSyncId('uid-a', 'default:Alimentación'));
    expect(first, isNot(stableSyncId('uid-b', 'default:Alimentación')));
    expect(RegExp(r'^[0-9a-f-]{36}$').hasMatch(first), isTrue);
  });

  test('expense mapping preserves owner and synchronization identity', () {
    final gasto = Gasto(
      id: 17,
      ownerUid: 'user-a',
      syncId: 'ea7bd5d1-12de-4f3b-9f11-59bc7858a9a1',
      remoteLegacyId: '5',
      titulo: 'Comida',
      monto: 125.5,
      descripcion: 'Comprobante',
      categoriaId: 2,
      fecha: DateTime.utc(2026, 12, 1),
    );

    final restored = Gasto.fromMap(gasto.toMap());

    expect(restored.id, gasto.id);
    expect(restored.ownerUid, gasto.ownerUid);
    expect(restored.syncId, gasto.syncId);
    expect(restored.remoteLegacyId, gasto.remoteLegacyId);
  });

  test('Firestore conflict snapshots serialize timestamp values', () {
    final encoded = encodeSyncSnapshot({
      'sync_id': 'uuid-a',
      'actualizadoEn': Timestamp(1796169600, 123000000),
      'nested': {'amount': 12.5, 'deleted': false},
    });
    final restored = jsonDecode(encoded) as Map<String, dynamic>;

    expect(restored['sync_id'], 'uuid-a');
    expect(restored['actualizadoEn'], '2026-12-02T00:00:00.123Z');
    expect(restored['nested'], {'amount': 12.5, 'deleted': false});
  });
}
