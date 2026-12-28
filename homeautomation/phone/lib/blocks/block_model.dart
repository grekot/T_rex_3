// Drzewo bloków („puzli”) reguły ↔ JSON huba (ARCHITEKTURA pkt 4.5). Czysty Dart, bez interfejsu.
//
// Zasada: blok trzyma swój fragment JSON-a i zmienia w nim tylko to, co zmienił użytkownik. Pola, których ta wersja
// nie zna, zostają na miejscu, a nieznany blok (z nowszej aplikacji) zapisuje się bez zmian.
//
// Niewypełnione miejsca (tylko w edytorze i w szkicu, nigdy w hubie): puste gniazdo warunku to `{}`, niewybrane
// urządzenie, punkt albo scena to pusty tekst.

import 'dart:math' as math;

import 'dart:convert';

import '../models/calc.dart';
import '../models/hub.dart';
import '../models/hub_var.dart';
import '../models/json_utils.dart';

/// Operatory porównania w kolejności, w jakiej szuka ich hub.
const blockOps = ['eq', 'ne', 'gt', 'lt', 'gte', 'lte'];

/// Tyle poziomów „jeżeli” i „powtórz” razem wykonuje hub (`ActionRun::MAX_IF_DEPTH`).
const maxIfDepth = 2;

/// Tyle poziomów „i”, „lub” i „nie” razem przyjmuje hub.
const maxCondDepth = 5;

/// Tyle razy może się wykonać „powtórz”.
const minRepeat = 2, maxRepeat = 100;

/// Tyle akcji w jednej liście wykonuje hub (`ActionRun::MAX_ACTIONS`).
const maxListActions = 50;

/// Najdłuższe „czekaj” i „przez” (s).
const maxBlockSeconds = 86400;

int _ids = 0;

Json _copy(Json j) => (jsonDecode(jsonEncode(j)) as Map).cast<String, dynamic>();

bool _isText(Object? v) => v is String;

bool _daysOk(Object? v) => v == null || (v is List && v.isNotEmpty && v.every((d) => d is int && d >= 1 && d <= 7));

final _clockTime = RegExp(r'^([01]?\d|2[0-3]):[0-5]\d$');
final _clockWindow = RegExp(r'^([01]?\d|2[0-3]):[0-5]\d-(([01]?\d|2[0-3]):[0-5]\d|24:00)$');

/// Operator zapisany w [j] (jak w hubie: pierwszy z listy), null = brak.
String? opOf(Json j) => blockOps.where(j.containsKey).firstOrNull;

/// Urządzenie, punkt i operator z wartością [value]; dodatkowe pola nie przeszkadzają.
bool _isState(Json j, bool Function(Object?) value) {
  final op = opOf(j);
  return _isText(j['device']) && _isText(j['point']) && op != null && value(j[op]);
}

bool _textOrBool(Object? v) => v is bool || v is String;

/// Drugi pomiar w porównaniu: samo urządzenie i punkt.
bool _isPoint(Object? v) => v is Map && v.length == 2 && _isText(v['device']) && _isText(v['point']);

/// Urządzenie, pod którym w blokach występują zmienne huba; w zapisie jest samo `{"var": id}`.
const varDevice = 'var';

/// Zmienna zamiast urządzenia i punktu.
bool _isVar(Json j) => _isText(j['var']) && !j.containsKey('device') && !j.containsKey('point');

/// Urządzenie i punkt z JSON-a zdarzenia albo warunku; zmienna to punkt `vars.<id>` urządzenia [varDevice].
({Object? device, Object? point}) placeOf(Json j) =>
    _isVar(j) ? (device: varDevice, point: varPoint(j['var'] as String)) : (device: j['device'], point: j['point']);

/// Działanie po lewej stronie porównania.
bool _isCalc(Json j) =>
    j.containsKey('calc') &&
    !j.containsKey('device') &&
    !j.containsKey('var') &&
    CalcBlock._parse(_calcPart(j)) != null;

Json _calcPart(Json j) => {
  for (final k in const ['calc', 'a', 'b'])
    if (j.containsKey(k)) k: j[k],
};

/// Zmienna z wartością, którą da się porównać: liczba albo tak / nie.
bool _isVarState(Json j, {required bool number}) {
  final op = opOf(j), v = j[op];
  return _isVar(j) && (number ? v is num : v is bool && (op == 'eq' || op == 'ne'));
}

/// Lista map (warunków albo kroków); null = to nie ona.
List<Json>? _maps(Object? v) =>
    v is List && v.every((x) => x is Map) ? [for (final x in v) (x as Map).cast<String, dynamic>()] : null;

/// Element drzewa. [id] zostaje przy kopiowaniu do historii (cofnij / ponów), więc zaznaczenie przeżywa cofnięcie.
sealed class Block {
  Block(int? id) : id = id ?? ++_ids;

  final int id;
}

// ------------------------------------------------------------------------------------------------ zdarzenia („Kiedy”)

enum EventKind { input, time, sun, state, number, scene, timer, signal, unknown }

class EventBlock extends Block {
  EventBlock(this.json, {int? id}) : super(id);

  final Json json;

  EventKind get kind {
    final j = json;
    if (j.containsKey('time')) {
      return _isText(j['time']) && _clockTime.hasMatch(j['time'] as String) && _daysOk(j['days'])
          ? EventKind.time
          : EventKind.unknown;
    }
    if (j.containsKey('sun')) {
      final offset = j['offset'];
      return (j['sun'] == 'sunrise' || j['sun'] == 'sunset') && (offset == null || offset is int) && _daysOk(j['days'])
          ? EventKind.sun
          : EventKind.unknown;
    }
    if (inputKey != null) {
      return _isText(j['device']) && _isText(j[inputKey]) && (j['press'] == null || _isText(j['press']))
          ? EventKind.input
          : EventKind.unknown;
    }
    if (j.containsKey('var')) {
      if (_isVarState(j, number: true)) return EventKind.number;
      return _isVarState(j, number: false) ? EventKind.state : EventKind.unknown;
    }
    if (j.containsKey('device')) {
      if (_isState(j, (v) => v is num)) return EventKind.number;
      return _isState(j, _textOrBool) ? EventKind.state : EventKind.unknown;
    }
    if (_isText(j['scene'])) return EventKind.scene;
    if (_isText(j['timer'])) return EventKind.timer;
    return _isText(j['event']) ? EventKind.signal : EventKind.unknown;
  }

  /// Zdarzenie zmiennej, a nie urządzenia.
  bool get isVar => json.containsKey('var') && (kind == EventKind.state || kind == EventKind.number);

  /// Hub przyjmuje wejście i przycisk pod `input` albo `button`; zostaje to, co było w regule.
  String? get inputKey => json.containsKey('input') ? 'input' : (json.containsKey('button') ? 'button' : null);

  EventBlock clone({bool fresh = false}) => EventBlock(_copy(json), id: fresh ? null : id);
}

// ------------------------------------------------------------------------------------------------ warunki

/// Owal: coś, co ma wartość.
sealed class OvalBlock extends Block {
  OvalBlock(super.id);

  /// null = to nie pomiar, nie zmienna i nie działanie, które ta wersja zna.
  static OvalBlock? fromJson(Object? j) =>
      j is Map && j.containsKey('calc') ? CalcBlock._parse(j) : ValueBlock.fromJson(j);

  Json toJson();

  OvalBlock clone({bool fresh = false});

  /// Ten owal i wszystkie w środku.
  Iterable<OvalBlock> get all sync* {
    yield this;
  }

  /// Ile działań jest jedno w drugim.
  static int depth(OvalBlock? v) => v is CalcBlock ? 1 + v.parts.fold<int>(0, (m, p) => math.max(m, depth(p))) : 0;
}

/// Działanie. W każdym miejscu siedzi liczba ([first], [second]), a zamiast niej pomiar, zmienna albo następne
/// działanie; liczba czeka wtedy pod spodem.
class CalcBlock extends OvalBlock {
  CalcBlock(this.op, {this.a, this.b, this.first = 0, this.second = 0, int? id}) : super(id);

  /// Nowe działanie z liczbami, które od razu coś znaczą.
  CalcBlock.fresh(String op)
    : this(
        op,
        second: switch (op) {
          'add' || 'sub' => 1,
          'mul' || 'div' || 'mod' => 2,
          _ => 0,
        },
      );

