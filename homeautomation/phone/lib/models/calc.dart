// Działania na zmiennych (docs/ZMIENNE.md pkt 6): liczenie i zapis słowami. Czysty Dart.
//
// Wyrażenie to liczba, `{"var"}`, `{"device","point"}` albo `{"calc":działanie,"a":…,"b":…}`.

import 'dart:math' as math;

/// Nazwa w liście `blocks` huba, który umie liczyć.
const calcFeature = 'calc';

/// Tyle działań jedno w drugim przyjmuje hub.
const maxCalcDepth = 5;

/// Tyle poziomów zapisu reguły albo sceny czyta hub; starszy, bez działań, mniej.
int maxRuleLevels(Set<String> features) => features.isEmpty || features.contains(calcFeature) ? 28 : 24;

/// Poziomy obiektów i list w [j], razem z nim samym.
int jsonLevels(Object? j) {
  final parts = switch (j) {
    final Map<Object?, Object?> m => m.values,
    final List<Object?> l => l,
    _ => null,
  };
  return parts == null ? 0 : 1 + parts.fold(0, (m, x) => math.max(m, jsonLevels(x)));
}

const calcOps = ['add', 'sub', 'mul', 'div', 'mod', 'min', 'max', 'round', 'abs'];

const calcSigns = {'add': '+', 'sub': '−', 'mul': '×', 'div': '÷'};

/// Działanie na jednej liczbie (bez `b`).
bool isUnaryCalc(String op) => op == 'round' || op == 'abs';

/// Dlaczego nie da się policzyć.
enum CalcFail { noData, zero, type, range }

/// Poniżej tego hub uznaje różnicę za niedokładny zapis ułamków.
const _tiny = 1e-9;

typedef CalcResult = ({num? value, CalcFail? fail});

/// Do całości, połówki od zera; 43,49999999999999 (4,35 × 10) to też połówka.
double _whole(double v) => (v.abs() + 0.5 + _tiny).floorToDouble() * (v < 0 ? -1 : 1);

/// Wynik jak w hubie: 3 miejsca po przecinku.
num calcRound(num v) {
  final r = _whole(v * 1000) / 1000;
  return r == r.roundToDouble() ? r.round() : r;
}

/// Liczy [w] na pełnej dokładności i zaokrągla dopiero cały wynik; [read] - wartość zmiennej albo pomiaru.
CalcResult calcValue(Object? w, Object? Function(Map<Object?, Object?> place) read) {
  CalcResult fail(CalcFail f) => (value: null, fail: f);
  CalcResult of(Object? w) {
    if (w is num) return (value: w, fail: null);
    if (w is! Map) return fail(CalcFail.type);
    final op = w['calc'];
    if (op == null) {
      final v = read(w);
      return v is num ? (value: v, fail: null) : fail(v == null ? CalcFail.noData : CalcFail.type);
    }
    final x = of(w['a']), a = x.value?.toDouble();
    if (a == null) return x;
    if (op == 'round') return (value: _whole(a), fail: null);
    if (op == 'abs') return (value: a.abs(), fail: null);
    final y = of(w['b']), b = y.value?.toDouble();
    if (b == null) return y;
    if ((op == 'div' || op == 'mod') && b.abs() < _tiny) return fail(CalcFail.zero);
    final double? r = switch (op) {
      'add' => a + b,
      'sub' => a - b,
      'mul' => a * b,
      'div' => a / b,
      'mod' => _mod(a, b),
      'min' => a < b ? a : b,
      'max' => a > b ? a : b,
      _ => null,
    };
    if (r == null) return fail(CalcFail.type);
    return r.isFinite ? (value: r, fail: null) : fail(CalcFail.range);
  }

  final r = of(w), v = r.value;
  // Sama liczba, zmienna i pomiar zostają, jak są.
  return v == null || (w is! Map || w['calc'] == null) ? r : (value: calcRound(v), fail: null);
}

/// Reszta ze znakiem dzielnika: `-1 mod 3 = 2`.
double _mod(double a, double b) {
  final r = a - b * (a / b).floorToDouble();
  return r.abs() < _tiny || (r - b).abs() < _tiny ? 0 : r;
}

/// Działanie zwykłym zapisem, z nawiasami tylko tam, gdzie bez nich znaczyłoby co innego: „(a − b) × 2”.
String calcText(
  Object? w, {
  required String Function(Map<Object?, Object?> place) place,
  required String Function(num v) number,
}) => _written(w, place, number).text;

/// [level]: 0 słowa („reszta z …”), 1 dodawanie, 2 mnożenie, 3 pojedyncza wartość.
({String text, int level}) _written(
  Object? w,
  String Function(Map<Object?, Object?>) place,
  String Function(num) number,
) {
  if (w is num) return (text: number(w), level: 3);
  if (w is! Map) return (text: '?', level: 3);
  final op = w['calc'];
  if (op is! String) return (text: place(w), level: 3);
  String part(String key, int level, {bool right = false}) {
    final v = w[key], t = _written(v, place, number);
    return t.level < level || (right && v is num && v < 0) ? '(${t.text})' : t.text;
  }

  return switch (op) {
    'add' => (text: '${part('a', 1)} + ${part('b', 1, right: true)}', level: 1),
    'sub' => (text: '${part('a', 1)} − ${part('b', 2, right: true)}', level: 1),
    'mul' => (text: '${part('a', 2)} × ${part('b', 2, right: true)}', level: 2),
    'div' => (text: '${part('a', 2)} ÷ ${part('b', 3, right: true)}', level: 2),
    'mod' => (text: 'reszta z ${part('a', 3)} ÷ ${part('b', 3, right: true)}', level: 0),
    'min' => (text: 'mniejsza z ${part('a', 3)} i ${part('b', 3)}', level: 0),
    'max' => (text: 'większa z ${part('a', 3)} i ${part('b', 3)}', level: 0),
    'round' => (text: 'zaokrąglij ${part('a', 3)}', level: 0),
    'abs' => (text: '${part('a', 3)} bez znaku', level: 0),
    _ => (text: '?', level: 3),
  };
}
