// Co strona może zapisać w bazie i co zostawia w przeglądarce.

import 'package:shared_preferences/shared_preferences.dart';

import '../blocks/block_drafts.dart';
import '../data/cloud_store.dart';
import 'web_sonoffs.dart';

/// Baza dla strony: czyta wszystko, na co pozwalają reguły, ale pisze tylko to, co jest na jej ekranach: automatyki,
/// Sonoffy z eWeLink (wpis, nazwa, pokój, przełącznik) i polecenia dla huba, które ich dotyczą. Reszta aplikacji dopisuje
/// w tle np. nazwy urządzeń - na stronie nie powinna.
class WebPageStore implements CloudStore {
  WebPageStore(this.inner);

  final CloudStore inner;

  static const _sonoff = r'ewelink-[0-9a-zA-Z]+(-\d)?';
  static final _rule = RegExp(r'^homes/[^/]+/automations/[^/]+$');
  static final _room = RegExp(r'^homes/[^/]+/rooms/[^/]+$');
  static final _sonoffIndex = RegExp('^homes/[^/]+/deviceIndex/$_sonoff\$');
  static final _sonoffMirror = RegExp('^homes/[^/]+/devices/$_sonoff\$');
  static final _command = RegExp(r'^commands/[^/]+/[^/]+$');
  static final _sonoffCommand = RegExp('^commands/[^/]+/$_sonoff\$');

  static Never _refuse(String path) => throw UnsupportedError('Strona nie zapisuje: $path');

  @override
  Stream<Object?> watch(String path) => inner.watch(path);

  @override
  Future<Object?> read(String path) => inner.read(path);

  @override
  Future<List<String>> childKeys(String path) => inner.childKeys(path);

  @override
  Future<void> write(String path, Object? value) async {
    final ok =
        _rule.hasMatch(path) ||
        (_room.hasMatch(path) && value != null) ||
        // Usunięty Sonoff znika z listy domu i z lustra huba.
        (value == null && (_sonoffIndex.hasMatch(path) || _sonoffMirror.hasMatch(path)));
    return ok ? await inner.write(path, value) : _refuse(path);
  }

  @override
  Future<void> update(String path, Map<String, Object?> values) async =>
      _sonoffIndex.hasMatch(path) && values.keys.every(const {'type', 'name', 'via'}.contains)
      ? await inner.update(path, values)
      : _refuse(path);

  @override
  Future<String> push(String path, Object value) async {
    final values = value is Map ? value['values'] : null;
    final ok =
        _command.hasMatch(path) &&
        values is Map &&
        values.isNotEmpty &&
        (_sonoffCommand.hasMatch(path) ? values.entries.every(_sonoffValue) : _hubValue(values));
    return ok ? await inner.push(path, value) : _refuse(path);
  }

  /// „Pobierz reguły” albo zaszyfrowane polecenie eWeLink - nic jawnego.
  static bool _hubValue(Map<Object?, Object?> v) {
    if (v.length != 1) return false;
    if (v['reload'] == true) return true;
    final e = v['ewelink'];
    return e is Map && e.keys.every(const {'v', 'kid', 'id', 'ts', 'epk', 'iv', 'ct'}.contains);
  }

  /// Przełącznik kanału albo nazwa.
  static bool _sonoffValue(MapEntry<Object?, Object?> e) {
    final k = '${e.key}', v = e.value;
    if (RegExp(r'^on[1-4]?$').hasMatch(k)) return v is bool;
    if (k == 'name') return v is String;
    return RegExp(r'^ch[1-4]$').hasMatch(k) && v is Map && v.length == 1 && v['name'] is String;
  }
}

/// To, co strona trzyma w pamięci przeglądarki (localStorage), poza sesją logowania, którą kasuje samo wylogowanie.
class BrowserData {
  BrowserData({SharedPreferencesAsync? prefs}) : _prefs = prefs ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _prefs;

  /// Szkice, bloki odłożone na bok, wybrany dom, ikony urządzeń, zapamiętane dane aplikacji eWeLink.
  static const prefixes = [
    RuleDrafts.keyPrefix,
    RuleDrafts.asidePrefix,
    'currentHome_',
    'device_icons',
    'scenes_',
    EwelinkAppData.keyPrefix,
  ];

  Future<Set<String>> _keys() async => {
    for (final k in await _prefs.getKeys())
      if (prefixes.any(k.startsWith)) k,
  };

  /// Ile automatyk ma niezapisane szkice albo bloki odłożone na bok (ze wszystkich domów).
  Future<int> drafts() async {
    var n = 0;
    try {
      final homes = {
        for (final k in await _keys())
          for (final p in const [RuleDrafts.keyPrefix, RuleDrafts.asidePrefix])
            if (k.startsWith(p)) k.substring(p.length),
      };
      for (final h in homes) {
        final d = RuleDrafts(h);
        n += {...(await d.load()).keys, ...(await d.aside()).keys}.length;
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
