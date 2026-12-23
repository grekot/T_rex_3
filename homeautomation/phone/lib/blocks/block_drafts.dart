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

  static String newKey() => '$newPrefix${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';

  String get _key => '${scenes ? scenePrefix : keyPrefix}$homeId';

  Future<void> _last = Future.value();

  Future<Map<String, Json>> load() async {
    try {
      final raw = await _cache.get(_key);
      if (raw == null) return {};
      return {
        for (final e in (jsonDecode(raw) as Map).entries)
          if (e.value is Map) '${e.key}': (e.value as Map).cast<String, dynamic>(),
      };
    } on Object {
      // Uszkodzony zapis albo pamięć niedostępna: edytor działa dalej, tylko bez szkiców.
      return {};
    }
  }

  /// Zapis po kolei, żeby szybkie zmiany się nie wyprzedzały; [draft] null = usuń.
  Future<void> put(String id, Json? draft) => _last = _last.then((_) async {
    final all = await load();
    if (draft == null && !all.containsKey(id)) return;
    draft == null ? all.remove(id) : all[id] = draft;
    try {
      await _cache.set(_key, jsonEncode(all));
    } on Object {
      // jak wyżej
    }
  });
}
