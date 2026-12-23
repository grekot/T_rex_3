// Panel z przyciskami `panel` (SmartTermostatOLED docs/PANEL-PRZYCISKI-WF43.md pkt 5.4-5.6): Config ze wspólnego
// przykładu (test/fixtures/panel-config-przyklad.json = docs/panel-config-przyklad.json w repozytorium firmware -
// ten sam plik sprawdzają testy firmware 0.2 i huba 0.3.60) czytany i zapisany bez zmian, tryby akcji, limity, ekrany:
// strony i ustawienia, strona z przodem panelu, klawisz, wybór akcji z urządzeń huba i scen.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/blocks/block_model.dart' show LeafStep;
import 'package:homeautomation/blocks/block_shelf.dart' show ShelfItem;
import 'package:homeautomation/controllers/device_hub.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/data/connection_manager.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/scene_store.dart';
import 'package:homeautomation/data/thermostat_connection.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/panel.dart';
import 'package:homeautomation/models/scene.dart';
import 'package:homeautomation/models/set_values.dart';
import 'package:homeautomation/ui/app_icons.dart';
import 'package:homeautomation/ui/panel_pages.dart';
import 'package:homeautomation/ui/panel_tile.dart';

import 'support/block_catalog.dart' show loadShotFonts, saveShot, shotKey, testServices;
import 'support/memory_cloud_store.dart';

final _example = File('test/fixtures/panel-config-przyklad.json').readAsStringSync();
Json get _exampleJson => (jsonDecode(_example) as Map).cast<String, dynamic>();

/// docs/panel-config-sygnaly-przyklad.json z repozytorium firmware (hub 0.3.64, panel 0.3).
final _signals = File('test/fixtures/panel-config-sygnaly-przyklad.json').readAsStringSync();
Json get _signalsJson => (jsonDecode(_signals) as Map).cast<String, dynamic>();

class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredDevice>> watch() => const Stream.empty();
}

/// Połączenie w pamięci: Set scalany z Config jak w panelu (`pages` w całości), błędy z [apply].
class _Conn implements DeviceConnection<Json, Json> {
  _Conn(this.deviceId, this.stateJson, this.configJson, {this.describe, this.apply});

  @override
  final String deviceId;
  Json stateJson;
  Json configJson;
  final Json? describe;
  final Map<String, String> Function(Json values)? apply;

  /// Błędy, którymi odpowie na każdy Set.
  Map<String, String>? refuse;
  final sent = <Json>[];
  final _states = StreamController<Json>.broadcast();

  /// Nowe pola State.
  void push(Json values) => _states.add(stateJson = {...stateJson, ...values});
  final _configs = StreamController<Json>.broadcast();

  @override
  Json get state => stateJson;
  @override
  Json get config => configJson;
  @override
  ConnectionKind get kind => ConnectionKind.cloud;
  @override
  String get routeDescription => 'chmura';
  @override
  LinkStatus get status => LinkStatus.online;
  @override
  Stream<Json> get states => _states.stream;
  @override
  Stream<Json> get configs => _configs.stream;
  @override
  Stream<LinkStatus> get statuses => const Stream.empty();
  @override
  Future<void> open() async {}
  @override
  Future<Json?> describeJson() async => describe;
  @override
  Future<SetResult> sendSet(Json values) async {
    sent.add(values);
    final errors = refuse ?? apply?.call(values) ?? const {};
    if (errors.isEmpty) {
      configJson = {...configJson, ...values};
      _configs.add(configJson);
    }
    return SetResult(ok: errors.isEmpty, errors: errors);
  }

  @override
  Future<void> close() async {}
}

class _Manager extends ConnectionManager {
  _Manager(this.conns, DeviceStore store) : super(store: store, discovery: _NoDiscovery());

  final Map<String, _Conn> conns;

  @override
  Future<DeviceConnection<S, C>> connectWith<S, C>(
    PairedDevice device,
    DeviceCodec<S, C> codec, {
    void Function(String step)? onStep,
  }) async => conns[device.id]! as DeviceConnection<S, C>;
}

class _Scenes implements SceneStore {
  _Scenes(this.items);

  final List<Scene> items;

  @override
  Stream<List<Scene>> watch(String homeId) => Stream.value(items);
  @override
  Future<int?> save(String homeId, Scene scene) async => null;
  @override
  Future<void> remove(String homeId, String sceneId) async {}
}

