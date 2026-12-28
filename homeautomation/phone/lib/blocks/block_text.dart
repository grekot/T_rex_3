// Treść bloków: z czego składa się zdanie na klocku (słowa, pola do dotknięcia, gniazda). Bez rysowania.

import '../models/calc.dart';
import '../models/clock.dart';
import '../models/describe.dart';
import '../models/hub_var.dart';
import '../models/json_utils.dart';
import 'block_catalog.dart';
import 'block_model.dart';

/// Pole na bloku; mówi edytorowi, co zmienić po dotknięciu.
enum FieldKind {
  /// Urządzenie i punkt (wejście, stan, pomiar, wyjście).
  place,
  press,
  value,
  op,
  number,
  time,
  timeFrom,
  timeTo,
  days,
  sun,
  offset,
  held,
  scene,
  verb,
  delay,
  level,
  text,
  bubble,

  /// Nazwa timera.
  timer,

  /// Nazwa sygnału.
  signal,

  /// Zmienna, a w bloku „zmień o” także o ile.
  variable,
  change,

  /// Liczba w pierwszym i drugim miejscu działania.
  first,
  second,

  /// Najdłużej w „czekaj, aż”.
  timeout,

  /// Ile razy powtórzyć.
  count,
  mode,
  join,

  /// Nazwa sceny.
  name,
}

typedef FieldRef = ({int block, FieldKind kind});

/// Kawałek treści bloku.
sealed class Token {
  const Token();
}

/// Zwykłe słowa.
class WordToken extends Token {
  const WordToken(this.text);

  final String text;
}

/// Białe pole z wartością; [flat] - pole operatora („i”, „lub”, „+”) bez strzałki; [round] - wartość w owalu, [hex] -
/// w sześciokącie (wejdzie tu warunek).
class FieldToken extends Token {
  const FieldToken(this.text, this.ref, {this.flat = false, this.round = false, this.hex = false, this.unset = false});

  final String text;
  final FieldRef ref;
  final bool flat;
  final bool round;
  final bool hex;

  /// Jeszcze nie wybrano.
  final bool unset;
}

/// Gniazdo na warunek albo owal.
class SlotToken extends Token {
  const SlotToken(this.ref, {this.number, this.also});

  final SlotRef ref;

  /// Wartość, która siedzi w gnieździe, dopóki nie ma tam bloku.
  final FieldToken? number;

  /// Drugi rodzaj bloku, który wejdzie w to samo miejsce.
  final SlotRef? also;
}

/// Przerywany kafel z podpowiedzią (pusty „Kiedy”).
class HintToken extends Token {
  const HintToken(this.text);

  final String text;
}

/// Szary kafel z nieznaną treścią.
class UnknownToken extends Token {
  const UnknownToken(this.text);

  final String text;
}

/// Mały dopisek w osobnym wierszu, bez wpływu na regułę (kto wysyła sygnał).
class NoteToken extends Token {
  const NoteToken(this.text);

  final String text;
}

/// Nowy wiersz.
class BreakToken extends Token {
  const BreakToken();
}

const restartText = 'zacznij od nowa';
const singleText = 'nie przeszkadzaj';

const levelNames = {'info': 'informację', 'warning': 'ostrzeżenie', 'alarm': 'alarm'};

String _sunOffset(int o) {
  if (o == 0) return 'dokładnie z';
  final a = o.abs();
  final t = a == 60 ? 'godzinę' : (a % 60 == 0 ? '${a ~/ 60} godz.' : '$a min');
  return '$t ${o < 0 ? 'przed' : 'po'}';
}

class BlockText {
  const BlockText(this.catalog, {this.scene = false, this.senders, this.calc = false});

  final BlockCatalog catalog;

  /// Hub umie liczyć: w „ustaw” i „zmień o” są miejsca na bloki.
  final bool calc;

  /// Kto wysyła sygnał [name], na który czeka zdarzenie [block]; null = nie wiadomo.
  final String? Function(String name, int block)? senders;

  /// Kroki są w scenie, nie w regule.
  final bool scene;

