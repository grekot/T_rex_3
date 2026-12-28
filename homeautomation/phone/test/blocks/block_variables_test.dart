// Zmienne huba: model, półka, wybór i tworzenie z bloku, próba na kopii, ekran „Zmienne”, kafelek, formularz obok.

import 'dart:convert';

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
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/errors.dart';
import 'package:homeautomation/data/hub_vars.dart';
import 'package:homeautomation/data/thermostat_connection.dart';
import 'package:homeautomation/models/dashboard.dart';
import 'package:homeautomation/models/describe.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/hub_var.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/scene.dart';
import 'package:homeautomation/ui/automations_screen.dart';
import 'package:homeautomation/ui/dashboard_tiles.dart';
import 'package:homeautomation/ui/widget_editor.dart';

import '../support/block_catalog.dart';
import '../support/var_hub.dart';

const _on = {varFeature, 'cmpPoint', 'any', 'skip'};

/// Wszystkie postacie z kontraktu.
const Json _all = {
  'name': 'Zmienne',
  'enabled': true,
  'when': [
    {'var': 'goscie', 'eq': true},
    {'var': 'drzwi', 'gte': 5},
    {'var': 'goscie', 'ne': true, 'for': 60},
  ],
  'if': [
    {'var': 'goscie', 'eq': true, 'for': 30},
    {'var': 'drzwi', 'lt': 5.5, 'for': 30},
    {
      'device': 'ble-salon',
      'point': 'temp',
      'gt': {'var': 'prog'},
    },
    {
      'var': 'prog',
      'lt': {'device': 'ble-salon', 'point': 'temp'},
    },
    {
      'var': 'drzwi',
      'gt': {'var': 'prog'},
    },
  ],
  'then': [
    {'var': 'goscie', 'set': true},
    {'var': 'drzwi', 'set': 0},
    {
      'var': 'prog',
      'set': {'device': 'ble-salon', 'point': 'temp'},
    },
    {'var': 'drzwi', 'add': 1},
    {'var': 'prog', 'add': -0.5},
    {'var': 'goscie', 'toggle': true},
    {
      'skip': {'var': 'goscie', 'set': false},
    },
  ],
};

/// Zapisy, których hub nie przyjmie albo których ta wersja nie zna.
const _odd = <Json>[
  {'var': 'a', 'set': 1, 'add': 1},
  {'var': 'a', 'add': 0},
  {'var': 'a', 'toggle': false},
  {'var': 'a', 'set': 'tekst'},
  {
    'var': 'a',
    'set': {'var': 'b'},
  },
  {'var': 5, 'set': true},
  {'var': 'a'},
  {'var': 'a', 'set': true, 'device': 'x'},
];

RuleDoc _doc(Json j) => RuleDoc.of(Automation.fromJson('r', j));

BlockCatalog _catalog([Json values = const {'goscie': true, 'drzwi': 4, 'prog': 21.5}]) =>
    testCatalog().withVars(hubVars(const {'vars': homeVars}), (v) => values[v.id]);

