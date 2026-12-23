// Próba (▶): przebieg reguły policzony w telefonie na bieżących stanach. Niczym nie steruje.
// Warunki liczone jak w hubie (API.md pkt 11 „Bloki automatyzacji”): tak, nie albo brak danych (null);
// spełnione jest tylko „tak”.

import 'block_catalog.dart';
import 'block_model.dart';
import 'block_text.dart';

/// Jeden krok próby: podświetlany blok i zdanie o tym, co by się stało.
typedef TrialStep = ({int block, String text});

class TrialEnv {
  const TrialEnv({required this.now, required this.point, this.night});

  final DateTime now;

  /// Bieżąca wartość punktu; null = brak danych.
  final Object? Function(String device, String point) point;

  /// Czy jest po zmroku; null = hub nie podał wschodu i zachodu.
  final bool? night;

  /// Stany z [catalog] i słońce z huba (`"06:41"`).
  factory TrialEnv.live(BlockCatalog catalog, {String? sunrise, String? sunset, DateTime? now}) {
    final t = now ?? DateTime.now();
    final rise = _minutes(sunrise), set = _minutes(sunset), m = t.hour * 60 + t.minute;
    return TrialEnv(
      now: t,
      point: (device, point) {
        Object? v = catalog.device(device)?.state();
        for (final part in point.split('.')) {
          if (v is! Map) return null;
          v = v[part];
        }
        return v;
      },
      night: rise == null || set == null ? null : m < rise || m >= set,
    );
  }
}

int? _minutes(Object? hhmm) {
  final p = hhmm is String ? hhmm.split(':') : const <String>[];
  if (p.length != 2) return null;
  final h = int.tryParse(p[0]), m = int.tryParse(p[1]);
  return h == null || m == null ? null : h * 60 + m;
}

/// null = brak danych: nieznana wartość albo `gt lt gte lte` z czymś, co nie jest liczbą.
bool? compareValues(Object? a, String op, Object? b) {
  bool known(Object? v) => v is bool || v is num || v is String;
  if (!known(a) || !known(b)) return null;
  final eq = a is num && b is num ? (a - b).abs() < 1e-9 : a == b;
  if (op == 'eq') return eq;
  if (op == 'ne') return !eq;
  if (a is! num || b is! num) return null;
  return switch (op) {
    'gt' => a > b,
    'lt' => a < b,
    'gte' => a >= b,
    'lte' => a <= b,
    _ => null,
  };
}

/// Wynik warunku (null = brak danych) i dopisek.
typedef TrialAnswer = ({bool? ok, String? note});

TrialAnswer evalCond(CondBlock? c, TrialEnv env) {
  switch (c) {
    case null:
      return (ok: null, note: 'puste miejsce');
    case AndCond():
      // Jedno „nie” wystarcza; bez niego brak danych gdziekolwiek = brak danych.
      final a = evalCond(c.a, env), b = evalCond(c.b, env);
      if (a.ok == false || b.ok == false) return a.ok == false ? a : b;
      return a.ok == null ? a : (b.ok == null || a.note == null ? b : a);
    case CmpCond():
      final l = c.left;
      return l == null
          ? (ok: null, note: 'puste miejsce')
          : _compare(env.point(l.device, l.point), c.op, c.right, condFor(c));
    case LeafCond():
      final j = c.json;
      bool day(Object? days, DateTime d) => days is! List || days.contains(d.weekday);
      switch (c.kind) {
        case LeafKind.sun:
          final night = env.night;
          if (night == null) return (ok: null, note: 'hub nie zna wschodu i zachodu słońca');
          return (ok: j['sun'] == 'night' ? night : !night, note: null);
        case LeafKind.window:
          final parts = '${j['time']}'.split('-');
          final from = _minutes(parts.first)!, to = _minutes(parts.last)!, m = env.now.hour * 60 + env.now.minute;
          final inside = from < to ? m >= from && m < to : m >= from || m < to;
          // Okno przez północ należy do dnia, w którym się zaczęło.
          final start = from > to && m < to ? DateTime(env.now.year, env.now.month, env.now.day - 1) : env.now;
          return (ok: inside && day(j['days'], start), note: null);
        case LeafKind.days:
          return (ok: day(j['days'], env.now), note: null);
        case LeafKind.state:
          final op = opOf(j)!;
          return _compare(env.point('${j['device']}', '${j['point']}'), op, j[op], condFor(c));
        case LeafKind.unknown:
          return (ok: null, note: 'nie znam tego warunku');
      }
  }
}

TrialAnswer _compare(Object? v, String op, Object? want, num? held) {
  final ok = compareValues(v, op, want);
  if (ok == null) return (ok: null, note: v == null ? 'urządzenie nic nie podaje' : 'to nie jest liczba');
  return (ok: ok, note: ok && held != null ? 'zakładam, że trwa już ${durationText(held)}' : null);
}

/// Przebieg reguły po zdarzeniu.
List<TrialStep> runTrial(RuleDoc doc, BlockText text, TrialEnv env) {
  final out = <TrialStep>[
    (
      block: doc.hat,
      text: doc.when.isEmpty
          ? 'Brakuje „Kiedy”, zakładam, że reguła rusza.'
          : 'Zakładam, że zdarzenie właśnie nastąpiło.',
    ),
  ];
  void add(Block b, String t) => out.add((block: b.id, text: t));

  void walk(List<StepBlock> list) {
    for (final s in list) {
      switch (s) {
        case IfStep():
          final r = evalCond(s.cond, env);
          final what = s.cond == null ? 'pusty warunek' : text.sentence(doc, s.cond!);
          final note = r.note == null ? '' : ' (${r.note})';
          final yes = r.ok ?? false;
          final next = yes || (s.otherwise?.isNotEmpty ?? false) ? '' : '. Pomijam bloki w środku';
          add(
            s,
            'Teraz: $what? ${switch (r.ok) {
              true => 'Tak',
              false => 'Nie',
              null => 'Brak danych, czyli niespełnione',
            }}$note$next.',
          );
          walk(yes ? s.then : s.otherwise ?? const []);
        case LeafStep():
          final said = text.sentence(doc, s);
          add(s, switch (s.kind) {
            StepKind.delay => 'Tu reguła czeka ${durationText(s.json['delay'] as num)} (w próbie chwilę).',
            StepKind.timerStart => 'Reguła zrobiłaby: $said i od razu poszła dalej.',
            StepKind.timerReset => 'Reguła zrobiłaby: $said. Idący timer liczyłby znowu od pełnego czasu.',
            StepKind.timerStop => 'Reguła zrobiłaby: $said. Jego koniec niczego by nie uruchomił.',
            StepKind.unknown => 'Nieznany blok, pomijam.',
            _ => 'Reguła zrobiłaby: $said.',
          });
      }
    }
  }

  walk(doc.then);
  return out;
}
