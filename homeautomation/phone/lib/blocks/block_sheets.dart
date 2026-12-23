// Wybór wartości w puzlach: arkusz od dołu na telefonie, okno na komputerze.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/describe.dart';
import '../ui/widgets.dart' show showTextInputDialog;
import 'block_catalog.dart';

/// Od tej szerokości półka stoi z lewej, a wybór wartości otwiera się w oknie.
const blockWideWidth = 840.0;

bool _wide(BuildContext context) => MediaQuery.sizeOf(context).width >= blockWideWidth;

Future<T?> _sheet<T>(BuildContext context, String title, Widget Function(BuildContext) body) {
  Widget content(BuildContext ctx) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
        child: Text(title, style: Theme.of(ctx).textTheme.titleLarge),
      ),
      Flexible(child: body(ctx)),
      const SizedBox(height: 12),
    ],
  );
  return _wide(context)
      ? showDialog<T>(
          context: context,
          builder: (ctx) => Dialog(
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 440, maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
              child: content(ctx),
            ),
          ),
        )
      : showModalBottomSheet<T>(
          context: context,
          isScrollControlled: true,
          clipBehavior: Clip.antiAlias,
          builder: (ctx) => Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.78),
              child: SafeArea(top: false, child: content(ctx)),
            ),
          ),
        );
}

typedef SheetOption<T> = ({T value, String label, String? note});

/// Wybór jednej z kilku pozycji.
Future<T?> pickOption<T>(BuildContext context, String title, List<SheetOption<T>> options, {T? selected}) => _sheet<T>(
  context,
  title,
  (ctx) => ListView(
    shrinkWrap: true,
    children: [
      for (final o in options) _tile(ctx, o.label, o.note, o.value == selected, () => Navigator.pop(ctx, o.value)),
    ],
  ),
);

Widget _tile(BuildContext context, String label, String? note, bool selected, VoidCallback onTap) => ListTile(
  selected: selected,
  title: Text(label),
  subtitle: note == null ? null : Text(note),
  trailing: selected ? const Icon(Icons.check) : null,
  onTap: onTap,
);

/// Wybór punktu urządzenia; przy dłuższej liście z szukaniem.
Future<CatalogPoint?> pickPlace(
  BuildContext context,
  String title,
  BlockCatalog catalog,
  List<CatalogPoint> points, {
  String? device,
  String? point,
  String empty = 'Nie ma tu jeszcze niczego do wyboru.',
}) {
  var query = '';
  return _sheet<CatalogPoint>(
    context,
    title,
    (_) => StatefulBuilder(
      builder: (ctx, setState) {
        final words = query.toLowerCase().split(' ').where((w) => w.isNotEmpty);
        bool matches(CatalogPoint p) {
          final all = '${catalog.placeName(p.device.id, p.point.key)} ${p.device.name} ${p.point.name}'.toLowerCase();
          return words.every(all.contains);
        }

        final shown = points.where(matches).toList();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (points.length > 10)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  key: const Key('blockSearch'),
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Szukaj'),
                  onChanged: (v) => setState(() => query = v),
                ),
              ),
            if (shown.isEmpty)
              Padding(padding: const EdgeInsets.all(20), child: Text(points.isEmpty ? empty : 'Nic nie pasuje.')),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: shown.length,
                itemBuilder: (_, i) {
                  final p = shown[i], name = catalog.placeName(p.device.id, p.point.key);
                  return _tile(
                    ctx,
                    name,
                    [p.device.name, if (p.device.typeLabel.isNotEmpty) p.device.typeLabel].join(' · '),
                    p.device.id == device && p.point.key == point,
                    () => Navigator.pop(ctx, p),
                  );
                },
              ),
            ),
          ],
        );
      },
    ),
  );
}

