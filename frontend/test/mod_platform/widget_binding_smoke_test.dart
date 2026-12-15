import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Widget Binding Smoke Test', (tester) async {
    debugPrint('[SMOKE] Before pumpWidget');

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('SMOKE TEST OK'))),
    );

    debugPrint('[SMOKE] After pumpWidget');

    expect(find.text('SMOKE TEST OK'), findsOneWidget);
  });
}
