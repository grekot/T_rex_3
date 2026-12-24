// Zrzuty edytora puzli do obejrzenia: flutter test test/blocks/block_shots_test.dart --dart-define=SHOTS=<katalog>
// Bez SHOTS tylko sprawdza, że widoki rysują się bez błędów i nie wychodzą poza ekran.

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_catalog.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/blocks/block_model.dart';
import 'package:homeautomation/blocks/block_text.dart';
import 'package:homeautomation/data/room_store.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/scene.dart';
import 'package:homeautomation/models/signals.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../support/block_catalog.dart';
import '../support/block_rules.dart';

const _shot = shotKey;

void main() {
  setUpAll(loadShotFonts);

  Future<BlockEditorScreenState> open(
    WidgetTester tester,
    Json? rule, {
    Size size = const Size(390, 844),
    bool dark = false,
    double text = 1,
    Set<String> blocks = const {},
    List<Automation> stacks = const [],
    List<SignalPanel> panels = const [],
    BlockCatalog? catalog,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearAllTestValues();
    });
    final bench = EditorBench(initial: rule, blocks: blocks, stacks: stacks, panels: panels, catalog: catalog);
    addTearDown(bench.hub.dispose);
    await tester.pumpWidget(bench.app(shot: _shot));
    await tester.tap(find.text('otwórz'));
    await tester.pumpAndSettle();
    return tester.state(find.byType(BlockEditorScreen));
  }

  Future<void> save(WidgetTester tester, String name) => saveShot(tester, name);

  testWidgets('telefon', (tester) async {
    final s = await open(tester, ruleExamples['hol']);
    await save(tester, 'telefon-regula');
    s.selectForTest(s.scene.bodies[2].id);
    await tester.pumpAndSettle();
    await save(tester, 'telefon-zaznaczony');
    final place = s.scene.fields.lastWhere((f) => f.ref.kind == FieldKind.place).ref;
    unawaited(s.editField(place));
    await tester.pumpAndSettle();
    await save(tester, 'telefon-wybor');
  });

  testWidgets('telefon, ciemny, przycisk przy łóżku', (tester) async {
    await open(tester, ruleExamples['przycisk'], dark: true);
    await save(tester, 'telefon-ciemny');
  });

  testWidgets('telefon, wszystkie bloki', (tester) async {
    await open(tester, ruleExamples['wszystko'], size: const Size(390, 1800));
    await save(tester, 'telefon-wszystko');
  });

  testWidgets('telefon, duże litery', (tester) async {
    await open(tester, ruleExamples['hol'], text: 1.4);
    await save(tester, 'telefon-duze-litery');
  });

  testWidgets('nowa reguła', (tester) async {
    await open(tester, null);
    await save(tester, 'telefon-nowa');
  });

  testWidgets('przeciąganie z półki i do kosza', (tester) async {
    final s = await open(tester, ruleExamples['hol']);
    final from = tester.getCenter(find.byKey(const Key('shelf-1')));
    final g = await tester.startGesture(from);
    await tester.pump(const Duration(milliseconds: 300));
    await g.moveTo(const Offset(150, 260));
    await tester.pump();
    await tester.pump();
    await save(tester, 'telefon-przeciaganie');
    await g.up();
    await tester.pumpAndSettle();
    final step = s.scene.bodies.last.rect;
    final canvas = tester.getTopLeft(find.byKey(const Key('blockCanvas')));
    final h = await tester.startGesture(canvas + step.topLeft + const Offset(20, 14));
    await tester.pump(const Duration(milliseconds: 300));
    await h.moveTo(const Offset(180, 740));
    await tester.pump();
    await tester.pump();
    await save(tester, 'telefon-kosz');
    await h.up();
    await tester.pumpAndSettle();
  });

  testWidgets('dwa stosy: przycisk i zachód słońca, trzeci w drodze', (tester) async {
    final s = await open(tester, null, stacks: [for (final (id, j) in twoStacks) Automation.fromJson(id, j)]);
    await save(tester, 'telefon-dwa-stosy');
    s.selectForTest(-1);
    await tester.tap(find.byKey(const Key('blockGroup-event')));
    await tester.pumpAndSettle();
    await save(tester, 'telefon-stos-zaznaczony');
    final g = await tester.startGesture(tester.getCenter(find.byKey(const Key('shelf-1'))));
    await tester.pump(const Duration(milliseconds: 300));
    await g.moveTo(const Offset(190, 500));
    await tester.pump();
    await tester.pump();
    await save(tester, 'telefon-nowy-stos');
    await g.up();
    await tester.pumpAndSettle();
  });

  testWidgets('timer: uruchom, zresetuj, zatrzymaj, koniec', (tester) async {
    await open(
      tester,
      null,
      stacks: [for (final (id, j) in timerStacks) Automation.fromJson(id, j)],
      blocks: const {'timer'},
      size: const Size(390, 1100),
    );
    await tester.tap(find.byKey(const Key('blockGroup-time')));
    await tester.pumpAndSettle();
    await save(tester, 'telefon-timer');
  });

  const all = {'any', 'all', 'not', 'wait', 'repeat', 'stop', 'skip', 'condFor', 'cmpPoint', 'timer'};
  const stage2 = {
    'name': 'Światło w holu, dokładniej',
    'enabled': true,
    'when': [
      {'device': 'switch4-hol', 'input': 'in3', 'press': 'down'},
    ],
    'if': [
      {
        'any': [
          {'sun': 'night'},
          {
            'not': {
              'device': 'hub-dom',
              'point': 'weather.temp',
              'gt': {'device': 'ble-salon', 'point': 'temp'},
            },
          },
        ],
      },
    ],
    'then': [
      {
        'device': 'switch4-hol',
        'set': {'on1': true},
      },
      {
        'wait': [
          {'device': 'switch4-hol', 'point': 'in3', 'eq': false},
        ],
        'for': 120,
        'timeout': 1800,
      },
      {
        'repeat': 3,
        'do': [
          {
            'device': 'switch4-hol',
            'set': {'toggle1': true},
          },
          {'delay': 1},
        ],
      },
      {
        'skip': {'notify': 'Światło zgasło', 'level': 'info'},
      },
      {'stop': true},
    ],
  };

  testWidgets('nowe bloki: lub, nie, dwa pomiary, czekaj aż, powtórz, pomiń, zakończ', (tester) async {
    final s = await open(tester, stage2, blocks: all, size: const Size(390, 1150));
    await tester.tap(find.byKey(const Key('blockGroup-logic')));
    await tester.pumpAndSettle();
    await save(tester, 'telefon-nowe-bloki');
    s.selectForTest(s.scene.bodies[3].id);
    await tester.tap(find.byKey(const Key('blockGroup-op')));
    await tester.pumpAndSettle();
    await save(tester, 'telefon-nowe-operatory');
  });

  testWidgets('nowe bloki, Windows, ciemny', (tester) async {
    await open(tester, stage2, blocks: all, size: const Size(1360, 900), dark: true);
    await tester.tap(find.byKey(const Key('blockGroup-time')));
    await tester.pumpAndSettle();
    await save(tester, 'windows-nowe-bloki');
  });

  testWidgets('Windows, dwa stosy', (tester) async {
    await open(
      tester,
      null,
      stacks: [for (final (id, j) in twoStacks) Automation.fromJson(id, j)],
      size: const Size(1360, 800),
    );
    await save(tester, 'windows-dwa-stosy');
  });

  testWidgets('Windows', (tester) async {
    await open(tester, ruleExamples['przycisk'], size: const Size(1360, 800));
    await tester.tap(find.byKey(const Key('block-trial')));
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump(const Duration(milliseconds: 100));
    await save(tester, 'windows-proba');
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 4));
    final g = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('shelf-1'))),
      kind: PointerDeviceKind.mouse,
    );
    await g.moveBy(const Offset(30, 0));
    await tester.pump();
    await g.moveTo(const Offset(560, 330));
    await tester.pump();
    await tester.pump();
    await save(tester, 'windows-przeciaganie');
    await g.up();
    await tester.pumpAndSettle();
  });

  testWidgets('menu bloku: okno 990×690 i telefon', (tester) async {
    const sunset = {
      'name': 'Lampa o zachodzie',
      'when': [
        {'sun': 'sunset'},
      ],
      'then': <Object>[],
    };
    Offset hat(BlockEditorScreenState s) =>
        tester.getTopLeft(find.byKey(const Key('blockCanvas'))) + s.scene.bodies.first.rect.topLeft;
    var s = await open(tester, sunset, size: const Size(990, 690));
    await tester.tapAt(hat(s) + const Offset(9, 26));
    await tester.pumpAndSettle();
    await save(tester, 'okno990-zaznaczony');
    await tester.tapAt(hat(s) + const Offset(40, 30), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await save(tester, 'okno990-menu');
    await tester.tapAt(const Offset(980, 5));
    await tester.pumpAndSettle();
    final g = await tester.startGesture(hat(s) + const Offset(9, 26), kind: PointerDeviceKind.mouse);
    await g.moveBy(const Offset(-30, 40));
    await tester.pump();
    await g.moveTo(const Offset(250, 330));
    await tester.pump();
    await tester.pump();
    await save(tester, 'okno990-kosz');
    await g.up();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());

    s = await open(tester, ruleExamples['hol']);
    s.selectForTest(s.scene.bodies.last.id);
    await tester.pumpAndSettle();
    await save(tester, 'telefon-pasek');
    await tester.tap(find.byKey(const Key('blockActions')));
    await tester.pumpAndSettle();
    await save(tester, 'telefon-menu');
  });

  testWidgets('bloki odłożone na bok: okno 990×690 i telefon', (tester) async {
    double scrolled() => tester
        .state<ScrollableState>(
          find.descendant(of: find.byKey(const Key('blockCanvas')), matching: find.byType(Scrollable)).first,
        )
        .position
        .pixels;
    Offset grab(BlockEditorScreenState s, int id) =>
        tester.getTopLeft(find.byKey(const Key('blockCanvas'))) -
        Offset(0, scrolled()) +
        s.scene.bodies.firstWhere((b) => b.id == id).rect.topLeft +
        const Offset(9, 26);
    for (final (name, size, dark) in [
      ('okno990', const Size(990, 690), false),
      ('telefon', const Size(390, 844), false),
      ('telefon-ciemny', const Size(390, 844), true),
    ]) {
      final s = await open(tester, ruleExamples['hol'], size: size, dark: dark);
      final branch = s.doc.stacks.first.then.single as IfStep, ids = [for (final x in branch.then) x.id];
      Future<void> act(int id, String action) async {
        await tester.tapAt(grab(s, id), buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        if (action == 'aside' && !name.endsWith('ciemny')) await save(tester, '$name-bok-menu');
        await tester.tap(find.byKey(Key('blockDo-$action')));
        await tester.pumpAndSettle();
      }

      await act(ids[1], 'asideAll');
      await act(branch.cond!.id, 'aside');
      await tester.pump(const Duration(seconds: 6));
      s.selectForTest(ids[1]);
      await tester.pumpAndSettle();
      await save(tester, '$name-bok');
      final g = await tester.startGesture(grab(s, ids[0]), kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(20, 20));
      await tester.pump();
      final view = tester.getRect(find.byKey(const Key('blockCanvas')));
      await g.moveTo(size.width > 500 ? Offset(view.right - 270, view.bottom - 130) : Offset(120, view.bottom - 50));
      await tester.pump();
      await tester.pump();
      await save(tester, '$name-bok-przeciaganie');
      await g.up();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('sygnały: okno 990×690 i telefon', (tester) async {
    const rule = <String, dynamic>{
      'name': 'Kino',
      'enabled': true,
      'when': [
        {'event': 'kino'},
      ],
      'if': <Object>[],
      'then': [
        {
          'device': 'switch4-hol',
          'set': {'on1': false},
        },
        {'event': 'rolety w dół'},
      ],
    };
    SignalPanel panel(String name, List<Json> buttons) => (
      id: name,
      name: name,
      config: {
        'pages': [
          {'id': 'salon', 'title': 'Salon', 'buttons': buttons},
        ],
      },
    );
    final panels = [
      panel('Panel salon', [
        {
          'key': 'R2',
          'press': {'event': 'kino'},
          'hold': {'event': 'kino koniec'},
        },
      ]),
      panel('Panel sypialnia', [
        {
          'key': 'L4',
          'press': {'event': 'kino'},
        },
      ]),
    ];
    for (final (name, size, dark) in [
      ('okno990', const Size(990, 690), false),
      ('telefon', const Size(390, 844), false),
      ('telefon-ciemny', const Size(390, 844), true),
    ]) {
      final s = await open(tester, rule, size: size, dark: dark, blocks: {...all, 'event'}, panels: panels);
      await tester.ensureVisible(find.byKey(const Key('blockGroup-scene')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('blockGroup-scene')));
      await tester.pumpAndSettle();
      await save(tester, '$name-sygnaly');
      unawaited(s.editField(s.scene.fields.firstWhere((f) => f.ref.kind == FieldKind.signal).ref));
      await tester.pumpAndSettle();
      await save(tester, '$name-sygnaly-wybor');
      await tester.tap(find.text('Nowy sygnał…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('signalName')), 'Kino');
      await tester.pumpAndSettle();
      await save(tester, '$name-sygnaly-nowy');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('wybór urządzenia: telefon, duże litery i szerokie okno', (tester) async {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = null);
    await LocalRoomStore().saveAll(bigHomeRooms);
    const rule = {
      'name': 'Dobranoc',
      'when': [
        {'time': '22:30'},
      ],
      'then': [
        {
          'device': 'zegar-aa11',
          'set': {'screen': false},
        },
      ],
    };
    for (final (name, size, dark, text) in [
      ('telefon', const Size(390, 844), false, 1.0),
      ('telefon-ciemny', const Size(390, 844), true, 1.0),
      ('telefon-duze', const Size(360, 740), false, 1.6),
      ('szerokie', const Size(1360, 800), false, 1.0),
    ]) {
      final s = await open(tester, rule, size: size, dark: dark, text: text, catalog: bigCatalog());
      unawaited(s.editField(s.scene.fields.firstWhere((f) => f.ref.kind == FieldKind.place).ref));
      await tester.pumpAndSettle();
      await save(tester, '$name-urzadzenie');
      await tester.tap(find.byKey(const Key('placeBack')));
      await tester.pumpAndSettle();
      await save(tester, '$name-urzadzenia');
      await tester.enterText(find.byKey(const Key('blockSearch')), 'zegar ekran');
      await tester.pumpAndSettle();
      await save(tester, '$name-szukaj');
      await tester.pumpWidget(const SizedBox());
    }
  });

  // ---- sceny

  Future<BlockEditorScreenState> openScene(
    WidgetTester tester,
    Json? scene, {
    Size size = const Size(390, 844),
    bool dark = false,
    bool local = true,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearAllTestValues();
    });
    final bench = EditorBench(blocks: all);
    addTearDown(bench.hub.dispose);
    await tester.pumpWidget(
      bench.sceneApp(scene: scene == null ? null : Scene.fromJson('scena', scene), local: local, shot: _shot),
    );
    await tester.tap(find.text('otwórz'));
    await tester.pumpAndSettle();
    return tester.state(find.byType(BlockEditorScreen));
  }

  const leaving = {
    'name': 'Wychodzę z domu',
    'actions': [
      {
        'device': 'switch4-hol',
        'set': {'on1': false},
      },
      {
        'device': 'sonoff-salon',
        'set': {'on': false},
      },
      {
        'device': 'termostat-dol',
        'set': {'target': 18},
      },
      {
        'if': [
          {'device': 'ble-okno', 'point': 'window', 'eq': true},
        ],
        'then': [
          {'notify': 'Okno zostało otwarte', 'level': 'warning'},
          {'stop': true},
        ],
      },
      {'log': 'Wszystko zamknięte'},
    ],
  };

  testWidgets('scena, telefon', (tester) async {
    await openScene(tester, leaving);
    await save(tester, 'scena-telefon');
    await tester.tap(find.byKey(const Key('block-trial')));
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump(const Duration(milliseconds: 1200));
    await save(tester, 'scena-proba');
    await tester.pump(const Duration(seconds: 20));
  });

  testWidgets('nowa scena', (tester) async {
    await openScene(tester, null);
    await save(tester, 'scena-nowa');
  });

  testWidgets('scena bez huba', (tester) async {
    await openScene(tester, leaving, local: false);
    await save(tester, 'scena-bez-huba');
  });

  testWidgets('scena, Windows, ciemny', (tester) async {
    final s = await openScene(tester, leaving, size: const Size(1360, 800), dark: true);
    await tester.tap(find.byKey(const Key('blockGroup-logic')));
    await tester.pumpAndSettle();
    s.selectForTest(s.doc.stacks.single.then[3].id);
    await tester.pumpAndSettle();
    await save(tester, 'scena-windows');
  });
}
