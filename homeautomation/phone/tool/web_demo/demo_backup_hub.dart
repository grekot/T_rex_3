// Zmyślony hub z kopią ustawień: API klucza jak hub/src/BackupKey.cpp i zapis do „chmury” jak CloudBridge.cpp.
// Do testów i do podglądu ekranów (backup_demo.dart). Restart i zanik sieci włącza się polami.

import 'dart:convert';

import 'package:homeautomation/data/backup_key.dart';
import 'package:homeautomation/data/cloud_store.dart';
import 'package:homeautomation/data/local_api.dart';
import 'package:homeautomation/data/local_endpoint.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class DemoBackupHub {
  DemoBackupHub(this.store, {this.id = 'hub-demo01', this.home = 'h1', this.devices = const ['lampa-1', 'gniazdko-2']});

  final CloudStore store;
  final String id, home;
  List<String> devices;

  /// Hub ma internet / odpowiada w sieci domowej / zna klucze (od 0.3.68).
  bool online = true, reachable = true, knowsKeys = true;

  /// Klucze publiczne, hex.
  String? active, pending;
  String? _proof;
  String? _written;
  int writes = 0;

  /// Wołane przed odpowiedzią - test może tu przerwać pracę.
  void Function(String method, String path)? onCall;

  String get node => 'homes/$home/hubBackups/$id';

  Json get data => {
    'v': 1,
    'hub': id,
    'config': {'name': 'Hub $id'},
    'devices': {
      for (final d in devices)
        d: {'adapter': 'shelly', 'host': '192.168.1.9', 'type': 'switch', 'password': 'zmyslone-$d'},
    },
  };

  static List<int> _bytes(String hex) => [
    for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
  ];

  static Future<String> _kid(String pub) async => (await BackupKey.seal(_bytes(pub), 'x', '{}')).kid;

  /// Jak syncBackup(): zapis tylko po zmianie treści albo kluczy.
  Future<void> sync() async {
    final json = jsonEncode(data), key = '$json|$active|$pending';
    if (!online || devices.isEmpty || (key == _written && (_proof != null || pending == null))) return;
    final node = <String, Object?>{'ts': serverTimestamp, 'fw': '0.3.68'};
    Future<Object> box(String pub, {bool next = false}) async {
      final s = await BackupKey.seal(_bytes(pub), id, jsonEncode({...data, 'backupKey': pub}));
      if (next) _proof = s.proof;
      return {'v': 2, 'kid': s.kid, 'box': s.box};
    }

    if (knowsKeys && active != null) {
      node['enc'] = await box(active!);
    } else {
      node['data'] = data;
    }
    if (knowsKeys && pending != null) node['next'] = await box(pending!, next: true);
    await store.write(this.node, node);
    _written = key;
    writes++;
  }

  /// Powrót do wersji, która nie zna kluczy; `true` = z powrotem nowa.
  Future<void> flash({required bool withKeys}) async {
    knowsKeys = withKeys;
    _written = null;
    await sync();
  }

  LocalApi get api => LocalApi(const LocalEndpoint('192.168.1.2'), token: 't', client: MockClient(_serve));

  Future<http.Response> _serve(http.Request r) async {
    onCall?.call(r.method, r.url.path);
    if (!reachable) throw http.ClientException('brak połączenia');
    http.Response json(int code, Object body) =>
        http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});
    http.Response fail(int code, String e) => json(code, {'ok': false, 'error': e});
    if (r.url.path == '/api/devices') {
      return json(200, [
        for (final d in devices) {'id': d, 'adapter': 'shelly', 'type': 'switch'},
      ]);
    }
    if (!knowsKeys || !r.url.path.startsWith('/api/backup/key')) return fail(404, 'not_found');
    final body = r.body.isEmpty ? const <String, dynamic>{} : jsonDecode(r.body) as Json;
    switch ((r.method, r.url.path)) {
      case ('GET', '/api/backup/key'):
        break;
      case ('PUT', '/api/backup/key'):
        final pub = '${body['pub']}';
        if (pub == active) {
          pending = _proof = null;
        } else if (pub != pending) {
          pending = pub;
          _proof = null;
        }
      case ('DELETE', '/api/backup/key'):
        pending = _proof = null;
      case ('POST', '/api/backup/key/confirm'):
        if (active == null || body['kid'] != await _kid(active!)) {
          if (pending == null) return fail(409, 'no_pending');
          if (body['kid'] != await _kid(pending!)) return fail(409, 'other_key');
          if (_proof == null || body['proof'] != _proof) return fail(409, 'proof');
          active = pending;
          pending = _proof = null;
        }
      default:
        return fail(405, 'method');
    }
    final reply = {
      'ok': true,
      'state': pending != null
          ? 'pending'
          : active != null
          ? 'active'
          : 'none',
      if (active != null) 'kid': await _kid(active!),
      if (pending != null) 'pending': await _kid(pending!),
      'stored': pending != null && _proof != null,
      if (devices.isEmpty) 'problem': 'empty' else if (!online) 'problem': 'offline',
    };
    await sync();
    return json(200, reply);
  }
}
