import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/data/errors.dart';
import 'package:homeautomation/data/hub_api.dart';
import 'package:homeautomation/data/hub_tunnel.dart';
import 'package:homeautomation/data/sealed_box.dart';

import 'support/memory_cloud_store.dart';
import 'support/tunnel_hub.dart';

Uint8List _hex(String s) =>
    Uint8List.fromList([for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);

class _Keys implements HubKeyStore {
  final known = <String, String>{};
  @override
  Future<String?> read(String hubId) async => known[hubId];
  @override
  Future<void> write(String hubId, String key) async => known[hubId] = key;
}

void main() {
  // Te same wartości co w hub/test/test_sealedbox (klucze z RFC 7748).
  test('szyfr zgodny z hubem', () async {
    final eph = _hex('77076d0a7318a57d3c16c17251b26645df4c2f92ebc0992ac177fba51db92c2a');
    final hub = _hex('de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f');
    final c = await SealedCall.seal('hub-aabbcc', hub, '{"method":"GET","path":"/api/discover"}', seed: eph);
    expect(c.open(_reply), '{"code":200,"body":{"ok":true}}');
    expect(() => c.open('AAAA'), throwsFormatException);
    expect(c.box, _box);
  });

  late MemoryCloudStore store;
  late TunnelHub hub;
  late _Keys keys;
  HubTunnel tunnel({Duration timeout = const Duration(seconds: 5)}) =>
      HubTunnel(store: store, homeId: 'h1', uid: 'uid-1', hubId: 'hub-aabbcc', keys: keys, timeout: timeout);

  setUp(() async {
    store = MemoryCloudStore();
    keys = _Keys();
    hub = await TunnelHub.start(store, homeId: 'h1', hubId: 'hub-aabbcc');
  });

  test('wywołanie i odpowiedź, w bazie nic nie zostaje', () async {
    hub.on = (c) => (200, '[{"id":"shelly-1","adapter":"shelly","host":"10.0.0.5","name":"Łazienka"}]');
    final list = await HubApi(tunnel().api()).devices();
    expect(list.single.name, 'Łazienka');
    expect(hub.calls.single, {'method': 'GET', 'path': '/api/devices'});
    await pumpEventQueue();
    expect(store.get('homes/h1/hubReplies/hub-aabbcc'), anyOf(isNull, isEmpty));
    expect(store.get('commands/h1/hub-aabbcc'), anyOf(isNull, isEmpty));
    expect(keys.known['hub-aabbcc'], hub.publicKey);
  });

  test('id, treść i droga do własnego węzła', () async {
    hub.on = (c) => (200, '{"ok":true}');
    await HubApi(tunnel().api()).deleteDevice('shelly-1');
    await tunnel().api(node: 'switch-112233').wifiPin(null);
    expect(hub.calls, [
      {'method': 'DELETE', 'path': '/api/devices', 'id': 'shelly-1'},
      {'method': 'POST', 'path': '/api/nodes/switch-112233/wifi/pin', 'body': '{"bssid":null}'},
    ]);
  });

  test('za duża treść nie wychodzi z telefonu; 60 kB przechodzi', () async {
    hub.on = (c) => (200, '{"ok":true}');
    await expectLater(
      tunnel().api().request('POST', '/api/backup/restore', body: {'x': 'a' * 66000}),
      throwsA(isA<ThermostatException>().having((e) => e.message, 'm', contains('Zrób to w domu'))),
    );
    expect(hub.calls, isEmpty);
    expect(store.get('commands/h1/hub-aabbcc'), anyOf(isNull, isEmpty));
    await tunnel().api().request('POST', '/api/backup/restore', body: {'x': 'a' * 60000});
    expect(hub.calls, hasLength(1));
  });

  test('dziennik huba przez internet: największa końcówka, węzeł bez zmian', () async {
    hub.on = (c) => (200, '--- 2026-12-27 ---\n12:00:00 Start\n');
    expect(await tunnel().api().log(), endsWith('Start\n'));
    await tunnel().api(node: 'switch-112233').log();
    expect(hub.calls, [
      {'method': 'GET', 'path': '/api/log', 'tail': 40000},
      {'method': 'GET', 'path': '/api/nodes/switch-112233/log'},
    ]);
  });

  test('hasła nie widać w bazie', () async {
    final seen = <String>[];
    hub.onRaw = (v) => seen.add(jsonEncode(v));
    hub.on = (c) => (200, '{"ok":true,"id":"shelly-1"}');
    await HubApi(tunnel().api()).addDevice({'adapter': 'shelly', 'host': '10.0.0.5', 'password': 'tajne-haslo'});
    expect(jsonDecode(hub.calls.single['body'] as String)['password'], 'tajne-haslo');
    expect(seen.single, isNot(contains('tajne')));
    expect(seen.single, isNot(contains('/api/')));
  });

  test('błędy: kod API, odmowa, wyłącznik, stary hub, zmieniony klucz', () async {
    Future<String> error() async {
      try {
        await HubApi(tunnel().api()).devices();
        return 'brak błędu';
      } on ThermostatException catch (e) {
        return e.message;
      }
    }

    hub.on = (c) => (403, '{"ok":false,"error":"not_allowed"}');
    expect(await error(), contains('w sieci domowej'));
    hub.refuse = 'forbidden';
    expect(await error(), contains('Brak uprawnień'));
    hub.refuse = null;
    final config = store.get('homes/h1/devices/hub-aabbcc/config/calls')! as Map;
    store.set('homes/h1/devices/hub-aabbcc/config/calls', {...config, 'enabled': false});
    expect(await error(), contains('wyłączona'));
    store.set('homes/h1/devices/hub-aabbcc/config/calls', null);
    expect(await error(), contains('Zaktualizuj hub'));
    store.set('homes/h1/devices/hub-aabbcc/config/calls', {...config, 'key': 'ab' * 32});
    expect(await error(), contains('nowy klucz'));
  });

  test('brak odpowiedzi: polecenie jest wycofywane', () async {
    hub.mute = true;
    await expectLater(
      HubApi(tunnel(timeout: const Duration(milliseconds: 50)).api()).deleteDevice('x'),
      throwsA(isA<UnreachableException>().having((e) => e.message, 'message', contains('Sprawdź, czy weszła'))),
    );
    await pumpEventQueue();
    expect(store.get('commands/h1/hub-aabbcc'), anyOf(isNull, isEmpty));
  });
}

const _box =
    '+KlTWi0v9gXo4UTVT071xiMTogVduyH93T/ZwpnrAV0QciLHi5EO7331cToc7rJGAJYipsUpazvbCnJ3YNSvdaAUx+L8kF30fuBoTKJisasiFBMuM6rS';
const _reply = 'W6g4kw5e7+Iz6Slaos0L/jcmUwoaIiROrMzy87oFQy5UBpdGKc1aygAbi9eJZxY=';
