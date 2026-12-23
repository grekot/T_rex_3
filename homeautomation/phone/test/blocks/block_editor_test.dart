// Ekran edytora puzli: dotykanie, przeciąganie palcem i myszą, cofanie, próba, szkic, zapis.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/blocks/block_layout.dart';
import 'package:homeautomation/blocks/block_model.dart';
import 'package:homeautomation/blocks/block_text.dart';
import 'package:homeautomation/models/json_utils.dart';

import '../support/block_catalog.dart';
import '../support/block_rules.dart';

class _Ed {
  _Ed(this.t, this.bench);

  final WidgetTester t;
  final EditorBench bench;

  BlockEditorScreenState get s => t.state(find.byType(BlockEditorScreen));
  RuleDoc get doc => s.doc.stacks.first;
  Json get json => doc.toAutomation(id: 'regula').toJson();

  Offset at(Offset p) => t.getTopLeft(find.byKey(const Key('blockCanvas'))) + p;

  /// Punkt chwycenia bloku: przy lewym brzegu, obok pól.
  Offset grab(Block b) => at(s.scene.bodies.firstWhere((x) => x.id == b.id).rect.topLeft + const Offset(9, 26));

  Offset field(Block b, FieldKind k) =>
      at(s.scene.fields.firstWhere((f) => f.ref.block == b.id && f.ref.kind == k).rect.center);

  Offset gap(GapRef g) => at(s.scene.gaps.firstWhere((x) => x.ref == g).at + const Offset(9, 26));

  Offset slot(SlotRef r) => at(s.scene.slots.firstWhere((x) => x.ref == r).rect.center);

  Future<void> tapAt(Offset p) async {
    await t.tapAt(p);
    await t.pumpAndSettle();
  }

  Future<void> tap(String key) async {
    await t.ensureVisible(find.byKey(Key(key)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key(key)));
    await t.pumpAndSettle();
  }

  Future<void> group(BlockColor c) => tap('blockGroup-${c.name}');

  Future<void> pick(String label) async {
    await t.tap(find.text(label).last);
    await t.pumpAndSettle();
  }

  Future<void> drag(Offset from, Offset to, {PointerDeviceKind kind = PointerDeviceKind.touch}) async {
    final g = await t.startGesture(from, kind: kind);
    if (kind == PointerDeviceKind.touch) await t.pump(blockLiftDelay + const Duration(milliseconds: 20));
    for (var i = 1; i <= 4; i++) {
      await g.moveTo(Offset.lerp(from, to, i / 4)!);
      await t.pump();
    }
    await g.up();
    await t.pumpAndSettle();
  }

  Future<void> keys(LogicalKeyboardKey key, {bool ctrl = false, bool shift = false}) async {
    if (ctrl) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(key);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (ctrl) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
  }
}

Future<_Ed> _open(WidgetTester t, {Json? rule, Size size = const Size(400, 860), EditorBench? bench}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final b = bench ?? EditorBench(initial: rule);
  if (bench == null) addTearDown(b.hub.dispose);
  await t.pumpWidget(b.app());
  await t.tap(find.text('otwórz'));
  await t.pumpAndSettle();
  return _Ed(t, b);
}

