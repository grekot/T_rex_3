// Wymiana huba (kontrakt pkt 11 „Kopia konfiguracji”): kopia z `hubBackups`, `POST /api/backup/restore`, przepisanie
// `deviceIndex/{id}/via` i odwołań do starego id, usunięcie starego huba. Para jak u użytkownika:
// hub-51e96c → hub-885188.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/controllers/device_hub.dart';
import 'package:homeautomation/data/backup_key.dart';
import 'package:homeautomation/data/connection_manager.dart';
import 'package:homeautomation/data/dashboard_store.dart';
import 'package:homeautomation/data/device_hub_lookup.dart';
import 'package:homeautomation/data/device_icons.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/errors.dart';
import 'package:homeautomation/data/hub_api.dart';
import 'package:homeautomation/data/hub_replace.dart';
import 'package:homeautomation/data/local_api.dart';
import 'package:homeautomation/data/local_endpoint.dart';
import 'package:homeautomation/data/pairing.dart';
import 'package:homeautomation/data/room_store.dart';
import 'package:homeautomation/data/thermostat_connection.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/home.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/room.dart';
import 'package:homeautomation/provisioning/ble_transport.dart';
import 'package:homeautomation/provisioning/provisioner.dart';
import 'package:homeautomation/services.dart';
import 'package:homeautomation/ui/hub_replace_screen.dart';
import 'package:homeautomation/ui/secret_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/memory_cloud_store.dart';
import 'support/until.dart';

const _old = 'hub-51e96c', _new = 'hub-885188';
const _secret = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2';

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
  @override
  Stream<List<Room>> watch() => Stream.value(const []);
  @override
  Future<void> save(Room room) async {}
  @override
  Future<void> remove(String roomId) async {}
}

/// Dom: stary hub z kopią i trzema urządzeniami (jedno spoza kopii), nowy hub, odwołania do starego id.
MemoryCloudStore _cloud() => MemoryCloudStore()
  ..set('homes/h1/ownerUid', 'u1')
  ..set('homes/h1/deviceIndex', {
    _old: {'type': 'hub', 'name': 'Hub stary'},
    _new: {'type': 'hub', 'name': 'Hub Ethernet'},
    'swiatlo-79cfe4': {'type': 'switch', 'name': 'Schody', 'via': _old},
    'shelly-1': {'type': 'switch', 'name': 'Taras', 'via': _old},
    'ble-8856a677b836': {'type': 'sensor', 'name': 'Salon czerwony', 'via': _old},
    'termostat-ab12cd': {'type': 'thermostat', 'name': 'Salon'},
    // Jak u użytkownika 2026-12-11: zegar z kopii bez `via`, czujnik z `via` innego huba - też muszą przejść.
    'zegar-a32af8': {'type': 'clock', 'name': 'Biurko'},
    'ble-112233445566': {'type': 'sensor', 'name': 'Ogród', 'via': 'hub-gone'},
  })
  ..set('homes/h1/deviceAccounts', {'acc-old': _old, 'acc-new': _new})
  ..set('homes/h1/devices/$_old/info', {'type': 'hub'})
  ..set('homes/h1/hubBackups/$_old', {
    'ts': 1796000000,
    'fw': '0.3.44',
    'data': {
      'v': 1,
      'hub': _old,
      'config': {
        'name': 'Hub',
        'location': {'lat': 49.89, 'lon': 20.61},
      },
      'devices': {
        'swiatlo-79cfe4': {'adapter': 'ownNode', 'host': '192.168.68.127', 'type': 'switch', 'token': _secret},
        'shelly-1': {'adapter': 'shelly', 'host': '192.168.68.140', 'name': 'Taras', 'password': 'tajne-haslo'},
        'zegar-a32af8': {'adapter': 'ownNode', 'host': '192.168.68.129', 'type': 'clock', 'token': _secret},
      },
    },
  })
  ..set('homes/h1/dashboards/d1', {
    'name': 'Dom',
    'widgets': [
      {'id': 'w1', 'device': _old, 'point': 'weather'},
      {'id': 'w2', 'device': 'termostat-ab12cd'},
    ],
  })
  ..set('users/u1/dashboards/h1/p1', {
    'name': 'Mój',
    'widgets': [
      {'id': 'w3', 'device': _old, 'point': 'forecast'},
    ],
  })
  ..set('homes/h1/dashboards/d2', {'name': 'Bez huba', 'widgets': const []})
  ..set('homes/h1/automations/a1', {
    'name': 'Mróz',
    'when': [
      {'device': _old, 'point': 'weather.tMin24h', 'lt': 0},
    ],
    'updatedAt': 1,
  })
  ..set('homes/h1/automations/a2', {'name': 'Inna', 'when': const [], 'updatedAt': 1})
  ..set('homes/h1/remotes/r1', {'kind': 'watch', 'hub': _old, 'ownerUid': 'u1'})
  ..set('homes/h1/access/u2', {'_all': 'control', _old: 'view'});

