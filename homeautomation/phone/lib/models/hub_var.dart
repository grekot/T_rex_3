// Zmienne huba (docs/ZMIENNE.md): nazwane wartości wspólne dla automatyk i scen. Czysty Dart.

import 'dart:convert';

import 'calc.dart';
import 'describe.dart';
import 'home.dart';
import 'hub.dart';
import 'json_utils.dart';
import 'scene.dart';

/// Nazwa w liście `blocks` huba, który zna zmienne.
const varFeature = 'var';

/// Tyle zmiennych mieści hub.
const maxHubVars = 30;

const maxVarNameBytes = 32, maxVarUnitBytes = 8, maxVarIdLength = 24, maxVarDecimals = 3;

/// Zakres liczby w hubie.
const maxVarNumber = 1000000;

/// Punkt zmiennej w State i w opisie huba.
const varPrefix = 'vars.';

String varPoint(String id) => id.isEmpty ? '' : '$varPrefix$id';

/// Id zmiennej z punktu `vars.<id>`; null = to inny punkt.
String? varIdOf(String? point) =>
    point != null && point.startsWith(varPrefix) ? point.substring(varPrefix.length) : null;

/// Liczba zaokrąglona jak w hubie i w jego zakresie.
num varNumber(num v) {
  final r = calcRound(v).clamp(-maxVarNumber, maxVarNumber);
  return r == r.roundToDouble() ? r.round() : r;
}

class HubVar {
  const HubVar({
    required this.id,
    required this.name,
    required this.number,
    this.start,
    this.unit,
    this.decimals,
    this.extra = const {},
  });

  final String id;
  final String name;

  /// Liczba; inaczej tak / nie.
  final bool number;

  /// Wartość początkowa z definicji; null = domyślna.
  final Object? start;

  /// Tylko do wyświetlania liczby.
  final String? unit;
  final int? decimals;

  /// Pola, których ta wersja nie zna.
  final Json extra;

  Object get startValue => number ? (start is num ? start! : 0) : start == true;

  /// null = typ nieznany tej wersji (np. tekst z nowszego huba).
  static HubVar? fromJson(String id, Object? j) {
    if (j is! Map || (j['type'] != 'bool' && j['type'] != 'number')) return null;
    final name = j['name'], unit = j['unit'], decimals = j['decimals'];
    return HubVar(
      id: id,
      name: name is String && name.isNotEmpty ? name : id,
      number: j['type'] == 'number',
      start: j['start'],
      unit: unit is String && unit.isNotEmpty ? unit : null,
      decimals: decimals is num ? decimals.toInt() : null,
      extra: {
        for (final e in j.entries)
          if (!const {'name', 'type', 'start', 'unit', 'decimals'}.contains(e.key)) '${e.key}': e.value,
      },
    );
  }

  Json toJson() => {
    ...extra,
    'name': name,
    'type': number ? 'number' : 'bool',
    'start': startValue,
    if (number) ...{'unit': ?unit, 'decimals': ?decimals},
  };

  /// Wartość [v] tego typu.
  bool accepts(Object? v) => number ? v is num : v is bool;

  /// „tak”, „4”, „21,5 °C”; null = hub jeszcze nic nie podał.
  String text(Object? v) {
    if (!accepts(v)) return '—';
    if (v is bool) return v ? 'tak' : 'nie';
    final n = v! as num, d = decimals;
    final s = d == null ? (n == n.roundToDouble() ? '${n.round()}' : '$n') : n.toStringAsFixed(d);
    return [s.replaceAll('.', ',').replaceAll('-', '−'), ?unit].join(' ');
  }

  /// Odczyt do puzli: stan albo pomiar.
  DataPoint get point => DataPoint(
    key: varPoint(id),
    name: name,
    kind: number ? PointKind.sensor : PointKind.status,
    unit: unit,
    decimals: decimals,
  );

