// Wybór urządzenia w puzlach: najpierw urządzenia, potem to, co ma wybrane.

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_catalog.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/blocks/block_model.dart';
import 'package:homeautomation/blocks/block_places.dart';
import 'package:homeautomation/blocks/block_shelf.dart';
import 'package:homeautomation/blocks/block_text.dart';
import 'package:homeautomation/data/room_store.dart';
import 'package:homeautomation/models/describe.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/home.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../support/block_catalog.dart';

final _rooms = {
  for (final r in bigHomeRooms)
    for (final d in r.devices) d: r.name,
};

Finder _key(String k) => find.byKey(Key(k));

ListTile _tile(WidgetTester t, String key) => t.widget(_key(key));

String? _note(WidgetTester t, String key) => (_tile(t, key).subtitle as Text?)?.data;

Future<void> _tap(WidgetTester t, String key) async {
  await t.ensureVisible(_key(key));
  await t.pumpAndSettle();
  await t.tap(_key(key));
  await t.pumpAndSettle();
}

void _size(WidgetTester t, Size size, [double text = 1]) {
  t.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  t.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(() {
    t.view.reset();
    t.platformDispatcher.clearAllTestValues();
  });
}

void main() {
  setUpAll(loadShotFonts);

  /// Otwiera listę; wynik trafia do zwróconej tablicy (null = anulowano).
  Future<List<String?>> open(
    WidgetTester t, {
    BlockCatalog? catalog,
    List<CatalogPoint> Function(BlockCatalog)? points,
    String? device,
    String? point,
    bool browse = false,
    Size size = const Size(390, 844),
    double text = 1,
  }) async {
    _size(t, size, text);
    final c = catalog ?? bigCatalog(), out = <String?>[];
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final p = await pickPlace(
                context,
                'Urządzenie',
                c,
                points?.call(c) ?? c.outputs,
                device: device,
                point: point,
                browse: browse,
                rooms: _rooms,
              );
              out.add(p == null ? null : '${p.device.id}/${p.point.key}');
            },
            child: const Text('otwórz'),
          ),
        ),
      ),
    );
    await t.tap(find.text('otwórz'));
    await t.pumpAndSettle();
    return out;
  }

  testWidgets('jeden wiersz na urządzenie, po dotknięciu tylko jego czynności, bez nazwy w każdym wierszu', (t) async {
    final out = await open(t);
    expect(find.text('Aura Radio'), findsOneWidget);
    expect(find.text('Ekran'), findsNothing);
    expect(_note(t, 'place-zegar-aa11'), 'Sypialnia', reason: 'model taki sam jak nazwa się nie powtarza');
    expect((_tile(t, 'place-zegar-aa11').leading! as Icon).icon, isNotNull);
    await _tap(t, 'place-zegar-aa11');
    for (final name in ['Ekran', 'Zdjęcie', 'Pokaż, który to', 'Jasność', 'Strona']) {
      expect(find.text(name), findsOneWidget);
    }
    expect(find.textContaining('Aura Radio'), findsOneWidget, reason: 'nazwa tylko w nagłówku');
    expect(find.text('Światło w holu'), findsNothing);
    await _tap(t, 'place-zegar-aa11-photo');
    expect(out, ['zegar-aa11/photo']);
  });

  testWidgets('jedna możliwość: wybór od razu, a w podpisie widać, co to jest', (t) async {
    final out = await open(t);
    expect(_note(t, 'place-sonoff-salon'), 'Salon · Włącznik');
    await _tap(t, 'place-sonoff-salon');
    expect(out, ['sonoff-salon/on']);
    await t.pumpWidget(const SizedBox());

    final numbers = await open(t, points: (c) => c.numbers);
    expect(_note(t, 'place-termostat-dol'), 'Nastawa · Termostat');
    await _tap(t, 'place-termostat-dol');
    expect(numbers, ['termostat-dol/target']);
  });

  testWidgets('zmiana: lista na wybranym urządzeniu z zaznaczoną pozycją, powrót do wszystkich', (t) async {
    final out = await open(t, device: 'zegar-cc33', point: 'brightness');
    expect(_tile(t, 'place-zegar-cc33-brightness').selected, isTrue);
    expect(_tile(t, 'place-zegar-cc33-screen').selected, isFalse);
    await _tap(t, 'placeBack');
    expect(_tile(t, 'place-zegar-cc33').selected, isTrue);
    expect(_tile(t, 'place-zegar-bb22').selected, isFalse);
    await _tap(t, 'place-switch4-hol');
    await _tap(t, 'place-switch4-hol-on2');
    expect(out, ['switch4-hol/on2']);
  });

  testWidgets('zmiana: urządzenie z jedną możliwością i takie, którego już nie ma', (t) async {
    await open(t, device: 'sonoff-salon', point: 'on');
    expect(_tile(t, 'place-sonoff-salon').selected, isTrue);
    expect(_key('placeBack'), findsNothing);
    await t.pumpWidget(const SizedBox());

    await open(t, device: 'dawne-urzadzenie', point: 'on');
    expect(_key('place-zegar-aa11'), findsOneWidget);
    expect(t.widgetList<ListTile>(find.byType(ListTile)).where((x) => x.selected), isEmpty);
  });

  testWidgets('przycisk „wstecz” wraca do listy urządzeń, a potem zamyka', (t) async {
    final out = await open(t);
    await _tap(t, 'place-zegar-aa11');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(_key('place-zegar-bb22'), findsOneWidget);
    expect(out, isEmpty);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(out, [null]);
    await t.pumpWidget(const SizedBox());

    // Otwarte od razu na urządzeniu: „wstecz” zamyka.
    final change = await open(t, device: 'zegar-aa11', point: 'screen');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(change, [null]);
  });

  testWidgets('szukanie we wszystkich urządzeniach i czynnościach, wyniki pod urządzeniami', (t) async {
    final out = await open(t, device: 'zegar-aa11', point: 'screen');
    Future<void> search(String s) async {
      await t.enterText(_key('blockSearch'), s);
      await t.pumpAndSettle();
    }

    await search('ekran');
    for (final id in ['aa11', 'bb22', 'cc33']) {
      expect(_key('place-zegar-$id'), findsOneWidget);
      expect(_key('place-zegar-$id-screen'), findsOneWidget);
      expect(_key('place-zegar-$id-photo'), findsNothing);
      expect(t.getTopLeft(_key('place-zegar-$id')).dy, lessThan(t.getTopLeft(_key('place-zegar-$id-screen')).dy));
    }
    expect(_key('place-switch4-hol'), findsNothing);

    await search('solo salon jasność');
    expect(find.byType(ListTile), findsNWidgets(2));
    await search('przedpokój');
    expect(_key('place-switch4-hol-on1'), findsOneWidget);
    expect(_key('place-switch4-hol-on2'), findsOneWidget);
    await search('lampa');
    expect(find.byType(ListTile), findsOneWidget, reason: 'jedna możliwość nie potrzebuje nagłówka');
    await search('nie ma takiego');
    expect(find.text('Nic nie pasuje.'), findsOneWidget);
    await t.tap(find.byTooltip('Wyczyść'));
    await t.pumpAndSettle();
    expect(_key('placeBack'), findsOneWidget, reason: 'po wyczyszczeniu to samo miejsce co przedtem');

    await search('kinkiet');
    await _tap(t, 'place-switch4-hol-on2');
    expect(out, ['switch4-hol/on2']);
  });

  testWidgets('dotknięte urządzenie w wynikach pokazuje wszystkie swoje czynności', (t) async {
    await open(t);
    await t.enterText(_key('blockSearch'), 'zdjęcie');
    await t.pumpAndSettle();
    await _tap(t, 'place-zegar-bb22');
    expect(find.text('Jasność'), findsOneWidget);
    expect(t.widget<TextField>(_key('blockSearch')).controller!.text, isEmpty);
  });

  testWidgets('krótka lista bez szukania, pusta z wyjaśnieniem', (t) async {
    await open(t, catalog: testCatalog(), points: (c) => c.inputs);
    expect(_key('blockSearch'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await open(t, points: (_) => const []);
    expect(find.text('Nie ma tu jeszcze niczego do wyboru.'), findsOneWidget);
  });

  test('podpisy rozróżniają urządzenia o tej samej nazwie', () {
    CatalogDevice d(String id, String name, String model) =>
        CatalogDevice(id: id, name: name, type: DeviceType.clock, typeLabel: model);
    expect(
      deviceCaptions(
        [
          d('zegar-1', 'Zegar', 'Aura Duet'),
          d('zegar-2', 'Zegar', 'Aura Solo'),
          d('zegar-3', 'Lampka', 'Zegar'),
          d('zegar-4', 'lampka ', 'Zegar'),
          d('a-5', 'Radio', 'Radio'),
          d('b-5', 'Radio', 'Radio'),
          d('zegar-6', 'Radio', 'Radio'),
        ],
        const {'zegar-1': 'Salon', 'zegar-6': 'Kuchnia'},
      ),
      {
        'zegar-1': 'Salon · Aura Duet',
        'zegar-2': 'Aura Solo',
        'zegar-3': 'Zegar · nr 3',
        'zegar-4': 'Zegar · nr 4',
        'a-5': 'nr a-5',
        'b-5': 'nr b-5',
        'zegar-6': 'Kuchnia',
      },
    );
  });

  // Długie nazwy, wiele punktów i duże litery: nic nie wychodzi poza ekran, a zaznaczone jest widoczne.
  final long = BlockCatalog(
    devices: [
      for (var i = 0; i < 25; i++)
        CatalogDevice(
          id: 'urzadzenie-$i',
          name: 'Bardzo długa nazwa urządzenia przy schodach na poddasze numer $i',
          type: DeviceType.onOff,
          typeLabel: 'Przełącznik wielokanałowy z pomiarem energii',
          points: [
            for (var k = 1; k <= (i == 3 ? 1 : 20); k++)
              DataPoint(
                key: 'on$k',
                name: k < 3 ? 'Ta sama nazwa' : 'Oświetlenie korytarza i klatki schodowej, obwód $k',
                kind: PointKind.switchKind,
                access: AccessLevel.control,
              ),
          ],
        ),
    ],
  );
  for (final (name, size, text) in [
    ('telefon', const Size(390, 844), 1.0),
    ('telefon, duże litery', const Size(320, 568), 2.0),
    ('okno', const Size(1360, 800), 1.0),
    ('niskie okno, duże litery', const Size(900, 480), 2.0),
  ]) {
    testWidgets('długie nazwy i listy: $name', (t) async {
      await open(t, catalog: long, device: 'urzadzenie-20', point: 'on18', size: size, text: text);
      expect(_key('place-urzadzenie-20-on18').hitTestable(), findsOneWidget);
      expect(_note(t, 'place-urzadzenie-20-on1'), 'on1');
      expect(_note(t, 'place-urzadzenie-20-on18'), isNull);
      await _tap(t, 'placeBack');
      expect(_key('place-urzadzenie-20').hitTestable(), findsOneWidget);
      await t.enterText(_key('blockSearch'), 'schodowej 7');
      await t.pumpAndSettle();
      expect(find.byType(ListTile), findsWidgets);
      expect(t.takeException(), isNull);
      // Klawiatura telefonu nad otwartym urządzeniem.
      if (size.width < 600) {
        t.view.viewInsets = FakeViewPadding(bottom: size.height * 0.4);
        await t.pumpAndSettle();
        await t.enterText(_key('blockSearch'), '');
        await t.pumpAndSettle();
        // Wiersz bywa wyższy niż lista, więc dotykamy jego początku.
        await t.ensureVisible(_key('place-urzadzenie-0'));
        await t.pumpAndSettle();
        await t.tapAt(t.getTopLeft(_key('place-urzadzenie-0')) + const Offset(80, 20));
        await t.pumpAndSettle();
        expect(_key('placeBack').hitTestable(), findsOneWidget);
        expect(t.takeException(), isNull);
      }
    });
  }

  group('w edytorze', () {
    setUp(() async {
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      await LocalRoomStore().saveAll(bigHomeRooms);
    });
    tearDown(() => SharedPreferencesAsyncPlatform.instance = null);

    Future<BlockEditorScreenState> editor(WidgetTester t, Json? rule, {Set<String> blocks = const {}}) async {
      _size(t, const Size(400, 860));
      final b = EditorBench(initial: rule, blocks: blocks, catalog: bigCatalog());
      addTearDown(b.hub.dispose);
      await t.pumpWidget(b.app());
      await t.tap(find.text('otwórz'));
      await t.pumpAndSettle();
      return t.state(find.byType(BlockEditorScreen));
    }

    Future<void> edit(WidgetTester t, BlockEditorScreenState s, Block b) async {
      unawaited(s.editField((block: b.id, kind: FieldKind.place)));
      await t.pumpAndSettle();
    }

    Json json(BlockEditorScreenState s) => s.doc.stacks.first.toAutomation(id: 'regula').toJson();

    const rule = <String, dynamic>{
      'name': 'Dobranoc',
      'enabled': true,
      'when': [
        {'device': 'switch4-hol', 'input': 'in1', 'press': 'double'},
      ],
      'if': [
        {'device': 'ble-salon', 'point': 'hum', 'gt': 40},
        {'device': 'switch4-hol', 'point': 'on2', 'eq': true},
      ],
      'then': [
        {
          'device': 'zegar-bb22',
          'set': {'screen': false},
        },
      ],
    };

    testWidgets('„Kiedy”, warunki, pomiar i czynność otwierają się na swoim urządzeniu; bez zmiany reguła ta sama', (
      t,
    ) async {
      final s = await editor(t, rule);
      final before = json(s);
      final doc = s.doc.stacks.first, blocks = doc.blocks.toList();
      final places = {
        doc.when.single: 'place-switch4-hol-in1',
        blocks.whereType<ValueBlock>().single: 'place-ble-salon-hum',
        blocks.whereType<LeafCond>().single: 'place-switch4-hol-on2',
        blocks.whereType<LeafStep>().single: 'place-zegar-bb22-screen',
      };
      for (final MapEntry(key: block, value: tile) in places.entries) {
        await edit(t, s, block);
        expect(_tile(t, tile).selected, isTrue, reason: tile);
        await _tap(t, tile);
      }
      expect(json(s), before);
    });

    testWidgets('pokój i model rozróżniają zegary, wybór zmienia tylko urządzenie i pole', (t) async {
      final s = await editor(t, rule);
      await edit(t, s, s.doc.stacks.first.blocks.whereType<LeafStep>().single);
      await _tap(t, 'placeBack');
      expect(_note(t, 'place-zegar-bb22'), 'Salon · Aura Duet');
      expect(_note(t, 'place-zegar-cc33'), 'Salon · Aura Solo');
      await _tap(t, 'place-zegar-cc33');
      await _tap(t, 'place-zegar-cc33-screen');
      expect(json(s)['then'], [
        {
          'device': 'zegar-cc33',
          'set': {'screen': false},
        },
      ]);
    });

    testWidgets('blok z półki zaczyna od wszystkich urządzeń, a po wyborze od wybranego', (t) async {
      final s = await editor(t, null);
      s.addFromShelf(
        ShelfItem(
          LeafStep({
            'device': 'zegar-aa11',
            'set': {'screen': true},
          }),
        ),
      );
      await t.pumpAndSettle();
      LeafStep step() => s.doc.stacks.first.then.single as LeafStep;
      await edit(t, s, step());
      expect(_key('placeBack'), findsNothing);
      await _tap(t, 'place-switch4-hol');
      await _tap(t, 'place-switch4-hol-on2');
      expect(step().json['device'], 'switch4-hol');
      await edit(t, s, step());
      expect(_tile(t, 'place-switch4-hol-on2').selected, isTrue);
    });

    testWidgets('drugi pomiar w porównaniu wybiera się z tej samej listy', (t) async {
      final s = await editor(t, rule, blocks: const {'cmpPoint'});
      final cmp = s.doc.stacks.first.blocks.whereType<CmpCond>().single;
      unawaited(s.editField((block: cmp.id, kind: FieldKind.number)));
      await t.pumpAndSettle();
      await _tap(t, 'blockOther');
      expect(find.text('Z czym porównać'), findsOneWidget);
      await _tap(t, 'place-zegar-cc33');
      await _tap(t, 'place-zegar-cc33-hum');
      expect(((json(s)['if'] as List).first as Map)['gt'], {'device': 'zegar-cc33', 'point': 'hum'});
    });

    testWidgets('zegar do dymka: podpisy rozróżniają zegary o tej samej nazwie', (t) async {
      final s = await editor(t, {
        ...rule,
        'then': [
          {
            'device': 'zegar-bb22',
            'set': {
              'bubble': {'text': 'Obiad!'},
            },
          },
        ],
      });
      await edit(t, s, s.doc.stacks.first.blocks.whereType<LeafStep>().single);
      expect(find.text('Salon · Aura Duet'), findsOneWidget);
      expect(find.text('Salon · Aura Solo'), findsOneWidget);
    });
  });
}