  static CalcBlock? _parse(Map<Object?, Object?> j) {
    final op = j['calc'];
    if (op is! String || !calcOps.contains(op)) return null;
    final keys = {'calc', 'a', if (!isUnaryCalc(op)) 'b'};
    if (j.length != keys.length || !keys.every(j.containsKey)) return null;
    final x = j['a'], y = j['b'], a = OvalBlock.fromJson(x), b = OvalBlock.fromJson(y);
    bool ok(Object? v, OvalBlock? o) => o != null || (v is num && v.abs() <= maxVarNumber);
    if (!ok(x, a) || !isUnaryCalc(op) && !ok(y, b)) return null;
    return CalcBlock(op, a: a, b: b, first: x is num ? x : 0, second: y is num ? y : CalcBlock.fresh(op).second);
  }

  String op;
  OvalBlock? a, b;
  num first, second;

  bool get unary => isUnaryCalc(op);

  /// Zajęte i puste miejsca; drugie miejsce działania na jednej liczbie się nie liczy.
  List<OvalBlock?> get parts => [a, if (!unary) b];

  @override
  Iterable<OvalBlock> get all sync* {
    yield this;
    for (final p in parts) {
      if (p != null) yield* p.all;
    }
  }

  /// Dzielenie przez wpisane 0.
  bool get byZero => (op == 'div' || op == 'mod') && b == null && second == 0;

  @override
  Json toJson() => {'calc': op, 'a': a?.toJson() ?? first, if (!unary) 'b': b?.toJson() ?? second};

  @override
  CalcBlock clone({bool fresh = false}) => CalcBlock(
    op,
    a: a?.clone(fresh: fresh),
    b: b?.clone(fresh: fresh),
    first: first,
    second: second,
    id: fresh ? null : id,
  );
}

/// Pomiar (owal): urządzenie i punkt z liczbą albo zmienna ([varDevice]).
class ValueBlock extends OvalBlock {
  ValueBlock(this.device, this.point, {int? id}) : super(id);
  ValueBlock.variable(String variable) : this(varDevice, varPoint(variable));

  /// null = to nie pomiar.
  static ValueBlock? fromJson(Object? j) => _isPoint(j)
      ? ValueBlock((j! as Map)['device'] as String, (j as Map)['point'] as String)
      : (j is Map && j.length == 1 && _isText(j['var']) ? ValueBlock.variable(j['var'] as String) : null);

  String device;
  String point;

  bool get isVar => device == varDevice;

  @override
  Json toJson() => isVar ? {'var': varIdOf(point) ?? ''} : {'device': device, 'point': point};

  @override
  ValueBlock clone({bool fresh = false}) => ValueBlock(device, point, id: fresh ? null : id);
}

/// Warunek (sześciokąt).
sealed class CondBlock extends Block {
  CondBlock(super.id);

  CondBlock clone({bool fresh = false});

  /// Pierwsze puste gniazdo na warunek w tym bloku (nie głębiej) albo null.
  String? get hole => null;

  /// Obejmuje [c] pierwszym pustym gniazdem.
  void fill(CondBlock c) {}

  /// Bloki siedzące wprost w tym.
  List<CondBlock?> get parts => const [];

  static CondBlock? fromJson(Json j) {
    if (j.isEmpty) return null;
    final value = j[opOf(j)];
    final compares = value is num || OvalBlock.fromJson(value) != null;
    if (compares && (_isCalc(j) || (!j.containsKey('calc') && (_isState(j, (_) => true) || _isVar(j))))) {
      return CmpCond.fromJson(j);
    }
    if (j.length == 1) {
      final key = j.keys.single, v = j[key];
      if (key == 'not' && v is Map) return NotCond(fromJson(v.cast<String, dynamic>()));
      // Operator z jednym warunkiem znaczy tyle co sam warunek.
      if (key == 'any' || key == 'all') {
        final list = _maps(v);
        if (list != null && list.isNotEmpty) return fromList(list, any: key == 'any');
      }
    }
    return LeafCond(_copy(j));
  }

  /// Lista z reguły (wszystkie muszą być spełnione) albo z operatora → „a i b i c” jako „(a i b) i c”.
  static CondBlock? fromList(List<Json> list, {bool any = false}) {
    if (list.isEmpty) return null;
    var node = fromJson(list.first);
    for (final j in list.skip(1)) {
      node = JoinCond(node, fromJson(j), any: any);
    }
    return node;
  }

  /// Odwrotność [fromList]; puste gniazdo = `{}`.
  static List<Json> toList(CondBlock? c) => [for (final x in flatten(c)) json(x)];

  static Json json(CondBlock? c) => switch (c) {
    null => {},
    JoinCond() => {
      c.any ? 'any' : 'all': [for (final x in c.items) json(x)],
    },
    NotCond() => {'not': json(c.a)},
    CmpCond() => c.toJson(),
    LeafCond(json: final j) => _copy(j),
  };

  /// Warunki w kolejności z [toList] (null = puste gniazdo).
  static List<CondBlock?> flatten(CondBlock? c) => c is JoinCond && !c.any ? c.items : [c];

  /// Poziomy „i”, „lub”, „nie” liczone jak w hubie: „i” na samej górze to sama lista, a „a i b i c” to jeden poziom.
  static int depth(CondBlock? c) {
    int of(CondBlock? c) => switch (c) {
      JoinCond() => 1 + c.items.map(of).reduce(math.max),
      NotCond() => 1 + of(c.a),
      _ => 0,
    };
    return flatten(c).map(of).reduce(math.max);
  }
}

enum LeafKind { state, sun, window, days, unknown }

/// Gotowy warunek: stan urządzenia, dzień / noc, przedział godzin, dni; także nieznany (szary kafel).
class LeafCond extends CondBlock {
  LeafCond(this.json, {int? id}) : super(id);

  final Json json;

  LeafKind get kind {
    final j = json;
    if (j.containsKey('calc')) return LeafKind.unknown;
    if (j.containsKey('time')) {
      return _isText(j['time']) && _clockWindow.hasMatch(j['time'] as String) && _daysOk(j['days'])
          ? LeafKind.window
          : LeafKind.unknown;
    }
    if (j.containsKey('sun')) return j['sun'] == 'day' || j['sun'] == 'night' ? LeafKind.sun : LeafKind.unknown;
    if (j.containsKey('var')) return _isVarState(j, number: false) ? LeafKind.state : LeafKind.unknown;
    if (j.containsKey('device')) return _isState(j, _textOrBool) ? LeafKind.state : LeafKind.unknown;
    return j['days'] != null && _daysOk(j['days']) ? LeafKind.days : LeafKind.unknown;
  }

  bool get isVar => json.containsKey('var') && kind == LeafKind.state;

  @override
  LeafCond clone({bool fresh = false}) => LeafCond(_copy(json), id: fresh ? null : id);
}

/// Porównanie owalu z wartością albo z drugim owalem. Owal siedzi w gnieździe [left]; `null` = puste.
class CmpCond extends CondBlock {
  CmpCond(this.left, this.op, this.right, {this.other, this.rest = const {}, int? id}) : super(id);

  factory CmpCond.fromJson(Json j) {
    final op = opOf(j)!, right = j[op], calc = j.containsKey('calc');
    final OvalBlock? left;
    if (calc) {
      left = CalcBlock._parse(_calcPart(j));
    } else {
      final p = placeOf(j), device = p.device! as String, point = p.point! as String;
      left = device.isEmpty || point.isEmpty ? null : ValueBlock(device, point);
    }
    final own = calc ? const {'calc', 'a', 'b'} : const {'device', 'point', 'var'};
    return CmpCond(
      left,
      op,
      right is num ? right : (calc || _isVar(j) ? 0 : 20),
      other: OvalBlock.fromJson(right),
      rest: _copy(j)..removeWhere((k, _) => own.contains(k) || k == op),
    );
  }

  OvalBlock? left;
  String op;

  /// Liczba albo tak / nie; czeka też pod drugim owalem i wraca po jego wyjęciu.
  Object right;

  /// Drugi owal zamiast wartości.
  OvalBlock? other;

  Iterable<OvalBlock> get ovals => [...?left?.all, ...?other?.all];

  /// Pozostałe pola, np. `for`.
  Json rest;

  Json toJson() => {
    ...left?.toJson() ?? const {'device': '', 'point': ''},
    op: other?.toJson() ?? right,
    ...rest,
  };

