import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyflow/main.dart';

void main() {
  testWidgets('MoneyFlow root applies Material 3 and supports a test home', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MyApp(home: Scaffold(body: Text('MoneyFlow test home'))),
    );

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.theme?.useMaterial3, isTrue);
    expect(find.text('MoneyFlow test home'), findsOneWidget);
  });
}
