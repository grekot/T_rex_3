// Kilka stosów w jednej automatyce i timer: zapis jako grupa reguł, przeciąganie, lista.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_automation.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/blocks/block_model.dart';
import 'package:homeautomation/blocks/block_shelf.dart';
import 'package:homeautomation/blocks/block_text.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/json_utils.dart';

import '../support/block_catalog.dart';
import '../support/block_rules.dart';

List<Automation> _rules(List<(String, Json)> l) => [for (final (id, j) in l) Automation.fromJson(id, j)];

EventBlock _sunset() => EventBlock({'sun': 'sunset'});
LeafStep _log(String t) => LeafStep({'log': t});

void main() {
  test('bloki na boku: zapis i odczyt, także z pustymi miejscami i nieznane; reguła o nich nie wie', () {
    LeafCond night() => LeafCond({'sun': 'night'});
    final doc = AutomationDoc.of(_rules(twoStacks));
    final rules = jsonEncode([for (final a in doc.toAutomations(newId: 'x')) a.toJson()]);
    final pieces = <Block>[
      NotCond(null),
      JoinCond(null, null),
      JoinCond(night(), null, any: true),
      JoinCond(null, night()),
      CmpCond(null, 'lt', 20),
      ValueBlock('ble-salon', 'temp'),
    ];
    for (final p in pieces) {
      doc.putAside(piece: p, x: 400, y: 20);
    }
    doc.putAside(
      steps: [
        IfStep(null, []),
        RepeatStep(3, []),
        ...StepBlock.fromList([
          {'cosNowego': 1, 'pole': 'zostaje'},
        ]),
      ],
    );
    final saved = jsonEncode(doc.asideJson());
    expect(saved, contains('"pole":"zostaje"'));
    expect(doc.changed, isFalse);
    expect(doc.problems(), isEmpty);
    expect('${doc.toDraft()}', isNot(contains('cosNowego')));
    expect(jsonEncode([for (final a in doc.toAutomations(newId: 'x')) a.toJson()]), rules);

    final again = AutomationDoc.of(_rules(twoStacks))..loadAside(jsonDecode(saved));
    expect(jsonEncode(again.asideJson()), saved);
    expect([for (final g in again.aside) g.doc.piece?.runtimeType], [for (final p in pieces) p.runtimeType, null]);
    expect({for (final g in again.aside) g.doc.hat}, hasLength(pieces.length + 1));
    again.loadAside(['zepsute', <String, Object>{}, 5]);
    expect(again.aside, isEmpty);
  });

  group('model', () {
    test('bez zmian każdy stos zapisuje się tak samo; sam `group` bez reszty grupy też zostaje', () {
      for (final set in [twoStacks, timerStacks, twoStacks.sublist(0, 1)]) {
        final doc = AutomationDoc.of(_rules(set));
        expect(doc.changed, isFalse);
        expect({for (final a in doc.toAutomations()) a.id: a.toJson()}, {for (final (id, j) in set) id: j});
      }
    });

    test('drugi stos robi z reguły grupę, usunięty zostawia zwykłą regułę', () {
      final rule = Automation.fromJson('hol', {...ruleExamples['hol']!, 'nowePole': 1});
      final doc = AutomationDoc.of([rule]);
      doc.addStack(_sunset()).then.add(_log('b'));
      final [a, b] = doc.toAutomations();
      expect(a.toJson(), {...rule.toJson(), 'group': 'hol', 'order': 0});
      expect((b.group, b.order, b.name, b.enabled), ('hol', 1, rule.name, rule.enabled));
      expect(b.id, isNot(a.id));
      final back = AutomationDoc.of([a, b])..removeStack(-1);
      expect(back.toAutomations().single.toJson(), rule.toJson());
    });

    test('nowa automatyka: id pierwszego stosu od nazwy, kolejność i nazwa wspólne', () {
      final doc = AutomationDoc.empty(name: 'A');
      doc.stacks.first
        ..when.add(_sunset())
        ..then.add(_log('a'));
      doc.addStack(_sunset()).then.add(_log('b'));
      doc
        ..name = 'Taras'
        ..enabled = false
        ..moveStack(-1, up: true);
      final rules = doc.toAutomations(newId: 'taras-1');
      expect([for (final a in rules) a.then.single['log']], ['b', 'a']);
      expect(rules.last.id, 'taras-1');
      expect({for (final a in rules) (a.name, a.enabled, a.group)}, {('Taras', false, rules.first.id)});
    });

    test('bloki trafiają do swojego stosu, szkic odtwarza wszystkie', () {
      final doc = AutomationDoc.of(_rules(twoStacks));
      final second = doc.stacks[1];
      expect(doc.stackOf(second.then.first.id), second);
      doc.listOf(second.mainRef).insert(0, _log('x'));
      expect(doc.stacks.first.then, hasLength(1));
      expect(second.then, hasLength(3));
      expect(doc.place(second.then[1].id), (list: second.mainRef, index: 1));
      doc.addStack();
      expect(doc.problems().map((p) => p.block).toSet(), {doc.stacks[2].hat});
      final back = AutomationDoc.fromDraft(doc.toDraft(), _rules(twoStacks));
      expect(back.toDraft(), doc.toDraft());
      expect([for (final s in back.stacks) s.hat], [0, -1, -2]);
      expect(doc.clone().toDraft(), doc.toDraft());
    });

    test('usunięcie pierwszego stosu nie zmienia grupy; nowa grupa nie zlewa się ze starą o tej nazwie', () {
      final doc = AutomationDoc.of(_rules([...twoStacks, ...timerStacks.sublist(3)]))..removeStack(0);
      expect({for (final a in doc.toAutomations()) a.group}, {'swiatla'});
      // Starsza aplikacja zgubiła pola pierwszego stosu: na liście są dwie automatyki, nic nie znika.
      final lost = Automation.fromJson(
        'swiatla',
        {...twoStacks.first.$2}
          ..remove('group')
          ..remove('order'),
      );
      final rest = Automation.fromJson('swiatla-2', twoStacks[1].$2);
      expect(groupRules([lost, rest]), hasLength(2));
      final again = AutomationDoc.of([lost])..addStack(_sunset());
      final rules = again.toAutomations(taken: {'swiatla'});
      expect({for (final a in rules) a.group}, {rules.last.id});
      expect(groupRules([...rules, rest]), hasLength(2));
    });

    test('groupRules: stosy po kolei, zwykłe reguły osobno', () {
      final l = groupRules([
        ..._rules(twoStacks).reversed,
        Automation.fromJson('swiatlo', ruleExamples['hol']!),
        // To samo co nazwa grupy, ale zwykła reguła.
        const Automation(id: 'swiatla-x', name: 'Światła'),
      ]);
      expect(
        [
          for (final g in l) [for (final a in g) a.id],
        ],
        [
          ['swiatla', 'swiatla-2'],
          ['swiatlo'],
          ['swiatla-x'],
        ],
      );
    });
  });

  group('timer', () {
    test('zdania i rodzaje bloków; niejasny krok jest nieznany', () {
      final text = BlockText(testCatalog());
      final doc = AutomationDoc.of(_rules(timerStacks));
      expect(
        [for (final s in doc.stacks.take(3)) text.sentence(s, s.then.single)],
        ['uruchom timer światło na 10 min', 'zresetuj timer światło', 'zatrzymaj timer światło'],
      );
      expect(text.sentence(doc.stacks[3], doc.stacks[3].when.single), 'timer światło skończy odliczać');
      expect(doc.stacks.every((s) => s.needs.keys.single == 'timer'), isTrue);
      expect(AutomationDoc.of([doc.stacks.first.source.copyWith(extra: {})]).fitsForm, isFalse);
      for (final j in [
        {'timer': 'a'},
        {'timer': 'a', 'start': 0},
        {'timer': 'a', 'start': 1.5},
        {'timer': 'a', 'start': 5, 'cancel': true},
        {'timer': 'a', 'stop': true},
        {'timer': 'a', 'reset': false},
      ]) {
        expect(LeafStep(j).kind, StepKind.unknown, reason: '$j');
      }
    });

    test('podpowiedź: timer uruchamiany znowu nie na końcu reguły', () {
      RuleDoc doc(List<Json> then, {String mode = 'single'}) => RuleDoc.of(
        Automation(
          id: 'a',
          name: 'A',
          mode: mode,
          when: const [
            {'timer': 'x'},
          ],
          then: then,
        ),
      );
      const start = {'timer': 'x', 'start': 5}, wait = {'delay': 9};
      const branch = {
        'if': [
          {'sun': 'day'},
        ],
        'then': [start],
      };
      expect(doc([wait, start]).timerNotLast, isNull);
      expect(doc([start, wait]).timerNotLast, 'x');
      expect(doc([wait, branch]).timerNotLast, isNull);
      expect(doc([branch, wait]).timerNotLast, 'x');
      expect(doc([start, wait], mode: 'restart').timerNotLast, isNull);
      expect(
        doc([
          {'timer': 'inny', 'start': 5},
          wait,
        ]).timerNotLast,
        isNull,
      );
    });

    test('na półce dopiero, gdy hub zna timer', () {
      int count(Set<String> f) => [
        for (final g in shelfGroups(testCatalog(), features: f, timer: 'pranie'))
          for (final i in g.items)
            if (i.requires == 'timer') i,
      ].length;
      expect(count(const {}), 0);
      expect(count(const {'timer'}), 4);
    });
  });

  group('ekran', () {
    Future<(BlockEditorScreenState, EditorBench)> open(WidgetTester t, EditorBench b) async {
      t.view.physicalSize = const Size(400, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      addTearDown(b.hub.dispose);
      await t.pumpWidget(b.app());
      await t.tap(find.text('otwórz'));
      await t.pumpAndSettle();
      return (t.state<BlockEditorScreenState>(find.byType(BlockEditorScreen)), b);
    }

    Offset at(WidgetTester t, Offset p) => t.getTopLeft(find.byKey(const Key('blockCanvas'))) + p;

    Future<void> tap(WidgetTester t, String key) async {
      await t.ensureVisible(find.byKey(Key(key)));
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key(key)));
      await t.pumpAndSettle();
    }

    Future<void> dragEvent(WidgetTester t, String shelf, Offset to) async {
      final g = await t.startGesture(t.getTopLeft(find.byKey(Key(shelf))) + const Offset(9, 26));
      await t.pump(blockLiftDelay + const Duration(milliseconds: 20));
      await g.moveTo(to);
      await t.pump();
      await g.up();
      await t.pumpAndSettle();
    }

    testWidgets('dotknięcie „dodaj kolejne „Kiedy””: drugi stos, zapis dwóch reguł', (t) async {
      final (s, b) = await open(t, EditorBench(initial: ruleExamples['hol']));
      await t.tapAt(at(t, s.scene.addStack!.center));
      await t.pumpAndSettle();
      expect(s.doc.stacks, hasLength(2));
      expect(s.scene.addStack, isNull, reason: 'pusty stos trzeba najpierw wypełnić');
      await tap(t, 'blockSave');
      expect(b.rules.saved, isEmpty);
      await tap(t, 'shelf-0');
      await tap(t, 'blockGroup-device');
      await tap(t, 'shelf-0');
      expect(s.doc.stacks.first.when, hasLength(1));
      expect(s.doc.stacks[1].when, hasLength(1));
      expect(s.doc.stacks[1].then, hasLength(1), reason: 'klocek idzie do zaznaczonego stosu');
      await tap(t, 'blockSave');
      expect([for (final a in b.rules.saved) (a.group, a.order)], [('regula', 0), ('regula', 1)]);
      expect(b.results, [true]);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('zdarzenie na „Kiedy” dołącza przez „albo”, obok zaczyna osobny stos; cofnij', (t) async {
      final (s, _) = await open(t, EditorBench(initial: ruleExamples['przycisk']));
      await tap(t, 'blockGroup-event');
      await dragEvent(t, 'shelf-0', at(t, s.scene.bodies.first.rect.center));
      expect(s.doc.stacks.single.when, hasLength(2));
      await dragEvent(t, 'shelf-0', at(t, s.scene.addStack!.center + const Offset(20, 10)));
      expect(s.doc.stacks, hasLength(2));
      await tap(t, 'block-undo');
      expect(s.doc.stacks, hasLength(1));
      await tap(t, 'block-undo');
      expect(s.doc.changed, isFalse);
    });

    testWidgets('zapisuje tylko zmieniony stos, usunięty kasuje', (t) async {
      final (s, b) = await open(t, EditorBench(stacks: _rules(timerStacks.sublist(0, 3))));
      s.selectForTest(-1);
      await t.pumpAndSettle();
      await tap(t, 'block-stack');
      expect(s.doc.stacks, hasLength(2));
      await tap(t, 'blockSave');
      expect(b.rules.removed, ['timer-1']);
      expect([for (final a in b.rules.saved) (a.id, a.order)], [('timer-2', 1)]);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('błąd w drugim stosie: pierwszy już jest w hubie, ponowny zapis wysyła resztę', (t) async {
      final bench = EditorBench(stacks: _rules(twoStacks));
      bench.rules
        ..reject = ['swiatla-2: then[0] set']
        ..rejectId = 'swiatla-2';
      final (s, b) = await open(t, bench);
      await tap(t, 'blockMenu');
      await t.tap(find.text('Włączona').last);
      await t.pumpAndSettle();
      await tap(t, 'blockSave');
      expect([for (final a in b.rules.saved) a.id], ['swiatla']);
      expect(find.textContaining('Zapisane stosy: 1 z 2.'), findsOneWidget);
      b.rules.reject = const [];
      await tap(t, 'blockSave');
      expect([for (final a in b.rules.saved) (a.id, a.enabled)], [('swiatla', false), ('swiatla-2', false)]);
      expect(s.mounted, isFalse);
    });

    testWidgets('limit 50 reguł sprawdzony przed zapisem', (t) async {
      final bench = EditorBench(
        stacks: _rules(twoStacks),
        others: [for (var i = 0; i < 48; i++) Automation(id: 'r-$i', name: 'R$i')],
      );
      final (s, b) = await open(t, bench);
      await t.tapAt(at(t, s.scene.addStack!.center));
      await t.pumpAndSettle();
      await tap(t, 'shelf-0');
      await tap(t, 'blockGroup-device');
      await tap(t, 'shelf-0');
      await tap(t, 'blockSave');
      expect(find.textContaining('Hub mieści 50 reguł'), findsOneWidget);
      expect(b.rules.saved, isEmpty);
      // Bez nowego stosu miejsca wystarcza.
      s.selectForTest(-2);
      await t.pumpAndSettle();
      await tap(t, 'block-stack');
      await tap(t, 'blockSave');
      expect(b.results, [true]);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('lista: nieudany zapis i usuwanie grupy mówią, ile się udało', (t) async {
      final b = EditorBench();
      addTearDown(b.hub.dispose);
      b.rules.saved.addAll(_rules(twoStacks));
      b.rules
        ..reject = ['x']
        ..rejectId = 'swiatla-2';
      await t.pumpWidget(b.list());
      await t.pumpAndSettle();
      await t.tap(find.byType(Switch).last);
      await t.pumpAndSettle();
      expect(find.textContaining('Zapisane: 1 z 2.'), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      b.rules.saved.removeLast();
      b.rules.saved.add(_rules(twoStacks).first.copyWith(enabled: false));
      b.rules.saved.removeAt(0);
      await t.tap(find.byTooltip('Odśwież'));
      await t.pumpAndSettle();
      expect(find.textContaining('wyłączony'), findsOneWidget);
      b.rules.failRemove = 'swiatla-2';
      await t.tap(find.byType(PopupMenuButton<String>).last);
      await t.pumpAndSettle();
      await t.tap(find.text('Usuń'));
      await t.pumpAndSettle();
      expect(find.textContaining('Usunięte stosy: 1 z 2.'), findsOneWidget);
    });

    testWidgets('próba pyta o stos', (t) async {
      await open(t, EditorBench(stacks: _rules(twoStacks)));
      await t.tap(find.byKey(const Key('block-trial')));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('zachodem słońca').last);
      await t.pumpAndSettle();
      await t.pump(const Duration(milliseconds: 1100));
      expect(find.textContaining('Światło w holu'), findsWidgets);
      expect(find.textContaining('Reguła zrobiłaby: włącz'), findsOneWidget);
      await t.pump(const Duration(seconds: 12));
    });

    testWidgets('nazwa timera: podpowiedź z innych automatyk i za długa nazwa', (t) async {
      final (s, _) = await open(t, EditorBench(stacks: _rules(timerStacks.sublist(3)), blocks: const {'timer'}));
      s.editField((block: s.doc.stacks.first.when.single.id, kind: FieldKind.timer));
      await t.pumpAndSettle();
      expect(find.widgetWithText(ActionChip, 'światło'), findsOneWidget);
      await t.enterText(find.byKey(const Key('blockText')), 'ą' * 20);
      await t.pump();
      expect(find.textContaining('Za długa nazwa'), findsOneWidget);
      await t.enterText(find.byKey(const Key('blockText')), 'pranie');
      await t.pump();
      await tap(t, 'blockDone');
      expect(s.doc.stacks.first.when.single.json, {'timer': 'pranie'});
    });

    testWidgets('lista: jedna pozycja, wspólny włącznik, usunięcie kasuje wszystkie stosy', (t) async {
      final b = EditorBench();
      addTearDown(b.hub.dispose);
      b.rules.saved.addAll(_rules(twoStacks));
      await t.pumpWidget(b.list());
      await t.pumpAndSettle();
      expect(find.text('Światła'), findsOneWidget);
      await t.tap(find.byType(Switch).last);
      await t.pumpAndSettle();
      expect([for (final a in b.rules.saved.skip(2)) (a.id, a.enabled)], [('swiatla', false), ('swiatla-2', false)]);
      b.rules.saved.removeRange(2, 4);
      await t.tap(find.byTooltip('Odśwież'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('automation-swiatla')));
      await t.pumpAndSettle();
      expect(t.state<BlockEditorScreenState>(find.byType(BlockEditorScreen)).doc.stacks, hasLength(2));
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await t.tap(find.byType(PopupMenuButton<String>).last);
      await t.pumpAndSettle();
      expect(find.text('Edytuj w formularzu'), findsNothing);
      await t.tap(find.text('Usuń'));
      await t.pumpAndSettle();
      expect(b.rules.removed, ['swiatla', 'swiatla-2']);
    });
  });
}
