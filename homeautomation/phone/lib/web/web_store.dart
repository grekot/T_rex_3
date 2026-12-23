// Co strona z edytorem może zapisać w bazie i co zostawia w przeglądarce.

import 'package:shared_preferences/shared_preferences.dart';

import '../blocks/block_drafts.dart';
import '../data/cloud_store.dart';

/// Baza dla strony: czyta wszystko, na co pozwalają reguły, ale pisze tylko automatyki domu i polecenie dla huba,
/// żeby je pobrał. Reszta aplikacji dopisuje w tle np. nazwy urządzeń - na stronie nie powinna.
class AutomationsOnlyStore implements CloudStore {
  AutomationsOnlyStore(this.inner);

  final CloudStore inner;

  static final _rule = RegExp(r'^homes/[^/]+/automations/[^/]+$');
  static final _command = RegExp(r'^commands/[^/]+/[^/]+$');

  static Never _refuse(String path) => throw UnsupportedError('Strona z edytorem nie zapisuje: $path');

  @override
  Stream<Object?> watch(String path) => inner.watch(path);

  @override
  Future<Object?> read(String path) => inner.read(path);

  @override
  Future<List<String>> childKeys(String path) => inner.childKeys(path);

  @override
  Future<void> write(String path, Object? value) async =>
      _rule.hasMatch(path) ? await inner.write(path, value) : _refuse(path);

  @override
  Future<void> update(String path, Map<String, Object?> values) async => _refuse(path);

  @override
  Future<String> push(String path, Object value) async {
    final values = value is Map ? value['values'] : null;
    final reload = values is Map && values.length == 1 && values['reload'] == true;
    return _command.hasMatch(path) && reload ? await inner.push(path, value) : _refuse(path);
  }
}

/// To, co strona trzyma w pamięci przeglądarki (localStorage), poza sesją logowania, którą kasuje samo wylogowanie.
class BrowserData {
  BrowserData({SharedPreferencesAsync? prefs}) : _prefs = prefs ?? SharedPreferencesAsync();

  final SharedPreferencesAsync _prefs;

  /// Szkice, wybrany dom, ikony urządzeń.
  static const prefixes = [RuleDrafts.keyPrefix, 'currentHome_', 'device_icons', 'scenes_'];

  Future<Set<String>> _keys() async => {
    for (final k in await _prefs.getKeys())
      if (prefixes.any(k.startsWith)) k,
  };

  /// Ile automatyk ma niezapisane szkice (ze wszystkich domów).
  Future<int> drafts() async {
    var n = 0;
    try {
      for (final k in await _keys()) {
        if (k.startsWith(RuleDrafts.keyPrefix)) {
          n += (await RuleDrafts(k.substring(RuleDrafts.keyPrefix.length)).load()).length;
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
