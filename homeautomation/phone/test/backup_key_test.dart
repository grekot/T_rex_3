// Klucz kopii ustawień huba: wspólny wektor z hub/test/test_backupseal i tools/test_backup_crypto.py (klucze zmyślone).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/data/backup_key.dart';

const _hub = 'hub-aabbcc';
const _code = '008J-4CT4-ANK7-F24S-NAXW-SQFE-ZZB6';
const _pub = '3cd4c483aa95d9068bc9a6b75e159839dd88bbdb98f48dfd5ba5c622f795c445';
const _kid = 'a7dcb51f10f83b06d01f1ee32a5e997a';
const _proof = 'ec29992405ecb2df1ee8eb441e49562a';
const _plain = '{"v":1,"hub":"hub-aabbcc","devices":{"lampa-1":{"token":"zmyślony"}}}';
const _box =
    'B6N8vBQgk8i3VdwbEOhstCY3StFqqFPtC9/AsrhtHHzZKaSGv3dVnEpOimNAMMgx5CsOgl57SimN3ZXf4hP6uoBa6h9Cm4xnAz+KMZq2bUHm'
    'eJ9bKVM6rZ8ysRwsoE1r8PwrP2VbFMZjB0IE3j+qvJGllbS7fQ==';

void main() {
  test('wspólny wektor: kod, klucz, szyfr i dowód', () async {
    final k = await BackupKey.fromCode(_code);
    expect((k.publicHex, k.kid, await k.code()), (_pub, _kid, _code));
    final r = await k.open(_hub, _box);
    expect(r.proof, _proof);
    expect(jsonEncode(r.data), _plain);
    final s = await BackupKey.seal(k.publicKey, _hub, _plain, seed: [for (var i = 1; i <= 32; i++) i]);
    expect((s.box, s.proof), (_box, _proof));
  });

  test('kod: małe litery, odstępy i mylone znaki przechodzą, literówka nie; komunikat bez kodu', () async {
    final loose = _code.toLowerCase().replaceAll('-', ' ').replaceAll('0', 'o');
    expect((await BackupKey.fromCode(' $loose ')).kid, _kid);
    for (var i = 0; i < _code.length; i++) {
      if (_code[i] == '-') continue;
      final wrong = _code.replaceRange(i, i + 1, _code[i] == '2' ? '3' : '2');
      await expectLater(
        BackupKey.fromCode(wrong),
        throwsA(isA<RecoveryCodeException>().having((e) => '$e', 'tekst', isNot(contains(wrong.substring(0, 4))))),
      );
    }
    for (final bad in ['', _code.substring(1), '${_code.substring(1)}U', '$_code-2222']) {
      await expectLater(BackupKey.fromCode(bad), throwsA(isA<RecoveryCodeException>()));
    }
    for (var i = 0; i < 50; i++) {
      final k = await BackupKey.random();
      expect((await BackupKey.fromCode(await k.code())).kid, k.kid);
    }
  });

  test('cudza, uszkodzona i obca kopia: błąd bez treści', () async {
    final k = await BackupKey.fromCode(_code), other = await BackupKey.random();
    final bad = _box.replaceRange(60, 61, _box[60] == 'A' ? 'B' : 'A');
    for (final f in [
      () => other.open(_hub, _box),
      () => k.open('hub-ddeeff', _box),
      () => k.open(_hub, bad),
      () => k.open(_hub, 'AAAA'),
      () async => k.open(_hub, (await BackupKey.seal(k.publicKey, _hub, 'tajne nie-json')).box),
      () async => k.open(_hub, (await BackupKey.seal(k.publicKey, _hub, '{"hub":"hub-inny"}')).box),
    ]) {
      await expectLater(f(), throwsA(isA<FormatException>().having((e) => '$e', 'tekst', isNot(contains('tajne')))));
    }
    await expectLater(BackupKey.seal(List.filled(32, 0), _hub, _plain), throwsA(anything));
  });

  test('kopia większa niż 64 kB', () async {
    final k = await BackupKey.random();
    final plain = jsonEncode({'hub': _hub, 'x': 'a' * 150000});
    final r = await k.open(_hub, (await BackupKey.seal(k.publicKey, _hub, plain)).box);
    expect((r.data['x'] as String).length, 150000);
  });

  test('klucze domu: stary zostaje do potwierdzenia nowego, nieużywane znikają, nic w toString', () async {
    final store = MemoryBackupKeyStore();
    final a = await BackupKey.random(), b = await BackupKey.random();
    final ring = await store.read('h1')
      ..propose('hub-1', a);
    expect((ring.kidOf('hub-1'), ring.nextOf('hub-1')), (null, a.kid));
    ring
      ..confirm('hub-1', a)
      ..propose('hub-1', b);
    await store.write('h1', ring);
    final again = await store.read('h1');
    expect((again.kidOf('hub-1'), again.nextOf('hub-1')), (a.kid, b.kid));
    expect((await again.key(a.kid))?.publicHex, a.publicHex);
    expect((await again.shared('hub-2'))?.kid, a.kid);
    again.cancel('hub-1');
    expect(await again.key(b.kid), isNull);
    again
      ..propose('hub-1', b)
      ..confirm('hub-1', b);
    expect((await again.key(a.kid), (await again.key(b.kid))?.kid), (null, b.kid));
    expect((await store.read('h2')).isEmpty, isTrue);
    expect('$again $b', isNot(contains(await b.code())));
    expect(const NoBackupKeyStore().keeps, isFalse);
  });
}