  @override
  CmpCond clone({bool fresh = false}) => CmpCond(
    left?.clone(fresh: fresh),
    op,
    right,
    other: other?.clone(fresh: fresh),
    rest: _copy(rest),
    id: fresh ? null : id,
  );
}

/// „i” albo „lub” ([any]) z dwoma gniazdami.
class JoinCond extends CondBlock {
  JoinCond(this.a, this.b, {this.any = false, int? id}) : super(id);

  CondBlock? a;
  CondBlock? b;
  bool any;

  @override
  List<CondBlock?> get parts => [a, b];

  /// „a i b i c”: wszystkie części tego samego operatora po kolei, jak w zapisie.
  List<CondBlock?> get items => [
    for (final x in parts)
      if (x is JoinCond && x.any == any) ...x.items else x,
  ];

  @override
  String? get hole => a == null ? 'a' : (b == null ? 'b' : null);

  @override
  void fill(CondBlock c) => a == null ? a = c : b = c;

  @override
  JoinCond clone({bool fresh = false}) => JoinCond(
    a?.clone(fresh: fresh),
    b?.clone(fresh: fresh),
    any: any,
    id: fresh ? null : id,
  );
}

/// „nie” z jednym gniazdem.
class NotCond extends CondBlock {
  NotCond(this.a, {int? id}) : super(id);

  CondBlock? a;

  @override
  List<CondBlock?> get parts => [a];

  @override
  String? get hole => a == null ? 'a' : null;

  @override
  void fill(CondBlock c) => a = c;

  @override
  NotCond clone({bool fresh = false}) => NotCond(a?.clone(fresh: fresh), id: fresh ? null : id);
}

/// Pole `for` warunku („przez N min”) albo null.
num? condFor(CondBlock c) {
  final v = switch (c) {
    LeafCond(:final json) => json['for'],
    CmpCond(:final rest) => rest['for'],
    JoinCond() || NotCond() => null,
  };
  return v is num && v > 0 ? v : null;
}

// ------------------------------------------------------------------------------------------------ kroki

sealed class StepBlock extends Block {
  StepBlock(super.id);

  /// Pominięty: zostaje w regule jako `{"skip":{krok}}`, hub go nie wykonuje.
  bool skipped = false;

  StepBlock _clone(bool fresh);

  StepBlock clone({bool fresh = false}) => _clone(fresh)..skipped = skipped;

  /// Sam krok, bez „pomiń”.
  Json get _body;

  Json toJson() => skipped ? {'skip': _body} : _body;

  /// Listy kroków w środku, po kolei.
  List<({String key, List<StepBlock> steps})> get lists => const [];

  static StepBlock fromJson(Json j) {
    final inner = j.length == 1 ? j['skip'] : null;
    if (inner is Map && !inner.containsKey('skip')) return fromJson(inner.cast<String, dynamic>())..skipped = true;
    return IfStep._parse(j) ?? WaitStep._parse(j) ?? RepeatStep._parse(j) ?? VarStep._parse(j) ?? LeafStep(_copy(j));
  }

  static List<StepBlock> fromList(List<Json> list) => [for (final j in list) fromJson(j)];
}

enum StepKind { set, bubble, delay, scene, notify, log, timerStart, timerReset, timerStop, signal, stop, unknown }

class LeafStep extends StepBlock {
  LeafStep(this.json, {int? id}) : super(id);

  final Json json;

  /// Kolejność sprawdzania jak w hubie (`ActionRun::push`).
  StepKind get kind {
    final j = json, set = j['set'];
    if (const ['if', 'wait', 'repeat', 'skip'].any(j.containsKey)) return StepKind.unknown;
    if (_isText(j['device']) && set is Map) return set['bubble'] is Map ? StepKind.bubble : StepKind.set;
    if (j['delay'] is num) return StepKind.delay;
    if (_isText(j['scene'])) return StepKind.scene;
    if (_isText(j['log'])) return StepKind.log;
    if (_isText(j['notify'])) return StepKind.notify;
    // Hub odrzuca sygnał razem ze `stop`.
    if (_isText(j['event'])) return j.containsKey('stop') ? StepKind.unknown : StepKind.signal;
    if (j['stop'] == true && !j.containsKey('timer')) return StepKind.stop;
    // Timer: dokładnie jedno z `start` (s), `reset`, `cancel`; `stop` znaczy w hubie „zakończ regułę”.
    if (!_isText(j['timer']) || j.containsKey('stop')) return StepKind.unknown;
    if (['start', 'reset', 'cancel'].where(j.containsKey).length != 1) return StepKind.unknown;
    final start = j['start'];
    if (start is int && start >= 1 && start <= maxBlockSeconds) return StepKind.timerStart;
    if (j['reset'] == true) return StepKind.timerReset;
    return j['cancel'] == true ? StepKind.timerStop : StepKind.unknown;
  }

  @override
  Json get _body => _copy(json);

  @override
  LeafStep _clone(bool fresh) => LeafStep(_copy(json), id: fresh ? null : id);
}

/// Krok z gniazdem na warunek (klucz gniazda: `if`).
sealed class CondStep extends StepBlock {
  CondStep(this.cond, super.id);

  CondBlock? cond;
}

/// „jeżeli … to” i „… w przeciwnym razie” ([otherwise] != null).
class IfStep extends CondStep {
  IfStep(CondBlock? cond, this.then, {this.otherwise, this.rest = const {}, this.noThen = false, int? id})
    : super(cond, id);

  static IfStep? _parse(Json j) {
    final conds = _maps(j['if']), then = _maps(j['then']), other = _maps(j['else']);
    if (conds == null || conds.isEmpty) return null;
    if ((j['then'] != null && then == null) || (j['else'] != null && other == null)) return null;
    return IfStep(
      CondBlock.fromList(conds),
      StepBlock.fromList(then ?? const []),
      otherwise: other == null ? null : StepBlock.fromList(other),
      rest: _copy(j)..removeWhere((k, _) => k == 'if' || k == 'then' || k == 'else'),
      noThen: then == null,
    );
  }

  final List<StepBlock> then;
  List<StepBlock>? otherwise;

  /// Pola nieznane tej wersji.
  Json rest;

  /// W zapisie nie było `then` (dozwolone, gdy jest `else`); puste zostaje wtedy pominięte.
  final bool noThen;

  @override
  List<({String key, List<StepBlock> steps})> get lists => [
    (key: 'then', steps: then),
    if (otherwise != null) (key: 'else', steps: otherwise!),
  ];

  @override
  Json get _body => {
    'if': CondBlock.toList(cond),
    if (then.isNotEmpty || !noThen) 'then': [for (final s in then) s.toJson()],
    if (otherwise != null) 'else': [for (final s in otherwise!) s.toJson()],
    ...rest,
  };

  @override
  IfStep _clone(bool fresh) => IfStep(
    cond?.clone(fresh: fresh),
    [for (final s in then) s.clone(fresh: fresh)],
    otherwise: otherwise == null ? null : [for (final s in otherwise!) s.clone(fresh: fresh)],
    rest: _copy(rest),
    noThen: noThen,
    id: fresh ? null : id,
  );
}

/// „czekaj, aż … przez … najdłużej …”.
class WaitStep extends CondStep {
  WaitStep(CondBlock? cond, this.json, {int? id}) : super(cond, id);

  static WaitStep? _parse(Json j) {
    final conds = _maps(j['wait']), held = j['for'], timeout = j['timeout'];
    if (conds == null || conds.isEmpty || j.containsKey('set')) return null;
    if (timeout is! int || timeout < 1 || timeout > maxBlockSeconds) return null;
    if (held != null && (held is! int || held < 0 || held > timeout)) return null;
    return WaitStep(CondBlock.fromList(conds), _copy(j)..remove('wait'));
  }

  /// `timeout`, `for` i pola nieznane tej wersji.
  final Json json;

  int get timeout => json['timeout'] as int;

  /// Ile warunki mają trwać bez przerwy (s).
  int get held => json['for'] as int? ?? 0;

  /// `for` nie może być dłuższe niż `timeout`.
  void setTimes({int? held, int? timeout}) {
    if (timeout != null) json['timeout'] = timeout;
    if (held != null) held > 0 ? json['for'] = held : json.remove('for');
    if (this.held <= this.timeout) return;
    timeout != null ? json['for'] = this.timeout : json['timeout'] = this.held;
  }

  @override
  Json get _body => {'wait': CondBlock.toList(cond), ..._copy(json)};

