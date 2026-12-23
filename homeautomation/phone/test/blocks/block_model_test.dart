// Model puzli: „otwórz i zapisz = to samo”, warunek reguły (plan 4.2), gniazda, głębokość, przesuwanie, szkic.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_model.dart';
import 'package:homeautomation/models/automation_templates.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/json_utils.dart';

import '../support/block_rules.dart';

RuleDoc _open(String id) => RuleDoc.of(Automation.fromJson(id, ruleExamples[id]!));

const _night = {'sun': 'night'};
const _log = {'log': 'x'};

RuleDoc _doc(List<Json> then, {List<Json> conditions = const [], String mode = 'single'}) => RuleDoc.of(
  Automation(
    id: 'r',
    name: 'R',
    when: const [
      {'scene': 's'},
    ],
    conditions: conditions,
    then: then,
    mode: mode,
  ),
);

/// Zmiana, po której treść jest taka sama, ale bloki liczą się jako zmienione - wymusza zapis z drzewa.
void _touch(RuleDoc d) => d.when.add(EventBlock({'scene': 'inna'}));

void main() {
  group('otwórz i zapisz', () {
    for (final id in ruleExamples.keys) {
      test('$id: bez zmian ten sam JSON', () {
        final d = _open(id);
        expect(d.changed, isFalse);
        expect(d.toAutomation().toJson(), ruleExamples[id]);
      });

      test('$id: po zmianie samego „Kiedy” reszta bez zmian', () {
        final d = _open(id);
        _touch(d);
        final out = d.toAutomation().toJson();
        final want = {...ruleExamples[id]!};
        want['when'] = [
          ...want['when'] as List,
          {'scene': 'inna'},
        ];
        // Jedyne „jeżeli … to” przechodzi wtedy do warunku reguły.
        if (id == 'krok') {
          final step = (want['then'] as List).single as Map;
          want['if'] = step['if'];
          want['then'] = step['then'];
        }
        expect(out, want);
      });

      test('$id: szkic i kopia do cofania niosą to samo', () {
        final d = _open(id)..name = 'Inna';
        final back = RuleDoc.fromDraft(d.toDraft(), d.source);
        expect(back.toDraft(), d.toDraft());
        expect(back.blocksChanged, isFalse);
        expect(back.changed, isTrue);
        expect(d.clone().toDraft(), d.toDraft());
      });
    }

    // Kopia wspólnego pliku huba i aplikacji: docs/automatyzacje-przyklady.json z repo firmware, commit 0a730aa.
    final shared = jsonDecode(File('test/support/automatyzacje-przyklady.json').readAsStringSync()) as Map;
    for (final v in (shared['valid'] as List).cast<Map>()) {
      if (v['rule'] is! Map) continue;
      final rule = (v['rule'] as Map).cast<String, dynamic>();
      test('wspólny przykład: ${v['name']}', () {
        final d = RuleDoc.of(Automation.fromJson('p', rule));
        expect(d.toAutomation().toJson(), rule);
        expect(d.hasUnknown, v['stage'] != 1 && !(v['blocks'] as List).every((b) => b == 'condFor' || b == 'timer'));
        final features = {for (final b in v['blocks'] as List) '$b'};
        if (!d.hasUnknown) expect(d.problems(features: features), isEmpty);
        // Zmiana gdzie indziej nie rusza bloków, których ta wersja nie zna.
        d.when.add(EventBlock({'scene': 'inna'}));
        final out = d.toAutomation().toJson();
        expect((out['when'] as List).take((rule['when'] as List).length), rule['when']);
        final hasIf = rule['if'] is List && (rule['if'] as List).isNotEmpty;
        if (hasIf) expect([out['if'], out['then']], [rule['if'], rule['then']]);
      });
    }

    test('reguły z szablonów', () {
      for (final t in AutomationTemplate.values) {
        for (final a in buildTemplate(
          t,
          inputDevice: 'a-1',
          input: 'in1',
          inputName: 'We',
          outputDevice: 'b-1',
          output: 'on2',
          outputName: 'Wy',
        )) {
          expect(RuleDoc.of(a).toAutomation().toJson(), a.toJson());
          final d = RuleDoc.of(a);
          expect(d.hasUnknown, isFalse);
          _touch(d);
          expect(d.toAutomation().toJson()..remove('when'), a.toJson()..remove('when'));
        }
      }
    });

    test('pola najwyższego poziomu zostają też po włączniku na liście', () {
      final a = Automation.fromJson('x', ruleExamples['wszystko']!).copyWith(enabled: true, mode: 'restart');
      expect(a.toJson()['nowePole'], {'a': 1});
      expect(a.toJson()['mode'], 'restart');
      expect(Automation.fromJson('x', a.toJson()).copyWith(mode: 'single').toJson().containsKey('mode'), isFalse);
    });

    test('nieznane bloki są szare, znane nie', () {
      expect(
        {for (final id in ruleExamples.keys) id: _open(id).hasUnknown},
        {'hol': false, 'przycisk': false, 'dokladniej': true, 'wszystko': true, 'krok': false},
      );
      final d = _open('dokladniej');
      expect((d.then.single as IfStep).cond, isA<LeafCond>().having((c) => c.kind, 'kind', LeafKind.unknown));
    });

    test('lista blocks: z /api/automations i ze State, brak = pusta', () {
      expect(AutomationsInfo.fromJson({'items': <String, Object>{}}).blocks, isEmpty);
      expect(
        AutomationsInfo.fromJson({
          'blocks': ['any', 'wait', 3],
        }).blocks,
        {'any', 'wait'},
      );
      expect(hubBlocks(null), isEmpty);
    });
  });

  group('„jeżeli” a warunek reguły (plan 4.2)', () {
    test('warunek reguły otwiera się jako „jeżeli … to”', () {
      final d = _open('hol');
      final root = d.then.single as IfStep;
      expect(root.then.length, 3);
      expect(root.otherwise, isNull);
      expect(d.ruleIf, same(root));
      expect(d.restartBreaksDelay, isFalse);
    });

    test('drugi blok obok albo „w przeciwnym razie” robią z niego krok i edytor ostrzega', () {
      final d = _open('hol');
      d.then.add(LeafStep({..._log}));
      expect(d.toAutomation().conditions, isEmpty);
      expect(d.toAutomation().then.first['if'], [_night]);
      expect(d.restartBreaksDelay, isTrue);

      final e = _open('hol');
      (e.then.single as IfStep).otherwise = [];
      expect(e.toAutomation().conditions, isEmpty);
      expect(e.toAutomation().then.single['else'], isEmpty);
      expect(e.restartBreaksDelay, isTrue);
    });

    test('nowe „jeżeli … to” jako jedyny blok idzie do warunku reguły, a „i” do jednej listy', () {
      final d = _doc([_log]);
      d.then
        ..clear()
        ..add(
          IfStep(
            AndCond(
              LeafCond({..._night}),
              AndCond(CmpCond(ValueBlock('a', 'temp'), 'gt', 20), LeafCond({'sun': 'day'})),
            ),
            [
              LeafStep({..._log}),
            ],
          ),
        );
      final a = d.toAutomation();
      expect(a.conditions, [
        _night,
        {'device': 'a', 'point': 'temp', 'gt': 20},
        {'sun': 'day'},
      ]);
      expect(a.then, [_log]);
    });
  });

  group('głębokość', () {
    IfStep branch(List<StepBlock> then) => IfStep(LeafCond({..._night}), then);
    StepBlock leaf() => LeafStep({..._log});

    test('trzecie „jeżeli” wchodzi tylko pod warunek reguły', () {
      final d = _doc([_log]);
      final outer = branch([
        branch([leaf()]),
      ]);
      d.then.add(outer);
      // Główna lista: krok + „jeżeli” + „jeżeli” = 2 poziomy, trzeci nie wejdzie.
      expect(d.ifDepth, 2);
      final inner = outer.then.single as IfStep;
      final deep = (list: (owner: inner.id, key: 'then'), index: 0);
      expect(d.canInsert(deep, branch([])), isFalse);
      expect(d.canInsert(deep, leaf()), isTrue);

      // Gdy „jeżeli” jest jedyne pod „Kiedy”, staje się warunkiem reguły i zostają dwa poziomy.
      d.then.removeAt(0);
      expect(d.ifDepth, 1);
      expect(d.canInsert(deep, branch([])), isTrue);
      d.listOf(deep.list).add(branch([leaf()]));
      expect(d.ifDepth, 2);
      expect(d.problems(), isEmpty);
      // Drugi blok obok zrobiłby z niego trzy poziomy.
      expect(d.canInsert((list: mainList, index: 1), leaf()), isFalse);
    });

    test('nieznane „powtórz” też zajmuje poziom', () {
      final d = _doc([
        {
          'if': [_night],
          'then': [_log],
        },
        _log,
      ]);
      final inner = (list: (owner: d.then.first.id, key: 'then'), index: 0);
      StepBlock repeat(Json step) => LeafStep({
        'repeat': 2,
        'do': [step],
      });
      final branch = {
        'if': [_night],
        'then': [_log],
      };
      expect(d.canInsert(inner, repeat(_log)), isTrue);
      expect(d.canInsert(inner, repeat(branch)), isFalse);
      expect(d.canInsert(inner, LeafStep({'skip': repeat(branch).toJson()})), isFalse);
    });

    test('lista pełna nie przyjmuje kolejnego kroku', () {
      final d = _doc([for (var i = 0; i < maxListActions; i++) _log]);
      expect(d.canInsert((list: mainList, index: 0), leaf()), isFalse);
    });
  });

  group('gniazda', () {
    late RuleDoc d;
    late IfStep s;
    late SlotRef slot;
    setUp(() {
      d = _doc([_log], conditions: [_night]);
      s = d.then.single as IfStep;
      slot = (owner: s.id, key: 'if');
    });

    test('zwykły warunek na zajętym łączy się przez „i”', () {
      expect(d.putCond(slot, LeafCond({'sun': 'day'})), isTrue);
      expect(d.toAutomation().conditions, [
        _night,
        {'sun': 'day'},
      ]);
    });

    test('operator obejmuje dotychczasowy warunek i zostawia puste gniazdo, którego nie da się zapisać', () {
      final and = AndCond(null, null);
      expect(d.putCond(slot, and), isFalse);
      expect(and.a, isNotNull);
      expect(and.b, isNull);
      expect(d.problems().single.slot, (owner: and.id, key: 'b'));
      d.setSlot((owner: and.id, key: 'b'), LeafCond({'sun': 'day'}));
      expect(d.problems(), isEmpty);
    });

    test('usuwanie: warunek zostawia puste gniazdo, pomiar też', () {
      d.putCond(slot, CmpCond(ValueBlock('a', 'temp'), 'gt', 20));
      final cmp = (s.cond! as AndCond).b! as CmpCond;
      d.remove(cmp.left!.id);
      expect(d.problems().single.slot, (owner: cmp.id, key: 'left'));
      d.remove(s.cond!.id);
      expect(s.cond, isNull);
      expect(d.problems().single.slot, slot);
    });

    test('„przez” w warunku: reguły tak, kroku nie, chyba że hub to umie', () {
      const cond = {'device': 'a', 'point': 'on', 'eq': true, 'for': 60};
      expect(_doc([_log], conditions: [cond]).problems(), isEmpty);
      final step = _doc([
        _log,
        {
          'if': [cond],
          'then': [_log],
        },
      ]);
      expect(step.problems().single.text, contains('przez'));
      expect(step.problems(features: {'condFor'}), isEmpty);
    });
  });

  test('przesuwanie wyżej / niżej wchodzi do „jeżeli” i z niego wychodzi', () {
    final d = _doc([
      {'log': 'a'},
      {
        'if': [_night],
        'then': [
          {'log': 'b'},
        ],
        'else': [
          {'log': 'c'},
        ],
      },
    ]);
    final a = d.then.first.id;
    List<Json> now() => d.toAutomation().then;
    expect(d.canMove(a, up: true), isFalse);
    final seen = <String>[];
    while (d.canMove(a, up: false)) {
      d.move(a, up: false);
      seen.add('${d.place(a)!.list.key}${d.place(a)!.index}${d.place(a)!.list.owner == hatId ? '' : '*'}');
    }
    expect(seen, ['then0*', 'then1*', 'else0*', 'else1*', 'then1']);
    expect(now().last, {'log': 'a'});
    while (d.canMove(a, up: true)) {
      d.move(a, up: true);
    }
    expect(now().first, {'log': 'a'});
  });

  test('sprawdzanie: pusta reguła, niewybrane miejsca, puste „jeżeli”', () {
    expect([for (final p in RuleDoc.empty().problems()) p.block], [hatId, null]);
    final d = _doc([
      {
        'device': '',
        'set': {'on': true},
      },
      {'scene': ''},
      {
        'if': [_night],
        'then': <Object>[],
      },
    ]);
    d.when.add(EventBlock({'device': '', 'input': '', 'press': 'short'}));
    expect(d.problems().length, 4);
  });

  test('błąd z huba wskazuje blok', () {
    final d = _open('przycisk');
    final branch = d.then.single as IfStep;
    expect(d.blockOfHubProblem('x: when[0] press'), d.when.single.id);
    expect(d.blockOfHubProblem('then[0].if[0] sun'), branch.cond!.id);
    expect(d.blockOfHubProblem('then[0].else[0] if: brak akcji'), branch.otherwise!.single.id);
    expect(d.blockOfHubProblem('brak akcji'), isNull);
    // Warunek reguły: `if[n]`, a kroki liczone bez obejmy.
    final h = _open('hol');
    final root = h.then.single as IfStep;
    expect(h.blockOfHubProblem('if[0] sun'), root.cond!.id);
    expect(h.blockOfHubProblem('then[2] x'), root.then[2].id);
  });

  test('powielony blok ma nowe id, kopia do cofania te same', () {
    final s = _open('przycisk').then.single as IfStep;
    expect(s.clone().id, s.id);
    final copy = s.clone(fresh: true);
    expect({copy.id, copy.cond!.id, copy.then.single.id}.intersection({s.id, s.cond!.id, s.then.single.id}), isEmpty);
  });
}