Widget _stepper(BuildContext context, String text, {VoidCallback? less, VoidCallback? more, VoidCallback? type}) =>
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton.outlined(
            key: const Key('blockLess'),
            tooltip: 'Mniej',
            iconSize: 28,
            onPressed: less,
            icon: const Icon(Icons.remove),
          ),
          Flexible(
            child: TextButton(
              key: const Key('blockType'),
              onPressed: type,
              child: Text(text, style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
            ),
          ),
          IconButton.outlined(
            key: const Key('blockMore'),
            tooltip: 'Więcej',
            iconSize: 28,
            onPressed: more,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    );

Widget _done(VoidCallback onPressed) => Padding(
  padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
  child: FilledButton(key: const Key('blockDone'), onPressed: onPressed, child: const Text('Gotowe')),
);

num? _parse(String? s) {
  final v = num.tryParse((s ?? '').trim().replaceAll(',', '.').replaceAll('−', '-'));
  return v != null && v.isFinite ? (v == v.roundToDouble() ? v.round() : v) : null;
}

/// Liczba: − / + co krok punktu albo wpisana po dotknięciu; [onOther] - „wybierz pomiar zamiast liczby”.
Future<num?> pickNumber(
  BuildContext context,
  String title,
  num value, {
  String Function(num)? format,
  double? min,
  double? max,
  double step = 1,
  bool whole = false,
  VoidCallback? onOther,
}) {
  var v = value;
  num clamp(num x) {
    final r = snapToStep(x.toDouble(), whole ? 1 : 0.001).clamp(min ?? -1e9, max ?? 1e9);
    return r == r.roundToDouble() ? r.round() : r;
  }

  return _sheet<num>(
    context,
    title,
    (_) => StatefulBuilder(
      builder: (ctx, setState) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _stepper(
              ctx,
              (format ?? numberText)(v),
              less: min != null && v <= min ? null : () => setState(() => v = clamp(v - step)),
              more: max != null && v >= max ? null : () => setState(() => v = clamp(v + step)),
              type: () async {
                final t = _parse(await showTextInputDialog(ctx, title: title, initial: numberText(v), maxLength: 9));
                if (t != null && ctx.mounted) setState(() => v = clamp(t));
              },
            ),
            const Text('Dotknij liczby, żeby ją wpisać.', textAlign: TextAlign.center),
            if (onOther != null)
              TextButton(
                key: const Key('blockOther'),
                onPressed: () {
                  Navigator.pop(ctx);
                  onOther();
                },
                child: const Text('Porównaj z innym pomiarem…'),
              ),
            _done(() => Navigator.pop(ctx, v)),
          ],
        ),
      ),
    ),
  );
}

const _durations = [1, 10, 30, 60, 120, 300, 600, 1800, 3600, 7200];

/// Czas w sekundach; [none] - podpis pozycji „bez czekania” (wynik 0).
Future<num?> pickDuration(BuildContext context, String title, num value, {String? none, bool whole = false}) {
  var v = value;
  num step() => v >= 7200 ? 1800 : (v >= 60 ? 60 : 1);
  return _sheet<num>(
    context,
    title,
    (_) => StatefulBuilder(
      builder: (ctx, setState) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _stepper(
            ctx,
            v == 0 ? none ?? durationText(0) : durationText(v),
            less: v <= 1 ? null : () => setState(() => v = math.max(1, v - (v == 60 ? 1 : step()))),
            more: v >= 86400 ? null : () => setState(() => v = math.min(86400, v + step())),
            type: () async {
              final t = _parse(
                await showTextInputDialog(ctx, title: 'Ile sekund (do 86400)', initial: numberText(v), maxLength: 7),
              );
              if (t != null && t > 0 && ctx.mounted) {
                setState(() => v = math.min(86400, whole ? math.max(1, t.round()) : t));
              }
            },
          ),
          _done(() => Navigator.pop(ctx, v)),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                if (none != null) _tile(ctx, none, null, value == 0, () => Navigator.pop(ctx, 0)),
                for (final s in _durations) _tile(ctx, durationText(s), null, s == value, () => Navigator.pop(ctx, s)),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Tekst z podpowiedziami.
Future<String?> pickText(
  BuildContext context,
  String title,
  String value, {
  int maxLength = 80,
  Iterable<String> hints = const [],
  String? Function(String)? error,
}) => _sheet<String>(context, title, (_) => _TextForm(value: value, maxLength: maxLength, hints: hints, error: error));

class _TextForm extends StatefulWidget {
  const _TextForm({required this.value, required this.maxLength, required this.hints, this.error});

  final String value;
  final int maxLength;
  final Iterable<String> hints;
  final String? Function(String)? error;

  @override
  State<_TextForm> createState() => _TextFormState();
}

class _TextFormState extends State<_TextForm> {
  late final _text = TextEditingController(text: widget.value)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.value.length);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done(String t) => Navigator.pop(context, t.trim());

  @override
  Widget build(BuildContext context) {
    final t = _text.text.trim();
    final error = t.isEmpty ? null : widget.error?.call(t);
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('blockText'),
            controller: _text,
            autofocus: true,
            maxLength: widget.maxLength,
            decoration: InputDecoration(errorText: error),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (t.isNotEmpty && error == null) _done(t);
            },
          ),
          if (widget.hints.isNotEmpty)
            Wrap(
              spacing: 6,
              children: [for (final h in widget.hints) ActionChip(label: Text(h), onPressed: () => _done(h))],
            ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('blockDone'),
            onPressed: t.isEmpty || error != null ? null : () => _done(t),
            child: const Text('Gotowe'),
          ),
        ],
      ),
    );
  }
}

