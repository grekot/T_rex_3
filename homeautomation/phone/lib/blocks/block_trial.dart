// Próba (▶): przebieg reguły policzony w telefonie na bieżących stanach. Niczym nie steruje.
// Warunki liczone jak w hubie (API.md pkt 11 „Bloki automatyzacji”): tak, nie albo brak danych (null);
// spełnione jest tylko „tak”.

import '../models/calc.dart';
import '../models/hub.dart';
import '../models/hub_var.dart';
import 'block_catalog.dart';
import 'block_model.dart';
import 'block_text.dart';

/// Jeden krok próby: podświetlany blok i zdanie o tym, co by się stało.
typedef TrialStep = ({int block, String text});

class TrialEnv {
  TrialEnv({required this.now, required this.point, this.night});

  final DateTime now;

  /// Bieżąca wartość punktu; null = brak danych.
  final Object? Function(String device, String point) point;

  /// Zmienne zmienione przez bloki próby: tylko tutaj, hub o nich nie wie.
  final vars = <String, Object?>{};

  Object? value(String device, String point) {
    final id = device == varDevice ? varIdOf(point) : null;
    return id != null && vars.containsKey(id) ? vars[id] : this.point(device, point);
  }

  /// Wartość owalu: liczba, tak / nie, tekst albo powód, dla którego jej nie ma.
  ({Object? value, CalcFail? fail}) oval(OvalBlock v) {
    Object? read(Map<Object?, Object?> j) {
      final p = placeOf(j.cast<String, dynamic>());
      return value('${p.device}', '${p.point}');
    }

    if (v is CalcBlock) return calcValue(v.toJson(), read);
    final now = read(v.toJson());
    return (value: now, fail: now == null ? CalcFail.noData : null);
  }

  /// Warunek zależy od zmiennej, którą próba już zmieniła, więc odpowiedź huba jest o czymś innym.
  bool _changed(CondBlock? c) {
    return switch (c) {
      null => false,
      JoinCond() || NotCond() => c.parts.any(_changed),
      CmpCond() => c.ovals.any((v) => v is ValueBlock && v.isVar && vars.containsKey(varIdOf(v.point))),
      LeafCond() => c.isVar && vars.containsKey(c.json['var']),
    };
  }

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

/// Wyniki warunków z huba: id bloku → odpowiedź.
typedef HubAnswers = Map<int, TrialAnswer>;

/// Odpowiedzi [test] przypisane do bloków [doc].
HubAnswers hubAnswers(RuleDoc doc, RuleTest test) => {
  for (final c in test.conditions)
    ?doc.blockAt(c.path): (
      ok: c.result,
      note: c.result == null && c.now == true ? 'teraz spełnione, ale hub jeszcze nie śledzi, jak długo to trwa' : null,
    ),
};

/// [hub] - wyniki z huba; pierwszeństwo przed liczeniem w telefonie.
TrialAnswer evalCond(CondBlock? c, TrialEnv env, {HubAnswers hub = const {}}) {
  if (hub[c?.id] case final TrialAnswer known when !env._changed(c)) return known;
  switch (c) {
    case null:
      return (ok: null, note: 'puste miejsce');
    case JoinCond():
      // Jedna odpowiedź „nie” (dla „lub”: „tak”) wystarcza; bez niej brak danych gdziekolwiek = brak danych.
      final a = evalCond(c.a, env, hub: hub), b = evalCond(c.b, env, hub: hub);
      if (a.ok == c.any || b.ok == c.any) return a.ok == c.any ? a : b;
      return a.ok == null ? a : (b.ok == null || a.note == null ? b : a);
    case NotCond():
      final a = evalCond(c.a, env, hub: hub), ok = a.ok;
      return (ok: ok == null ? null : !ok, note: a.note);
    case CmpCond():
      final l = c.left, o = c.other;
      if (l == null) return (ok: null, note: 'puste miejsce');
      final a = env.oval(l), b = o == null ? (value: c.right, fail: null) : env.oval(o);
      final v = a.value, want = b.value;
      if (a.fail ?? b.fail case final CalcFail why) return (ok: null, note: _why[why]);
      // Dwa owale: dwie liczby albo dwa razy tak / nie.
      if (o != null && !(v is num && want is num) && !(v is bool && want is bool)) {
        return (ok: null, note: 'to nie jest liczba');
      }
      if (v is num && want is num && c.ovals.any((x) => x is CalcBlock)) {
        return _compare(calcRound(v), c.op, calcRound(want), condFor(c));
      }
      return _compare(v, c.op, want, condFor(c));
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
          final op = opOf(j)!, p = placeOf(j);
          final v = env.value('${p.device}', '${p.point}');
          if (v == null && c.isVar) return (ok: null, note: _noVar);
          return _compare(v, op, j[op], condFor(c));
        case LeafKind.unknown:
          return (ok: null, note: 'nie znam tego warunku');
      }
  }
}