HubReplace _replace(MemoryCloudStore cloud) =>
    HubReplace(store: cloud, homeId: 'h1', uid: 'u1', clock: () => DateTime.fromMillisecondsSinceEpoch(5000));

void main() {
  test('podmiana id w treści: wartości, listy, zagnieżdżenia - bez kluczy i podobnych napisów', () {
    final (v, n) = replaceIdDeep(
      {
        'device': _old,
        _old: 'klucz zostaje',
        'list': [_old, '$_old-x', 3],
        'deep': {'hub': _old},
      },
      _old,
      _new,
    );
    expect(n, 3);
    expect(v, {
      'device': _new,
      _old: 'klucz zostaje',
      'list': [_new, '$_old-x', 3],
      'deep': {'hub': _new},
    });
  });

  test('kopia z chmury: data, urządzenia bez poświadczeń, rozmiar; brak kopii', () async {
    final r = _replace(_cloud());
    final b = (await r.backup(_old))!;
    expect((b.fw, b.at, b.devices.length), ('0.3.44', DateTime.fromMillisecondsSinceEpoch(1796000000 * 1000), 3));
    expect(b.devices.first, (id: 'shelly-1', name: 'Taras', adapter: 'shelly', type: null));
    expect(b.devices.toString(), isNot(contains(_secret)));
    expect(b.devices.toString(), isNot(contains('tajne-haslo')));
    expect(b.bytes, lessThan(hubRestoreMaxBytes));
    expect(await r.backup(_new), isNull);
  });

  test(
    'via: także urządzenia z kopii i z listy nowego huba (puste / inne via), bez hubów i już przeniesionych',
    () async {
      final cloud = _cloud();
      final r = _replace(cloud);
      final also = ['zegar-a32af8', 'ble-112233445566', _old, 'nieznane-1'];
      expect(await r.devicesToMove(_old, _new, also: also), [
        'ble-112233445566',
        'ble-8856a677b836',
        'shelly-1',
        'swiatlo-79cfe4',
        'zegar-a32af8',
      ]);
      expect(await r.rewriteVia(_old, _new, also: also), 5);
      expect(cloud.get('homes/h1/deviceIndex/nieznane-1'), isNull, reason: 'nie zakłada nowych wpisów');
      expect(cloud.get('homes/h1/deviceIndex/$_old/via'), isNull, reason: 'hub nie dostaje via');
      expect(await r.devicesToMove(_old, _new, also: also), isEmpty);
    },
  );

  test('który hub ma urządzenie: lista huba w domu, jedyny hub, zapamiętany tylko gdy jest w domu', () async {
    final cloud = _cloud();
    final store = MemoryDeviceStore();
    for (final id in [_old, _new]) {
      await store.saveDevice(
        PairedDevice(id: id, name: 'Hub', type: DeviceType.hub, lastEndpoint: const LocalEndpoint('192.168.1.5')),
      );
      await store.saveToken(id, 'tok-$id');
    }
    Future<List<String>> list(PairedDevice h, String token) async {
      expect(token, 'tok-${h.id}');
      if (h.id == _old) throw const ThermostatException('stary hub wyłączony');
      return ['zegar-a32af8'];
    }

    Future<String?> find(String id, {String? remembered, Future<List<String>> Function(PairedDevice, String)? l}) =>
        findDeviceHub(cloud: cloud, homeId: 'h1', store: store, deviceId: id, remembered: remembered, listDevices: l);

    expect(
      await find('zegar-a32af8', remembered: _old, l: list),
      _new,
      reason: 'nowy hub ma go na liście',
    );
    // Dwa huby w domu, żaden nie odpowiada: zapamiętany, jeśli jest w domu; inaczej nie wiadomo.
    Future<List<String>> none(PairedDevice h, String t) async => throw const ThermostatException('poza domem');
    expect(await find('shelly-1', remembered: _old, l: none), _old);
    expect(await find('shelly-1', remembered: 'hub-gone', l: none), isNull);
    // Stary hub usunięty z domu - jedyny hub w domu.
    await _replace(cloud).forgetOld(_old, deleteBackup: false);
    expect(await find('shelly-1', remembered: _old, l: none), _new);
  });

  test('via: wszystkie urządzenia starego huba (także spoza kopii) → nowy, reszta bez zmian', () async {
    final cloud = _cloud();
    final r = _replace(cloud);
    expect(await r.devicesVia(_old), ['ble-8856a677b836', 'shelly-1', 'swiatlo-79cfe4']);
    expect(await r.rewriteVia(_old, _new), 3);
    expect(await r.devicesVia(_new), ['ble-8856a677b836', 'shelly-1', 'swiatlo-79cfe4']);
    expect(cloud.get('homes/h1/deviceIndex/swiatlo-79cfe4'), {'type': 'switch', 'name': 'Schody', 'via': _new});
    expect(cloud.get('homes/h1/deviceIndex/termostat-ab12cd/via'), isNull);
    expect(await r.rewriteVia(_old, _new), 0, reason: 'drugi raz nic - bezpieczne powtórzenie');
  });

  test('odwołania: pulpity (wspólne i moje), automatyki z nowym updatedAt, piloty, dostęp domowników', () async {
    final cloud = _cloud();
    final rep = await _replace(cloud).rewriteReferences(_old, _new);
    expect((rep.dashboards, rep.automations, rep.scenes, rep.remotes, rep.access), (2, 1, 0, 1, 1));
    expect((cloud.get('homes/h1/dashboards/d1/widgets') as List).first, {
      'id': 'w1',
      'device': _new,
      'point': 'weather',
    });
    expect(((cloud.get('users/u1/dashboards/h1/p1/widgets') as List).first as Map)['device'], _new);
    expect(cloud.get('homes/h1/automations/a1/updatedAt'), 5000, reason: 'hub weźmie nowszą wersję');
    expect(((cloud.get('homes/h1/automations/a1/when') as List).first as Map)['device'], _new);
    expect(cloud.get('homes/h1/automations/a2/updatedAt'), 1);
    expect(cloud.get('homes/h1/remotes/r1/hub'), _new);
    expect(cloud.get('homes/h1/access/u2'), {'_all': 'control', _old: 'view', _new: 'view'});
  });

  test('stary hub z domu: wpis, lustro i konto; kopia tylko na życzenie', () async {
    final cloud = _cloud();
    await _replace(cloud).forgetOld(_old, deleteBackup: false);
    expect(cloud.get('homes/h1/deviceIndex/$_old'), isNull);
    expect(cloud.get('homes/h1/devices/$_old'), isNull);
    expect(cloud.get('homes/h1/deviceAccounts'), {'acc-new': _new});
    expect(cloud.get('homes/h1/hubBackups/$_old'), isNotNull);
    await _replace(cloud).forgetOld(_old, deleteBackup: true);
    expect(cloud.get('homes/h1/hubBackups/$_old'), isNull);
  });

  group('POST /api/backup/restore', () {
    HubApi api(int status, Object body, {List<http.Request>? seen}) => HubApi(
      LocalApi(
        const LocalEndpoint('192.168.68.131'),
        token: 't',
        client: MockClient((r) async {
          seen?.add(r);
          return http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});
        }),
      ),
    );

    test('wynik: urządzenia, konfiguracja, pominięte z powodem', () async {
      final seen = <http.Request>[];
      final r = await api(200, {
        'ok': true,
        'devices': 1,
        'config': true,
        'scenes': 0,
        'automations': 0,
        'skipped': {'swiatlo-79cfe4': 'token'},
      }, seen: seen).restoreBackup({'v': 1, 'devices': {}});
      expect((r.devices, r.config), (1, true));
      expect(r.skipped, {'swiatlo-79cfe4': 'token'});
      expect(describeRestoreSkip('token'), 'brak tokenu węzła');
      expect((seen.single.method, seen.single.url.path), ('POST', '/api/backup/restore'));
      expect(seen.single.headers['Authorization'], 'Bearer t');
    });

    test('błędy: 413, zły format, za duża kopia jeszcze przed wysłaniem', () async {
      await expectLater(
        api(413, {'error': 'too_large'}).restoreBackup({'v': 1}),
        throwsA(
          isA<ThermostatException>().having((e) => e.message, 'm', contains('Zaktualizuj go (co najmniej do 0.3.56)')),
        ),
      );
      await expectLater(
        api(400, {'error': 'version'}).restoreBackup({'v': 9}),
        throwsA(isA<ThermostatException>().having((e) => e.message, 'm', contains('wersja kopii'))),
      );
      final seen = <http.Request>[];
      await expectLater(
        api(200, {'ok': true}, seen: seen).restoreBackup({'pad': 'x' * (hubRestoreMaxBytes + 1)}),
        throwsA(isA<ThermostatException>().having((e) => e.message, 'm', contains('najwyżej 1280 kB'))),
      );
      expect(seen, isEmpty);
    });

    // Kopia ponad 64 kB: hub od 0.3.56 ją przyjmie, starszy - komunikat o aktualizacji, bez wysyłania.
    for (final (fw, sent) in [('0.3.56', true), ('0.3.68', true), ('0.3.55', false), (null, true)]) {
      test('kopia ponad 64 kB, nowy hub w wersji $fw', () async {
        final seen = <String>[];
        final api = HubApi(
          LocalApi(
            const LocalEndpoint('192.168.68.131'),
            token: 't',
            client: MockClient((r) async {
              seen.add('${r.method} ${r.url.path}');
              final info = r.url.path == '/api/info';
              if (info && fw == null) return http.Response('', 500);
              return http.Response(
                jsonEncode(
                  info ? {'id': _new, 'name': 'Hub', 'fw': fw, 'api': 1} : {'ok': true, 'devices': 2, 'remotes': 1},
                ),
                200,
              );
            }),
          ),
        );
        final data = {'v': 1, 'pad': 'x' * 100000};
        if (sent) {
          final r = await api.restoreBackup(data);
          expect((r.devices, r.remotes), (2, 1));
          expect(seen, ['GET /api/info', 'POST /api/backup/restore']);
        } else {
          await expectLater(
            api.restoreBackup(data),
            throwsA(isA<ThermostatException>().having((e) => e.message, 'm', contains('Nowy hub ma wersję 0.3.55'))),
          );
          expect(seen, ['GET /api/info']);
        }
      });
    }

    test('przez internet: ok. 48 kB, limit z rozmiaru po odszyfrowaniu', () {
      final big = {'pad': 'x' * 70000};
      expect(restoreSizeProblem({'pad': 'x' * 60000}, remote: true), isNull);
      expect(restoreSizeProblem(big, remote: true), contains('Zrób to w domu'));
      expect(restoreSizeProblem(big, remote: false), isNull);
      expect(restoreSizeProblem({'pad': 'x' * hubRestoreMaxBytes}, remote: false), contains('1280 kB'));
      // Cudzysłowy w treści zajmują po zapakowaniu dwa znaki.
      expect(restoreSizeProblem({'pad': List.filled(12000, 'ab')}, remote: true), contains('Zrób to w domu'));
    });
  });

  // Klucze zegarków i pilotów przechodzą z kopii: ekran nie każe ich parować, chyba że nowy hub któregoś nie ma.
  for (final (name, inCopy, result, before, again) in [
    ('wszystkie przeszły', 2, const HubRestoreResult(remotes: 2), '(2) przejdą na nowy hub bez ponownego', false),
    (
      'jeden pominięty',
      2,
      const HubRestoreResult(remotes: 1, skipped: {'remote:zegarek-1': 'slot'}),
      '(2) przejdą na nowy hub bez ponownego',
      true,
    ),
    ('nowy hub ich nie zna', 1, const HubRestoreResult(), '(1) przejdą na nowy hub bez ponownego', true),
    ('kopia sprzed 0.3.56', null, const HubRestoreResult(), 'nie ma zegarków i pilotów', true),
  ]) {
    testWidgets('ekran: zegarki i piloty - $name', (tester) async {
      tester.view.physicalSize = const Size(1200, 4500);
      addTearDown(tester.view.reset);
      DeviceIcons.instance = DeviceIcons(cache: MemoryTextCache());
      final cloud = _cloud();
      if (inCopy != null) {
        cloud.set('homes/h1/hubBackups/$_old/data/remotes', {
          for (var i = 1; i <= inCopy; i++) 'zegarek-$i': {'kind': 'watch', 'slot': i, 'key': _secret},
        });
      }
      final store = MemoryDeviceStore();
      await store.saveDevice(const PairedDevice(id: _new, name: 'Hub Ethernet', type: DeviceType.hub));
      final manager = _Offline(store);
      final access = TestCloudAccess(cloud, uid: 'u1')..homeOwnerUid = 'u1';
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
          rooms: _Rooms(),
          child: MaterialApp(
            home: HubReplaceScreen(
              newHub: hub.controller(_new)!,
              hub: hub,
              replace: _replace(cloud),
              newHubDevices: () async => const [],
              restore: (_) async => result,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('hubReplaceOld-$_old')));
      await tester.runAsync(turns);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(const Key('hubReplaceNotes'))).data, contains(before));
      await tester.ensureVisible(find.byKey(const Key('hubReplaceRun')));
      await tester.tap(find.byKey(const Key('hubReplaceRun')));
      await tester.runAsync(turns);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('hubReplaceTurnOff')), findsOneWidget);
      expect(find.text('Działają z nowym hubem bez ponownego parowania.'), findsNWidgets(result.remotes > 0 ? 1 : 0));
      expect(find.byKey(const Key('hubReplacePairAgain')), findsNWidgets(again ? 1 : 0));
      expect(find.textContaining('Pominięte urządzenia dodasz'), findsNothing, reason: 'zegarek to nie urządzenie');
      if (result.skipped.isNotEmpty) expect(find.textContaining('Pominięte: zegarek-1 - jego numer'), findsOneWidget);
      expect(find.textContaining(_secret), findsNothing);
      hub.dispose();
    });
  }

  testWidgets('ekran: kopia za duża na drogę przez internet - przycisk wyłączony, w domu się da', (tester) async {
    DeviceIcons.instance = DeviceIcons(cache: MemoryTextCache());
    final cloud = _cloud()..set('homes/h1/hubBackups/$_old/data/pad', 'x' * 70000);
    final store = MemoryDeviceStore();
    await store.saveDevice(const PairedDevice(id: _new, name: 'Hub Ethernet', type: DeviceType.hub));
    final manager = _Offline(store);
    final access = TestCloudAccess(cloud, uid: 'u1')..homeOwnerUid = 'u1';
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
        rooms: _Rooms(),
        child: MaterialApp(
          home: HubReplaceScreen(newHub: hub.controller(_new)!, hub: hub, replace: _replace(cloud)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('hubReplaceOld-$_old')));
    await tester.runAsync(turns);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('hubReplaceTooBig'))).data, contains('Zrób to w domu'));
    expect(tester.widget<ButtonStyleButton>(find.byKey(const Key('hubReplaceRun'))).onPressed, isNull);
    hub.dispose();
  });

  testWidgets('ekran: wybór starego huba, kopia, przeniesienie, wyłącz stary, usunięcie z domu z kopią', (
    tester,
  ) async {
    DeviceIcons.instance = DeviceIcons(cache: MemoryTextCache());
    final cloud = _cloud();
    final store = MemoryDeviceStore();
    await store.saveDevice(const PairedDevice(id: _new, name: 'Hub Ethernet', type: DeviceType.hub));
    await store.saveDevice(const PairedDevice(id: _old, name: 'Hub stary', type: DeviceType.hub));
    await store.saveDevice(const PairedDevice(id: 'swiatlo-79cfe4', name: 'Schody', type: DeviceType.onOff, via: _old));
    final access = TestCloudAccess(cloud, uid: 'u1')..homeOwnerUid = 'u1';
    final manager = _Offline(store);
    final hub = DeviceHub(
      store: store,
      manager: manager,
      cloud: access,
      home: const Home(id: 'h1', name: 'Dom', ownerUid: 'u1'),
    );
    await tester.runAsync(hub.load);
    expect(canReplaceHub(hub, _new), isTrue);
    final restored = <Json>[];
    await tester.pumpWidget(
      Services(
        store: store,
        discovery: _NoDiscovery(),
        manager: manager,
        pairing: PairingService(store: store),
        cloud: access,
        provisioning: _NoBle(),
        rooms: _Rooms(),
        child: MaterialApp(
          home: HubReplaceScreen(
            newHub: hub.controller(_new)!,
            hub: hub,
            replace: _replace(cloud),
            newHubDevices: () async => ['ble-112233445566', 'zegar-a32af8', 'swiatlo-79cfe4'],
            restore: (data) async {
              restored.add(data);
              return const HubRestoreResult(devices: 1, config: true, skipped: {'swiatlo-79cfe4': 'token'});
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hubReplaceOld-$_new')), findsNothing, reason: 'nowy hub nie jest „starym”');
    await tester.tap(find.byKey(const Key('hubReplaceOld-$_old')));
    await tester.runAsync(turns);
    await tester.pumpAndSettle();
    expect(find.textContaining('firmware 0.3.44 · 3 urządzenia'), findsOneWidget);
    expect(find.textContaining('W chmurze do przeniesienia na nowy hub: 4 urządzenia'), findsOneWidget);
    expect(find.textContaining(_secret), findsNothing);
    expect(find.textContaining('tajne-haslo'), findsNothing);

    await tester.tap(find.byKey(const Key('hubReplaceRun')));
    await tester.runAsync(turns);
    await tester.pumpAndSettle();
    expect(restored.single['devices'], isA<Map>());
    expect(find.textContaining('Nowy hub przyjął 1 urządzenie i ustawienia'), findsOneWidget);
    expect(find.textContaining('swiatlo-79cfe4 - brak tokenu węzła'), findsOneWidget);
    expect(find.text('Urządzenia przypisane w chmurze do nowego huba: 5'), findsOneWidget);
    expect(cloud.get('homes/h1/deviceIndex/zegar-a32af8/via'), _new, reason: 'z kopii, bez via przed wymianą');
    expect(cloud.get('homes/h1/deviceIndex/ble-112233445566/via'), _new, reason: 'z listy nowego huba');
    expect(cloud.get('homes/h1/deviceIndex/termostat-ab12cd/via'), isNull);
    expect(cloud.get('homes/h1/deviceIndex/shelly-1/via'), _new);
    expect((await tester.runAsync(store.devices))!.firstWhere((d) => d.id == 'swiatlo-79cfe4').via, _new);
    expect(find.byKey(const Key('hubReplaceTurnOff')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('hubReplaceDeleteBackup')));
    await tester.tap(find.byKey(const Key('hubReplaceDeleteBackup')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('hubReplaceForget')));
    await tester.tap(find.byKey(const Key('hubReplaceForget')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('hubReplaceForgetOk')));
    await tester.runAsync(turns);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hubReplaceForgotten')), findsOneWidget);
    expect(cloud.get('homes/h1/deviceIndex/$_old'), isNull);
    expect(cloud.get('homes/h1/hubBackups/$_old'), isNull);
    expect((await tester.runAsync(store.devices))!.map((d) => d.id), isNot(contains(_old)));
    hub.dispose();
  });

  // Zaszyfrowana kopia: klucz z telefonu albo kod z kartki; czyj klucz obowiązuje potem w nowym hubie
  for (final (how, result, line) in [
    ('phone', 'adopted', 'ten sam klucz'),
    ('card', 'adopted', 'ten sam klucz'),
    ('card', 'kept', 'zostaje przy swoim kluczu'),
    ('phone', null, 'nie jest jeszcze zaszyfrowana'),
  ]) {
    testWidgets('ekran: zaszyfrowana kopia, klucz: $how, nowy hub: $result', (tester) async {
      DeviceIcons.instance = DeviceIcons(cache: MemoryTextCache());
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SecretView.channel, (_) async => null);
      final cloud = _cloud(), keys = MemoryBackupKeyStore();
      final data = cloud.get('homes/h1/hubBackups/$_old/data');
      final (key, other, code) = (await tester.runAsync(() async {
        final k = await BackupKey.random(), o = await BackupKey.random();
        final s = await BackupKey.seal(k.publicKey, _old, jsonEncode({...data! as Map, 'backupKey': k.publicHex}));
        cloud.set('homes/h1/hubBackups/$_old', {
          'ts': 1796000000000,
          'fw': '0.3.68',
          'enc': {'v': 2, 'kid': s.kid, 'box': s.box},
        });
        if (how == 'phone') await keys.write('h1', BackupKeyRing()..confirm(_old, k));
        return (k, o, await k.code());
      }))!;
      final store = MemoryDeviceStore();
      await store.saveDevice(const PairedDevice(id: _new, name: 'Hub Ethernet', type: DeviceType.hub));
      final manager = _Offline(store);
      final access = TestCloudAccess(cloud, uid: 'u1')..homeOwnerUid = 'u1';
      final hub = DeviceHub(
        store: store,
        manager: manager,
        cloud: access,
        home: const Home(id: 'h1', name: 'Dom', ownerUid: 'u1'),
      );
      await tester.runAsync(hub.load);
      final restored = <Json>[];
      await tester.pumpWidget(
        Services(
          store: store,
          discovery: _NoDiscovery(),
          manager: manager,
          pairing: PairingService(store: store),
          cloud: access,
          provisioning: _NoBle(),
          rooms: _Rooms(),
          backupKeys: keys,
          child: MaterialApp(
            home: HubReplaceScreen(
              newHub: hub.controller(_new)!,
              hub: hub,
              replace: _replace(cloud),
              newHubDevices: () async => const [],
              restore: (d) async {
                restored.add(d);
                return HubRestoreResult(devices: 3, config: true, backupKey: result);
              },
            ),
          ),
        ),
      );
      Future<void> until(Finder f) async {
        for (var i = 0; i < 300 && f.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(f, findsOneWidget);
      }

      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('hubReplaceOld-$_old')));
      if (how == 'card') {
        await until(find.byKey(const Key('hubReplaceLocked')));
        await until(find.byKey(const Key('recoveryCode')));
        expect(find.byKey(const Key('hubReplaceRun')), findsNothing);
        final wrong = (await tester.runAsync(other.code))!;
        await tester.enterText(find.byKey(const Key('recoveryCode')), wrong);
        await tester.tap(find.byKey(const Key('recoveryCodeOk')));
        await until(find.textContaining('innym kluczem'));
        await tester.enterText(find.byKey(const Key('recoveryCode')), code);
        await tester.tap(find.byKey(const Key('recoveryCodeOk')));
      }
      await until(find.byKey(const Key('hubReplaceUnlocked')));
      expect(find.textContaining(code.substring(0, 9)), findsNothing);
      expect(find.textContaining(_secret), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('hubReplaceRun')));
      await tester.tap(find.byKey(const Key('hubReplaceRun')));
      await until(find.byKey(const Key('hubReplaceTurnOff')));
      expect((restored.single['devices'] as Map).length, 3);
      expect(restored.single['backupKey'], key.publicHex);
      expect(find.textContaining(line), findsOneWidget);
      final ring = (await tester.runAsync(() => keys.read('h1')))!;
      expect(ring.kidOf(_new), result == 'adopted' ? key.kid : null);
      hub.dispose();
    });
  }
}
