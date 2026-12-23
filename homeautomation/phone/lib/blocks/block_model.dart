// Drzewo bloków („puzli”) reguły ↔ JSON huba (ARCHITEKTURA pkt 4.5). Czysty Dart, bez interfejsu.
//
// Zasada: blok trzyma swój fragment JSON-a i zmienia w nim tylko to, co zmienił użytkownik. Pola, których ta wersja
// nie zna, zostają na miejscu, a nieznany blok (z nowszej aplikacji) zapisuje się bez zmian.
//
// Niewypełnione miejsca (tylko w edytorze i w szkicu, nigdy w hubie): puste gniazdo warunku to `{}`, niewybrane
// urządzenie, punkt albo scena to pusty tekst.

import 'dart:math' as math;

import 'dart:convert';

import '../models/hub.dart';
import '../models/json_utils.dart';

/// Operatory porównania w kolejności, w jakiej szuka ich hub.
const blockOps = ['eq', 'ne', 'gt', 'lt', 'gte', 'lte'];

/// Tyle poziomów kroku „jeżeli” wykonuje hub (`ActionRun::MAX_IF_DEPTH`).
const maxIfDepth = 2;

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

/// Element drzewa. [id] zostaje przy kopiowaniu do historii (cofnij / ponów), więc zaznaczenie przeżywa cofnięcie.
sealed class Block {
  Block(int? id) : id = id ?? ++_ids;

  final int id;
}

// ------------------------------------------------------------------------------------------------ zdarzenia („Kiedy”)

enum EventKind { input, time, sun, state, number, scene, timer, unknown }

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
    if (j.containsKey('device')) {
      if (_isState(j, (v) => v is num)) return EventKind.number;
      return _isState(j, _textOrBool) ? EventKind.state : EventKind.unknown;
    }
    if (_isText(j['scene'])) return EventKind.scene;
    return _isText(j['timer']) ? EventKind.timer : EventKind.unknown;
  }

  /// Hub przyjmuje wejście i przycisk pod `input` albo `button`; zostaje to, co było w regule.
  String? get inputKey => json.containsKey('input') ? 'input' : (json.containsKey('button') ? 'button' : null);

  EventBlock clone({bool fresh = false}) => EventBlock(_copy(json), id: fresh ? null : id);
}

// ------------------------------------------------------------------------------------------------ warunki

/// Pomiar (owal): urządzenie i punkt z liczbą.
class ValueBlock extends Block {
  ValueBlock(this.device, this.point, {int? id}) : super(id);

  String device;
  String point;

  ValueBlock clone({bool fresh = false}) => ValueBlock(device, point, id: fresh ? null : id);
}

/// Warunek (sześciokąt).
sealed class CondBlock extends Block {
  CondBlock(super.id);

  CondBlock clone({bool fresh = false});

  /// Pierwsze puste gniazdo na warunek w tym bloku (nie głębiej) albo null.
  String? get hole => null;

  static CondBlock? fromJson(Json j) {
    if (j.isEmpty) return null;
    if (_isState(j, (v) => v is num)) return CmpCond.fromJson(j);
    return LeafCond(_copy(j));
  }

  /// Lista z reguły (wszystkie muszą być spełnione) → „a i b i c” jako „(a i b) i c”.
  static CondBlock? fromList(List<Json> list) {
    if (list.isEmpty) return null;
    var node = fromJson(list.first);
    for (final j in list.skip(1)) {
      node = AndCond(node, fromJson(j));
    }
    return node;
  }

  /// Odwrotność [fromList]; puste gniazdo = `{}`.
  static List<Json> toList(CondBlock? c) => switch (c) {
    null => [{}],
    AndCond(:final a, :final b) => [...toList(a), ...toList(b)],
    CmpCond() => [c.toJson()],
    LeafCond(:final json) => [_copy(json)],
  };

  /// Warunki w kolejności z [toList] (null = puste gniazdo).
  static List<CondBlock?> flatten(CondBlock? c) => switch (c) {
    AndCond(:final a, :final b) => [...flatten(a), ...flatten(b)],
    _ => [c],
  };
}

