// Nazwy handlowe zegarów (kontrakt pkt 3e): Aura Solo / Duet / Radio według początku `fwId`. Skąd aplikacja zna
// `fwId` (mDNS, hub, chmura; z samego zegara - clock_local_test.dart) i gdzie pokazuje nazwę; nazwa nadana przez użytkownika zostaje.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/controllers/device_hub.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/data/connection_manager.dart';
import 'package:homeautomation/data/dashboard_store.dart';
import 'package:homeautomation/data/device_icons.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/errors.dart';
import 'package:homeautomation/data/local_endpoint.dart';
import 'package:homeautomation/data/pairing.dart';
import 'package:homeautomation/data/room_store.dart';
import 'package:homeautomation/data/thermostat_connection.dart';
import 'package:homeautomation/data/updates.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/firmware.dart';
import 'package:homeautomation/models/home.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/room.dart';
import 'package:homeautomation/provisioning/ble_transport.dart';
import 'package:homeautomation/provisioning/provisioner.dart';
import 'package:homeautomation/services.dart';
import 'package:homeautomation/ui/ble_setup_screen.dart';
import 'package:homeautomation/ui/devices_tab.dart';
import 'package:homeautomation/ui/pairing_screen.dart';
import 'package:homeautomation/ui/updates_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nsd/nsd.dart' as nsd;

import 'support/fake_prov_device.dart';
import 'support/memory_cloud_store.dart';

class _Discovery extends ThermostatDiscovery {
  _Discovery([this.devices = const []]);

  final List<DiscoveredDevice> devices;

  @override
  Stream<List<DiscoveredDevice>> watch() => Stream.value(devices);
}

/// Nic nie odpowiada - nazwy tylko z pamięci telefonu i z chmury.
class _Offline extends ConnectionManager {
  _Offline(DeviceStore store) : super(store: store, discovery: _Discovery());

  @override
  Future<DeviceConnection<S, C>> connectWith<S, C>(
    PairedDevice device,
    DeviceCodec<S, C> codec, {
    void Function(String step)? onStep,
  }) async => throw const NoRouteException('Brak połączenia.');

  @override
  Future<List<PairedDevice>> hubChildren() async => const [];
}

class _Ble extends ProvisioningBackend {
  _Ble(this.device);

  final FakeProvDevice device;

  @override
  bool get supported => true;
  @override
  Stream<List<ProvCandidate>> scan() => Stream.value([ProvCandidate('HA_${device.id}', -55)]);
  @override
  Future<ProvTransport> connect(ProvCandidate candidate) async => device;
}

class _NoRooms extends RoomStore {
  @override
  Stream<List<Room>> watch() => Stream.value(const []);
  @override
  Future<void> save(Room room) async {}
  @override
  Future<void> remove(String roomId) async {}
}

class _Updates implements UpdateBackend {
  @override
  Future<FirmwareManifest> manifest() async => FirmwareManifest.fromJson(const {'fw': {}});
  @override
  DateTime? get manifestFetchedAt => null;
  @override
  Future<List<UpdateTarget>> targets() async => const [
    UpdateTarget(id: 'zegar-1', name: 'Biurko', type: DeviceType.clock, fw: '0.12.6', fwId: 'deskclock-n16r8'),
    UpdateTarget(id: 'zegar-2', name: 'Aura Duet', type: DeviceType.clock, fw: '0.9.9', fwId: 'salonduo-n16r8'),
    UpdateTarget(id: 'zegar-3', name: 'Stary zegar', type: DeviceType.clock, fw: '0.1.0'),
  ];
  @override
  Future<List<HubUpdatesView>> hubs() async => const [
    HubUpdatesView(
      hubId: 'hub1',
      hubName: 'Hub',
      names: {'zegar-4': 'Salon', 'sw1': 'Taras'},
      updates: HubUpdates(
        devices: [
          HubUpdateEntry(id: 'zegar-4', fwId: 'salonclock-n16r8', current: '0.9.5'),
          HubUpdateEntry(id: 'sw1', fwId: 'switch4-s2mini', current: '1.3.0'),
        ],
      ),
    ),
  ];
  @override
  Future<void> applyHub(String hubId, List<String> ids) async {}
  @override
  Future<void> checkHub(String hubId) async {}
  @override
  Stream<UpdateProgress> update(UpdateTarget t, FirmwareRelease r) => const Stream.empty();
}

Widget _app(
  Widget home, {
  required DeviceStore store,
  ConnectionManager? manager,
  CloudAccess? cloud,
  ThermostatDiscovery? discovery,
  ProvisioningBackend? ble,
}) => Services(
  store: store,
  discovery: discovery ?? _Discovery(),
  manager: manager ?? _Offline(store),
  pairing: PairingService(store: store, clientName: () async => 'Pixel 8'),
  cloud: cloud ?? NoCloudAccess(),
  provisioning: ble ?? _Ble(FakeProvDevice(pop: 'x')),
  rooms: _NoRooms(),
  child: MaterialApp(home: home),
);