/// Dni tygodnia (1 = poniedziałek); wszystkie = codziennie.
Future<List<int>?> pickDays(BuildContext context, Object? value) {
  final days = {
    for (final d in (value is List ? value : const [1, 2, 3, 4, 5, 6, 7]))
      if (d is int) d,
  };
  const names = ['pn', 'wt', 'śr', 'cz', 'pt', 'so', 'nd'];
  return _sheet<List<int>>(
    context,
    'Dni',
    (_) => StatefulBuilder(
      builder: (ctx, setState) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (var d = 1; d <= 7; d++)
                  FilterChip(
                    key: Key('day-$d'),
                    label: Text(names[d - 1]),
                    selected: days.contains(d),
                    onSelected: (on) => setState(() => on ? days.add(d) : days.remove(d)),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (final (name, set) in const [
                  ('codziennie', [1, 2, 3, 4, 5, 6, 7]),
                  ('pn-pt', [1, 2, 3, 4, 5]),
                  ('weekend', [6, 7]),
                ])
                  ActionChip(label: Text(name), onPressed: () => Navigator.pop(ctx, set)),
              ],
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('blockDone'),
              onPressed: days.isEmpty ? null : () => Navigator.pop(ctx, days.toList()..sort()),
              child: const Text('Gotowe'),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<String?> pickTime(BuildContext context, String title, String value) async {
  final p = value.split(':');
  final t = await showTimePicker(
    context: context,
    helpText: title,
    initialTime: TimeOfDay(hour: int.parse(p[0]) % 24, minute: int.parse(p[1])),
  );
  String two(int x) => x.toString().padLeft(2, '0');
  return t == null ? null : '${two(t.hour)}:${two(t.minute)}';
}

const _offsets = [-120, -60, -30, -15, 0, 15, 30, 60, 120];

/// Minuty względem wschodu / zachodu (minus = wcześniej).
Future<int?> pickSunOffset(BuildContext context, int value) async {
  String name(num o) => o == 0 ? 'dokładnie wtedy' : '${durationText(o.abs() * 60)} ${o < 0 ? 'wcześniej' : 'później'}';
  final v = await pickOption<int>(context, 'Przesunięcie', [
    for (final o in ({..._offsets, value}.toList()..sort())) (value: o, label: name(o), note: null),
    (value: _otherOffset, label: 'inna liczba minut…', note: null),
  ], selected: value);
  if (v != _otherOffset || !context.mounted) return v;
  final n = await pickNumber(context, 'Przesunięcie', value, format: name, min: -720, max: 720, step: 5);
  return n?.round();
}

const _otherOffset = 100000;
