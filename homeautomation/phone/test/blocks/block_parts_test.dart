// Części edytora puzli bez ekranu: zdania, układ, półka, próba, szkice.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_catalog.dart';
import 'package:homeautomation/blocks/block_drafts.dart';
import 'package:homeautomation/blocks/block_layout.dart';
import 'package:homeautomation/blocks/block_model.dart';
import 'package:homeautomation/blocks/block_shelf.dart';
import 'package:homeautomation/blocks/block_text.dart';
import 'package:homeautomation/blocks/block_trial.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/json_utils.dart';

import '../support/block_catalog.dart';
import '../support/block_rules.dart';

RuleDoc _doc(String name) => RuleDoc.of(Automation.fromJson('r', ruleExamples[name]!));

RuleDoc _steps(List<Json> then, {List<Json> conditions = const []}) => RuleDoc.of(
  Automation(
    id: 'r',
    name: 'r',
    when: const [
      {'scene': 'wychodze'},
    ],
    conditions: conditions,
    then: then,
  ),
);

void main() {
  final catalog = testCatalog(), text = BlockText(catalog);
  const font = TextStyle();

  test('zdania na blokach', () {
    final d = _doc('hol');
    expect(text.sentence(d, d.when.single), contains('Czujka w holu wykryje ruch'));
    expect(text.sentence(d, (d.then.single as IfStep).cond!), 'jest po zmroku');
    expect(
      [for (final s in (d.then.single as IfStep).then) text.sentence(d, s)],
      ['włącz Światło w holu', 'czekaj 2 min', 'wyłącz Światło w holu'],
    );
  });

  test('czas i liczby po polsku', () {
    expect(
      [
        for (final s in [0.5, 45, 120, 3600]) durationText(s),
      ],
      ['0,5 s', '45 s', '2 min', '1 godz.'],
    );
    expect(catalog.number('ble-salon', 'temp', 18.5), '18,5 °C');
  });

  group('układ', () {
    BlockScene scene(RuleDoc d, double max, {StepBlock? ghost, GapRef? at}) {
      final s = BlockScene();
      BlockLayouter(doc: d, text: text, font: font, ghost: ghost, ghostAt: at).rule(max).place(0, 0, s);
      return s;
    }

    test('każdy blok, pole i miejsce na krok ma swoje miejsce', () {
      final d = _doc('wszystko'), s = scene(d, 366);
      expect(
        {for (final b in s.bodies) b.id},
        {
          hatId,
          for (final b in d.blocks)
            if (b is! EventBlock) b.id,
        },
      );
      expect(s.gaps.map((g) => g.ref).toSet(), d.gaps.toSet());
      expect(s.slots.map((x) => x.ref).toSet(), d.slots.toSet());
      for (final f in s.fields) {
        expect(f.rect.width, greaterThanOrEqualTo(30));
      }
    });

    test('dotknięcie trafia w najgłębszy blok', () {
      final d = _doc('hol'), s = scene(d, 366);
      final cond = (d.then.single as IfStep).cond!;
      final rect = s.bodies.firstWhere((b) => b.id == cond.id).rect;
      expect(s.bodyAt(rect.centerLeft + const Offset(8, 0)), cond.id);
    });

    test('podgląd „jeżeli” pokazuje swój warunek i nie dostaje miejsc na bloki', () {
      final d = _doc('krok'), before = scene(d, 366).gaps.length;
      final ghost = _doc('hol').then.single;
      final s = scene(d, 366, ghost: ghost, at: (list: mainList, index: 0));
      expect(s.bodies.any((b) => b.id == ghost.id), isFalse);
      expect(s.gaps.length, greaterThanOrEqualTo(before));
    });
  });

  group('półka', () {
    test('grupy jak w planie, nazwy z urządzeń, każdy klocek nowy', () {
      final groups = shelfGroups(catalog, features: const {});
      expect(
        [for (final g in groups) g.name],
        ['Kiedy', 'Urządzenia', 'Czas', 'Logika', 'Warunki', 'Operatory', 'Sceny', 'Wiadomości'],
      );
      final item = groups[1].items.first;
      expect(item.create().id, isNot(item.create().id));
    });

    test('blok z etapu 2 tylko gdy hub podaje go w `blocks`', () {
      final items = [
        ShelfItem(LeafStep({'delay': 1})),
        ShelfItem(LeafStep({'wait': <Object>[]}), requires: 'wait'),
      ];
      expect(allowedItems(items, const {}).length, 1);
      expect(allowedItems(items, const {'any'}).length, 1);
      expect(allowedItems(items, const {'wait'}).length, 2);
    });

    test('każdy klocek z półki wstawiony do reguły da się zapisać albo mówi, czego brakuje', () {
      for (final g in shelfGroups(catalog, features: const {})) {
        for (final item in g.items) {
          final b = item.create();
          if (b is! StepBlock) continue;
          final d = _steps([]);
          d.then.add(b);
          final saved = d.toAutomation();
          if (d.problems().isEmpty) expect(saved.then.length + saved.conditions.length, isPositive);
        }
      }
    });
  });

  group('próba', () {
    final evening = TrialEnv.live(catalog, sunrise: '06:41', sunset: '16:32', now: DateTime(2026, 1, 5, 19, 30));
    final noon = TrialEnv.live(catalog, sunrise: '06:41', sunset: '16:32', now: DateTime(2026, 1, 5, 12));

    test('po zmroku wykonuje bloki, w dzień je pomija', () {
      final d = _doc('hol');
      expect(
        [for (final s in runTrial(d, text, evening)) s.text],
        [
          'Zakładam, że zdarzenie właśnie nastąpiło.',
          'Teraz: jest po zmroku? Tak.',
          'Reguła zrobiłaby: włącz Światło w holu.',
          'Tu reguła czeka 2 min (w próbie chwilę).',
          'Reguła zrobiłaby: wyłącz Światło w holu.',
        ],
      );
      expect(runTrial(d, text, noon).last.text, 'Teraz: jest po zmroku? Nie. Pomijam bloki w środku.');
    });

    test('„w przeciwnym razie”, pomiary i brak danych', () {
      final p = runTrial(_doc('przycisk'), text, noon);
      expect(p.last.text, 'Reguła zrobiłaby: przełącz Lampa w salonie.');
      bool? ok(Json c, [TrialEnv? env]) => evalCond(
        (_steps(
                  [
                    {'log': 'x'},
                  ],
                  conditions: [c],
                ).then.single
                as IfStep)
            .cond,
        env ?? evening,
      ).ok;
      expect(ok({'device': 'ble-salon', 'point': 'temp', 'gt': 20}), isTrue);
      expect(ok({'device': 'ble-salon', 'point': 'temp', 'lt': 20}), isFalse);
      expect(ok({'device': 'hub-dom', 'point': 'weather.temp', 'gte': 6.5}), isTrue);
      expect(ok({'device': 'nie-ma', 'point': 'temp', 'lt': 20}), isNull);
      expect(ok({'time': '22:00-06:00'}), isFalse);
      expect(
        ok({
          'time': '19:00-06:00',
          'days': [1],
        }),
        isTrue,
      );
      // Po północy liczy się dzień, w którym okno się zaczęło (poniedziałek).
      final night = TrialEnv.live(catalog, now: DateTime(2026, 1, 6, 2));
      expect(
        ok({
          'time': '19:00-06:00',
          'days': [1],
        }, night),
        isTrue,
      );
      expect(
        ok({
          'time': '19:00-06:00',
          'days': [2],
        }, night),
        isFalse,
      );
      expect(evalCond(_cond({'sun': 'day'}), night).note, contains('hub nie zna'));
    });
  });

  // Wspólne wyniki warunków huba i aplikacji (support/automatyzacje-przyklady.json). `all` to tu lista warunków reguły;
  // przypadki z blokami etapu 2 (`any`, `not`, porównanie dwóch pomiarów) poczekają na te bloki.
  test('próba liczy warunki tak jak hub: tak, nie, brak danych', () {
    final eval =
        (jsonDecode(File('test/support/automatyzacje-przyklady.json').readAsStringSync()) as Map)['eval'] as Map;
    final now = eval['now'] as Map, states = eval['states'] as Map;
    final env = TrialEnv(
      now: DateTime.parse('${now['date']} ${now['time']}'),
      night: now['night'] as bool,
      point: (device, point) => (states[device] as Map?)?[point],
    );
    var checked = 0;
    for (final c in (eval['cases'] as List).cast<Map>()) {
      final cond = (c['cond'] as Map).cast<String, dynamic>();
      final list = [
        for (final x in cond['all'] as List? ?? [cond]) (x as Map).cast<String, dynamic>(),
      ];
      final d = _steps([
        {'log': 'x'},
      ], conditions: list);
      if (d.hasUnknown) continue;
      expect(evalCond((d.then.single as IfStep).cond, env).ok, c['result'], reason: '$cond');
      checked++;
    }
    expect(checked, greaterThanOrEqualTo(11));
  });

  test('szkice: zapis po kolei, osobno dla domu, usuwanie', () async {
    final cache = MemCache(), a = RuleDrafts('a', cache: cache), b = RuleDrafts('b', cache: cache);
    a.put('x', {'name': '1'}).ignore();
    a.put('x', {'name': '2'}).ignore();
    await a.put('y', {'name': '3'});
    expect((await a.load()).map((k, v) => MapEntry(k, v['name'])), {'x': '2', 'y': '3'});
    expect(await b.load(), isEmpty);
    await a.put('x', null);
    expect((await a.load()).keys, ['y']);
    cache.items['rule_drafts_a'] = 'zepsute';
    expect(await a.load(), isEmpty);
  });
}

CondBlock _cond(Json j) =>
    (_steps(
              [
                {'log': 'x'},
              ],
              conditions: [j],
            ).then.single
            as IfStep)
        .cond!;
