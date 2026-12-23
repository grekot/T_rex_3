// Udawany hub 0.3.65 dla działu „Sonoffy”: naprawdę odszyfrowuje polecenia ze strony (API.md pkt 11 „Sonoffy z konta
// eWeLink przez chmurę”), ma wymyślone konto z kilkoma urządzeniami i niczego sam nie przełącza.

import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/web/hub_seal.dart';

import 'demo_home.dart';

typedef _Account = ({String name, int channels, List<String> names, bool key, bool lan});

/// Wymyślone konto eWeLink.
const demoAccount = <String, _Account>{
  '1000demo01': (name: 'Kuchnia i jadalnia', channels: 3, names: ['Blat', 'Stół', 'Okap'], key: true, lan: true),
  '1000demo02': (name: 'Lampa w holu', channels: 1, names: [], key: true, lan: true),
  '1000demo03': (name: 'Taras', channels: 2, names: ['Kinkiety', ''], key: true, lan: true),
  '1000demo04': (name: 'Garaż', channels: 1, names: [], key: true, lan: false),
  '1000demo05': (name: 'Domek sąsiada', channels: 1, names: [], key: false, lan: true),
};

class DemoSonoffs {
  DemoSonoffs(this.home);

  final DemoHome home;
  final _x = X25519();
  late SimpleKeyPair _pair;
  late List<int> _pub;

  /// Id już użyte - powtórzone polecenie hub odrzuca.
  final _seen = <String>{};

  /// Rejestr huba: id → nazwa i kanały.
  final registry = <String, Json>{};

  /// Treści odszyfrowanych poleceń.
  final opened = <Json>[];

  /// Polecenia przełączenia światła, które doszły do huba.
  final switched = <Json>[];

  /// Urządzenia, które po ponownym szukaniu są już w sieci.
  final found = <String>{};

  /// Klucze z konta trzymane w pamięci huba.
  bool holdsKeys = false;

  /// Zdarzenia do testów: hub zgłasza ten błąd zamiast wykonać następne polecenie.
  String? failNext;

  /// Hub nie odpowiada wynikiem.
  bool silent = false;
  bool _hadList = false;

  static const _node = '${DemoHome.path}/ewelink';

  Iterable<String> get onlineIds => registry.entries.where((e) => e.value['error'] == null).map((e) => e.key);

  Future<void> start() async {
    // Jedno już dodane, z kluczem, który przestał pasować.
    await newKey();
    register('1000demo03', key: false);
    // Duży dom ma własne pokoje.
    if (home.store.get('homes/dom/rooms') != null) return;
    home.store.set('homes/dom/rooms', {
      'r1': {
        'name': 'Salon',
        'order': 0,
        'devices': ['node-salon'],
      },
      'r2': {
        'name': 'Ogród',
        'order': 1,
        'devices': ['ewelink-1000demo03'],
      },
    });
  }

  Future<void> newKey() async {
    _pair = await _x.newKeyPair();
    _pub = (await _pair.extractPublicKey()).bytes;
    holdsKeys = _hadList = false;
    _publish({'phase': 'idle'});
  }

  String get _kid => [for (final b in _pub.take(4)) b.toRadixString(16).padLeft(2, '0')].join();

  void _publish(Json more) => home.store.set(_node, {'v': 1, 'kid': _kid, 'pub': base64Encode(_pub), ...more});

  /// Wpis w rejestrze i lustro w chmurze; tak jak w hubie, bez `deviceIndex` lustra nie ma.
  void register(String deviceId, {String? name, List<String>? names, bool key = true, bool seed = true}) {
    final a = demoAccount[deviceId]!, id = 'ewelink-$deviceId', old = registry[id];
    registry[id] = {
      'name': name ?? old?['name'] ?? a.name,
      'channels': a.channels,
      'names':
          names ??
          old?['names'] ??
          [
            for (var i = 0; i < a.channels; i++)
              a.names.elementAtOrNull(i)?.isNotEmpty == true ? a.names[i] : 'Kanał ${i + 1}',
          ],
      'on': old?['on'] ?? List.filled(a.channels, deviceId.endsWith('2')),
      if (!key) 'error': 'key',
    };
    if (seed && !key) {
      home.store.set('homes/dom/deviceIndex/$id', {'type': 'switch', 'name': a.name, 'via': demoHubId});
    }
    mirror(id);
  }

  void mirror(String id) {
    if (home.store.get('homes/dom/deviceIndex/$id/via') != demoHubId) return;
    final d = registry[id]!, n = d['channels'] as int, on = (d['on'] as List).cast<bool>(), bad = d['error'];
    final base = 'homes/dom/devices/$id';
    home.store.set('$base/info', {'type': 'switch', 'name': d['name'], 'via': demoHubId, 'adapter': 'ewelink'});
    home.store.set('$base/config', {
      'name': d['name'],
      if (n > 1) ...{
        'channels': n,
        for (var i = 1; i <= n; i++) 'ch$i': {'name': (d['names'] as List)[i - 1]},
      },
    });
    home.store.set('$base/describe', {
      'type': 'switch',
      'points': [
        for (var i = 1; i <= n; i++)
          {
            'key': n == 1 ? 'on' : 'on$i',
            'name': n == 1 ? 'Światło' : (d['names'] as List)[i - 1],
            'kind': 'switch',
            'access': 'control',
          },
      ],
    });
    home.store.set('$base/state', {
      'id': id,
      'ts': 0,
      'on': on.contains(true),
      if (n > 1) ...{'channels': n, for (var i = 1; i <= n; i++) 'on$i': on[i - 1]},
      'online': bad == null,
      'error': ?bad,
    });
    home.store.set('$base/lastSeen', DateTime.now().millisecondsSinceEpoch);
  }