  FieldToken _place(int id, Object? device, Object? point) {
    final unset = device == '' || point == '';
    return FieldToken(unset ? 'wybierz…' : catalog.placeName(device, '$point'), (
      block: id,
      kind: FieldKind.place,
    ), unset: unset);
  }

  /// Zmienna [id]; usunięta z huba ma dopisek.
  FieldToken _variable(int block, String id) => FieldToken(
    id.isEmpty
        ? 'wybierz…'
        : catalog.varMissing(id)
        ? '$id (nie ma takiej)'
        : catalog.placeName(varDevice, varPoint(id)),
    (block: block, kind: FieldKind.variable),
    unset: id.isEmpty || catalog.varMissing(id),
  );

  /// „[Goście] [=] [tak]”, „[Drzwi] [≥] [5]”.
  List<Token> _varState(int id, Json j) {
    final op = opOf(j)!, v = j[op], variable = '${j['var']}';
    return [
      _variable(id, variable),
      FieldToken(opSigns[op]!, (block: id, kind: FieldKind.op)),
      v is num
          ? FieldToken(catalog.number(varDevice, varPoint(variable), v), (block: id, kind: FieldKind.number))
          : FieldToken(v == true ? 'tak' : 'nie', (block: id, kind: FieldKind.value)),
      ..._held(id, j['for']),
    ];
  }

  List<Token> _state(int id, Json j, {bool event = false}) {
    if (j.containsKey('var')) return _varState(id, j);
    final op = opOf(j)!, v = j[op];
    final point = '${j['point']}';
    final held = j['for'] is num && (j['for'] as num) > 0;
    final choice = v is String;
    return [
      _place(id, j['device'], point),
      if (choice || op == 'ne') FieldToken(op == 'ne' ? 'nie jest' : 'jest', (block: id, kind: FieldKind.op)),
      FieldToken(
        op == 'ne' && v is bool
            ? '„${catalog.stateValue(j['device'], point, v)}”'
            : catalog.stateValue(j['device'], point, v, event: event && !held),
        (block: id, kind: FieldKind.value),
      ),
      ..._held(id, j['for']),
    ];
  }

  List<Token> _held(int id, Object? v) => [
    if (v is num && v > 0) ...[
      const WordToken('przez'),
      FieldToken(durationText(v), (block: id, kind: FieldKind.held)),
    ],
  ];

  List<Token> _days(int id, Json j) => [
    if (j['days'] != null) FieldToken(daysText(j['days']), (block: id, kind: FieldKind.days)),
  ];

  FieldToken _scene(int id, Object? scene) => FieldToken(scene == '' ? 'wybierz…' : catalog.sceneName(scene), (
    block: id,
    kind: FieldKind.scene,
  ), unset: scene == '');

  FieldToken _timer(int id, Object? name) =>
      FieldToken(name == '' ? 'nazwij…' : '$name', (block: id, kind: FieldKind.timer), unset: name == '');

  FieldToken _signal(int id, Object? name) =>
      FieldToken(name == '' ? 'wybierz…' : '$name', (block: id, kind: FieldKind.signal), unset: name == '');

