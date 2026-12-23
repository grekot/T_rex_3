// Panel z przyciskami `panel` (SmartTermostatOLED docs/PANEL-PRZYCISKI-WF43.md pkt 5.4-5.6): Config ze wspólnego
// przykładu (test/fixtures/panel-config-przyklad.json = docs/panel-config-przyklad.json w repozytorium firmware -
// ten sam plik sprawdzają testy firmware 0.2 i huba 0.3.60) czytany i zapisany bez zmian, tryby akcji, limity, ekrany:
// strony i ustawienia, strona z przodem panelu, klawisz, wybór akcji z urządzeń huba i scen.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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

final _example = File('test/fixtures/panel-config-przyklad.json').readAsStringSync();
Json get _exampleJson => (jsonDecode(_example) as Map).cast<String, dynamic>();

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
  final sent = <Json>[];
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
  Stream<Json> get states => const Stream.empty();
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
    final errors = apply?.call(values) ?? const {};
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
Future<(DeviceHub, Map<String, _Conn>)> _home({Json? panelConfig, Map<String, String> Function(Json)? apply}) async {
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
    'hub1': _Conn('hub1', {'id': 'hub1'}, {'name': 'Hub'}),
    'panel-a1b2c3': _Conn(
      'panel-a1b2c3',
      {'id': 'panel-a1b2c3', 'page': 'salon'},
      {'name': 'Panel przedpokój', ...?panelConfig},
      apply: apply,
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
      buttons[0]['press'] = {'event': 'kino'};
      buttons[0]['kolor'] = 'zielony';
      buttons[1]['hold'] = {'event': 'cisza', 'raz': true};
      buttons[2]['press'] = 'nowy-zapis';
      buttons[3]['press'] = {'scene': 'film', 'opoznienie': 3};
      buttons.add({
        'key': 'P1',
        'press': {'event': 'gora'},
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
      expect([l1()['label'], l1()['press'], l1()['kolor']], ['Kino', {'event': 'kino'}, 'zielony']);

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
}
