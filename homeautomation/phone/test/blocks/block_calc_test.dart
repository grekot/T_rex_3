// Działania i logika na zmiennych (`calc`, docs/ZMIENNE.md pkt 6): liczenie, model, zdania, próba, edytor, formularz obok.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_automation.dart';
import 'package:homeautomation/blocks/block_catalog.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/blocks/block_layout.dart';
import 'package:homeautomation/blocks/block_model.dart';
import 'package:homeautomation/blocks/block_shelf.dart';
import 'package:homeautomation/blocks/block_text.dart';
import 'package:homeautomation/blocks/block_trial.dart';
import 'package:homeautomation/models/calc.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/hub_var.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/rule_status.dart';
import 'package:homeautomation/models/scene.dart';
import 'package:homeautomation/ui/automations_screen.dart';

import '../support/block_catalog.dart';
import '../support/var_hub.dart';

const _on = {varFeature, calcFeature, 'cmpPoint', 'any', 'not', 'skip'};

const Json _vars = {
  ...homeVars,
  'urlop': {'name': 'Urlop', 'type': 'bool', 'start': false},
};

const _temp = {'device': 'ble-salon', 'point': 'temp'};
const _prog = {'var': 'prog'};
const _drzwi = {'var': 'drzwi'};

Json _calc(String op, Object a, [Object? b]) => {'calc': op, 'a': a, 'b': ?b};

Json _rule(List<Object> then, {List<Object> conds = const []}) => {
  'name': 'R',
  'enabled': true,
  'when': [
    {'time': '8:00'},
  ],
  if (conds.isNotEmpty) 'if': conds,
  'then': then,
};

RuleDoc _doc(Json j) => RuleDoc.of(Automation.fromJson('r', j));

BlockCatalog _catalog() => testCatalog().withVars(
  hubVars(const {'vars': _vars}),
  (v) => const {'goscie': true, 'urlop': false, 'drzwi': 4, 'prog': 21.5}[v.id],
);

Json _shared() =>
    (jsonDecode(File('test/support/automatyzacje-przyklady.json').readAsStringSync()) as Map).cast<String, dynamic>();

