// Kształty i układ puzli: obrysy (`Path`), łamanie treści do szerokości, rozmieszczenie z polami dotyku.
// Obliczenia przeniesione z zaakceptowanej makiety (docs/automatyzacje-puzle/konfigurator.html w repo firmware).
// Jednostki: piksele makiety; powiększenie tekstu z ustawień telefonu skaluje cały rysunek.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'block_model.dart';
import 'block_text.dart';

// ------------------------------------------------------------------------------------------------ kolory

enum BlockColor { event, device, time, logic, scene, note, cond, op, variable, unknown }

/// Kolory z makiety, osobno dla jasnego i ciemnego tła.
class BlockPalette {
  const BlockPalette._({
    required this.work,
    required this.dot,
    required this.ink,
    required this.muted,
    required this.selection,
  });

  final Color work;
  final Color dot;
  final Color ink;
  final Color muted;
  final Color selection;

  static const light = BlockPalette._(
    work: Color(0xFFF4EDE5),
    dot: Color(0xFFDDD0C3),
    ink: Color(0xFF241A14),
    muted: Color(0xFF6D5F55),
    selection: Color(0xFF111111),
  );
  static const dark = BlockPalette._(
    work: Color(0xFF231D19),
    dot: Color(0xFF372E27),
    ink: Color(0xFFF3E9E1),
    muted: Color(0xFFB9AA9E),
    selection: Color(0xFFFFFFFF),
  );

  static BlockPalette of(BuildContext context) => Theme.of(context).brightness == Brightness.dark ? dark : light;

  static const darkInk = Color(0xFF241A14);
  static const error = Color(0xFFE0261B);

  static const _fill = {
    BlockColor.event: Color(0xFFBF4C0C),
    BlockColor.device: Color(0xFF2A5DA3),
    BlockColor.time: Color(0xFF6A4A97),
    BlockColor.logic: Color(0xFF2B7453),
    BlockColor.scene: Color(0xFF0D6F79),
    BlockColor.note: Color(0xFFA93350),
    BlockColor.cond: Color(0xFFF0BD4A),
    BlockColor.op: Color(0xFFDD9C2E),
    BlockColor.variable: Color(0xFF7A4A1E),
    BlockColor.unknown: Color(0xFF75706B),
  };

  static Color fill(BlockColor c) => _fill[c]!;

  static Color stroke(BlockColor c) => switch (c) {
    BlockColor.cond => const Color(0xFF8A640D),
    BlockColor.op => const Color(0xFF744A06),
    _ => Color.lerp(fill(c), Colors.black, 0.32)!,
  };

  /// Tekst i ikona na bloku.
  static Color onFill(BlockColor c) => c == BlockColor.cond || c == BlockColor.op ? darkInk : Colors.white;

  static const icons = {
    BlockColor.event: Icons.bolt,
    BlockColor.device: Icons.lightbulb_outline,
    BlockColor.time: Icons.schedule,
    BlockColor.logic: Icons.alt_route,
    BlockColor.cond: Icons.question_mark,
    BlockColor.op: Icons.code,
    BlockColor.variable: Icons.inventory_2_outlined,
    BlockColor.scene: Icons.movie_creation_outlined,
    BlockColor.note: Icons.notifications_none,
    BlockColor.unknown: Icons.extension_outlined,
  };
}

BlockColor stepColor(StepBlock s) => switch (s) {
  IfStep() || RepeatStep() => BlockColor.logic,
  WaitStep() => BlockColor.time,
  VarStep() => BlockColor.variable,
  LeafStep() => switch (s.kind) {
    StepKind.set || StepKind.bubble => BlockColor.device,
    StepKind.delay || StepKind.timerStart || StepKind.timerReset || StepKind.timerStop => BlockColor.time,
    StepKind.scene || StepKind.signal => BlockColor.scene,
    StepKind.notify || StepKind.log => BlockColor.note,
    StepKind.stop => BlockColor.logic,
    StepKind.unknown => BlockColor.unknown,
  },
};

IconData stepIcon(StepBlock s) =>
    s is LeafStep && s.kind == StepKind.signal ? Icons.campaign : BlockPalette.icons[stepColor(s)]!;

// ------------------------------------------------------------------------------------------------ obrysy