/// Co krok [s] zrobi ze zmienną o wartości [was]; [number] - jej typ, null = nieznany. Bez wartości i bez powodu = nie
/// wiadomo, ile zmienna ma teraz.
({Object? value, CalcFail? fail, String? note}) varAfter(
  VarStep s,
  TrialEnv env, {
  Object? was,
  bool? number,
  HubAnswers hub = const {},
}) {
  ({Object? value, CalcFail? fail, String? note}) fail(CalcFail f, [String? note]) =>
      (value: null, fail: f, note: note);
  var by = s.value as Object?;
  if (s.asks) {
    final r = evalCond(s.cond, env, hub: hub);
    if (r.ok == null) return fail(CalcFail.noData, r.note);
    by = r.ok;
  } else if (s.other case final other?) {
    final r = env.oval(other);
    if (r.fail case final f?) {
      return fail(f, f == CalcFail.noData && other is ValueBlock && !other.isVar ? 'urządzenie nic nie podaje' : null);
    }
    by = r.value;
  }
  if (s.op == VarOp.toggle) return (value: was is bool ? !was : null, fail: null, note: null);
  if (s.op == VarOp.add) {
    if (by is! num) return fail(CalcFail.type);
    return (value: was is num ? varNumber(was + by) : null, fail: null, note: null);
  }
  final fits = number == null || (number ? by is num : by is bool);
  if (!fits) return fail(CalcFail.type, 'wartość nie pasuje do zmiennej');
  if (by is! num) return (value: by, fail: null, note: null);
  if (by.abs() > maxVarNumber) return fail(CalcFail.range);
  return (value: varNumber(by), fail: null, note: null);
}

const _why = {
  CalcFail.noData: 'brak danych',
  CalcFail.zero: 'dzielenie przez 0',
  CalcFail.type: 'to nie jest liczba',
  CalcFail.range: 'wynik jest poza zakresem',
};

const _noVar = 'hub nie podał wartości zmiennej';

TrialAnswer _compare(Object? v, String op, Object? want, num? held) {
  final ok = compareValues(v, op, want);
  if (ok == null) {
    return (ok: null, note: v == null || want == null ? 'urządzenie nic nie podaje' : 'to nie jest liczba');
  }
  return (ok: ok, note: ok && held != null ? 'zakładam, że trwa już ${durationText(held)}' : null);
}