enum LeafKind { state, sun, window, days, unknown }

/// Gotowy warunek: stan urządzenia, dzień / noc, przedział godzin, dni; także nieznany (szary kafel).
class LeafCond extends CondBlock {
  LeafCond(this.json, {int? id}) : super(id);

  final Json json;

  LeafKind get kind {
    final j = json;
    if (j.containsKey('time')) {
      return _isText(j['time']) && _clockWindow.hasMatch(j['time'] as String) && _daysOk(j['days'])
          ? LeafKind.window
          : LeafKind.unknown;
    }
    if (j.containsKey('sun')) return j['sun'] == 'day' || j['sun'] == 'night' ? LeafKind.sun : LeafKind.unknown;
    if (j.containsKey('device')) return _isState(j, _textOrBool) ? LeafKind.state : LeafKind.unknown;
    return j['days'] != null && _daysOk(j['days']) ? LeafKind.days : LeafKind.unknown;
  }

  @override
  LeafCond clone({bool fresh = false}) => LeafCond(_copy(json), id: fresh ? null : id);
}

/// Porównanie pomiaru z liczbą. Pomiar siedzi w gnieździe [left]; `null` = puste.
class CmpCond extends CondBlock {
  CmpCond(this.left, this.op, this.right, {this.rest = const {}, int? id}) : super(id);

  factory CmpCond.fromJson(Json j) {
    final op = opOf(j)!;
    final device = j['device'] as String, point = j['point'] as String;
    return CmpCond(
      device.isEmpty || point.isEmpty ? null : ValueBlock(device, point),
      op,
      j[op] as num,
      rest: _copy(j)..removeWhere((k, _) => k == 'device' || k == 'point' || k == op),
    );
  }

  ValueBlock? left;
  String op;
  num right;

  /// Pozostałe pola, np. `for`.
  Json rest;

  Json toJson() => {'device': left?.device ?? '', 'point': left?.point ?? '', op: right, ...rest};

  @override
  CmpCond clone({bool fresh = false}) => CmpCond(
    left?.clone(fresh: fresh),
    op,
    right,
    rest: _copy(rest),
    id: fresh ? null : id,
  );
}

/// „i” z dwoma gniazdami.
class AndCond extends CondBlock {
  AndCond(this.a, this.b, {int? id}) : super(id);

  CondBlock? a;
  CondBlock? b;

  @override
  String? get hole => a == null ? 'a' : (b == null ? 'b' : null);

  @override
  AndCond clone({bool fresh = false}) => AndCond(
    a?.clone(fresh: fresh),
    b?.clone(fresh: fresh),
    id: fresh ? null : id,
  );
}

/// Pole `for` warunku („przez N min”) albo null.
num? condFor(CondBlock c) {
  final v = switch (c) {
    LeafCond(:final json) => json['for'],
    CmpCond(:final rest) => rest['for'],
    AndCond() => null,
  };
  return v is num && v > 0 ? v : null;
}

// ------------------------------------------------------------------------------------------------ kroki

sealed class StepBlock extends Block {
  StepBlock(super.id);

  StepBlock clone({bool fresh = false});

  Json toJson();

  static StepBlock fromJson(Json j) => IfStep._parse(j) ?? LeafStep(_copy(j));

  static List<StepBlock> fromList(List<Json> list) => [for (final j in list) fromJson(j)];
}

enum StepKind { set, bubble, delay, scene, notify, log, timerStart, timerReset, timerStop, unknown }

class LeafStep extends StepBlock {
  LeafStep(this.json, {int? id}) : super(id);

  final Json json;