  @override
  WaitStep _clone(bool fresh) => WaitStep(cond?.clone(fresh: fresh), _copy(json), id: fresh ? null : id);
}

/// „powtórz n razy”.
class RepeatStep extends StepBlock {
  RepeatStep(this.count, this.steps, {this.rest = const {}, int? id}) : super(id);

  static RepeatStep? _parse(Json j) {
    final n = j['repeat'], steps = _maps(j['do']);
    if (n is! int || n < minRepeat || n > maxRepeat || steps == null) return null;
    return RepeatStep(n, StepBlock.fromList(steps), rest: _copy(j)..removeWhere((k, _) => k == 'repeat' || k == 'do'));
  }

  int count;
  final List<StepBlock> steps;

  /// Pola nieznane tej wersji.
  Json rest;

  @override
  List<({String key, List<StepBlock> steps})> get lists => [(key: 'do', steps: steps)];

  @override
  Json get _body => {
    'repeat': count,
    'do': [for (final s in steps) s.toJson()],
    ...rest,
  };

  @override
  RepeatStep _clone(bool fresh) => RepeatStep(
    count,
    [for (final s in steps) s.clone(fresh: fresh)],
    rest: _copy(rest),
    id: fresh ? null : id,
  );
}

enum VarOp { set, add, toggle }

/// „ustaw zmienną na …”, „zmień zmienną o …”, „przełącz zmienną”.
class VarStep extends StepBlock {
  VarStep(this.json, {this.other, this.cond, this.asks = false, int? id}) : super(id);

  static VarStep? _parse(Json j) {
    if (!_isText(j['var']) || _others.any(j.containsKey)) return null;
    final ops = VarOp.values.where((o) => j.containsKey(o.name));
    if (ops.length != 1) return null;
    final op = ops.single, v = j[op.name], other = op == VarOp.toggle ? null : OvalBlock.fromJson(v);
    final conds = op == VarOp.set && v is Map && v.length == 1 ? _maps(v['if']) : null;
    final asks = conds != null && conds.isNotEmpty;
    final known = switch (op) {
      VarOp.set => v is bool || v is num || other != null || asks,
      VarOp.add => (v is num && v != 0) || other != null,
      VarOp.toggle => v == true,
    };
    if (!known) return null;
    final json = _copy(j);
    if (asks) {
      json['set'] = true;
    } else if (other != null) {
      json[op.name] = op == VarOp.add ? 1 : 0;
    }
    return VarStep(json, other: other, asks: asks, cond: asks ? CondBlock.fromList(conds) : null);
  }

  /// Pola innych kroków: hub sprawdza je wcześniej.
  static const _others = {
    'if', 'wait', 'repeat', 'skip', 'device', 'delay', 'scene', 'log', 'notify', 'event', 'stop', 'timer', //
  };

  /// `var`, jedno z `set`, `add`, `toggle` i pola nieznane tej wersji. Wartość czeka tu też pod owalem i warunkiem.
  final Json json;

  /// Owal zamiast wartości.
  OvalBlock? other;

  /// „tak”, gdy warunek jest spełniony ([asks]); `null` = puste gniazdo.
  CondBlock? cond;
  bool asks;

  VarOp get op => VarOp.values.firstWhere((o) => json.containsKey(o.name));

  String get variable => json['var'] as String;

  /// Wartość do ustawienia albo o ile zmienić, gdy nie ma [other] ani [cond].
  Object get value => json[op.name] as Object;
  set value(Object v) => json[op.name] = v;

  /// Ustawia zmienną tak / nie.
  bool get yesNo => op == VarOp.set && value is bool;

  /// Znowu sama wartość.
  void clear() {
    other = null;
    cond = null;
    asks = false;
  }

  bool get hasUnknown => json.keys.any((k) => k != 'var' && k != op.name);

  @override
  Json get _body => {
    for (final e in _copy(json).entries)
      e.key: e.key != op.name
          ? e.value
          : asks
          ? {'if': CondBlock.toList(cond)}
          : other?.toJson() ?? e.value,
  };

  @override
  VarStep _clone(bool fresh) => VarStep(
    _copy(json),
    other: other?.clone(fresh: fresh),
    cond: cond?.clone(fresh: fresh),
    asks: asks,
    id: fresh ? null : id,
  );
}

// ------------------------------------------------------------------------------------------------ reguła

/// Lista kroków: główna (`owner` = [RuleDoc.hat]), `then` / `else` bloku „jeżeli” albo `do` bloku „powtórz”.
typedef ListRef = ({int owner, String key});

/// Miejsce między krokami: przed krokiem [index] listy [list].
typedef GapRef = ({ListRef list, int index});

/// Gniazdo na warunek: `if` bloku „jeżeli” i „czekaj, aż”, `a` / `b` operatora, `set` bloku „ustaw [tak / nie] na”.
/// Gniazdo na owal: `left` / `right` porównania, `right` bloków „ustaw … na” i „zmień … o”, `x` / `y` działania.
typedef SlotRef = ({int owner, String key});

/// Główna lista pierwszego stosu.
const ListRef mainList = (owner: hatId, key: 'then');

/// Do czego służy nazwa z listy `blocks` huba (do komunikatu).
const blockNames = {
  'any': '„lub”',
  'all': '„i” wewnątrz innego operatora',
  'not': '„nie”',
  'cmpPoint': 'porównania dwóch pomiarów',
  'condFor': '„przez …” w tym miejscu',
  'wait': '„czekaj, aż”',
  'repeat': '„powtórz”',
  'stop': '„zakończ regułę”',
  'skip': 'pomijania bloków',
  'timer': 'timera',
  'event': 'sygnałów',
  varFeature: 'zmiennych',
  calcFeature: 'działań na zmiennych',
};

/// Kłopot z regułą; [block] - blok do wskazania, [slot] - puste gniazdo.
typedef BlockProblem = ({int? block, SlotRef? slot, String text});

/// Id „bloku” całego „Kiedy” (nie ma go w JSON-ie) w pierwszym stosie; kolejne stosy mają ujemne.
const hatId = 0;

/// [id] to „Kiedy” któregoś stosu, a nie blok.
bool isHat(int? id) => id != null && id <= hatId;

/// Nazwy timerów użyte gdziekolwiek w kawałku JSON-a.
Set<String> timerNames(Object? j) => switch (j) {
  final List<Object?> l => {for (final x in l) ...timerNames(x)},
  final Map<Object?, Object?> m => {
    if (m['timer'] case final String t when t.isNotEmpty) t,
    for (final v in m.values) ...timerNames(v),
  },
  _ => {},
};

/// Poziomy „jeżeli” i „powtórz” w kroku, którego ta wersja nie rozkłada na bloki (także pod `skip`).
int _rawDepth(Object? step) {
  if (step is! Map) return 0;
  int of(Object? list) => list is List ? list.fold<int>(0, (m, s) => math.max(m, _rawDepth(s))) : 0;
  if (step.containsKey('skip')) return _rawDepth(step['skip']);
  if (step.containsKey('repeat')) return 1 + of(step['do']);
  return step.containsKey('if') ? 1 + math.max(of(step['then']), of(step['else'])) : 0;
}

class RuleDoc {
  RuleDoc._({
    required this.scene,
    required this.hat,
    required this.source,
    required this.name,
    required this.enabled,
    required this.mode,
    required this.when,
    required this.then,
    required String loaded,
    this.piece,
  }) : _loaded = loaded;

  /// Nowa, pusta reguła.
  factory RuleDoc.empty({String name = '', bool scene = false}) => RuleDoc.of(
    Automation(id: '', name: name),
    scene: scene,
  );

  /// Bloki odłożone na bok: kroki pod sobą albo pojedynczy warunek lub pomiar ([piece]). Poza regułą, bez zapisu.
  factory RuleDoc.aside(int hat, {List<StepBlock> steps = const [], Block? piece}) => RuleDoc._(
    scene: true,
    hat: hat,
    source: const Automation(id: '', name: ''),
    name: '',
    enabled: true,
    mode: 'single',
    when: [],
    then: [...steps],
    loaded: '',
    piece: piece,
  );