  /// Jedno zdarzenie „Kiedy”.
  List<Token> event(EventBlock w) {
    final j = w.json, id = w.id;
    switch (w.kind) {
      case EventKind.input:
        final input = '${j[w.inputKey]}';
        return [
          _place(id, j['device'], input),
          FieldToken(catalog.pressName(j['device'], input, j['press']), (block: id, kind: FieldKind.press)),
        ];
      case EventKind.time:
        return [
          const WordToken('jest godzina'),
          FieldToken('${j['time']}', (block: id, kind: FieldKind.time)),
          FieldToken(daysText(j['days']), (block: id, kind: FieldKind.days)),
        ];
      case EventKind.sun:
        final o = j['offset'] as int? ?? 0, set = j['sun'] == 'sunset';
        return [
          FieldToken(_sunOffset(o), (block: id, kind: FieldKind.offset)),
          FieldToken('${set ? 'zach' : 'wsch'}${o > 0 ? 'odzie' : 'odem'} słońca', (block: id, kind: FieldKind.sun)),
          ..._days(id, j),
        ];
      case EventKind.state:
        return _state(id, j, event: true);
      case EventKind.number:
        if (w.isVar) return _varState(id, j);
        final op = opOf(j)!;
        return [
          _place(id, j['device'], j['point']),
          FieldToken(opSigns[op]!, (block: id, kind: FieldKind.op)),
          FieldToken(catalog.number(j['device'], '${j['point']}', j[op] as num), (block: id, kind: FieldKind.number)),
          ..._held(id, j['for']),
        ];
      case EventKind.scene:
        return [const WordToken('ruszy scena'), _scene(id, j['scene'])];
      case EventKind.timer:
        return [const WordToken('timer'), _timer(id, j['timer']), const WordToken('skończy odliczać')];
      case EventKind.signal:
        final by = senders?.call('${j['event']}', id);
        return [const WordToken('przyjdzie sygnał'), _signal(id, j['event']), if (by != null) NoteToken(by)];
      case EventKind.unknown:
        return const [UnknownToken('nieznane zdarzenie')];
    }
  }

  /// „Kiedy” ze wszystkimi zdarzeniami; w scenie jej nazwa.
  List<Token> hat(RuleDoc doc) => doc.scene ? _sceneHat(doc) : _when(doc);

  List<Token> _sceneHat(RuleDoc doc) => [
    const WordToken('scena'),
    FieldToken(doc.name.isEmpty ? 'nazwij…' : doc.name, (
      block: doc.hat,
      kind: FieldKind.name,
    ), unset: doc.name.isEmpty),
  ];

  List<Token> _when(RuleDoc doc) => [
    const WordToken('kiedy'),
    if (doc.when.isEmpty) const HintToken('wybierz blok „Kiedy”'),
    for (final (i, w) in doc.when.indexed) ...[
      if (i > 0) ...[const BreakToken(), const WordToken('albo')],
      ...event(w),
    ],
    if (doc.restart) ...[
      const BreakToken(),
      const WordToken('gdy już trwa:'),
      FieldToken(restartText, (block: doc.hat, kind: FieldKind.mode)),
    ],
  ];

  List<Token> cond(CondBlock c) {
    final id = c.id;
    switch (c) {
      case JoinCond():
        return [
          SlotToken((owner: id, key: 'a')),
          FieldToken(c.any ? 'lub' : 'i', (block: id, kind: FieldKind.join), flat: true),
          SlotToken((owner: id, key: 'b')),
        ];
      case NotCond():
        return [const WordToken('nie'), SlotToken((owner: id, key: 'a'))];
      case CmpCond():
        return [
          SlotToken((owner: id, key: 'left')),
          FieldToken(opSigns[c.op]!, (block: id, kind: FieldKind.op)),
          SlotToken((owner: id, key: 'right'), number: _right(c)),
          ..._held(id, c.rest['for']),
        ];
      case LeafCond():
        final j = c.json;
        switch (c.kind) {
          case LeafKind.sun:
            return [
              const WordToken('jest'),
              FieldToken(j['sun'] == 'night' ? 'po zmroku' : 'dzień', (block: id, kind: FieldKind.sun)),
            ];
          case LeafKind.window:
            final t = '${j['time']}'.split('-');
            return [
              const WordToken('jest między'),
              FieldToken(t.first, (block: id, kind: FieldKind.timeFrom)),
              const WordToken('a'),
              FieldToken(t.last, (block: id, kind: FieldKind.timeTo)),
              ..._days(id, j),
            ];
          case LeafKind.days:
            return [const WordToken('dzień to'), ..._days(id, j)];
          case LeafKind.state:
            return _state(id, j);
          case LeafKind.unknown:
            return const [WordToken('nieznany warunek')];
        }
    }
  }

  /// Wartość po prawej stronie porównania: z jednostką i słowami tego, co po lewej.
  FieldToken _right(CmpCond c) {
    final left = c.left, v = c.right;
    final (device, point) = left is ValueBlock ? (left.device, left.point) : (null, '');
    return FieldToken(v is num ? catalog.number(device, point, v) : catalog.stateValue(device, point, v), (
      block: c.id,
      kind: v is num ? FieldKind.number : FieldKind.value,
    ), round: true);
  }

