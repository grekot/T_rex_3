// Klucz do zaszyfrowanej kopii ustawień huba (API.md pkt 11 „Klucz kopii”) - para do hub/lib/HubCore/src/BackupSeal.
// Hub zna tylko klucz publiczny. Prywatny ma telefon (Android Keystore) i kartka z kodem odzyskiwania.
// Kod i klucz nie trafiają do dziennika, komunikatów błędów ani schowka.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pointycastle/export.dart' show AEADParameters, AESEngine, CCMBlockCipher, KeyParameter;

import '../models/json_utils.dart';

/// Błąd w przepisanym kodzie - treść dla użytkownika, bez samego kodu.
class RecoveryCodeException implements Exception {
  const RecoveryCodeException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Kod odzyskiwania: 28 znaków Crockford Base32 (bez I, L, O, U) = 16 losowych bajtów i 12 bitów sumy kontrolnej.
abstract final class RecoveryCode {
  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const length = 28;

  static Future<int> _check(List<int> seed) async {
    final d = (await Sha256().hash([...utf8.encode('ha-backup-code'), ...seed])).bytes;
    return d[0] << 4 | d[1] >> 4;
  }

  /// Po 5 bitów, bez dużych liczb - w przeglądarce `int` ma 53 bity.
  static Future<String> encode(List<int> seed) async {
    final sum = await _check(seed);
    final bits = [
      for (final b in seed)
        for (var i = 7; i >= 0; i--) b >> i & 1,
      for (var i = 11; i >= 0; i--) sum >> i & 1,
    ];
    final s = [
      for (var i = 0; i < length; i++) _alphabet[bits.sublist(i * 5, i * 5 + 5).fold(0, (v, b) => v << 1 | b)],
    ].join();
    return [for (var i = 0; i < length; i += 4) s.substring(i, i + 4)].join('-');
  }

  /// Znaki kodu bez kresek i odstępów, z pomylonymi literami zamienionymi na cyfry.
  static String clean(String text) =>
      text.toUpperCase().replaceAll(RegExp(r'[\s\-–]'), '').replaceAll(RegExp('[IL]'), '1').replaceAll('O', '0');

  static Future<Uint8List> decode(String text) async {
    final s = clean(text);
    if (s.length != length) throw RecoveryCodeException('Kod ma $length znaków, a tu jest ${s.length}.');
    final bits = <int>[];
    for (final c in s.split('')) {
      final v = _alphabet.indexOf(c);
      if (v < 0) throw const RecoveryCodeException('W kodzie jest znak, który nie może w nim wystąpić.');
      for (var i = 4; i >= 0; i--) {
        bits.add(v >> i & 1);
      }
    }
    int number(int from, int n) => bits.sublist(from, from + n).fold(0, (v, b) => v << 1 | b);
    final seed = Uint8List.fromList([for (var i = 0; i < 16; i++) number(i * 8, 8)]);
    if (number(128, 12) != await _check(seed)) {
      throw const RecoveryCodeException('W kodzie jest literówka. Porównaj go z kartką znak po znaku.');
    }
    return seed;
  }
}

class BackupKey {
  BackupKey._(this._seed, this._pair, this.publicKey, this.kid);

  final Uint8List _seed;
  final SimpleKeyPair _pair;
  final Uint8List publicKey;

  /// Skrót klucza publicznego - po nim poznajemy, czyim kluczem zaszyfrowano kopię.
  final String kid;

  static Future<BackupKey> fromSeed(List<int> seed) async {
    final priv = await (await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: SecretKey(seed),
      nonce: utf8.encode('ha-backup-code'),
      info: utf8.encode('ha-backup-key-1'),
    )).extractBytes();
    final pair = await X25519().newKeyPairFromSeed(priv);
    final pub = Uint8List.fromList((await pair.extractPublicKey()).bytes);
    return BackupKey._(Uint8List.fromList(seed), pair, pub, await _kid(pub));
  }

  static Future<BackupKey> random() {
    final r = Random.secure();
    return fromSeed([for (var i = 0; i < 16; i++) r.nextInt(256)]);
  }