  /// true = polecenie dotyczyło Sonoffów.
  Future<bool> command(String where, String key, Map<Object?, Object?> cmd) async {
    final device = where.split('/').last, values = cmd['values'] as Map;
    if (registry[device] case final d?) {
      await Future<void>.delayed(home.answer);
      _child(d, values);
      home.store.set('homes/dom/devices/$device/lastCommand', {'key': key, 'ok': true});
      await Future<void>.delayed(home.answer);
      mirror(device);
      return true;
    }
    final sealed = values['ewelink'];
    if (sealed is! Map) return false;
    final (content, refused) = await _unseal(sealed);
    await Future<void>.delayed(home.answer);
    home.store.set('${DemoHome.path}/lastCommand', {
      'key': key,
      'ok': refused == null,
      if (refused != null) 'errors': {'ewelink': refused},
    });
    if (refused == null && !silent) await _run('${sealed['id']}', content!);
    return true;
  }

  void _child(Json d, Map<Object?, Object?> values) {
    for (final e in values.entries) {
      final k = '${e.key}', v = e.value;
      if (k == 'name') d['name'] = v;
      if (k.startsWith('ch')) {
        final names = d['names'] = [...(d['names'] as List)];
        names[int.parse(k.substring(2)) - 1] = (v as Map)['name'];
      }
      if (k.startsWith('on')) {
        switched.add({k: v});
        final n = int.tryParse(k.substring(2));
        final on = d['on'] = [...(d['on'] as List).cast<bool>()];
        for (var i = 0; i < on.length; i++) {
          if (n == null || n == i + 1) on[i] = v == true;
        }
      }
    }
  }

  Future<(Json?, String?)> _unseal(Map<Object?, Object?> s) async {
    if (s['kid'] != _kid) return (null, 'key');
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if ((now - (s['ts'] as int)).abs() > 120) return (null, 'time');
    if (!_seen.add('${s['id']}')) return (null, 'replay');
    final epk = base64Decode('${s['epk']}'), ct = base64Decode('${s['ct']}');
    final shared = await _x.sharedSecretKey(
      keyPair: _pair,
      remotePublicKey: SimplePublicKey(epk, type: KeyPairType.x25519),
    );
    final plain = await AesGcm.with128bits().decrypt(
      SecretBox(ct.sublist(0, ct.length - 16), nonce: base64Decode('${s['iv']}'), mac: Mac(ct.sublist(ct.length - 16))),
      secretKey: await sealKey(shared, epk, _pub),
      aad: sealContext(demoHubId, '${s['id']}', s['ts'] as int),
    );
    final content = jsonDecode(utf8.decode(plain)) as Json;
    opened.add(content);
    return (content, null);
  }

  Json _list({Map<String, String> results = const {}}) => {
    for (final e in demoAccount.entries)
      e.key: {
        'name': e.value.name,
        'channels': e.value.channels,
        if (e.value.channels > 1) 'channelNames': [for (var i = 0; i < e.value.channels; i++) e.value.names[i]],
        'lan': e.value.lan || found.contains(e.key),
        'key': e.value.key,
        'added': registry.containsKey('ewelink-${e.key}'),
        if (registry.containsKey('ewelink-${e.key}')) 'id': 'ewelink-${e.key}',
        'result': ?results[e.key],
      },
  };

  Future<void> _run(String req, Json c) async {
    void step(String phase) => _publish({'phase': phase, 'req': req});
    void fail(String error, [Json more = const {}]) =>
        _publish({'phase': 'idle', 'req': req, 'ok': false, 'error': error, ...more});
    void ready([Map<String, String> results = const {}]) =>
        _publish({'phase': 'ready', 'req': req, 'ok': true, 'devices': _list(results: results)});
    if (failNext case final e?) {
      failNext = null;
      return fail(e);
    }
    switch (c['op']) {
      case 'login':
        step('login');
        await Future<void>.delayed(home.answer * 2);
        if (c['code'] == 'zly-kod') return fail('ewelink', {'step': 'token', 'detail': 405});
        step('list');
        await Future<void>.delayed(home.answer * 2);
        holdsKeys = _hadList = true;
        ready();
      case 'scan':
        step('list');
        await Future<void>.delayed(home.answer);
        found.addAll(demoAccount.keys);
        ready();
      case 'add':
        step('add');
        await Future<void>.delayed(home.answer);
        final results = <String, String>{};
        for (final d in (c['devices'] as List).cast<Json>()) {
          final id = '${d['deviceId']}', a = demoAccount[id];
          if (a == null || !a.key || !_hadList) {
            results[id] = 'no_key';
          } else if (!a.lan && !found.contains(id)) {
            results[id] = 'not_lan';
          } else {
            register(id, name: d['name'] as String?, names: (d['channelNames'] as List?)?.cast<String>(), seed: false);
            results[id] = 'ok';
          }
        }
        ready(results);
      case 'remove':
        final ids = (c['ids'] as List).cast<String>().where(registry.containsKey).toList();
        if (ids.isEmpty) return fail('not_found');
        ids.forEach(registry.remove);
        _publish({'phase': holdsKeys ? 'ready' : 'idle', 'req': req, 'ok': true});
      case 'end':
        _pair = await _x.newKeyPair();
        _pub = (await _pair.extractPublicKey()).bytes;
        holdsKeys = _hadList = false;
        _publish({'phase': 'idle', 'req': req, 'ok': true});
      default:
        fail('op');
    }
  }
}