  /// [scene] - [a] to scena: kroki bez „Kiedy”, warunków i trybu.
  factory RuleDoc.of(Automation a, {int hat = hatId, bool scene = false}) {
    final steps = StepBlock.fromList(a.then);
    final doc = RuleDoc._(
      scene: scene,
      hat: hat,
      source: a,
      name: a.name,
      enabled: a.enabled,
      mode: a.mode,
      when: [for (final w in a.when) EventBlock(_copy(w))],
      // Warunek reguły wygląda jak zwykłe „jeżeli … to” (plan pkt 4.2).
      then: a.conditions.isEmpty ? steps : [IfStep(CondBlock.fromList(a.conditions), steps)],
      loaded: '',
    );
    return doc.._loaded = doc._tree();
  }

  /// Szkic zapisany przez [toDraft]; [now] - wersja z huba (nowa reguła: pusta). Szkic pamięta, z której wersji
  /// powstał, więc zapis po cudzej zmianie ostrzeże.
  factory RuleDoc.fromDraft(Json j, Automation now, {int hat = hatId, bool scene = false}) {
    final base = j['updatedAt'];
    final source = j.containsKey('updatedAt') ? now.basedOn(base is num ? base.toInt() : null) : now;
    List<Json> list(Object? v) => [
      for (final x in (v is List ? v : const []))
        if (x is Map) x.cast<String, dynamic>(),
    ];
    return RuleDoc._(
      scene: scene,
      hat: hat,
      source: source,
      name: j['name'] is String ? j['name'] as String : source.name,
      enabled: j['enabled'] != false,
      mode: j['mode'] is String ? j['mode'] as String : source.mode,
      when: [for (final w in list(j['when'])) EventBlock(_copy(w))],
      then: StepBlock.fromList(list(j['then'])),
      loaded: RuleDoc.of(source, scene: scene)._loaded,
    );
  }

  /// Scena: same kroki, wykonywane, gdy ktoś ją uruchomi.
  final bool scene;

  /// Id „bloku” z „Kiedy” i właściciel głównej listy kroków.
  final int hat;

  /// Reguła, od której zaczęto edycję.
  final Automation source;
  String name;
  bool enabled;
  String mode;
  final List<EventBlock> when;
  final List<StepBlock> then;

  /// Odłożony na bok warunek albo pomiar; w regule zawsze null.
  Block? piece;

  /// Gniazdo, w którym siedzi odłożony warunek, żeby dało się go objąć operatorem.
  SlotRef get pieceSlot => (owner: hat, key: _pieceKey);
  static const _pieceKey = 'aside';

  bool get isEmpty => when.isEmpty && then.isEmpty && piece == null;

  /// Drzewo tuż po otwarciu - do „nic nie zmieniono”.
  String _loaded;

  String _tree() => jsonEncode([
    [for (final w in when) w.json],
    [for (final s in then) s.toJson()],
  ]);

  bool get blocksChanged => _tree() != _loaded;

  bool get changed => blocksChanged || name != source.name || enabled != source.enabled || mode != source.mode;

  bool get restart => mode == 'restart';

  RuleDoc clone() => RuleDoc._(
    scene: scene,
    hat: hat,
    source: source,
    name: name,
    enabled: enabled,
    mode: mode,
    when: [for (final w in when) w.clone()],
    then: [for (final s in then) s.clone()],
    loaded: _loaded,
    piece: switch (piece) {
      final CondBlock c => c.clone(),
      final OvalBlock v => v.clone(),
      _ => null,
    },
  );

  Json toDraft() => {
    'updatedAt': source.updatedAt,
    'name': name,
    'enabled': enabled,
    'mode': mode,
    'when': [for (final w in when) w.json],
    'then': [for (final s in then) s.toJson()],
  };

  // ---- zapis

  /// Jedyny blok pod „Kiedy”, gdy to „jeżeli … to” bez drugiej części: jego warunki trafiają do `if` reguły.
  /// Dzięki temu ponowne zdarzenie przy niespełnionym warunku nie przerywa odliczania (plan pkt 2.1 i 4.2).
  IfStep? get _single {
    // Scena nie ma warunku całości.
    if (scene) return null;
    final s = then.length == 1 ? then.single : null;
    return s is IfStep && !s.skipped && s.otherwise == null && s.rest.isEmpty ? s : null;
  }

  /// Blok, którego warunki zapiszą się jako warunek reguły; null = wszystkie „jeżeli” są krokami.
  /// Nietkniętych bloków zapis nie przenosi, nawet gdy taki sam układ jest w regule krokiem.
  IfStep? get ruleIf => blocksChanged || source.conditions.isNotEmpty ? _single : null;

  Automation toAutomation({String? id}) {
    final a = source.copyWith(id: id, name: name, enabled: enabled, mode: mode);
    if (!blocksChanged) return a;
    final root = ruleIf;
    return a.copyWith(
      when: [for (final w in when) _copy(w.json)],
      conditions: root == null ? const [] : CondBlock.toList(root.cond),
      then: [for (final s in root?.then ?? then) s.toJson()],
    );
  }

  /// Treść do sprawdzenia w hubie. Zawsze z drzewa, żeby miejsca z odpowiedzi trafiały w bloki ([blockAt]).
  /// Hub sprawdza tylko reguły, więc scena idzie jako kroki reguły z dowolną godziną; nic się od tego nie zapisuje.
  Json toTest() {
    final root = _single;
    return {
      'name': name,
      'mode': mode,
      'when': scene
          ? const [
              {'time': '00:00'},
            ]
          : [for (final w in when) _copy(w.json)],
      'if': root == null ? const <Json>[] : CondBlock.toList(root.cond),
      'then': [for (final s in root?.then ?? then) s.toJson()],
    };
  }

  /// Ponowne zdarzenie przerwie odliczanie, nawet gdy „jeżeli” wypadnie na „nie” (plan pkt 4.2).
  bool get restartBreaksDelay =>
      restart &&
      ruleIf == null &&
      then.any((s) => s is IfStep && !s.skipped) &&
      _walk(then, active: true).any((s) => s is WaitStep || (s is LeafStep && s.kind == StepKind.delay));

  /// Timer, który uruchamia tę regułę i jest w niej uruchamiany znowu, ale nie na końcu: gdy skończy odliczać, zanim
  /// skończy się reguła, ten koniec przepadnie (API.md „Timer w regułach”).
  String? get timerNotLast {
    if (restart) return null;
    final own = timerNames([for (final w in when) w.json]);
    String? walk(List<StepBlock> list, bool end) {
      for (final (i, s) in list.indexed) {
        if (s.skipped) continue;
        final last = end && list.skip(i + 1).every((x) => x.skipped);
        if (!last && s is LeafStep && s.kind == StepKind.timerStart && own.contains(s.json['timer'])) {
          return '${s.json['timer']}';
        }
        for (final l in s.lists) {
          final found = walk(l.steps, last && s is! RepeatStep);
          if (found != null) return found;
        }
      }
      return null;
    }

    return walk(then, true);
  }

  /// Są bloki, których ta wersja (i formularz) nie zna.
  bool get hasUnknown =>
      when.any((w) => w.kind == EventKind.unknown) ||
      steps.any(
        (s) => switch (s) {
          LeafStep() => s.kind == StepKind.unknown,
          IfStep(:final rest) || RepeatStep(:final rest) => rest.isNotEmpty,
          WaitStep() => s.json.keys.any((k) => k != 'for' && k != 'timeout'),
          VarStep() => s.hasUnknown,
        },
      ) ||
      blocks.any((b) => b is LeafCond && b.kind == LeafKind.unknown);