  static Future<BackupKey> fromCode(String code) async => fromSeed(await RecoveryCode.decode(code));

  static Future<String> _kid(List<int> pub) async => _hex((await Sha256().hash(pub)).bytes.sublist(0, 16));

  Future<String> code() => RecoveryCode.encode(_seed);
  String get publicHex => _hex(publicKey);
  List<int> get seed => _seed;

  /// Odszyfrowana kopia i dowód odczytu dla huba; [FormatException], gdy uszkodzona, cudza albo innym kluczem.
  Future<({Json data, String proof})> open(String hubId, String box) async {
    final raw = base64.decode(box);
    if (raw.length < 48) throw const FormatException('Kopia jest uszkodzona');
    final epk = raw.sublist(0, 32);
    final keys = await _derive(_pair, epk, epk, publicKey, hubId, kid);
    final Uint8List plain;
    try {
      plain = _ccm(false, keys.sublist(0, 16), raw.sublist(32));
    } on Object {
      throw const FormatException('Kopia jest uszkodzona albo zaszyfrowana innym kluczem');
    }
    final Object? data;
    try {
      data = jsonDecode(utf8.decode(plain));
    } on FormatException {
      throw const FormatException('Kopia jest uszkodzona'); // Bez treści: FormatException pokazałby jej fragment
    }
    if (data is! Map || data['hub'] != hubId) throw const FormatException('Kopia należy do innego huba');
    return (data: data.cast<String, dynamic>(), proof: _hex(keys.sublist(16)));
  }

  /// Jak hub (podgląd i testy). [seed] - klucz jednorazowy.
  static Future<({String box, String proof, String kid})> seal(
    List<int> pub,
    String hubId,
    String plain, {
    List<int>? seed,
  }) async {
    final x = X25519();
    final pair = await (seed == null ? x.newKeyPair() : x.newKeyPairFromSeed(seed));
    final epk = (await pair.extractPublicKey()).bytes;
    final kid = await _kid(pub);
    final keys = await _derive(pair, pub, epk, pub, hubId, kid);
    return (
      kid: kid,
      box: base64.encode([...epk, ..._ccm(true, keys.sublist(0, 16), utf8.encode(plain))]),
      proof: _hex(keys.sublist(16)),
    );
  }

  static Future<Uint8List> _derive(
    SimpleKeyPair mine,
    List<int> peer,
    List<int> epk,
    List<int> owner,
    String hubId,
    String kid,
  ) async {
    final z = await (await X25519().sharedSecretKey(
      keyPair: mine,
      remotePublicKey: SimplePublicKey(peer, type: KeyPairType.x25519),
    )).extractBytes();
    if (z.every((b) => b == 0)) throw const FormatException('Zły klucz');
    return Uint8List.fromList(
      await (await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
        secretKey: SecretKey(z),
        nonce: [...epk, ...owner],
        info: utf8.encode('ha-backup-2|$hubId|$kid'),
      )).extractBytes(),
    );
  }

  static Uint8List _ccm(bool encrypt, Uint8List key, List<int> data) =>
      (CCMBlockCipher(AESEngine())..init(encrypt, AEADParameters(KeyParameter(key), 128, Uint8List(12), Uint8List(0))))
          .process(Uint8List.fromList(data));

  @override
  String toString() => 'BackupKey($kid)';
}

String _hex(List<int> b) => [for (final v in b) v.toRadixString(16).padLeft(2, '0')].join();

/// Klucze kopii domu w tym telefonie. Potwierdzony klucz huba zostaje, dopóki hub nie potwierdzi nowego.
class BackupKeyRing {
  BackupKeyRing({Map<String, String>? seeds, Map<String, String>? hubs, Map<String, String>? next})
    : _seeds = seeds ?? {},
      _hubs = hubs ?? {},
      _next = next ?? {};

  /// kid → zawartość kodu (hex).
  final Map<String, String> _seeds;

