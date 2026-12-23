// Sceny (ARCHITEKTURA.md pkt 4.6, API.md pkt 11-13): `homes/{h}/scenes/{id}` `{"name","actions":[...]}`.
// Akcje jak w automatykach: `{"device","set"}`, `{"delay": s}`, `{"scene": id}`, `{"notify","level"}`, `{"log"}`,
// krok warunkowy `{"if":[warunki],"then":[akcje],"else":[akcje]}` (ARCHITEKTURA pkt 4.5, wykonuje hub).
// Pisze właściciel domu; `updatedAt` (ms) - przy uzgadnianiu z hubem wygrywa nowszy (pkt 11).

import 'json_utils.dart';

/// Przerwa wpisana w sekundach, także z ułamkiem („0.5”, „0,5”); null, gdy nie jest dodatnią liczbą.
num? parseDelay(String? text) {
  final s = num.tryParse((text ?? '').replaceAll(',', '.'));
  return s != null && s.isFinite && s > 0 ? s : null;
}

/// Jedna akcja sceny.
class SceneAction {
  const SceneAction._({
    this.device,
    this.set,
    this.delay,
    this.scene,
    this.notify,
    this.level,
    this.log,
    this.raw,
    Json? source,
  }) : _source = source;

  const SceneAction.set(String device, Json set) : this._(device: device, set: set);
  const SceneAction.delay(num delay) : this._(delay: delay);
  const SceneAction.scene(String scene) : this._(scene: scene);
  const SceneAction.notify(String notify, {String? level = 'info'}) : this._(notify: notify, level: level);
  const SceneAction.log(String log) : this._(log: log);

  /// Krok warunkowy (`if` / `then` / `else`) albo akcja nieznana tej wersji - zapisywana bez zmian.
  const SceneAction.raw(Json raw) : this._(raw: raw);

  final String? device;
  final Json? set;

  /// Sekundy, także z ułamkiem.
  final num? delay;

  /// Inna scena.
  final String? scene;

  /// Powiadomienie domowników (`homes/{h}/notifications`, wysyła hub) i jego waga `info|warning|alarm`.
  final String? notify;
  final String? level;

  /// Wpis w dzienniku huba.
  final String? log;

  /// Akcja w postaci JSON-a ([SceneAction.raw]).
  final Json? raw;

  /// Akcja tak, jak przyszła: zapis bez zmian daje ten sam JSON, także z polami, których ta wersja nie zna.
  final Json? _source;

  bool get isSet => device != null && set != null;

  /// Krok warunkowy „Jeśli…”.
  bool get isBranch => raw?['if'] is List;

  static SceneAction? fromJson(Json j) {
    final device = j['device'], set = j['set'], delay = j['delay'], scene = j['scene'];
    if (device is String && set is Map) {
      return SceneAction._(device: device, set: set.cast<String, dynamic>(), source: j);
    }
    if (delay is num) return SceneAction._(delay: delay, source: j);
    if (scene is String) return SceneAction._(scene: scene, source: j);
    if (j['notify'] is String) {
      final level = j['level'];
      return SceneAction._(notify: j['notify'] as String, level: level is String ? level : 'info', source: j);
    }
    if (j['log'] is String) return SceneAction._(log: j['log'] as String, source: j);
    return j.isEmpty ? null : SceneAction.raw(j);
  }

  Json toJson() =>
      raw ??
      _source ??
      {
        'device': ?device,
        'set': ?set,
        'delay': ?delay,
        'scene': ?scene,
        'notify': ?notify,
        if (notify != null) 'level': level ?? 'info',
        'log': ?log,
      };
}

class Scene {
  const Scene({required this.id, required this.name, this.actions = const [], this.extra = const {}});

  final String id;
  final String name;
  final List<SceneAction> actions;

  /// Pola, których ta wersja nie zna - zapisują się bez zmian.
  final Json extra;

  /// Wersja z chmury (ms).
  int? get updatedAt => extra['updatedAt'] is num ? (extra['updatedAt'] as num).toInt() : null;

  /// Urządzenia, którymi steruje scena (bez zagnieżdżonych scen).
  Set<String> get devices => {for (final a in actions) ?a.device};

  Scene copyWith({String? name, List<SceneAction>? actions}) =>
      Scene(id: id, name: name ?? this.name, actions: actions ?? this.actions, extra: extra);

  /// Ta sama scena, edytowana od wersji [at] (szkic mógł powstać z dawniejszej).
  Scene basedOn(int? at) => at == updatedAt
      ? this
      : Scene(
          id: id,
          name: name,
          actions: actions,
          extra: at == null ? ({...extra}..remove('updatedAt')) : {...extra, 'updatedAt': at},
        );

  factory Scene.fromJson(String id, Json j) => Scene(
    id: id,
    name: asString(j['name'], 'name', 'Scena'),
    actions: [
      for (final a in (j['actions'] is List ? j['actions'] as List : const []))
        if (a is Map) ?SceneAction.fromJson(a.cast<String, dynamic>()),
    ],
    extra: {
      for (final e in j.entries)
        if (e.key != 'name' && e.key != 'actions') e.key: e.value,
    },
  );

  Json toJson() => {
    ...extra,
    'name': name,
    'actions': [for (final a in actions) a.toJson()],
  };
}