/// Odległość środka ząbka od lewej krawędzi, szerokość belki obejmy, wysokości nagłówka, przegrody i stopki.
const _knobX = 25.0, _bar = 14.0, _head = 52.0, _mid = 40.0, _foot = 28.0;

/// Ząbek (zaczep) wystaje pod blok.
const blockTab = 11.0;

void _tab(Path p, double x, double y) => p
  ..lineTo(x + 16, y)
  ..relativeLineTo(-5, 8)
  ..relativeQuadraticBezierTo(-1.5, 3, -5, 3)
  ..relativeLineTo(-12, 0)
  ..relativeQuadraticBezierTo(-3.5, 0, -5, -3)
  ..relativeLineTo(-5, -8);

void _socket(Path p, double x, double y) => p
  ..lineTo(x - 16, y)
  ..relativeLineTo(5, 8)
  ..relativeQuadraticBezierTo(1.5, 3, 5, 3)
  ..relativeLineTo(12, 0)
  ..relativeQuadraticBezierTo(3.5, 0, 5, -3)
  ..relativeLineTo(5, -8);

/// Obrys bloku w punkcie (0, 0). [rows]: `[wysokość]` albo na przemian nagłówek, wnętrze, belka, wnętrze, stopka.
/// [hat] - początek reguły (okrągła góra bez gniazda), [end] - koniec (bez ząbka na dole).
Path blockPath(double w, List<double> rows, {bool hat = false, bool end = false}) {
  const r = 8.0;
  final top = hat ? 22.0 : r;
  final p = Path()
    ..moveTo(0, top)
    ..relativeQuadraticBezierTo(0, -top, top, -top);
  if (!hat) _socket(p, _knobX, 0);
  p
    ..lineTo(w - top, 0)
    ..relativeQuadraticBezierTo(top, 0, top, top);
  var y = 0.0;
  for (var i = 0; i < rows.length; i += 2) {
    y += rows[i];
    p
      ..lineTo(w, y - r)
      ..relativeQuadraticBezierTo(0, r, -r, r);
    if (i == rows.length - 1) {
      if (!end) _tab(p, _knobX, y);
      p
        ..lineTo(r, y)
        ..relativeQuadraticBezierTo(-r, 0, -r, -r)
        ..close();
    } else {
      _tab(p, _bar + _knobX, y);
      p
        ..lineTo(_bar + r, y)
        ..relativeQuadraticBezierTo(-r, 0, -r, r);
      y += rows[i + 1];
      p
        ..lineTo(_bar, y - r)
        ..relativeQuadraticBezierTo(0, r, r, r);
      _socket(p, _bar + _knobX, y);
      p
        ..lineTo(w - r, y)
        ..relativeQuadraticBezierTo(r, 0, r, r);
    }
  }
  return p;
}

/// Warunek: sześciokąt; wyższy ma proste boki, żeby nie rósł na szerokość.
Path hexPath(double w, double h) {
  const d = 12.0;
  final v = math.min(h / 2, 17.0);
  return Path()
    ..moveTo(d, 0)
    ..lineTo(w - d, 0)
    ..lineTo(w, v)
    ..lineTo(w, h - v)
    ..lineTo(w - d, h)
    ..lineTo(d, h)
    ..lineTo(0, h - v)
    ..lineTo(0, v)
    ..close();
}

/// Pomiar: owal.
Path ovalPath(double w, double h) =>
    Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & Size(w, h), Radius.circular(math.min(h / 2, 16))));

// ------------------------------------------------------------------------------------------------ wynik układu

typedef PlacedBody = ({int id, Path path, Rect rect});
typedef PlacedField = ({FieldRef ref, Rect rect});
typedef PlacedSlot = ({SlotRef ref, Rect rect});
typedef PlacedGap = ({GapRef ref, Offset at});

/// Co podświetlić.
class BlockMarks {
  const BlockMarks({this.selected, this.selectedSlot, this.running, this.hotSlot, this.problems = const {}});

  final int? selected;
  final SlotRef? selectedSlot;
  final int? running;

  /// Gniazdo pod przeciąganym warunkiem.
  final SlotRef? hotSlot;

  /// Bloki do poprawienia.
  final Set<int> problems;
}

/// Rozmieszczone bloki: polecenia rysowania i miejsca reagujące na dotyk (w kolejności rysowania).
class BlockScene {
  BlockScene({this.colors = BlockPalette.light, this.marks = const BlockMarks()});

