// Czego strona nie zapisze w bazie, co zostawia w przeglądarce i co z tego kasuje wylogowanie.

import 'package:shared_preferences/shared_preferences.dart';

import '../blocks/block_drafts.dart';
import '../data/cloud_store.dart';

/// Baza strony. Granic dostępu pilnują reguły, ale nie zaglądają one do treści poleceń, a polecenie leży w bazie jawnie.
/// Tu nie przejdzie więc żaden sekret: hasła, tokeny i klucze idą tylko zaszyfrowane (API.md pkt 11 i 11a).
class SealedStore implements CloudStore {
  SealedStore(this.inner);

  final CloudStore inner;

  static const _secrets = {'token', 'password', 'localKey', 'devicekey', 'appSecret', 'secret', 'psk'};
  static const _sealed = {'v', 'kid', 'id', 'ts', 'epk', 'iv', 'ct'};

  /// Pusty tekst to „usuń”, więc niczego nie zdradza.
  static bool _open(Object? v) => switch (v) {
    final Map<Object?, Object?> m => m.entries.any(
      (e) => _secrets.contains(e.key) ? e.value != null && e.value != '' && e.value is! bool : _open(e.value),
    ),
    final List<Object?> l => l.any(_open),
    _ => false,
  };

  @override
  Future<String> push(String path, Object value) async {
    if (path.startsWith('commands/')) {
      final values = value is Map ? value['values'] : null;
      final ewelink = values is Map ? values['ewelink'] : null;
      if (_open(value) || (ewelink != null && !(ewelink is Map && ewelink.keys.every(_sealed.contains)))) {
        throw UnsupportedError('Strona nie wyśle jawnych danych: $path');
      }
    }
    return inner.push(path, value);
  }

  @override
  Stream<Object?> watch(String path) => inner.watch(path);
  @override
  Future<Object?> read(String path) => inner.read(path);
  @override
  Future<List<String>> childKeys(String path) => inner.childKeys(path);
  @override
  Future<void> write(String path, Object? value) => inner.write(path, value);
  @override
  Future<void> update(String path, Map<String, Object?> values) => inner.update(path, values);
}

/// To, co strona trzyma w pamięci przeglądarki (localStorage), poza sesją logowania, którą kasuje samo wylogowanie.
class BrowserData {
  BrowserData({SharedPreferencesAsync? prefs}) : _prefs = prefs ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _prefs;

  /// Wszystko poza `hubKey_`: to klucze publiczne hubów, dzięki którym strona zauważy podmianę po ponownym logowaniu.
  static const prefixes = [
    ..._rules,
    ..._scenes,
    'currentHome_',
    'device_icons',
    'scenes_',
    'local_',
    'dash',
    'rooms',
    'notif_',
    'fw_',
    'ewelink_',
    'photo_',
  ];
  static const _rules = [RuleDrafts.keyPrefix, RuleDrafts.asidePrefix];
  static const _scenes = [RuleDrafts.scenePrefix, RuleDrafts.sceneAsidePrefix];

  Future<Set<String>> _keys() async => {
    for (final k in await _prefs.getKeys())
      if (prefixes.any(k.startsWith)) k,
  };

  /// Ile automatyk i scen ma niezapisane szkice albo bloki odłożone na bok (ze wszystkich domów).
  Future<int> drafts() async {
    var n = 0;
    try {
      final keys = await _keys();
      for (final (scenes, own) in const [(false, _rules), (true, _scenes)]) {
        final homes = {
          for (final k in keys)
            for (final p in own)
              if (k.startsWith(p)) k.substring(p.length),
        };
        for (final h in homes) {
          final d = RuleDrafts(h, scenes: scenes);
          n += {...(await d.load()).keys, ...(await d.aside()).keys}.length;
        }
      }
    } on Object {
      // pamięć niedostępna - szkiców też nie ma
    }
    return n;
  }

  Future<void> clear() async {
    final keys = await _keys();
    if (keys.isNotEmpty) await _prefs.clear(allowList: keys);
  }
}
