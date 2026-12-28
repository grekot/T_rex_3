// Zrzuty zmiennych: `flutter test --dart-define=SHOTS=<katalog> test/blocks/block_variables_shots_test.dart`.
// Bez SHOTS sprawdza tylko, że widoki mieszczą się na ekranie.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/blocks/block_text.dart';
import 'package:homeautomation/models/dashboard.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/hub_var.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/scene.dart';
import 'package:homeautomation/ui/dashboard_tiles.dart';

import '../support/block_catalog.dart';
import '../support/var_hub.dart';

const Json _rule = {
  'name': 'Drzwi i goście',
  'enabled': true,
  'when': [
    {'var': 'drzwi', 'gte': 5},
  ],
  'if': [
    {'var': 'goscie', 'eq': false},
    {
      'device': 'ble-salon',
      'point': 'temp',
      'gt': {'var': 'prog'},
    },
  ],
  'then': [
    {'notify': 'Drzwi otwarto już 5 razy', 'level': 'info'},
    {'var': 'drzwi', 'set': 0},
    {
      'var': 'prog',
      'set': {'device': 'ble-salon', 'point': 'temp'},
    },
    {'var': 'prog', 'add': -0.5},
    {'var': 'goscie', 'toggle': true},
  ],
};

void main() {
  setUpAll(loadShotFonts);

  Future<EditorBench> home(WidgetTester t, Size size, {bool dark = false, double text = 1, Json? rule = _rule}) async {
    t.view.physicalSize = size * 2;
    t.view.devicePixelRatio = 2;
    t.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(() {
      t.view.reset();
      t.platformDispatcher.clearAllTestValues();
    });
    final b = EditorBench(
      varHub: VarHub(values: const {'goscie': false, 'drzwi': 4, 'prog': 21.5}),
      initial: rule,
      blocks: const {varFeature, 'cmpPoint', 'any', 'skip'},
    );
    addTearDown(b.hub.dispose);
    await t.runAsync(() async {
      await b.scenes.save(
        b.hub.homeId,
        Scene.fromJson('noc', {
          'name': 'Dobranoc',
          'actions': [
            {'var': 'drzwi', 'set': 0},
          ],
        }),
      );
      await b.connect();
    });
    b.rules.saved.addAll([
      Automation.fromJson('drzwi', _rule),
      Automation.fromJson('licznik', const {
        'name': 'Licznik drzwi',
        'then': [
          {'var': 'drzwi', 'add': 1},
        ],
      }),
    ]);
    return b;
  }

  Future<BlockEditorScreenState> editor(WidgetTester t, EditorBench b) async {
    await t.pumpWidget(b.app(shot: shotKey));
    await t.tap(find.text('otwórz'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('blockGroup-variable')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('blockGroup-variable')));
    await t.pumpAndSettle();
    return t.state(find.byType(BlockEditorScreen));
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.tap(find.byKey(Key(key)));
    await t.pumpAndSettle();
  }

  for (final (name, size, dark, text) in const [
    ('telefon', Size(390, 844), false, 1.0),
    ('telefon-ciemny', Size(390, 844), true, 1.0),
    ('telefon-duze-litery', Size(390, 844), false, 1.6),
    ('okno', Size(1280, 860), false, 1.0),
  ]) {
    testWidgets('reguła i półka: $name', (t) async {
      final s = await editor(t, await home(t, size, dark: dark, text: text));
      await saveShot(t, 'regula-$name');
      if (name != 'telefon') return;
      final f = s.scene.fields.firstWhere((f) => f.ref.kind == FieldKind.variable).ref;
      unawaited(s.editField(f));
      await t.pumpAndSettle();
      await saveShot(t, 'wybor-zmiennej');
      await t.tap(find.text('Nowa zmienna…'));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('varName')), 'Pranie');
      await t.pumpAndSettle();
      await saveShot(t, 'nowa-zmienna');
    });

    testWidgets('ekran „Zmienne”: $name', (t) async {
      final b = await home(t, size, dark: dark, text: text);
      await t.pumpWidget(RepaintBoundary(key: shotKey, child: b.list()));
      await t.pumpAndSettle();
      await saveShot(t, 'lista-$name');
      await tap(t, 'openVariables');
      await saveShot(t, 'zmienne-$name');
      await tap(t, 'variableMenu-drzwi');
      await t.tap(find.text('Usuń').last);
      await t.pumpAndSettle();
      await saveShot(t, 'usuwanie-$name');
    });
  }

  testWidgets('próba', (t) async {
    final b = await home(t, const Size(390, 844));
    await editor(t, b);
    await tap(t, 'block-trial');
    for (var i = 0; i < 9 && find.textContaining('W próbie').evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 1100));
      await t.pump(const Duration(milliseconds: 300));
    }
    await saveShot(t, 'proba');
    await t.pump(const Duration(seconds: 20));
    await t.pumpAndSettle();
    expect(b.varHub!.sent, isEmpty);
  });

  testWidgets('kafelki', (t) async {
    final b = await home(t, const Size(390, 420));
    DashWidget tile(String id, WidgetView view) =>
        DashWidget(id: '$id-${view.wire}', view: view, size: WidgetSize.s1x1, device: 'hub-dom', point: varPoint(id));
    await t.pumpWidget(
      RepaintBoundary(
        key: shotKey,
        child: testServices(
          child: MaterialApp(
            theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFE8590C))),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final w in [
                      tile('goscie', WidgetView.toggle),
                      tile('drzwi', WidgetView.stepper),
                      tile('prog', WidgetView.stepper),
                      tile('drzwi', WidgetView.value),
                    ])
                      SizedBox(
                        width: 178,
                        height: 136,
                        child: DashTile(widget: w, hub: b.hub),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await saveShot(t, 'kafelki');
  });
}
