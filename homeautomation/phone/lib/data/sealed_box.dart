// Szyfr wywołań API huba przez chmurę (API.md pkt 11a) - para do hub/lib/HubCore/src/SealedBox.
// X25519 z jednorazowym kluczem, HKDF-SHA256, AES-128-CCM (nonce z zer: klucz jest nowy przy każdym wywołaniu).

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:pointycastle/export.dart' show AEADParameters, AESEngine, CCMBlockCipher, KeyParameter;

/// Największa treść przed zaszyfrowaniem.
const sealedBoxMax = 65535;

class SealedCall {
  const SealedCall._(this.box, this._replyKey);

  /// base64(klucz jednorazowy | szyfrogram | znacznik).
  final String box;
  final Uint8List _replyKey;

  /// Zaszyfrowanie [plain] dla huba [hubId] o kluczu publicznym [hubKey]. [seed] - klucz jednorazowy, tylko do testów.
  static Future<SealedCall> seal(String hubId, Uint8List hubKey, String plain, {List<int>? seed}) async {
    final x = X25519();
    final pair = await (seed == null ? x.newKeyPair() : x.newKeyPairFromSeed(seed));
    final epk = (await pair.extractPublicKey()).bytes;
    final secret = await (await x.sharedSecretKey(
      keyPair: pair,
      remotePublicKey: SimplePublicKey(hubKey, type: KeyPairType.x25519),
    )).extractBytes();
    if (secret.every((b) => b == 0)) throw const FormatException('Zły klucz huba');
    final keys = await deriveKeys(hubId, epk, hubKey, secret);
    final body = _ccm(true, keys.call, utf8.encode(plain));
    return SealedCall._(base64.encode([...epk, ...body]), keys.reply);
  }

  /// Odpowiedź huba; [FormatException], gdy uszkodzona albo nie od niego.
  String open(String box) => utf8.decode(openWith(_replyKey, base64.decode(box)), allowMalformed: true);
}

/// Klucze wywołania i odpowiedzi z HKDF (`salt` = klucz jednorazowy | klucz huba).
Future<({Uint8List call, Uint8List reply})> deriveKeys(
  String hubId,
  List<int> epk,
  List<int> hubKey,
  List<int> secret,
) async {
  final okm = await (await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
    secretKey: SecretKey(secret),
    nonce: [...epk, ...hubKey],
    info: utf8.encode('ha-call-1|$hubId'),
  )).extractBytes();
  return (call: Uint8List.fromList(okm.sublist(0, 16)), reply: Uint8List.fromList(okm.sublist(16)));
}

/// Odszyfrowanie (szyfrogram | znacznik); [FormatException] przy złym znaczniku.
Uint8List openWith(Uint8List key, List<int> data) {
  if (data.length < 16) throw const FormatException('Za krótka odpowiedź');
  try {
    return _ccm(false, key, data);
  } on FormatException {
    rethrow;
  } on Object {
    throw const FormatException('Uszkodzona odpowiedź');
  }
}

/// Zaszyfrowanie odpowiedzi (podgląd i testy - normalnie robi to hub).
String sealWith(Uint8List key, String plain) => base64.encode(_ccm(true, key, utf8.encode(plain)));

Uint8List _ccm(bool encrypt, Uint8List key, List<int> data) =>
    (CCMBlockCipher(AESEngine())..init(encrypt, AEADParameters(KeyParameter(key), 128, Uint8List(13), Uint8List(0))))
        .process(Uint8List.fromList(data));