  List<Token> value(OvalBlock v) => switch (v) {
    ValueBlock() => [v.isVar ? _variable(v.id, varIdOf(v.point) ?? '') : _place(v.id, v.device, v.point)],
    CalcBlock() => _calc(v),
  };

  List<Token> _calc(CalcBlock c) {
    final id = c.id;
    FieldToken op(String text) => FieldToken(text, (block: id, kind: FieldKind.op), flat: true);
    SlotToken slot(String key, num v, FieldKind kind) =>
        SlotToken((owner: id, key: key), number: FieldToken(numberText(v), (block: id, kind: kind), round: true));
    final a = slot('x', c.first, FieldKind.first), b = slot('y', c.second, FieldKind.second);
    return switch (c.op) {
      'mod' => [op('reszta z'), a, const WordToken('÷'), b],
      'min' => [op('mniejsza z'), a, const WordToken('i'), b],
      'max' => [op('większa z'), a, const WordToken('i'), b],
      'round' => [op('zaokrąglij'), a],
      'abs' => [a, op('bez znaku')],
      _ => [a, op(calcSigns[c.op] ?? '?'), b],
    };
  }

  /// Działanie zwykłym zapisem.
  String _written(CalcBlock c) => calcText(
    c.toJson(),
    number: numberText,
    place: (j) {
      final p = placeOf(j.cast<String, dynamic>());
      return switch (value(ValueBlock('${p.device}', '${p.point}')).single) {
        FieldToken(:final text) => text,
        _ => '?',
      };
    },
  );

  /// Wartość do ustawienia słowami: „21,5 °C”, „AUTO”.
  String setValue(Object? device, SetTarget t) => switch (t.value) {
    final num v => catalog.number(device, t.key, v),
    final v => catalog.stateValue(device, t.key, v),
  };

  static String verb(SetTarget t) => t.toggle ? 'przełącz' : (t.value == true ? 'włącz' : 'wyłącz');

  List<Token> step(StepBlock s) {
    final id = s.id;
    switch (s) {
      case IfStep():
        return [const WordToken('jeżeli'), SlotToken((owner: id, key: 'if')), const WordToken('to')];
      case WaitStep():
        return [
          const WordToken('czekaj, aż'),
          SlotToken((owner: id, key: 'if')),
          ..._held(id, s.held),
          const WordToken('najdłużej'),
          FieldToken(durationText(s.timeout), (block: id, kind: FieldKind.timeout)),
        ];
      case RepeatStep():
        return [
          const WordToken('powtórz'),
          FieldToken('${s.count}', (block: id, kind: FieldKind.count)),
          const WordToken('razy'),
        ];
      case VarStep():
        return _var(s);
      case LeafStep():
        return _leaf(s);
    }
  }

  List<Token> _var(VarStep s) {
    final id = s.id, variable = _variable(id, s.variable), v = s.value;
    final right = (owner: id, key: 'right'), set = (owner: id, key: 'set');
    FieldToken number(FieldKind kind, {bool round = false, String sign = ''}) => FieldToken(
      '$sign${catalog.number(varDevice, varPoint(s.variable), v as num)}',
      (block: id, kind: kind),
      round: round,
    );
    return switch (s.op) {
      VarOp.toggle => [const WordToken('przełącz'), variable],
      VarOp.add => [
        const WordToken('zmień'),
        variable,
        const WordToken('o'),
        if (calc || s.other != null)
          SlotToken(right, number: number(FieldKind.change, round: true, sign: (v as num) > 0 ? '+' : ''))
        else
          number(FieldKind.change, sign: (v as num) > 0 ? '+' : ''),
      ],
      VarOp.set => [
        const WordToken('ustaw'),
        variable,
        const WordToken('na'),
        if (s.asks)
          SlotToken(set)
        else if (s.other != null || v is num)
          SlotToken(right, number: v is num ? number(FieldKind.number, round: true) : null)
        else if (calc)
          SlotToken(
            set,
            number: FieldToken(v == true ? 'tak' : 'nie', (block: id, kind: FieldKind.value), hex: true),
            also: right,
          )
        else
          FieldToken(v == true ? 'tak' : 'nie', (block: id, kind: FieldKind.value)),
      ],
    };
  }