void main() {
  setUpAll(loadShotFonts);

  group('model', () {
    test('wszystkie postacie z kontraktu: znane i zapisane bez zmian', () {
      final d = _doc(_all);
      expect(d.hasUnknown, isFalse);
      expect(jsonEncode(d.toAutomation().toJson()), jsonEncode(_all), reason: 'także kolejność pól');
      expect(d.needs.keys, contains(varFeature));
      expect(d.needs.keys, isNot(contains('cmpPoint')), reason: 'porównanie ze zmienną hub zna razem ze zmiennymi');
      expect([
        for (final p in d.problems(features: {..._on, 'condFor'})) p.text,
      ], isEmpty);
      expect(d.beyondForm, isTrue, reason: 'formularz nie zna zmiennych');
      final back = RuleDoc.fromDraft(jsonDecode(jsonEncode(d.toDraft())) as Json, d.source);
      expect(jsonEncode(back.toDraft()), jsonEncode(d.toDraft()));
      expect(jsonEncode(d.clone().toDraft()), jsonEncode(d.toDraft()));
    });

    test('nieznane postacie zostają nieznane i bez zmian', () {
      for (final j in _odd) {
        final rule = {
          'name': 'R',
          'enabled': true,
          'when': [j],
          'if': [j],
          'then': [j],
        };
        final d = _doc(rule);
        expect(d.hasUnknown, isTrue, reason: '$j');
        expect(d.toAutomation().toJson(), rule);
      }
      final odd = _doc({
        'name': 'R',
        'when': <Object>[],
        'then': [
          {'var': 'a', 'set': 1, 'nowe': 2},
        ],
      });
      expect(odd.hasUnknown, isTrue);
      expect(odd.then.single.toJson(), {'var': 'a', 'set': 1, 'nowe': 2});
    });

    test('hub bez zmiennych: powód po polsku, puste pola zatrzymują zapis', () {
      final fresh = _doc({'name': 'R', 'when': <Object>[], 'then': <Object>[]})
        ..then.add(VarStep({'var': 'a', 'set': 1}));
      expect([
        for (final p in fresh.problems(features: {'any'})) p.text,
      ], contains(contains('nie zna jeszcze zmiennych')));
      final empty = _doc({
        'name': 'R',
        'when': [
          {'var': '', 'eq': true},
        ],
        'if': [
          {'var': '', 'eq': true},
        ],
        'then': [
          {'var': '', 'set': true},
        ],
      });
      expect([
        for (final p in empty.problems(features: _on)) p.text,
      ], unorderedEquals(['Wybierz zmienną w „Kiedy”.', 'Wybierz zmienną w warunku.', 'Wybierz zmienną.']));
    });

    test('id z nazwy: litera na początku, najwyżej 24 znaki, bez powtórek', () {
      expect(newVarId('Goście', const []), 'goscie');
      expect(newVarId('1', const []), 'z1');
      expect(newVarId('— ? —', const []), 'zmienna');
      expect(newVarId('🎉🎉', const ['zmienna']), 'zmienna-2');
      expect(newVarId('Goście', const ['goscie', 'goscie-2']), 'goscie-3');
      final long = newVarId('Bardzo długa nazwa zmiennej w domu', const []);
      expect(newVarId('Bardzo długa nazwa zmiennej w domu', [long]), isNot(long));
      for (final id in [
        long,
        newVarId('Bardzo długa nazwa zmiennej w domu', [long]),
        newVarId('2 łazienki', const []),
      ]) {
        expect(id, matches(RegExp(r'^[a-z][a-z0-9-]{0,23}$')));
      }
    });

    test('gdzie używana: stosy jednej automatyki raz, sceny, a pola urządzeń się nie liczą', () {
      Automation rule(String id, Object then, {String? group}) => Automation.fromJson(id, {
        'name': 'Drzwi',
        'group': ?group,
        'then': [then],
      });
      final users = varUsers(
        'drzwi',
        [
          rule('a', {'var': 'drzwi', 'add': 1}, group: 'g'),
          rule('b', {
            'if': [
              {
                'device': 'x',
                'point': 'temp',
                'gt': {'var': 'drzwi'},
              },
            ],
            'then': <Object>[],
          }, group: 'g'),
          rule('c', {
            'device': 'x',
            'set': {'var': 'drzwi'},
          }),
        ],
        [
          Scene.fromJson('s', {
            'name': 'Wychodzę',
            'actions': [
              {
                'skip': {'var': 'drzwi', 'set': 0},
              },
            ],
          }),
        ],
      );
      expect(users.rules, ['Drzwi']);
      expect(users.scenes, ['Wychodzę']);
    });

    test('zdania', () {
      final t = BlockText(_catalog()), d = _doc(_all);
      expect(
        [for (final w in d.when) t.sentence(d, w)],
        ['Goście = tak', 'Ile razy otwarto drzwi ≥ 5', 'Goście ≠ tak przez 1 min'],
      );
      expect(
        [for (final s in d.steps.whereType<VarStep>()) t.sentence(d, s)],
        [
          'ustaw Goście na tak',
          'ustaw Ile razy otwarto drzwi na 0',
          contains('ustaw Próg w salonie na'),
          'zmień Ile razy otwarto drzwi o +1',
          'zmień Próg w salonie o −0,5 °C',
          'przełącz Goście',
          contains('ustaw Goście na nie'),
        ],
      );
      expect(t.sentence(d, VarStep({'var': 'stara', 'set': true})), contains('nie ma takiej'));
    });

    test('odłożone na bok wracają takie same', () {
      final d = AutomationDoc.empty(name: 'R')
        ..putAside(steps: const [], piece: ValueBlock.variable('drzwi'))
        ..putAside(
          steps: [
            VarStep({'var': 'drzwi', 'add': 1}),
          ],
        )
        ..putAside(steps: const [], piece: LeafCond({'var': 'goscie', 'eq': true}));
      final json = jsonEncode(d.asideJson()), back = AutomationDoc.empty(name: 'R');
      back.loadAside([for (final j in jsonDecode(json) as List) (j as Map).cast<String, dynamic>()]);
      expect(jsonEncode(back.asideJson()), json);
      expect((back.aside.first.doc.piece! as ValueBlock).isVar, isTrue);
    });
  });

  group('półka', () {
    ShelfGroup? group(List<ShelfGroup> g) => g.where((g) => g.color == BlockColor.variable).firstOrNull;

    test('bez `var` nie ma grupy; w scenie nie ma „kiedy”; w telefonie bez huba nic', () {
      expect(group(shelfGroups(_catalog())), isNull);
      final all = group(shelfGroups(_catalog(), features: _on))!;
      expect(all.name, 'Zmienne');
      expect(all.items.where((i) => i.block is EventBlock), hasLength(2));
      final scene = group(shelfGroups(_catalog(), features: _on, scene: true))!;
      expect(scene.items.where((i) => i.block is EventBlock), isEmpty);
      expect(scene.items.whereType<ShelfItem>().where((i) => i.block is VarStep), hasLength(4));
      expect(group(shelfGroups(_catalog(), features: _on, scene: true, hub: false)), isNull);
    });

    test('punkty `vars.<id>` huba nie powtarzają się wśród pomiarów, a stara reguła z takim punktem ma nazwę', () {
      final goscie = HubVar.fromJson('goscie', homeVars['goscie'] as Json)!;
      final prog = HubVar.fromJson('prog', homeVars['prog'] as Json)!;
      final c = BlockCatalog(
        devices: [
          CatalogDevice(
            id: 'hub-dom',
            name: 'Hub',
            type: DeviceType.hub,
            points: [
              const DataPoint(key: 'weather.temp', name: 'Temperatura', kind: PointKind.sensor),
              goscie.point,
              prog.point,
            ],
            state: () => const {},
          ),
        ],
      ).withVars([goscie, prog], (v) => v.startValue);
      expect([for (final p in c.numbers) p.point.key], ['weather.temp']);
      expect(c.states, isEmpty);
      expect(c.inputs, isEmpty);
      expect([for (final p in c.varNumbers) p.point.key], ['vars.prog']);
      expect(c.point('hub-dom', 'vars.goscie').name, 'Goście');
    });

    test('bez zmiennych jest tylko podpowiedź', () {
      final g = group(shelfGroups(testCatalog().withVars(const [], (_) => null), features: _on))!;
      expect(g.items, isEmpty);
      expect(g.hint, isNotNull);
    });
  });

  group('próba na kopii', () {
    TrialEnv env() => TrialEnv.live(_catalog(), sunrise: '06:41', sunset: '16:32', now: DateTime(2026, 1, 5, 19));

    test('kroki widzą zmiany poprzednich, a odpowiedź huba o zmienionej zmiennej się nie liczy', () {
      final d = _doc({
        'name': 'R',
        'when': [
          {'time': '8:00'},
        ],
        'then': [
          {'var': 'drzwi', 'add': 1},
          {
            'if': [
              {'var': 'drzwi', 'gte': 5},
            ],
            'then': [
              {'var': 'goscie', 'toggle': true},
              {
                'var': 'prog',
                'set': {'device': 'ble-salon', 'point': 'temp'},
              },
            ],
          },
        ],
      });
      final cond = (d.then[1] as IfStep).cond!;
      final steps = runTrial(d, BlockText(_catalog()), env(), hub: {cond.id: (ok: false, note: null)});
      final text = steps.map((s) => s.text).join('\n');
      expect(text, contains('było 4, jest 5'));
      expect(text, contains('było tak, jest nie'));
      expect(text, contains('było 21,5 °C, jest 22,4 °C'));
    });

    test('brak zmiennej, brak danych i zły typ', () {
      String run(Json step) => runTrial(
        _doc({
          'name': 'R',
          'when': <Object>[],
          'then': [step],
        }),
        BlockText(_catalog()),
        env(),
      ).map((s) => s.text).join('\n');
      expect(run({'var': 'stara', 'set': true}), contains('nie ma takiej zmiennej'));
      expect(run({'var': 'goscie', 'set': 3}), contains('nie pasuje'));
      expect(
        run({
          'var': 'prog',
          'set': {'device': 'nie-ma', 'point': 'temp'},
        }),
        contains('nic nie podaje'),
      );
      expect(evalCond(CondBlock.fromJson({'var': 'stara', 'eq': true}), env()).ok, isNull);
    });
  });

  Future<EditorBench> home(
    WidgetTester t, {
    VarHub? hub,
    Json? initial,
    Json scenes = const {},
    Size size = const Size(400, 1000),
    PairedDevice? device,
    Set<String> blocks = _on,
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = device == null
        ? EditorBench(varHub: hub ?? VarHub(), initial: initial, blocks: blocks)
        : EditorBench(varHub: hub ?? VarHub(), initial: initial, blocks: blocks, hubDevice: device);
    addTearDown(b.hub.dispose);
    // Lista scen czyta się raz, przy starcie domu.
    await t.runAsync(() async {
      for (final e in scenes.entries) {
        await b.scenes.save(b.hub.homeId, Scene.fromJson(e.key, e.value as Json));
      }
      await b.connect();
    });
    return b;
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.ensureVisible(find.byKey(Key(key)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key(key)));
    await t.pumpAndSettle();
  }

  Future<void> pick(WidgetTester t, String text) async {
    await t.tap(find.text(text).last);
    await t.pumpAndSettle();
  }

  group('zapis w hubie', () {
    testWidgets('definicja w całości, usunięcie przez false, zmienna widoczna zanim przyjdzie Config', (t) async {
      final conn = VarHub(vars: const {}, slowConfig: true), b = await home(t, hub: conn);
      final vars = HubVars.of(b.rules.hub);
      const v = HubVar(id: 'noc', name: 'Noc', number: false, start: true);
      expect(vars.all, isEmpty);
      await vars.define(v);
      expect(conn.sent.last, {
        'varDef': {
          'noc': {'name': 'Noc', 'type': 'bool', 'start': true},
        },
      });
      expect([for (final x in vars.all) x.id], ['noc']);
      expect(vars.value(v), true);
      conn.refuse = {'varDef': 'limit'};
      await expectLater(
        vars.remove('noc'),
        throwsA(isA<ThermostatException>().having((e) => e.message, 'tekst', contains('mieści 30'))),
      );
      expect(vars.all, hasLength(1), reason: 'nieudane usunięcie niczego nie ukrywa');
      conn.refuse = null;
      conn.config = {
        ...conn.config,
        'vars': {'noc': v.toJson()},
      };
      await vars.remove('noc');
      expect(conn.sent.last, {
        'varDef': {'noc': false},
      });
    });
  });

  group('edytor', () {
    Future<BlockEditorScreenState> open(WidgetTester t, EditorBench b) async {
      await t.pumpWidget(b.app());
      await t.tap(find.text('otwórz'));
      await t.pumpAndSettle();
      return t.state(find.byType(BlockEditorScreen));
    }

    Future<void> field(WidgetTester t, BlockEditorScreenState s, Block b, FieldKind kind) async {
      final at = s.scene.fields.firstWhere((f) => f.ref.block == b.id && f.ref.kind == kind).rect.center;
      await t.tapAt(t.getTopLeft(find.byKey(const Key('blockCanvas'))) + at);
      await t.pumpAndSettle();
    }

    testWidgets('nowa zmienna z półki: tworzy ją w hubie i stawia na początku klocków', (t) async {
      final conn = VarHub(vars: const {}), b = await home(t, hub: conn);
      final s = await open(t, b);
      await tap(t, 'blockGroup-variable');
      expect(find.byKey(const Key('shelf-0')), findsNothing);
      await tap(t, 'shelfNewVariable');
      await t.tap(find.byKey(const Key('varNumber')));
      await t.enterText(find.byKey(const Key('varName')), 'Pranie');
      await t.pumpAndSettle();
      await tap(t, 'varSave');
      expect(conn.defs.keys, ['pranie']);
      expect(find.byKey(const Key('shelf-0')), findsOneWidget);
      await tap(t, 'shelf-0');
      expect(s.doc.stacks.first.when.single.json, {'var': 'pranie', 'gte': 5});
    });

    testWidgets('z pola w bloku: inny typ zmienia wartość, a nową tworzy się bez wychodzenia', (t) async {
      final conn = VarHub();
      final b = await home(
        t,
        hub: conn,
        initial: {
          'name': 'R',
          'when': [
            {'var': 'goscie', 'eq': true},
          ],
          'then': [
            {'var': 'goscie', 'set': true},
            {'var': 'drzwi', 'add': 1},
          ],
        },
      );
      final s = await open(t, b);
      RuleDoc doc() => s.doc.stacks.first;
      await field(t, s, doc().when.single, FieldKind.variable);
      await pick(t, 'Ile razy otwarto drzwi');
      expect(doc().when.single.json, {'var': 'drzwi', 'gte': 1});
      await field(t, s, doc().then.first, FieldKind.variable);
      await pick(t, 'Próg w salonie');
      expect(doc().then.first.toJson(), {'var': 'prog', 'set': 0});
      // „zmień o” przyjmie tylko liczbę, więc okno o typ nie pyta.
      await field(t, s, doc().then.last, FieldKind.variable);
      expect(find.text('Goście'), findsNothing);
      await pick(t, 'Nowa zmienna…');
      expect(find.byKey(const Key('varBool')), findsNothing);
      await t.enterText(find.byKey(const Key('varName')), 'Pranie');
      await t.pumpAndSettle();
      await tap(t, 'varSave');
      expect(doc().then.last.toJson(), {'var': 'pranie', 'add': 1});
      expect((conn.defs['pranie']! as Map)['type'], 'number');
    });

    testWidgets('nieudane tworzenie zostaje w oknie, bez zmiany bloku', (t) async {
      final conn = VarHub();
      final b = await home(
        t,
        hub: conn,
        initial: {
          'name': 'R',
          'then': [
            {'var': 'goscie', 'toggle': true},
          ],
        },
      );
      final s = await open(t, b);
      await field(t, s, s.doc.stacks.first.then.single, FieldKind.variable);
      await pick(t, 'Nowa zmienna…');
      await t.enterText(find.byKey(const Key('varName')), 'goście');
      await t.pumpAndSettle();
      expect(find.text('Masz już zmienną o tej nazwie.'), findsOneWidget);
      await t.enterText(find.byKey(const Key('varName')), 'Noc');
      await t.pumpAndSettle();
      conn.refuse = {'varDef': 'limit'};
      await tap(t, 'varSave');
      expect(find.byKey(const Key('varError')), findsOneWidget);
      await pick(t, 'Anuluj');
      expect(s.doc.changed, isFalse);
    });

    testWidgets('pomiar w „ustaw”: tylko z urządzenia, z powrotem na liczbę', (t) async {
      final b = await home(
        t,
        initial: {
          'name': 'R',
          'then': [
            {'var': 'prog', 'set': 20},
          ],
        },
      );
      final s = await open(t, b), step = s.doc.stacks.first.then.single as VarStep;
      s
        ..selectForTest(step.id)
        ..addFromShelf(ShelfItem(ValueBlock.variable('drzwi')));
      await t.pumpAndSettle();
      expect(s.doc.stacks.first.then.single.toJson(), {'var': 'prog', 'set': 20}, reason: 'hub nie zna var w set');
      s
        ..selectForTest(step.id)
        ..addFromShelf(ShelfItem(ValueBlock('ble-salon', 'temp')));
      await t.pumpAndSettle();
      expect(s.doc.stacks.first.then.single.toJson(), {
        'var': 'prog',
        'set': {'device': 'ble-salon', 'point': 'temp'},
      });
      s.selectForTest(step.id);
      await t.pumpAndSettle();
      await tap(t, 'block-number');
      expect(s.doc.stacks.first.then.single.toJson(), {'var': 'prog', 'set': 20});
    });

    testWidgets('bez `cmpPoint`: ze zmienną porównać można, dwóch pomiarów nie', (t) async {
      final b = await home(
        t,
        hub: VarHub(cmpPoint: false),
        blocks: const {varFeature},
        initial: {
          'name': 'R',
          'if': [
            {'device': 'ble-salon', 'point': 'temp', 'gt': 20},
          ],
          'then': [
            {'log': 'a'},
          ],
        },
      );
      final s = await open(t, b);
      Json cond() => (s.doc.toAutomations().single.toJson()['if'] as List).single as Json;
      final cmp = s.doc.stacks.first.blocks.whereType<CmpCond>().single;
      s
        ..selectForTest(cmp.id)
        ..addFromShelf(ShelfItem(ValueBlock.variable('prog')));
      await t.pumpAndSettle();
      expect(cond(), {
        'device': 'ble-salon',
        'point': 'temp',
        'gt': {'var': 'prog'},
      });
      s
        ..selectForTest(cmp.id)
        ..addFromShelf(ShelfItem(ValueBlock('hub-dom', 'weather.temp')));
      await t.pumpAndSettle();
      expect(cond()['gt'], isNot(containsPair('point', 'weather.temp')), reason: 'nie wchodzi na miejsce zmiennej');
      s.selectForTest(cmp.id);
      await t.pumpAndSettle();
      await tap(t, 'block-number');
      s
        ..selectForTest(cmp.id)
        ..addFromShelf(ShelfItem(ValueBlock('hub-dom', 'weather.temp')));
      await t.pumpAndSettle();
      expect(cond()['gt'], 20, reason: 'dwa pomiary wymagają cmpPoint');
    });

    testWidgets('próba niczego nie wysyła do huba', (t) async {
      final conn = VarHub(), b = await home(t, hub: conn, initial: _all);
      await open(t, b);
      await t.tap(find.byKey(const Key('block-trial')));
      await t.pumpAndSettle(const Duration(seconds: 2));
      expect(conn.sent, isEmpty);
    });
  });

  group('ekran „Zmienne”', () {
    Future<EditorBench> open(WidgetTester t, VarHub conn, {Size size = const Size(400, 1000)}) async {
      final b = await home(
        t,
        hub: conn,
        size: size,
        scenes: {
          'noc': <String, dynamic>{
            'name': 'Dobranoc',
            'actions': [
              {'var': 'drzwi', 'set': 0},
            ],
          },
        },
      );
      b.rules.saved.add(
        Automation.fromJson('licznik', {
          'name': 'Licznik drzwi',
          'then': [
            {'var': 'drzwi', 'add': 1},
          ],
        }),
      );
      await t.pumpWidget(b.list());
      await t.pumpAndSettle();
      return b;
    }

    testWidgets('hub bez zmiennych: na liście nie ma wejścia', (t) async {
      await open(t, VarHub(knows: false));
      expect(find.byKey(const Key('openVariables')), findsNothing);
    });

    testWidgets('wartości, ręczna zmiana, nazwa', (t) async {
      final conn = VarHub();
      await open(t, conn);
      expect(find.textContaining('zmień zmienną „Ile razy otwarto drzwi” o +1'), findsOneWidget);
      await tap(t, 'openVariables');
      expect(find.text('Używana w: Licznik drzwi, scena Dobranoc'), findsOneWidget);
      expect(find.text('Nieużywana'), findsNWidgets(2));
      await tap(t, 'variableSet-goscie');
      expect(conn.sent.last, {
        'vars': {'goscie': false},
      });
      await tap(t, 'variableSet-drzwi');
      await tap(t, 'blockMore');
      await tap(t, 'blockDone');
      expect(conn.values['drzwi'], 5);
      expect(find.text('5'), findsOneWidget);
      await tap(t, 'variableMenu-prog');
      await pick(t, 'Zmień nazwę i jednostkę');
      await t.enterText(find.byKey(const Key('varName')), 'Próg');
      await t.pumpAndSettle();
      await tap(t, 'varSave');
      expect(conn.defs['prog'], {'name': 'Próg', 'type': 'number', 'start': 21, 'unit': '°C', 'decimals': 1});
      expect(conn.values['prog'], 21.5);
    });

    testWidgets('usuwanie używanej: najpierw lista automatyk i scen', (t) async {
      final conn = VarHub();
      await open(t, conn);
      await tap(t, 'openVariables');
      await tap(t, 'variableMenu-drzwi');
      await pick(t, 'Usuń');
      final users = find.byKey(const Key('varUsers'));
      expect(find.descendant(of: users, matching: find.text('• Licznik drzwi')), findsOneWidget);
      expect(find.descendant(of: users, matching: find.text('• Dobranoc')), findsOneWidget);
      expect(conn.sent, isEmpty);
      await tap(t, 'varRemove');
      expect(conn.defs.keys, isNot(contains('drzwi')));
      expect(find.byKey(const Key('variable-drzwi')), findsNothing);
    });

    testWidgets('kto tylko steruje, zmienia wartość, ale nie tworzy ani nie usuwa', (t) async {
      final conn = VarHub(kind: ConnectionKind.local), b = await home(t, hub: conn, device: viewerHub);
      await t.pumpWidget(b.list());
      await t.pumpAndSettle();
      await tap(t, 'openVariables');
      expect(find.byKey(const Key('newVariable')), findsNothing);
      expect(find.byKey(const Key('variableMenu-goscie')), findsNothing);
      await tap(t, 'variableSet-goscie');
      expect(conn.values['goscie'], false);
      await t.pumpWidget(b.app());
      await pick(t, 'otwórz');
      await tap(t, 'blockGroup-variable');
      expect(find.byKey(const Key('shelfNewVariable')), findsNothing);
    });

    testWidgets('długie nazwy i duże litery mieszczą się na telefonie', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.platformDispatcher.clearAllTestValues);
      final conn = VarHub(
        vars: const {
          'a': {'name': 'Najdłuższa nazwa zmiennej abcde', 'type': 'number', 'unit': 'kWh/dobę'},
          'b': {'name': 'WWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWW', 'type': 'bool'},
        },
        values: const {'a': -999999.125, 'b': true},
      );
      await open(t, conn, size: const Size(320, 700));
      await tap(t, 'openVariables');
      expect(t.takeException(), isNull);
      await tap(t, 'variableMenu-a');
      await pick(t, 'Zmień nazwę i jednostkę');
      expect(t.takeException(), isNull);
    });
  });

  group('kafelek', () {
    Future<void> show(WidgetTester t, EditorBench b, DashWidget w) async {
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 200,
              height: 150,
              child: DashTile(widget: w, hub: b.hub),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    DashWidget tile(WidgetView view, String id) =>
        DashWidget(id: 'k', view: view, size: WidgetSize.s1x1, device: 'hub-dom', point: varPoint(id));

    testWidgets('tak / nie: przełącza przez `vars`, bez odliczania po przytrzymaniu', (t) async {
      final conn = VarHub(), b = await home(t, hub: conn);
      await show(t, b, tile(WidgetView.toggle, 'goscie'));
      expect(find.text('Goście'), findsOneWidget);
      expect(find.textContaining('tak'), findsOneWidget);
      await t.longPress(find.byType(DashTile));
      await t.pumpAndSettle();
      expect(conn.sent, isEmpty);
      expect(find.textContaining('Wyłącz za'), findsNothing);
      await t.tapAt(const Offset(5, 590));
      await t.pumpAndSettle();
      await tap(t, 'dash-toggle-k');
      expect(conn.sent, [
        {
          'vars': {'goscie': false},
        },
      ]);
      expect(find.textContaining('nie'), findsOneWidget);
    });

    testWidgets('liczba: − i + co krok z miejsc po przecinku', (t) async {
      final conn = VarHub(), b = await home(t, hub: conn);
      await show(t, b, tile(WidgetView.stepper, 'prog'));
      await t.tap(find.byIcon(Icons.add));
      await t.pumpAndSettle();
      expect(conn.values['prog'], closeTo(21.6, 1e-9));
    });

    testWidgets('usunięta zmienna: kafelek nie udaje wartości', (t) async {
      final b = await home(t);
      await show(t, b, tile(WidgetView.toggle, 'stara'));
      expect(find.textContaining('Wyłączone'), findsNothing);
    });

    testWidgets('dodawanie: tylko gdy hub zna zmienne, zegarek zostaje przy odczycie', (t) async {
      final b = await home(t);
      DashWidget? made;
      Widget app(EditorBench b, {bool watch = false}) => testServices(
        child: MaterialApp(
          key: UniqueKey(),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => made = await Navigator.of(context).push<DashWidget>(
                MaterialPageRoute(
                  builder: (_) => AddWidgetScreen(hub: b.hub, forWatch: watch, grid: 4),
                ),
              ),
              child: const Text('otwórz'),
            ),
          ),
        ),
      );
      await t.pumpWidget(app(b));
      await pick(t, 'otwórz');
      await tap(t, 'pickVariable');
      await pick(t, 'Goście');
      await tap(t, 'addWidgetDone');
      expect(made!.view, WidgetView.toggle);
      expect(made!.point, 'vars.goscie');
      expect(made!.device, 'hub-dom');

      await t.pumpWidget(app(b, watch: true));
      await pick(t, 'otwórz');
      expect(find.byKey(const Key('pickVariable')), findsNothing);
      await tap(t, 'pick-hub-dom');
      await tap(t, 'pick-vars.goscie');
      expect(find.byKey(const Key('view-toggle')), findsNothing);

      final old = await home(t, hub: VarHub(knows: false));
      await t.pumpWidget(app(old));
      await pick(t, 'otwórz');
      expect(find.byKey(const Key('pickVariable')), findsNothing);
    });
  });

  group('formularz obok puzli', () {
    testWidgets('reguła: opisuje zmienne i zapisuje je bez zmian', (t) async {
      final b = await home(t, size: const Size(400, 2000));
      b.rules.saved.add(Automation.fromJson('r', _all));
      await t.pumpWidget(b.list());
      await t.pumpAndSettle();
      await t.tap(find.byType(PopupMenuButton<String>).last);
      await t.pumpAndSettle();
      await pick(t, 'Edytuj w formularzu');
      expect(find.byType(AutomationEditorScreen), findsOneWidget);
      expect(find.text('gdy Goście = tak'), findsOneWidget);
      expect(find.text('ustaw zmienną „Goście” na tak'), findsOneWidget);
      expect(find.textContaining('{'), findsNothing, reason: 'żadnego surowego zapisu');
      await t.enterText(find.byKey(const Key('automationName')), 'Inna');
      await t.pumpAndSettle();
      await tap(t, 'automationSave');
      expect(b.rules.saved.last.toJson(), {..._all, 'name': 'Inna'});
    });

    testWidgets('w puzlach reguła ze zmienną nie ma „Edytuj w formularzu”', (t) async {
      final b = EditorBench(initial: _all, blocks: _on, openForm: (_, _) async => null);
      addTearDown(b.hub.dispose);
      await t.pumpWidget(b.app());
      await t.tap(find.text('otwórz'));
      await t.pumpAndSettle();
      await tap(t, 'blockMenu');
      expect(find.text('Zmień nazwę'), findsOneWidget);
      expect(find.text('Edytuj w formularzu'), findsNothing);
    });

    testWidgets('scena: zapis z formularza nie rusza zmiennych', (t) async {
      const scene = <String, dynamic>{
        'name': 'Dobranoc',
        'actions': [
          {'var': 'goscie', 'set': false},
          {'var': 'drzwi', 'add': -1},
        ],
      };
      final b = await home(t, scenes: {'noc': scene});
      await t.pumpWidget(b.sceneList());
      await t.pumpAndSettle();
      await tap(t, 'sceneMenu-noc');
      await pick(t, 'Edytuj w formularzu');
      expect(find.textContaining('ustaw zmienną „Goście” na nie'), findsOneWidget);
      await tap(t, 'sceneSave');
      expect(b.hub.scenes.single.toJson(), scene);
    });
  });
}