  /// Bloki spoza podstawowych (nazwy jak w `blocks` huba) i pierwszy klocek, który tego wymaga.
  Map<String, int> get needs {
    final out = <String, int>{};
    void need(String name, Block b) => out.putIfAbsent(name, () => b.id);
    // Działanie wskazuje siebie, a zmienna blok, w którym siedzi.
    void ovals(OvalBlock? v, Block owner) {
      for (final x in v?.all ?? const <OvalBlock>[]) {
        if (x is CalcBlock) need(calcFeature, x);
        if (x is ValueBlock && x.isVar) need(varFeature, owner);
      }
    }

    void cond(CondBlock? c, {required bool top, required bool rule}) {
      if (c == null) return;
      final same = top && c is JoinCond && !c.any;
      switch (c) {
        case JoinCond():
          if (!same) need(c.any ? 'any' : 'all', c);
        case NotCond():
          need('not', c);
        case CmpCond():
          // `cmpPoint` to dwa pomiary; porównanie ze zmienną albo działaniem hub zna razem z nimi.
          final plain = c.ovals.every((v) => v is ValueBlock && !v.isVar);
          if (plain && c.other != null) need('cmpPoint', c);
          ovals(c.left, c);
          ovals(c.other, c);
        case LeafCond():
          if (c.isVar) need(varFeature, c);
      }
      if (!rule && condFor(c) != null) need('condFor', c);
      for (final p in c.parts) {
        // Ten sam operator w środku to dalej ta sama lista.
        final joined = c is JoinCond && p is JoinCond && p.any == c.any;
        if (joined) {
          for (final x in p.items) {
            cond(x, top: false, rule: rule);
          }
        } else {
          cond(p, top: false, rule: rule);
        }
      }
    }

    for (final w in when) {
      if (w.kind == EventKind.timer) need('timer', w);
      if (w.kind == EventKind.signal) need('event', w);
      if (w.isVar) need(varFeature, w);
    }
    final root = _single;
    for (final s in steps) {
      if (s.skipped) need('skip', s);
      switch (s) {
        case CondStep():
          if (s is WaitStep) need('wait', s);
          cond(s.cond, top: true, rule: s == root);
        case RepeatStep():
          need('repeat', s);
        case VarStep():
          need(varFeature, s);
          // Zmienna w zmiennej i warunek też należą do działań, sam pomiar w „ustaw” - nie.
          final v = s.other;
          if (s.asks || v is CalcBlock || (v is ValueBlock && (v.isVar || s.op == VarOp.add))) need(calcFeature, s);
          ovals(v, s);
          cond(s.cond, top: true, rule: false);
        case LeafStep():
          if (s.kind == StepKind.stop) need('stop', s);
          if (s.kind == StepKind.signal) need('event', s);
          if (const {StepKind.timerStart, StepKind.timerReset, StepKind.timerStop}.contains(s.kind)) need('timer', s);
      }
    }
    return out;
  }

  /// Są bloki, których nie zna formularz („przez …” w kroku zna).
  bool get beyondForm => hasUnknown || needs.keys.any((n) => n != 'condFor');

  // ---- przeglądanie

  /// Wszystkie kroki w kolejności na ekranie.
  Iterable<StepBlock> get steps => _walk(then);

  /// [active] - bez pominiętych i ich środka.
  static Iterable<StepBlock> _walk(List<StepBlock> list, {bool active = false}) sync* {
    for (final s in list) {
      if (active && s.skipped) continue;
      yield s;
      for (final l in s.lists) {
        yield* _walk(l.steps, active: active);
      }
    }
  }

  static Iterable<Block> _conds(CondBlock? c) sync* {
    if (c == null) return;
    yield c;
    for (final p in c.parts) {
      yield* _conds(p);
    }
    if (c is CmpCond) yield* c.ovals;
  }

  Iterable<Block> get blocks sync* {
    yield* when;
    if (piece case final CondBlock c) {
      yield* _conds(c);
    } else if (piece case final OvalBlock v) {
      yield* v.all;
    }
    for (final s in steps) {
      yield s;
      if (s is CondStep) yield* _conds(s.cond);
      if (s is VarStep) {
        yield* _conds(s.cond);
        if (s.other != null) yield* s.other!.all;
      }
    }
  }

  Block? find(int? id) => id == null ? null : blocks.where((b) => b.id == id).firstOrNull;

  ListRef get mainRef => (owner: hat, key: 'then');

  List<StepBlock> listOf(ListRef ref) {
    if (isHat(ref.owner)) return then;
    final s = find(ref.owner)! as StepBlock;
    if (s is IfStep && ref.key == 'else') return s.otherwise ??= [];
    return s.lists.firstWhere((l) => l.key == ref.key).steps;
  }

  /// Gdzie jest krok [id] (null = to nie krok).
  GapRef? place(int id) {
    for (final g in gaps) {
      final l = listOf(g.list);
      if (g.index < l.length && l[g.index].id == id) return g;
    }
    return null;
  }

  /// Wszystkie miejsca na krok, z góry na dół.
  List<GapRef> get gaps {
    final out = <GapRef>[];
    void walk(ListRef ref, List<StepBlock> list) {
      for (final (i, s) in list.indexed) {
        out.add((list: ref, index: i));
        for (final l in s.lists) {
          walk((owner: s.id, key: l.key), l.steps);
        }
      }
      out.add((list: ref, index: list.length));
    }

    walk(mainRef, then);
    return out;
  }

  Block? slotValue(SlotRef s) => switch (find(s.owner)) {
    _ when s.key == _pieceKey => piece,
    final CondStep o when s.key == 'if' => o.cond,
    final JoinCond o => s.key == 'a' ? o.a : o.b,
    final NotCond o => o.a,
    final CmpCond o => s.key == 'left' ? o.left : o.other,
    final VarStep o => s.key == 'set' ? o.cond : o.other,
    final CalcBlock o => s.key == 'x' ? o.a : o.b,
    _ => null,
  };

  void setSlot(SlotRef s, Block? v) {
    if (s.key == _pieceKey) {
      piece = v;
      return;
    }
    switch (find(s.owner)) {
      case final CondStep o:
        o.cond = v as CondBlock?;
      case final JoinCond o:
        s.key == 'a' ? o.a = v as CondBlock? : o.b = v as CondBlock?;
      case final NotCond o:
        o.a = v as CondBlock?;
      case final CmpCond o:
        s.key == 'left' ? o.left = v as OvalBlock? : o.other = v as OvalBlock?;
      case final VarStep o:
        o.clear();
        if (s.key == 'set') {
          o
            ..cond = v as CondBlock?
            ..asks = v != null;
        } else {
          o.other = v as OvalBlock?;
        }
      case final CalcBlock o:
        s.key == 'x' ? o.a = v as OvalBlock? : o.b = v as OvalBlock?;
      default:
    }
  }

  /// Liczba, która siedzi w gnieździe [s] albo czeka pod owalem; null = to nie takie gniazdo.
  num? numberAt(SlotRef s) => switch (find(s.owner)) {
    CmpCond(:final num right) when s.key == 'right' => right,
    VarStep(:final num value) when s.key == 'right' => value,
    CalcBlock(:final first, :final second) => s.key == 'x' ? first : second,
    _ => null,
  };

  void setNumber(SlotRef s, num v) {
    switch (find(s.owner)) {
      case final CmpCond o when s.key == 'right':
        o.right = v;
      case final VarStep o when s.key == 'right':
        // „Zmień o 0” hub odrzuca.
        o.value = o.op == VarOp.add && v == 0 ? 1 : v;
      case final CalcBlock o:
        s.key == 'x' ? o.first = v : o.second = v;
      default:
    }
  }

  /// Wkłada owal w gniazdo. [wrap] - nowe działanie obejmuje to, co już tam było: owal albo liczbę.
  void putOval(SlotRef s, OvalBlock v, {bool wrap = false}) {
    if (wrap && v is CalcBlock && v.a == null) {
      final old = slotValue(s) as OvalBlock?, number = numberAt(s);
      if (old != null) {
        v.a = old;
      } else if (number != null) {
        v.first = number;
      }
    }
    setSlot(s, v);
  }

  /// Po włożeniu [v] w [s] hub dalej zna każdy blok, a działania nie są za głębokie. To, co reguła już miała, zostaje.
  bool canTake(SlotRef s, OvalBlock v, Set<String> features, {bool wrap = false}) {
    final work = clone()..putOval(s, v.clone(), wrap: wrap), had = needs;
    if (work.needs.keys.any((n) => !features.contains(n) && !had.containsKey(n))) return false;
    return work.calcDepth <= maxCalcDepth || work.calcDepth <= calcDepth;
  }

  /// Dopasowuje wartości do typów z huba ([yesNo]: true = tak / nie, false = liczba, null = nie wiadomo): te, które
  /// czekają pod owalem, zawsze (nie ma ich w zapisie), a widoczną i znak tylko w porównaniu, którego owale są inne niż
  /// w [before].
  void settle(bool? Function(OvalBlock v) yesNo, {Block? Function(int id)? before}) {
    String ovals(CmpCond c) => '${c.left?.toJson()} ${c.other?.toJson()}';
    for (final b in blocks) {
      switch (b) {
        case final VarStep s when s.op == VarOp.set && s.other != null:
          final want = yesNo(ValueBlock.variable(s.variable));
          if (want != null && want != s.value is bool) s.value = want ? true : 0;
        case final CmpCond c:
          final left = c.left, other = c.other;
          final want = (left == null ? null : yesNo(left)) ?? (other == null ? null : yesNo(other));
          if (want == null) continue;
          final was = before?.call(c.id), touched = before != null && !(was is CmpCond && ovals(was) == ovals(c));
          if (want != c.right is bool && (other != null || touched)) c.right = want ? true : 0;
          if (want && touched && c.op != 'eq' && c.op != 'ne') c.op = 'eq';
        default:
      }
    }
  }

