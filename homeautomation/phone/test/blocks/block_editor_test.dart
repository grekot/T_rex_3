// Ekran edytora puzli: dotykanie, przeciąganie palcem i myszą, cofanie, próba, szkic, zapis.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/blocks/block_layout.dart';
import 'package:homeautomation/blocks/block_model.dart';
import 'package:homeautomation/blocks/block_text.dart';
import 'package:homeautomation/models/hub.dart';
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

Future<_Ed> _open(
  WidgetTester t, {
  Json? rule,
  Size size = const Size(400, 860),
  EditorBench? bench,
  Set<String> blocks = const {},
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final b = bench ?? EditorBench(initial: rule, blocks: blocks);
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
    // Lista otwiera się na wybranym urządzeniu, z zaznaczonym kanałem.
    expect(t.widget<ListTile>(find.byKey(const Key('place-switch4-hol-on1'))).selected, isTrue);
    await e.tap('placeBack');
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
    expect((e.doc.then.single as IfStep).cond, isA<JoinCond>());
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

  testWidgets('zmiana w innym miejscu: edytor ostrzega i zostaje otwarty, drugi zapis zastępuje', (t) async {
    final f = EditorBench(initial: ruleExamples['hol']);
    addTearDown(f.hub.dispose);
    f.rules.changedElsewhere = true;
    final g = await _open(t, bench: f);
    await g.tap('blockSave');
    expect(find.textContaining('w innym miejscu'), findsOneWidget);
    expect(find.byType(BlockEditorScreen), findsOneWidget);
    expect(f.rules.saved, isEmpty);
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
        final b = EditorBench(initial: ruleExamples['wszystko'], openForm: (_, _) async => null);
        addTearDown(b.hub.dispose);
        return b;
      }(),
    );
    await e.tap('blockMenu');
    expect(find.text('Edytuj w formularzu'), findsNothing);
    await e.pick('Włączona');
    expect(e.json, {...ruleExamples['wszystko']!, 'enabled': true});
  });

  group('nowe bloki (etap 2b)', () {
    const all = {'any', 'all', 'not', 'wait', 'repeat', 'stop', 'skip', 'condFor', 'cmpPoint'};
    const night = {'sun': 'night'};

    testWidgets('„lub” i „nie” dotykaniem, „i” zmienia się na „lub”', (t) async {
      final e = await _open(t, rule: ruleExamples['hol'], blocks: all);
      JoinCond join() => (e.doc.then.single as IfStep).cond! as JoinCond;
      e.s.selectForTest((e.doc.then.single as IfStep).cond!.id);
      await t.pumpAndSettle();
      await e.tap('block-or');
      expect(find.textContaining('Puste miejsce'), findsOneWidget);
      await e.group(BlockColor.cond);
      await e.tap('shelf-2');
      expect(e.json['if'], [
        {
          'any': [
            night,
            {'time': '22:00-06:00'},
          ],
        },
      ]);
      await e.tapAt(e.field(join(), FieldKind.join));
      expect(e.json['if'], [
        night,
        {'time': '22:00-06:00'},
      ]);
      await e.tapAt(e.field(join(), FieldKind.join));
      e.s.selectForTest(join().b!.id);
      await t.pumpAndSettle();
      await e.tap('block-not');
      expect(((e.json['if'] as List).single as Map)['any'], [
        night,
        {
          'not': {'time': '22:00-06:00'},
        },
      ]);
      await e.tap('block-not');
      expect(((e.json['if'] as List).single as Map)['any'], contains(containsPair('time', '22:00-06:00')));
    });

    testWidgets('starszy hub: bez „lub”, „nie” i „pomiń”', (t) async {
      final e = await _open(t, rule: ruleExamples['hol']);
      final root = e.doc.then.single as IfStep;
      e.s.selectForTest(root.cond!.id);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('block-or')), findsNothing);
      expect(find.byKey(const Key('block-not')), findsNothing);
      e.s.selectForTest(root.then.first.id);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('block-skip')), findsNothing);
    });

    testWidgets('pomiar upuszczony na liczbę robi porównanie dwóch pomiarów, wyjęty oddaje liczbę', (t) async {
      const rule = {
        'name': 'Okno',
        'enabled': true,
        'when': [
          {'time': '20:00'},
        ],
        'if': [
          {'device': 'ble-salon', 'point': 'temp', 'gt': 21},
        ],
        'then': [
          {'log': 'x'},
        ],
      };
      for (final hub in [const <String>{}, all]) {
        final e = await _open(t, rule: rule, blocks: hub, size: const Size(1000, 900));
        await e.group(BlockColor.cond);
        final weather = find.byKey(const Key('shelf-5'));
        await t.ensureVisible(weather);
        await t.pumpAndSettle();
        final cmp = (e.doc.then.single as IfStep).cond! as CmpCond;
        await e.drag(t.getTopLeft(weather) + const Offset(9, 14), e.slot((owner: cmp.id, key: 'right')));
        final now = ((e.json['if'] as List).single as Map)['gt'];
        if (hub.isEmpty) {
          expect(now, 21, reason: 'starszy hub nie umie porównać dwóch pomiarów');
          await t.pumpWidget(const SizedBox());
          continue;
        }
        expect(now, {'device': 'hub-dom', 'point': 'weather.temp'});
        e.s.selectForTest(cmp.id);
        await t.pumpAndSettle();
        await e.tap('block-number');
        expect(e.json['if'], rule['if']);
      }
    });

    testWidgets('„powtórz” i „czekaj, aż”: do środka, liczba, czasy, pomiń', (t) async {
      final e = await _open(t, blocks: all, size: const Size(1000, 900));
      await e.group(BlockColor.logic);
      await e.tap('shelf-2');
      final repeat = e.doc.then.single as RepeatStep;
      await e.group(BlockColor.time);
      await e.tap('shelf-2');
      final wait = (e.doc.then.single as RepeatStep).steps.single as WaitStep;
      await e.tapAt(e.field(repeat, FieldKind.count));
      await t.tap(find.byKey(const Key('blockMore')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('blockDone')));
      await t.pumpAndSettle();
      await e.tapAt(e.field(wait, FieldKind.timeout));
      await e.pick('10 min');
      final step = {
        'repeat': 4,
        'do': [
          {
            'wait': [
              {'device': 'switch4-hol', 'point': 'in3', 'eq': false},
            ],
            'for': 60,
            'timeout': 600,
          },
        ],
      };
      expect(e.json['then'], [step]);
      e.s.selectForTest(repeat.id);
      await t.pumpAndSettle();
      await e.tap('block-skip');
      expect(e.json['then'], [
        {'skip': step},
      ]);
      await e.tap('block-undo');
      expect(e.json['then'], [step]);
    });

    testWidgets('pominięcie jedynego „jeżeli” z dwoma poziomami w środku jest za głębokie', (t) async {
      final e = await _open(
        t,
        blocks: all,
        rule: const {
          'name': 'x',
          'when': [
            {'time': '20:00'},
          ],
          'if': [night],
          'then': [
            {
              'if': [night],
              'then': [
                {
                  'repeat': 2,
                  'do': [
                    {'log': 'x'},
                  ],
                },
              ],
            },
          ],
        },
      );
      e.s.selectForTest(e.doc.then.single.id);
      await t.pumpAndSettle();
      await e.tap('block-skip');
      expect(find.textContaining('Za głęboko'), findsOneWidget);
      expect(e.s.doc.changed, isFalse);
      expect(t.widget<IconButton>(find.byKey(const Key('block-undo'))).onPressed, isNull);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('próba przez hub: wysyła regułę i pokazuje jego wyniki; bez odpowiedzi liczy telefon', (t) async {
      final e = await _open(t, rule: ruleExamples['hol'], blocks: all);
      e.bench.rules.answer = const RuleTest(conditions: [(path: 'if[0]', result: false, now: null)]);
      await t.tap(find.byKey(const Key('block-trial')));
      await t.pump();
      await t.pump();
      expect(find.textContaining('Warunki sprawdził hub'), findsOneWidget);
      expect(e.bench.rules.tested.single['if'], [night]);
      await t.pump(const Duration(milliseconds: 1100));
      expect(find.textContaining('Nie. Pomijam'), findsOneWidget, reason: 'w telefonie byłoby „Tak”');
      await t.pump(const Duration(seconds: 2));
      expect(e.bench.rules.saved, isEmpty);
      expect(e.bench.rules.ran, isEmpty);

      e.bench.rules.answer = null;
      await t.pump(const Duration(seconds: 4));
      await t.tap(find.byKey(const Key('block-trial')));
      await t.pump();
      await t.pump();
      expect(find.textContaining('Warunki sprawdził hub'), findsNothing);
      await t.pump(const Duration(milliseconds: 1100));
      expect(find.textContaining('Tak'), findsOneWidget);
      await t.tap(find.byKey(const Key('block-trial')));
      await t.pump(const Duration(seconds: 4));
    });

    testWidgets('próba przez hub: reguła zmieniona przed odpowiedzią nie dostaje cudzych wyników', (t) async {
      final e = await _open(t, rule: ruleExamples['hol'], blocks: all), late = Completer<void>();
      e.bench.rules
        ..answer = const RuleTest(conditions: [(path: 'if[0]', result: false, now: null)])
        ..delay = late.future;
      await t.tap(find.byKey(const Key('block-trial')));
      await t.pump();
      e.s.selectForTest((e.doc.then.single as IfStep).cond!.id);
      await t.pump();
      await t.tap(find.byKey(const Key('block-not')));
      await t.pump();
      late.complete();
      await t.pump();
      await t.pump();
      expect(find.textContaining('Uruchom próbę jeszcze raz'), findsOneWidget);
      expect(find.textContaining('Warunki sprawdził hub'), findsNothing);
      await t.pump(const Duration(seconds: 4));
    });

    testWidgets('próba przez hub: powód, dla którego hub nie przyjąłby reguły', (t) async {
      final e = await _open(t, rule: ruleExamples['hol'], blocks: all);
      e.bench.rules.answer = const RuleTest(problems: ['then[1] delay']);
      await t.tap(find.byKey(const Key('block-trial')));
      await t.pump();
      await t.pump();
      expect(find.textContaining('Hub nie przyjąłby tej reguły: then[1] delay'), findsOneWidget);
      await t.tap(find.byKey(const Key('block-trial')));
      await t.pump(const Duration(seconds: 4));
    });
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

  group('usuwanie i menu bloku', () {
    const sunset = {
      'name': 'Lampa',
      'when': [
        {'sun': 'sunset'},
      ],
      'then': [
        {
          'device': 'switch4-hol',
          'set': {'on1': true},
        },
      ],
    };
    const onlySunset = {
      'name': 'Lampa',
      'when': [
        {'sun': 'sunset'},
      ],
      'then': <Object>[],
    };

    Future<void> right(_Ed e, Offset at) async {
      await e.t.tapAt(at, buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
      await e.t.pumpAndSettle();
    }

    /// Lewy brzeg „Kiedy”, obok pól.
    Offset hat(_Ed e, [int id = hatId]) =>
        e.at(e.s.scene.bodies.firstWhere((b) => b.id == id).rect.topLeft + const Offset(9, 26));

    List<String> menu(WidgetTester t) => [
      for (final w in t.widgetList(find.byWidgetPredicate((w) => w is PopupMenuItem<String>)))
        '${(w as PopupMenuItem<String>).value}${w.enabled ? '' : ' -'}',
    ];

    for (final size in const [Size(990, 690), Size(1360, 800)]) {
      testWidgets('prawy przycisk, okno ${size.width.round()}: „Kiedy” z jednym zdarzeniem da się usunąć', (t) async {
        final e = await _open(t, rule: onlySunset, size: size);
        await right(e, hat(e));
        expect(menu(t), ['mode', 'clear']);
        await t.tap(find.byKey(const Key('blockDo-clear')));
        await t.pumpAndSettle();
        expect(e.doc.when, isEmpty);
        // Pole zdarzenia też należy do „Kiedy”.
        await e.keys(LogicalKeyboardKey.keyZ, ctrl: true);
        await right(e, e.at(e.s.scene.fields.first.rect.center));
        expect(menu(t), ['mode', 'delete']);
        await t.tap(find.byKey(const Key('blockDo-delete')));
        await t.pumpAndSettle();
        expect(e.doc.when, isEmpty);
      });
    }

    testWidgets('prawy przycisk: krok, warunek, operator i pomiar mają swoje czynności; tło cofa', (t) async {
      final e = await _open(t, rule: ruleExamples['hol'], size: const Size(990, 690), blocks: const {'any', 'not'});
      final before = '${e.json}';
      final branch = e.doc.then.whereType<IfStep>().firstOrNull;
      for (final b in e.s.scene.bodies.where((b) => !isHat(b.id)).toList()) {
        await right(e, e.at(b.rect.topLeft + const Offset(9, 20)));
        expect(menu(t), contains('delete'), reason: '$b');
        await t.tapAt(const Offset(985, 5));
        await t.pumpAndSettle();
        expect(menu(t), isEmpty);
      }
      expect(branch, isNotNull);
      await right(e, e.grab(branch!));
      await t.tap(find.byKey(const Key('blockDo-delete')));
      await t.pumpAndSettle();
      expect(e.doc.then, isEmpty);
      final empty = Offset(t.getSize(find.byKey(const Key('blockCanvas'))).width - 8, 400);
      await right(e, e.at(empty));
      expect(menu(t), ['undo', 'redo -', 'add']);
      await t.tap(find.byKey(const Key('blockDo-undo')));
      await t.pumpAndSettle();
      expect('${e.json}', before);
      await right(e, e.at(empty));
      expect(menu(t), ['undo -', 'redo', 'add']);
      await t.tap(find.byKey(const Key('blockDo-add')));
      await t.pumpAndSettle();
      expect(e.s.doc.stacks, hasLength(2));
      // Dwa stosy: osobno zdarzenie i cały stos.
      await right(e, hat(e));
      expect(menu(t), ['mode', 'down', 'clear', 'stack']);
      await t.tap(find.byKey(const Key('blockDo-stack')));
      await t.pumpAndSettle();
      expect(e.s.doc.stacks, hasLength(1));
      await t.pump(const Duration(seconds: 4));
    });

    testWidgets('Delete i Backspace: całe „Kiedy” z jednym zdarzeniem; kilka stosów usuwa stos', (t) async {
      for (final key in [LogicalKeyboardKey.delete, LogicalKeyboardKey.backspace]) {
        final e = await _open(t, rule: sunset, size: const Size(990, 690));
        await e.tapAt(hat(e));
        await e.keys(key);
        expect(e.doc.when, isEmpty);
        expect(e.doc.then, hasLength(1));
        // Puste „Kiedy” zostaje na nowe zdarzenie.
        await e.keys(key);
        expect(e.s.doc.stacks, hasLength(1));
        await t.pumpWidget(const SizedBox());
      }
      final bench = EditorBench(stacks: [for (final (id, j) in twoStacks) Automation.fromJson(id, j)]);
      addTearDown(bench.hub.dispose);
      final e = await _open(t, bench: bench, size: const Size(990, 690));
      await e.tapAt(hat(e));
      await e.keys(LogicalKeyboardKey.delete);
      expect(e.s.doc.stacks, hasLength(1));
      await t.pump(const Duration(seconds: 4));
    });

    for (final size in const [Size(990, 690), Size(360, 740)]) {
      testWidgets('okno ${size.width.round()}: „Usuń” widać od razu, reszta też pod „⋯”', (t) async {
        final e = await _open(t, rule: sunset, size: size, blocks: const {'skip'});
        final screen = Offset.zero & size;
        bool visible(String key) {
          final f = find.byKey(Key(key));
          return f.evaluate().isNotEmpty &&
              screen.contains(t.getTopLeft(f)) &&
              screen.contains(t.getBottomRight(f) - const Offset(1, 1));
        }

        await e.tapAt(hat(e));
        expect(visible('block-clear'), isTrue);
        await e.tapAt(e.grab(e.doc.then.single));
        expect(visible('block-delete'), isTrue);
        expect(visible('blockActions'), isTrue);
        await t.tap(find.byKey(const Key('blockActions')));
        await t.pumpAndSettle();
        expect(menu(t), ['copy', 'skip', 'aside', 'delete']);
        expect(visible('blockDo-delete'), isTrue);
        await t.tap(find.byKey(const Key('blockDo-delete')));
        await t.pumpAndSettle();
        expect(e.doc.then, isEmpty);
      });
    }

    testWidgets('pasek przy dużych literach mieści się w telefonie', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(t.platformDispatcher.clearAllTestValues);
      final e = await _open(t, rule: sunset, size: const Size(360, 740));
      await e.tapAt(e.at(const Offset(21, 40) * 1.6));
      expect(t.takeException(), isNull);
      expect(find.byKey(const Key('block-clear')), findsOneWidget);
    });

    testWidgets('„Kiedy” przeciąga się do kosza; upuszczone na regule wraca, obok innych zaczyna stos', (t) async {
      for (final (size, kind) in const [
        (Size(990, 690), PointerDeviceKind.mouse),
        (Size(390, 844), PointerDeviceKind.touch),
      ]) {
        final e = await _open(t, rule: sunset, size: size);
        await e.drag(hat(e), hat(e) + const Offset(60, 90), kind: kind);
        expect(e.s.doc.changed, isFalse, reason: 'jedyne zdarzenie wraca na miejsce');
        final bin = t.getCenter(find.byKey(const Key('shelf-0')));
        final g = await t.startGesture(hat(e), kind: kind);
        await t.pump(blockLiftDelay + const Duration(milliseconds: 20));
        await g.moveTo(Offset.lerp(hat(e), bin, 0.5)!);
        await t.pump();
        await g.moveTo(bin);
        await t.pump();
        expect(find.byKey(const Key('blockBin')), findsOneWidget);
        await g.up();
        await t.pumpAndSettle();
        expect(e.doc.when, isEmpty);
        await t.pumpWidget(const SizedBox());
      }

      final e = await _open(
        t,
        rule: const {
          'name': 'Dwa zdarzenia',
          'when': [
            {'sun': 'sunset'},
            {'time': '22:00'},
          ],
          'then': <Object>[],
        },
        size: const Size(990, 690),
      );
      final first = e.doc.when.first;
      final from = e.at(e.s.scene.fields.firstWhere((f) => f.ref.block == first.id).rect.center);
      await e.drag(from, hat(e) + const Offset(40, 0), kind: PointerDeviceKind.mouse);
      expect(e.s.doc.changed, isFalse, reason: 'to samo „Kiedy”: kolejność zostaje');
      await e.drag(from, e.at(e.s.scene.addStack!.center), kind: PointerDeviceKind.mouse);
      expect([for (final s in e.s.doc.stacks) s.when.length], [1, 1]);
    });
  });

  group('bloki odłożone na bok', () {
    const window = Size(990, 690), phone = Size(390, 844);
    final hol = ruleExamples['hol']!;

    List<StepBlock> inside(_Ed e) => (e.doc.then.single as IfStep).then;

    /// Puste miejsce na prawo od stosów.
    Offset empty(_Ed e, [double y = 300]) => e.at(Offset(e.s.scene.bodies.first.rect.right + 90, y));

    Future<void> mouse(_Ed e, Offset from, Offset to) => e.drag(from, to, kind: PointerDeviceKind.mouse);

    Future<void> menu(_Ed e, Block b, String id) async {
      await e.t.tapAt(e.grab(b), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
      await e.t.pumpAndSettle();
      await e.t.tap(find.byKey(Key('blockDo-$id')));
      await e.t.pumpAndSettle();
    }

    Future<void> quiet(WidgetTester t) => t.pump(const Duration(seconds: 6));

    /// Prostokąty wszystkiego, co leży na płótnie najwyżej (stosy i grupy), nie zachodzą na siebie.
    void apart(_Ed e) {
      final groups = [
        for (final d in [...e.s.doc.stacks, for (final g in e.s.doc.aside) g.doc])
          [
            for (final b in e.s.scene.bodies)
              if (b.id == d.hat || d.find(b.id) != null) b.rect,
          ].reduce((a, b) => a.expandToInclude(b)),
      ];
      for (final (i, a) in groups.indexed) {
        for (final b in groups.skip(i + 1)) {
          expect(a.overlaps(b), isFalse, reason: '$a i $b');
        }
      }
    }

    testWidgets('okno: krok upuszczony na tle zostaje na boku; reguła bez niego; cofnij i ponów', (t) async {
      final e = await _open(t, rule: hol, size: window);
      final step = inside(e)[1], to = empty(e) - const Offset(40, 0);
      await mouse(e, e.grab(step), to);
      expect(inside(e), hasLength(2));
      expect(e.s.doc.asideOf(step.id)?.doc.then.single.id, step.id);
      expect(find.textContaining('nie wykonują'), findsOneWidget);
      final rect = e.s.scene.bodies.firstWhere((b) => b.id == step.id).rect;
      expect((e.at(rect.topLeft) + const Offset(9, 26) - to).distance, lessThan(3), reason: 'tam, gdzie upuszczono');
      apart(e);
      expect(e.json['then'], [(hol['then']! as List)[0], (hol['then']! as List)[2]]);
      await e.tap('block-undo');
      expect(e.s.doc.aside, isEmpty);
      expect(e.json, hol);
      await e.tap('block-redo');
      expect(e.s.doc.aside, hasLength(1));
      await e.tap('block-undo');
      await quiet(t);
    });

    testWidgets('okno: Shift bierze wszystko poniżej, pierwszy klocek niesie grupę, wraca w całości', (t) async {
      final e = await _open(t, rule: hol, size: window);
      final ids = [for (final s in inside(e)) s.id];
      await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await mouse(e, e.grab(inside(e)[1]), empty(e));
      await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      List<int> aside() => [for (final s in e.s.doc.aside.single.doc.then) s.id];
      expect([for (final s in inside(e)) s.id], ids.take(1));
      expect(aside(), ids.skip(1));
      // Cała grupa w inne miejsce, potem z powrotem do „jeżeli”.
      await mouse(e, e.grab(e.s.doc.find(ids[1])!), empty(e, 450));
      expect(aside(), ids.skip(1));
      final branch = e.doc.then.single;
      await mouse(e, e.grab(e.s.doc.find(ids[1])!), e.gap((list: (owner: branch.id, key: 'then'), index: 1)));
      expect(e.s.doc.aside, isEmpty);
      expect(e.json, hol);
      await quiet(t);
    });

    testWidgets('okno: luźne grupy przyczepiają się do siebie, nowe nie nachodzą', (t) async {
      final e = await _open(t, rule: hol, size: window);
      final [a, b, c] = inside(e);
      await menu(e, a, 'aside');
      await menu(e, b, 'aside');
      await menu(e, c, 'aside');
      expect(e.s.doc.aside, hasLength(3));
      apart(e);
      expect(inside(e), isEmpty);
      final to = e.s.doc.asideOf(a.id)!.doc;
      await mouse(e, e.grab(e.s.doc.find(b.id)!), e.gap((list: to.mainRef, index: 1)));
      expect([for (final s in e.s.doc.asideOf(a.id)!.doc.then) s.id], [a.id, b.id]);
      expect(e.s.doc.aside, hasLength(2));
      apart(e);
      await quiet(t);
    });

    testWidgets('okno: warunek i pomiar na boku, warunek objęty operatorem i wraca na puste miejsce', (t) async {
      final e = await _open(t, rule: hol, size: window, blocks: const {'not', 'any', 'cmpPoint'});
      final branch = e.doc.then.single as IfStep, night = branch.cond!;
      await mouse(e, e.grab(night), empty(e));
      expect((e.doc.then.single as IfStep).cond, isNull);
      expect(e.s.doc.aside.single.doc.piece?.id, night.id);
      await menu(e, night, 'not');
      expect(e.s.doc.aside.single.doc.piece, isA<NotCond>());
      await menu(e, night, 'aside');
      expect(e.s.doc.aside, hasLength(2), reason: 'warunek wyjęty z „nie”');
      apart(e);
      await mouse(e, e.grab(night), e.slot((owner: branch.id, key: 'if')));
      expect(e.json, hol, reason: 'puste „nie” zostało na boku i niczemu nie wadzi');
      expect(e.s.doc.aside, hasLength(1));
      await e.group(BlockColor.cond);
      await mouse(e, t.getTopLeft(find.byKey(const Key('shelf-4'))) + const Offset(9, 14), empty(e, 520));
      expect(e.s.doc.aside, hasLength(2));
      expect(e.s.doc.aside.last.doc.piece, isA<ValueBlock>());
      expect(e.json, hol);
      await quiet(t);
    });

    testWidgets('telefon: z menu na bok pod stosy, przeciągnięcie na „upuść tutaj”, kosz', (t) async {
      final e = await _open(t, rule: hol, size: phone);
      final [a, b, c] = inside(e);
      await e.tapAt(e.grab(b));
      await e.tap('blockActions');
      await e.tap('blockDo-asideAll');
      expect([for (final s in e.s.doc.aside.single.doc.then) s.id], [b.id, c.id]);
      apart(e);
      final canvas = t.getRect(find.byKey(const Key('blockCanvas')));
      final under = e.s.scene.bodies.firstWhere((x) => x.id == b.id).rect;
      expect(under.top, greaterThan(e.s.scene.bodies.firstWhere((x) => x.id == a.id).rect.bottom));
      expect(under.right, lessThan(canvas.width));
      await quiet(t);
      // Pojedynczy klocek puszczony pod wszystkim zostaje osobno.
      await t.drag(find.byKey(const Key('blockCanvas')), const Offset(0, 600));
      await t.pumpAndSettle();
      final g = await t.startGesture(e.grab(a));
      await t.pump(blockLiftDelay + const Duration(milliseconds: 20));
      await g.moveTo(Offset(200, canvas.bottom - 60));
      await t.pump();
      // Przy dolnej krawędzi płótno przewija się samo, aż do „upuść tutaj”.
      final edge = t.getRect(find.byKey(const Key('blockCanvas'))).bottom - 15;
      for (var i = 0; i < 60; i++) {
        await g.moveTo(Offset(200, edge - i % 2));
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(find.byKey(const Key('blockAsideHint')), findsOneWidget);
      await g.up();
      await t.pumpAndSettle();
      expect(e.s.doc.aside, hasLength(2));
      apart(e);
      await quiet(t);
    });

    testWidgets('kosz usuwa grupę z boku; Usuń z menu jeden blok', (t) async {
      final e = await _open(t, rule: hol, size: window);
      final [a, b, _] = inside(e);
      await menu(e, a, 'asideAll');
      expect(e.s.doc.aside.single.doc.then, hasLength(3));
      await menu(e, b, 'delete');
      expect(e.s.doc.aside.single.doc.then, hasLength(2));
      await mouse(e, e.grab(a), const Offset(200, 400));
      expect(e.s.doc.aside, isEmpty);
      await quiet(t);
    });

    testWidgets('zapis: hub dostaje dokładnie to samo, a bloki na boku wracają po ponownym otwarciu', (t) async {
      final bench = EditorBench(initial: hol);
      addTearDown(bench.hub.dispose);
      final e = await _open(t, bench: bench, size: window);
      await e.group(BlockColor.logic);
      await mouse(e, t.getTopLeft(find.byKey(const Key('shelf-0'))) + const Offset(9, 26), empty(e));
      expect(e.s.doc.aside, hasLength(1), reason: 'puste „jeżeli” na boku');
      expect(e.s.doc.changed, isFalse);
      expect(await bench.drafts.load(), isEmpty, reason: 'to nie są niezapisane zmiany');
      expect(e.json, hol);
      await e.tap('blockSave');
      expect(jsonEncode(bench.rules.saved.single.toJson()), jsonEncode(Automation.fromJson('regula', hol).toJson()));
      await t.tap(find.text('otwórz'));
      await t.pumpAndSettle();
      final again = _Ed(t, bench);
      expect(again.s.doc.aside.single.doc.then.single, isA<IfStep>());
      expect(find.byKey(const Key('blockDraftNote')), findsNothing);
      await again.keys(LogicalKeyboardKey.escape);
      expect(find.byType(BlockEditorScreen), findsNothing, reason: 'wychodzi bez pytania');
      await quiet(t);
    });

    testWidgets('nowa automatyka: bloki na boku idą za nią pod nowe id, odrzucenie je usuwa', (t) async {
      final bench = EditorBench();
      addTearDown(bench.hub.dispose);
      var e = await _open(t, bench: bench, size: window);
      Future<void> put(double y) async {
        await e.group(BlockColor.device);
        await mouse(e, t.getTopLeft(find.byKey(const Key('shelf-0'))) + const Offset(9, 26), empty(e, y));
      }

      await put(300);
      expect(await bench.drafts.load(), hasLength(1), reason: 'nowa automatyka nie ginie');
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await e.tap('blockDiscard');
      expect(await bench.drafts.load(), isEmpty);
      expect(await bench.drafts.aside(), isEmpty);

      await t.tap(find.text('otwórz'));
      await t.pumpAndSettle();
      e = _Ed(t, bench);
      await put(300);
      await e.group(BlockColor.event);
      await e.tap('shelf-0');
      await e.tapAt(e.at(e.s.scene.bodies.firstWhere((b) => b.id == hatId).rect.topLeft + const Offset(9, 26)));
      await e.group(BlockColor.device);
      await e.tap('shelf-0');
      expect(e.doc.then, hasLength(1));
      await e.tap('blockSave');
      await t.enterText(find.byKey(const Key('blockName')), 'Hol');
      await t.pump();
      await e.pick('OK');
      expect((await bench.drafts.aside()).keys, [bench.rules.saved.single.id]);
      expect(await bench.drafts.load(), isEmpty);
      await quiet(t);
    });

    testWidgets('formularz: jego zapis nie rusza bloków na boku ani nie dostaje ich', (t) async {
      final given = <Automation>[];
      final bench = EditorBench(
        initial: ruleExamples['przycisk'],
        openForm: (_, a) async {
          given.add(a);
          return a.id;
        },
      );
      addTearDown(bench.hub.dispose);
      final e = await _open(t, bench: bench, size: window);
      final before = e.json;
      await e.group(BlockColor.logic);
      await mouse(e, t.getTopLeft(find.byKey(const Key('shelf-0'))) + const Offset(9, 26), empty(e));
      await e.tap('blockMenu');
      await e.pick('Edytuj w formularzu');
      expect(given.single.toJson(), before);
      expect((await bench.drafts.aside()).keys, ['regula']);
      await quiet(t);
    });

    testWidgets('niekompletne i nieznane bloki na boku nie blokują zapisu ani próby', (t) async {
      final e = await _open(t, rule: hol, size: window);
      await e.group(BlockColor.logic);
      await mouse(e, t.getTopLeft(find.byKey(const Key('shelf-0'))) + const Offset(9, 26), empty(e));
      expect(e.s.doc.problems(), isEmpty);
      await e.tap('block-trial');
      await e.tap('block-trial');
      expect(find.byKey(const Key('blockHubProblem')), findsNothing);
      await quiet(t);
    });
  });
}
