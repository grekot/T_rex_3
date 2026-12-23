// Ekrany v2: kreator „Nowe urządzenie” przez Bluetooth (na atrapie urządzenia), zakładka „Urządzenia” i pulpity.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/app.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/data/connection_manager.dart';
import 'package:homeautomation/data/dashboard_store.dart';
import 'package:homeautomation/data/device_icons.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/local_endpoint.dart';
import 'package:homeautomation/data/pairing.dart';
import 'package:homeautomation/data/room_store.dart';
import 'package:homeautomation/data/thermostat_connection.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/light.dart';
import 'package:homeautomation/models/room.dart';
import 'package:homeautomation/models/set_values.dart';
import 'package:homeautomation/models/thermostat_config.dart';
import 'package:homeautomation/models/thermostat_state.dart';
import 'package:homeautomation/provisioning/ble_transport.dart';
import 'package:homeautomation/provisioning/provisioner.dart';
import 'package:homeautomation/services.dart';
import 'package:homeautomation/ui/ble_setup_screen.dart';
import 'package:homeautomation/ui/add_device_screen.dart';
import 'package:homeautomation/provisioning/prov_qr.dart';
import 'package:homeautomation/models/dashboard.dart';
import 'package:homeautomation/ui/main_screen.dart';
import 'package:homeautomation/ui/thermostat_screen.dart';
import 'package:homeautomation/ui/dashboard_tiles.dart' show packGrid4;
import 'package:homeautomation/ui/app_icons.dart';
import 'package:homeautomation/ui/device_tiles.dart';
import 'package:homeautomation/ui/devices_tab.dart' show deviceListWidth;
import 'package:homeautomation/controllers/device_hub.dart';
import 'package:homeautomation/ui/generic_device_screen.dart' show GenericDeviceScreen;
import 'package:homeautomation/controllers/light_controller.dart';
import 'package:homeautomation/ui/generic_device_screen.dart';

import 'models_test.dart' show configJson, stateJson;
import 'support/fake_prov_device.dart';

class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredDevice>> watch() => Stream.value(const []);
}

/// mDNS widzi podane urządzenia.
class _Found extends ThermostatDiscovery {
  _Found(this.devices);

  final List<DiscoveredDevice> devices;

  @override
  Stream<List<DiscoveredDevice>> watch() => Stream.value(devices);
}

class _FakeBle extends ProvisioningBackend {
  _FakeBle(this.device);

  final FakeProvDevice device;

  @override
  bool get supported => true;

  @override
  Stream<List<ProvCandidate>> scan() => Stream.value([ProvCandidate('HA_${device.id}', -55)]);

  @override
  Future<ProvTransport> connect(ProvCandidate candidate) async => device;
}

/// Połączenie w pamięci dowolnego typu: zapisuje Set i stosuje proste pola do stanu.
class _MemConnection<S, C> implements DeviceConnection<S, C> {
  _MemConnection(this.deviceId, this.codec, this._state, this._config);

  @override
  final String deviceId;
  final dynamic codec;
  Json _state;
  final Json _config;
  final sent = <Json>[];

  /// Odpowiedź `describe` (null = urządzenie bez opisu).
  Json? describe;
  final _states = StreamController<S>.broadcast();

  @override
  ConnectionKind get kind => ConnectionKind.local;
  @override
  String get routeDescription => '192.168.1.30';
  @override
  S get state => codec.state(_state) as S;
  @override
  C get config => codec.config(_config) as C;
  @override
  LinkStatus get status => LinkStatus.online;
  @override
  Stream<S> get states => _states.stream;
  @override
  Stream<C> get configs => const Stream.empty();
  @override
  Stream<LinkStatus> get statuses => const Stream.empty();
  @override
  Future<void> open() async {}

  @override
  Future<Map<String, dynamic>?> describeJson() async => describe;

  @override
  Future<SetResult> sendSet(Json values) async {
    sent.add(values);
    _state = {..._state, ...values};
    _states.add(state);
    return const SetResult(ok: true);
  }

  @override
  Future<void> close() async {}
}

class _StubManager extends ConnectionManager {
  _StubManager(this.connections) : super(store: MemoryDeviceStore(), discovery: _NoDiscovery());

  final Map<String, DeviceConnection<Object?, Object?>> connections;

  @override
  Future<DeviceConnection<S, C>> connectWith<S, C>(
    PairedDevice device,
    DeviceCodec<S, C> codec, {
    void Function(String step)? onStep,
  }) async => connections[device.id]! as DeviceConnection<S, C>;
}

/// Pokoje w pamięci (bez SharedPreferences).
class _MemRooms extends RoomStore {
  final rooms = <String, Room>{};
  final _changes = StreamController<List<Room>>.broadcast();

  @override
  Stream<List<Room>> watch() {
    late StreamController<List<Room>> c;
    StreamSubscription<List<Room>>? sub;
    c = StreamController<List<Room>>(
      onListen: () {
        sub = _changes.stream.listen(c.add);
        c.add(rooms.values.toList());
      },
      onCancel: () => sub?.cancel(),
    );
    return c.stream;
  }

  @override
  Future<void> save(Room room) async {
    rooms[room.id] = room;
    _changes.add(rooms.values.toList());
  }

  @override
  Future<void> remove(String roomId) async {
    rooms.remove(roomId);
    _changes.add(rooms.values.toList());
  }
}

Widget _app({
  required MemoryDeviceStore store,
  ConnectionManager? manager,
  ProvisioningBackend? ble,
  RoomStore? rooms,
  DashboardStore? dashboards,
  ThermostatDiscovery? discovery,
  required Widget home,
}) => Services(
  store: store,
  discovery: discovery ?? _NoDiscovery(),
  manager: manager ?? ConnectionManager(store: store, discovery: _NoDiscovery()),
  pairing: PairingService(store: store, clientName: () async => 'Pixel 8'),
  cloud: NoCloudAccess(),
  provisioning: ble ?? _FakeBle(FakeProvDevice(pop: 'x')),
  rooms: rooms ?? _MemRooms(),
  dashboards: dashboards,
  child: TermostatApp(home: home),
);

