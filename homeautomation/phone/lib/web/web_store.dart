// Co strona zostawia w przeglądarce i co z tego kasuje wylogowanie.

import 'package:shared_preferences/shared_preferences.dart';

import '../blocks/block_drafts.dart';

/// To, co strona trzyma w pamięci przeglądarki (localStorage), poza sesją logowania, którą kasuje samo wylogowanie.
class BrowserData {
  BrowserData({SharedPreferencesAsync? prefs}) : _prefs = prefs ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _prefs;

  /// Wszystko poza `hubKey_`: to klucze publiczne hubów, dzięki którym strona zauważy podmianę po ponownym logowaniu.
  static const prefixes = [
    RuleDrafts.keyPrefix,
    RuleDrafts.scenePrefix,
    'currentHome_',
    'device_icons',
    'scenes_',
    'local_',
    'dash',
    'rooms',
    'notif_',
    'fw_',
    'ewelink_',
  ];

  Future<Set<String>> _keys() async => {
    for (final k in await _prefs.getKeys())
      if (prefixes.any(k.startsWith)) k,
  };

  /// Ile automatyk i scen ma niezapisane szkice (ze wszystkich domów).
  Future<int> drafts() async {
    var n = 0;
    try {
      for (final k in await _keys()) {
        for (final scenes in [false, true]) {
          final prefix = scenes ? RuleDrafts.scenePrefix : RuleDrafts.keyPrefix;
          if (k.startsWith(prefix)) n += (await RuleDrafts(k.substring(prefix.length), scenes: scenes).load()).length;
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
