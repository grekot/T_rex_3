// Sygnały w puzlach: „kiedy przyjdzie sygnał” z dopiskiem, „wyślij sygnał”, wybór i nowa nazwa, formularz obok.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/blocks/block_layout.dart';
import 'package:homeautomation/blocks/block_model.dart';
import 'package:homeautomation/blocks/block_shelf.dart';
import 'package:homeautomation/blocks/block_text.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/scene.dart';
import 'package:homeautomation/models/signals.dart';
import 'package:homeautomation/ui/automations_screen.dart';

import '../support/block_catalog.dart';

const _signals = {'event', 'skip', 'timer'};

SignalPanel _panel(String name, String key, String signal, {bool hold = false, bool known = true}) => (
  id: name,
  name: name,
  config: known
      ? {
          'pages': [
            {
              'id': 'salon',
              'title': 'Salon',
              'buttons': [
                {
                  'key': key,
                  hold ? 'hold' : 'press': {'event': signal},
                },
              ],
            },
          ],
        }
      : null,
);

const Json _kino = {
  'name': 'Film',
  'enabled': true,
  'when': [
    {'event': 'kino'},
    {'time': '20:00'},
  ],
  'if': <Object>[],
  'then': [
    {'event': 'rolety w dół'},
    {'log': 'film'},
  ],
};