  final BlockPalette colors;
  final BlockMarks marks;
  final _ops = <void Function(Canvas)>[];
  final bodies = <PlacedBody>[];
  final fields = <PlacedField>[];
  final slots = <PlacedSlot>[];
  final gaps = <PlacedGap>[];

  /// Miejsce na kolejny stos („Kolejne „Kiedy””); null = nie ma go na ekranie.
  Rect? addStack;
  double _alpha = 1;

  void paint(Canvas canvas) {
    for (final op in _ops) {
      op(canvas);
    }
  }

  void _path(Path path, {Color? fill, Color? stroke, double width = 1.2, bool dashed = false}) {
    final a = _alpha;
    _ops.add((c) {
      if (fill != null) c.drawPath(path, Paint()..color = fill.withValues(alpha: fill.a * a));
      if (stroke != null) {
        c.drawPath(
          dashed ? _dash(path) : path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = width
            ..strokeJoin = StrokeJoin.round
            ..color = stroke.withValues(alpha: stroke.a * a),
        );
      }
    });
  }

  static Path _dash(Path source) {
    final out = Path();
    for (final m in source.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 10) {
        out.addPath(m.extractPath(d, math.min(d + 6, m.length)), Offset.zero);
      }
    }
    return out;
  }

  void _text(TextPainter t, double x, double middle) {
    final at = Offset(x, middle - t.height / 2), a = _alpha;
    _ops.add((c) {
      if (a == 1) return t.paint(c, at);
      c.saveLayer(at & t.size, Paint()..color = Colors.black.withValues(alpha: a));
      t.paint(c, at);
      c.restore();
    });
  }

  /// Obrys zaznaczenia, próby albo błędu bloku [id]; null = zwykły.
  Color? _outline(int id) => marks.selected == id || marks.running == id
      ? colors.selection
      : (marks.problems.contains(id) ? BlockPalette.error : null);

  /// Najgłębszy blok pod punktem (warunki przed krokami), null = puste tło.
  int? bodyAt(Offset p) => bodies.reversed.where((b) => b.path.contains(p)).firstOrNull?.id;

  /// Pole pod palcem, z marginesem do wygodnego trafienia.
  PlacedField? fieldAt(Offset p) =>
      fields.reversed.where((f) => f.rect.contains(p)).firstOrNull ??
      fields.where((f) => f.rect.inflate(4).contains(p)).firstOrNull;

  PlacedSlot? slotAt(Offset p) => slots.reversed.where((s) => s.rect.contains(p)).firstOrNull;
}

/// Zmierzony kawałek; [place] rysuje go w scenie.
abstract class Lay {
  double get w;
  double get h;

  void place(double x, double y, BlockScene s);
}

// ------------------------------------------------------------------------------------------------ układanie

typedef _Item = ({double x, double w, void Function(double x, double top, double lineH, BlockScene s) draw});

class _Line {
  final items = <_Item>[];
  double w = 0;
  double h = 31;
}

class _Flow {
  _Flow(this.lines);

  final List<_Line> lines;

  double get w => lines.fold(0, (m, l) => math.max(m, l.w));
  double get h => lines.fold(0, (m, l) => m + l.h);

  void place(double x, double y, BlockScene s) {
    for (final l in lines) {
      for (final i in l.items) {
        i.draw(x + i.x, y, l.h, s);
      }
      y += l.h;
    }
  }
}

/// Układ jednej reguły albo pojedynczego klocka na szerokość.
class BlockLayouter {
  BlockLayouter({required this.doc, required this.text, required TextStyle font, this.ghost = const [], this.ghostAt})
    : _font = font.copyWith(fontSize: 15, height: 1.2, letterSpacing: 0, decoration: TextDecoration.none);

  final RuleDoc doc;
  final BlockText text;
  final TextStyle _font;

  /// Podgląd wstawianych kroków.
  final List<StepBlock> ghost;
  final GapRef? ghostAt;

  /// Zawartość podglądu, którego nie ma jeszcze w regule.
  late final RuleDoc? _ghostDoc = ghost.isEmpty ? null : (RuleDoc.empty()..then.addAll(ghost));

  final _cache = <(String, bool, int), TextPainter>{};