void main() {
  setUpAll(loadShotFonts);

  group('liczenie', () {
    test('wspólne przykłady kroków: wynik albo powód jak w hubie', () {
      final eval = _shared()['eval'] as Map, now = eval['now'] as Map, states = eval['states'] as Map;
      final env = TrialEnv(
        now: DateTime.parse('${now['date']} ${now['time']}'),
        night: now['night'] as bool,
        point: (device, point) => (states[device] as Map?)?[point],
      )..vars.addAll((eval['vars'] as Map).cast<String, Object?>());
      final cases = (eval['values'] as List).cast<Map>();
      expect(cases, isNotEmpty);
      for (final c in cases) {
        final op = c.containsKey('set') ? 'set' : 'add';
        final s = _doc(
          _rule([
            {'var': 'x', op: c[op]!},
          ]),
        ).then.single;
        expect(s, isA<VarStep>(), reason: '$c');
        final r = varAfter(s as VarStep, env, was: c['start'] ?? 0, number: c['type'] == 'number');
        expect(r.value, c['result'], reason: '$c');
        final why = switch (r.fail) {
          null => null,
          CalcFail.noData => 'brak danych',
          CalcFail.zero => 'dzielenie przez 0',
          CalcFail.type => 'typ',
          CalcFail.range => 'zakres',
        };
        expect(why, c['error'], reason: '$c');
      }
    });

    test('nawiasy tylko tam, gdzie bez nich znaczyłoby co innego', () {
      String text(Object w) => calcText(w, place: (j) => '${j['var'] ?? j['point']}', number: (v) => numberText(v));
      expect(text(_calc('sub', _temp, 0.5)), 'temp − 0,5');
      expect(text(_calc('mul', _calc('add', _prog, 1), 2)), '(prog + 1) × 2');
      expect(text(_calc('add', _calc('mul', _prog, 2), 1)), 'prog × 2 + 1');
      expect(text(_calc('sub', 10, _calc('sub', _prog, 1))), '10 − (prog − 1)');
      expect(text(_calc('sub', _calc('sub', 10, _prog), 1)), '10 − prog − 1');
      expect(text(_calc('div', 10, _calc('mul', _prog, 2))), '10 ÷ (prog × 2)');
      expect(text(_calc('add', _prog, -1)), 'prog + (−1)');
      expect(text(_calc('mod', _calc('add', _drzwi, 1), 3)), 'reszta z (drzwi + 1) ÷ 3');
      expect(text(_calc('mul', _calc('max', _prog, 5), 2)), '(większa z prog i 5) × 2');
      expect(text(_calc('round', _calc('abs', _prog))), 'zaokrąglij (prog bez znaku)');
    });
  });

  group('model', () {
    test('wspólna scena: znana, bez zmian, potrzebuje dokładnie tego, co ma w pliku', () {
      final v = (_shared()['valid'] as List).cast<Map>().last, j = (v['scene'] as Map).cast<String, dynamic>();
      final d = _doc(_rule((j['actions'] as List).cast<Object>()));
      expect(d.hasUnknown, isFalse);
      expect(jsonEncode([for (final s in d.then) s.toJson()]), jsonEncode(j['actions']));
      expect(d.needs.keys, unorderedEquals(v['blocks'] as List));
      expect(d.problems(features: {for (final b in v['blocks'] as List) '$b'}), isEmpty);
      expect(jsonEncode(d.clone().toDraft()), jsonEncode(d.toDraft()));
    });

    test('hub bez działań: ostrzeżenie przy bloku, a zapis bez zmian', () {
      final j = _rule([
        {'var': 'prog', 'set': _calc('sub', _temp, 0.5)},
        {'var': 'prog', 'set': _drzwi},
        {
          'var': 'goscie',
          'set': {
            'if': [
              {'sun': 'night'},
            ],
          },
        },
        {'var': 'prog', 'add': _temp},
      ]);
      expect(_doc(j).toAutomation().toJson(), j);
      expect(_doc(j).needs.keys, contains(calcFeature));
      expect(_doc(j).problems(features: {varFeature}), isEmpty, reason: 'co hub już ma, tego się nie blokuje');
      // Te same bloki, ale dołożone teraz.
      RuleDoc fresh(Json j) => RuleDoc.fromDraft(_doc(j).toDraft(), _doc(_rule(const [])).source);
      final d = fresh(j);
      expect([
        for (final p in d.problems(features: {..._on}..remove(calcFeature))) p.text,
      ], contains(contains('nie zna jeszcze działań na zmiennych')));
      // Dwa razy „tak / nie” wygląda w zapisie jak zwykłe porównanie, więc typ podaje edytor.
      final bools = fresh(
        _rule(
          const [
            {'log': 'a'},
          ],
          conds: const [
            {
              'var': 'goscie',
              'eq': {'var': 'urlop'},
            },
          ],
        ),
      );
      bool? yesNo(OvalBlock v) => v is ValueBlock ? _catalog().isYesNo(v.device, v.point) : false;
      expect(bools.problems(features: {varFeature}, yesNo: yesNo).single.text, contains('„tak / nie”'));
      expect(bools.problems(features: _on, yesNo: yesNo), isEmpty);
    });

    test('ostrzeżenia: 6 poziomów, dzielenie przez 0, „przez …” przy działaniu, puste miejsce', () {
      Object deep(int n) => n == 0 ? 1 : _calc('abs', deep(n - 1));
      List<String> problems(Json step, {List<Object> conds = const []}) => [
        for (final p in _doc(_rule([step], conds: conds)).problems(features: {..._on, 'condFor'})) p.text,
      ];
      expect(problems({'var': 'prog', 'set': deep(5)}), isEmpty);
      expect(problems({'var': 'prog', 'set': deep(6)}).single, contains('5 poziomach'));
      expect(problems({'var': 'prog', 'set': _calc('add', 1, _calc('div', _prog, 0))}).single, contains('przez 0'));
      expect(problems({'var': 'prog', 'set': _calc('mod', _prog, 0)}).single, contains('przez 0'));
      expect(
        problems(
          {'log': 'a'},
          conds: [
            {..._calc('mod', _drzwi, 3), 'eq': 0, 'for': 60},
          ],
        ).single,
        contains('przez …'),
      );
      final d = _doc(
        _rule([
          {
            'var': 'goscie',
            'set': {
              'if': [
                {'sun': 'night'},
              ],
            },
          },
        ]),
      );
      (d.then.single as VarStep).cond = null;
      expect(d.problems(features: _on), hasLength(1));
      expect(d.isHole((owner: d.then.single.id, key: 'set')), isTrue);
    });

    test('zapis najwyżej na 28 poziomach, a dla starszego huba na 24', () {
      Object calc(int n) => n == 0 ? _prog : _calc('abs', calc(n - 1));
      Json cond(int n) => n == 0
          ? {'var': 'prog', 'gt': calc(5)}
          : {
              n.isOdd ? 'any' : 'all': [
                cond(n - 1),
                {'sun': 'day'},
              ],
            };
      Json step(int n) => {
        'if': [
          {'sun': 'night'},
        ],
        'then': [
          {
            'skip': n == 0
                ? {
                    'var': 'goscie',
                    'set': {
                      'if': [cond(5)],
                    },
                  }
                : step(n - 1),
          },
        ],
      };
      // Drugi krok, bo samo jedno „jeżeli” zapisuje się płycej, w `if` reguły.
      const log = {'log': 'a'};
      final base = _doc(_rule(const [])).source;
      List<String> problems(Json s, Set<String> features) => [
        for (final p in RuleDoc.fromDraft(_doc(_rule([s, log])).toDraft(), base).problems(features: features)) p.text,
      ];
      const all = {..._on, 'all', 'condFor'};
      final deep = <String, dynamic>{'skip': step(1)};
      expect(jsonLevels(_rule([deep])), 29);
      expect(jsonLevels(_rule([step(1)])), 28);
      expect(problems(step(1), all), isEmpty);
      expect(problems(deep, all), [contains('hub czyta 28')]);
      expect(jsonLevels(_rule([step(0)])), 25);
      expect(problems(step(0), all), isEmpty);
      expect(problems(step(0), {...all}..remove(calcFeature)), contains(contains('hub czyta 24')));
      final had = _doc(_rule([deep]));
      expect(had.problems(features: all), isEmpty, reason: 'co hub już ma, tego się nie blokuje');
      expect(hubRemarkText('json: za gleboko (max 28)'), 'za dużo bloków jeden w drugim');
    });

    test('używana w: w głębi działań i w warunku kroku „ustaw”', () {
      expect(varNames(_calc('add', 1, _calc('mul', _temp, _calc('round', _prog)))), {'prog'});
      expect(
        varNames({
          'var': 'alarm',
          'set': {
            'if': [
              {
                'any': [
                  {..._calc('mod', _drzwi, 3), 'eq': _calc('add', _prog, 1)},
                ],
              },
            ],
          },
        }),
        {'alarm', 'drzwi', 'prog'},
      );
    });

    test('miejsca z huba prowadzą do bloku w środku „ustaw”', () {
      final d = _doc(
        _rule([
          {
            'var': 'goscie',
            'set': {
              'if': [
                {'sun': 'night'},
                {
                  'any': [
                    {'sun': 'day'},
                    {..._calc('mod', _drzwi, 3), 'eq': 0},
                  ],
                },
              ],
            },
          },
        ]),
      );
      final step = d.then.single as VarStep, any = (step.cond! as JoinCond).b! as JoinCond;
      expect(d.blockAt('then[0].set.if[0]'), (step.cond! as JoinCond).a!.id);
      expect(d.blockAt('then[0].set.if[1].any[1]'), any.b!.id);
      expect(hubRemarkText('then[0] var: set calc'), 'krok 1: źle zapisane działanie');
      expect(hubRemarkText('then[0].set.if[1] calc'), 'krok 1, warunek 2: źle zapisane działanie');
    });

    test('odłożone działanie wraca takie samo', () {
      final d = AutomationDoc.empty(name: 'R')
        ..putAside(steps: const [], piece: OvalBlock.fromJson(_calc('mul', _calc('add', _temp, 1), _prog)));
      final json = jsonEncode(d.asideJson()), back = AutomationDoc.empty(name: 'R');
      back.loadAside([for (final j in jsonDecode(json) as List) (j as Map).cast<String, dynamic>()]);
      expect(jsonEncode(back.asideJson()), json);
      expect(back.aside.single.doc.piece, isA<CalcBlock>());
    });

    test('zdania', () {
      final t = BlockText(_catalog(), calc: true);
      final d = _doc(
        _rule([
          {'var': 'prog', 'set': _calc('sub', _temp, 0.5)},
          {'var': 'drzwi', 'add': _calc('mul', _calc('add', _drzwi, 1), 2)},
          {
            'var': 'goscie',
            'set': {
              'if': [
                {
                  'var': 'goscie',
                  'ne': {'var': 'urlop'},
                },
              ],
            },
          },
        ]),
      );
      final said = [for (final s in d.then) t.sentence(d, s)];
      expect(said[0], matches(RegExp(r'^ustaw Próg w salonie na \(?.*temperatura − 0,5\)?$')));
      expect(said[1], contains('(Ile razy otwarto drzwi + 1) × 2'));
      expect(said[2], contains('Goście ≠ Urlop'));
    });

    test('półka: działania tylko z `calc`', () {
      List<ShelfItem> ops(Set<String> f) =>
          shelfGroups(_catalog(), features: f).firstWhere((g) => g.color == BlockColor.op).items;
      expect(ops(_on).where((i) => i.block is CalcBlock), hasLength(calcOps.length));
      expect(ops({..._on}..remove(calcFeature)).where((i) => i.block is CalcBlock), isEmpty);
    });
  });

  test('próba mówi, dlaczego się nie da', () {
    String run(Json step) => runTrial(
      _doc(_rule([step])),
      BlockText(_catalog(), calc: true),
      TrialEnv.live(_catalog(), sunrise: '06:41', sunset: '16:32', now: DateTime(2026, 1, 5, 19)),
    ).last.text;
    expect(run({'var': 'prog', 'set': _calc('sub', _temp, 0.5)}), contains('było 21,5 °C, jest 21,9 °C'));
    expect(run({'var': 'prog', 'set': _calc('div', 1, _calc('sub', _drzwi, 4))}), contains('dzielenie przez 0'));
    expect(run({'var': 'prog', 'set': _calc('mul', 1000000, 2)}), contains('poza zakresem'));
    expect(
      run({
        'var': 'prog',
        'set': _calc('add', {'var': 'goscie'}, 1),
      }),
      contains('to nie jest liczba'),
    );
    expect(
      run({
        'var': 'goscie',
        'set': {
          'if': [
            {'device': 'nie-ma', 'point': 'temp', 'gt': 1},
          ],
        },
      }),
      allOf(contains('Nie da się sprawdzić warunku'), contains('bez zmiany')),
    );
  });

  Future<EditorBench> home(
    WidgetTester t, {
    Json? initial,
    Json scenes = const {},
    bool calc = true,
    Size size = const Size(400, 1400),
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = EditorBench(
      varHub: VarHub(vars: _vars, values: const {'goscie': true, 'urlop': false, 'drzwi': 4, 'prog': 21.5}, calc: calc),
      initial: initial,
      blocks: calc ? _on : ({..._on}..remove(calcFeature)),
    );
    addTearDown(b.hub.dispose);
    await t.runAsync(() async {
      for (final e in scenes.entries) {
        await b.scenes.save(b.hub.homeId, Scene.fromJson(e.key, e.value as Json));
      }
      await b.connect();
    });
    return b;
  }

  Future<void> pick(WidgetTester t, String text) async {
    await t.tap(find.text(text).last);
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.ensureVisible(find.byKey(Key(key)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key(key)));
    await t.pumpAndSettle();
  }

  group('edytor', () {
    Future<BlockEditorScreenState> open(WidgetTester t, EditorBench b) async {
      await t.pumpWidget(b.app());
      await t.tap(find.text('otwórz'));
      await t.pumpAndSettle();
      return t.state(find.byType(BlockEditorScreen));
    }

    Offset at(WidgetTester t, Offset p) => t.getTopLeft(find.byKey(const Key('blockCanvas'))) + p;

    Offset slot(WidgetTester t, BlockEditorScreenState s, SlotRef r) =>
        at(t, s.scene.slots.firstWhere((x) => x.ref == r).rect.center);

    Future<void> field(WidgetTester t, BlockEditorScreenState s, Block b, FieldKind kind) async {
      await t.tapAt(at(t, s.scene.fields.firstWhere((f) => f.ref.block == b.id && f.ref.kind == kind).rect.center));
      await t.pumpAndSettle();
    }

    /// [aim] - cel liczony po podniesieniu klocka, bo reszta się wtedy przesuwa (człowiek też celuje w to, co widzi).
    Future<void> drag(WidgetTester t, Offset from, Offset Function() aim) async {
      final g = await t.startGesture(from);
      await t.pump(blockLiftDelay + const Duration(milliseconds: 20));
      final to = aim();
      for (var i = 1; i <= 4; i++) {
        await g.moveTo(Offset.lerp(from, to, i / 4)!);
        await t.pump();
      }
      await g.up();
      await t.pumpAndSettle();
    }

    Future<void> undo(WidgetTester t) async {
      await t.tap(find.byTooltip('Cofnij'));
      await t.pumpAndSettle();
    }

    /// Lewy brzeg bloku, obok wszystkiego, co ma w środku.
    Offset grab(WidgetTester t, BlockEditorScreenState s, Block b) =>
        at(t, s.scene.bodies.lastWhere((x) => x.id == b.id).rect.centerLeft + const Offset(4, 0));

    Json step(BlockEditorScreenState s, [int i = 0]) => s.doc.stacks.first.then[i].toJson();

    testWidgets('z półki na liczbę: obejmuje ją, a znak zmienia się stuknięciem', (t) async {
      final s = await open(
        t,
        await home(
          t,
          initial: _rule([
            {'var': 'prog', 'set': 20},
          ]),
        ),
      );
      final set = s.doc.stacks.first.then.single as VarStep;
      await tap(t, 'blockGroup-op');
      final shelf = shelfGroups(_catalog(), features: _on).firstWhere((g) => g.color == BlockColor.op).items;
      final key = Key('shelf-${shelf.indexWhere((i) => i.block is CalcBlock)}');
      await t.dragUntilVisible(find.byKey(key), find.byKey(const PageStorageKey('shelf-op')), const Offset(0, -120));
      await t.pumpAndSettle();
      await drag(
        t,
        t.getTopLeft(find.byKey(key)) + const Offset(6, 16),
        () => slot(t, s, (owner: set.id, key: 'right')),
      );
      expect(step(s), {'var': 'prog', 'set': _calc('add', 20, 1)});
      final c = (s.doc.stacks.first.then.single as VarStep).other! as CalcBlock;
      await field(t, s, c, FieldKind.op);
      await pick(t, '×  pomnóż');
      expect(step(s), {'var': 'prog', 'set': _calc('mul', 20, 1)});
      await field(t, s, c, FieldKind.op);
      await pick(t, 'zaokrąglij do całości');
      expect(step(s), {'var': 'prog', 'set': _calc('round', 20)});
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('dotykiem, bez przeciągania: pomiar w działanie, działanie na działaniu, z powrotem', (t) async {
      final s = await open(
        t,
        await home(
          t,
          initial: _rule([
            {'var': 'prog', 'set': 20},
          ]),
        ),
      );
      final set = s.doc.stacks.first.then.single;
      await field(t, s, set, FieldKind.number);
      await pick(t, 'Zmienna, pomiar albo działanie…');
      await pick(t, '−  odejmij');
      expect(step(s)['set'], _calc('sub', 20, 1));
      s.addFromShelf(ShelfItem(ValueBlock('ble-salon', 'temp')));
      await t.pumpAndSettle();
      expect(step(s)['set'], _calc('sub', _temp, 1));
      final c = (s.doc.stacks.first.then.single as VarStep).other! as CalcBlock;
      s.selectForTest(c.id);
      s.addFromShelf(ShelfItem(CalcBlock.fresh('round')));
      await t.pumpAndSettle();
      expect(step(s)['set'], _calc('round', _calc('sub', _temp, 1)));
      await tap(t, 'block-first');
      expect(step(s)['set'], _calc('sub', _temp, 1));
      s.selectForTest(s.doc.stacks.first.then.single.id);
      await t.pumpAndSettle();
      await tap(t, 'block-number');
      expect(step(s), {'var': 'prog', 'set': 20}, reason: 'liczba czekała pod działaniem');
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('chwyt za brzeg małego owalu bierze ten owal, a za brzeg dużego całość', (t) async {
      final rule = _rule([
        {'var': 'drzwi', 'set': 0},
        {'var': 'prog', 'set': _calc('mul', _calc('add', _prog, 1), 2)},
      ]);
      final s = await open(t, await home(t, initial: rule));
      VarStep of(int i) => s.doc.stacks.first.then[i] as VarStep;
      SlotRef target() => (owner: of(0).id, key: 'right');
      final outer = of(1).other! as CalcBlock, inner = outer.a! as CalcBlock, deep = inner.a!;
      await drag(t, grab(t, s, deep), () => slot(t, s, target()));
      expect(
        [step(s, 1), step(s)],
        [
          {'var': 'prog', 'set': _calc('mul', _calc('add', 0, 1), 2)},
          {'var': 'drzwi', 'set': _prog},
        ],
      );
      await undo(t);
      await drag(t, grab(t, s, s.doc.find(inner.id)!), () => slot(t, s, target()));
      expect([step(s, 1)['set'], step(s)['set']], [_calc('mul', 0, 2), _calc('add', _prog, 1)]);
      await undo(t);
      await drag(t, grab(t, s, s.doc.find(outer.id)!), () => slot(t, s, target()));
      expect([step(s, 1)['set'], step(s)['set']], [0, _calc('mul', _calc('add', _prog, 1), 2)]);
      await undo(t);
      expect(step(s, 1), (rule['then'] as List).last);
      // Upuszczanie trafia w miejsce pod palcem, a nie w działanie dookoła, choć po podniesieniu wszystko się zwęża.
      await drag(t, grab(t, s, s.doc.find(deep.id)!), () => slot(t, s, (owner: outer.id, key: 'y')));
      expect(step(s, 1)['set'], _calc('mul', _calc('add', 0, 1), _prog));
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('owal zamiast całego działania: działanie zostaje na boku', (t) async {
      final s = await open(
        t,
        await home(
          t,
          initial: _rule([
            {'var': 'prog', 'set': _calc('round', _calc('add', _drzwi, 1))},
          ]),
        ),
      );
      final to = s.doc.stacks.first.then.single as VarStep;
      final old = to.other!.toJson();
      s.selectForTest(to.id);
      s.addFromShelf(ShelfItem(ValueBlock.variable('prog')));
      await t.pumpAndSettle();
      expect(step(s)['set'], _prog);
      expect((s.doc.aside.single.doc.piece! as CalcBlock).toJson(), old);
      expect(find.textContaining('leży teraz na boku'), findsOneWidget);
      await undo(t);
      expect(s.doc.aside, isEmpty);
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('wpisane 0 w dzieleniu: od razu słychać i nie da się zapisać', (t) async {
      final b = await home(
        t,
        initial: _rule([
          {'var': 'prog', 'set': _calc('div', _prog, 2)},
        ]),
      );
      final s = await open(t, b);
      final c = (s.doc.stacks.first.then.single as VarStep).other! as CalcBlock;
      await field(t, s, c, FieldKind.second);
      await tap(t, 'blockLess');
      await tap(t, 'blockLess');
      await tap(t, 'blockDone');
      expect(step(s)['set'], _calc('div', _prog, 0));
      expect(find.textContaining('Nie da się dzielić przez 0'), findsOneWidget);
      final before = b.rules.saved.length;
      await tap(t, 'blockSave');
      expect(b.rules.saved, hasLength(before));
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('tak / nie z warunku: puste miejsce, warunek z półki, drugi łączy się, i z powrotem', (t) async {
      final s = await open(
        t,
        await home(
          t,
          initial: _rule([
            {'var': 'goscie', 'set': true},
          ]),
        ),
      );
      final set = s.doc.stacks.first.then.single;
      await field(t, s, set, FieldKind.value);
      await pick(t, 'zależnie od warunku…');
      expect(s.doc.stacks.first.isHole((owner: set.id, key: 'set')), isTrue);
      s.addFromShelf(ShelfItem(LeafCond({'sun': 'night'})));
      await t.pumpAndSettle();
      expect(step(s)['set'], {
        'if': [
          {'sun': 'night'},
        ],
      });
      s.addFromShelf(
        ShelfItem(CmpCond(ValueBlock.variable('goscie'), 'eq', true, other: ValueBlock.variable('urlop'))),
      );
      await t.pumpAndSettle();
      expect(step(s)['set'], {
        'if': [
          {'sun': 'night'},
          {
            'var': 'goscie',
            'eq': {'var': 'urlop'},
          },
        ],
      });
      s.selectForTest(set.id);
      await t.pumpAndSettle();
      await tap(t, 'block-number');
      expect(step(s), {'var': 'goscie', 'set': true});
      await field(t, s, s.doc.stacks.first.then.single, FieldKind.value);
      await pick(t, 'jak inna zmienna albo czujnik…');
      await t.pumpAndSettle();
      expect(find.text('Próg w salonie'), findsNothing, reason: 'liczba tu nie pasuje');
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('typy: liczba nie wchodzi w tak / nie, a po wyjęciu przepisanej zmiennej wraca „tak”', (t) async {
      final s = await open(
        t,
        await home(
          t,
          initial: _rule(
            [
              {
                'var': 'goscie',
                'set': {'var': 'urlop'},
              },
            ],
            conds: [
              {
                'var': 'goscie',
                'eq': {'var': 'urlop'},
              },
            ],
          ),
        ),
      );
      final d = s.doc.stacks.first, set = d.blocks.whereType<VarStep>().single;
      final cmp = d.blocks.whereType<CmpCond>().single;
      s.selectForTest(set.id);
      s.addFromShelf(ShelfItem(ValueBlock.variable('prog')));
      await t.pumpAndSettle();
      expect(find.textContaining('„tak” albo „nie”'), findsWidgets);
      expect(s.doc.find(set.id)!, isA<VarStep>().having((x) => x.other!.toJson(), 'bez zmian', {'var': 'urlop'}));
      s.selectForTest(set.other!.id);
      await t.pumpAndSettle();
      await tap(t, 'block-delete');
      expect((s.doc.find(set.id)! as VarStep).toJson(), {'var': 'goscie', 'set': true});
      s.selectForTest(cmp.other!.id);
      await t.pumpAndSettle();
      await tap(t, 'block-delete');
      expect((s.doc.find(cmp.id)! as CmpCond).toJson(), {'var': 'goscie', 'eq': true});
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('„przez …” nie da się dodać do porównania z działaniem', (t) async {
      final s = await open(
        t,
        await home(
          t,
          initial: _rule(
            [
              {'log': 'a'},
            ],
            conds: [
              {..._calc('mod', _drzwi, 3), 'eq': 0},
              {..._temp, 'gt': 20},
            ],
          ),
        ),
      );
      final [calc, plain] = s.doc.stacks.first.blocks.whereType<CmpCond>().toList();
      s.selectForTest(calc.id);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('block-held')), findsNothing);
      s.selectForTest(plain.id);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('block-held')), findsOneWidget);
    });

    testWidgets('za głęboko: szóste działanie nie wchodzi', (t) async {
      Object deep(int n) => n == 0 ? 1 : _calc('abs', deep(n - 1));
      final s = await open(
        t,
        await home(
          t,
          initial: _rule([
            {'var': 'prog', 'set': deep(5)},
          ]),
        ),
      );
      s.selectForTest((s.doc.stacks.first.then.single as VarStep).other!.id);
      s.addFromShelf(ShelfItem(CalcBlock.fresh('round')));
      await t.pumpAndSettle();
      expect(step(s)['set'], deep(5));
      expect(find.textContaining('5 poziomach'), findsWidgets);
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('hub bez `calc`: „tak / nie” i liczba jak dotąd', (t) async {
      final s = await open(
        t,
        await home(
          t,
          calc: false,
          initial: _rule([
            {'var': 'goscie', 'set': true},
            {'var': 'drzwi', 'add': 1},
          ]),
        ),
      );
      final [set, add] = s.doc.stacks.first.then;
      await field(t, s, set, FieldKind.value);
      expect(find.text('zależnie od warunku…'), findsNothing);
      await pick(t, 'nie');
      expect(step(s), {'var': 'goscie', 'set': false});
      await field(t, s, add, FieldKind.change);
      expect(find.text('Zmienna, pomiar albo działanie…'), findsNothing);
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      s.selectForTest(add.id);
      s.addFromShelf(ShelfItem(ValueBlock('ble-salon', 'temp')));
      await t.pumpAndSettle();
      expect(step(s, 1), {'var': 'drzwi', 'add': 1});
      await t.pump(const Duration(seconds: 10));
    });
  });

  group('formularz obok puzli', () {
    final steps = <Object>[
      {'var': 'prog', 'set': _calc('mul', _calc('sub', _temp, 0.5), 2)},
      {'var': 'drzwi', 'add': _prog},
      {
        'var': 'goscie',
        'set': {
          'if': [
            {
              'var': 'goscie',
              'ne': {'var': 'urlop'},
            },
            {'sun': 'night'},
          ],
        },
      },
    ];
    final conds = <Object>[
      {..._calc('mod', _drzwi, 3), 'eq': 0},
      {..._temp, 'gt': _calc('add', _prog, 1)},
    ];

    testWidgets('reguła: opisana słowami i zapisana bez zmian', (t) async {
      final rule = _rule(steps, conds: conds), b = await home(t, size: const Size(400, 2400));
      b.rules.saved.add(Automation.fromJson('r', rule));
      await t.pumpWidget(b.list());
      await t.pumpAndSettle();
      await t.tap(find.byType(PopupMenuButton<String>).last);
      await t.pumpAndSettle();
      await pick(t, 'Edytuj w formularzu');
      expect(find.byType(AutomationEditorScreen), findsOneWidget);
      expect(find.textContaining('− 0,5) × 2'), findsOneWidget);
      expect(find.textContaining('reszta z Ile razy otwarto drzwi ÷ 3 = 0'), findsOneWidget);
      expect(find.textContaining('czy Goście ≠ Urlop i po zmroku'), findsOneWidget);
      expect(find.textContaining('{'), findsNothing, reason: 'żadnego surowego zapisu');
      await t.enterText(find.byKey(const Key('automationName')), 'Inna');
      await t.pumpAndSettle();
      await tap(t, 'automationSave');
      expect(jsonEncode(b.rules.saved.last.toJson()), jsonEncode({...rule, 'name': 'Inna'}));
    });

    testWidgets('scena: zapis z formularza nie rusza działań', (t) async {
      final scene = <String, dynamic>{'name': 'Dobranoc', 'actions': steps};
      final b = await home(t, scenes: {'noc': scene});
      await t.pumpWidget(b.sceneList());
      await t.pumpAndSettle();
      await tap(t, 'sceneMenu-noc');
      await pick(t, 'Edytuj w formularzu');
      await tap(t, 'sceneSave');
      expect(b.hub.scenes.single.toJson(), scene);
    });
  });
}
