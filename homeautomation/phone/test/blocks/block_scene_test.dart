// Sceny w puzlach: „otwórz i zapisz = to samo”, edytor bez „Kiedy”, próba, bez huba, szkic, lista scen.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_automation.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/blocks/block_model.dart';
import 'package:homeautomation/blocks/block_shelf.dart';
import 'package:homeautomation/blocks/block_text.dart';
import 'package:homeautomation/data/errors.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/scene.dart';

import '../support/block_catalog.dart';
import '../support/block_rules.dart';

const _all = {'any', 'all', 'not', 'wait', 'repeat', 'stop', 'skip', 'condFor', 'cmpPoint', 'timer'};
const _night = {'sun': 'night'};

Scene _scene(String id) => Scene.fromJson(id, sceneExamples[id]!);

RuleDoc _doc(Json scene) => RuleDoc.of(
  Automation(id: 's', name: 'S', then: [for (final a in Scene.fromJson('s', scene).actions) a.toJson()]),
  scene: true,
);

void main() {
  setUpAll(loadShotFonts);

  Future<BlockEditorScreenState> open(
    WidgetTester t,
    EditorBench b, {
    Scene? scene,
    bool local = true,
    Object? failSave,
  }) async {
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(b.hub.dispose);
    await t.pumpWidget(b.sceneApp(scene: scene, local: local, failSave: failSave));
    await t.tap(find.text('otwórz'));
    await t.pumpAndSettle();
    return t.state(find.byType(BlockEditorScreen));
  }

  Future<void> tap(WidgetTester t, String key) async {
    await t.ensureVisible(find.byKey(Key(key)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key(key)));
    await t.pumpAndSettle();
  }

  group('ten sam JSON', () {
    for (final id in sceneExamples.keys) {
      test('$id: model sceny', () => expect(_scene(id).toJson(), sceneExamples[id]));

      testWidgets('$id: otwarta i zapisana w puzlach', (t) async {
        final b = EditorBench(blocks: _all), s = await open(t, b, scene: _scene(id));
        expect(s.doc.changed, isFalse);
        await tap(t, 'blockSave');
        expect(find.byType(BlockEditorScreen), findsNothing);
        expect(jsonDecode(jsonEncode(b.savedScenes.single.toJson())), sceneExamples[id]);
        expect(b.sceneResults.single!.id, id);
        await t.pump(const Duration(seconds: 5));
      });

      test('$id: po dołożeniu bloku reszta bez zmian', () {
        final d = _doc(sceneExamples[id]!);
        d.then.add(LeafStep({'log': 'x'}));
        expect(d.toAutomation().then, [
          ...sceneExamples[id]!['actions'] as List,
          {'log': 'x'},
        ]);
      });
    }
  });

  test('jedyne „jeżeli” zostaje krokiem, scena nie ma warunku całości', () {
    final d = _doc({
      'actions': [
        {
          'if': [_night],
          'then': [
            {'log': 'a'},
          ],
        },
      ],
    });
    ((d.then.single as IfStep).then).add(LeafStep({'log': 'b'}));
    final a = d.toAutomation();
    expect(a.conditions, isEmpty);
    expect(a.then, [
      {
        'if': [_night],
        'then': [
          {'log': 'a'},
          {'log': 'b'},
        ],
      },
    ]);
    expect(d.toTest()['if'], isEmpty);
    expect(d.toTest()['then'], a.then);
    expect(d.problems(), isEmpty, reason: 'bez „Kiedy” scena jest kompletna');
  });

  test('miejsce błędu z huba liczy się od `actions`', () {
    final d = _doc(badScene);
    final loop = (d.then.single as IfStep).then.single as RepeatStep;
    expect(d.blockOfHubProblem(badSceneProblem), loop.steps[1].id);
    expect(d.blockOfHubProblem('s: $badSceneProblem'), loop.steps[1].id);
  });

  test('„przez …” w warunku sceny: tylko hub, który to umie', () {
    final d = _doc({
      'actions': [
        {
          'if': [
            {'device': 'a', 'point': 'p', 'eq': true, 'for': 60},
          ],
          'then': [
            {'log': 'a'},
          ],
        },
      ],
    });
    expect(d.problems().single.text, contains('nowszego huba'));
    expect(d.problems(features: {'condFor'}), isEmpty);
  });

  test('„zakończ” mówi o scenie', () {
    final d = _doc({'actions': <Json>[]});
    d.then.add(LeafStep({'stop': true}));
    expect(BlockText(testCatalog(), scene: true).sentence(d, d.then.single), 'zakończ scenę');
    expect(d.problems().single.text, contains('„zakończ scenę”'), reason: 'hub bez tego bloku');
  });

  test('szkic wraca jako scena', () {
    final source = Automation(
      id: 's',
      name: 'S',
      then: const [
        {'log': 'a'},
      ],
    );
    final d = AutomationDoc.scene(source);
    d.stacks.single.then.clear();
    final back = AutomationDoc.fromDraft(d.toDraft(), [source], scene: true);
    expect(back.isScene, isTrue);
    expect(back.stacks.single.then, isEmpty);
    expect(back.changed, isTrue);
    expect(AutomationDoc.fromDraft(const {}, const [], scene: true).isScene, isTrue);
  });

  testWidgets('nowa scena dotykaniem: bez „Kiedy”, stosów i włącznika; nazwa przy zapisie', (t) async {
    final b = EditorBench(blocks: _all), s = await open(t, b);
    expect(find.byKey(const Key('blockGroup-event')), findsNothing);
    expect(s.scene.addStack, isNull);
    await tap(t, 'blockMenu');
    expect(find.text('Zmień nazwę'), findsOneWidget);
    expect(find.text('Włączona'), findsNothing);
    expect(find.text('Gdy reguła już trwa…'), findsNothing);
    expect(find.text('Uruchom naprawdę…'), findsNothing, reason: 'jeszcze jej nie ma');
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();

    await tap(t, 'blockSave');
    expect(find.textContaining('Dodaj, co ma się stać'), findsOneWidget);
    await tap(t, 'shelf-1');
    await tap(t, 'blockSave');
    await t.enterText(find.byKey(const Key('blockName')), 'Wychodzę');
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    final saved = b.savedScenes.single;
    expect(saved.name, 'Wychodzę');
    expect(saved.actions.single.isSet, isTrue);
    expect(b.sceneResults.single, same(saved));
    expect(await b.sceneDrafts.load(), isEmpty);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('nazwa sceny jest na górnym bloku i tam się ją zmienia', (t) async {
    final s = await open(t, EditorBench(blocks: _all), scene: _scene('dobranoc'));
    final f = s.scene.fields.firstWhere((f) => f.ref.kind == FieldKind.name);
    await t.tapAt(t.getTopLeft(find.byKey(const Key('blockCanvas'))) + f.rect.center);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('blockName')), 'Śpimy');
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    expect(s.doc.name, 'Śpimy');
    expect(find.text('Śpimy'), findsOneWidget, reason: 'tytuł ekranu');
  });

  testWidgets('scena nie uruchamia sama siebie', (t) async {
    final s = await open(
      t,
      EditorBench(blocks: _all),
      scene: Scene.fromJson('wieczor', const {
        'name': 'Wieczór',
        'actions': [
          {'log': 'a'},
        ],
      }),
    );
    await tap(t, 'blockGroup-scene');
    await tap(t, 'shelf-0');
    final step = s.doc.stacks.single.then.last as LeafStep;
    expect(step.json, {'scene': 'wychodze'});
    final f = s.scene.fields.firstWhere((f) => f.ref.kind == FieldKind.scene);
    await t.tapAt(t.getTopLeft(find.byKey(const Key('blockCanvas'))) + f.rect.center);
    await t.pumpAndSettle();
    expect(find.text('Wieczór'), findsNWidgets(1), reason: 'tylko w tytule, nie na liście');
  });

  testWidgets('próba: słowa o scenie, warunki sprawdza hub, nic się nie zapisuje', (t) async {
    final b = EditorBench(blocks: _all);
    await open(t, b, scene: _scene('wychodze'));
    b.rules.answer = const RuleTest(conditions: [(path: 'then[2].if[0]', result: true, now: null)]);
    await t.tap(find.byKey(const Key('block-trial')));
    await t.pump();
    await t.pump();
    expect(find.textContaining('ktoś właśnie uruchomił scenę. Warunki sprawdził hub.'), findsOneWidget);
    expect(b.rules.tested.single['then'], sceneExamples['wychodze']!['actions']);
    await t.pump(const Duration(milliseconds: 1100));
    expect(find.textContaining('Scena zrobiłaby:'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1100));
    expect(find.textContaining('Tu scena czeka, aż'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1100));
    await t.pump(const Duration(milliseconds: 1100));
    expect(find.textContaining('Tu scena się kończy'), findsOneWidget, reason: 'hub powiedział „tak”');
    await t.pump(const Duration(seconds: 5));
    expect(b.rules.saved, isEmpty);
    expect(b.savedScenes, isEmpty);
  });

  testWidgets('bez huba: na półce tylko to, co wykona telefon, reszta z ostrzeżeniem', (t) async {
    final s = await open(t, EditorBench(), local: false);
    for (final g in ['device', 'time', 'scene']) {
      expect(find.byKey(Key('blockGroup-$g')), findsOneWidget);
    }
    for (final g in ['logic', 'cond', 'op', 'note', 'event']) {
      expect(find.byKey(Key('blockGroup-$g')), findsNothing);
    }
    await tap(t, 'blockGroup-time');
    await tap(t, 'shelf-1');
    expect((s.doc.stacks.single.then.single as LeafStep).json, {'delay': 60});
    expect(find.byKey(const Key('blockPhoneNote')), findsNothing);
  });

  testWidgets('bez huba: scena z blokami huba otwiera się z ostrzeżeniem i nic nie gubi', (t) async {
    final b = EditorBench(), s = await open(t, b, scene: _scene('wychodze'), local: false);
    expect(find.byKey(const Key('blockPhoneNote')), findsOneWidget);
    // Puste miejsce w warunku nie ma tu swojej półki.
    s.doc.stacks.single.setSlot((owner: s.doc.stacks.single.then[2].id, key: 'if'), null);
    await tap(t, 'blockSave');
    expect(t.takeException(), isNull);
    expect(b.savedScenes, isEmpty);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('„Uruchom naprawdę” pyta, a powód niepowodzenia pokazuje w edytorze', (t) async {
    final scene = Scene.fromJson('s', const {
      'name': 'S',
      'actions': [
        {'notify': 'Obiad'},
      ],
    });
    await open(t, EditorBench(blocks: _all), scene: scene);
    await tap(t, 'blockMenu');
    await t.tap(find.text('Uruchom naprawdę…'));
    await t.pumpAndSettle();
    expect(find.textContaining('ruszy prawdziwe urządzenia'), findsOneWidget);
    await tap(t, 'blockConfirm');
    expect(find.textContaining('wysyła tylko hub'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('nieudany zapis zostawia edytor z powodem', (t) async {
    final b = EditorBench(blocks: _all);
    await open(t, b, scene: _scene('dobranoc'), failSave: const ThermostatException('Baza nie odpowiada.'));
    await tap(t, 'blockSave');
    expect(find.text('Baza nie odpowiada.'), findsOneWidget);
    expect(b.sceneResults, isEmpty);
  });

  testWidgets('formularz: dostaje scenę z puzli, jego zapis zamyka edytor; bloki huba go wyłączają', (t) async {
    final b = EditorBench(blocks: _all), given = <Scene>[];
    b.sceneForm = (s) {
      given.add(s);
      return s;
    };
    final scene = Scene.fromJson('s', const {
      'name': 'Noc',
      'icon': 'moon',
      'actions': [
        {'notify': 'a'},
      ],
    });
    await open(t, b, scene: scene);
    await tap(t, 'blockMenu');
    await t.tap(find.text('Edytuj w formularzu'));
    await t.pumpAndSettle();
    expect(given.single.toJson(), scene.toJson());
    expect(b.sceneResults.single, same(given.single));

    final c = EditorBench(blocks: _all);
    await open(t, c, scene: _scene('dobranoc'));
    await tap(t, 'blockMenu');
    expect(find.text('Edytuj w formularzu'), findsNothing);
  });

  group('lista scen', () {
    Future<EditorBench> list(WidgetTester t, {bool pick = false}) async {
      final b = EditorBench();
      t.view.physicalSize = const Size(400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      addTearDown(b.hub.dispose);
      await b.scenes.save(b.hub.homeId, _scene('obce'));
      b.hub.start();
      await t.pumpWidget(b.sceneList(pick: pick));
      await t.pumpAndSettle();
      return b;
    }

    testWidgets('dotknięcie otwiera puzle, zapis bez zmian daje ten sam JSON, nowa scena trafia na listę', (t) async {
      final b = await list(t);
      await tap(t, 'pickScene-obce');
      expect(find.byType(BlockEditorScreen), findsOneWidget);
      await tap(t, 'blockMenu');
      await t.tap(find.text('Zmień nazwę'));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const Key('blockName')), 'Moje');
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      await tap(t, 'blockSave');
      expect(find.text('Moje'), findsOneWidget);
      expect(b.hub.scenes.single.toJson(), {...sceneExamples['obce']!, 'name': 'Moje'});
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('szkic nowej sceny wraca z listy, osobno od szkiców reguł; da się go usunąć', (t) async {
      final b = await list(t);
      await tap(t, 'newScene');
      await tap(t, 'shelf-0');
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(find.textContaining('z listy scen'), findsOneWidget);
      await tap(t, 'blockKeepDraft');
      expect(find.text('Nowa scena'), findsNWidgets(2), reason: 'szkic i przycisk');
      expect(await b.drafts.load(), isEmpty);
      final id = (await b.sceneDrafts.load()).keys.single;
      await tap(t, 'sceneDraft-$id');
      final s = t.state<BlockEditorScreenState>(find.byType(BlockEditorScreen));
      expect(s.doc.stacks.single.then, hasLength(1));
      expect(s.doc.isScene, isTrue);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await tap(t, 'blockDiscard');
      expect(find.byKey(Key('sceneDraft-$id')), findsNothing);
    });

    testWidgets('formularz zostaje w menu i nie gubi pól', (t) async {
      final b = await list(t, pick: true);
      await tap(t, 'sceneMenu-obce');
      await t.tap(find.text('Edytuj w formularzu'));
      await t.pumpAndSettle();
      await tap(t, 'sceneSave');
      expect(b.hub.scenes.single.toJson(), sceneExamples['obce']);
    });

    testWidgets('bloki odłożone na bok: przeżywają zapis z puzli i z formularza, znikają razem ze sceną', (t) async {
      final b = await list(t);
      await tap(t, 'pickScene-obce');
      final s = t.state<BlockEditorScreenState>(find.byType(BlockEditorScreen));
      s.addFromShelf(ShelfItem(LeafStep({'delay': 5})));
      await t.pumpAndSettle();
      await tap(t, 'blockActions');
      await tap(t, 'blockDo-aside');
      expect(s.doc.aside, hasLength(1));
      expect(s.doc.changed, isFalse);
      await t.pump(const Duration(seconds: 6));
      await tap(t, 'blockSave');
      expect(b.hub.scenes.single.toJson(), sceneExamples['obce']);
      expect(find.textContaining('Szkic'), findsNothing);
      expect((await b.sceneDrafts.aside()).keys, ['obce']);
      expect(await b.drafts.aside(), isEmpty, reason: 'osobno od automatyk');
      await tap(t, 'sceneMenu-obce');
      await t.tap(find.text('Edytuj w formularzu'));
      await t.pumpAndSettle();
      await tap(t, 'sceneSave');
      expect(b.hub.scenes.single.toJson(), sceneExamples['obce']);
      expect((await b.sceneDrafts.aside()).keys, ['obce']);
      await tap(t, 'sceneMenu-obce');
      await t.tap(find.text('Usuń').last);
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Usuń'));
      await t.pumpAndSettle();
      expect(b.hub.scenes, isEmpty);
      expect(await b.sceneDrafts.aside(), isEmpty);
    });
  });
}