  TextPainter _t(String s, {bool bold = false, Color color = Colors.white}) => _cache.putIfAbsent(
    (s, bold, color.toARGB32()),
    () => TextPainter(
      text: TextSpan(
        text: s,
        style: _font.copyWith(color: color, fontWeight: bold ? FontWeight.w600 : FontWeight.w400),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(),
  );

  TextPainter _icon(IconData i, {double size = 20, Color color = Colors.white}) => TextPainter(
    text: TextSpan(
      text: String.fromCharCode(i.codePoint),
      style: TextStyle(fontFamily: i.fontFamily, package: i.fontPackage, fontSize: size, color: color, height: 1),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  static const _gap = 5.0;

  /// Dłuższy dopisek łamie się, zamiast rozpychać blok.
  static const _noteWidth = 260.0;

  _Flow _flow(List<Token> tokens, double max, {required Color ink, int depth = 0}) {
    final lines = <_Line>[_Line()];
    void newLine() => lines.add(_Line());
    void put(double w, void Function(double, double, double, BlockScene) draw, {double? h}) {
      var l = lines.last;
      if (l.w > 0 && l.w + _gap + w > max) {
        newLine();
        l = lines.last;
      }
      final x = l.w > 0 ? l.w + _gap : 0.0;
      l.items.add((x: x, w: w, draw: draw));
      l.w = x + w;
      if (h != null) l.h = math.max(l.h, h + 5);
    }

    for (final t in tokens) {
      switch (t) {
        case WordToken():
          for (final word in t.text.split(' ')) {
            final p = _t(word, color: ink);
            put(p.width, (x, top, lineH, s) => s._text(p, x, top + lineH / 2));
          }
        case FieldToken():
          final f = _field(t, max);
          put(f.w, (x, top, lineH, s) => f.place(x, top + (lineH - f.h) / 2, s), h: f.h > 26 ? f.h : null);
        case SlotToken():
          final f = _slot(t.ref, max, depth, t.number, also: t.also);
          put(f.w, (x, top, lineH, s) => f.place(x, top + (lineH - f.h) / 2, s), h: f.h);
        case HintToken() || UnknownToken():
          final hint = t is HintToken;
          if (hint && lines.last.items.isNotEmpty) newLine();
          final p = _t(_fit(hint ? t.text : (t as UnknownToken).text, max - 24, bold: false), color: Colors.white);
          put(p.width + 24, (x, top, lineH, s) {
            final box = Path()
              ..addRRect(
                RRect.fromRectAndRadius(Rect.fromLTWH(x, top + 2, p.width + 24, lineH - 4), const Radius.circular(13)),
              );
            hint
                ? s._path(box, fill: const Color(0x22000000), stroke: const Color(0xBBFFFFFF), dashed: true)
                : s._path(box, fill: BlockPalette.fill(BlockColor.unknown), stroke: const Color(0x55000000));
            s._text(p, x + 12, top + lineH / 2);
          });
        case NoteToken():
          if (lines.last.items.isNotEmpty) newLine();
          final p = TextPainter(
            text: TextSpan(
              text: t.text,
              style: _font.copyWith(fontSize: 13, color: Colors.white),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 2,
            ellipsis: '…',
            textWidthBasis: TextWidthBasis.longestLine,
          )..layout(maxWidth: math.min(max, _noteWidth));
          lines.last
            ..items.add((x: 0, w: p.width, draw: (x, top, lineH, s) => s._text(p, x, top + lineH / 2)))
            ..w = p.width
            ..h = p.height + 4;
          newLine();
        case BreakToken():
          if (lines.last.items.isNotEmpty) newLine();
      }
    }
    if (lines.length > 1 && lines.last.items.isEmpty) lines.removeLast();
    return _Flow(lines);
  }

  /// Tekst przycięty z wielokropkiem do [max].
  String _fit(String s, double max, {bool bold = true}) {
    if (_t(s, bold: bold, color: BlockPalette.darkInk).width <= max) return s;
    final chars = s.characters.toList();
    var lo = 1, hi = chars.length;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      final fits = _t('${chars.take(mid).join()}…', bold: bold, color: BlockPalette.darkInk).width <= max;
      fits ? lo = mid : hi = mid - 1;
    }
    return '${chars.take(lo).join().trimRight()}…';
  }

  Lay _field(FieldToken t, double max) {
    final arrow = t.flat || t.round ? 0.0 : 13.0, side = t.hex ? 6.0 : 0.0;
    final p = _t(
      _fit(t.text, max - 18 - arrow - side * 2),
      bold: true,
      color: t.unset ? BlockPalette.error : BlockPalette.darkInk,
    );
    final w = math.max(t.round ? 40.0 : 30.0, p.width + (t.round ? 22 : 18 + arrow)) + side * 2;
    final h = t.round || t.hex ? 28.0 : 26.0;
    return _Box(w, h, (x, y, s) {
      final rect = Rect.fromLTWH(x, y, w, h);
      s._path(
        t.hex
            ? hexPath(w, h).shift(rect.topLeft)
            : (Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(t.round ? 14 : 8)))),
        fill: t.flat ? const Color(0x55FFFFFF) : Colors.white,
        stroke: t.flat ? const Color(0x55000000) : const Color(0x33000000),
        width: 1,
      );
      s._text(p, t.round || t.flat ? x + (w - p.width) / 2 : x + 9 + side, y + h / 2);
      if (arrow > 0) {
        s._path(
          Path()
            ..moveTo(rect.right - 15 - side, y + h / 2 - 2)
            ..relativeLineTo(4, 4)
            ..relativeLineTo(4, -4),
          stroke: BlockPalette.darkInk,
          width: 1.8,
        );
      }
      s.fields.add((ref: t.ref, rect: rect));
    });
  }

  /// Gniazdo: włożony blok albo puste miejsce w kształcie tego, co tu pasuje; [also] - drugie gniazdo w tym miejscu.
  Lay _slot(SlotRef ref, double max, int depth, FieldToken? number, {SlotRef? also}) {
    final v = doc.slotValue(ref) ?? _ghostDoc?.slotValue(ref), value = RuleDoc.isValueSlot(ref);
    final Lay inner = switch (v) {
      final CondBlock c => cond(c, max, depth: depth),
      final OvalBlock o => _oval(o, max, depth: depth + 1),
      _ when number != null => _field(number, max),
      _ => _Box(value ? 50 : 64, 32, (x, y, s) {
        final hot = s.marks.hotSlot == ref, sel = s.marks.selectedSlot == ref;
        s._path(
          (value ? ovalPath(50, 32) : hexPath(64, 32)).shift(Offset(x, y)),
          fill: hot ? const Color(0x99FFFFFF) : const Color(0x55000000),
          stroke: hot || sel ? s.colors.selection : const Color(0x44000000),
          width: hot || sel ? 3 : 1.2,
        );
      }),
    };
    return _Box(inner.w, inner.h, (x, y, s) {
      inner.place(x, y, s);
      final rect = Rect.fromLTWH(x, y, inner.w, inner.h), hot = s.marks.hotSlot;
      s.slots.addAll([(ref: ref, rect: rect), if (also != null) (ref: also, rect: rect)]);
      if ((v != null || number != null) && hot != null && (hot == ref || hot == also)) {
        s._path(
          (value ? ovalPath(inner.w, inner.h) : hexPath(inner.w, inner.h)).shift(Offset(x, y)),
          stroke: s.colors.selection,
          width: 4,
        );
      }
    });
  }

  Lay _shape(int id, Path path, Lay inner, BlockColor color, {bool odd = false}) => _Box(inner.w, inner.h, (x, y, s) {
    final at = path.shift(Offset(x, y)), mark = s._outline(id);
    final fill = BlockPalette.fill(color);
    s
      .._path(
        at,
        fill: odd ? Color.lerp(fill, Colors.white, 0.3) : fill,
        stroke: mark ?? BlockPalette.stroke(color),
        width: mark == null ? 1.2 : 3,
      )
      ..bodies.add((id: id, path: at, rect: Rect.fromLTWH(x, y, inner.w, inner.h)));
    inner.place(x, y, s);
  });

  /// Warunek; [depth] - poziom zagnieżdżenia operatorów (na przemian jaśniejszy i ciemniejszy odcień).
  Lay cond(CondBlock c, double max, {int depth = 0}) {
    const pad = 12.0;
    final op = c is! LeafCond;
    final unknown = c is LeafCond && c.kind == LeafKind.unknown, variable = c is LeafCond && c.isVar;
    final f = _flow(
      text.cond(c),
      math.max(max, op ? 190 : 140) - pad * 2,
      ink: unknown || variable ? Colors.white : BlockPalette.darkInk,
      depth: c is JoinCond || c is NotCond ? depth + 1 : depth,
    );
    final w = f.w + pad * 2, h = f.h + 3;
    return _shape(
      c.id,
      hexPath(w, h),
      _Box(w, h, (x, y, s) => f.place(x + pad, y + 1.5, s)),
      unknown
          ? BlockColor.unknown
          : variable
          ? BlockColor.variable
          : (op ? BlockColor.op : BlockColor.cond),
      odd: op && depth.isOdd,
    );
  }

  Lay _oval(OvalBlock v, double max, {int depth = 0}) {
    final calc = v is CalcBlock;
    // Szerszy brzeg działania, żeby dało się chwycić je obok owalu w środku.
    final pad = calc ? 9.0 : 5.0;
    final f = _flow(
      text.value(v),
      math.max(max, calc ? 120 : 100) - pad * 2,
      ink: BlockPalette.darkInk,
      depth: calc ? depth : 0,
    );
    final w = f.w + pad * 2, h = f.h + (calc ? 3 : 1);
    return _shape(
      v.id,
      ovalPath(w, h),
      _Box(w, h, (x, y, s) => f.place(x + pad, y + (calc ? 1.5 : 0.5), s)),
      switch (v) {
        CalcBlock() => BlockColor.op,
        ValueBlock() => v.isVar ? BlockColor.variable : BlockColor.cond,
      },
      odd: calc && depth.isOdd,
    );
  }

  /// Treść nagłówka z ikoną: lewy margines na ikonę i odstęp z prawej.
  static const _left = 44.0, _side = 56.0;

  Lay step(StepBlock b, double max, {bool preview = false}) {
    final color = stepColor(b), icon = _icon(stepIcon(b));
    final f = _flow(text.step(b), max - _side, ink: Colors.white);
    final head = math.max(_head, f.h + 13);
    final inner = [for (final l in b.lists) _list(l.steps, (owner: b.id, key: l.key), max - _bar)];
    final rows = [
      head,
      for (final (i, l) in inner.indexed) ...[l.h, i < inner.length - 1 ? _mid : _foot],
    ];
    final own = math.max(f.w + _side, inner.isNotEmpty ? 190.0 : 128.0);
    final w = inner.fold(own, (m, l) => math.max(m, l.w + _bar)), h = rows.fold(0.0, (a, x) => a + x);
    final path = blockPath(own, rows, end: b is LeafStep && b.kind == StepKind.stop);
    return _Box(w, h, (x, y, s) {
      final before = s._alpha;
      // Pominięty: blady i z przerywanym brzegiem, razem ze środkiem.
      if (preview || b.skipped) s._alpha = 0.42;
      final at = path.shift(Offset(x, y)), mark = preview ? null : s._outline(b.id);
      s._path(
        at,
        fill: BlockPalette.fill(color),
        stroke: mark ?? BlockPalette.stroke(color),
        width: mark == null ? (b.skipped ? 1.6 : 1.2) : 3,
        dashed: b.skipped,
      );
      if (!preview) s.bodies.add((id: b.id, path: at, rect: Rect.fromLTWH(x, y, own, h)));
      s._text(icon, x + 12, y + 35);
      f.place(x + _left, y + (head - f.h) / 2, s);
      var top = y + head;
      for (final (i, l) in inner.indexed) {
        l.place(x + _bar, top, s);
        top += l.h;
        if (i < inner.length - 1) {
          s._text(_t('w przeciwnym razie'), x + _bar + _left, top + _mid / 2 + 1);
          top += _mid;
        }
      }
      s._alpha = before;
    });
  }

  Lay _list(List<StepBlock> list, ListRef ref, double max) {
    final at = ghostAt?.list == ref ? ghostAt!.index : -1;
    final items = [
      for (final (i, b) in list.indexed) ...[
        if (i == at)
          for (final g in ghost) (lay: step(g, max, preview: true), gap: null as int?),
        (lay: step(b, max), gap: i as int?),
      ],
      if (at == list.length)
        for (final g in ghost) (lay: step(g, max, preview: true), gap: null as int?),
    ];
    final hint = _t(ref.key == 'else' ? 'nic nie rób' : 'puste', color: BlockPalette.light.muted);
    final hintW = hint.width + 58;
    return _Box(
      items.isEmpty ? (isHat(ref.owner) ? 0 : hintW) : items.fold(0, (m, i) => math.max(m, i.lay.w)),
      items.isEmpty ? (isHat(ref.owner) ? 0 : _head) : items.fold(0, (m, i) => m + i.lay.h),
      (x, y, s) {
        if (items.isEmpty && !isHat(ref.owner)) {
          final muted = s.colors.muted;
          s._path(
            blockPath(hintW, const [_head]).shift(Offset(x, y)),
            fill: muted.withValues(alpha: 0.12),
            stroke: muted,
            width: 1.4,
            dashed: true,
          );
          s._text(_t(ref.key == 'else' ? 'nic nie rób' : 'puste', color: muted), x + _left, y + 27);
        }
        for (final i in items) {
          if (i.gap != null) s.gaps.add((ref: (list: ref, index: i.gap!), at: Offset(x, y)));
          i.lay.place(x, y, s);
          y += i.lay.h;
        }
        s.gaps.add((ref: (list: ref, index: list.length), at: Offset(x, y)));
      },
    );
  }

  /// „Kiedy”; [events] tylko dla klocka z półki.
  Lay hat(double max) {
    final f = _flow(text.hat(doc), max - 58, ink: Colors.white);
    final h = math.max(_head, f.h + 16), w = math.max(170.0, f.w + 58);
    final path = blockPath(w, [h], hat: true), color = doc.scene ? BlockColor.scene : BlockColor.event;
    final icon = _icon(BlockPalette.icons[color]!);
    return _Box(w, h, (x, y, s) {
      final at = path.shift(Offset(x, y));
      final ids = {doc.hat, for (final e in doc.when) e.id};
      final mark = [for (final id in ids) s._outline(id)].nonNulls.firstOrNull;
      s
        .._path(
          at,
          fill: BlockPalette.fill(color),
          stroke: mark ?? BlockPalette.stroke(color),
          width: mark == null ? 1.2 : 3,
        )
        ..bodies.add((id: doc.hat, path: at, rect: Rect.fromLTWH(x, y, w, h)))
        .._text(icon, x + 12, y + 26);
      f.place(x + _left, y + (h - f.h) / 2, s);
    });
  }

  /// Cała reguła: „Kiedy” i kroki pod nim.
  Lay rule(double max) {
    final top = hat(max), body = _list(doc.then, doc.mainRef, max);
    return _Box(math.max(top.w, body.w), top.h + body.h + blockTab, (x, y, s) {
      top.place(x, y, s);
      body.place(x, y + top.h, s);
    });
  }

  /// Bloki odłożone na bok: przygaszone, z podpisem [label] nad nimi.
  Lay aside(double max, {String? label}) {
    final Lay body = switch (doc.piece) {
      null => _list(doc.then, doc.mainRef, max),
      final OvalBlock v => _oval(v, max),
      _ => _slot(doc.pieceSlot, max, 0, null),
    };
    final tab = doc.piece == null ? blockTab : 0.0, top = label == null ? 0.0 : asideLabel;
    return _Box(math.max(body.w, label == null ? 0 : _t(label).width), top + body.h + tab, (x, y, s) {
      if (label != null) s._text(_t(label, color: s.colors.muted), x, y + top / 2 - 2);
      final before = s._alpha;
      s._alpha = 0.5;
      body.place(x, y + top, s);
      s._alpha = before;
    });
  }

  /// Nagłówek części „Na boku” pod stosami; [hot] - podniesiony blok trafi właśnie tu.
  Lay asideHead({required bool drop, bool hot = false}) {
    final words = drop ? 'upuść tutaj: odłożysz na bok' : 'Na boku (nie działają)';
    final t = _t(words), w = t.width + 24, h = drop ? 46.0 : 24.0;
    return _Box(w, h, (x, y, s) {
      final color = hot ? s.colors.selection : s.colors.muted;
      if (drop) {
        s._path(
          Path()..addRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), const Radius.circular(8))),
          fill: color.withValues(alpha: 0.1),
          stroke: color,
          width: hot ? 3 : 1.4,
          dashed: !hot,
        );
      }
      s._text(_t(words, color: color), drop ? x + 12 : x, y + h / 2);
    });
  }

  /// Przerywany zarys kolejnego „Kiedy”; [hot] - podniesione zdarzenie trafi właśnie tu.
  Lay nextStack({bool hot = false}) {
    const h = 46.0;
    final words = hot ? 'upuść: osobne „Kiedy”' : 'dodaj kolejne „Kiedy”';
    final w = math.max(_t(words).width, _t('dodaj kolejne „Kiedy”').width) + 58;
    return _Box(w, h, (x, y, s) {
      final color = hot ? s.colors.selection : s.colors.muted;
      s
        .._path(
          blockPath(w, const [h], hat: true).shift(Offset(x, y)),
          fill: color.withValues(alpha: 0.1),
          stroke: color,
          width: hot ? 3 : 1.4,
          dashed: !hot,
        )
        .._text(_t('+', bold: true, color: color), x + 18, y + h / 2 + 1)
        .._text(_t(words, color: color), x + _left, y + h / 2 + 1)
        ..addStack = Rect.fromLTWH(x, y, w, h);
    });
  }

  /// Pojedynczy klocek (półka, przeciąganie).
  Lay piece(Block b, double max) => switch (b) {
    EventBlock() => hat(max),
    CondBlock() => cond(b, max),
    OvalBlock() => _oval(b, max),
    StepBlock() => step(b, max),
  };
}

