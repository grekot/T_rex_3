import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:homeautomation/data/sealed_box.dart';

import 'memory_cloud_store.dart';

/// Strona huba dla wywołań przez chmurę (API.md pkt 11a): odszyfrowuje, pyta [on] i odsyła odpowiedź.
class TunnelHub {
  TunnelHub._(this.store, this.homeId, this.hubId, this._pair, this._public);

  final MemoryCloudStore store;
  final String homeId;
  final String hubId;
  final SimpleKeyPair _pair;
  final List<int> _public;

  FutureOr<(int, String)> Function(Map<String, dynamic> call) on = (_) => (404, '{"ok":false,"error":"not_found"}');
  void Function(Object? value)? onRaw;

  /// Kod w `lastCommand.error` zamiast odpowiedzi.
  String? refuse;
  bool mute = false;
  final calls = <Map<String, dynamic>>[];

  String get publicKey => [for (final b in _public) b.toRadixString(16).padLeft(2, '0')].join();

  static Future<TunnelHub> start(MemoryCloudStore store, {required String homeId, required String hubId}) async {
    final pair = await X25519().newKeyPair();
    final hub = TunnelHub._(store, homeId, hubId, pair, (await pair.extractPublicKey()).bytes);
    store.set('homes/$homeId/devices/$hubId/config/calls', {'v': 1, 'key': hub.publicKey, 'enabled': true});
    final before = store.onPush;
    store.onPush = (path, key, value) {
      before?.call(path, key, value);
      if (path == 'commands/$homeId/$hubId' && value is Map && value['call'] is Map) {
        unawaited(hub._take(key, value['call'] as Map));
      }
    };
    return hub;
  }

  Future<void> _take(String key, Map<Object?, Object?> call) async {
    onRaw?.call(call);
    if (mute) return;
    store.set('commands/$homeId/$hubId/$key', null);
    void last(bool ok, [String? error]) => store.set('homes/$homeId/devices/$hubId/lastCommand', {
      'key': key,
      'ts': store.now,
      'ok': ok,
      'error': ?error,
    });
    if (refuse != null) return last(false, refuse);
    final data = base64.decode(call['box']! as String);
    final epk = data.sublist(0, 32);
    final secret = await (await X25519().sharedSecretKey(
      keyPair: _pair,
      remotePublicKey: SimplePublicKey(epk, type: KeyPairType.x25519),
    )).extractBytes();
    final keys = await deriveKeys(hubId, epk, _public, secret);
    final j = jsonDecode(utf8.decode(openWith(keys.call, Uint8List.sublistView(data, 32)))) as Map<String, dynamic>;
    calls.add(j);
    final (code, body) = await on(j);
    store.set('homes/$homeId/hubReplies/$hubId/$key', {
      'ts': store.now,
      'box': sealWith(keys.reply, jsonEncode({'code': code, 'body': body})),
    });
    last(true);
  }
}
