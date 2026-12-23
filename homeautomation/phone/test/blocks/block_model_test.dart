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
        expect(d.hasUnknown, isFalse);
        final features = {for (final b in v['blocks'] as List) '$b'};
        // Operator z jednym warunkiem znika z drzewa, więc „najgłębsza” potrzebuje mniej, niż ma w pliku.
        final single = v['name'].toString().startsWith('najgłębsza');
        expect(d.needs.keys, single ? everyElement(isIn(features)) : unorderedEquals(features));
        expect(d.problems(features: features), isEmpty);
        // Zmiana gdzie indziej nie rusza pozostałych bloków.
        d.when.add(EventBlock({'scene': 'inna'}));
        if (single) return;
        final out = d.toAutomation().toJson();
        expect((out['when'] as List).take((rule['when'] as List).length), rule['when']);
        final hasIf = rule['if'] is List && (rule['if'] as List).isNotEmpty;
        if (hasIf) expect([out['if'], out['then']], [rule['if'], rule['then']]);
      });
    }

    // Reguła, której hub by nie przyjął (np. z ręcznie zmienionej kopii), też nie może się po cichu zmienić.
    test('wspólne błędne przykłady: otwierają się i zostają bez zmian', () {
      for (final v in (shared['invalid'] as List).cast<Map>()) {
        if (v['rule'] is! Map) continue;
        final rule = (v['rule'] as Map).cast<String, dynamic>();
        final d = RuleDoc.of(Automation.fromJson('p', rule)), same = {'name': 'p', ...rule};
        expect(d.toAutomation().toJson(), same, reason: '${v['name']}');
        for (final p in v['problems'] as List) {
          d
            ..blockOfHubProblem('$p')
            ..blockOfHubProblem('$p', test: true);
        }
        d.problems();
      }
    });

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
        {'hol': false, 'przycisk': false, 'dokladniej': false, 'wszystko': true, 'krok': false},
      );
      LeafCond only(Json c) => (_doc([_log], conditions: [c]).then.single as IfStep).cond! as LeafCond;
      for (final c in [
        {'moon': 'full'},
        {'any': <Json>[]},
        {
          'any': [_night],
          'opis': 1,
        },
        {
          'device': 'a',
          'point': 'temp',
          'lt': {'device': 'b'},
        },
      ]) {
        expect(only(c).kind, LeafKind.unknown, reason: '$c');
      }
      for (final s in [
        {'stop': false},
        {'skip': true},
        {
          'skip': {'skip': _log},
        },
        {
          'repeat': 1,
          'do': const [_log],
        },
        {
          'wait': [_night],
        },
        {
          'wait': [_night],
          'for': 61,
          'timeout': 60,
        },
      ]) {
        final step = _doc([_log, s]).then.last;
        expect(step, isA<LeafStep>().having((x) => x.kind, 'kind', StepKind.unknown), reason: '$s');
        expect(step.toJson(), s);
      }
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
            JoinCond(
              LeafCond({..._night}),
              JoinCond(CmpCond(ValueBlock('a', 'temp'), 'gt', 20), LeafCond({'sun': 'day'})),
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
      // Zła liczba powtórzeń: ta wersja go nie rozkłada, ale poziom liczy.
      StepBlock repeat(Json step) => LeafStep({
        'repeat': 1,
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
      final and = JoinCond(null, null);
      expect(d.putCond(slot, and), isFalse);
      expect(and.a, isNotNull);
      expect(and.b, isNull);
      expect(d.problems().single.slot, (owner: and.id, key: 'b'));
      d.setSlot((owner: and.id, key: 'b'), LeafCond({'sun': 'day'}));
      expect(d.problems(), isEmpty);
    });

    test('usuwanie: warunek zostawia puste gniazdo, pomiar też', () {
      d.putCond(slot, CmpCond(ValueBlock('a', 'temp'), 'gt', 20));
      final cmp = (s.cond! as JoinCond).b! as CmpCond;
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

  group('nowe bloki (etap 2b)', () {
    LeafCond day() => LeafCond({'sun': 'day'});
    LeafCond night() => LeafCond({..._night});

    test('„lub”, „i”, „nie”: jedna lista na operator, „i” na górze to lista warunków reguły', () {
      final d = _doc([_log], conditions: [_night]);
      final s = d.then.single as IfStep;
      s.cond = JoinCond(
        JoinCond(JoinCond(night(), day(), any: true), day(), any: true),
        NotCond(JoinCond(night(), day())),
      );
      expect(d.toAutomation().conditions, [
        {
          'any': [
            _night,
            {'sun': 'day'},
            {'sun': 'day'},
          ],
        },
        {
          'not': {
            'all': [
              _night,
              {'sun': 'day'},
            ],
          },
        },
      ]);
      expect(d.needs.keys, unorderedEquals(['any', 'not', 'all']));
      expect(CondBlock.depth(s.cond), 2);
    });

    test('operator obejmuje zajęte miejsce, „nie” też; puste miejsce blokuje zapis', () {
      final d = _doc([_log], conditions: [_night]);
      final s = d.then.single as IfStep, slot = (owner: s.id, key: 'if');
      expect(d.putCond(slot, NotCond(null)), isFalse);
      expect(CondBlock.toList(s.cond), [
        {'not': _night},
      ]);
      final or = JoinCond(null, null, any: true);
      d.putCond(slot, or);
      expect(d.problems(features: {'any', 'not'}).single.slot, (owner: or.id, key: 'b'));
      // Szkic z pustym miejscem wraca taki sam.
      final back = RuleDoc.fromDraft(d.toDraft(), d.source);
      expect(back.toDraft(), d.toDraft());
      expect(back.problems(features: {'any', 'not'}).single.slot?.key, 'b');
    });

    test('najwyżej 5 poziomów operatorów; „i” na górze i ten sam operator w środku nie liczą się', () {
      CondBlock nots(int n, CondBlock c) => n == 0 ? c : NotCond(nots(n - 1, c));
      final d = _doc([_log], conditions: [_night]);
      final s = d.then.single as IfStep, slot = (owner: s.id, key: 'if');
      s.cond = nots(5, night());
      expect(d.problems(features: {'not'}), isEmpty);
      expect(d.canPut(slot, NotCond(null)), isFalse);
      expect(d.canPut(slot, day()), isTrue, reason: '„i” na samej górze to lista');
      s.cond = nots(6, night());
      expect(d.problems(features: {'not'}).single.text, contains('5 poziomach'));
      s.cond = JoinCond(JoinCond(night(), day(), any: true), JoinCond(night(), day(), any: true), any: true);
      expect(d.condDepth, 1);
    });

    test('drugi pomiar: wyjęty zostawia liczbę', () {
      final d = _doc(
        [_log],
        conditions: [
          {'device': 'a', 'point': 'temp', 'lt': 20.5},
        ],
      );
      final c = (d.then.single as IfStep).cond! as CmpCond, right = (owner: c.id, key: 'right');
      expect(d.isHole(right), isFalse);
      final other = ValueBlock('b', 'temp');
      d.setSlot(right, other);
      expect(c.toJson()['lt'], {'device': 'b', 'point': 'temp'});
      expect(d.needs.keys, ['cmpPoint']);
      expect(d.slotOf(other.id), right);
      d.remove(other.id);
      expect(c.toJson()['lt'], 20.5);
      c.other = ValueBlock('', '');
      expect(d.problems(features: {'cmpPoint'}).single.text, contains('z czym porównać'));
    });

    test('„powtórz” ma swoją listę i zajmuje poziom razem z „jeżeli”', () {
      final d = _doc([_log]);
      final repeat = RepeatStep(3, []);
      d.then.add(repeat);
      final ref = (owner: repeat.id, key: 'do');
      expect(d.problems(features: {'repeat'}).single.text, contains('„powtórz”'));
      expect(d.canInsert((list: ref, index: 0), IfStep(night(), [])), isTrue);
      expect(d.canInsert((list: ref, index: 0), IfStep(night(), [RepeatStep(2, [])])), isFalse);
      d.listOf(ref).add(LeafStep({'delay': 1}));
      expect(d.toAutomation().then.last, {
        'repeat': 3,
        'do': [
          {'delay': 1},
        ],
      });
      expect(d.canMove(repeat.steps.single.id, up: true), isTrue);
    });

    test('„czekaj, aż”: „przez” nie dłuższe niż „najdłużej”', () {
      final w = StepBlock.fromJson({
        'wait': [_night],
        'timeout': 60,
      });
      expect(w, isA<WaitStep>());
      (w as WaitStep).setTimes(held: 120);
      expect(w.toJson(), {
        'wait': [_night],
        'for': 120,
        'timeout': 120,
      });
      w.setTimes(timeout: 30);
      expect((w.held, w.timeout), (30, 30));
      w.setTimes(held: 0);
      expect(w.toJson().containsKey('for'), isFalse);
    });

    test('pominięty blok: zostaje w regule, jedyne „jeżeli” przestaje być warunkiem reguły', () {
      final d = _doc([_log], conditions: [_night]);
      final root = d.then.single as IfStep..skipped = true;
      final a = d.toAutomation();
      expect(a.conditions, isEmpty);
      expect(a.then, [
        {
          'skip': {
            'if': [_night],
            'then': [_log],
          },
        },
      ]);
      expect(root.clone(fresh: true).skipped, isTrue);
      expect(RuleDoc.of(a).then.single.skipped, isTrue);
      expect(d.restartBreaksDelay, isFalse);
    });

    test('hub bez bloku: nowego nie da się zapisać, ten już zapisany tak', () {
      final d = _doc([_log]);
      d.then.add(LeafStep({'stop': true}));
      expect(d.problems().single.text, contains('„zakończ regułę”'));
      expect(d.problems(features: {'stop'}), isEmpty);
      final e = _open('dokladniej');
      _touch(e);
      expect(e.problems(), isEmpty, reason: 'bez połączenia lista `blocks` bywa pusta');
    });

    test('miejsca z odpowiedzi huba', () {
      final d = _doc([
        {
          'skip': {
            'repeat': 2,
            'do': [
              {
                'wait': [
                  {
                    'any': [
                      _night,
                      {
                        'not': {'sun': 'day'},
                      },
                    ],
                  },
                ],
                'timeout': 60,
              },
            ],
          },
        },
        {'delay': 5},
      ]);
      final wait = (d.then.first as RepeatStep).steps.single as WaitStep;
      final any = wait.cond! as JoinCond, not = any.b! as NotCond;
      expect(d.blockAt('then[0].skip'), d.then.first.id);
      expect(d.blockAt('then[0].skip.do[0]'), wait.id);
      expect(d.blockAt('then[0].skip.do[0].wait[0]'), any.id);
      expect(d.blockAt('then[0].skip.do[0].wait[0].any[0]'), any.a!.id);
      expect(d.blockAt('then[0].skip.do[0].wait[0].any[1].not'), not.a!.id);
      expect(d.blockAt('then[0].skip.do[0].wait[0].all[1]'), isNull);
      expect(d.blockAt('then[7]'), isNull);
      expect(d.blockOfHubProblem('then[0].skip.do[0] wait: timeout'), wait.id);
      expect(d.blockOfHubProblem('taras: then[1] delay'), d.then.last.id);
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
    final copy = s.clone(fresh: true) as IfStep;
    expect({copy.id, copy.cond!.id, copy.then.single.id}.intersection({s.id, s.cond!.id, s.then.single.id}), isEmpty);
  });
}