class _Box implements Lay {
  _Box(this.w, this.h, this._place);

  @override
  final double w;
  @override
  final double h;
  final void Function(double x, double y, BlockScene s) _place;

  @override
  void place(double x, double y, BlockScene s) => _place(x, y, s);
}

/// Klocek z półki albo pod palcem, bez obsługi dotyku. Zwraca układ i dokument, w którym klocek „mieszka”.
class BlockPiecePainter extends CustomPainter {
  BlockPiecePainter(this.lay, {required this.colors, this.scale = 1, this.lifted = false});

  final Lay lay;

  /// Podniesiony: z cieniem.
  final bool lifted;
  final BlockPalette colors;
  final double scale;

  Size get size => Size((lay.w + 4) * scale, (lay.h + blockTab + 4) * scale);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(scale);
    final scene = BlockScene(colors: colors);
    lay.place(2, 2, scene);
    if (lifted) canvas.drawShadow(scene.bodies.first.path.shift(const Offset(0, 4)), Colors.black, 7, true);
    scene.paint(canvas);
  }

  @override
  bool shouldRepaint(BlockPiecePainter old) => old.lay != lay || old.colors != colors || old.scale != scale;
}

/// Odstęp między stosami (z miejscem na ząbek).
const stackGap = 30.0;

/// Wysokość podpisu nad blokami odłożonymi na bok.
const asideLabel = 22.0;

