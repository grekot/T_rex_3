// „Usuń z domu” (właściciel): urządzenie z listy domu w chmurze, także martwe (np. zegar po resecie fabrycznym) -
// znika `deviceIndex/{id}`, lustro `devices/{id}` i wiązanie konta `deviceAccounts/{uid} = id`; sparowane w telefonie
// traci też token; urządzenie w hubie poza siecią domową zostaje w hubie (komunikat). Domownik opcji nie ma.

import 'dart:async';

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
import 'package:homeautomation/data/pairing.dart';
import 'package:homeautomation/data/room_store.dart';
import 'package:homeautomation/data/thermostat_connection.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/home.dart';
import 'package:homeautomation/models/room.dart';
import 'package:homeautomation/provisioning/ble_transport.dart';
import 'package:homeautomation/provisioning/provisioner.dart';
import 'package:homeautomation/services.dart';
import 'package:homeautomation/ui/devices_tab.dart';

import 'support/memory_cloud_store.dart';

class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredDevice>> watch() => const Stream.empty();
}

class _NoBle extends ProvisioningBackend {
  @override
  bool get supported => false;
  @override
  Stream<List<ProvCandidate>> scan() => const Stream.empty();
  @override
  Future<ProvTransport> connect(ProvCandidate candidate) => throw UnimplementedError();
}

/// Żadne urządzenie nie odpowiada (zegar po resecie, poza domem) - od razu błąd połączenia.
class _Offline extends ConnectionManager {
  _Offline(DeviceStore store) : super(store: store, discovery: _NoDiscovery());

  @override
  Future<DeviceConnection<S, C>> connectWith<S, C>(
    PairedDevice device,
    DeviceCodec<S, C> codec, {
    void Function(String step)? onStep,
  }) async => throw const NoRouteException('Brak połączenia.');

  @override
  Future<List<PairedDevice>> hubChildren() async => const [];
}

class _Rooms extends RoomStore {
  _Rooms(this.rooms);

  List<Room> rooms;
  final _changes = StreamController<List<Room>>.broadcast();

  @override
  Stream<List<Room>> watch() async* {
    yield rooms;
    yield* _changes.stream;
  }

  @override
  Future<void> save(Room room) async {
    rooms = [for (final r in rooms) r.id == room.id ? room : r];
    _changes.add(rooms);
  }

  @override
  Future<void> remove(String roomId) async {}
}

MemoryCloudStore _cloud() => MemoryCloudStore()
  ..set('homes/h1/ownerUid', 'u1')
  ..set('homes/h1/deviceIndex', {
    'zegar-3cf5fc': {'type': 'clock', 'name': 'Zegar salon'},
    'swiatlo-1': {'type': 'switch', 'name': 'Taras', 'via': 'hub1'},
    'termostat-ab12cd': {'type': 'thermostat', 'name': 'Salon'},
  })
  ..set('homes/h1/devices/zegar-3cf5fc/info', {'type': 'clock', 'name': 'Zegar salon', 'fw': '0.9.0'})
  ..set('homes/h1/deviceAccounts', {'acc-zegar': 'zegar-3cf5fc', 'acc-termostat': 'termostat-ab12cd'});

Future<(DeviceHub, MemoryDeviceStore, _Rooms)> _pump(
  WidgetTester tester,
  MemoryCloudStore cloud, {
  String uid = 'u1',
}) async {
  DeviceIcons.instance = DeviceIcons(cache: MemoryTextCache());
  final store = MemoryDeviceStore();
  await store.saveDevice(const PairedDevice(id: 'termostat-ab12cd', name: 'Salon'));
  await store.saveToken('termostat-ab12cd', 'tok');
  final rooms = _Rooms([
    const Room(id: 'r1', name: 'Salon', order: 0, devices: ['zegar-3cf5fc', 'termostat-ab12cd']),
  ]);
  final access = TestCloudAccess(cloud, uid: uid)..homeOwnerUid = 'u1';
  final manager = _Offline(store);
  final hub = DeviceHub(
    store: store,
    manager: manager,
    cloud: access,
    home: const Home(id: 'h1', name: 'Dom', ownerUid: 'u1'),
  );
  await tester.runAsync(hub.load);
  await tester.pumpWidget(
    Services(
      store: store,
      discovery: _NoDiscovery(),
      manager: manager,
      pairing: PairingService(store: store),
      cloud: access,
      provisioning: _NoBle(),
      rooms: rooms,
      child: MaterialApp(home: DevicesTab(hub: hub)),
    ),
  );
  await tester.pumpAndSettle();
  return (hub, store, rooms);
}

