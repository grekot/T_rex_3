// Lista automatyk: puzle jako główny edytor, szkice na liście, formularz jako drugie wejście.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/ui/automations_screen.dart';

import '../support/block_catalog.dart';
import '../support/block_rules.dart';

void main() {
  Future<EditorBench> open(WidgetTester t) async {
    t.view.physicalSize = const Size(400, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = EditorBench();
    addTearDown(b.hub.dispose);
    b.rules.saved.add(Automation.fromJson('hol', ruleExamples['hol']!));
    await t.pumpWidget(b.list());
    await t.pumpAndSettle();
    return b;
  }

  testWidgets('dotknięcie reguły i „+ Automatyka” otwierają puzle', (t) async {
    await open(t);
    await t.tap(find.byKey(const Key('automation-hol')));
    await t.pumpAndSettle();
    expect(t.state<BlockEditorScreenState>(find.byType(BlockEditorScreen)).doc.stacks.first.then, hasLength(1));
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(find.byType(BlockEditorScreen), findsNothing, reason: 'bez zmian wychodzi bez pytania');
    await t.tap(find.byKey(const Key('newAutomation')));
    await t.pumpAndSettle();
    expect(find.text('Nowa reguła'), findsOneWidget);
  });

  testWidgets('szkic nowej reguły jest na liście, otwiera się i daje się usunąć', (t) async {
    final b = await open(t);
    await t.tap(find.byKey(const Key('newAutomation')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('blockGroup-logic')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('shelf-0')));
    await t.pumpAndSettle();
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('blockKeepDraft')));
    await t.pumpAndSettle();
    final key = (await b.drafts.load()).keys.single;
    await t.tap(find.byKey(Key('draft-$key')));
    await t.pumpAndSettle();
    expect(t.state<BlockEditorScreenState>(find.byType(BlockEditorScreen)).doc.stacks.first.then, hasLength(1));
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('blockKeepDraft')));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Usuń szkic'));
    await t.pumpAndSettle();
    expect(find.byKey(Key('draft-$key')), findsNothing);
    expect(b.rules.saved, hasLength(1));
  });

  testWidgets('formularz zachowuje pola, których nie zna', (t) async {
    final b = await open(t);
    final rule = {...ruleExamples['przycisk']!, 'nowePole': 1, 'owner': 'zegar-biurko'};
    b.rules.saved
      ..clear()
      ..add(Automation.fromJson('r', rule));
    await t.tap(find.byTooltip('Odśwież'));
    await t.pumpAndSettle();
    await t.tap(find.byType(PopupMenuButton<String>).last);
    await t.pumpAndSettle();
    await t.tap(find.text('Edytuj w formularzu'));
    await t.pumpAndSettle();
    expect(find.byType(AutomationEditorScreen), findsOneWidget);
    await t.tap(find.byKey(const Key('automationSave')));
    await t.pumpAndSettle();
    expect(b.rules.saved.last.toJson(), rule);
  });

  testWidgets('bloki odłożone na bok: bez „Szkic”, przeżywają formularz, znikają razem z automatyką', (t) async {
    final b = await open(t);
    await b.drafts.putAside('hol', [
      {
        'then': [
          {'delay': 5},
        ],
      },
    ]);
    await t.tap(find.byTooltip('Odśwież'));
    await t.pumpAndSettle();
    expect(find.textContaining('Szkic'), findsNothing);
    Future<void> menu(String text) async {
      await t.tap(find.byType(PopupMenuButton<String>).last);
      await t.pumpAndSettle();
      await t.tap(find.text(text).last);
      await t.pumpAndSettle();
    }

    await menu('Edytuj w formularzu');
    await t.tap(find.byKey(const Key('automationSave')));
    await t.pumpAndSettle();
    expect(b.rules.saved.last.toJson(), ruleExamples['hol']);
    expect((await b.drafts.aside()).keys, ['hol']);
    b.rules.saved.removeRange(0, b.rules.saved.length - 1);
    await t.tap(find.byTooltip('Odśwież'));
    await t.pumpAndSettle();
    await menu('Usuń');
    expect(b.rules.removed, ['hol']);
    expect(await b.drafts.aside(), isEmpty);
  });
}
