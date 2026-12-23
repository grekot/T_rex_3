import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lista automatyk → puzle → „Edytuj w formularzu”. [key]: `newAutomation` albo `automation-<id>`.
Future<void> openRuleForm(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('blockMenu')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Edytuj w formularzu'));
  await tester.pumpAndSettle();
}