  List<Token> _leaf(LeafStep s) {
    final id = s.id, j = s.json;
    FieldToken field(String text, FieldKind kind) =>
        FieldToken(text.isEmpty ? 'wpisz…' : text, (block: id, kind: kind), unset: text.isEmpty);
    switch (s.kind) {
      case StepKind.set:
        final device = j['device'], t = setTarget(j['set']);
        if (device == '') {
          return [
            if (t != null) field(verb(t), FieldKind.verb),
            FieldToken('wybierz…', (block: id, kind: FieldKind.place), unset: true),
          ];
        }
        if (t == null) {
          final keys = (j['set'] as Map).keys.join(', ');
          return [const WordToken('ustaw'), field(catalog.deviceName(device), FieldKind.place), UnknownToken(keys)];
        }
        final p = catalog.point(device, t.key), place = field(catalog.placeName(device, t.key), FieldKind.place);
        if (p.kind == PointKind.action) return [const WordToken('uruchom'), place];
        if (isSwitchTarget(p, t)) return [field(verb(t), FieldKind.verb), place];
        return [const WordToken('ustaw'), place, const WordToken('na'), field(setValue(device, t), FieldKind.value)];
      case StepKind.bubble:
        final b = (j['set'] as Map)['bubble'] as Map;
        return [
          const WordToken('dymek na'),
          field(catalog.deviceName(j['device']), FieldKind.place),
          field(clockBubbleText(b), FieldKind.bubble),
        ];
      case StepKind.delay:
        return [const WordToken('czekaj'), field(durationText(j['delay'] as num), FieldKind.delay)];
      case StepKind.timerStart:
        return [
          const WordToken('uruchom timer'),
          _timer(id, j['timer']),
          const WordToken('na'),
          field(durationText(j['start'] as num), FieldKind.delay),
        ];
      case StepKind.timerReset:
        return [const WordToken('zresetuj timer'), _timer(id, j['timer'])];
      case StepKind.timerStop:
        return [const WordToken('zatrzymaj timer'), _timer(id, j['timer'])];
      case StepKind.scene:
        return [const WordToken('uruchom scenę'), _scene(id, j['scene'])];
      case StepKind.signal:
        return [const WordToken('wyślij sygnał'), _signal(id, j['event'])];
      case StepKind.notify:
        return [
          const WordToken('wyślij'),
          field(levelNames[j['level']] ?? levelNames['info']!, FieldKind.level),
          field('${j['notify']}', FieldKind.text),
        ];
      case StepKind.log:
        return [const WordToken('zapisz w dzienniku'), field('${j['log']}', FieldKind.text)];
      case StepKind.stop:
        return [WordToken(scene ? 'zakończ scenę' : 'zakończ regułę')];
      case StepKind.unknown:
        return const [WordToken('nieznany blok')];
    }
  }

  /// Zdanie jednym ciągiem (czytnik ekranu, dziennik próby).
  String sentence(RuleDoc doc, Block b) {
    String join(List<Token> t) => t
        .map(
          (x) => switch (x) {
            WordToken(:final text) ||
            FieldToken(:final text) ||
            HintToken(:final text) ||
            UnknownToken(:final text) => text,
            SlotToken(:final ref, :final number) => switch (doc.slotValue(ref)) {
              null => number?.text ?? 'puste miejsce',
              final v => sentence(doc, v),
            },
            NoteToken(:final text) => '($text)',
            BreakToken() => '',
          },
        )
        .where((s) => s.isNotEmpty)
        .join(' ');
    if (b is CalcBlock) return _written(b);
    return join(switch (b) {
      EventBlock() => event(b),
      CondBlock() => cond(b),
      OvalBlock() => value(b),
      StepBlock() => step(b),
    });
  }
}