  /// hub → kid klucza potwierdzonego / czekającego na potwierdzenie.
  final Map<String, String> _hubs, _next;

  static BackupKeyRing fromJson(Object? j) {
    Map<String, String> part(String k) => {
      if (j is Map && j[k] is Map)
        for (final e in (j[k] as Map).entries) '${e.key}': '${e.value}',
    };
    return BackupKeyRing(seeds: part('keys'), hubs: part('hubs'), next: part('next'));
  }

  Json toJson() => {'keys': _seeds, 'hubs': _hubs, 'next': _next};

  String? kidOf(String hubId) => _hubs[hubId];
  String? nextOf(String hubId) => _next[hubId];
  bool get isEmpty => _seeds.isEmpty;

  Future<BackupKey?> key(String? kid) async {
    final s = _seeds[kid];
    if (s == null || s.length != 32) return null;
    return BackupKey.fromSeed([for (var i = 0; i < 32; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);
  }

  /// Klucz używany już przy innym hubie - drugi hub nie potrzebuje drugiej kartki.
  Future<BackupKey?> shared(String hubId) => key(
    [
      for (final e in _hubs.entries)
        if (e.key != hubId) e.value,
    ].firstOrNull,
  );

  void propose(String hubId, BackupKey k) {
    _seeds[k.kid] = _hex(k.seed);
    _next[hubId] = k.kid;
    _prune();
  }

  void confirm(String hubId, BackupKey k) {
    _seeds[k.kid] = _hex(k.seed);
    _hubs[hubId] = k.kid;
    _next.remove(hubId);
    _prune();
  }

  void cancel(String hubId) {
    _next.remove(hubId);
    _prune();
  }

  void _prune() => _seeds.removeWhere((kid, _) => !_hubs.containsValue(kid) && !_next.containsValue(kid));

  @override
  String toString() => 'BackupKeyRing(${_seeds.length})';
}

abstract class BackupKeyStore {
  /// Ten sam szyfrowany magazyn co tokeny urządzeń; strona nie zapamiętuje niczego.
  factory BackupKeyStore() => kIsWeb ? const NoBackupKeyStore() : SecureBackupKeyStore();

  /// false = klucza nie da się tu zapamiętać (strona).
  bool get keeps;
  Future<BackupKeyRing> read(String homeId);
  Future<void> write(String homeId, BackupKeyRing ring);
}

class SecureBackupKeyStore implements BackupKeyStore {
  SecureBackupKeyStore({FlutterSecureStorage? secure}) : _secure = secure ?? const FlutterSecureStorage();

  final FlutterSecureStorage _secure;
  String _key(String homeId) => 'backup_key_$homeId';

  @override
  bool get keeps => true;

  /// Błąd magazynu ma wyjść na ekran: „brak klucza” skłoniłby do założenia nowego.
  @override
  Future<BackupKeyRing> read(String homeId) async {
    final raw = await _secure.read(key: _key(homeId));
    return raw == null ? BackupKeyRing() : BackupKeyRing.fromJson(jsonDecode(raw));
  }

  @override
  Future<void> write(String homeId, BackupKeyRing ring) =>
      _secure.write(key: _key(homeId), value: jsonEncode(ring.toJson()));
}

class NoBackupKeyStore implements BackupKeyStore {
  const NoBackupKeyStore();
  @override
  bool get keeps => false;
  @override
  Future<BackupKeyRing> read(String homeId) async => BackupKeyRing();
  @override
  Future<void> write(String homeId, BackupKeyRing ring) async {}
}

/// Magazyn w pamięci - do testów i podglądu.
class MemoryBackupKeyStore implements BackupKeyStore {
  final _homes = <String, String>{};
  @override
  bool get keeps => true;
  @override
  Future<BackupKeyRing> read(String homeId) async =>
      BackupKeyRing.fromJson(_homes[homeId] == null ? null : jsonDecode(_homes[homeId]!));
  @override
  Future<void> write(String homeId, BackupKeyRing ring) async => _homes[homeId] = jsonEncode(ring.toJson());
}