/// Dom: hub, panel i urządzenia z przykładu pod hubem, termostat poza hubem (nie do wyboru).
/// [signals] - panel 0.3: sygnały i wybór wyglądu; [hubSignals] - hub 0.3.64.
Future<(DeviceHub, Map<String, _Conn>)> _home({
  Json? panelConfig,
  Map<String, String> Function(Json)? apply,
  bool signals = false,
  bool hubSignals = true,
  String? look,
}) async {
  final store = MemoryDeviceStore();
  await store.saveDevice(const PairedDevice(id: 'hub1', name: 'Hub', type: DeviceType.hub));
  await store.saveDevice(
    const PairedDevice(id: 'panel-a1b2c3', name: 'Panel przedpokój', type: DeviceType.panel, via: 'hub1'),
  );
  await store.saveDevice(
    const PairedDevice(id: 'sonoff-a1b2c3', name: 'Sonoff salon', type: DeviceType.unknown, via: 'hub1'),
  );
  await store.saveDevice(
    const PairedDevice(id: 'zegar-a32af8', name: 'Aura Radio', type: DeviceType.clock, via: 'hub1'),
  );
  await store.saveDevice(
    const PairedDevice(id: 'ble-a4c138000001', name: 'Salon czujnik', type: DeviceType.sensor, via: 'hub1'),
  );
  await store.saveDevice(const PairedDevice(id: 'termostat-5e6f70', name: 'Termostat', type: DeviceType.thermostat));
  final conns = <String, _Conn>{
    'hub1': _Conn(
      'hub1',
      {
        'id': 'hub1',
        if (hubSignals) 'blocks': ['skip', 'event'],
      },
      {'name': 'Hub'},
    ),
    'panel-a1b2c3': _Conn(
      'panel-a1b2c3',
      {'id': 'panel-a1b2c3', 'page': 'salon', 'look': ?look},
      {'name': 'Panel przedpokój', ...?panelConfig},
      apply: apply,
      describe: {
        'type': 'panel',
        if (signals) 'keyActions': ['set', 'scene', 'event'],
        'points': [
          if (signals)
            {
              'key': 'look',
              'name': 'Wygląd',
              'kind': 'select',
              'options': ['keys', 'oled', 'neon'],
              'access': 'control',
            },
        ],
      },
    ),
    'sonoff-a1b2c3': _Conn(
      'sonoff-a1b2c3',
      {'on1': true, 'on2': false, 'power': 41.0},
      {'name': 'Sonoff salon'},
      describe: {
        'type': 'switch',
        'points': [
          {'key': 'on1', 'name': 'Sufit', 'kind': 'switch', 'access': 'control'},
          {'key': 'on2', 'name': 'Lampa', 'kind': 'switch', 'access': 'control'},
          {'key': 'power', 'name': 'Moc', 'kind': 'sensor', 'unit': 'W', 'decimals': 0},
        ],
      },
    ),
    'zegar-a32af8': _Conn(
      'zegar-a32af8',
      {'radioOn': true, 'radioVol': 30, 'radioStation': 'Radio 357'},
      {'name': 'Aura Radio'},
      describe: {
        'type': 'clock',
        'points': [
          {'key': 'radioOn', 'name': 'Radio', 'kind': 'switch', 'access': 'control'},
          {
            'key': 'radioVol',
            'name': 'Głośność',
            'kind': 'setpoint',
            'unit': '%',
            'min': 0,
            'max': 100,
            'step': 5,
            'access': 'control',
          },
          {
            'key': 'radioStation',
            'name': 'Stacja',
            'kind': 'select',
            'options': ['Radio 357', 'Nowy Świat'],
            'access': 'control',
          },
          {'key': 'temp', 'name': 'Temperatura', 'kind': 'sensor', 'unit': '°C', 'decimals': 1},
        ],
      },
    ),
    'ble-a4c138000001': _Conn(
      'ble-a4c138000001',
      {'temp': 21.4},
      {'name': 'Salon czujnik'},
      describe: {
        'type': 'sensor',
        'points': [
          {'key': 'temp', 'name': 'Temperatura', 'kind': 'sensor', 'unit': '°C', 'decimals': 1},
        ],
      },
    ),
    'termostat-5e6f70': _Conn('termostat-5e6f70', {'temp': 21.0}, {'name': 'Termostat'}),
  };
  final hub = DeviceHub(
    store: store,
    manager: _Manager(conns, store),
    cloud: NoCloudAccess(),
    sceneStore: _Scenes(const [Scene(id: 'film', name: 'Film'), Scene(id: 'parter-wyl', name: 'Wyłącz parter')]),
  );
  hub.start();
  await hub.load();
  return (hub, conns);
}

Widget _app(Widget home) => MaterialApp(home: home);

/// Wysoki ekran: cała sekcja panelu widoczna bez przewijania.
void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