/// Zegar za hubem: lustro `info` pisze hub, bez `fwId`; jest w `devices/hub1/updates`.
MemoryCloudStore _cloud() => MemoryCloudStore()
  ..set('homes/h1/ownerUid', 'u1')
  ..set('homes/h1/deviceIndex', {
    'hub1': {'type': 'hub', 'name': 'Hub'},
    'zegar-1': {'type': 'clock', 'name': 'Biurko', 'via': 'hub1'},
    'zegar-2': {'type': 'clock', 'name': 'Półka', 'via': 'hub1'},
  })
  ..set('homes/h1/devices/hub1/info', {'type': 'hub', 'name': 'Hub', 'fwId': 'hub-eth'})
  ..set('homes/h1/devices/zegar-1/info', {'type': 'clock', 'name': 'Biurko', 'via': 'hub1'})
  ..set('homes/h1/devices/hub1/updates', {
    'devices': {
      'zegar-1': {'id': 'zegar-1', 'fwId': 'deskclock-n16r8', 'current': '0.12.6'},
    },
  });

void main() {
  test('nazwa handlowa po początku fwId; nieznany, inny typ i brak fwId - typ jak dotąd', () {
    expect(tradeName('salonclock-n16r8'), 'Aura Solo');
    expect(tradeName('salonduo-n16r8'), 'Aura Duet');
    expect(tradeName('deskclock-n8r2'), 'Aura Radio');
    for (final id in [null, '', 'salonclock', 'zegarpc-win', 'thermostat-wf43', 'ramka4-x', 'x-deskclock-n16r8']) {
      expect(tradeName(id), isNull, reason: '$id');
      expect(deviceTypeLabel(DeviceType.clock, id), 'Zegar');
    }
    expect(deviceTypeLabel(DeviceType.onOff, 'switch4-s2mini'), 'Włącznik');
  });

  test('zapis w telefonie: fwId zostaje, stary wpis bez fwId to „Zegar”, nazwa użytkownika bez zmian', () {
    const d = PairedDevice(id: 'zegar-1', name: 'Biurko', type: DeviceType.clock, fwId: 'deskclock-n16r8');
    final back = PairedDevice.fromJson(jsonDecode(jsonEncode(d.toJson())) as Json);
    expect((back.name, back.typeLabel, back.type), ('Biurko', 'Aura Radio', DeviceType.clock));
    expect(back.copyWith(name: 'Kuchnia').fwId, 'deskclock-n16r8');
    final old = PairedDevice.fromJson(const {'id': 'zegar-1', 'name': 'Biurko', 'type': 'clock'});
    expect((old.fwId, old.typeLabel), (null, 'Zegar'));
    expect(old.toJson().containsKey('fwId'), isFalse);
  });

  test('mDNS: fwId z TXT „fwid”', () {
    Uint8List txt(String s) => Uint8List.fromList(utf8.encode(s));
    final d = NsdThermostatDiscovery.fromService(
      nsd.Service(
        name: 'zegar-1',
        port: 80,
        addresses: [InternetAddress('192.168.1.20')],
        txt: {'id': txt('zegar-1'), 'type': txt('clock'), 'fwid': txt('salonduo-n16r8')},
      ),
    )!;
    expect((d.id, d.type, d.fwId), ('zegar-1', DeviceType.clock, 'salonduo-n16r8'));
  });

  test('zegar widziany tylko przez hub: fwId z listy aktualizacji huba; hub bez tej listy - „Zegar”', () async {
    for (final withUpdates in [true, false]) {
      final client = MockClient((r) async {
        http.Response json(Object v, [int code = 200]) =>
            http.Response(jsonEncode(v), code, headers: {'content-type': 'application/json'});
        return switch (r.url.path) {
          '/api/info' => json({'id': 'hub-1', 'type': 'hub', 'api': 2, 'fw': '1', 'name': 'Hub', 'paired': true}),
          '/api/devices' => json([
            {
              'id': 'zegar-1',
              'type': 'clock',
              'adapter': 'own',
              'host': '192.168.1.9',
              'name': 'Biurko',
              'mirror': true,
            },
          ]),
          '/api/updates' when withUpdates => json({
            'devices': [
              {'id': 'zegar-1', 'fwId': 'salonclock-n16r8', 'current': '0.9.5'},
            ],
          }),
          _ => json({'ok': false, 'error': 'not_found'}, 404),
        };
      });
      final store = MemoryDeviceStore();
      await store.saveDevice(
        const PairedDevice(
          id: 'hub-1',
          name: 'Hub',
          type: DeviceType.hub,
          access: AccessLevel.control,
          lastEndpoint: LocalEndpoint('192.168.1.5'),
        ),
      );
      await store.saveToken('hub-1', 'token-huba');
      final manager = ConnectionManager(
        store: store,
        discovery: _Discovery(),
        discoveryTimeout: const Duration(milliseconds: 50),
        httpClientFactory: () => client,
      );
      final d = (await manager.hubChildren()).single;
      expect((d.name, d.typeLabel), ('Biurko', withUpdates ? 'Aura Solo' : 'Zegar'));
    }
  });

  testWidgets('lista urządzeń z chmury: zegar za hubem z nazwą handlową, nieznany „Zegar”, nazwy użytkownika', (
    tester,
  ) async {
    DeviceIcons.instance = DeviceIcons(cache: MemoryTextCache());
    final access = TestCloudAccess(_cloud(), uid: 'u1')..homeOwnerUid = 'u1';
    final store = MemoryDeviceStore();
    // Sparowany w telefonie bez fwId - uzupełnia go chmura
    await store.saveDevice(const PairedDevice(id: 'zegar-1', name: 'Biurko', type: DeviceType.clock));
    final hub = DeviceHub(
      store: store,
      manager: _Offline(store),
      cloud: access,
      home: const Home(id: 'h1', name: 'Dom', ownerUid: 'u1'),
    );
    await tester.runAsync(hub.load);
    expect(hub.controller('zegar-1')!.device.typeLabel, 'Aura Radio');
    await tester.pumpWidget(
      _app(
        DevicesTab(hub: hub),
        store: store,
        cloud: access,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Biurko'), findsOneWidget);
    expect(find.text('Aura Radio'), findsOneWidget);
    expect(find.text('Półka'), findsOneWidget);
    expect(find.text('Zegar'), findsOneWidget);
    await tester.longPress(find.byKey(const Key('tile-zegar-1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Aura Radio · zegar-1 · '), findsOneWidget);
    hub.dispose();
  });

  testWidgets('dodawanie z sieci domowej: nazwa handlowa i id; bez fwid samo id jak dotąd', (tester) async {
    final found = _Discovery(const [
      DiscoveredDevice(
        id: 'zegar-1',
        type: DeviceType.clock,
        endpoint: LocalEndpoint('192.168.1.20'),
        fw: '0.9.9',
        fwId: 'salonduo-n16r8',
      ),
      DiscoveredDevice(id: 'zegar-2', type: DeviceType.clock, endpoint: LocalEndpoint('192.168.1.21'), fw: '0.1.0'),
    ]);
    await tester.pumpWidget(_app(const PairingScreen(), store: MemoryDeviceStore(), discovery: found));
    await tester.pump();
    await tester.pump();
    expect(find.text('Aura Duet'), findsOneWidget);
    expect(find.textContaining('zegar-1 · 192.168.1.20'), findsOneWidget);
    expect(find.text('zegar-2'), findsOneWidget);
    expect(find.textContaining('zegar-2 · '), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('aktualizacje: nazwa handlowa przed wersją, bez powtarzania i bez zmian dla innych', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: UpdatesScreen(backend: _Updates(), hubRefresh: const Duration(hours: 1)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Biurko'), findsOneWidget);
    expect(find.textContaining('Aura Radio · Wersja 0.12.6'), findsOneWidget);
    expect(find.text('Aura Duet'), findsOneWidget);
    expect(find.textContaining('Aura Duet · '), findsNothing);
    expect(find.textContaining('Wersja 0.1.0 - firmware nie podaje'), findsOneWidget);
    expect(find.text('Aura Solo · Wersja 0.9.5'), findsOneWidget);
    expect(find.text('Wersja 1.3.0'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('podsumowanie po dodaniu: nazwa handlowa, a w tytule nazwa użytkownika', (tester) async {
    final device = FakeProvDevice(
      pop: 'ab12cd34',
      id: 'zegar-ab12cd',
      type: 'clock',
      networks: const [FakeNetwork('Dom', -45, password: 'tajne123')],
      connectPolls: 1,
    );
    final store = MemoryDeviceStore();
    await store.saveDevice(
      const PairedDevice(id: 'zegar-ab12cd', name: 'Salon', type: DeviceType.clock, fwId: 'salonclock-n16r8'),
    );
    Future<void> until(Finder f) async {
      for (var i = 0; i < 120 && f.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(f, findsWidgets);
    }

    await tester.pumpWidget(_app(const BleSetupScreen(), store: store, ble: _Ble(device)));
    await until(find.byKey(const Key('ble-zegar-ab12cd')));
    await tester.tap(find.byKey(const Key('ble-zegar-ab12cd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('pop')), 'ab12cd34');
    await tester.tap(find.byKey(const Key('popNext')));
    await until(find.byKey(const Key('wifi-Dom')));
    await tester.tap(find.byKey(const Key('wifi-Dom')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('wifiPassword')), 'tajne123');
    await tester.tap(find.byKey(const Key('wifiJoin')));
    await until(find.byKey(const Key('bleDone')));
    expect(find.text('Gotowe: Salon'), findsOneWidget);
    expect(find.textContaining('Aura Solo · zegar-ab12cd'), findsOneWidget);
  });
}