void main() {
  setUpAll(loadShotFonts);

  testWidgets('reguła samym dotykaniem: czujka, jeżeli po zmroku, włącz; nazwa i zapis', (t) async {
    final e = await _open(t);
    await e.group(BlockColor.event);
    await e.tap('shelf-0');
    expect(e.doc.when, hasLength(1));
    await e.group(BlockColor.logic);
    await e.tap('shelf-0');
    final branch = e.doc.then.single as IfStep;
    await e.tapAt(e.slot((owner: branch.id, key: 'if')));
    expect(find.textContaining('Puste miejsce'), findsOneWidget);
    // Dotknięcie pustego miejsca otworzyło grupę „Warunki”.
    await e.tap('shelf-0');
    expect(branch.id, e.doc.then.single.id);
    expect((e.doc.then.single as IfStep).cond, isNotNull);
    await e.tapAt(e.grab(branch));
    await e.group(BlockColor.device);
    await e.tap('shelf-0');
    expect((e.doc.then.single as IfStep).then, hasLength(1), reason: 'puste „jeżeli” przyjmuje blok do środka');

    await e.tap('blockSave');
    await t.enterText(find.byKey(const Key('blockName')), 'Hol');
    await t.pump();
    await e.pick('OK');
    final saved = e.bench.rules.saved.single;
    expect(saved.name, 'Hol');
    expect(saved.conditions, hasLength(1), reason: 'pojedyncze „jeżeli” to warunek reguły');
    expect(saved.then, hasLength(1));
    expect(e.bench.results, [true]);
    expect(await e.bench.drafts.load(), isEmpty);
  });

  testWidgets('pola: czas z listy, włącz na wyłącz, urządzenie z listy', (t) async {
    final e = await _open(t, rule: ruleExamples['hol']);
    final steps = (e.doc.then.single as IfStep).then;
    await e.tapAt(e.field(steps[1], FieldKind.delay));
    await t.tap(find.byKey(const Key('blockMore')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('blockDone')));
    await t.pumpAndSettle();
    expect((e.json['then'] as List)[1]['delay'], greaterThan(120));
    await e.tapAt(e.field(steps[0], FieldKind.verb));
    await e.pick('wyłącz');
    expect((e.json['then'] as List)[0], {
      'device': 'switch4-hol',
      'set': {'on1': false},
    });
    await e.tapAt(e.field((e.doc.then.single as IfStep).then[0], FieldKind.place));
    await t.tap(find.textContaining('Lampa w salonie').last);
    await t.pumpAndSettle();
    expect((e.json['then'] as List)[0], {
      'device': 'sonoff-salon',
      'set': {'on': false},
    });
    // Reszta reguły bez zmian.
    expect(e.json['when'], ruleExamples['hol']!['when']);
    expect(e.json['if'], ruleExamples['hol']!['if']);
  });

  testWidgets('palec: z półki w środek reguły, zmiana kolejności, kosz, cofnij i ponów', (t) async {
    final e = await _open(t, rule: ruleExamples['hol']);
    final branch = e.doc.then.single as IfStep;
    List<int> order() => [for (final s in (e.doc.then.single as IfStep).then) s.id];
    final [a, b, c] = order();
    await e.drag(
      t.getTopLeft(find.byKey(const Key('shelf-1'))) + const Offset(9, 26),
      e.gap((list: (owner: branch.id, key: 'then'), index: 1)),
    );
    expect(order(), hasLength(4));
    expect([order()[0], ...order().sublist(2)], [a, b, c]);

    await e.tap('block-undo');
    expect(order(), [a, b, c]);
    await e.tap('block-redo');
    expect(order(), hasLength(4));
    await e.tap('block-undo');

    // Ostatni blok na początek.
    await e.drag(e.grab(e.doc.find(c)!), e.gap((list: (owner: branch.id, key: 'then'), index: 0)));
    expect(order(), [c, a, b]);

    // Kosz zasłania półkę.
    await e.drag(e.grab(e.doc.find(a)!), const Offset(200, 760));
    expect(order(), [c, b]);
    await e.tap('block-undo');
    await e.tap('block-undo');
    expect(e.json, ruleExamples['hol']);
  });

  testWidgets('puszczony poza miejscami wraca, krótkie przeciągnięcie tylko przewija', (t) async {
    final e = await _open(t, rule: ruleExamples['hol']);
    final step = (e.doc.then.single as IfStep).then.first;
    await e.drag(e.grab(step), const Offset(200, 20));
    expect(e.json, ruleExamples['hol']);
    expect(t.widget<IconButton>(find.byKey(const Key('block-undo'))).onPressed, isNull);

    await t.dragFrom(e.grab(step), const Offset(0, -80));
    await t.pumpAndSettle();
    expect(e.json, ruleExamples['hol']);
  });

  testWidgets('warunek przeciągnięty na zajęte miejsce łączy się przez „i”', (t) async {
    final e = await _open(t, rule: ruleExamples['hol']);
    final branch = e.doc.then.single as IfStep;
    await e.group(BlockColor.cond);
    await e.drag(
      t.getTopLeft(find.byKey(const Key('shelf-0'))) + const Offset(9, 20),
      e.slot((owner: branch.id, key: 'if')),
    );
    expect((e.doc.then.single as IfStep).cond, isA<AndCond>());
    expect(find.textContaining('Połączone słowem „i”'), findsOneWidget);
    expect(e.json['if'], hasLength(2));
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('Windows: mysz podnosi od razu, Delete, Ctrl+Z, Ctrl+Y, Esc odznacza', (t) async {
    final e = await _open(t, rule: ruleExamples['hol'], size: const Size(1300, 760));
    final branch = e.doc.then.single as IfStep;
    int count() => (e.doc.then.single as IfStep).then.length;
    await e.drag(
      t.getTopLeft(find.byKey(const Key('shelf-1'))) + const Offset(9, 26),
      e.gap((list: (owner: branch.id, key: 'then'), index: 3)),
      kind: PointerDeviceKind.mouse,
    );
    expect(count(), 4);
    await e.keys(LogicalKeyboardKey.delete);
    expect(count(), 3, reason: 'wstawiony blok jest zaznaczony');
    await e.keys(LogicalKeyboardKey.keyZ, ctrl: true);
    expect(count(), 4);
    await e.keys(LogicalKeyboardKey.keyZ, ctrl: true);
    expect(e.json, ruleExamples['hol']);
    await e.keys(LogicalKeyboardKey.keyY, ctrl: true);
    expect(count(), 4);
    await e.keys(LogicalKeyboardKey.keyZ, ctrl: true, shift: true);
    expect(count(), 3);
    await e.keys(LogicalKeyboardKey.keyZ, ctrl: true);
    await e.keys(LogicalKeyboardKey.keyZ, ctrl: true);

    await e.tapAt(e.grab((e.doc.then.single as IfStep).then.first));
    expect(find.byKey(const Key('block-copy')), findsOneWidget);
    await e.keys(LogicalKeyboardKey.escape);
    expect(find.byKey(const Key('block-copy')), findsNothing);
    expect(find.byType(BlockEditorScreen), findsOneWidget);
    await e.keys(LogicalKeyboardKey.escape);
    expect(find.byType(BlockEditorScreen), findsNothing, reason: 'bez zaznaczenia Esc wraca');
  });

  testWidgets('pasek czynności: powiel, niżej, w przeciwnym razie', (t) async {
    final e = await _open(t, rule: ruleExamples['hol']);
    final first = (e.doc.then.single as IfStep).then.first;
    await e.tapAt(e.grab(first));
    await e.tap('block-copy');
    expect((e.doc.then.single as IfStep).then, hasLength(4));
    await e.tapAt(e.grab(e.doc.find(first.id)!));
    await e.tap('block-down');
    expect((e.doc.then.single as IfStep).then[1].id, first.id);
    await e.tapAt(e.grab(e.doc.then.single));
    await e.tap('block-else');
    expect((e.doc.then.single as IfStep).otherwise, isEmpty);
    await e.tap('block-else');
    expect((e.doc.then.single as IfStep).otherwise, isNull);
  });

  testWidgets('próba podświetla kolejne bloki i niczym nie steruje; drugie dotknięcie przerywa', (t) async {
    final e = await _open(t, rule: ruleExamples['hol']);
    await t.tap(find.byKey(const Key('block-trial')));
    await t.pump();
    expect(find.text('Zakładam, że zdarzenie właśnie nastąpiło.'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1100));
    expect(find.text('Teraz: jest po zmroku? Tak.'), findsOneWidget);
    await t.tap(find.byKey(const Key('block-trial')));
    await t.pump(const Duration(seconds: 3));
    expect(find.byKey(const Key('blockMessage')), findsNothing);

    await t.tap(find.byKey(const Key('block-trial')));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 1100));
    }
    expect(find.text('Koniec próby. Żadne urządzenie nie zostało ruszone.'), findsOneWidget);
    expect(e.bench.rules.ran, isEmpty);
    expect(e.bench.rules.saved, isEmpty);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('niekompletna reguła nie idzie do huba', (t) async {
    final e = await _open(t);
    await e.tap('blockSave');
    expect(find.textContaining('Dodaj blok „Kiedy”'), findsOneWidget);
    expect(e.bench.rules.saved, isEmpty);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('błąd z huba zostaje na ekranie, poprawiona reguła się zapisuje', (t) async {
    final f = EditorBench(initial: ruleExamples['hol']);
    addTearDown(f.hub.dispose);
    f.rules.reject = ['regula: then[1] delay'];
    final g = await _open(t, bench: f);
    await g.tap('blockSave');
    expect(find.byKey(const Key('blockHubProblem')), findsOneWidget);
    expect(find.byType(BlockEditorScreen), findsOneWidget);
    f.rules.reject = const [];
    await g.tap('blockSave');
    expect(f.rules.saved.single.toJson(), ruleExamples['hol']);
  });

  testWidgets('wyjście ze zmianami: szkic zostaje i otwiera się ponownie, odrzucenie go kasuje', (t) async {
    final bench = EditorBench(initial: ruleExamples['hol']);
    addTearDown(bench.hub.dispose);
    var e = await _open(t, bench: bench);
    await e.tapAt(e.grab((e.doc.then.single as IfStep).then.first));
    await e.tap('block-delete');
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await e.tap('blockKeepDraft');
    expect((await bench.drafts.load()).keys, ['regula']);

    await t.tap(find.text('otwórz'));
    await t.pumpAndSettle();
    e = _Ed(t, bench);
    expect(find.byKey(const Key('blockDraftNote')), findsOneWidget);
    expect((e.doc.then.single as IfStep).then, hasLength(2));
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await e.tap('blockDiscard');
    expect(await bench.drafts.load(), isEmpty);
    expect(bench.rules.saved, isEmpty);
  });

  testWidgets('nieznany blok: bez formularza, zapis go nie zmienia', (t) async {
    final e = await _open(
      t,
      bench: () {
        final b = EditorBench(initial: ruleExamples['wszystko'], openForm: (_, _) async => false);
        addTearDown(b.hub.dispose);
        return b;
      }(),
    );
    await e.tap('blockMenu');
    expect(find.text('Edytuj w formularzu'), findsNothing);
    await e.pick('Włączona');
    expect(e.json, {...ruleExamples['wszystko']!, 'enabled': true});
  });

  testWidgets('czytnik ekranu: bloki i pola mają nazwy, dotknięcie zaznacza', (t) async {
    final handle = t.ensureSemantics();
    final e = await _open(t, rule: ruleExamples['hol']);
    expect(find.semantics.byLabel('czekaj 2 min'), findsOne);
    expect(find.semantics.byLabel('Zmień: 2 min'), findsOne);
    expect(find.semantics.byLabel('Dodaj: włącz Światło w holu'), findsOne);
    expect(e.doc.changed, isFalse);
    handle.dispose();
  });
}