Future<void> _menu(WidgetTester tester, String id) async {
  await tester.longPress(find.byKey(Key('tile-$id')));
  await tester.pumpAndSettle();
}

void main() {
  test('removeDeviceFromHome: deviceIndex, lustro i konto urządzenia - tylko tego', () async {
    final cloud = _cloud();
    await removeDeviceFromHome(cloud, 'h1', 'zegar-3cf5fc');
    expect(cloud.get('homes/h1/deviceIndex/zegar-3cf5fc'), isNull);
    expect(cloud.get('homes/h1/devices/zegar-3cf5fc'), isNull);
    expect(cloud.get('homes/h1/deviceAccounts'), {'acc-termostat': 'termostat-ab12cd'});
    expect((cloud.get('homes/h1/deviceIndex') as Map).keys, containsAll(['swiatlo-1', 'termostat-ab12cd']));
  });

  testWidgets('właściciel: martwy zegar z chmury - „Usuń z domu”, potwierdzenie, znika z listy i z pokoju', (
    tester,
  ) async {
    final cloud = _cloud();
    final (hub, _, rooms) = await _pump(tester, cloud);
    expect(find.byKey(const Key('tile-zegar-3cf5fc')), findsOneWidget);
    await _menu(tester, 'zegar-3cf5fc');
    expect(find.text('Usuń z telefonu'), findsNothing, reason: 'nie jest sparowany w tym telefonie');
    await tester.ensureVisible(find.byKey(const Key('removeFromHome')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('removeFromHome')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('removeFromHomeDialog')), findsOneWidget);
    expect(find.byKey(const Key('removeFromHub')), findsNothing, reason: 'poza hubem');
    await tester.tap(find.byKey(const Key('removeFromHomeOk')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(cloud.get('homes/h1/deviceIndex/zegar-3cf5fc'), isNull);
    expect(cloud.get('homes/h1/devices/zegar-3cf5fc'), isNull);
    expect(cloud.get('homes/h1/deviceAccounts/acc-zegar'), isNull);
    expect(find.byKey(const Key('tile-zegar-3cf5fc')), findsNothing);
    expect(rooms.rooms.single.devices, ['termostat-ab12cd']);
    expect(find.text('Usunięto „Zegar salon” z domu.'), findsOneWidget);
    hub.dispose();
  });

  testWidgets('w hubie poza siecią domową: informacja, że zostaje w hubie; anuluj - nic nie znika', (tester) async {
    final cloud = _cloud();
    final (hub, _, _) = await _pump(tester, cloud);
    await _menu(tester, 'swiatlo-1');
    await tester.ensureVisible(find.byKey(const Key('removeFromHome')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('removeFromHome')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('removeHubNote')), findsOneWidget);
    expect(find.byKey(const Key('removeFromHub')), findsNothing);
    await tester.tap(find.text('Anuluj'));
    await tester.pumpAndSettle();
    expect(cloud.get('homes/h1/deviceIndex/swiatlo-1'), isNotNull);
    hub.dispose();
  });

  testWidgets('sparowany w telefonie: obie opcje; „Usuń z domu” kasuje też token', (tester) async {
    final cloud = _cloud();
    final (hub, store, _) = await _pump(tester, cloud);
    await _menu(tester, 'termostat-ab12cd');
    expect(find.text('Usuń z telefonu'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('removeFromHome')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('removeFromHome')));
    await tester.pumpAndSettle();
    expect(find.text('Usunę je też z tego telefonu (token).'), findsOneWidget);
    await tester.tap(find.byKey(const Key('removeFromHomeOk')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(await tester.runAsync(store.devices), isEmpty);
    expect(cloud.get('homes/h1/deviceAccounts'), {'acc-zegar': 'zegar-3cf5fc'});
    expect(find.byKey(const Key('tile-termostat-ab12cd')), findsNothing);
    hub.dispose();
  });

  testWidgets('domownik: bez „Usuń z domu”', (tester) async {
    final cloud = _cloud()..set('homes/h1/members/u2', {'name': 'Kasia'});
    final (hub, _, _) = await _pump(tester, cloud, uid: 'u2');
    await _menu(tester, 'zegar-3cf5fc');
    expect(find.byKey(const Key('removeFromHome')), findsNothing);
    hub.dispose();
  });
}