  /// Kolejność sprawdzania jak w hubie (`ActionRun::push`).
  StepKind get kind {
    final j = json, set = j['set'];
    if (j.containsKey('if')) return StepKind.unknown;
    if (_isText(j['device']) && set is Map) return set['bubble'] is Map ? StepKind.bubble : StepKind.set;
    if (j['delay'] is num) return StepKind.delay;
    if (_isText(j['scene'])) return StepKind.scene;
    if (_isText(j['log'])) return StepKind.log;
    if (_isText(j['notify'])) return StepKind.notify;
    // Timer: dokładnie jedno z `start` (s), `reset`, `cancel`; `stop` znaczy w hubie „zakończ regułę”.
    if (!_isText(j['timer']) || j.containsKey('stop')) return StepKind.unknown;
    if (['start', 'reset', 'cancel'].where(j.containsKey).length != 1) return StepKind.unknown;
    final start = j['start'];
    if (start is int && start >= 1 && start <= maxBlockSeconds) return StepKind.timerStart;
    if (j['reset'] == true) return StepKind.timerReset;
    return j['cancel'] == true ? StepKind.timerStop : StepKind.unknown;
  }

  @override
  Json toJson() => _copy(json);

  @override
  LeafStep clone({bool fresh = false}) => LeafStep(_copy(json), id: fresh ? null : id);
}

/// „jeżeli … to” i „… w przeciwnym razie” ([otherwise] != null).
class IfStep extends StepBlock {
  IfStep(this.cond, this.then, {this.otherwise, this.rest = const {}, this.noThen = false, int? id}) : super(id);

  static IfStep? _parse(Json j) {
    final conds = j['if'], then = j['then'], other = j['else'];
    bool maps(Object? v) => v is List && v.every((x) => x is Map);
    if (!maps(conds) || (conds as List).isEmpty) return null;
    if ((then != null && !maps(then)) || (other != null && !maps(other))) return null;
    List<Json> list(Object? v) => [for (final x in (v as List? ?? const [])) (x as Map).cast<String, dynamic>()];
    return IfStep(
      CondBlock.fromList(list(conds)),
      StepBlock.fromList(list(then)),
      otherwise: other == null ? null : StepBlock.fromList(list(other)),
      rest: _copy(j)..removeWhere((k, _) => k == 'if' || k == 'then' || k == 'else'),
      noThen: then == null,
    );
  }

  CondBlock? cond;
  final List<StepBlock> then;
  List<StepBlock>? otherwise;

  /// Pola nieznane tej wersji.
  Json rest;

  /// W zapisie nie było `then` (dozwolone, gdy jest `else`); puste zostaje wtedy pominięte.
  final bool noThen;

  @override
  Json toJson() => {
    'if': CondBlock.toList(cond),
    if (then.isNotEmpty || !noThen) 'then': [for (final s in then) s.toJson()],
    if (otherwise != null) 'else': [for (final s in otherwise!) s.toJson()],
    ...rest,
  };

  @override
  IfStep clone({bool fresh = false}) => IfStep(
    cond?.clone(fresh: fresh),
    [for (final s in then) s.clone(fresh: fresh)],
    otherwise: otherwise == null ? null : [for (final s in otherwise!) s.clone(fresh: fresh)],
    rest: _copy(rest),
    noThen: noThen,
    id: fresh ? null : id,
  );
}

// ------------------------------------------------------------------------------------------------ reguła

/// Lista kroków: główna (`owner` = [RuleDoc.hat]) albo `then` / `else` bloku „jeżeli”.
typedef ListRef = ({int owner, String key});

/// Miejsce między krokami: przed krokiem [index] listy [list].
typedef GapRef = ({ListRef list, int index});

/// Gniazdo: `if` bloku „jeżeli”, `a` / `b` operatora „i”, `left` porównania (na pomiar).
typedef SlotRef = ({int owner, String key});

