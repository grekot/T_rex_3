// Zaszyfrowane polecenie dla huba (API.md pkt 11 „Sonoffy z konta eWeLink przez chmurę”): X25519 + HKDF-SHA256 +
// AES-128-GCM. Baza widzi tylko szyfrogram; odczyta go hub, który ma klucz prywatny.

import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../models/json_utils.dart';

/// Klucz publiczny huba z `devices/{hub}/ewelink`.
class HubKey {
  const HubKey({required this.kid, required this.pub});

  final String kid;
  final List<int> pub;

  /// null = brak klucza albo zły: skrót [kid] musi się zgadzać z kluczem.
  static HubKey? fromJson(Json j) {
    final kid = j['kid'], pub = j['pub'];
    if (kid is! String || pub is! String) return null;
    try {
      final bytes = base64Decode(pub);
      final hex = [for (final b in bytes.take(4)) b.toRadixString(16).padLeft(2, '0')].join();
      return bytes.length == 32 && hex == kid ? HubKey(kid: kid, pub: bytes) : null;
    } on FormatException {
      return null;
    }
  }
}

const _info = 'ha-ewelink-v1';

List<int> sealContext(String hubId, String id, int ts) => utf8.encode('$_info|$hubId|$id|$ts');

Future<SecretKey> sealKey(SecretKey shared, List<int> epk, List<int> pub) => Hkdf(
  hmac: Hmac.sha256(),
  outputLength: 16,
).deriveKey(secretKey: shared, nonce: [...epk, ...pub], info: utf8.encode(_info));

/// `values.ewelink` polecenia; [ts] w sekundach. Para kluczy i `iv` są nowe przy każdym poleceniu ([keyPair], [iv]
/// podaje się tylko w teście z wektorem).
Future<Json> sealForHub(
  HubKey hub, {
  required String hubId,
  required String id,
  required int ts,
  required Json content,
  SimpleKeyPair? keyPair,
  List<int>? iv,
}) async {
  final x = X25519(), aes = AesGcm.with128bits();
  final pair = keyPair ?? await x.newKeyPair();
  final epk = (await pair.extractPublicKey()).bytes;
  final shared = await x.sharedSecretKey(
    keyPair: pair,
    remotePublicKey: SimplePublicKey(hub.pub, type: KeyPairType.x25519),
  );
  final box = await aes.encrypt(
    utf8.encode(jsonEncode(content)),
    secretKey: await sealKey(shared, epk, hub.pub),
    nonce: iv ?? aes.newNonce(),
    aad: sealContext(hubId, id, ts),
  );
  return {
    'v': 1,
    'kid': hub.kid,
    'id': id,
    'ts': ts,
    'epk': base64Encode(epk),
    'iv': base64Encode(box.nonce),
    'ct': base64Encode([...box.cipherText, ...box.mac.bytes]),
  };
}

final _random = Random.secure();

/// Id polecenia: 24 znaki.
String newSealId() => base64Url.encode([for (var i = 0; i < 18; i++) _random.nextInt(256)]);
