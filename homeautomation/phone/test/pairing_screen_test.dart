// „Parowanie kodem”: opis mówi, gdzie szukać kodu - ekran urządzenia, dziennik huba albo naklejka (pkt 2 kontraktu).

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/data/connection_manager.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/local_endpoint.dart';
import 'package:homeautomation/data/pairing.dart';
import 'package:homeautomation/data/room_store.dart';
import 'package:homeautomation/models/room.dart';
import 'package:homeautomation/provisioning/ble_transport.dart';
import 'package:homeautomation/provisioning/provisioner.dart';
import 'package:homeautomation/services.dart';
import 'package:homeautomation/ui/pairing_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredDevice>> watch() => const Stream.empty();
}

class _NoRooms extends RoomStore {
  @override
  Stream<List<Room>> watch() => Stream.value(const []);
  @override
  Future<void> save(Room room) async {}
  @override
  Future<void> remove(String roomId) async {}
}

class _NoBle extends ProvisioningBackend {
  @override
  bool get supported => false;
  @override
  Stream<List<ProvCandidate>> scan() => const Stream.empty();
  @override
  Future<ProvTransport> connect(ProvCandidate candidate) => throw UnimplementedError();
}

/// Ekran kodu urządzenia, które pod adresem przedstawia się jako [info].
Future<void> _codeStep(WidgetTester tester, Map<String, Object?> info) async {
  http.Response json(Object body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
  // Zegar odliczania ekranu ma zniknąć także wtedy, gdy test nie przejdzie.
  addTearDown(() => tester.pumpWidget(const SizedBox()));
  final store = MemoryDeviceStore();
  await tester.pumpWidget(
    Services(
      store: store,
      discovery: _NoDiscovery(),
      manager: ConnectionManager(store: store, discovery: _NoDiscovery()),
      pairing: PairingService(
        store: store,
        httpClientFactory: () => MockClient(
          (r) async => switch (r.url.path) {
            '/api/info' => json({'fw': '1.0.0', 'api': 1, 'paired': true, ...info}),
            '/api/pair/start' => json({'ok': true, 'expiresIn': 120}),
            _ => http.Response('', 404),
          },
        ),
      ),
      cloud: NoCloudAccess(),
      provisioning: _NoBle(),
      rooms: _NoRooms(),
      child: const MaterialApp(home: PairingScreen(initialEndpoint: LocalEndpoint('192.168.1.20'))),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  expect(find.byKey(const Key('pairCode')), findsOneWidget);
}

void main() {
  testWidgets('hub nie ma ekranu: kod 6 cyfr jest w jego dzienniku', (tester) async {
    await _codeStep(tester, {'id': 'hub-abc123', 'type': 'hub', 'name': 'Hub'});
    expect(find.textContaining('Diagnostyka → Dziennik'), findsOneWidget);
    expect(find.textContaining('Na ekranie urządzenia'), findsNothing);
    expect(tester.widget<TextField>(find.byKey(const Key('pairCode'))).maxLength, 6);
  });

  testWidgets('urządzenie z ekranem: kod jest na ekranie', (tester) async {
    await _codeStep(tester, {'id': 'zegar-abc123', 'type': 'clock', 'name': 'Zegar'});
    expect(find.textContaining('Na ekranie urządzenia'), findsOneWidget);
    expect(find.textContaining('Dziennik'), findsNothing);
  });

  testWidgets('urządzenie z kodem PoP: 8 znaków z naklejki', (tester) async {
    await _codeStep(tester, {'id': 'swiatlo-abc123', 'type': 'light', 'name': 'Lampa', 'pair': 'pop'});
    expect(find.textContaining('z jego naklejki'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('pairCode'))).maxLength, 8);
  });
}