  /// Gniazdo na owal, a nie na warunek.
  static bool isValueSlot(SlotRef s) => const {'left', 'right', 'x', 'y'}.contains(s.key);

  /// Puste i czeka na blok. Inne miejsca bez bloku mają po prostu wartość.
  bool isHole(SlotRef s) =>
      slotValue(s) == null &&
      switch (s.key) {
        'right' || 'x' || 'y' => false,
        'set' => (find(s.owner) as VarStep?)?.asks ?? false,
        _ => true,
      };

  /// Wszystkie gniazda, z góry na dół.
  List<SlotRef> get slots {
    final out = <SlotRef>[];
    void oval(OvalBlock? v) {
      if (v is! CalcBlock) return;
      out.add((owner: v.id, key: 'x'));
      oval(v.a);
      if (v.unary) return;
      out.add((owner: v.id, key: 'y'));
      oval(v.b);
    }

    void walk(SlotRef ref, CondBlock? c) {
      out.add(ref);
      if (c == null) return;
      for (final (i, p) in c.parts.indexed) {
        walk((owner: c.id, key: i == 0 ? 'a' : 'b'), p);
      }
      if (c is! CmpCond) return;
      out.add((owner: c.id, key: 'left'));
      oval(c.left);
      out.add((owner: c.id, key: 'right'));
      oval(c.other);
    }

    if (piece case final CondBlock c) walk(pieceSlot, c);
    if (piece case final OvalBlock v) oval(v);
    for (final s in steps) {
      if (s is CondStep) walk((owner: s.id, key: 'if'), s.cond);
      if (s is! VarStep || s.op == VarOp.toggle) continue;
      // Pole tak / nie przyjmuje i warunek, i owal; zajęte - tylko to, co już w nim jest.
      if (s.yesNo && s.other == null) walk((owner: s.id, key: 'set'), s.cond);
      if (!s.asks) out.add((owner: s.id, key: 'right'));
      oval(s.other);
    }
    return out;
  }

  /// Gniazdo, w którym siedzi warunek albo pomiar [id].
  SlotRef? slotOf(int id) => slots.where((s) => slotValue(s)?.id == id).firstOrNull;

  // ---- zmiany

  /// Najgłębsze „jeżeli” i „powtórz” razem, liczone jak w hubie (warunek reguły nie jest poziomem).
  int get ifDepth {
    int depth(List<StepBlock> l) => l.fold<int>(0, (m, s) {
      final int d = switch (s) {
        IfStep() || RepeatStep() => 1 + s.lists.fold(0, (m, l) => math.max(m, depth(l.steps))),
        WaitStep() || VarStep() => 0,
        LeafStep() => _rawDepth(s.json),
      };
      return math.max(m, d);
    });
    // Po zmianie układu jedyne „jeżeli … to” zawsze trafia do warunku reguły.
    return depth(_single?.then ?? then);
  }

  /// Krok [s] (i kolejne pod nim, [more]) da się wstawić w [gap] bez przekroczenia [maxIfDepth] poziomów „jeżeli”
  /// i „powtórz”.
  bool canInsert(GapRef gap, StepBlock s, {List<StepBlock> more = const []}) {
    final list = listOf(gap.list), all = [s, ...more];
    if (gap.index > list.length || list.length + all.length > maxListActions) return false;
    final before = ifDepth;
    list.insertAll(gap.index, all);
    final after = ifDepth;
    list.removeRange(gap.index, gap.index + all.length);
    return after <= maxIfDepth || after <= before;
  }

  /// Kroki od [id] do końca jego listy.
  List<StepBlock> from(int id) => switch (place(id)) {
    null => const [],
    final p => listOf(p.list).sublist(p.index),
  };

  /// Usuwa blok (krok, warunek, pomiar albo zdarzenie) i go zwraca.
  Block? remove(int id) {
    if (piece?.id == id) {
      final p = piece;
      piece = null;
      return p;
    }
    final event = when.indexWhere((w) => w.id == id);
    if (event >= 0) return when.removeAt(event);
    final p = place(id);
    if (p != null) return listOf(p.list).removeAt(p.index);
    final s = slotOf(id);
    if (s == null) return null;
    final v = slotValue(s);
    setSlot(s, null);
    return v;
  }

  /// Najgłębszy warunek w regule.
  int get condDepth => steps.fold<int>(piece is CondBlock ? CondBlock.depth(piece! as CondBlock) : 0, (m, s) {
    return switch (s) {
      CondStep(:final cond) || VarStep(:final cond) => math.max(m, CondBlock.depth(cond)),
      _ => m,
    };
  });

  /// Najgłębsze działanie w regule.
  int get calcDepth => blocks.whereType<CalcBlock>().fold(0, (m, c) => math.max(m, OvalBlock.depth(c)));

  /// Warunek [node] włożony w [slot] nie przekroczy [maxCondDepth] poziomów operatorów.
  bool canPut(SlotRef slot, CondBlock node) {
    final work = clone()..putCond(slot, node.clone());
    return work.condDepth <= maxCondDepth || work.condDepth <= condDepth;
  }

  /// Wkłada warunek w gniazdo. Zajętego niczego nie kasuje: operator z pustym gniazdem obejmuje dotychczasowy
  /// warunek, zwykły warunek łączy się z nim przez „i” (wynik true).
  bool putCond(SlotRef slot, CondBlock node) {
    final old = slotValue(slot) as CondBlock?;
    var joined = false;
    if (old != null) {
      if (node.hole != null) {
        node.fill(old);
      } else {
        node = JoinCond(old, node);
        joined = true;
      }
    }
    setSlot(slot, node);
    return joined;
  }

  /// Miejsce krok wyżej ([up]) albo niżej na ekranie, także do środka i na zewnątrz „jeżeli”; null = dalej się nie da.
  GapRef? _next(int id, bool up) {
    final from = place(id);
    if (from == null) return null;
    final work = clone();
    final s = work.remove(id)! as StepBlock;
    final all = work.gaps, at = all.indexOf(from);
    for (var i = at + (up ? -1 : 1); i >= 0 && i < all.length; i += up ? -1 : 1) {
      if (work.canInsert(all[i], s)) return all[i];
    }
    return null;
  }

  bool canMove(int id, {required bool up}) => _next(id, up) != null;

  void move(int id, {required bool up}) {
    final to = _next(id, up);
    if (to == null) return;
    final s = remove(id)! as StepBlock;
    listOf(to.list).insert(to.index, s);
  }

  // ---- sprawdzanie

