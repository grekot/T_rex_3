// Szkice reguł: niedokończona edycja zostaje w telefonie, bo hub nie przyjmie reguły bez „Kiedy” albo bez kroków.

import 'dart:convert';

import '../data/dashboard_store.dart';
import '../models/json_utils.dart';

/// Szkice jednego domu: id reguły (nowa: `new-…`) → treść z [RuleDoc.toDraft].
class RuleDrafts {
  RuleDrafts(this.homeId, {TextCache? cache, this.scenes = false}) : _given = cache;

  final String homeId;

  /// Szkice scen, osobno od reguł.
  final bool scenes;
  final TextCache? _given;
  late final TextCache _cache = _given ?? PrefsTextCache();

  static const newPrefix = 'new-';
  static const keyPrefix = 'rule_drafts_', scenePrefix = 'scene_drafts_';

  /// Bloki odłożone na bok: osobno od szkiców, bo zostają także po zapisie.
  static const asidePrefix = 'rule_aside_', sceneAsidePrefix = 'scene_aside_';

  static String newKey() => '$newPrefix${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';

  String get _key => '${scenes ? scenePrefix : keyPrefix}$homeId';
  String get _asideKey => '${scenes ? sceneAsidePrefix : asidePrefix}$homeId';

  Future<void> _last = Future.value();

  Future<Map<String, Json>> load() async => {
    for (final e in (await _read(_key)).entries)
      if (e.value is Map) e.key: (e.value! as Map).cast<String, dynamic>(),
  };

  /// Odłożone bloki: id reguły → grupy z [AutomationDoc.asideJson].
  Future<Map<String, List<Object?>>> aside() async => {
    for (final e in (await _read(_asideKey)).entries)
      if (e.value case final List<Object?> l when l.isNotEmpty) e.key: l,
  };

  Future<Map<String, Object?>> _read(String key) async {
    try {
      final raw = await _cache.get(key);
      return raw == null ? {} : (jsonDecode(raw) as Map).cast<String, Object?>();
    } on Object {
      // Uszkodzony zapis albo pamięć niedostępna: edytor działa dalej, tylko bez szkiców.
      return {};
    }
  }

  /// Zapis po kolei, żeby szybkie zmiany się nie wyprzedzały; [draft] null = usuń.
  Future<void> put(String id, Json? draft) => _write(_key, id, draft);

  Future<void> putAside(String id, List<Json> groups) => _write(_asideKey, id, groups.isEmpty ? null : groups);

  /// Automatyka albo scena usunięta.
  Future<void> forget(String id) async {
    await put(id, null);
    await putAside(id, const []);
  }

  Future<void> _write(String key, String id, Object? value) => _last = _last.then((_) async {
    final all = await _read(key);
    if (value == null && !all.containsKey(id)) return;
    value == null ? all.remove(id) : all[id] = value;
    try {
      await _cache.set(key, jsonEncode(all));
    } on Object {
      // jak wyżej
    }
  });
}