void main() {
  setUpAll(loadShotFonts);

  Future<BlockEditorScreenState> open(WidgetTester t, EditorBench b, {bool scene = false}) async {
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(b.hub.dispose);
    await t.pumpWidget(scene ? b.sceneApp() : b.app());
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

  Future<void> pick(WidgetTester t, String text) async {
    await t.tap(find.text(text).last);
    await t.pumpAndSettle();
  }

  /// Dotyka pola z nazwą sygnału w bloku [b].
  Future<void> field(WidgetTester t, BlockEditorScreenState s, Block b) async {
    final at = s.scene.fields.firstWhere((f) => f.ref.block == b.id && f.ref.kind == FieldKind.signal).rect.center;
    await t.tapAt(t.getTopLeft(find.byKey(const Key('blockCanvas'))) + at);
    await t.pumpAndSettle();
  }

  String? note(BlockEditorScreenState s) {
    final w = s.doc.stacks.first.when.first, by = s.textForTest.event(w).whereType<NoteToken>();
    return by.firstOrNull?.text;
  }

  test('sygnał ze `stop` i sygnał w warunku zostają nieznane, puste nazwy zatrzymują zapis', () {
    RuleDoc doc(Json when, Json then) => RuleDoc.of(Automation(id: 'r', name: 'R', when: [when], then: [then]));
    expect(doc({'event': 'a'}, {'event': 'b'}).hasUnknown, isFalse);
    expect(doc({'event': 'a'}, {'event': 'b', 'stop': true}).hasUnknown, isTrue);
    expect(doc({'event': 5}, {'log': 'x'}).hasUnknown, isTrue);
    final cond = RuleDoc.of(
      const Automation(
        id: 'r',
        name: 'R',
        when: [
          {'event': 'a'},
        ],
        conditions: [
          {'event': 'a'},
        ],
        then: [
          {'log': 'x'},
        ],
      ),
    );
    expect(cond.hasUnknown, isTrue);
    expect(
      [
        for (final p in doc({'event': ''}, {'event': ''}).problems(features: _signals)) p.text,
      ],
      ['Wybierz sygnał w „Kiedy”.', 'Wybierz sygnał.'],
    );
    expect([
      for (final p in doc({'event': 'a'}, {'event': 'b'}).problems()) p.text,
    ], everyElement('Ten hub nie zna jeszcze sygnałów. Zaktualizuj hub.'));
  });

  test('półka: tylko gdy hub ma `event`; scena bez huba nie wyśle sygnału', () {
    List<Json> signals(List<ShelfGroup> groups) => [
      for (final g in groups)
        for (final i in g.items)
          if (i.block case EventBlock(:final json) || LeafStep(:final json) when json.containsKey('event')) json,
    ];
    final on = shelfGroups(testCatalog(), features: _signals), off = shelfGroups(testCatalog());
    expect(signals(on), [
      {'event': ''},
      {'event': ''},
    ]);
    expect(on.map((g) => g.name), contains('Sceny i sygnały'));
    expect(signals(off), isEmpty);
    expect(off.map((g) => g.name), contains('Sceny'));
    expect(signals(shelfGroups(testCatalog(), features: _signals, scene: true)), hasLength(1));
    final phone = shelfGroups(testCatalog(), features: _signals, scene: true, hub: false);
    expect(signals(phone), isEmpty);
    expect(phone.last.name, 'Sceny');
  });

  test('krok: kolor scen i megafon', () {
    final s = LeafStep({'event': 'kino'});
    expect(stepColor(s), BlockColor.scene);
    expect(stepIcon(s), Icons.campaign);
    expect(stepIcon(LeafStep({'scene': 'x'})), isNot(Icons.campaign));
  });

  testWidgets('dopisek: kto wysyła, na bieżąco z klawiszami i z tą samą automatyką', (t) async {
    final b = EditorBench(initial: _kino, blocks: _signals);
    final s = await open(t, b);
    expect(note(s), 'żaden klawisz go nie wysyła');
    b.panels = [_panel('Panel hol', 'L1', 'noc'), _panel('Panel salon', 'R2', 'kino', known: false)];
    s.selectForTest(s.doc.stacks.first.hat);
    await t.pumpAndSettle();
    expect(note(s), isNull, reason: 'nie wiadomo, co jest na drugim panelu');
    b.panels = [_panel('Panel salon', 'R2', 'kino')];
    s.selectForTest(s.doc.stacks.first.hat);
    await t.pumpAndSettle();
    expect(note(s), 'Panel salon, R2, krótko');
    // Drugi stos tej samej automatyki też wysyła, własny krok nie uruchamia własnej reguły.
    s.addFromShelf(ShelfItem(LeafStep({'event': 'kino'})));
    await t.pumpAndSettle();
    expect(note(s), 'Panel salon, R2, krótko');
  });

  testWidgets('długi dopisek ma najwyżej dwa wiersze i nie rozpycha bloku', (t) async {
    final b = EditorBench(initial: _kino, blocks: _signals)..panels = [_panel('Hol', 'L1', 'kino', known: false)];
    final s = await open(t, b);
    Size hat() => s.scene.bodies.firstWhere((x) => x.id == s.doc.stacks.first.hat).rect.size;
    final plain = hat();
    expect(note(s), isNull);
    b.panels = [
      for (final k in ['L3', 'L4', 'R1']) _panel('Panel w sypialni na poddaszu', k, 'kino', hold: true),
    ];
    s.selectForTest(s.doc.stacks.first.hat);
    await t.pumpAndSettle();
    expect(note(s), 'Panel w sypialni na poddaszu, L3, przytrzymanie i 2 inne');
    expect(hat().width, plain.width);
    expect(hat().height - plain.height, inInclusiveRange(30, 45), reason: 'dwa wiersze');
    expect(t.takeException(), isNull);
  });

  testWidgets('wybór: lista z dopiskami, zaznaczona nazwa, zapis w regule', (t) async {
    final b = EditorBench(
      initial: _kino,
      blocks: _signals,
      others: [
        const Automation(
          id: 'noc',
          name: 'Dobranoc',
          when: [
            {'event': 'noc'},
          ],
          then: [
            {'log': 'x'},
          ],
        ),
      ],
    )..panels = [_panel('Panel salon', 'R2', 'kino')];
    final s = await open(t, b);
    final d = s.doc.stacks.first;
    await field(t, s, d.when.first);
    expect(find.text('Panel salon, R2, krótko'), findsOneWidget);
    expect(find.text('Nowy sygnał…'), findsOneWidget);
    await pick(t, 'noc');
    expect(s.doc.stacks.first.when.first.json, {'event': 'noc'});
    // Przy wysyłaniu lista mówi, kto słucha.
    await field(t, s, s.doc.stacks.first.then.first);
    expect(find.text('słuchają 2 automatyki'), findsOneWidget, reason: 'ta automatyka i „Dobranoc”');
    await pick(t, 'kino');
    expect(s.doc.stacks.first.then.first.toJson(), {'event': 'kino'});
  });

  testWidgets('nowy sygnał: bez odstępów, do 32 bajtów, podpowiada istniejącą nazwę', (t) async {
    final s = await open(t, EditorBench(initial: _kino, blocks: _signals));
    final step = s.doc.stacks.first.then.first;
    Future<void> type(String v) async {
      await t.enterText(find.byKey(const Key('signalName')), v);
      await t.pumpAndSettle();
    }

    bool canAdd() => t.widget<TextButton>(find.byKey(const Key('signalAdd'))).onPressed != null;

    await field(t, s, step);
    await pick(t, 'Nowy sygnał…');
    expect(canAdd(), isFalse);
    await type('ż' * 17);
    expect(canAdd(), isFalse);
    expect(find.textContaining('polskie litery'), findsOneWidget);
    await type(' KINO ');
    expect(find.textContaining('Jest już sygnał „kino”'), findsOneWidget);
    await tap(t, 'signalSame');
    expect(s.doc.stacks.first.then.first.toJson(), {'event': 'kino'});

    await field(t, s, step);
    await pick(t, 'Nowy sygnał…');
    await type('  światło w holu ');
    await tap(t, 'signalAdd');
    expect(s.doc.stacks.first.then.first.toJson(), {'event': 'światło w holu'});
  });

  testWidgets('nowa reguła z gotowym „Kiedy”: bez zmian wychodzi bez pytania, z krokiem się zapisuje', (t) async {
    final b = EditorBench(blocks: _signals, start: const {'event': 'kino'});
    var s = await open(t, b);
    expect(s.doc.stacks.single.when.single.json, {'event': 'kino'});
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(find.byType(BlockEditorScreen), findsNothing);
    expect(await b.drafts.load(), isEmpty);

    await t.tap(find.text('otwórz'));
    await t.pumpAndSettle();
    s = t.state(find.byType(BlockEditorScreen));
    s.addFromShelf(ShelfItem(LeafStep({'log': 'x'})));
    await t.pumpAndSettle();
    await tap(t, 'blockSave');
    await t.enterText(find.byKey(const Key('blockName')), 'Film');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(b.rules.saved.single.when, [
      {'event': 'kino'},
    ]);
  });

  testWidgets('scena: wysyła sygnał, bez „Kiedy”', (t) async {
    final b = EditorBench(blocks: _signals);
    final s = await open(t, b, scene: true);
    await tap(t, 'blockGroup-scene');
    expect(find.text('Sceny i sygnały'), findsOneWidget);
    await tap(t, 'shelf-1');
    await field(t, s, s.doc.stacks.single.then.single);
    await t.enterText(find.byKey(const Key('signalName')), 'noc');
    await t.pumpAndSettle();
    await tap(t, 'signalAdd');
    expect(s.doc.stacks.single.then.single.toJson(), {'event': 'noc'});
  });

  group('formularz obok puzli', () {
    testWidgets('reguła: opisuje sygnały i zapisuje je bez zmian', (t) async {
      t.view.physicalSize = const Size(400, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final b = EditorBench();
      addTearDown(b.hub.dispose);
      final rule = <String, dynamic>{
        ..._kino,
        'then': [
          {'event': 'rolety w dół'},
          {
            'skip': {'event': 'cisza'},
          },
          {
            'if': [
              {'sun': 'night'},
            ],
            'then': [
              {'event': 'noc'},
            ],
          },
        ],
      };
      b.rules.saved.add(Automation.fromJson('film', rule));
      await t.pumpWidget(b.list());
      await t.pumpAndSettle();
      expect(find.textContaining('po sygnale „kino” · o 20:00 · → wyślij sygnał „rolety w dół”'), findsOneWidget);
      await t.tap(find.byType(PopupMenuButton<String>).last);
      await t.pumpAndSettle();
      await pick(t, 'Edytuj w formularzu');
      expect(find.byType(AutomationEditorScreen), findsOneWidget);
      expect(find.text('po sygnale „kino”'), findsOneWidget);
      expect(find.text('wyślij sygnał „rolety w dół”'), findsOneWidget);
      expect(find.text('pominięte: wyślij sygnał „cisza”'), findsOneWidget);
      await t.enterText(find.byKey(const Key('automationName')), 'Seans');
      await t.pumpAndSettle();
      await tap(t, 'automationSave');
      expect(b.rules.saved.last.toJson(), {...rule, 'name': 'Seans'});
    });

    testWidgets('w puzlach reguła z sygnałem nie ma „Edytuj w formularzu”', (t) async {
      await open(t, EditorBench(initial: _kino, blocks: _signals, openForm: (_, _) async => null));
      await tap(t, 'blockMenu');
      expect(find.text('Zmień nazwę'), findsOneWidget);
      expect(find.text('Edytuj w formularzu'), findsNothing);
    });

    testWidgets('scena: zapis z formularza nie rusza sygnału', (t) async {
      t.view.physicalSize = const Size(400, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final b = EditorBench();
      addTearDown(b.hub.dispose);
      const scene = <String, dynamic>{
        'name': 'Dobranoc',
        'actions': [
          {'event': 'noc'},
          {
            'skip': {'event': 'kino'},
          },
        ],
      };
      await b.scenes.save(b.hub.homeId, Scene.fromJson('noc', scene));
      b.hub.start();
      await t.pumpWidget(b.sceneList());
      await t.pumpAndSettle();
      await tap(t, 'sceneMenu-noc');
      await pick(t, 'Edytuj w formularzu');
      expect(find.text('wyślij sygnał „noc” (wykonuje hub)'), findsOneWidget);
      await tap(t, 'sceneSave');
      expect(b.hub.scenes.single.toJson(), scene);
    });
  });
}