  /// Dlaczego reguły nie da się jeszcze zapisać (w kolejności na ekranie). [features] - bloki z listy `blocks` huba.
  /// [yesNo] jak w [settle]: porównania dwóch wartości tak / nie nie widać po samym zapisie.
  List<BlockProblem> problems({Set<String> features = const {}, bool? Function(OvalBlock v)? yesNo}) {
    final out = <BlockProblem>[];
    void add(int? block, String text, [SlotRef? slot]) => out.add((block: block, slot: slot, text: text));
    bool empty(Json j, List<String> keys) => keys.any((k) => j[k] == '');

    if (when.isEmpty && !scene) add(hat, 'Dodaj blok „Kiedy”: co ma uruchomić regułę.');
    for (final w in when) {
      if (empty(w.json, const ['device', 'point', 'input', 'button', 'scene'])) {
        add(w.id, w.kind == EventKind.scene ? 'Wybierz scenę w „Kiedy”.' : 'Wybierz urządzenie w „Kiedy”.');
      }
      if (empty(w.json, const ['timer'])) add(w.id, 'Nazwij timer w „Kiedy”.');
      if (empty(w.json, const ['event'])) add(w.id, 'Wybierz sygnał w „Kiedy”.');
      if (empty(w.json, const ['var'])) add(w.id, 'Wybierz zmienną w „Kiedy”.');
    }
    if (then.isEmpty) add(null, 'Dodaj, co ma się stać.');

    final root = _single;
    void ovals(OvalBlock? v, String unset) {
      for (final x in v?.all ?? const <OvalBlock>[]) {
        if (x is ValueBlock && (x.device.isEmpty || x.point.isEmpty)) {
          add(x.id, x == v ? unset : 'Wybierz, co policzyć.');
        }
        if (x is CalcBlock && x.byZero) add(x.id, 'Nie da się dzielić przez 0.');
      }
      if (OvalBlock.depth(v) > maxCalcDepth) {
        add(v!.id, 'Działania mogą być jedno w drugim najwyżej na $maxCalcDepth poziomach.');
      }
    }

    void cond(StepBlock owner, SlotRef ref, CondBlock? c) {
      switch (c) {
        case null:
          add(owner.id, 'Uzupełnij puste miejsce w warunku.', ref);
        case JoinCond() || NotCond():
          for (final (i, p) in c.parts.indexed) {
            cond(owner, (owner: c.id, key: i == 0 ? 'a' : 'b'), p);
          }
        case CmpCond():
          if (c.left == null) add(c.id, 'Wybierz, co porównać.', (owner: c.id, key: 'left'));
          ovals(c.left, 'Wybierz, co porównać.');
          ovals(c.other, 'Wybierz, z czym porównać.');
          if (condFor(c) != null && c.ovals.any((v) => v is CalcBlock)) {
            add(c.id, 'Przy porównaniu z działaniem nie może być „przez …”. Zapisz wynik w zmiennej i sprawdzaj ją.');
          }
        case LeafCond():
          if (empty(c.json, const ['device', 'point'])) add(c.id, 'Wybierz urządzenie w warunku.');
          if (empty(c.json, const ['var'])) add(c.id, 'Wybierz zmienną w warunku.');
      }
      if (c != null && condFor(c) != null && owner != root && !features.contains('condFor')) {
        add(
          c.id,
          scene
              ? '„przez …” w warunku sceny wymaga nowszego huba.'
              : '„przez …” działa tylko, gdy „jeżeli” jest jedynym blokiem pod „Kiedy”.',
        );
      }
    }

    void walk(List<StepBlock> list) {
      if (list.length > maxListActions) {
        add(list[maxListActions].id, 'Za dużo kroków po kolei (najwyżej $maxListActions).');
      }
      for (final s in list) {
        switch (s) {
          case LeafStep():
            if (empty(s.json, const ['device', 'scene', 'notify', 'log', 'timer', 'event'])) {
              add(s.id, switch (s.kind) {
                StepKind.scene => 'Wybierz scenę.',
                StepKind.signal => 'Wybierz sygnał.',
                StepKind.notify || StepKind.log => 'Wpisz treść.',
                StepKind.timerStart || StepKind.timerReset || StepKind.timerStop => 'Nazwij timer.',
                _ => 'Wybierz urządzenie.',
              });
            }
          case CondStep():
            cond(s, (owner: s.id, key: 'if'), s.cond);
          case VarStep():
            if (s.variable.isEmpty) add(s.id, 'Wybierz zmienną.');
            ovals(s.other, s.op == VarOp.add ? 'Wybierz, o ile zmienić.' : 'Wybierz, co zapisać w zmiennej.');
            if (s.asks) cond(s, (owner: s.id, key: 'set'), s.cond);
          case RepeatStep():
        }
        if (s case CondStep(cond: final c) || VarStep(cond: final c) when CondBlock.depth(c) > maxCondDepth) {
          add(s.id, '„i”, „lub” i „nie” mogą być razem najwyżej na $maxCondDepth poziomach.');
        }
        if (s.lists.isNotEmpty && s.lists.every((l) => l.steps.isEmpty)) {
          add(s.id, 'Włóż w ${s is IfStep ? '„jeżeli”' : '„powtórz”'} przynajmniej jeden blok.');
        }
        for (final l in s.lists) {
          walk(l.steps);
        }
      }
    }

    walk(then);
    // Bloki, które hub już ma w tej regule, przepuszcza: bez połączenia lista `blocks` bywa pusta.
    final had = RuleDoc.of(source, scene: scene), known = had.needs;
    bool bools(CmpCond c) => c.left != null && c.other != null && (yesNo?.call(c.left!) ?? false);
    if (!features.contains(calcFeature) && !had.blocks.whereType<CmpCond>().any(bools)) {
      final c = blocks.whereType<CmpCond>().where(bools).firstOrNull;
      if (c != null) add(c.id, 'Ten hub nie umie jeszcze porównać dwóch wartości „tak / nie”. Zaktualizuj hub.');
    }
    for (final e in needs.entries) {
      if (e.key == 'condFor' || features.contains(e.key) || known.containsKey(e.key)) continue;
      final what = scene && e.key == 'stop' ? '„zakończ scenę”' : blockNames[e.key];
      add(e.value, 'Ten hub nie zna jeszcze $what. Zaktualizuj hub.');
    }
    final levels = jsonLevels(toAutomation().toJson()), most = maxRuleLevels(features);
    if (levels > most && levels > jsonLevels(source.toJson())) {
      add(
        null,
        'Za dużo bloków jeden w drugim (poziomów zapisu: $levels, hub czyta $most). Zapisz część wyniku w zmiennej.',
      );
    }
    if (ifDepth > maxIfDepth) add(null, '„jeżeli” i „powtórz” mogą być razem najwyżej na $maxIfDepth poziomach.');
    return out;
  }

  /// Blok, którego dotyczy błąd z huba, np. `then[0].else[1] if: brak akcji` albo `when[0] sun`; null = nie wiadomo.
  /// [test] - odpowiedź na [toTest], a nie na zapis.
  int? blockOfHubProblem(String problem, {bool test = false}) {
    // Zapisana reguła ma przed miejscem swoje id („taras: when[0] time”).
    final m = RegExp(r'(?:^|\s)((?:when|if|then|actions)\[\d+\]\S*)').firstMatch(problem);
    return m == null ? null : _locate(m.group(1)!, test ? _single : ruleIf).id;
  }

  /// Blok w miejscu z odpowiedzi na [toTest], np. `then[1].wait[0].any[1].not`; null = nie ma tam bloku.
  int? blockAt(String path) {
    final r = _locate(path, _single);
    return r.exact ? r.id : null;
  }

  /// Najgłębszy blok na ścieżce [path]; `exact` - doszła do końca.
  ({int? id, bool exact}) _locate(String path, IfStep? root) {
    int? id;
    var steps = root?.then ?? then;
    // Lista warunków, w której jesteśmy, i ostatni warunek (dla `not`).
    List<CondBlock?>? conds;
    CondBlock? cond;
    for (final (i, part) in path.split('.').indexed) {
      final m = RegExp(r'^(\w+)(?:\[(\d+)\])?$').firstMatch(part);
      if (m == null) return (id: id, exact: false);
      final key = m.group(1)!, index = int.tryParse(m.group(2) ?? '') ?? 0;
      if (key == 'skip' || (key == 'set' && find(id) is VarStep)) continue;
      if (i == 0 && key == 'when') {
        return index < when.length ? (id: when[index].id, exact: true) : (id: null, exact: false);
      }
      if (i == 0 && key == 'if') {
        if (root == null) return (id: null, exact: false);
        id = root.id;
        conds = CondBlock.flatten(root.cond);
      } else if (cond != null) {
        final c = cond;
        conds = switch (c) {
          NotCond() when key == 'not' => [c.a],
          JoinCond() when key == (c.any ? 'any' : 'all') => c.items,
          _ => null,
        };
      } else if (i > 0) {
        final s = find(id);
        if (s is CondStep && key == (s is WaitStep ? 'wait' : 'if')) {
          conds = CondBlock.flatten(s.cond);
        } else if (s is VarStep && s.asks && key == 'if') {
          conds = CondBlock.flatten(s.cond);
        } else {
          final l = s is StepBlock ? s.lists.where((l) => l.key == key).firstOrNull : null;
          if (l == null) return (id: id, exact: false);
          steps = l.steps;
        }
      }
      if (conds != null) {
        cond = index < conds.length ? conds[index] : null;
        if (cond == null) return (id: id, exact: false);
        id = cond.id;
        conds = null;
      } else if (cond != null || index >= steps.length) {
        return (id: id, exact: false);
      } else {
        id = steps[index].id;
      }
    }
    return (id: id, exact: true);
  }
}