/// Główna lista pierwszego stosu.
const ListRef mainList = (owner: hatId, key: 'then');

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
    required this.hat,
    required this.source,
    required this.name,
    required this.enabled,
    required this.mode,
    required this.when,
    required this.then,
    required String loaded,
  }) : _loaded = loaded;

  /// Nowa, pusta reguła.
  factory RuleDoc.empty({String name = ''}) => RuleDoc.of(Automation(id: '', name: name));

  factory RuleDoc.of(Automation a, {int hat = hatId}) {
    final steps = StepBlock.fromList(a.then);
    final doc = RuleDoc._(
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

  /// Szkic zapisany przez [toDraft]; [source] - wersja z huba (nowa reguła: pusta).
  factory RuleDoc.fromDraft(Json j, Automation source, {int hat = hatId}) {
    List<Json> list(Object? v) => [
      for (final x in (v is List ? v : const []))
        if (x is Map) x.cast<String, dynamic>(),
    ];
    return RuleDoc._(
      hat: hat,
      source: source,
      name: j['name'] is String ? j['name'] as String : source.name,
      enabled: j['enabled'] != false,
      mode: j['mode'] is String ? j['mode'] as String : source.mode,
      when: [for (final w in list(j['when'])) EventBlock(_copy(w))],
      then: StepBlock.fromList(list(j['then'])),
      loaded: RuleDoc.of(source)._loaded,
    );
  }

  /// Id „bloku” z „Kiedy” i właściciel głównej listy kroków.
  final int hat;

  /// Reguła, od której zaczęto edycję.
  final Automation source;
  String name;
  bool enabled;
  String mode;
  final List<EventBlock> when;
  final List<StepBlock> then;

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
    hat: hat,
    source: source,
    name: name,
    enabled: enabled,
    mode: mode,
    when: [for (final w in when) w.clone()],
    then: [for (final s in then) s.clone()],
    loaded: _loaded,
  );

  Json toDraft() => {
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
    final s = then.length == 1 ? then.single : null;
    return s is IfStep && s.otherwise == null && s.rest.isEmpty ? s : null;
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

  /// Ponowne zdarzenie przerwie odliczanie, nawet gdy „jeżeli” wypadnie na „nie” (plan pkt 4.2).
  bool get restartBreaksDelay =>
      restart &&
      ruleIf == null &&
      then.any((s) => s is IfStep) &&
      steps.any((s) => s is LeafStep && s.kind == StepKind.delay);

  /// Timer, który uruchamia tę regułę i jest w niej uruchamiany znowu, ale nie na końcu: gdy skończy odliczać, zanim
  /// skończy się reguła, ten koniec przepadnie (API.md „Timer w regułach”).
  String? get timerNotLast {
    if (restart) return null;
    final own = timerNames([for (final w in when) w.json]);
    String? walk(List<StepBlock> list, bool end) {
      for (final (i, s) in list.indexed) {
        final last = end && i == list.length - 1;
        switch (s) {
          case LeafStep():
            if (!last && s.kind == StepKind.timerStart && own.contains(s.json['timer'])) return '${s.json['timer']}';
          case IfStep():
            final found = walk(s.then, last) ?? walk(s.otherwise ?? const [], last);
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
          IfStep() =>
            s.rest.isNotEmpty || CondBlock.flatten(s.cond).any((c) => c is LeafCond && c.kind == LeafKind.unknown),
        },
      );

  bool get usesTimer => timerNames([
    [for (final w in when) w.json],
    [for (final s in then) s.toJson()],
  ]).isNotEmpty;

  // ---- przeglądanie

  /// Wszystkie kroki w kolejności na ekranie.
  Iterable<StepBlock> get steps => _walk(then);

  static Iterable<StepBlock> _walk(List<StepBlock> list) sync* {
    for (final s in list) {
      yield s;
      if (s is IfStep) {
        yield* _walk(s.then);
        yield* _walk(s.otherwise ?? const []);
      }
    }
  }

  static Iterable<Block> _conds(CondBlock? c) sync* {
    if (c == null) return;
    yield c;
    if (c is AndCond) {
      yield* _conds(c.a);
      yield* _conds(c.b);
    }
    if (c is CmpCond && c.left != null) yield c.left!;
  }

  Iterable<Block> get blocks sync* {
    yield* when;
    for (final s in steps) {
      yield s;
      if (s is IfStep) yield* _conds(s.cond);
    }
  }

  Block? find(int? id) => id == null ? null : blocks.where((b) => b.id == id).firstOrNull;

  ListRef get mainRef => (owner: hat, key: 'then');

  List<StepBlock> listOf(ListRef ref) {
    if (isHat(ref.owner)) return then;
    final s = find(ref.owner) as IfStep;
    return ref.key == 'else' ? s.otherwise ??= [] : s.then;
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
        if (s is IfStep) {
          walk((owner: s.id, key: 'then'), s.then);
          if (s.otherwise != null) walk((owner: s.id, key: 'else'), s.otherwise!);
        }
      }
      out.add((list: ref, index: list.length));
    }

    walk(mainRef, then);
    return out;
  }

  Block? slotValue(SlotRef s) => switch (find(s.owner)) {
    final IfStep o when s.key == 'if' => o.cond,
    final AndCond o => s.key == 'a' ? o.a : o.b,
    final CmpCond o when s.key == 'left' => o.left,
    _ => null,
  };

  void setSlot(SlotRef s, Block? v) {
    switch (find(s.owner)) {
      case final IfStep o:
        o.cond = v as CondBlock?;
      case final AndCond o:
        s.key == 'a' ? o.a = v as CondBlock? : o.b = v as CondBlock?;
      case final CmpCond o:
        o.left = v as ValueBlock?;
      default:
    }
  }

  /// Gniazdo na pomiar (owal), a nie na warunek.
  static bool isValueSlot(SlotRef s) => s.key == 'left';

  /// Wszystkie gniazda, z góry na dół.
  List<SlotRef> get slots {
    final out = <SlotRef>[];
    void walk(SlotRef ref, CondBlock? c) {
      out.add(ref);
      if (c is AndCond) {
        walk((owner: c.id, key: 'a'), c.a);
        walk((owner: c.id, key: 'b'), c.b);
      }
      if (c is CmpCond) out.add((owner: c.id, key: 'left'));
    }

    for (final s in steps) {
      if (s is IfStep) walk((owner: s.id, key: 'if'), s.cond);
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
        IfStep() => 1 + math.max(depth(s.then), depth(s.otherwise ?? const [])),
        LeafStep() => _rawDepth(s.json),
      };
      return math.max(m, d);
    });
    // Po zmianie układu jedyne „jeżeli … to” zawsze trafia do warunku reguły.
    return depth(_single?.then ?? then);
  }

  /// Krok [s] da się wstawić w [gap] bez przekroczenia [maxIfDepth] poziomów „jeżeli”.
  bool canInsert(GapRef gap, StepBlock s) {
    final list = listOf(gap.list);
    if (gap.index > list.length || list.length >= maxListActions) return false;
    final before = ifDepth;
    list.insert(gap.index, s);
    final after = ifDepth;
    list.removeAt(gap.index);
    return after <= maxIfDepth || after <= before;
  }

  /// Usuwa blok (krok, warunek, pomiar albo zdarzenie) i go zwraca.
  Block? remove(int id) {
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

  /// Wkłada warunek w gniazdo. Zajętego niczego nie kasuje: operator z pustym gniazdem obejmuje dotychczasowy
  /// warunek, zwykły warunek łączy się z nim przez „i” (wynik true).
  bool putCond(SlotRef slot, CondBlock node) {
    final old = slotValue(slot) as CondBlock?;
    var joined = false;
    if (old != null) {
      if (node is AndCond && node.hole != null) {
        node.hole == 'a' ? node.a = old : node.b = old;
      } else {
        node = AndCond(old, node);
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
  List<BlockProblem> problems({Set<String> features = const {}}) {
    final out = <BlockProblem>[];
    void add(int? block, String text, [SlotRef? slot]) => out.add((block: block, slot: slot, text: text));
    bool empty(Json j, List<String> keys) => keys.any((k) => j[k] == '');

    if (when.isEmpty) add(hat, 'Dodaj blok „Kiedy”: co ma uruchomić regułę.');
    for (final w in when) {
      if (empty(w.json, const ['device', 'point', 'input', 'button', 'scene'])) {
        add(w.id, w.kind == EventKind.scene ? 'Wybierz scenę w „Kiedy”.' : 'Wybierz urządzenie w „Kiedy”.');
      }
      if (empty(w.json, const ['timer'])) add(w.id, 'Nazwij timer w „Kiedy”.');
    }
    if (then.isEmpty) add(null, 'Dodaj, co ma się stać.');

    final root = _single;
    void cond(IfStep owner, SlotRef ref, CondBlock? c) {
      switch (c) {
        case null:
          add(owner.id, 'Uzupełnij puste miejsce w warunku.', ref);
        case AndCond():
          cond(owner, (owner: c.id, key: 'a'), c.a);
          cond(owner, (owner: c.id, key: 'b'), c.b);
        case CmpCond():
          if (c.left == null) add(c.id, 'Wybierz, co porównać.', (owner: c.id, key: 'left'));
        case LeafCond():
          if (empty(c.json, const ['device', 'point'])) add(c.id, 'Wybierz urządzenie w warunku.');
      }
      if (c != null && condFor(c) != null && owner != root && !features.contains('condFor')) {
        add(c.id, '„przez …” działa tylko, gdy „jeżeli” jest jedynym blokiem pod „Kiedy”.');
      }
    }

    void walk(List<StepBlock> list) {
      if (list.length > maxListActions) {
        add(list[maxListActions].id, 'Za dużo kroków po kolei (najwyżej $maxListActions).');
      }
      for (final s in list) {
        switch (s) {
          case LeafStep():
            if (empty(s.json, const ['device', 'scene', 'notify', 'log', 'timer'])) {
              add(s.id, switch (s.kind) {
                StepKind.scene => 'Wybierz scenę.',
                StepKind.notify || StepKind.log => 'Wpisz treść.',
                StepKind.timerStart || StepKind.timerReset || StepKind.timerStop => 'Nazwij timer.',
                _ => 'Wybierz urządzenie.',
              });
            }
          case IfStep():
            cond(s, (owner: s.id, key: 'if'), s.cond);
            if (s.then.isEmpty && (s.otherwise ?? const []).isEmpty) {
              add(s.id, 'Włóż w „jeżeli” przynajmniej jeden blok.');
            }
            walk(s.then);
            walk(s.otherwise ?? const []);
        }
      }
    }

    walk(then);
    if (ifDepth > maxIfDepth) add(null, '„jeżeli” i „powtórz” mogą być razem najwyżej na $maxIfDepth poziomach.');
    return out;
  }

  /// Blok, którego dotyczy błąd z huba, np. `then[0].else[1] if: brak akcji` albo `when[0] sun`; null = nie wiadomo.
  int? blockOfHubProblem(String problem) {
    final path = [
      for (final m in RegExp(r'\b(when|if|then|else)\[(\d+)\]').allMatches(problem))
        (m.group(1)!, int.parse(m.group(2)!)),
    ];
    if (path.isEmpty) return null;
    T? at<T>(List<T> l, int i) => i < l.length ? l[i] : null;
    final root = ruleIf;
    if (path.first.$1 == 'when') return at(when, path.first.$2)?.id;
    if (path.first.$1 == 'if') {
      return root == null ? null : at(CondBlock.flatten(root.cond), path.first.$2)?.id ?? root.id;
    }
    List<StepBlock>? list = root?.then ?? then;
    int? id;
    for (final (i, (key, index)) in path.indexed) {
      if (key == 'if') {
        final s = find(id);
        return s is IfStep ? at(CondBlock.flatten(s.cond), index)?.id ?? id : id;
      }
      if (i > 0) {
        final s = find(id);
        list = s is IfStep ? (key == 'else' ? s.otherwise : s.then) : null;
      }
      final next = at(list ?? const <StepBlock>[], index);
      if (next == null) return id;
      id = next.id;
    }
    return id;
  }
}
