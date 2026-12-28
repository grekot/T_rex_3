// Zrzuty działań na zmiennych: `flutter test --dart-define=SHOTS=<katalog> test/blocks/block_calc_shots_test.dart`.
// Bez SHOTS sprawdza tylko, że widoki mieszczą się na ekranie.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/blocks/block_model.dart';
import 'package:homeautomation/blocks/block_text.dart';
import 'package:homeautomation/models/calc.dart';
import 'package:homeautomation/models/hub_var.dart';
import 'package:homeautomation/models/json_utils.dart';

import '../support/block_catalog.dart';
import '../support/var_hub.dart';

const _temp = {'device': 'ble-salon', 'point': 'temp'};

const Json _vars = {
  ...homeVars,
  'urlop': {'name': 'Urlop', 'type': 'bool', 'start': false},
  'alarm': {'name': 'Alarm', 'type': 'bool', 'start': false},
};

const Json _rule = {
  'name': 'Próg z pomiaru',
  'enabled': true,
  'when': [
    {'var': 'drzwi', 'gte': 1},
  ],
  'if': [
    {
      'calc': 'mod',
      'a': {'var': 'drzwi'},
      'b': 3,
      'eq': 0,
    },
    {
      ..._temp,
      'gt': {
        'calc': 'add',
        'a': {'var': 'prog'},
        'b': 1,
      },
    },
  ],
  'then': [
    {
      'var': 'prog',
      'set': {
        'calc': 'round',
        'a': {
          'calc': 'div',
          'a': {
            'calc': 'add',
            'a': _temp,
            'b': {'var': 'prog'},
          },
          'b': 2,
        },
      },
    },
    {
      'var': 'drzwi',
      'add': {
        'calc': 'mul',
        'a': {'var': 'drzwi'},
        'b': -1,
      },
    },
    {
      'var': 'alarm',
      'set': {
        'if': [
          {
            'var': 'goscie',
            'eq': {'var': 'urlop'},
          },
          {'sun': 'night'},
        ],
      },
    },
    {'var': 'goscie', 'set': true},
    {
      'var': 'prog',
      'set': {'calc': 'div', 'a': 1, 'b': 0},
    },
  ],
};

void main() {
  setUpAll(loadShotFonts);

  for (final (name, size, dark, text) in const [
    ('telefon', Size(390, 844), false, 1.0),
    ('telefon-ciemny', Size(390, 844), true, 1.0),
    ('telefon-duze-litery', Size(390, 844), false, 1.6),
    ('okno', Size(1280, 860), false, 1.0),
  ]) {
    testWidgets('działania: $name', (t) async {
      t.view.physicalSize = size * 2;
      t.view.devicePixelRatio = 2;
      t.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
      t.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(() {
        t.view.reset();
        t.platformDispatcher.clearAllTestValues();
      });
      final b = EditorBench(
        varHub: VarHub(
          vars: _vars,
          values: const {'goscie': false, 'urlop': false, 'alarm': false, 'drzwi': 6, 'prog': 20.5},
          calc: true,
        ),
        initial: _rule,
        blocks: const {varFeature, calcFeature, 'cmpPoint', 'any', 'not', 'skip'},
      );
      addTearDown(b.hub.dispose);
      await t.runAsync(b.connect);
      await t.pumpWidget(b.app(shot: shotKey));
      await t.tap(find.text('otwórz'));
      await t.pumpAndSettle();
      Future<void> tap(String key) async {
        await t.ensureVisible(find.byKey(Key(key)));
        await t.pumpAndSettle();
        await t.tap(find.byKey(Key(key)));
        await t.pumpAndSettle();
      }

      await tap('blockGroup-op');
      final s = t.state<BlockEditorScreenState>(find.byType(BlockEditorScreen));
      await saveShot(t, 'regula-$name');
      final wide = t.getSize(find.byKey(const Key('blockCanvas'))).width;
      for (final x in s.scene.fields) {
        expect(x.rect.right * text, lessThan(wide), reason: '${x.ref.kind}: pole da się dotknąć bez przesuwania w bok');
        expect(x.rect.height, greaterThanOrEqualTo(26));
      }
      final scroll = t
          .state<ScrollableState>(
            find.descendant(of: find.byKey(const Key('blockCanvas')), matching: find.byType(Scrollable)).first,
          )
          .position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await t.pumpAndSettle();
      await saveShot(t, 'regula-dol-$name');
      final calc = s.doc.find(s.doc.stacks.first.blocks.whereType<CalcBlock>().last.id)! as CalcBlock;
      unawaited(s.editField((block: calc.id, kind: FieldKind.second)));
      await t.pumpAndSettle();
      await saveShot(t, 'liczba-$name');
      await t.tap(find.text('Zmienna, pomiar albo działanie…'));
      await t.pumpAndSettle();
      await saveShot(t, 'wybor-$name');
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      if (name != 'telefon') return;
      s.selectForTest(s.doc.stacks.first.hat);
      await tap('block-trial');
      final shots = {'proba': 'jest 21,0 °C', 'proba-warunek': 'ustaw Alarm', 'proba-dzielenie': 'dzielenie przez 0'};
      for (var i = 0; i < 60 && shots.isNotEmpty; i++) {
        await t.pump(const Duration(milliseconds: 300));
        for (final e in {...shots}.entries) {
          if (find.textContaining(e.value).evaluate().isEmpty) continue;
          await t.pump(const Duration(milliseconds: 300));
          await saveShot(t, e.key);
          shots.remove(e.key);
        }
      }
      expect(shots, isEmpty, reason: 'próba doszła do każdego z tych kroków');
      await t.pump(const Duration(seconds: 20));
      await t.pumpAndSettle();
      expect(b.varHub!.sent, isEmpty);
    });
  }
}