/// Przebieg reguły po zdarzeniu; [hub] - wyniki warunków z huba, null = wszystko liczy telefon.
List<TrialStep> runTrial(RuleDoc doc, BlockText text, TrialEnv env, {HubAnswers? hub}) {
  final what = doc.scene ? 'scena' : 'reguła', does = doc.scene ? 'Scena zrobiłaby' : 'Reguła zrobiłaby';
  final out = <TrialStep>[
    (
      block: doc.hat,
      text:
          '${doc.scene
              ? 'Zakładam, że ktoś właśnie uruchomił scenę.'
              : doc.when.isEmpty
              ? 'Brakuje „Kiedy”, zakładam, że reguła rusza.'
              : 'Zakładam, że zdarzenie właśnie nastąpiło.'}'
          '${hub == null ? '' : ' Warunki sprawdził hub.'}',
    ),
  ];
  void add(Block b, String t) => out.add((block: b.id, text: t));

  /// Zmienna liczona na kopii: „Drzwi: było 4, będzie 5”.
  String change(VarStep s) {
    final id = s.variable, point = varPoint(id), was = env.value(varDevice, point);
    final v = text.catalog.variable(id);
    String show(Object? x) => v?.text(x) ?? (x is bool ? (x ? 'tak' : 'nie') : (x is num ? numberText(x) : '—'));
    if (text.catalog.varMissing(id)) return 'Hub nie ma takiej zmiennej, więc ten blok nic nie zrobi';
    final r = varAfter(s, env, was: was, number: v?.number, hub: hub ?? const {}), next = r.value;
    if (next == null) {
      const same = 'więc zmienna zostałaby bez zmiany';
      final why = r.note ?? _why[r.fail];
      if (why == null) return 'Hub nie podał wartości zmiennej, więc wyniku nie znam';
      final what = s.asks ? 'sprawdzić warunku' : (s.other is CalcBlock ? 'policzyć' : 'ustawić');
      return 'Nie da się $what: $why, $same';
    }
    env.vars[id] = next;
    return was == null ? 'W próbie: ${show(env.vars[id])}' : 'W próbie: było ${show(was)}, jest ${show(env.vars[id])}';
  }

  /// „jest po zmroku? Tak (dopisek)” i czy spełnione.
  (String, bool) ask(CondStep s) {
    final r = evalCond(s.cond, env, hub: hub ?? const {});
    final asked = s.cond == null ? 'pusty warunek' : text.sentence(doc, s.cond!);
    final said = switch (r.ok) {
      true => 'Tak',
      false => 'Nie',
      null => 'Brak danych, czyli niespełnione',
    };
    return ('$asked? $said${r.note == null ? '' : ' (${r.note})'}', r.ok ?? false);
  }

  /// false = reguła doszła do „zakończ regułę”.
  bool walk(List<StepBlock> list) {
    for (final s in list) {
      if (s.skipped) continue;
      switch (s) {
        case IfStep():
          final (said, yes) = ask(s);
          final next = yes || (s.otherwise?.isNotEmpty ?? false) ? '' : '. Pomijam bloki w środku';
          add(s, 'Teraz: $said$next.');
          if (!walk(yes ? s.then : s.otherwise ?? const [])) return false;
        case WaitStep():
          final (said, yes) = ask(s);
          final held = s.held > 0 ? ' przez ${durationText(s.held)}' : '';
          add(
            s,
            'Tu $what czeka, aż warunek będzie spełniony$held, najdłużej ${durationText(s.timeout)} '
            '(w próbie chwilę). Teraz: $said.${yes ? '' : ' Po tym czasie i tak pójdzie dalej.'}',
          );
        case RepeatStep():
          add(s, '${doc.scene ? 'Scena' : 'Reguła'} powtórzy to, co w środku, ${s.count} razy. Pokazuję raz.');
          if (!walk(s.steps)) return false;
        case VarStep():
          add(s, '$does: ${text.sentence(doc, s)}. ${change(s)}.');
        case LeafStep(kind: StepKind.stop):
          add(s, 'Tu $what się kończy. Dalszych bloków nie wykona.');
          return false;
        case LeafStep():
          final said = text.sentence(doc, s);
          add(s, switch (s.kind) {
            StepKind.delay => 'Tu $what czeka ${durationText(s.json['delay'] as num)} (w próbie chwilę).',
            StepKind.timerStart => '$does: $said i od razu poszła dalej.',
            StepKind.timerReset => '$does: $said. Idący timer liczyłby znowu od pełnego czasu.',
            StepKind.timerStop => '$does: $said. Jego koniec niczego by nie uruchomił.',
            StepKind.signal => '$does: $said. Automatyki, które na niego czekają, w próbie nie ruszą.',
            StepKind.unknown => 'Nieznany blok, pomijam.',
            _ => '$does: $said.',
          });
      }
    }
    return true;
  }

  walk(doc.then);
  return out;
}