void main() {
  group('Config ze wspólnego przykładu', () {
    test('odczyt i zapis bez zmian: te same pola i kolejność (firmware 0.2, hub 0.3.60)', () {
      final cfg = PanelConfig.fromJson(_exampleJson);
      expect(jsonEncode(cfg.toJson()), jsonEncode(_exampleJson));
      // `pages` w Secie: tablica jak w przykładzie (panel przyjmuje ją w całości)
      expect(jsonEncode(cfg.pagesJson()), jsonEncode(_exampleJson['pages']));
      expect(panelPagesProblems(cfg.pages), isEmpty);
    });

    test('strony, klawisze i punkty stanu jak liczy firmware', () {
      final cfg = PanelConfig.fromJson(_exampleJson);
      expect([for (final p in cfg.pages) p.id], ['salon', 'kuchnia', 'pusta']);
      expect(cfg.homeIndex, 0);
      final salon = cfg.pages.first;
      expect(salon.usedCount, 7);
      expect(salon.button('L4'), isNull);
      expect(salon.button('L1')!.statePoint, const PanelPoint('sonoff-a1b2c3', 'on1'));
      expect(salon.button('R1')!.statePoint, const PanelPoint('zegar-a32af8', 'radioOn'));
      expect(salon.button('R2')!.statePoint, const PanelPoint('zegar-a32af8', 'radioOn'));
      expect(salon.button('R3')!.statePoint, isNull);
      expect(salon.button('R4')!.statePoint, const PanelPoint('sonoff-tv0001', 'on1'));
      expect(salon.button('R4')!.press!.mode, PanelMode.toggle);
      expect(salon.button('L2')!.press!.mode, PanelMode.on);
      expect(salon.button('L2')!.hold!.mode, PanelMode.off);
      expect(salon.button('R1')!.hold!.mode, PanelMode.next);
      expect(salon.button('R2')!.press!.mode, PanelMode.up);
      expect(salon.button('R2')!.press!.step, 5);
      final k = cfg.pages[1].button('L1')!;
      expect(k.hold!.mode, PanelMode.down);
      expect(k.hold!.step, 0.5);
      expect(k.value, const PanelPoint('termostat-5e6f70', 'target', unit: '°C', decimals: 1));
    });

    test('ikony z przykładu są w katalogu aplikacji albo w dodatkowych ikonach panelu', () {
      final cfg = PanelConfig.fromJson(_exampleJson);
      for (final p in cfg.pages) {
        for (final b in p.buttons) {
          for (final i in [?b.icon, ?b.holdIcon]) {
            expect(panelIcon(i), isNotNull, reason: '${p.id}.${b.key}: $i');
          }
        }
      }
      // dodatkowe ikony panelu nie dublują katalogu aplikacji
      for (final i in panelExtraIcons) {
        expect(appIcon(i.key), isNull, reason: i.key);
      }
    });
  });

  group('ustawienia z nowszej wersji', () {
    /// Przykład z akcjami i polami, których ta wersja nie zna.
    Json newer() {
      final j = _exampleJson, page = (j['pages'] as List).first as Json;
      final buttons = (page['buttons'] as List).cast<Json>();
      buttons[0]['press'] = {'nowa': 'kino'};
      buttons[0]['kolor'] = 'zielony';
      buttons[1]['hold'] = {'event': 'cisza', 'raz': true};
      buttons[2]['press'] = 'nowy-zapis';
      buttons[3]['press'] = {'scene': 'film', 'opoznienie': 3};
      buttons.add({
        'key': 'P1',
        'press': {'nowa': 'gora'},
      });
      page['tlo'] = {'obraz': 'las'};
      return j;
    }

    test('odczyt i zapis nic nie gubią, także po zmianie innego klawisza i nazwy strony', () {
      final j = newer(), cfg = PanelConfig.fromJson(j);
      expect(cfg.pagesJson(), j['pages']);
      final page = cfg.pages.first;
      expect(page.button('L1')!.press!.isUnknown, isTrue);
      expect(page.button('L1')!.isEmpty, isFalse);

      final buttons = ((j['pages'] as List).first as Json)['buttons'] as List;
      final last = buttons.cast<Json>().lastWhere((b) => panelKeys.contains(b['key']));
      final key = last['key'] as String;
      last['press'] = {'scene': 'parter-wyl'};
      ((j['pages'] as List).first as Json)['title'] = 'Inna';
      final changed = page
          .withButton(key, page.button(key)!.copyWith(press: const PanelAction.scene('parter-wyl')))
          .copyWith(title: 'Inna');
      expect(changed.toJson(), (j['pages'] as List).first);
      expect(page.withButton('L1', null).button('L1'), isNull, reason: 'świadome wyczyszczenie');
      expect(PanelAction.fromJson(const <String, Object?>{}), isNull);
    });

    testWidgets('klawisz mówi, co to jest, i zostawia je bez zmian, dopóki nie wybiorę innej akcji', (tester) async {
      _tall(tester);
      final (hub, conns) = await _home(panelConfig: newer());
      final c = hub.controller('panel-a1b2c3')!;
      await tester.pumpWidget(_app(PanelPageScreen(controller: c, hub: hub, pageId: 'salon')));
      await tester.pumpAndSettle();
      expect(find.textContaining('akcja z nowszej wersji'), findsWidgets);
      Json l1() => ((conns['panel-a1b2c3']!.sent.last['pages'] as List).first['buttons'] as List).first as Json;
      Future<void> open() async {
        await tester.tap(find.byKey(const Key('panelKeyRow-L1')));
        await tester.pumpAndSettle();
        expect(find.text('Akcja z nowszej wersji'), findsOneWidget);
      }

      await open();
      await tester.tap(find.byKey(const Key('panelLabel')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Kino');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('panelKeySave')));
      await tester.pumpAndSettle();
      expect(
        [l1()['label'], l1()['press'], l1()['kolor']],
        [
          'Kino',
          {'nowa': 'kino'},
          'zielony',
        ],
      );

      await open();
      await tester.tap(find.byKey(const Key('panelPress')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scena'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('panelScene-film')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('panelActionPick')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('panelKeySave')));
      await tester.pumpAndSettle();
      expect(l1()['press'], {'scene': 'film'});
    });
  });

  test('wartości trybów i klawisz pusty / wyczyszczony', () {
    expect(PanelAction.valueFor(PanelMode.toggle), 'toggle');
    expect(PanelAction.valueFor(PanelMode.on), true);
    expect(PanelAction.valueFor(PanelMode.off), false);
    expect(PanelAction.valueFor(PanelMode.next), 'next');
    expect(PanelAction.valueFor(PanelMode.up, step: 5), '+5');
    expect(PanelAction.valueFor(PanelMode.down, step: 0.5), '-0.5');
    expect(PanelAction.valueFor(PanelMode.set, fixed: 21), 21);

    final b = PanelButton(
      key: 'L1',
      label: 'X',
      press: const PanelAction.scene('film'),
      holdIcon: 'vol',
      holdRepeat: true,
    );
    // przytrzymania brak - bez holdIcon / holdRepeat w JSON-ie
    expect(jsonEncode(b.toJson()), '{"key":"L1","label":"X","press":{"scene":"film"}}');
    const page = PanelPage(id: 'p', title: 'P');
    final p2 = page
        .withButton('R2', const PanelButton(key: 'R2', press: PanelAction.scene('film')))
        .withButton('L1', b);
    expect([for (final x in p2.buttons) x.key], ['L1', 'R2']);
    expect(p2.withButton('L1', null).buttons.map((x) => x.key), ['R2']);
  });

  test('limity: 6 stron, 6 kB, powtórzone id; id strony z nazwy', () {
    final many = [for (var i = 0; i < 7; i++) PanelPage(id: 'p$i', title: 'S$i')];
    expect(panelPagesProblems(many), hasLength(1));
    final big = PanelButton(key: 'L1', label: 'x' * 20, press: PanelAction.device('d' * 30, {'on1': 'toggle'}));
    final heavy = [
      for (var i = 0; i < 6; i++)
        PanelPage(
          id: 'p$i',
          title: 'Strona $i',
          buttons: [
            for (final k in panelKeys)
              PanelButton(
                key: k,
                label: big.label,
                press: big.press,
                hold: big.press,
                holdIcon: 'vol',
                show: PanelPoint('d' * 30, 'on1'),
                value: PanelPoint('d' * 30, 'power', unit: 'W', decimals: 0),
              ),
          ],
        ),
    ];
    expect(panelPagesProblems(heavy).single, contains('6144'));
    expect(panelPagesProblems(const [PanelPage(id: 'a', title: 'A'), PanelPage(id: 'a', title: 'B')]), hasLength(1));
    expect(panelPageId('Łazienka górą', const []), 'lazienka-gora');
    expect(panelPageId('Salon', const ['salon']), 'salon-2');
    expect(panelPageId('!!!', const []), 'strona');
  });

  test('typ panel: wire, nazwa, ikona', () {
    expect(DeviceType.fromWire('panel'), DeviceType.panel);
    expect(DeviceType.panel.label, 'Panel z przyciskami');
    expect(deviceIconKey(DeviceType.panel), isNotNull);
    expect(panelSummary(_exampleJson), '3 strony · główna Salon');
    expect(panelSummary(null), contains('bez stron'));
  });

  testWidgets('sekcja: strony z liczbą klawiszy i ustawienia z przykładu; noc i budzenie zapisują Config', (
    tester,
  ) async {
    _tall(tester);
    final (hub, conns) = await _home(panelConfig: _exampleJson);
    final c = hub.controller('panel-a1b2c3')!;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: SingleChildScrollView(
            child: PanelSection(controller: c, hub: hub),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Salon'), findsWidgets);
    expect(find.text('7 z 8 · 1 puste'), findsOneWidget);
    expect(find.text('główna'), findsOneWidget);
    expect(find.text('23:00–06:00 · jasność 10% · gaśnie po 2 min'), findsOneWidget);
    expect(find.text('Salon czujnik · temp'), findsOneWidget);

    await tester.tap(find.byKey(const Key('panelWakeOnly')));
    await tester.pumpAndSettle();
    expect(conns['panel-a1b2c3']!.sent.last, {'wakeOnly': false});

    await tester.tap(find.byKey(const Key('panelHomeAfter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panelHomeAfter-120')));
    await tester.pumpAndSettle();
    expect(conns['panel-a1b2c3']!.sent.last, {'homeAfterS': 120});

    await tester.tap(find.byKey(const Key('panelNight')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panelNightOn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panelNightSave')));
    await tester.pumpAndSettle();
    expect(conns['panel-a1b2c3']!.sent.last, {
      'night': {'on': false, 'from': '23:00', 'to': '06:00', 'dim': 10, 'offAfterMin': 2},
    });
  });

  testWidgets('pierwsza strona: Dodaj stronę zapisuje pages z nową pustą stroną', (tester) async {
    final (hub, conns) = await _home();
    final c = hub.controller('panel-a1b2c3')!;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: SingleChildScrollView(
            child: PanelSection(controller: c, hub: hub),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Panel nie ma jeszcze stron'), findsOneWidget);
    await tester.tap(find.byKey(const Key('panelAddPage')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('panelText')), 'Przedpokój');
    await tester.tap(find.byKey(const Key('panelTextOk')));
    await tester.pumpAndSettle();
    expect(conns['panel-a1b2c3']!.sent.last, {
      'pages': [
        {'id': 'przedpokoj', 'title': 'Przedpokój', 'buttons': <Json>[]},
      ],
    });
    // po zapisie otwiera się strona
    expect(find.text('strona 1 z 1 · główna'), findsOneWidget);
  });

  testWidgets('klawisz: wybór urządzenia z huba, punkt, tryb i powtarzanie; zapis całych pages', (tester) async {
    final (hub, conns) = await _home(panelConfig: _exampleJson);
    final c = hub.controller('panel-a1b2c3')!;
    await tester.pumpWidget(_app(PanelPageScreen(controller: c, hub: hub, pageId: 'salon')));
    await tester.pumpAndSettle();
    expect(find.text('strona 1 z 3 · główna'), findsOneWidget);

    await tester.tap(find.byKey(const Key('panelKey-L4')));
    await tester.pumpAndSettle();
    expect(find.text('Klawisz L4'), findsOneWidget);
    expect(find.text('strona Salon · lewa, na dole'), findsOneWidget);

    // krótkie: radio przełącz
    await tester.tap(find.byKey(const Key('panelPress')));
    await tester.pumpAndSettle();
    // termostat jest poza hubem panelu - nie ma go na liście
    expect(find.byKey(const Key('panelDevice-termostat-5e6f70')), findsNothing);
    await tester.tap(find.byKey(const Key('panelDevice-zegar-a32af8')));
    await tester.pumpAndSettle();
    // temperatura tylko do odczytu - wyszarzona
    expect(tester.widget<RadioListTile<String>>(find.byKey(const Key('panelPoint-temp'))).enabled, isFalse);
    await tester.tap(find.byKey(const Key('panelActionPick')));
    await tester.pumpAndSettle();
    expect(find.text('Aura Radio'), findsNWidgets(2)); // kafel i wiersz akcji
    expect(find.text('radioOn · przełącz'), findsOneWidget);

    // przytrzymanie: głośność +5 z powtarzaniem (propozycja „Tak”)
    await tester.tap(find.byKey(const Key('panelHold')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panelDevice-zegar-a32af8')));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const Key('panelPoint-radioVol')));
    await tester.tap(find.byKey(const Key('panelPoint-radioVol')));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const Key('panelModes')));
    await tester.tap(find.text('Zwiększ'));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const Key('panelRepeatYes')));
    await tester.tap(find.byKey(const Key('panelRepeatYes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panelActionPick')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('panelKeySave')));
    await tester.pumpAndSettle();
    final sent = conns['panel-a1b2c3']!.sent.last;
    expect(sent.keys, ['pages']);
    final pages = (sent['pages'] as List).cast<Json>();
    // pozostałe strony bez zmian
    expect(jsonEncode(pages.sublist(1)), jsonEncode((_exampleJson['pages'] as List).sublist(1)));
    final l4 = (pages.first['buttons'] as List).cast<Json>().firstWhere((b) => b['key'] == 'L4');
    expect(
      jsonEncode(l4),
      jsonEncode({
        'key': 'L4',
        'icon': 'radio',
        'label': 'Aura Radio',
        'press': {
          'device': 'zegar-a32af8',
          'set': {'radioOn': 'toggle'},
        },
        'hold': {
          'device': 'zegar-a32af8',
          'set': {'radioVol': '+5'},
        },
        // znaczek przytrzymania podpowiedziany z punktu (głośność)
        'holdIcon': 'vol',
        'holdRepeat': true,
      }),
    );
    // kolejność klawiszy: L4 między L3 a R1
    expect(
      [for (final b in (pages.first['buttons'] as List).cast<Json>()) b['key']],
      ['L1', 'L2', 'L3', 'L4', 'R1', 'R2', 'R3', 'R4'],
    );
  });

  testWidgets('klawisz: scena, Przełącz/Włącz/Wyłącz pod akcją, wyczyszczenie', (tester) async {
    final (hub, conns) = await _home(panelConfig: _exampleJson);
    final c = hub.controller('panel-a1b2c3')!;
    await tester.pumpWidget(_app(PanelPageScreen(controller: c, hub: hub, pageId: 'salon')));
    await tester.pumpAndSettle();

    // L2: włącz → przełącz segmentem (bez wchodzenia w wybór akcji)
    await tester.tap(find.byKey(const Key('panelKeyRow-L2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('panelPressModes')), findsOneWidget);
    await tester.tap(find.descendant(of: find.byKey(const Key('panelPressModes')), matching: find.text('Przełącz')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panelKeySave')));
    await tester.pumpAndSettle();
    var l2 = ((conns['panel-a1b2c3']!.sent.last['pages'] as List).first['buttons'] as List).cast<Json>()[1];
    expect(l2['press'], {
      'device': 'sonoff-a1b2c3',
      'set': {'on2': 'toggle'},
    });
    expect(l2['hold'], {
      'device': 'sonoff-a1b2c3',
      'set': {'on2': false},
    });

    // R3: scena Film → Wyłącz parter
    await _scrollTo(tester, find.byKey(const Key('panelKeyRow-R3')));
    await tester.tap(find.byKey(const Key('panelKeyRow-R3')));
    await tester.pumpAndSettle();
    expect(find.text('Scena: Film'), findsOneWidget);
    await tester.tap(find.byKey(const Key('panelPress')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panelScene-parter-wyl')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panelActionPick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panelKeySave')));
    await tester.pumpAndSettle();
    final r3 = ((conns['panel-a1b2c3']!.sent.last['pages'] as List).first['buttons'] as List).cast<Json>().firstWhere(
      (b) => b['key'] == 'R3',
    );
    expect(r3['press'], {'scene': 'parter-wyl'});
    expect(r3['label'], 'Film');

    // R4: wyczyść
    await _scrollTo(tester, find.byKey(const Key('panelKeyRow-R4')));
    await tester.tap(find.byKey(const Key('panelKeyRow-R4')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panelKeyClear')));
    await tester.pumpAndSettle();
    final keys = [
      for (final b in ((conns['panel-a1b2c3']!.sent.last['pages'] as List).first['buttons'] as List).cast<Json>())
        b['key'],
    ];
    expect(keys, isNot(contains('R4')));
    l2 = ((conns['panel-a1b2c3']!.sent.last['pages'] as List).first['buttons'] as List).cast<Json>()[1];
    expect(l2['press'], {
      'device': 'sonoff-a1b2c3',
      'set': {'on2': 'toggle'},
    });
  });

  testWidgets('błąd z panelu (pages.salon.L1: value) pokazany, klawisz zostaje otwarty', (tester) async {
    final (hub, conns) = await _home(
      panelConfig: _exampleJson,
      apply: (v) => v.containsKey('pages') ? {'pages.salon.L1': 'value'} : const {},
    );
    final c = hub.controller('panel-a1b2c3')!;
    await tester.pumpWidget(_app(PanelPageScreen(controller: c, hub: hub, pageId: 'salon')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panelKeyRow-L1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panelKeySave')));
    await tester.pumpAndSettle();
    expect(conns['panel-a1b2c3']!.sent, hasLength(1));
    expect(find.textContaining('Strona „Salon”, klawisz L1:'), findsOneWidget);
    expect(find.text('Klawisz L1'), findsOneWidget);
  });

  testWidgets('kafel: stan z huba (wł. · moc), scena, pusty obrys', (tester) async {
    final (hub, _) = await _home(panelConfig: _exampleJson);
    final cfg = PanelConfig.fromJson(_exampleJson);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Center(
            child: PanelFront(page: cfg.pages.first, pageIndex: 0, pageCount: 3, hub: hub),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(panelTileState(cfg.pages.first.button('L1'), hub), (look: PanelTileLook.on, sub: 'wł. · 41 W'));
    expect(panelTileState(cfg.pages.first.button('L2'), hub), (look: PanelTileLook.off, sub: 'wył.'));
    expect(panelTileState(cfg.pages.first.button('R1'), hub).look, PanelTileLook.radio);
    expect(panelTileState(cfg.pages.first.button('R3'), hub), (look: PanelTileLook.scene, sub: 'scena'));
    expect(panelTileState(null, hub).look, PanelTileLook.empty);
    expect(panelTileState(cfg.pages.first.button('R4'), hub).look, PanelTileLook.offline);
    expect(find.text('Sufit'), findsOneWidget);
  });

  group('klawisz „Automatyka” (hub 0.3.64, panel z `event` w `keyActions`)', () {
    const listening = <String, Json>{
      'film': {
        'name': 'Film',
        'enabled': true,
        'when': [
          {'event': 'kino'},
          {'time': '20:00'},
        ],
        'if': <Object>[],
        'then': [
          {'log': 'film'},
        ],
      },
      'rano': {
        'name': 'Rano',
        'enabled': true,
        'when': [
          {'time': '07:00'},
        ],
        'if': <Object>[],
        'then': [
          {'event': 'rolety'},
        ],
      },
    };

    /// Ekran klawisza [key] w domu z chmurą, w której są reguły [rules].
    Future<(MemoryCloudStore, Map<String, _Conn>)> open(
      WidgetTester tester,
      String key, {
      Json? config,
      Map<String, Json> rules = listening,
      bool panel = true,
      bool inHub = true,
    }) async {
      _tall(tester);
      final store = MemoryCloudStore()..set('homes/h1/automations', rules);
      final (hub, conns) = await _home(panelConfig: config ?? _signalsJson, signals: panel, hubSignals: inHub);
      await tester.pumpWidget(
        testServices(
          cloud: TestCloudAccess(store),
          child: _app(PanelPageScreen(controller: hub.controller('panel-a1b2c3')!, hub: hub, pageId: 'salon')),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('panelKey-$key')));
      await tester.pumpAndSettle();
      return (store, conns);
    }

    Future<void> tap(WidgetTester tester, String key) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    Json saved(Map<String, _Conn> conns, String key) =>
        ((conns['panel-a1b2c3']!.sent.last['pages'] as List).first['buttons'] as List).cast<Json>().firstWhere(
          (b) => b['key'] == key,
        );

    test('wspólny przykład z sygnałami: odczyt i zapis bez zmian, także `holdRepeat` przy sygnale', () {
      final cfg = PanelConfig.fromJson(_signalsJson), page = cfg.pages.single;
      expect(jsonEncode(cfg.pagesJson()), jsonEncode(_signalsJson['pages']));
      expect(page.button('L1')!.press!.event, 'kino');
      expect(page.button('L1')!.press!.isUnknown, isFalse);
      expect(page.button('L2')!.hold!.event, 'światło w holu');
      expect(page.button('L2')!.holdRepeat, isTrue);
      expect(panelButtonSummary(page.button('L2')!, null), 'przełącz · przytrzymanie: automatyka: światło w holu');
      expect(page.button('L1')!.statePoint, isNull);
      expect(page.button('R1')!.statePoint?.point, 'on2', reason: 'kolor według wskazanego punktu');
      final odd = PanelAction.fromJson({'event': 'kino', 'nowe': 1})!;
      expect(odd.isUnknown, isTrue);
      expect(odd.toJson(), {'event': 'kino', 'nowe': 1});
      expect(PanelAction.fromJson({'event': ''})!.isUnknown, isTrue);
    });

    testWidgets('kafel: „automatyka” bez stanu, z punktem stanu jak urządzenie', (tester) async {
      final (hub, _) = await _home(panelConfig: _signalsJson);
      await tester.pumpAndSettle();
      final page = PanelConfig.fromJson(_signalsJson).pages.single;
      expect(panelTileState(page.button('L1'), hub), (look: PanelTileLook.signal, sub: 'automatyka'));
      expect(panelTileState(page.button('R1'), hub), (look: PanelTileLook.off, sub: 'wył.'));
    });

    testWidgets('bez `event` w panelu albo w hubie nie ma do wyboru „Automatyka”', (tester) async {
      for (final (panel, hub) in const [(true, true), (false, true), (true, false)]) {
        await open(tester, 'L3', panel: panel, inHub: hub);
        await tester.tap(find.byKey(const Key('panelPress')));
        await tester.pumpAndSettle();
        expect(find.text('Automatyka'), panel && hub ? findsOneWidget : findsNothing, reason: 'panel $panel, hub $hub');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('ustawiony sygnał: kto słucha, przytrzymanie raz, zapis innego pola go nie rusza', (tester) async {
      final (_, conns) = await open(tester, 'L2');
      expect(find.text('Automatyka: światło w holu'), findsOneWidget);
      expect(find.text('żadna automatyka nie słucha'), findsOneWidget);
      expect(find.byKey(const Key('panelHoldRepeat')), findsNothing);
      expect(find.textContaining('działa raz, bez powtarzania'), findsOneWidget);
      await tester.tap(find.byKey(const Key('panelLabel')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Lampka');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tap(tester, 'panelKeySave');
      final before = ((_signalsJson['pages'] as List).single['buttons'] as List).cast<Json>()[1];
      expect(saved(conns, 'L2'), {...before, 'label': 'Lampka'});
    });

    testWidgets('wybór: lista, kto słucha i kto jeszcze wysyła; ikona i nazwa na kafel', (tester) async {
      final (_, conns) = await open(tester, 'L3');
      await tester.tap(find.byKey(const Key('panelPress')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Automatyka'));
      await tester.pumpAndSettle();
      for (final s in ['kino', 'kino koniec', 'rolety', 'światło w holu']) {
        expect(find.byKey(Key('panelSignal-$s')), findsOneWidget, reason: s);
      }
      expect(find.text('słucha 1 automatyka'), findsOneWidget);
      expect(find.text('żadna automatyka nie słucha'), findsNWidgets(3));
      await tap(tester, 'panelSignal-kino');
      expect(find.text('Automatyki, które słuchają „kino”'), findsOneWidget);
      expect(find.text('włączona · rusza też o 20:00'), findsOneWidget);
      expect(find.text('Ten sygnał wysyłają też'), findsOneWidget);
      expect(find.text('L1 · krótkie naciśnięcie'), findsOneWidget);
      await tap(tester, 'panelSignal-rolety');
      expect(find.byKey(const Key('panelNoRule')), findsOneWidget);
      expect(find.text('„rolety” jeszcze nic nie uruchamia'), findsOneWidget);
      expect(find.text('Rano'), findsOneWidget, reason: 'automatyka, która go wysyła');
      await tap(tester, 'panelSignal-kino');
      await tap(tester, 'panelActionPick');
      expect(find.text('Automatyka: kino'), findsOneWidget);
      expect(find.text('automatyka - bez stanu'), findsOneWidget);
      await tap(tester, 'panelKeySave');
      expect(saved(conns, 'L3'), {
        'key': 'L3',
        'icon': 'signal',
        'label': 'Kino',
        'press': {'event': 'kino'},
      });
    });

    testWidgets('własny klawisz nie jest na liście „wysyłają też”, dotknięcie automatyki otwiera puzle', (
      tester,
    ) async {
      await open(tester, 'L1');
      await tester.tap(find.byKey(const Key('panelPress')));
      await tester.pumpAndSettle();
      expect(find.text('Ten sygnał wysyłają też'), findsNothing);
      await tap(tester, 'panelRule-film');
      final s = tester.state<BlockEditorScreenState>(find.byType(BlockEditorScreen));
      expect(s.doc.name, 'Film');
      expect(s.doc.stacks.single.when, hasLength(2));
    });

    testWidgets('nowy sygnał i „Ułóż automatykę”: klawisz zapisuje się przed przejściem do puzli', (tester) async {
      final (store, conns) = await open(tester, 'L3');
      await tester.tap(find.byKey(const Key('panelPress')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Automatyka'));
      await tester.pumpAndSettle();
      await tap(tester, 'panelSignalNew');
      await tester.enterText(find.byKey(const Key('signalName')), ' goście ');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('signalAdd')));
      await tester.pumpAndSettle();
      expect(find.text('nowy · żadna automatyka nie słucha'), findsOneWidget);
      await tap(tester, 'panelCompose');
      expect(saved(conns, 'L3')['press'], {'event': 'goście'});
      final s = tester.state<BlockEditorScreenState>(find.byType(BlockEditorScreen));
      expect(s.doc.stacks.single.when.single.json, {'event': 'goście'});
      s.addFromShelf(ShelfItem(LeafStep({'log': 'x'})));
      await tester.pumpAndSettle();
      await tap(tester, 'blockSave');
      await tester.enterText(find.byKey(const Key('blockName')), 'Goście');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      // Wraca na ekran klawisza, który już wie o nowej automatyce.
      expect(find.text('Klawisz L3'), findsOneWidget);
      expect(find.text('słucha 1 automatyka'), findsOneWidget);
      final rules = store.get('homes/h1/automations')! as Map;
      expect(rules.values.where((r) => (r as Map)['name'] == 'Goście'), hasLength(1));
    });

    testWidgets('panel odrzuca klawisz: bez przejścia do puzli', (tester) async {
      final (_, conns) = await open(tester, 'L3');
      conns['panel-a1b2c3']!.refuse = const {'pages.salon.L3': 'value'};
      await tester.tap(find.byKey(const Key('panelPress')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Automatyka'));
      await tester.pumpAndSettle();
      await tap(tester, 'panelSignal-rolety');
      await tap(tester, 'panelCompose');
      expect(find.byType(BlockEditorScreen), findsNothing);
      expect(find.text('Klawisz L3'), findsOneWidget);
    });
  });

  group('wygląd kafli', () {
    Future<Map<String, _Conn>> section(WidgetTester tester, {bool look = true, String? now}) async {
      _tall(tester);
      final (hub, conns) = await _home(panelConfig: {..._exampleJson, 'look': ?now}, signals: look, look: now);
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: SingleChildScrollView(
              child: PanelSection(controller: hub.controller('panel-a1b2c3')!, hub: hub),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return conns;
    }

    test('Config: `look` wraca bez zmian, a brak zostaje brakiem', () {
      expect(PanelConfig.fromJson({'look': 'oled'}).toJson()['look'], 'oled');
      expect(PanelConfig.fromJson({'look': 'neon'}).toJson()['look'], 'neon');
      expect(PanelConfig.fromJson(_exampleJson).toJson().containsKey('look'), isFalse);
      expect(PanelLook.of('neon'), isNull);
    });

    testWidgets('bez punktu `look` w opisie panelu nie ma tej pozycji', (tester) async {
      await section(tester, look: false);
      expect(find.byKey(const Key('panelLook')), findsNothing);
      expect(find.byKey(const Key('panelBrightnessTile')), findsOneWidget);
    });

    testWidgets('wybór wysyła samo `look`; nieznany wygląd widać po kluczu', (tester) async {
      final conns = await section(tester, now: 'keys');
      expect(find.text('Czarne klawisze'), findsOneWidget);
      await tester.tap(find.byKey(const Key('panelLook')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('panelLook-neon')), findsOneWidget);
      expect(find.text('neon'), findsOneWidget);
      // Każdy znany wygląd ma podgląd włączonego i wyłączonego kafla.
      final tiles = tester.widgetList<PanelTile>(find.byType(PanelTile));
      expect(
        [for (final t in tiles) (t.style, t.sample!.look)],
        [
          for (final l in PanelLook.values) ...[(l, PanelTileLook.on), (l, PanelTileLook.off)],
        ],
      );
      await tester.tap(find.byKey(const Key('panelLook-oled')));
      await tester.pumpAndSettle();
      expect(conns['panel-a1b2c3']!.sent.last, {'look': 'oled'});
      expect(find.byKey(const Key('panelLook')), findsOneWidget, reason: 'zostaje po zmianie Config');
      conns['panel-a1b2c3']!.push({'look': 'oled'});
      await tester.pumpAndSettle();
      expect(find.text('Kolorowy OLED'), findsOneWidget);
    });

    testWidgets('podgląd strony i klawisza rysuje wygląd z panelu', (tester) async {
      final (hub, conns) = await _home(panelConfig: _exampleJson, signals: true, look: 'oled');
      await tester.pumpWidget(
        _app(PanelPageScreen(controller: hub.controller('panel-a1b2c3')!, hub: hub, pageId: 'salon')),
      );
      await tester.pumpAndSettle();
      Iterable<PanelLook> looks() => tester.widgetList<PanelTile>(find.byType(PanelTile)).map((t) => t.style).toSet();
      expect(looks(), {PanelLook.oled});
      conns['panel-a1b2c3']!.push({'look': 'keys'});
      await tester.pumpAndSettle();
      expect(looks(), {PanelLook.keys});
    });

    test('kolor włączonego kafla w OLED-zie: fiolet tylko dla automatyki', () {
      expect(panelHue('radio'), const Color(0xFF48DCA0));
      expect(panelHue('tv'), const Color(0xFF5CBAFF));
      expect(panelHue('movie'), const Color(0xFFFFB84D), reason: 'ikona z grupy scen świeci bursztynowo');
      expect(panelHue(null), const Color(0xFFFFB84D));
      for (final i in panelIcons) {
        expect(panelHue(i.key), isNot(const Color(0xFFC9A0FF)), reason: i.key);
      }
    });
  });

  // Na końcu, bo wczytuje prawdziwe kroje pisma.
  group('ekrany w telefonie (zrzuty: --dart-define=SHOTS=<katalog>)', () {
    setUpAll(loadShotFonts);

    for (final dark in const [false, true]) {
      testWidgets(dark ? 'ciemny' : 'jasny', (tester) async {
        final suffix = dark ? '-ciemny' : '';
        tester.view.physicalSize = const Size(780, 1900);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final store = MemoryCloudStore()
          ..set('homes/h1/automations', {
            'film': {
              'name': 'Film',
              'enabled': true,
              'when': [
                {'event': 'kino'},
                {'time': '20:00'},
              ],
              'if': <Object>[],
              'then': [
                {'log': 'film'},
              ],
            },
          });
        final (hub, _) = await _home(panelConfig: _signalsJson, signals: true, look: 'oled');
        final c = hub.controller('panel-a1b2c3')!;
        Future<void> show(Widget home) async {
          await tester.pumpWidget(
            RepaintBoundary(
              key: shotKey,
              child: testServices(
                cloud: TestCloudAccess(store),
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
                  home: home,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        Future<void> tap(Finder f) async {
          await tester.ensureVisible(f);
          await tester.pumpAndSettle();
          await tester.tap(f);
          await tester.pumpAndSettle();
        }

        await show(
          Scaffold(
            body: SafeArea(
              child: SingleChildScrollView(
                child: PanelSection(controller: c, hub: hub),
              ),
            ),
          ),
        );
        await tap(find.byKey(const Key('panelLook')));
        await saveShot(tester, 'panel-wyglad$suffix');
        await tester.pumpWidget(const SizedBox());

        await show(PanelPageScreen(controller: c, hub: hub, pageId: 'salon'));
        await saveShot(tester, 'panel-strona$suffix');
        await tap(find.byKey(const Key('panelKey-L1')));
        await saveShot(tester, 'panel-klawisz$suffix');
        await tap(find.byKey(const Key('panelPress')));
        await saveShot(tester, 'panel-automatyka$suffix');
        await tap(find.byKey(const Key('panelSignal-rolety')));
        await saveShot(tester, 'panel-automatyka-brak$suffix');
      });
    }
  });
}