/// Najbliższe wolne miejsce dla [want]: w prawo, dopóki mieści się przed [right], a potem w dół.
Rect freeSpot(Rect want, List<Rect> taken, {required double right}) {
  var r = want;
  while (true) {
    final hit = taken.where((t) => t.inflate(10).overlaps(r)).firstOrNull;
    if (hit == null) return r;
    final x = hit.right + 12;
    r = (x + r.width <= right ? Offset(x, r.top) : Offset(want.left, hit.bottom + 12)) & r.size;
  }
}

/// Układ klocka [b] spoza reguły (półka, przeciąganie) z krokami [more] pod nim: slot i zdarzenia szukane są w nim
/// samym.
Lay layoutPiece(Block b, BlockText text, TextStyle font, double max, {List<StepBlock> more = const []}) {
  final doc = RuleDoc.empty();
  switch (b) {
    case StepBlock() when more.isNotEmpty:
      doc.then.addAll([b, ...more]);
      final l = BlockLayouter(doc: doc, text: text, font: font);
      return l._list(doc.then, doc.mainRef, max);
    case EventBlock():
      doc.when.add(b);
    case StepBlock():
      doc.then.add(b);
    case CondBlock():
      doc.then.add(IfStep(b, []));
    case OvalBlock():
      doc.piece = b;
  }
  return BlockLayouter(doc: doc, text: text, font: font).piece(b, max);
}