Future<void> _pumpUntil(WidgetTester tester, Finder f, {int seconds = 30}) async {
  for (var i = 0; i < seconds * 4 && f.evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 250));
  }
  expect(f, findsWidgets);
}

void main() {
  testWidgets('nowe urządzenie przez Bluetooth: PoP, token, sieć, połączenie', (tester) async {
    final device = FakeProvDevice(
      pop: 'ab12cd34',
      type: 'thermostat',
      token: 'tok-ble',
      networks: const [
        FakeNetwork('Dom', -45, password: 'tajne123'),
        FakeNetwork('Sasiad', -80),
      ],
      connectPolls: 1,
    );
    final store = MemoryDeviceStore();
    PairedDevice? result;
    await tester.pumpWidget(
      _app(
        store: store,
        ble: _FakeBle(device),
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () async => result = await Navigator.of(
              context,
            ).push<PairedDevice>(MaterialPageRoute(builder: (_) => const BleSetupScreen())),
            child: const Text('start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('ble-termostat-ab12cd')));
    await tester.pumpAndSettle();

    // Zły PoP → komunikat, dalej ten sam krok.
    await tester.enterText(find.byKey(const Key('pop')), 'zly-kod');
    await tester.tap(find.byKey(const Key('popNext')));
    await _pumpUntil(tester, find.byKey(const Key('bleError')));
    expect(find.textContaining('PoP'), findsWidgets);

    await tester.enterText(find.byKey(const Key('pop')), 'ab12cd34');
    await tester.tap(find.byKey(const Key('popNext')));
    await _pumpUntil(tester, find.byKey(const Key('wifi-Dom')));
    expect(await store.token('termostat-ab12cd'), 'tok-ble', reason: 'ha-pair zapisał token');
    expect(device.pairedClient, 'Pixel 8');

    await tester.tap(find.byKey(const Key('wifi-Dom')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('wifiPassword')), 'tajne123');
    await tester.tap(find.byKey(const Key('wifiJoin')));
    await _pumpUntil(tester, find.byKey(const Key('bleDone')));
    expect((device.ssid, device.passphrase), ('Dom', 'tajne123'));

    await tester.tap(find.text('Zakończ'));
    await tester.pumpAndSettle();
    expect(result!.id, 'termostat-ab12cd');
    expect(result!.type, DeviceType.thermostat);
    expect(result!.lastEndpoint?.host, '192.168.1.77', reason: 'IP ze statusu WiFi');
  });

  /// Kreator Bluetooth do kroku WiFi i „Połącz” z siecią Dom (PoP ab12cd34).
  Future<(MemoryDeviceStore, List<PairedDevice?>)> bleToJoin(
    WidgetTester tester,
    FakeProvDevice device, {
    ThermostatDiscovery? discovery,
  }) async {
    final store = MemoryDeviceStore();
    final result = <PairedDevice?>[];
    await tester.pumpWidget(
      _app(
        store: store,
        ble: _FakeBle(device),
        discovery: discovery,
        home: Builder(
          builder: (context) => FilledButton(
            onPressed: () async => result.add(
              await Navigator.of(context).push<PairedDevice>(
                MaterialPageRoute(builder: (_) => const BleSetupScreen(rescanDelay: Duration(milliseconds: 10))),
              ),
            ),
            child: const Text('start'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('ble-${device.id}')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pop')), 'ab12cd34');
    await tester.tap(find.byKey(const Key('popNext')));
    await _pumpUntil(tester, find.byKey(const Key('wifi-Dom')));
    await tester.tap(find.byKey(const Key('wifi-Dom')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('wifiPassword')), 'tajne123');
    await tester.tap(find.byKey(const Key('wifiJoin')));
    return (store, result);
  }

  testWidgets('Bluetooth zerwany po zapisaniu sieci (zegar kończy konfigurację): szukanie w sieci, adres z mDNS', (
    tester,
  ) async {
    final device = FakeProvDevice(
      pop: 'ab12cd34',
      id: 'zegar-3cf5fc',
      type: 'clock',
      networks: const [FakeNetwork('Dom', -45, password: 'tajne123')],
      disconnectAfterApply: true,
      emptyScans: 1,
    );
    final (store, _) = await bleToJoin(
      tester,
      device,
      discovery: _Found([
        DiscoveredDevice(id: 'zegar-3cf5fc', endpoint: const LocalEndpoint('192.168.68.128'), type: DeviceType.clock),
      ]),
    );
    await _pumpUntil(tester, find.byKey(const Key('bleDone')));
    expect(find.textContaining('Błąd konfiguracji WiFi'), findsNothing);
    expect(device.applied, isTrue);
    final saved = (await store.devices()).single;
    expect((saved.id, saved.lastEndpoint?.host), ('zegar-3cf5fc', '192.168.68.128'));
    expect(await store.token('zegar-3cf5fc'), 'a1b2c3', reason: 'token z ha-pair, nie parowanie kodem');
  });

  testWidgets('hub z Ethernetem (ha-pair „network”: „ethernet”): bez kroku WiFi, od razu szukanie w sieci', (
    tester,
  ) async {
    final device = FakeProvDevice(
      pop: 'ab12cd34',
      id: 'hub-885188',
      type: 'hub',
      pairResponse: {
        'id': 'hub-885188',
        'type': 'hub',
        'token': 'tok-hub',
        'api': 2,
        'access': 'config',
        'network': 'ethernet',
      },
    );
    final store = MemoryDeviceStore();
    await tester.pumpWidget(
      _app(
        store: store,
        ble: _FakeBle(device),
        discovery: _Found([
          DiscoveredDevice(id: 'hub-885188', endpoint: const LocalEndpoint('192.168.1.131'), type: DeviceType.hub),
        ]),
        home: const BleSetupScreen(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ble-hub-885188')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pop')), 'ab12cd34');
    await tester.tap(find.byKey(const Key('popNext')));
    await _pumpUntil(tester, find.byKey(const Key('bleDone')));
    expect(find.byKey(const Key('wifiJoin')), findsNothing);
    expect(device.log, isNot(contains('prov-scan')), reason: 'hub z kablem nie szuka sieci WiFi');
    expect(device.log, isNot(contains('prov-config')));
    expect(find.byKey(const Key('bleError')), findsNothing);
    final saved = (await store.devices()).single;
    expect((saved.id, saved.type, saved.lastEndpoint?.host), ('hub-885188', DeviceType.hub, '192.168.1.131'));
    expect(await store.token('hub-885188'), 'tok-hub');
  });

  testWidgets('Bluetooth zerwany po zapisaniu sieci, urządzenia nie ma w sieci: błąd i powrót do szukania', (
    tester,
  ) async {
    final device = FakeProvDevice(
      pop: 'ab12cd34',
      networks: const [FakeNetwork('Dom', -45, password: 'tajne123')],
      disconnectAfterApply: true,
    );
    await bleToJoin(tester, device);
    await _pumpUntil(tester, find.byKey(const Key('bleError')));
    expect(find.textContaining('rozłączyło Bluetooth, zanim potwierdziło'), findsOneWidget);
    expect(find.byKey(const Key('bleDone')), findsNothing);
  });

  testWidgets('pusta lista sieci przy pierwszym skanie: drugi skan sam, potem „Szukaj sieci ponownie”', (
    tester,
  ) async {
    final device = FakeProvDevice(
      pop: 'ab12cd34',
      networks: const [FakeNetwork('Dom', -45, password: 'tajne123')],
      emptyScans: 2,
    );
    final store = MemoryDeviceStore();
    await tester.pumpWidget(
      _app(
        store: store,
        ble: _FakeBle(device),
        home: const BleSetupScreen(rescanDelay: Duration(milliseconds: 10)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ble-termostat-ab12cd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pop')), 'ab12cd34');
    await tester.tap(find.byKey(const Key('popNext')));
    await _pumpUntil(tester, find.byKey(const Key('wifiRescan')));
    expect(find.byKey(const Key('wifi-Dom')), findsNothing, reason: 'dwa puste skany');
    expect(find.text('Nie znaleziono sieci - szukaj ponownie'), findsOneWidget);
    await tester.tap(find.byKey(const Key('wifiRescan')));
    await _pumpUntil(tester, find.byKey(const Key('wifi-Dom')), seconds: 10);
    expect(find.byKey(const Key('wifi-Dom')), findsOneWidget, reason: 'trzeci skan już z siecią');
  });

  testWidgets('Urządzenia: kafelki termostatu i światła, przełączenie, nowy pokój i przeniesienie', (tester) async {
    DeviceIcons.instance = DeviceIcons(cache: MemoryTextCache());
    final store = MemoryDeviceStore();
    await store.saveDevice(const PairedDevice(id: 'termostat-ab12cd', name: 'Salon'));
    await store.saveDevice(const PairedDevice(id: 'swiatlo-1', name: 'Lampa', type: DeviceType.onOff));
    final light = _MemConnection<LightState, LightConfig>(
      'swiatlo-1',
      lightCodec,
      {'id': 'swiatlo-1', 'on': false},
      {'name': 'Lampa'},
    );
    final thermo = _MemConnection<ThermostatState, ThermostatConfig>(
      'termostat-ab12cd',
      thermostatCodec,
      jsonDecode(stateJson) as Json,
      jsonDecode(configJson) as Json,
    );
    final rooms = _MemRooms();
    await tester.pumpWidget(
      _app(
        store: store,
        manager: _StubManager({'swiatlo-1': light, 'termostat-ab12cd': thermo}),
        rooms: rooms,
        home: const MainScreen(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panel')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panel-devices')));
    await tester.pumpAndSettle();

    expect(find.text('Bez pokoju'), findsOneWidget);
    expect(find.byKey(const Key('tile-termostat-ab12cd')), findsOneWidget);
    expect(find.text('21,4 °C'), findsOneWidget);
    expect(find.text('Lampa'), findsOneWidget);

    await tester.tap(find.byKey(const Key('switch-swiatlo-1')));
    await tester.pumpAndSettle();
    expect(light.sent, [
      {'on': true},
    ]);

    // Nowy pokój i przeniesienie lampy.
    await tester.tap(find.byKey(const Key('addRoom')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('roomName')), 'Kuchnia');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Kuchnia'), findsOneWidget);

    await tester.longPress(find.byKey(const Key('tile-swiatlo-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Przenieś do: Kuchnia'));
    await tester.pumpAndSettle();
    expect(rooms.rooms.values.single.devices, ['swiatlo-1']);
    // Termostat został bez pokoju, lampa jest w kuchni.
    expect(find.text('Bez pokoju'), findsOneWidget);

    // Ikona urządzenia z menu kafelka (domyślna: żarówka).
    final lampTile = find.byKey(const Key('tile-swiatlo-1'));
    expect(find.descendant(of: lampTile, matching: find.byIcon(Icons.lightbulb_outline)), findsWidgets);
    await tester.longPress(lampTile);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deviceIcon')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('icon-ceiling')));
    await tester.pumpAndSettle();
    expect(DeviceIcons.instance.of('swiatlo-1'), 'ceiling');
    expect(find.descendant(of: lampTile, matching: find.byIcon(Icons.light)), findsOneWidget);
  });

  testWidgets('Urządzenia w szerokim oknie: lista i szczegóły obok, Esc zamyka szczegóły', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    DeviceIcons.instance = DeviceIcons(cache: MemoryTextCache());
    final store = MemoryDeviceStore();
    await store.saveDevice(const PairedDevice(id: 'termostat-ab12cd', name: 'Salon'));
    await store.saveDevice(const PairedDevice(id: 'swiatlo-1', name: 'Lampa', type: DeviceType.onOff));
    final light = _MemConnection<LightState, LightConfig>(
      'swiatlo-1',
      lightCodec,
      {'id': 'swiatlo-1', 'on': false},
      {'name': 'Lampa'},
    );
    final thermo = _MemConnection<ThermostatState, ThermostatConfig>(
      'termostat-ab12cd',
      thermostatCodec,
      jsonDecode(stateJson) as Json,
      jsonDecode(configJson) as Json,
    );
    await tester.pumpWidget(
      _app(
        store: store,
        manager: _StubManager({'swiatlo-1': light, 'termostat-ab12cd': thermo}),
        rooms: _MemRooms(),
        home: const MainScreen(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panel')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panel-devices')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('devicesSplit')), findsOneWidget);
    expect(find.text('Wybierz urządzenie z listy.'), findsOneWidget);
    // Przycisk listy nie wchodzi na panel szczegółów (zasłaniał tam „Szukaj w sieci” huba).
    expect(tester.getRect(find.byKey(const Key('addDevice'))).right, lessThanOrEqualTo(deviceListWidth));

    await tester.tap(find.byKey(const Key('tile-termostat-ab12cd')));
    await tester.pumpAndSettle();
    expect(find.text('Wybierz urządzenie z listy.'), findsNothing);
    expect(find.byKey(const Key('tile-swiatlo-1')), findsOneWidget, reason: 'lista zostaje obok szczegółów');
    expect(find.byType(ThermostatScreen), findsOneWidget);

    // Sparowanie urządzenia otwartego w panelu: panel przechodzi na nowe połączenie, nie zostaje przy starym.
    final before = tester.widget<ThermostatScreen>(find.byType(ThermostatScreen)).controller;
    await tester.tap(find.byKey(const Key('addDevice')));
    await tester.pumpAndSettle();
    Navigator.of(
      tester.element(find.byType(AddDeviceScreen)),
    ).pop(const PairedDevice(id: 'termostat-ab12cd', name: 'Salon'));
    await tester.pumpAndSettle();
    expect(tester.widget<ThermostatScreen>(find.byType(ThermostatScreen)).controller, isNot(same(before)));

    // Inne urządzenie zastępuje szczegóły (bez stosu ekranów w panelu).
    await tester.tap(
      find.descendant(of: find.byKey(const Key('tile-swiatlo-1')), matching: find.byTooltip('Szczegóły')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ThermostatScreen), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Wybierz urządzenie z listy.'), findsOneWidget);
    expect(find.byKey(const Key('devicesSplit')), findsOneWidget, reason: 'Esc zamknął tylko szczegóły');
  });

  testWidgets('Pulpit: startowy z urządzeń, sterowanie, widżet w 3 krokach, scena', (tester) async {
    final store = MemoryDeviceStore();
    await store.saveDevice(const PairedDevice(id: 'termostat-ab12cd', name: 'Salon'));
    await store.saveDevice(const PairedDevice(id: 'swiatlo-1', name: 'Lampa', type: DeviceType.onOff));
    final light = _MemConnection<LightState, LightConfig>(
      'swiatlo-1',
      lightCodec,
      {'id': 'swiatlo-1', 'on': false},
      {'name': 'Lampa'},
    );
    final thermo =
        _MemConnection<ThermostatState, ThermostatConfig>(
            'termostat-ab12cd',
            thermostatCodec,
            jsonDecode(stateJson) as Json,
            jsonDecode(configJson) as Json,
          )
          ..describe = {
            'type': 'thermostat',
            'points': [
              {'key': 'temp', 'name': 'Temperatura', 'kind': 'sensor', 'unit': '°C', 'decimals': 1},
              {
                'key': 'mode',
                'name': 'Tryb',
                'kind': 'select',
                'options': ['manual', 'auto'],
                'access': 'control',
              },
            ],
          };
    final cache = MemoryTextCache();
    final dashboards = LocalDashboardStore(cache: cache);
    await tester.pumpWidget(
      _app(
        store: store,
        manager: _StubManager({'swiatlo-1': light, 'termostat-ab12cd': thermo}),
        dashboards: dashboards,
        home: const MainScreen(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Nie masz jeszcze pulpitu.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('starterDashboard')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('21,4 °C'), findsOneWidget, reason: 'widżet termostatu');

    // Lampa na pulpicie: ikona kafelka przełącza (dwie strefy dotyku).
    await tester.tap(find.byWidgetPredicate((w) => '${w.key}'.contains('dash-toggle-')));
    await tester.pumpAndSettle();
    expect(light.sent, [
      {'on': true},
    ]);

    // Nastawa + na widżecie termostatu.
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(thermo.sent.single.keys, ['target']);

    // Tryb edycji: widżet w 3 krokach (urządzenie → punkt z describe → wygląd).
    await tester.tap(find.byKey(const Key('panel')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editDashboard')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addWidget')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pick-termostat-ab12cd')));
    await tester.pumpAndSettle();
    // Pod gotowymi kafelkami - lista punktów danych.
    expect(find.byKey(const Key('preset-0')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('pick-mode')), 200);
    await tester.ensureVisible(find.byKey(const Key('pick-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pick-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('widgetIcon')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('icon-ceiling')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('widgetLabel')), 'Tryb salonu');
    // Pulpit z siatką 4: rozmiary w×h jak w ustawieniach kafelka (nie dawne 1×1 = 2×2).
    await tester.ensureVisible(find.byKey(const Key('newSize4-1x1')));
    await tester.tap(find.byKey(const Key('newSize4-1x1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addWidgetDone')));
    await tester.pumpAndSettle();
    expect(find.text('Tryb salonu'), findsOneWidget);

    // Scena (homes/{h}/scenes, tu w telefonie): wyłącz lampę.
    await tester.tap(find.byKey(const Key('addWidget')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pickScene')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nie ma jeszcze scen'), findsOneWidget);
    await tester.tap(find.byKey(const Key('newScene')));
    await tester.pumpAndSettle();
    // Nowa scena otwiera się w puzlach, formularz jest w menu.
    expect(find.text('Nowa scena'), findsOneWidget);
    await tester.tap(find.byKey(const Key('blockMenu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edytuj w formularzu'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sceneLabel')), 'Wychodzę');
    await tester.tap(find.byKey(const Key('sceneAddStep')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('step-device-swiatlo-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('step-point-on')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wyłącz'));
    await tester.tap(find.byKey(const Key('stepDone')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sceneSave')));
    await tester.pumpAndSettle();

    final raw = jsonDecode(cache.values['local_dashboards_local']!) as List;
    final saved = Dashboard.fromJson('d', DashboardScope.private, (raw.single as Map).cast<String, dynamic>());
    expect(saved.widgets.map((w) => w.view), [
      WidgetView.thermostat,
      WidgetView.toggle,
      WidgetView.value,
      WidgetView.scene,
    ]);
    expect(saved.widgets[2].point, 'mode');
    expect((saved.widgets[2].gridW, saved.widgets[2].gridH), (1, 1), reason: 'rozmiar z kreatora');
    expect(saved.widgets[2].icon, 'ceiling', reason: 'wybrana ikona w JSON-ie widżetu');
    expect(saved.widgets[3].sceneId, isNotNull, reason: 'widżet wskazuje scenę domu');

    // Koniec edycji, uruchomienie sceny.
    await tester.tap(find.byKey(const Key('editDone')));
    await tester.pumpAndSettle();
    final sceneIcon = find.byWidgetPredicate((w) => '${w.key}'.contains('scene-'));
    await tester.ensureVisible(sceneIcon);
    await tester.tap(sceneIcon);
    await tester.pumpAndSettle();
    expect(light.sent.last, {'on': false});
    expect(find.text('Wykonano „Wychodzę”.'), findsOneWidget);
  });

  testWidgets('edytor pulpitu na siatce: arkusz z podglądem, rozmiar, wygląd, duplikat, kolejność, przeciąganie', (
    tester,
  ) async {
    final store = MemoryDeviceStore();
    await store.saveDevice(const PairedDevice(id: 'termostat-ab12cd', name: 'Salon'));
    await store.saveDevice(const PairedDevice(id: 'swiatlo-1', name: 'Lampa', type: DeviceType.onOff));
    final light = _MemConnection<LightState, LightConfig>(
      'swiatlo-1',
      lightCodec,
      {'id': 'swiatlo-1', 'on': false},
      {'name': 'Lampa'},
    );
    final thermo = _MemConnection<ThermostatState, ThermostatConfig>(
      'termostat-ab12cd',
      thermostatCodec,
      jsonDecode(stateJson) as Json,
      jsonDecode(configJson) as Json,
    );
    final cache = MemoryTextCache();
    await tester.pumpWidget(
      _app(
        store: store,
        manager: _StubManager({'swiatlo-1': light, 'termostat-ab12cd': thermo}),
        dashboards: LocalDashboardStore(cache: cache),
        home: const MainScreen(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('starterDashboard')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    List<DashWidget> saved() {
      final raw = jsonDecode(cache.values['local_dashboards_local']!) as List;
      return Dashboard.fromJson('d', DashboardScope.private, (raw.single as Map).cast<String, dynamic>()).widgets;
    }

    final lampId = saved().last.id, thermoId = saved().first.id;
    // Dotyk przy lewym górnym rogu kafelka (prawy dolny zasłania przycisk „Widżet”).
    Future<void> openTile(String id) async {
      final f = find.byKey(Key('editTile-$id'));
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getTopLeft(f) + const Offset(24, 24));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byKey(const Key('panel')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editDashboard')));
    await tester.pumpAndSettle();

    // Arkusz: podpis widać od razu w podglądzie, rozmiar 2×2, wygląd „Stan”.
    await openTile(lampId);
    expect(find.byKey(const Key('tilePreview')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('tileLabel')), 'Lampa salon');
    await tester.pump();
    expect(
      find.descendant(of: find.byKey(const Key('tilePreview')), matching: find.text('Lampa salon')),
      findsOneWidget,
    );
    expect(saved().first.extra['w'], 4, reason: 'nowy pulpit startowy - siatka 4, termostat 4×2');
    await tester.tap(find.byKey(const Key('tileSize4-2x2')));
    await tester.tap(find.byKey(const Key('tileView-status')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('tileSave')));
    await tester.tap(find.byKey(const Key('tileSave')));
    await tester.pumpAndSettle();
    var w = saved().last;
    expect((w.label, w.gridW, w.gridH, w.view), ('Lampa salon', 2, 2, WidgetView.status));

    // Duplikat ląduje zaraz za oryginałem, z nowym id.
    await openTile(lampId);
    await tester.ensureVisible(find.byKey(const Key('tileDuplicate')));
    await tester.tap(find.byKey(const Key('tileDuplicate')));
    await tester.pumpAndSettle();
    expect(saved().length, 3);
    expect(saved()[2].label, 'Lampa salon');
    expect(saved()[2].id, isNot(lampId));

    // „Wcześniej”: lampa przed termostatem; potem usunięcie duplikatu.
    await openTile(lampId);
    await tester.ensureVisible(find.byKey(const Key('tileMoveUp')));
    await tester.tap(find.byKey(const Key('tileMoveUp')));
    await tester.pumpAndSettle();
    expect(saved().map((x) => x.id).take(2), [lampId, thermoId]);
    final dup = saved()[2].id;
    await openTile(dup);
    await tester.ensureVisible(find.byKey(const Key('tileDelete')));
    await tester.tap(find.byKey(const Key('tileDelete')));
    await tester.pumpAndSettle();
    expect(saved().length, 2);

    // Przycisk w rogu: kolejny rozmiar siatki 4 (2×2 → 2×3 → 2×4 → 4×1).
    for (final next in const [(2, 3), (2, 4), (4, 1)]) {
      await tester.ensureVisible(find.byKey(Key('tileResize-$lampId')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('tileResize-$lampId')));
      await tester.pumpAndSettle();
      expect((saved().first.gridW, saved().first.gridH), next);
    }

    // Przeciąganie: termostat przesunięty w miejsce lampy (nad nim) - lampa przechodzi w zwolnione miejsce.
    await tester.ensureVisible(find.byKey(Key('editTile-$thermoId')));
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(
      tester.getTopLeft(find.byKey(Key('editTile-$thermoId'))) + const Offset(24, 24),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getTopLeft(find.byKey(Key('editTile-$lampId'))) + const Offset(24, 24));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    // Siatka 4: termostat na górze, lampa pod nim; obydwa przypięte.
    var placed = {for (final p in packGrid4(saved())) p.widget.id: (p.row, p.col)};
    expect((placed[thermoId], placed[lampId]), ((0, 0), (2, 0)));
    expect(saved().every((w) => w.pinned), isTrue);

    // Upuszczenie na wolne pole: lampa (zmniejszona do 1×1) przypięta w kolumnie 2.
    // Rozmiar 1×1 z arkusza (szybciej niż klikanie uchwytu).
    await openTile(lampId);
    await tester.tap(find.byKey(const Key('tileSize4-1x1')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('tileSave')));
    await tester.tap(find.byKey(const Key('tileSave')));
    await tester.pumpAndSettle();
    final target = find.byKey(const ValueKey('empty-2-2'));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    final g2 = await tester.startGesture(tester.getTopLeft(find.byKey(Key('editTile-$lampId'))) + const Offset(20, 20));
    await tester.pump(const Duration(milliseconds: 600));
    await g2.moveTo(tester.getCenter(target));
    await tester.pump();
    await g2.up();
    await tester.pumpAndSettle();
    final lamp = saved().firstWhere((w) => w.id == lampId);
    expect((lamp.x, lamp.y), (2, 2));
    placed = {for (final p in packGrid4(saved())) p.widget.id: (p.row, p.col)};
    expect(placed[lampId], (2, 2));
  });

  testWidgets('przełącznik 4-kanałowy: kanał z describe, ustawienia kanału i wejścia', (tester) async {
    final store = MemoryDeviceStore();
    const device = PairedDevice(id: 'swiatlo-4', name: 'Parter', type: DeviceType.onOff);
    await store.saveDevice(device);
    final conn =
        _MemConnection<LightState, LightConfig>(
            'swiatlo-4',
            lightCodec,
            {
              'id': 'swiatlo-4',
              'channels': 4,
              'inputs': 8,
              'on': false,
              for (var i = 1; i <= 4; i++) 'on$i': false,
              for (var k = 1; k <= 8; k++) 'in$k': false,
              'in3Fault': true,
            },
            {
              'name': 'Parter',
              'channels': 4,
              'inputs': 8,
              for (var i = 1; i <= 4; i++) 'ch$i': {'name': 'Kanał $i', 'defaultOn': 'last'},
              for (var k = 1; k <= 8; k++)
                'input$k': {'name': 'Wejście $k', 'mode': 'momentary', 'out': (k - 1) % 4 + 1},
            },
          )
          ..describe = {
            'type': 'switch',
            'channels': 4,
            'points': [
              {'key': 'on', 'name': 'Wszystkie', 'kind': 'switch', 'access': 'control'},
              for (var i = 1; i <= 4; i++)
                {'key': 'on$i', 'name': 'Kanał $i', 'kind': 'switch', 'access': 'control', 'channel': i},
            ],
          };
    final manager = _StubManager({'swiatlo-4': conn});
    final c = LightController(device: device, manager: manager);
    await tester.pumpWidget(
      _app(
        store: store,
        manager: manager,
        home: GenericDeviceScreen(controller: c),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('inputFaultBanner')), findsOneWidget);
    expect(find.textContaining('Wejście 3 (Wejście 3): usterka przewodu'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('point-on2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('point-on2')));
    await tester.pumpAndSettle();
    expect(conn.sent.last, {'on2': true});

    await tester.scrollUntilVisible(find.byKey(const Key('channel-2')), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.byKey(const Key('channel-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('channel-2')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('channelName')), 'Kinkiet');
    await tester.pump();
    await tester.tap(find.byKey(const Key('defaultOn-off')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('channelSave')));
    await tester.pumpAndSettle();
    expect(conn.sent.last, {
      'ch2': {'name': 'Kinkiet', 'defaultOn': 'off'},
    });

    await tester.scrollUntilVisible(find.byKey(const Key('input-5')), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.byKey(const Key('input-5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('input-5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mode-edge')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('inputOut-3')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('inputSave')));
    await tester.pumpAndSettle();
    expect(conn.sent.last, {
      'input5': {'mode': 'edge', 'out': 3},
    });
    c.dispose();
  });

  testWidgets('switch4 1.4: przegrzanie, „Pokaż, który to”, odliczanie, impuls, ustawienia kanałów, wejść i progów', (
    tester,
  ) async {
    final store = MemoryDeviceStore();
    const device = PairedDevice(id: 'swiatlo-4', name: 'Parter', type: DeviceType.onOff);
    await store.saveDevice(device);
    final conn =
        _MemConnection<LightState, LightConfig>(
            'swiatlo-4',
            lightCodec,
            {
              'id': 'swiatlo-4',
              'channels': 4,
              'inputs': 4,
              'on': true,
              'on1': true,
              'on2': false,
              'on3': false,
              'on4': false,
              'in1': false,
              'in2': false,
              'in3': true,
              'in4': false,
              'overheat': true,
              'ch1OffIn': 245,
              'ch3Wait': 12,
              'ch1Cycles': 1830,
              'ch1Hours': 412.5,
              'ch2Cycles': 12,
              'ch2Hours': 0.1,
              'temp': 61.4,
              'hum': 48,
            },
            {
              'name': 'Parter',
              'channels': 4,
              'inputs': 4,
              'indicator': {'on': 60, 'off': 5},
              'tempWarn': 60,
              'tempOff': 0,
              'ch1': {'name': 'Schody', 'defaultOn': 'off', 'autoOff': 180, 'autoOffPress': 'off', 'pulse': 0, 'minOff': 0},
              'ch2': {'name': 'Brama', 'defaultOn': 'off', 'autoOff': 0, 'autoOffPress': 'off', 'pulse': 500, 'minOff': 0},
              'ch3': {'name': 'Pompa', 'defaultOn': 'last', 'autoOff': 0, 'autoOffPress': 'off', 'pulse': 0, 'minOff': 60},
              'ch4': {'name': 'Taras', 'defaultOn': 'last', 'autoOff': 0, 'autoOffPress': 'off', 'pulse': 0, 'minOff': 0},
              'input1': {'name': 'Schody dół', 'mode': 'momentary', 'kind': 'button', 'out': 1, 'longOut': 0, 'invert': false},
              'input2': {'name': 'Korytarz', 'mode': 'motion', 'kind': 'motion', 'out': 1, 'longOut': 0, 'invert': false},
              'input3': {'name': 'Drzwi', 'mode': 'momentary', 'kind': 'contact', 'out': 0, 'longOut': 0, 'invert': true},
              'input4': {'name': 'Wejście 4', 'mode': 'momentary', 'kind': 'button', 'out': 4, 'longOut': 0, 'invert': false},
            },
          )
          ..describe = {
            'type': 'switch',
            'channels': 4,
            'points': [
              {'key': 'on', 'name': 'Wszystkie', 'kind': 'switch', 'access': 'control'},
              {'key': 'on1', 'name': 'Schody', 'kind': 'switch', 'access': 'control', 'channel': 1},
              {'key': 'on2', 'name': 'Brama', 'kind': 'action', 'access': 'control', 'channel': 2},
              {'key': 'on3', 'name': 'Pompa', 'kind': 'switch', 'access': 'control', 'channel': 3},
              {'key': 'in3', 'name': 'Drzwi', 'kind': 'status', 'inputKind': 'contact'},
              {'key': 'temp', 'name': 'Temperatura w obudowie', 'kind': 'sensor', 'unit': '°C', 'decimals': 1},
            ],
          };
    final manager = _StubManager({'swiatlo-4': conn});
    final c = LightController(device: device, manager: manager);
    await tester.pumpWidget(_app(store: store, manager: manager, home: GenericDeviceScreen(controller: c)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('overheatBanner')), findsOneWidget);
    expect(find.text('Wysoka temperatura w obudowie'), findsOneWidget);
    expect(find.textContaining('Teraz 61,4 °C, 48 %'), findsOneWidget);
    expect(find.textContaining('Wyłączy się za 4:0'), findsOneWidget);
    expect(find.textContaining('Włączy się za 0:1'), findsOneWidget);
    expect(find.text('otwarte'), findsOneWidget, reason: 'kontaktron: opis stanu wg rodzaju');

    await tester.tap(find.byKey(const Key('identify')));
    await tester.pumpAndSettle();
    expect(conn.sent.last, {'identify': true});
    expect(find.textContaining('migają przez 10 s'), findsOneWidget);

    await tester.tap(find.descendant(of: find.byKey(const Key('point-on2')), matching: find.text('Impuls')));
    await tester.pumpAndSettle();
    expect(conn.sent.last, {'on2': true});

    final list = find.byType(Scrollable).first;
    // Kanał 1: wyłączanie po 5 min, ponowne naciśnięcie odlicza od nowa.
    await tester.scrollUntilVisible(find.byKey(const Key('channel-1')), 200, scrollable: list);
    expect(find.textContaining('1830 łączeń · 412,5 h pracy'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('channel-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('channel-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('channelAutoOff')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5 min').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('autoOffPress-extend')));
    await tester.tap(find.byKey(const Key('autoOffPress-extend')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('channelSave')));
    await tester.pumpAndSettle();
    expect(conn.sent.last, {
      'ch1': {'autoOff': 300, 'autoOffPress': 'extend'},
    });

    // Kanał 2 (impulsowy): dłuższy impuls i zerowanie liczników.
    await tester.ensureVisible(find.byKey(const Key('channel-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('channel-2')));
    await tester.pumpAndSettle();
    expect(find.text('Impulsowy'), findsOneWidget);
    await tester.tap(find.byKey(const Key('channelPulse')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 s').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('resetCounters')));
    await tester.tap(find.byKey(const Key('resetCounters')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('channelSave')));
    await tester.pumpAndSettle();
    expect(conn.sent.last, {
      'ch2': {'pulse': 1000, 'resetCounters': true},
    });

    // Wejście 1: dwa kanały, druga funkcja, rodzaj, styk NC.
    await tester.scrollUntilVisible(find.byKey(const Key('input-1')), 200, scrollable: list);
    await tester.ensureVisible(find.byKey(const Key('input-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('input-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('inputKind')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Łącznik').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('inputOut-4')));
    await tester.tap(find.byKey(const Key('inputOut-4')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('inputLongOut-2')));
    await tester.tap(find.byKey(const Key('inputLongOut-2')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('inputInvert')));
    await tester.tap(find.byKey(const Key('inputInvert')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('inputSave')));
    await tester.pumpAndSettle();
    expect(conn.sent.last, {
      'input1': {
        'out': [1, 4],
        'longOut': 2,
        'kind': 'switch',
        'invert': true,
      },
    });

    // Progi temperatury.
    await tester.scrollUntilVisible(find.byKey(const Key('tempTile')), 200, scrollable: list);
    expect(find.textContaining('W obudowie 61,4 °C, 48 % · ostrzeżenie: 60 °C · wyłączenie: nie'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('tempTile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tempTile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tempOff')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('80 °C').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tempSave')));
    await tester.pumpAndSettle();
    expect(conn.sent.last, {'tempOff': 80});
    c.dispose();
  });

  group('kod QR (pkt 9.1)', () {
    test('format Espressif: BLE, SoftAP, nieznane pola, zła wersja i braki', () {
      final ble = ProvQr.parse('{"ver":"v1","name":"HA_hub-51e96c","pop":"9c86b317","transport":"ble","security":1}');
      expect((ble.name, ble.id, ble.pop, ble.softAp), ('HA_hub-51e96c', 'hub-51e96c', '9c86b317', false));
      final ap = ProvQr.parse('{"ver":"v1","name":"HA_swiatlo-0c4f21","pop":"ab12cd34","transport":"softap","x":1}');
      expect((ap.softAp, ap.id), (true, 'swiatlo-0c4f21'));
      expect(
        () => ProvQr.parse('{"ver":"v2","name":"HA_x","pop":"1"}'),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('Nieobsługiwany'))),
      );
      expect(() => ProvQr.parse('{"ver":"v1","name":"HA_x"}'), throwsFormatException);
      expect(() => ProvQr.parse('https://example.com'), throwsFormatException);
    });

    testWidgets('skan kodu → Bluetooth bez listy i bez wpisywania PoP', (tester) async {
      final device = FakeProvDevice(
        pop: 'ab12cd34',
        type: 'thermostat',
        token: 'tok-qr',
        networks: const [FakeNetwork('Dom', -45, password: 'tajne123')],
        connectPolls: 1,
      );
      final store = MemoryDeviceStore();
      await tester.pumpWidget(
        _app(store: store, ble: _FakeBle(device), home: const AddDeviceScreen(scannerCamera: false)),
      );
      await tester.tap(find.byKey(const Key('addQr')));
      await tester.pumpAndSettle();

      // zły kod - komunikat, skaner zostaje
      await tester.tap(find.byKey(const Key('qrPaste')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('qrText')), '{"ver":"v9","name":"HA_x","pop":"1"}');
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('qrError')), findsOneWidget);

      await tester.tap(find.byKey(const Key('qrPaste')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('qrText')),
        '{"ver":"v1","name":"HA_termostat-ab12cd","pop":"ab12cd34","transport":"ble","security":1}',
      );
      await tester.tap(find.text('OK'));
      await _pumpUntil(tester, find.byKey(const Key('wifi-Dom')));
      expect(await store.token('termostat-ab12cd'), 'tok-qr', reason: 'połączono i sparowano bez listy i PoP');
      expect(find.byKey(const Key('pop')), findsNothing);
    });
  });

  testWidgets('hub z prawdziwymi danymi (hub-51e96c): kafelek, ekran huba, ekran z describe', (tester) async {
    final store = MemoryDeviceStore();
    const device = PairedDevice(id: 'hub-51e96c', name: 'Hub', type: DeviceType.hub);
    await store.saveDevice(device);
    final conn =
        _MemConnection<Json, Json>(
            'hub-51e96c',
            rawCodec,
            {
              'id': 'hub-51e96c',
              'devices': 1,
              'online': 1,
              'scenes': 0,
              'automations': 0,
              'running': 0,
              'lastRun': null,
              'ble': false,
              'link': 'wifi',
              'timeKnown': true,
              'timeSource': 'ntp',
              'rtc': false,
              'cloud': false,
              'ts': 1793133476,
              'heap': 156640,
              'wifiRssi': -62,
              'uptime': 2550,
            },
            {
              'name': 'Hub',
              'location': {'lat': 49.89399719, 'lon': 20.60899925},
            },
          )
          ..describe = {
            'type': 'hub',
            'points': [
              {'key': 'devices', 'name': 'Urządzenia', 'kind': 'sensor', 'decimals': 0},
              {'key': 'online', 'name': 'Dostępne', 'kind': 'sensor', 'decimals': 0},
              {'key': 'running', 'name': 'Trwające sceny', 'kind': 'sensor', 'decimals': 0},
              {'key': 'automations', 'name': 'Automatyki', 'kind': 'sensor', 'decimals': 0},
              {'key': 'cloud', 'name': 'Chmura', 'kind': 'status'},
              {'key': 'runScene', 'name': 'Uruchom scenę', 'kind': 'action', 'access': 'control'},
            ],
          };
    final manager = _StubManager({'hub-51e96c': conn});
    final hub = DeviceHub(store: store, manager: manager, cloud: NoCloudAccess());
    await hub.load();
    await tester.pumpAndSettle();
    final c = hub.controller('hub-51e96c')!;
    await tester.pumpWidget(
      _app(
        store: store,
        manager: manager,
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: DeviceTile(device: device, controller: c, hub: hub),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Hub · 1/1 urządzeń'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tile-hub-51e96c')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Urządzenia: 1 z 1 dostępne'), findsOneWidget);
    expect(find.textContaining('49.89399719'), findsOneWidget);

    await tester.pumpWidget(
      _app(
        store: store,
        manager: manager,
        home: GenericDeviceScreen(controller: c),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    hub.dispose();
  });

  test('ikony: unikalne klucze, domyślne dla punktów i typów, JSON widżetu', () {
    expect(appIcons.map((i) => i.key).toSet().length, appIcons.length);
    expect(widgetIconKey(view: WidgetView.toggle, point: 'on2'), 'light');
    expect(widgetIconKey(view: WidgetView.status, point: 'in3'), 'button');
    expect(widgetIconKey(view: WidgetView.value, point: 'temp'), 'temperature');
    expect(widgetIconKey(view: WidgetView.thermostat), 'thermostat');
    expect(widgetIconKey(view: WidgetView.value, point: 'devices', type: DeviceType.hub), 'hub');
    expect(deviceIconKey(DeviceType.onOff), 'light');
    const w = DashWidget(id: 'w1', view: WidgetView.toggle, device: 'd', point: 'on', icon: 'ceiling');
    expect(DashWidget.fromJson(w.toJson()).icon, 'ceiling');
    expect(w.copyWith(clearIcon: true).toJson().containsKey('icon'), isFalse);
  });
}
