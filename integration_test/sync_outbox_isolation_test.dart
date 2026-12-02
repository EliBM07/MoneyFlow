import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:moneyflow/data/database/database_helper.dart';
import 'package:moneyflow/data/repositories/pending_sync_repository.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('sync_outbox reads and deletes operations only for their UID', (
    tester,
  ) async {
    final name =
        'moneyflow_test_outbox_${DateTime.now().microsecondsSinceEpoch}.db';
    final helper = DatabaseHelper.forTesting(name);
    final repository = PendingSyncRepository(databaseHelper: helper);

    try {
      final userA = await repository.agregar(
        uid: 'user-a',
        entidad: 'gasto',
        operacion: 'crear',
        registroId: 1,
        datos: {'sync_id': 'uuid-a', 'monto': 25.5},
      );
      final userB = await repository.agregar(
        uid: 'user-b',
        entidad: 'gasto',
        operacion: 'crear',
        registroId: 1,
        datos: {'sync_id': 'uuid-b', 'monto': 48.0},
      );

      final pendingA = await repository.obtenerPendientes(uid: 'user-a');
      final pendingB = await repository.obtenerPendientes(uid: 'user-b');
      expect(pendingA, hasLength(1));
      expect(pendingB, hasLength(1));
      expect(pendingA.single['datos']['sync_id'], 'uuid-a');
      expect(pendingB.single['datos']['sync_id'], 'uuid-b');
      expect(await repository.contarPendientes(uid: 'user-a'), 1);
      expect(await repository.contarPendientes(uid: 'user-b'), 1);

      expect(await repository.eliminar(userA, uid: 'user-b'), 0);
      expect(await repository.eliminar(userA, uid: 'user-a'), 1);
      expect(await repository.eliminar(userB, uid: 'user-b'), 1);
      expect(await repository.contarPendientes(uid: 'user-a'), 0);
      expect(await repository.contarPendientes(uid: 'user-b'), 0);
    } finally {
      await helper.deleteForTesting();
    }
  });
}