  /// Do kafelka pulpitu: przełącznik albo liczba z − / +. Opis z huba ma tylko odczyt, bo starszy zegarek i starsza
  /// aplikacja nie umieją ustawić punktu z kropką w nazwie.
  DataPoint get control => DataPoint(
    key: varPoint(id),
    name: name,
    kind: number ? PointKind.setpoint : PointKind.switchKind,
    unit: unit,
    decimals: decimals,
    step: number ? const [1.0, 0.1, 0.01, 0.001][(decimals ?? 0).clamp(0, maxVarDecimals)] : null,
    access: AccessLevel.control,
  );
}

/// Definicje z Config huba, po nazwie.
List<HubVar> hubVars(Object? config) {
  final all = config is Map ? config['vars'] : null;
  return [
    if (all is Map)
      for (final e in all.entries) ?HubVar.fromJson('${e.key}', e.value),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// Bieżąca wartość ze State huba; null = nieznana.
Object? hubVarValue(Json? state, String id) {
  final all = state?['vars'];
  return all is Map ? all[id] : null;
}

/// Id z nazwy, inne niż [taken]; potem się nie zmienia, więc zmiana nazwy nie psuje reguł. Zaczyna się literą, bo
/// klucze z samych cyfr baza oddaje jako tablicę.
String newVarId(String name, Iterable<String> taken) {
  const pl = {'ą': 'a', 'ć': 'c', 'ę': 'e', 'ł': 'l', 'ń': 'n', 'ó': 'o', 'ś': 's', 'ź': 'z', 'ż': 'z'};
  String cut(String s, int n) => (s.length > n ? s.substring(0, n) : s).replaceAll(RegExp(r'^-+|-+$'), '');
  final slug = name.toLowerCase().split('').map((c) => pl[c] ?? c).join().replaceAll(RegExp('[^a-z0-9]+'), '-');
  final trimmed = slug.replaceAll(RegExp(r'^-+'), ''), used = taken.toSet();
  final base = cut(trimmed.startsWith(RegExp('[0-9]')) ? 'z$trimmed' : trimmed, maxVarIdLength);
  final first = base.isEmpty ? 'zmienna' : base;
  var id = first;
  for (var n = 2; used.contains(id); n++) {
    id = '${cut(first, maxVarIdLength - '-$n'.length)}-$n';
  }
  return id;
}

/// Dlaczego nazwa nie pasuje; [others] - pozostałe zmienne.
String? varNameError(String name, Iterable<HubVar> others) {
  if (name.isEmpty) return null;
  if (utf8.encode(name).length > maxVarNameBytes) return 'Za długa nazwa, polskie litery liczą się podwójnie.';
  final low = name.toLowerCase();
  return others.any((v) => v.name.toLowerCase() == low) ? 'Masz już zmienną o tej nazwie.' : null;
}

/// Id zmiennych użytych gdziekolwiek w kawałku JSON-a reguły albo sceny.
Set<String> varNames(Object? j) => switch (j) {
  final List<Object?> l => {for (final x in l) ...varNames(x)},
  final Map<Object?, Object?> m => {
    if (m['var'] case final String v when v.isNotEmpty) v,
    // Hub rozumie też zwykły stan na swoim punkcie `vars.<id>`.
    if (m['point'] case final String p) ?varIdOf(p),
    for (final e in m.entries)
      // `set` urządzenia to pola tego urządzenia, a nie zmienne.
      if (e.key != 'set' || !m.containsKey('device')) ...varNames(e.value),
  },
  _ => {},
};

/// Gdzie używana jest zmienna [id]: nazwy automatyk (każda raz, niezależnie od liczby stosów) i scen.
({List<String> rules, List<String> scenes}) varUsers(String id, List<Automation> rules, List<Scene> scenes) => (
  rules: {
    for (final a in rules)
      if (varNames([a.when, a.conditions, a.then]).contains(id)) a.group ?? a.id: a.name,
  }.values.toList(),
  scenes: [
    for (final s in scenes)
      if (varNames([for (final a in s.actions) a.toJson()]).contains(id)) s.name,
  ],
);
