import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../controllers/device_hub.dart';
import '../controllers/thermostat_controller.dart';
import '../data/history.dart';
import '../data/hub_api.dart';
import '../data/hub_vars.dart';
import '../data/hub_weather.dart';
import '../models/dashboard.dart';
import '../models/describe.dart';
import '../models/device_type.dart';
import '../models/home.dart';
import '../models/hub.dart';
import '../models/hub_var.dart';
import '../models/hub_weather.dart';
import '../models/json_utils.dart';
import '../models/light.dart';
import '../models/output_schedule.dart' show dayShort;
import '../models/scene.dart';
import '../models/room.dart';
import '../models/schedule.dart';
import '../data/device_icons.dart';
import 'app_icons.dart';
import 'device_tiles.dart';
import 'format.dart';
import 'generic_device_screen.dart' show canSet;
import 'output_timer.dart';
import 'point_controls.dart';
import 'thermostat_sheet.dart';
import 'widgets.dart' show DayTimeline;
import 'tile_charts.dart';

/// Historia pola urządzenia do wykresu ([hours] wstecz); null = bez chmury (wykresy niedostępne).
typedef HistorySource = Future<List<HistoryPoint>> Function(String deviceId, String field, {int hours});

/// Wysokość jednego wiersza dawnej siatki 2 kolumn.
const dashRowHeight = 128.0;
const dashGap = 8.0;

/// Wysokość wiersza siatki 4 kolumn (pkt 13.1).
const dashRow4 = 64.0;

/// Wymiary kafelka w pikselach przy szerokości siatki [width].
Size dashTileSize(DashWidget w, int grid, double width) {
  if (grid == 4) {
    final col = (width - 3 * dashGap) / 4;
    return Size(w.gridW * col + (w.gridW - 1) * dashGap, w.gridH * dashRow4 + (w.gridH - 1) * dashGap);
  }
  final col = (width - dashGap) / 2;
  return Size(w.size.columns == 2 ? width : col, w.size.rows * dashRowHeight + (w.size.rows - 1) * dashGap);
}

/// Siatka pulpitu. [grid] 2: dawna (2 kolumny, `1x1`/`2x1`/`2x2`); 4: kolumny 1-4 × wiersze 64 px (`w`, `h`),
/// kafelki układane po kolei w pierwszym wolnym miejscu, w którym się mieszczą (mniejsze wypełniają luki).
class DashGrid extends StatefulWidget {
  const DashGrid({
    super.key,
    required this.widgets,
    required this.builder,
    this.grid = 2,
    this.lookup,
    this.onArrange,
  });

  final List<DashWidget> widgets;
  final Widget Function(DashWidget w) builder;
  final int grid;

  /// Edycja siatki 4 (gdy podane): przeciągany kafelek (z tej sekcji albo z innej - [lookup] po id) pokazuje,
  /// gdzie stanie, a pozostałe rozsuwają się na żywo ([arrangeGrid4]). Wolne pola widać, z zapasowym wierszem.
  final DashWidget? Function(String id)? lookup;

  /// Upuszczono kafelek [id]: nowy układ całej sekcji (id → wiersz, kolumna).
  final void Function(String id, Map<String, (int, int)> at)? onArrange;

  @override
  State<DashGrid> createState() => _DashGridState();
}

class _DashGridState extends State<DashGrid> {
  final _box = GlobalKey();

  /// Kafelek przeciągany nad tą siatką i podgląd układu z nim.
  DashWidget? _moving;
  Map<String, (int, int)>? _preview;

  void _move(DragTargetDetails<String> d, double col) {
    final w = widget.lookup!(d.data);
    final box = _box.currentContext?.findRenderObject() as RenderBox?;
    if (w == null || box == null) return;
    // Lewy górny róg przeciąganego kafelka → najbliższe pole siatki.
    final p = box.globalToLocal(d.offset);
    final others = [
      for (final x in widget.widgets)
        if (x.id != w.id) x,
    ];
    final bottom = others.isEmpty ? 0 : packGrid4(others).map((p) => p.row + p.widget.gridH).reduce(math.max);
    final r = (p.dy / (dashRow4 + dashGap)).round().clamp(0, bottom);
    final c = (p.dx / (col + dashGap)).round().clamp(0, 4 - w.gridW);
    final at = arrangeGrid4(widget.widgets, w, r, c);
    if (_moving?.id == w.id && mapEquals(at, _preview)) return;
    setState(() {
      _moving = w;
      _preview = at;
    });
  }

  void _leave() {
    if (_moving != null) setState(() => _moving = _preview = null);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        if (widget.grid != 4) {
          return Wrap(
            spacing: dashGap,
            runSpacing: dashGap,
            children: [
              for (final w in widget.widgets)
                SizedBox.fromSize(key: ValueKey(w.id), size: dashTileSize(w, 2, box.maxWidth), child: widget.builder(w)),
            ],
          );
        }
        final col = (box.maxWidth - 3 * dashGap) / 4;
        final editing = widget.onArrange != null;
        final moving = _moving;
        // Kafelek z innej sekcji: tu tylko obrys miejsca, w którym stanie.
        final foreign = moving != null && !widget.widgets.any((x) => x.id == moving.id) ? moving : null;
        final all = [...widget.widgets, ?foreign];
        final at = _preview ?? {for (final p in packGrid4(widget.widgets)) p.widget.id: (p.row, p.col)};
        final taken = <(int, int)>{
          for (final w in all)
            if (at[w.id] case (final r, final c))
              for (var y = r; y < r + w.gridH; y++)
                for (var x = c; x < c + w.gridW; x++) (y, x),
        };
        var rows = taken.isEmpty ? 0 : taken.map((t) => t.$1 + 1).reduce(math.max);
        if (editing) rows++;
        Widget positioned(DashWidget w, Widget child) {
          final (r, c) = at[w.id]!;
          final size = dashTileSize(w, 4, box.maxWidth);
          return AnimatedPositioned(
            key: ValueKey(identical(w, foreign) ? 'drop-${w.id}' : w.id),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            left: c * (col + dashGap),
            top: r * (dashRow4 + dashGap),
            width: size.width,
            height: size.height,
            child: child,
          );
        }

        final grid = SizedBox(
          key: _box,
          height: rows == 0 ? 0 : rows * dashRow4 + (rows - 1) * dashGap,
          child: Stack(
            children: [
              if (editing)
                for (var r = 0; r < rows; r++)
                  for (var c = 0; c < 4; c++)
                    if (!taken.contains((r, c)))
                      Positioned(
                        key: ValueKey('empty-$r-$c'),
                        left: c * (col + dashGap),
                        top: r * (dashRow4 + dashGap),
                        width: col,
                        height: dashRow4,
                        child: const DropSpot(),
                      ),
              for (final w in widget.widgets) positioned(w, widget.builder(w)),
              if (foreign != null) positioned(foreign, const DropSpot(target: true)),
            ],
          ),
        );
        if (!editing) return grid;
        return DragTarget<String>(
          onWillAcceptWithDetails: (d) => widget.lookup!(d.data) != null,
          onMove: (d) => _move(d, col),
          onLeave: (_) => _leave(),
          onAcceptWithDetails: (d) {
            final at = _preview;
            if (_moving?.id == d.data && at != null) widget.onArrange!(d.data, at);
            _leave();
          },
          builder: (context, _, _) => grid,
        );
      },
    );
  }
}

/// Pole siatki 4 w edycji: wolne miejsce albo ([target]) obrys miejsca, w którym stanie przeciągany kafelek.
class DropSpot extends StatelessWidget {
  const DropSpot({super.key, this.target = false});

  final bool target;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: target ? cs.primaryContainer.withValues(alpha: 0.6) : cs.surfaceContainerLow.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(target ? 20 : 14),
        border: Border.all(color: target ? cs.primary : cs.outlineVariant, width: target ? 2 : 1),
      ),
    );
  }
}

/// Układ sekcji siatki 4 po przesunięciu [moving] na pole ([row], [col]) - jak na ekranie głównym telefonu.
/// Kafelki, na które nie nachodzi, zostają na miejscu. Te, na które nachodzi, idą najpierw w zwolnione miejsce
/// przesuwanego (gdy się tam zmieszczą - zamiana), inaczej na najbliższe wolne pole (przy remisie niżej, potem w lewo).
/// Liczone zawsze od układu sprzed przeciągania, więc podgląd nie „pływa”.
Map<String, (int, int)> arrangeGrid4(List<DashWidget> widgets, DashWidget moving, int row, int col) {
  final before = packGrid4(widgets);
  final from = before.where((p) => p.widget.id == moving.id).firstOrNull;
  final taken = <(int, int)>{};
  List<(int, int)> cells(int r, int c, int w, int h) => [
    for (var y = r; y < r + h; y++)
      for (var x = c; x < c + w; x++) (y, x),
  ];
  bool free(int r, int c, int w, int h) => cells(r, c, w, h).every((x) => !taken.contains(x));
  final vacated = from == null ? const <(int, int)>{} : cells(from.row, from.col, moving.gridW, moving.gridH).toSet();

  final at = <String, (int, int)>{moving.id: (row, col)};
  taken.addAll(cells(row, col, moving.gridW, moving.gridH));
  final others = [
    for (final p in before)
      if (p.widget.id != moving.id) p,
  ]..sort((a, b) => a.row != b.row ? a.row.compareTo(b.row) : a.col.compareTo(b.col));
  final pushed = <({DashWidget widget, int row, int col})>[];
  for (final p in others) {
    if (free(p.row, p.col, p.widget.gridW, p.widget.gridH)) {
      taken.addAll(cells(p.row, p.col, p.widget.gridW, p.widget.gridH));
      at[p.widget.id] = (p.row, p.col);
    } else {
      pushed.add(p);
    }
  }
  for (final p in pushed) {
    final gw = p.widget.gridW, gh = p.widget.gridH;
    // Wiersz pod ostatnim zajętym jest pusty, więc miejsce zawsze się znajdzie.
    final bottom = taken.isEmpty ? 0 : taken.map((t) => t.$1 + 1).reduce(math.max);
    (int, int)? best;
    List<int>? bestScore;
    for (var r = 0; r <= bottom; r++) {
      for (var c = 0; c + gw <= 4; c++) {
        if (!free(r, c, gw, gh)) continue;
        final swap = cells(r, c, gw, gh).every(vacated.contains);
        final score = [swap ? 0 : 1, (r - p.row).abs() + (c - p.col).abs(), -r, c];
        if (bestScore == null || _before(score, bestScore)) {
          best = (r, c);
          bestScore = score;
        }
      }
    }
    final (r, c) = best!;
    taken.addAll(cells(r, c, gw, gh));
    at[p.widget.id] = (r, c);
  }
  return at;
}

/// Porównanie leksykograficzne ocen miejsc w [arrangeGrid4].
bool _before(List<int> a, List<int> b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return false;
}

/// Miejsca kafelków w siatce 4 kolumn. Najpierw przypięte (`x`, `y`) - gdy się mieszczą i pola są wolne;
/// pozostałe po kolei w pierwszym wolnym polu (od góry, od lewej), w którym się mieszczą. Wynik w kolejności listy.
List<({DashWidget widget, int row, int col})> packGrid4(List<DashWidget> widgets) {
  final taken = <List<bool>>[];
  bool free(int r, int c, int w, int h) {
    for (var y = r; y < r + h; y++) {
      for (var x = c; x < c + w; x++) {
        if (y < taken.length && taken[y][x]) return false;
      }
    }
    return true;
  }

  void take(int r, int c, int w, int h) {
    while (taken.length < r + h) {
      taken.add(List.filled(4, false));
    }
    for (var y = r; y < r + h; y++) {
      for (var x = c; x < c + w; x++) {
        taken[y][x] = true;
      }
    }
  }

  final at = <String, (int, int)>{};
  for (final w in widgets.where((w) => w.pinned)) {
    final gw = w.gridW, gh = w.gridH, c = w.x!, r = w.y!;
    if (c < 0 || c + gw > 4 || r < 0 || !free(r, c, gw, gh)) continue;
    take(r, c, gw, gh);
    at[w.id] = (r, c);
  }
  for (final w in widgets.where((w) => !at.containsKey(w.id))) {
    final gw = w.gridW, gh = w.gridH;
    for (var r = 0; ; r++) {
      final c = [for (var x = 0; x + gw <= 4; x++) x].where((x) => free(r, x, gw, gh)).firstOrNull;
      if (c == null) continue;
      take(r, c, gw, gh);
      at[w.id] = (r, c);
      break;
    }
  }
  return [for (final w in widgets) (widget: w, row: at[w.id]!.$1, col: at[w.id]!.$2)];
}

/// Zakres kafelka „Poziom”: z kafelka (`min`/`max`), potem z `describe` punktu, potem `%` → 0-100;
/// `min` > `max` = odwrócony (np. odległość do wody: 150 cm = pusty). (null, null) = nieznany.
(double?, double?) levelRange(DashWidget w, DataPoint p) {
  final lo = w.min ?? p.min ?? (p.unit == '%' ? 0.0 : null);
  final hi = w.max ?? p.max ?? (p.unit == '%' ? 100.0 : null);
  return (lo, hi);
}

/// Wartość zaokrąglona do kroku punktu (`step`, domyślnie 1) i w jego zakresie.
double _stepped(DataPoint p, double v) {
  final step = p.step ?? 1;
  return snapToStep(v, step).clamp(p.min ?? v, p.max ?? v).toDouble();
}

/// Nazwa kanału `onN` / wejścia `inN` węzła: z Config (`chN.name`, `inputK.name` - to, co ustawiono w module),
/// potem z `describe`, na końcu „Kanał N” / „Wejście N”.
String channelName(DeviceController<Object?, Object?>? c, DeviceDescription? desc, String key) {
  final m = RegExp(r'^(on|in)(\d+)$').firstMatch(key);
  if (m == null) return desc?.point(key)?.name ?? fallbackPoint(key).name;
  final i = int.parse(m.group(2)!);
  final cfg = c?.config;
  if (cfg is LightConfig) {
    final list = m.group(1) == 'on' ? cfg.channels.map((x) => x.name) : cfg.inputs.map((x) => x.name);
    final names = list.toList();
    if (i >= 1 && i <= names.length && names[i - 1].trim().isNotEmpty) return names[i - 1];
  }
  return desc?.point(key)?.name ?? (m.group(1) == 'on' ? 'Kanał $i' : 'Wejście $i');
}

/// [p] z nazwą z [channelName] (kanały i wejścia węzła).
DataPoint withChannelName(DataPoint p, DeviceController<Object?, Object?>? c, DeviceDescription? desc) {
  if (!RegExp(r'^(on|in)\d+$').hasMatch(p.key)) return p;
  final name = channelName(c, desc, p.key);
  return name == p.name
      ? p
      : DataPoint(
          key: p.key,
          name: name,
          kind: p.kind,
          unit: p.unit,
          decimals: p.decimals,
          min: p.min,
          max: p.max,
          step: p.step,
          options: p.options,
          access: p.access,
          history: p.history,
        );
}

/// Krótki stan urządzenia do list (pokój): temperatura, wł./wył., kanały.
String deviceSummary(DeviceController<Object?, Object?> c) {
  final s = c.stateJson;
  if (s == null || !c.live) return 'niedostępne';
  final n = s['channels'];
  if (n is int && n > 1) {
    final on = [for (var i = 1; i <= n; i++) s['on$i'] == true].where((x) => x).length;
    return '$on z $n włączone';
  }
  return [
    if (s['temp'] is num) '${(s['temp'] as num).toStringAsFixed(1).replaceAll('.', ',')} °C',
    if (s['heating'] == true) 'grzeje',
    if (s['on'] is bool) s['on'] == true ? 'włączone' : 'wyłączone',
  ].join(' · ');
}

/// Wartość punktu, którego nie ma w State, z Config urządzenia (np. `indicator.on` switch4).
Object? configValue(DeviceController<Object?, Object?>? c, String key) {
  final cfg = c?.config;
  if (cfg is! LightConfig || !key.startsWith('indicator.')) return null;
  return key == 'indicator.on' ? cfg.indicatorOn : (key == 'indicator.off' ? cfg.indicatorOff : null);
}

/// Set jasności diod przycisków: `indicator` w całości (`on` i dotychczasowe `off`).
Json indicatorSet(DeviceController<Object?, Object?> c, Object? on) {
  final cfg = c.config;
  return LightSet(
    indicatorOn: (on as num).round(),
    indicatorOff: cfg is LightConfig ? cfg.indicatorOff ?? 5 : 5,
  ).toJson();
}

/// Punkt, gdy urządzenie (jeszcze) nie podało `describe` - znane pola z kontraktu.
DataPoint fallbackPoint(String key) => switch (key) {
  'temp' => const DataPoint(
    key: 'temp',
    name: 'Temperatura',
    kind: PointKind.sensor,
    unit: '°C',
    decimals: 1,
    history: 't',
  ),
  'hum' => const DataPoint(key: 'hum', name: 'Wilgotność', kind: PointKind.sensor, unit: '%', decimals: 0),
  'outdoor.temp' => const DataPoint(
    key: 'outdoor.temp',
    name: 'Na zewnątrz',
    kind: PointKind.sensor,
    unit: '°C',
    decimals: 1,
    history: 'out',
  ),
  // Pogoda z huba (pkt 11) - punkty `describe` huba, gdy opis niedostępny (nazwy w regułach automatyk).
  'weather.temp' => const DataPoint(
    key: 'weather.temp',
    name: 'Pogoda: temperatura',
    kind: PointKind.sensor,
    unit: '°C',
    decimals: 1,
  ),
  'weather.hum' => const DataPoint(key: 'weather.hum', name: 'Pogoda: wilgotność', kind: PointKind.sensor, unit: '%'),
  'weather.wind' => const DataPoint(key: 'weather.wind', name: 'Pogoda: wiatr', kind: PointKind.sensor, unit: 'km/h'),
  'weather.gust' => const DataPoint(key: 'weather.gust', name: 'Pogoda: porywy', kind: PointKind.sensor, unit: 'km/h'),
  'weather.rain3h' => const DataPoint(
    key: 'weather.rain3h',
    name: 'Opad w ciągu 3 h',
    kind: PointKind.sensor,
    unit: 'mm',
    decimals: 1,
  ),
  'weather.tMin24h' => const DataPoint(
    key: 'weather.tMin24h',
    name: 'Najniższa temperatura w 24 h',
    kind: PointKind.sensor,
    unit: '°C',
    decimals: 1,
  ),
  // Słońce i księżyc, powietrze z huba (pkt 11).
  'astro.moonIllum' => const DataPoint(
    key: 'astro.moonIllum',
    name: 'Księżyc: oświetlenie',
    kind: PointKind.sensor,
    unit: '%',
  ),
  'astro.fullMoonToday' => const DataPoint(key: 'astro.fullMoonToday', name: 'Pełnia dziś', kind: PointKind.status),
  'air.aqi' => const DataPoint(key: 'air.aqi', name: 'Jakość powietrza (AQI)', kind: PointKind.sensor),
  'air.pm25' => const DataPoint(key: 'air.pm25', name: 'PM2.5', kind: PointKind.sensor, unit: 'µg/m³', decimals: 1),
  'air.pm10' => const DataPoint(key: 'air.pm10', name: 'PM10', kind: PointKind.sensor, unit: 'µg/m³', decimals: 1),
  'air.uv' => const DataPoint(key: 'air.uv', name: 'Indeks UV', kind: PointKind.sensor, decimals: 1),
  'target' => const DataPoint(
    key: 'target',
    name: 'Nastawa',
    kind: PointKind.setpoint,
    unit: '°C',
    min: 15,
    max: 30,
    step: 0.1,
    access: AccessLevel.control,
    history: 'target',
  ),
  'heating' => const DataPoint(key: 'heating', name: 'Grzanie', kind: PointKind.status, history: 'heat'),
  'mode' => const DataPoint(
    key: 'mode',
    name: 'Tryb',
    kind: PointKind.select,
    options: ['manual', 'auto'],
    access: AccessLevel.control,
  ),
  'on' => const DataPoint(key: 'on', name: 'Włączone', kind: PointKind.switchKind, access: AccessLevel.control),
  'level' => const DataPoint(
    key: 'level',
    name: 'Jasność',
    kind: PointKind.setpoint,
    unit: '%',
    min: 0,
    max: 100,
    step: 5,
    access: AccessLevel.control,
  ),
  // Z Config switch4 (pkt 10.1), nie z State - wartość czyta [configValue], zapis [indicatorSet].
  'indicator.on' => const DataPoint(
    key: 'indicator.on',
    name: 'Jasność diod',
    kind: PointKind.setpoint,
    unit: '%',
    min: 0,
    max: 100,
    step: 5,
  ),
  _ => switch (RegExp(r'^(on|in)(\d+)$').firstMatch(key)) {
    // Kanały przełącznika wielokanałowego (pkt 10.1).
    final m? when m.group(1) == 'on' => DataPoint(
      key: key,
      name: 'Kanał ${m.group(2)}',
      kind: PointKind.switchKind,
      access: AccessLevel.control,
    ),
    final m? => DataPoint(key: key, name: 'Wejście ${m.group(2)}', kind: PointKind.status),
    _ => DataPoint(key: key, name: key, kind: PointKind.sensor),
  },
};

/// Pokazuje błędy polecenia (w tym `forbidden`) jako pasek na dole.
void showSendErrors(BuildContext context, Map<String, String> errors) {
  if (errors.isEmpty || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(describeErrors(errors))));
}

/// Jeden widżet pulpitu w trybie podglądu. Dwie strefy dotyku: ikona wykonuje akcję główną (przełącz, scena),
/// reszta kafelka otwiera szczegóły (arkusz z pełnym sterowaniem i wykresem albo ekran urządzenia).
/// Ustawienia z pkt 13.1: kolor, druga linia, rozmiar ikony, działanie dotyku, potwierdzenie, szybkie sterowanie,
/// wybrane kanały, napisy stanu, pokrętło, wskaźnik, wykres z seriami.
class DashTile extends StatefulWidget {
  const DashTile({super.key, required this.widget, required this.hub, this.history, this.rooms = const []});

  final DashWidget widget;
  final DeviceHub hub;
  final HistorySource? history;

  /// Pokoje domu (`homes/{h}/rooms`) - dla kafelka `room`.
  final List<Room> rooms;

  @override
  State<DashTile> createState() => _DashTileState();
}

/// Co robi dotyk (`iconTap` / `tap`, pkt 13.1).
VoidCallback? _tapAction(String kind, {VoidCallback? toggle, VoidCallback? details, VoidCallback? device}) =>
    switch (kind) {
      'toggle' || 'scene' => toggle,
      'details' => details,
      'device' => device,
      _ => null,
    };

class _DashTileState extends State<DashTile> {
  DashWidget get w => widget.widget;
  DeviceDescription? _desc;

  /// Połączenie, o którego opis już pytano (raz na połączenie, także gdy opisu brak).
  Object? _askedConnection;

  /// Wysłane, jeszcze niepotwierdzone wartości (kafelek zmienia się od razu): klucz pola Set → wartość.
  final _pending = <String, Object?>{};

  /// Ostatnia zmiana wartości głównego punktu widziana w aplikacji (`secondary: lastChanged`).
  Object? _lastValue;
  DateTime? _changedAt;

  DeviceController<Object?, Object?>? get _c => w.device == null ? null : widget.hub.controller(w.device!);

  /// Opis pobierany na nowo przy nowym połączeniu i po zmianie Config (np. nazwa kanału).
  void _ensureDescription() {
    final c = _c;
    final conn = c?.connection;
    if (c == null || conn == null) return;
    final asked = (conn, c.descriptionVersion);
    if (asked == _askedConnection) return;
    _askedConnection = asked;
    c.description().then((d) {
      if (mounted && d != null) setState(() => _desc = d);
    });
  }

  DataPoint? get _point => w.point == null ? null : _pointFor(w.point!);

  DataPoint _pointFor(String key) =>
      varTilePoint(_c, key) ?? withChannelName(_desc?.point(key) ?? fallbackPoint(key), _c, _desc);

  Object? _value(String key, Json? state) =>
      _pending.containsKey(key) ? _pending[key] : (_pointFor(key).valueIn(state) ?? configValue(_c, key));

  /// Set z wartościami pokazanymi od razu ([optimistic]); po odpowiedzi stan wraca do tego, co podało urządzenie.
  Future<void> _send(
    DeviceController<Object?, Object?> c,
    Json values, [
    Map<String, Object?> optimistic = const {},
  ]) async {
    unawaited(HapticFeedback.selectionClick());
    setState(() => _pending.addAll(optimistic));
    final r = await c.sendJson(values);
    if (!mounted) return;
    setState(() => optimistic.keys.forEach(_pending.remove));
    showSendErrors(context, r.errors);
  }

  /// `confirm: true` - pytanie przed akcją.
  VoidCallback? _confirmed(String title, VoidCallback? action) {
    if (action == null || !w.confirm) return action;
    return () async {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: const Text('Na pewno wykonać?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
            FilledButton(
              key: const Key('tileConfirm'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Wykonaj'),
            ),
          ],
        ),
      );
      if (ok == true) action();
    };
  }

  /// Druga linia wg `secondary`: stan (domyślnie), ostatnia zmiana, inny punkt, nic.
  String? _secondary(Json? state, String? byState) {
    final s = w.secondary;
    if (s == 'none') return null;
    if (s == 'lastChanged') {
      final t = _changedAt;
      if (t == null) return byState;
      String two(int x) => x.toString().padLeft(2, '0');
      return 'od ${two(t.hour)}:${two(t.minute)}';
    }
    if (s != null && s.startsWith('point:')) {
      final p = _pointFor(s.substring(6));
      final v = _value(p.key, state);
      if (v is bool) {
        return '${p.name}: ${p.kind == PointKind.switchKind ? (v ? 'wł.' : 'wył.') : _statusLabel(p, v, _c?.config).toLowerCase()}';
      }
      return '${p.name} ${p.format(v)}';
    }
    return byState;
  }

  void _track(Object? v) {
    if (_lastValue != null && v != _lastValue) _changedAt = DateTime.now();
    _lastValue = v;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(listenable: widget.hub, builder: (context, _) => _tile(context));
  }

  Widget _tile(BuildContext context) {
    final icon = dashWidgetIcon(w, widget.hub);
    final large = w.size.rows > 1;
    if (w.isScene) return _SceneTile(widget: w, hub: widget.hub, icon: icon);
    final c = _c;
    final level = w.device == null ? AccessLevel.none : widget.hub.accessFor(w.device!);
    if (w.view == WidgetView.group) return _group(context, icon, large);
    if (w.view == WidgetView.valueList) return _valueList(context, icon, large);
    if (w.view == WidgetView.room) return _room(context, icon, large);
    if (c == null || level == AccessLevel.none) {
      return TileShell(
        icon: Icons.lock_outline,
        title: w.label ?? 'Widżet',
        secondary: c == null ? 'Urządzenie niedostępne' : 'Brak dostępu',
        dimmed: true,
      );
    }
    _ensureDescription();
    final state = c.stateJson;
    final p = _point;
    final title = w.label ?? p?.name ?? c.device.name;
    final offline = state == null || !c.live;
    void open() => openDevice(context, c, hub: widget.hub);
    void details() => p == null ? open() : _showDetails(context, c, p, level);
    final can = p != null && canSet(level, p) && !offline;
    if (p != null) _track(_value(p.key, state));
    if (w.view == WidgetView.gate && p != null) return _gate(context, c, p, level, offline, icon, large);

    /// Kafelek z ustawieniami z pkt 13.1. [primary] - akcja główna (przełącz); domyślnie ikona = [primary],
    /// kafelek = szczegóły ([defaultTap]).
    TileShell shell({
      String? secondary,
      bool active = false,
      VoidCallback? primary,
      Key? iconKey,
      String defaultTap = 'details',
      TileBadge? badge,
      Widget? body,
      bool fillBody = false,
      String? titleOverride,
      VoidCallback? onLongPress,
    }) {
      final act = _confirmed(titleOverride ?? title, primary);
      final features = _features(c, state, level, offline);
      return TileShell(
        icon: icon,
        title: titleOverride ?? title,
        secondary: _secondary(state, secondary),
        active: active,
        iconKey: iconKey,
        onIcon: _tapAction(
          w.iconTap ?? (primary != null ? 'toggle' : defaultTap),
          toggle: act,
          details: details,
          device: open,
        ),
        onTap: _tapAction(w.tap ?? defaultTap, toggle: act, details: details, device: open),
        onLongPress: onLongPress,
        badge: badge,
        // Szybkie sterowanie pod treścią; na małym kafelku widać tyle, ile się zmieści (dół), bez przepełnienia.
        body: features == null
            ? body
            : SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                reverse: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (body != null) ...[body, const SizedBox(height: 4)],
                    features,
                  ],
                ),
              ),
        fillBody: fillBody,
        large: large,
        offline: offline,
        color: w.color,
        iconSize: w.iconSize,
      );
    }

    if (w.view == WidgetView.thermostat) return _thermostat(context, c, level, offline, icon, large);
    if (w.view == WidgetView.weather) return _weather(context, c, offline, icon, large);
    if (w.view == WidgetView.hub) return _hub(context, c, offline, icon, large);
    if (w.view == WidgetView.schedule) return _schedule(context, c, offline, icon, large);
    if (w.view == WidgetView.chart) {
      final series = w.series.isEmpty
          ? [(deviceId: c.device.id, point: p ?? fallbackPoint('temp'), line: 'smooth')]
          : [
              for (final s in w.series.take(3))
                (
                  deviceId: s.device,
                  point: s.device == c.device.id ? _pointFor(s.point) : fallbackPoint(s.point),
                  line: s.line,
                ),
            ];
      return shell(
        secondary: w.label == null ? c.device.name : null,
        fillBody: true,
        body: TileChart(
          series: series,
          history: widget.history,
          range: w.range,
          rangeSwitch: w.rangeSwitch,
          yMin: w.yMin,
          yMax: w.yMax,
          ref: w.ref,
          agg: w.barsAgg,
        ),
      );
    }
    if (p == null) return shell(secondary: 'Brak punktu danych', defaultTap: 'device');
    final channels = state?['channels'] is int ? state!['channels'] as int : 1;
    switch (w.view) {
      case WidgetView.toggle when p.key == 'on' && channels > 1:
        return _outputs(context, c, level, offline, icon, large, channels);
      case WidgetView.toggle || WidgetView.value when p.kind == PointKind.action:
        final pulsing = _channelLeft(state, p.key, 'OffIn') != null;
        return shell(
          secondary: pulsing
              ? 'Impuls…'
              : RegExp(r'^on\d+$').hasMatch(p.key)
              ? 'Impuls - dotknij ikony'
              : 'Dotknij ikony, aby wykonać',
          active: pulsing,
          iconKey: Key('dash-toggle-${w.id}'),
          primary: can ? () => _send(c, p.setFor(true)) : null,
        );
      case WidgetView.toggle:
        final on = _value(p.key, state) == true;
        final level0 = p.key == 'on' && state?['level'] is num ? ' · ${state!['level']}%' : '';
        final offIn = on ? _channelLeft(state, p.key, 'OffIn') : null;
        final wait = on ? null : _channelLeft(state, p.key, 'Wait');
        // Odliczanie w hubie dla tego wyjścia (pkt 11) - najbliższe; przytrzymanie kafelka ustawia nowe.
        final variable = varIdOf(p.key) != null;
        final timers = p.kind == PointKind.switchKind && !variable ? widget.hub.timersFor(c.device.id) : null;
        final timer = timers?.forDevice(c.device.id).where((t) => t.output?.point == p.key).firstOrNull;
        final what = variable
            ? p.format(_value(p.key, state))
            : wait != null
            ? 'Włączy się za ${fmtLeftShort(wait)}'
            : on
            ? 'Włączone$level0${offIn == null ? '' : ' · wył. za ${fmtLeftShort(offIn)}'}'
            : 'Wyłączone';
        return shell(
          secondary:
              '$what${timer == null ? '' : ' · ${timerShort(timer, DateTime.now())}'}'
              '${w.label == null ? ' · ${c.device.name}' : ''}',
          active: on,
          iconKey: Key('dash-toggle-${w.id}'),
          primary: can && p.kind == PointKind.switchKind ? () => _send(c, p.setFor(!on), {p.key: !on}) : null,
          onLongPress: timers != null && can
              ? () => setOutputTimer(context, controller: c, timers: timers, point: p.key, name: title)
              : null,
        );
      case WidgetView.status:
        final v = _value(p.key, state);
        final fault = RegExp(r'^in\d+$').hasMatch(p.key) && state?['${p.key}Fault'] == true;
        final labels = w.labels;
        return shell(
          secondary: fault
              ? 'Usterka - wejście zablokowane'
              : labels != null && v is bool
              ? labels[v ? 1 : 0]
              : _statusLabel(p, v, c.config),
          active: v == true,
          badge: fault ? const TileBadge('USTERKA', TileBadgeKind.error) : null,
        );
      case WidgetView.slider:
        final v = _value(p.key, state);
        final devOn = p.key == 'level' && state?['on'] is bool;
        final on = devOn ? _value('on', state) == true : v is num && v > 0;
        void setTo(Object? x) => _send(c, p.key == 'indicator.on' ? indicatorSet(c, x) : p.setFor(x), {p.key: x});
        final ranged = p.min != null && p.max != null && v is num;
        // Kafelek wyższy niż szerszy: pionowy pasek (jak jasność w telefonie), wartość po puszczeniu palca.
        final vertical = ranged && w.tall;
        return shell(
          secondary: p.format(v),
          active: on,
          iconKey: Key('dash-toggle-${w.id}'),
          primary: devOn && canSet(level, _pointFor('on')) && !offline
              ? () => _send(c, {'on': !on}, {'on': !on})
              : null,
          fillBody: vertical,
          body: !ranged
              ? null
              : vertical
              ? LevelBar(
                  key: Key('level-${w.id}'),
                  vertical: true,
                  fraction: ((v.toDouble() - p.min!) / (p.max! - p.min!)).clamp(0.0, 1.0),
                  color: w.color == null ? null : namedColor(w.color, Theme.of(context).colorScheme),
                  snap: (f) => (_stepped(p, p.min! + f * (p.max! - p.min!)) - p.min!) / (p.max! - p.min!),
                  onChangeEnd: can
                      ? (f) {
                          final x = _stepped(p, p.min! + f * (p.max! - p.min!));
                          setTo((p.step ?? 1) % 1 == 0 ? x.round() : x);
                        }
                      : null,
                )
              : SetpointSlider(point: p, value: v.toDouble(), enabled: can, onChanged: setTo),
        );
      case WidgetView.level:
        final v = _value(p.key, state);
        final (lo, hi) = levelRange(w, p);
        final f = v is num && lo != null && hi != null && hi != lo ? ((v - lo) / (hi - lo)).clamp(0.0, 1.0) : null;
        final cs = Theme.of(context).colorScheme;
        final text = f != null && w.show == 'percent' ? '${(f * 100).round()} %' : p.format(v);
        return shell(
          secondary: lo == null || hi == null ? 'Ustaw zakres w ustawieniach kafelka' : text,
          fillBody: true,
          body: LevelBar(
            key: Key('level-${w.id}'),
            vertical: w.tall,
            fraction: f,
            color: w.color == null ? null : namedColor(w.color, cs),
            zones: lo == null || hi == null || hi == lo
                ? const []
                : [
                    for (final z in w.zones)
                      (from: (z.from - lo) / (hi - lo), to: (z.to - lo) / (hi - lo), color: namedColor(z.color, cs)),
                  ],
          ),
        );
      case WidgetView.stepper:
        return shell(
          secondary: w.label == null ? c.device.name : null,
          body: _StepperBody(
            point: p,
            value: _value(p.key, state),
            enabled: can,
            onSet: (x) => _send(c, p.setFor(x), {p.key: x}),
          ),
        );
      case WidgetView.dial:
        final v = _value(p.key, state);
        // Bieżąca wartość obok nastawy: `secondary: point:<klucz>`, a dla `target` - temperatura.
        final curKey = w.secondary != null && w.secondary!.startsWith('point:')
            ? w.secondary!.substring(6)
            : (p.key == 'target' ? 'temp' : null);
        final cur = curKey == null ? null : _value(curKey, state);
        final heating = p.key == 'target' && state?['heating'] == true;
        return shell(
          secondary: w.label == null ? c.device.name : null,
          badge: heating ? const TileBadge('GRZEJE', TileBadgeKind.heat) : null,
          fillBody: true,
          body: DialControl(
            key: Key('dial-${w.id}'),
            point: p,
            value: v is num ? v.toDouble() : null,
            enabled: can,
            current: cur is num ? cur.toDouble() : null,
            currentLabel: cur == null ? null : 'teraz ${_pointFor(curKey!).format(cur)}',
            color: w.color == null ? null : namedColor(w.color, Theme.of(context).colorScheme),
            onSet: (x) {
              final out = (p.step ?? 1) % 1 == 0 ? x.round() : x;
              _send(c, p.setFor(out), {p.key: out});
            },
          ),
        );
      case WidgetView.gauge:
        final v = _value(p.key, state);
        final t = w.target;
        final tv = t != null && t.startsWith('point:') ? _value(t.substring(6), state) : null;
        return shell(
          secondary: w.label == null ? c.device.name : null,
          fillBody: true,
          body: GaugeView(
            key: Key('gauge-${w.id}'),
            point: p,
            value: v is num ? v.toDouble() : null,
            min: w.min ?? p.min ?? 0,
            max: w.max ?? p.max ?? 100,
            zones: w.zones,
            target: tv is num ? tv.toDouble() : null,
          ),
        );
      case WidgetView.value ||
          WidgetView.scene ||
          WidgetView.thermostat ||
          WidgetView.chart ||
          WidgetView.group ||
          WidgetView.weather ||
          WidgetView.hub ||
          WidgetView.schedule ||
          WidgetView.valueList ||
          WidgetView.gate ||
          WidgetView.room:
        final v = _value(p.key, state);
        return shell(
          secondary: w.label == null ? c.device.name : null,
          active: p.kind == PointKind.switchKind && v == true,
          body: p.kind == PointKind.select
              ? DropdownButton<String>(
                  isExpanded: true,
                  value: p.options.contains(v) ? v as String : null,
                  items: [for (final o in p.options) DropdownMenuItem(value: o, child: Text(optionLabel(o)))],
                  onChanged: can ? (o) => _send(c, p.setFor(o), {p.key: o}) : null,
                )
              : _BigValue(text: p.format(v), large: large),
        );
    }
  }

  /// Szybkie sterowanie w kafelku (`features`): suwak, plus / minus, tryby, kanały, trend. Null - brak.
  Widget? _features(DeviceController<Object?, Object?> c, Json? state, AccessLevel level, bool offline) {
    final list = w.features;
    if (list.isEmpty) return null;
    final items = <Widget>[];
    for (final f in list) {
      final p = f.point == null ? _point : _pointFor(f.point!);
      if (p == null) continue;
      final can = canSet(level, p) && !offline;
      final v = _value(p.key, state);
      switch (f.type) {
        case 'slider' when v is num && p.min != null && p.max != null:
          items.add(
            SetpointSlider(
              point: p,
              value: v.toDouble(),
              enabled: can,
              onChanged: (x) => _send(c, p.setFor(x), {p.key: x}),
            ),
          );
        case 'stepper':
          items.add(_StepperBody(point: p, value: v, enabled: can, onSet: (x) => _send(c, p.setFor(x), {p.key: x})));
        case 'modes' when p.options.isNotEmpty:
          items.add(
            Wrap(
              spacing: 4,
              children: [
                for (final o in p.options)
                  ChoiceChip(
                    key: Key('feat-${w.id}-${p.key}-$o'),
                    label: Text(optionLabel(o)),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    selected: v == o,
                    onSelected: can ? (_) => _send(c, p.setFor(o), {p.key: o}) : null,
                  ),
              ],
            ),
          );
        case 'channels':
          final n = state?['channels'] is int ? state!['channels'] as int : 1;
          if (n < 2) continue;
          final ons = [for (var i = 1; i <= n; i++) _value('on$i', state) == true];
          items.add(
            _Channels(
              widgetId: '${w.id}-f',
              names: [for (var i = 1; i <= n; i++) channelName(c, _desc, 'on$i')],
              on: ons,
              compact: false,
              rows: 1,
              onToggle: canSet(level, _pointFor('on1')) && !offline
                  ? (i) => _send(c, {'on$i': !ons[i - 1]}, {'on$i': !ons[i - 1]})
                  : null,
            ),
          );
        case 'trend' when p.history != null:
          items.add(
            SizedBox(
              height: 40,
              child: TileChart(series: [(deviceId: c.device.id, point: p, line: 'smooth')], history: widget.history),
            ),
          );
      }
    }
    if (items.isEmpty) return null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, x) in items.indexed) ...[if (i > 0) const SizedBox(height: 4), x],
      ],
    );
  }

  /// Pokój (`room`): temperatura i wilgotność z urządzeń pokoju (najpierw termostat), ile świateł świeci, plakietka
  /// GRZEJE; ikona wyłącza światła pokoju (gdy coś świeci), dotyk - lista urządzeń pokoju.
  Widget _room(BuildContext context, IconData icon, bool large) {
    final hub = widget.hub;
    final r = widget.rooms.where((x) => x.id == w.room).firstOrNull;
    if (r == null) {
      return TileShell(
        icon: icon,
        title: w.label ?? 'Pokój',
        secondary: 'Pokój usunięty albo niedostępny',
        dimmed: true,
        large: large,
      );
    }
    int thermostatFirst(DeviceController<Object?, Object?> c) => c.device.type == DeviceType.thermostat ? 0 : 1;
    final cs = [
      for (final id in r.devices)
        if (hub.accessFor(id).canView) ?hub.controller(id),
    ]..sort((a, b) => thermostatFirst(a) - thermostatFirst(b));
    num? temp, hum;
    var heating = false;
    for (final c in cs) {
      final s = c.stateJson;
      if (s == null) continue;
      if (temp == null && s['temp'] is num) temp = s['temp'] as num;
      if (hum == null && s['hum'] is num) hum = s['hum'] as num;
      if (s['heating'] == true) heating = true;
    }
    // Światła: kanały węzłów osobno; optymistycznie po wyłączeniu z kafelka (`_pending`).
    final lights = [
      for (final c in cs)
        if (c.device.type.isLight) c,
    ];
    var on = 0, total = 0;
    for (final c in lights) {
      final s = c.stateJson ?? const {};
      final n = s['channels'] is int && (s['channels'] as int) > 1 ? s['channels'] as int : 0;
      if (n > 0) {
        total += n;
        for (var i = 1; i <= n; i++) {
          if ((_pending['${c.device.id}/on$i'] ?? s['on$i']) == true) on++;
        }
      } else {
        total++;
        if ((_pending['${c.device.id}/on'] ?? s['on']) == true) on++;
      }
    }
    final usable = [
      for (final c in lights)
        if (c.live && hub.accessFor(c.device.id).canControl) c,
    ];
    Future<void> allOff() async {
      unawaited(HapticFeedback.selectionClick());
      setState(() {
        for (final c in usable) {
          final n = c.stateJson?['channels'];
          if (n is int && n > 1) {
            for (var i = 1; i <= n; i++) {
              _pending['${c.device.id}/on$i'] = false;
            }
          } else {
            _pending['${c.device.id}/on'] = false;
          }
        }
      });
      await Future.wait([
        for (final c in usable) c.sendJson({'on': false}),
      ]);
      if (mounted) setState(() => _pending.removeWhere((k, _) => k.contains('/on')));
    }

    String t(num v) => '${v.toStringAsFixed(1).replaceAll('.', ',')} °C';
    final parts = [
      if (temp != null) t(temp),
      if (hum != null) '${hum.round()} %',
      if (total > 0) on > 0 ? '$on z $total ${total == 1 ? 'światła' : 'świateł'}' : 'światła zgaszone',
    ];
    void list() => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListenableBuilder(
        listenable: hub,
        builder: (ctx, _) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(title: Text(r.name, style: Theme.of(ctx).textTheme.titleMedium)),
              for (final c in cs)
                ListTile(
                  key: Key('roomDevice-${c.device.id}'),
                  leading: Icon(dashWidgetIcon(DashWidget(id: '', view: WidgetView.value, device: c.device.id), hub)),
                  title: Text(c.device.name),
                  subtitle: Text(deviceSummary(c)),
                  trailing: c.device.type.isLight && c.stateJson?['on'] is bool && hub.accessFor(c.device.id).canControl
                      ? Switch(
                          value: c.stateJson?['on'] == true,
                          onChanged: c.live ? (v) => c.sendJson({'on': v}) : null,
                        )
                      : null,
                  onTap: () {
                    Navigator.pop(ctx);
                    openDevice(context, c, hub: hub);
                  },
                ),
              if (cs.isEmpty) const ListTile(title: Text('W tym pokoju nie ma urządzeń.')),
            ],
          ),
        ),
      ),
    );
    return TileShell(
      icon: icon,
      title: w.label ?? r.name,
      secondary: _secondary(null, parts.isEmpty ? '${cs.length} urządz.' : parts.join(' · ')),
      active: on > 0,
      large: large,
      color: w.color,
      iconSize: w.iconSize,
      badge: heating ? const TileBadge('GRZEJE', TileBadgeKind.heat) : null,
      iconKey: Key('dash-toggle-${w.id}'),
      onIcon: on > 0 && usable.isNotEmpty ? _confirmed(w.label ?? r.name, allOff) : list,
      onTap: list,
    );
  }

  /// Brama: kiedy wysłano polecenie i jaki był wtedy stan czujnika - „W ruchu…”, aż czujnik się zmieni (do 40 s).
  DateTime? _gateSent;
  Object? _gateSensorAtSend;

  /// Brama / furtka (`gate`): ikona po potwierdzeniu wysyła impuls (kanał `action`) albo przełącza kanał, stan
  /// otwarta / zamknięta z wejścia `sensor` (aktywne = `labels[1]`, domyślnie „Otwarta”); dotyk - urządzenie.
  Widget _gate(
    BuildContext context,
    DeviceController<Object?, Object?> c,
    DataPoint p,
    AccessLevel level,
    bool offline,
    IconData icon,
    bool large,
  ) {
    final hub = widget.hub;
    final sensor = w.sensor;
    final sc = sensor == null ? null : hub.controller(sensor.device);
    final sv = sensor == null ? null : sc?.stateJson?[sensor.point];
    final fault = sensor != null && sc?.stateJson?['${sensor.point}Fault'] == true;
    final labels = w.labels ?? const ['Zamknięta', 'Otwarta'];
    final open = sv == true;
    final sent = _gateSent;
    final moving =
        sent != null && DateTime.now().difference(sent) < const Duration(seconds: 40) && sv == _gateSensorAtSend;
    final stateText = sensor == null ? null : (sv is bool ? labels[sv ? 1 : 0] : 'Stan nieznany');
    final title = w.label ?? p.name;
    final m = RegExp(r'^on(\d*)$').firstMatch(p.key);
    final Json cmd = p.kind == PointKind.action || m == null ? p.setFor(true) : {'toggle${m.group(1)}': true};
    Future<void> go() async {
      if (w.confirm) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(title),
            content: Text(sensor == null || sv is! bool ? 'Wysłać polecenie?' : (open ? 'Zamknąć?' : 'Otworzyć?')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
              FilledButton(
                key: const Key('gateConfirm'),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(sensor == null || sv is! bool ? 'Wyślij' : (open ? 'Zamknij' : 'Otwórz')),
              ),
            ],
          ),
        );
        if (ok != true || !mounted) return;
      }
      setState(() {
        _gateSent = DateTime.now();
        _gateSensorAtSend = sv;
      });
      await _send(c, cmd);
    }

    final status = moving ? 'W ruchu…' : stateText;
    return TileShell(
      icon: icon,
      title: title,
      secondary: status ?? 'Dotknij ikony, aby otworzyć lub zamknąć',
      active: open || moving,
      large: large,
      offline: offline,
      color: w.color,
      iconSize: w.iconSize,
      badge: fault ? const TileBadge('USTERKA CZUJNIKA', TileBadgeKind.error) : null,
      iconKey: Key('dash-toggle-${w.id}'),
      onIcon: canSet(level, p) && !offline ? go : null,
      onTap: () => openDevice(context, c, hub: hub),
    );
  }

  /// Opisy urządzeń pozycji kafelka `values` (połączenie, wersja opisu, opis) - pobierane ponownie po zmianie Config.
  final _itemDescs = <String, (Object?, int, DeviceDescription?)>{};

  DeviceDescription? _descOf(DeviceController<Object?, Object?> c) {
    final id = c.device.id;
    final have = _itemDescs[id];
    if (have != null && identical(have.$1, c.connection) && have.$2 == c.descriptionVersion) return have.$3;
    final conn = c.connection, version = c.descriptionVersion;
    _itemDescs[id] = (conn, version, have?.$3);
    c.description().then((d) {
      if (mounted) setState(() => _itemDescs[id] = (conn, version, d));
    }, onError: (_) {});
    return have?.$3;
  }

  /// Kilka wartości (`values`, pkt 13.1): pozycje z różnych urządzeń, układ wg rozmiaru kafelka. Dotyk pozycji -
  /// jej urządzenie, a pozycja `switch` z poziomem `control` przełącza; niedostępne urządzenie wyszarza tylko
  /// swoją pozycję.
  Widget _valueList(BuildContext context, IconData icon, bool large) {
    final cells = [for (final (i, it) in w.items.indexed) _valueCell(context, i, it)];
    return TileShell(
      icon: icon,
      title: w.label ?? 'Wartości',
      secondary: cells.isEmpty ? 'Brak wartości' : null,
      large: large,
      color: w.color,
      iconSize: w.iconSize,
      fillBody: true,
      body: cells.isEmpty ? null : _ValueGrid(children: cells),
    );
  }

  Widget _valueCell(BuildContext context, int i, ValueItem it) {
    final hub = widget.hub;
    final c = hub.controller(it.device);
    final level = hub.accessFor(it.device);
    final ok = c != null && level != AccessLevel.none;
    final desc = c == null ? null : _descOf(c);
    final p = withChannelName(desc?.point(it.point) ?? fallbackPoint(it.point), c, desc);
    final key = '${it.device}/${it.point}';
    final v = _pending.containsKey(key) ? _pending[key] : (ok ? p.valueIn(c.stateJson) : null);
    final text = v is bool
        ? (it.labels != null
              ? it.labels![v ? 1 : 0]
              : p.kind == PointKind.switchKind
              ? (v ? 'wł.' : 'wył.')
              : _statusLabel(p, v, c?.config))
        : p.format(v);
    final canToggle = ok && c.live && p.kind == PointKind.switchKind && level.atLeast(p.access);
    final theme = Theme.of(context);
    final muted = DefaultTextStyle.of(context).style.color?.withValues(alpha: 0.72);
    return Opacity(
      opacity: ok && c.live ? 1 : 0.4,
      child: InkWell(
        key: Key('valueItem-${w.id}-$i'),
        borderRadius: BorderRadius.circular(8),
        onTap: !ok
            ? null
            : canToggle
            ? () => _toggleItem(context, c, key, it.point, v != true)
            : () => openDevice(context, c, hub: hub),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(it.label ?? p.name, maxLines: 1, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(text, maxLines: 1, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                    if (canToggle) ...[
                      const SizedBox(width: 4),
                      Icon(v == true ? Icons.toggle_on : Icons.toggle_off_outlined, size: 22),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _toggleItem(
    BuildContext context,
    DeviceController<Object?, Object?> c,
    String key,
    String point,
    bool on,
  ) async {
    unawaited(HapticFeedback.selectionClick());
    setState(() => _pending[key] = on);
    final r = await c.sendJson({point: on});
    if (!mounted) return;
    setState(() => _pending.remove(key));
    if (r.errors.isNotEmpty && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('${c.device.name}: ${describeErrors(r.errors)}')));
    }
  }

  /// Grupa wyjść (`group`): ikona - gdy coś świeci, wyłącza wszystko, inaczej włącza; członkowie bez `control`
  /// albo bez połączenia są pomijani. Dotyk - lista członków z przełącznikami.
  Widget _group(BuildContext context, IconData icon, bool large) {
    final hub = widget.hub;
    final rows = [
      for (final m in w.members)
        (
          m: m,
          c: hub.controller(m.device),
          on: _pending.containsKey('${m.device}/${m.point}')
              ? _pending['${m.device}/${m.point}'] == true
              : hub.controller(m.device)?.stateJson?[m.point] == true,
        ),
    ];
    final count = rows.where((r) => r.on).length;
    final usable = [
      for (final r in rows)
        if (r.c != null && r.c!.live && hub.accessFor(r.m.device).canControl) r,
    ];
    Future<void> set(Iterable<({String device, String point})> ms, bool on) async {
      unawaited(HapticFeedback.selectionClick());
      setState(() {
        for (final m in ms) {
          _pending['${m.device}/${m.point}'] = on;
        }
      });
      final errors = <String>[];
      await Future.wait([
        for (final m in ms)
          hub.controller(m.device)!.sendJson({m.point: on}).then((r) {
            if (r.errors.isNotEmpty) {
              errors.add('${hub.device(m.device)?.name ?? m.device}: ${describeErrors(r.errors)}');
            }
          }),
      ]);
      if (!mounted || !context.mounted) return;
      setState(() {
        for (final m in ms) {
          _pending.remove('${m.device}/${m.point}');
        }
      });
      if (errors.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errors.join('\n'))));
      }
    }

    final title = w.label ?? 'Grupa';
    final toggle = usable.isEmpty ? null : () => set([for (final r in usable) r.m], count == 0);
    // Nazwa przycisku: nazwa kanału z modułu, cały włącznik - nazwa urządzenia, bez nazwy kanału - „<urządzenie> N”.
    String memberName(({String device, String point}) m) {
      final device = hub.device(m.device)?.name ?? m.device;
      final n = RegExp(r'^on(\d+)$').firstMatch(m.point)?.group(1);
      if (n == null) return device;
      final ch = channelName(hub.controller(m.device), null, m.point);
      return ch == 'Kanał $n' ? '$device $n' : ch;
    }

    void list() => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListenableBuilder(
        listenable: hub,
        builder: (ctx, _) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(title: Text(title, style: Theme.of(ctx).textTheme.titleMedium)),
              for (final m in w.members)
                SwitchListTile(
                  key: Key('groupMember-${m.device}-${m.point}'),
                  title: Text(hub.device(m.device)?.name ?? m.device),
                  subtitle: Text(m.point == 'on' ? 'wyjście' : 'kanał ${m.point.substring(2)}'),
                  value: hub.controller(m.device)?.stateJson?[m.point] == true,
                  onChanged: usable.any((r) => r.m == m) ? (v) => set([m], v) : null,
                ),
            ],
          ),
        ),
      ),
    );
    return TileShell(
      icon: icon,
      title: title,
      secondary: _secondary(null, rows.isEmpty ? 'Brak wyjść w grupie' : '$count z ${rows.length} włączone'),
      active: count > 0,
      large: large,
      color: w.color,
      iconSize: w.iconSize,
      dimmed: rows.isNotEmpty && usable.isEmpty,
      iconKey: Key('dash-toggle-${w.id}'),
      onIcon: _tapAction(w.iconTap ?? 'toggle', toggle: _confirmed(title, toggle), details: list, device: list),
      onTap: _tapAction(w.tap ?? 'details', toggle: _confirmed(title, toggle), details: list, device: list),
      // Przycisk na każde wyjście grupy, jak kanały węzła; niedostępne (bez połączenia / `control`) - wyszarzone.
      body: rows.isEmpty
          ? null
          : _Channels(
              widgetId: w.id,
              names: [for (final r in rows) memberName(r.m)],
              on: [for (final r in rows) r.on],
              enabled: [for (final r in rows) usable.contains(r)],
              compact: w.size == WidgetSize.s1x1 && w.w == null,
              rows: large || rows.length > 4 ? 2 : 1,
              onToggle: usable.isEmpty ? null : (i) => set([rows[i - 1].m], !rows[i - 1].on),
            ),
    );
  }

  /// Pogoda z termostatu (`weather`): `outdoor` `{temp, icon, age}`; przy wysokim kafelku trend z historii (`out`).
  /// Prognoza huba dla kafelka pogody (pkt 11) - z pamięci, odświeżana co [HubForecasts.ttl].
  HubForecast? _forecast;
  DateTime? _forecastAsked;

  void _ensureForecast(DeviceController<Object?, Object?> c) {
    final now = DateTime.now();
    if (_forecastAsked != null && now.difference(_forecastAsked!) < HubForecasts.ttl) return;
    _forecastAsked = now;
    _forecast ??= HubForecasts.instance.cached(c.device.id);
    HubForecasts.instance.load(c, widget.hub.cloud, widget.hub.home?.id).then((f) {
      if (mounted && f != null) setState(() => _forecast = f);
    });
  }

  /// Pogoda z huba (pkt 11 „Pogoda w hubie”): bieżąca ze State, na większym kafelku godziny i dni z prognozy.
  Widget _hubWeather(BuildContext context, DeviceController<Object?, Object?> c, bool offline, bool large) {
    final s = c.stateJson;
    final now = HubWeatherNow.fromJson(s?['weather']);
    final astro = HubAstro.fromJson(s?['astro']), air = HubAir.fromJson(s?['air']);
    final t = fallbackPoint('outdoor.temp');
    if (now != null) _ensureForecast(c);
    final age = now?.age ?? 0;
    void open() => openDevice(context, c, hub: widget.hub);
    return TileShell(
      icon: weatherIconAt(now?.icon, day: now?.day ?? true),
      title: w.label ?? now?.place ?? 'Pogoda',
      secondary: _secondary(
        s,
        now == null
            ? (hubHasSky(s) ? 'Pogoda wyłączona - włącz w ustawieniach huba' : 'Hub bez pogody - zaktualizuj hub')
            : age > 2700
            ? 'sprzed ${age ~/ 60} min'
            : [
                weatherLabel(now.icon),
                if (now.feels != null && (now.feels! - (now.temp ?? now.feels!)).abs() >= 1)
                  'odczuwalna ${fmtTemp(now.feels)}',
              ].join(' · '),
      ),
      large: large,
      offline: offline,
      color: w.color,
      iconSize: w.iconSize,
      onIcon: _tapAction(w.iconTap ?? 'device', details: open, device: open),
      onTap: _tapAction(w.tap ?? 'device', details: open, device: open),
      fillBody: (now?.temp != null || astro != null || air != null) && w.w != 1,
      body: w.w == 1
          ? (now?.temp == null ? null : _BigValue(text: t.format(now!.temp), large: large))
          : now?.temp == null && astro == null && air == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (now?.temp != null) _BigValue(text: t.format(now!.temp), large: large),
                Expanded(
                  child: HubForecastView(key: Key('forecast-${w.id}'), forecast: _forecast, astro: astro, air: air),
                ),
              ],
            ),
    );
  }

  Widget _weather(BuildContext context, DeviceController<Object?, Object?> c, bool offline, IconData icon, bool large) {
    if (c.device.type == DeviceType.hub) return _hubWeather(context, c, offline, large);
    final o = c.stateJson?['outdoor'];
    final temp = o is Map ? o['temp'] : null;
    final code = o is Map ? o['icon'] : null;
    final age = o is Map ? o['age'] : null;
    final tall = w.h != null && w.h! >= 3;
    final t = fallbackPoint('outdoor.temp');
    void open() => openDevice(context, c);
    return TileShell(
      icon: weatherIcon(code),
      title: w.label ?? 'Na zewnątrz',
      secondary: _secondary(
        c.stateJson,
        o is! Map
            ? 'Brak pogody - ustaw klucz w termostacie'
            : age is num && age > 1800
            ? 'sprzed ${age ~/ 60} min'
            : weatherLabel(code),
      ),
      large: large,
      offline: offline,
      color: w.color,
      iconSize: w.iconSize,
      onIcon: _tapAction(w.iconTap ?? 'device', details: open, device: open),
      onTap: _tapAction(w.tap ?? 'device', details: open, device: open),
      fillBody: tall,
      body: temp is! num
          ? null
          : tall
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _BigValue(text: t.format(temp), large: false),
                const SizedBox(height: 4),
                Expanded(
                  child: TileChart(
                    series: [
                      (
                        deviceId: c.device.id,
                        point: const DataPoint(
                          key: 'outdoor.temp',
                          name: 'Na zewnątrz',
                          kind: PointKind.sensor,
                          unit: '°C',
                          decimals: 1,
                          history: 'out',
                        ),
                        line: 'smooth',
                      ),
                    ],
                    history: widget.history,
                  ),
                ),
              ],
            )
          : _BigValue(text: t.format(temp), large: large),
    );
  }

  /// Nazwy automatyk huba (`lastRun` podaje tylko id): z `homes/{h}/automations` albo lokalnie z API huba.
  final _automationNames = <String, String>{};
  final _askedAutomations = <String>{};

  String? _automationName(DeviceController<Object?, Object?> c, String id) {
    if (_automationNames.containsKey(id) || !_askedAutomations.add(id)) return _automationNames[id];
    Future<String?> load() async {
      final cloud = widget.hub.cloud, home = widget.hub.home;
      if (cloud.available && home != null) {
        final v = await cloud.store.read('homes/${home.id}/automations/$id/name').catchError((_) => null);
        if (v is String) return v;
      }
      final api = c.localApi;
      if (api != null) {
        final info = await HubApi(api).automations().catchError((_) => const AutomationsInfo());
        return info.items.where((a) => a.id == id).firstOrNull?.name;
      }
      return null;
    }

    load().then((name) {
      if (name != null && mounted) setState(() => _automationNames[id] = name);
    });
    return null;
  }

  /// Stan huba (`hub`): dostępne urządzenia, automatyki, trwające sceny, ostatnie wykonanie, chmura.
  Widget _hub(BuildContext context, DeviceController<Object?, Object?> c, bool offline, IconData icon, bool large) {
    final s = c.stateJson ?? const {};
    final last = s['lastRun'];
    String? lastText;
    if (last is Map && last['id'] is String) {
      final id = last['id'] as String;
      final name = last['kind'] == 'scene' ? widget.hub.scene(id)?.name ?? id : _automationName(c, id) ?? id;
      final at = last['at'];
      final when = at is num ? DateTime.fromMillisecondsSinceEpoch((at < 1e12 ? at * 1000 : at).toInt()) : null;
      String two(int x) => x.toString().padLeft(2, '0');
      lastText = [
        '${last['ok'] == false ? 'Nieudane' : 'Ostatnio'}: $name',
        if (when != null) '${two(when.hour)}:${two(when.minute)}',
      ].join(' · ');
    }
    final running = s['running'] is num ? (s['running'] as num).toInt() : 0;
    void open() => openDevice(context, c, hub: widget.hub);
    final t = Theme.of(context).textTheme;
    return TileShell(
      icon: icon,
      title: w.label ?? c.device.name,
      secondary: _secondary(
        s,
        '${s['online'] ?? '—'} z ${s['devices'] ?? '—'} urządzeń · ${s['automations'] ?? 0} automatyk',
      ),
      active: running > 0,
      large: large,
      offline: offline,
      color: w.color,
      iconSize: w.iconSize,
      badge: s['cloud'] == false && !offline ? const TileBadge('BEZ CHMURY', TileBadgeKind.error) : null,
      onIcon: _tapAction(w.iconTap ?? 'device', details: open, device: open),
      onTap: _tapAction(w.tap ?? 'device', details: open, device: open),
      body: lastText == null && running == 0
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (running > 0) Text('Trwa: $running', style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                if (lastText != null) Text(lastText, style: t.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
    );
  }

  /// Harmonogram termostatu (`schedule`): okres teraz i następna zmiana, od 4×2 pasek dzisiejszego planu
  /// z bieżącą godziną. Dotyk - arkusz termostatu na zakładce Harmonogram.
  Widget _schedule(
    BuildContext context,
    DeviceController<Object?, Object?> c,
    bool offline,
    IconData icon,
    bool large,
  ) {
    final s = c.stateJson;
    final cfg = c is ThermostatController ? c.config : null;
    final comfort = s?['comfortNow'] == true;
    final auto = s?['mode'] == 'auto';
    final next = s?['nextChange'] as String?;
    String fmtT(num? v) => v == null ? '' : '${v.toStringAsFixed(1).replaceAll('.', ',')}°';
    final String status;
    if (s == null) {
      status = 'Brak danych';
    } else if (s['power'] == false) {
      status = 'Wyłączony';
    } else if (!auto) {
      status = 'Ręcznie · nastawa ${fmtT(s['target'] as num?)}';
    } else if (s['timeKnown'] == false) {
      status = 'AUTO bez czasu - eko';
    } else {
      final then = comfort ? cfg?.eco : cfg?.comfort;
      status = [
        '${comfort ? 'Komfort' : 'Eko'}${next == null ? '' : ' do $next'}',
        if (next != null && then != null) 'potem ${comfort ? 'eko' : 'komfort'} ${fmtT(then)}',
        if (s['override'] == true) 'nadpisane',
      ].join(', ');
    }
    final now = DateTime.now();
    final plan = cfg == null
        ? null
        : DayPlan.tryParse(switch (now.weekday) {
            DateTime.saturday => cfg.schedule.saturday,
            DateTime.sunday => cfg.schedule.sunday,
            _ => cfg.schedule.weekday,
          });
    void open() => c is ThermostatController
        ? showThermostatSheet(context, c, initial: ThermostatTab.schedule)
        : openDevice(context, c);
    return TileShell(
      icon: icon,
      title: w.label ?? 'Harmonogram',
      secondary: _secondary(s, status),
      active: auto && comfort && s?['power'] != false,
      large: large,
      offline: offline,
      color: w.color,
      iconSize: w.iconSize,
      onIcon: _tapAction(w.iconTap ?? 'details', details: open, device: open),
      onTap: _tapAction(w.tap ?? 'details', details: open, device: open),
      body: plan == null
          ? null
          : DayTimeline(
              key: Key('schedule-${w.id}'),
              periods: plan.periods,
              height: 16,
              now: now.hour * 60 + now.minute,
            ),
    );
  }

  /// Termostat: temperatura dużą cyfrą, nastawa − / +, plakietka GRZEJE / MRÓZ / AWARIA; dotyk - ekran termostatu.
  Widget _thermostat(
    BuildContext context,
    DeviceController<Object?, Object?> c,
    AccessLevel level,
    bool offline,
    IconData icon,
    bool large,
  ) {
    final s = c.stateJson;
    final temp = fallbackPoint('temp'), target = fallbackPoint('target');
    final heating = s?['heating'] == true;
    final power = s?['power'] != false;
    final fault = s?['sensorFault'] == true || s?['protect'] == 'faultDuty';
    final mode = s?['mode'] == 'auto' ? 'AUTO' : 'Ręcznie';
    // Dotyk: arkusz z całym termostatem (sterowanie, harmonogram, ustawienia) - bez przechodzenia na ekran.
    void open() => c is ThermostatController ? showThermostatSheet(context, c) : openDevice(context, c);
    return TileShell(
      icon: icon,
      title: w.label ?? c.device.name,
      secondary: _secondary(s, power ? '$mode · nastawa ${target.format(_value('target', s))}' : 'Wyłączony'),
      active: heating,
      large: large,
      offline: offline,
      color: w.color,
      iconSize: w.iconSize,
      badge: fault
          ? const TileBadge('AWARIA', TileBadgeKind.error)
          : s?['protect'] == 'frost'
          ? const TileBadge('MRÓZ', TileBadgeKind.cool)
          : heating
          ? const TileBadge('GRZEJE', TileBadgeKind.heat)
          : null,
      onIcon: _tapAction(w.iconTap ?? 'device', details: open, device: open),
      onTap: _tapAction(w.tap ?? 'device', details: open, device: open),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: _BigValue(text: temp.format(temp.valueIn(s)), large: large),
          ),
          _StepperBody(
            point: target,
            value: _value('target', s),
            enabled: level.canControl && !offline && power,
            compact: true,
            onSet: (v) => _send(c, {'target': v}, {'target': v}),
          ),
        ],
      ),
    );
  }

  /// Wszystkie wyjścia węzła (`on` na urządzeniu wielokanałowym, pkt 10.1): przycisk na kanał, ikona - wszystkie;
  /// `points` - wybrane kanały i kolejność.
  Widget _outputs(
    BuildContext context,
    DeviceController<Object?, Object?> c,
    AccessLevel level,
    bool offline,
    IconData icon,
    bool large,
    int n,
  ) {
    final s = c.stateJson;
    final chosen = [
      for (final k in w.points ?? [for (var i = 1; i <= n; i++) 'on$i'])
        if (RegExp(r'^on(\d+)$').firstMatch(k) case final m? when int.parse(m.group(1)!) <= n) int.parse(m.group(1)!),
    ];
    final ons = [for (final i in chosen) _value('on$i', s) == true];
    final count = ons.where((x) => x).length;
    final can = level.canControl && !offline;
    final faults = (s ?? const {}).entries
        .where((e) => RegExp(r'^in\d+Fault$').hasMatch(e.key) && e.value == true)
        .length;
    void open() => openDevice(context, c, hub: widget.hub);
    // Ikona: wszystkie wybrane kanały razem (gdy wybrano wszystkie - jednym `on`).
    final VoidCallback? all = can
        ? () => _send(c, chosen.length == n ? {'on': count == 0} : {for (final i in chosen) 'on$i': count == 0}, {
            for (final i in chosen) 'on$i': count == 0,
          })
        : null;
    // Odliczanie w hubie (pkt 11): najbliższe na kafelku, przytrzymanie - nowe z wyborem kanału.
    final timers = widget.hub.timersFor(c.device.id);
    final timer = timers?.forDevice(c.device.id).firstOrNull;
    return TileShell(
      icon: icon,
      title: w.label ?? c.device.name,
      secondary: _secondary(
        s,
        '$count z ${chosen.length} włączone${timer == null ? '' : ' · ${timerShort(timer, DateTime.now())}'}',
      ),
      onLongPress: timers != null && can
          ? () => setOutputTimer(context, controller: c, timers: timers, channels: n)
          : null,
      active: count > 0,
      large: large,
      offline: offline,
      color: w.color,
      iconSize: w.iconSize,
      badge: s?['overheatOff'] == true
          ? const TileBadge('PRZEGRZANIE', TileBadgeKind.error)
          : faults > 0
          ? const TileBadge('USTERKA WEJŚCIA', TileBadgeKind.error)
          : s?['overheat'] == true
          ? const TileBadge('GORĄCO', TileBadgeKind.heat)
          : null,
      iconKey: Key('dash-toggle-${w.id}'),
      onIcon: _tapAction(
        w.iconTap ?? 'toggle',
        toggle: _confirmed(w.label ?? c.device.name, all),
        details: open,
        device: open,
      ),
      onTap: _tapAction(
        w.tap ?? 'device',
        toggle: _confirmed(w.label ?? c.device.name, all),
        details: open,
        device: open,
      ),
      body: _Channels(
        widgetId: w.id,
        channels: chosen,
        names: [for (final i in chosen) channelName(c, _desc, 'on$i')],
        on: ons,
        compact: w.size == WidgetSize.s1x1 && w.w == null,
        rows: large ? 2 : 1,
        onToggle: can ? (i) => _send(c, {'on$i': !ons[chosen.indexOf(i)]}, {'on$i': !ons[chosen.indexOf(i)]}) : null,
      ),
    );
  }

  /// Szczegóły punktu: pełna kontrolka, wykres 24 h (gdy punkt ma historię) i przejście do urządzenia.
  void _showDetails(BuildContext context, DeviceController<Object?, Object?> c, DataPoint p, AccessLevel level) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => ListenableBuilder(
        listenable: c,
        builder: (ctx, _) {
          final s = c.stateJson;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    leading: Icon(dashWidgetIcon(w, widget.hub)),
                    title: Text(w.label ?? p.name, style: Theme.of(ctx).textTheme.titleMedium),
                    subtitle: Text(c.device.name),
                  ),
                  PointTile(
                    point: p,
                    value: p.valueIn(s),
                    enabled: canSet(level, p) && s != null && c.live,
                    onSet: (v) async {
                      final r = await c.sendJson(p.setFor(v));
                      if (ctx.mounted) showSendErrors(ctx, r.errors);
                    },
                  ),
                  if (p.history != null && widget.history != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: SizedBox(
                        height: 160,
                        child: TileChart(
                          series: [(deviceId: c.device.id, point: p, line: 'smooth')],
                          history: widget.history,
                          rangeSwitch: true,
                        ),
                      ),
                    ),
                  ListTile(
                    key: const Key('tileOpenDevice'),
                    leading: const Icon(Icons.tune),
                    title: const Text('Urządzenie i ustawienia'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.pop(ctx);
                      openDevice(context, c, hub: widget.hub);
                    },
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Napis stanu dwustanowego punktu: wejścia (pkt 10.1), grzanie, reszta tak / nie.
/// `chNOffIn` / `chNWait` kanału punktu `onN` (pkt 10.1), gdy odlicza.
int? _channelLeft(Json? state, String key, String suffix) {
  final m = RegExp(r'^on(\d+)$').firstMatch(key);
  final v = m == null ? null : state?['ch${m.group(1)}$suffix'];
  return v is num && v > 0 ? v.toInt() : null;
}

String _statusLabel(DataPoint p, Object? v, [Object? config]) {
  if (v is! bool) return p.format(v);
  if (RegExp(r'^in(\d+)$').firstMatch(p.key) case final m?) {
    // Rodzaj wejścia z Config (pkt 10.1, firmware 1.4): „otwarte”, „ruch”, „zalanie!”…
    final k = int.parse(m.group(1)!);
    if (config is LightConfig && (config.hasIndicator || config.hasTempLimits) && k <= config.inputs.length) {
      final text = config.inputs[k - 1].kind.stateText(v);
      return text[0].toUpperCase() + text.substring(1);
    }
    return v ? 'Zwarte' : 'Rozwarte';
  }
  if (p.key == 'overheat') return v ? 'Za gorąco' : 'W normie';
  return switch (p.key) {
    'heating' => v ? 'Grzeje' : 'Nie grzeje',
    'cloud' => v ? 'Połączone' : 'Brak połączenia',
    _ => v ? 'Tak' : 'Nie',
  };
}

/// Ikona widżetu: wybrana (`icon`), dla całego urządzenia - ikona urządzenia, inaczej domyślna dla punktu.
IconData dashWidgetIcon(DashWidget w, DeviceHub hub) {
  final chosen = appIcon(w.icon);
  if (chosen != null) return chosen.icon;
  // Zegar: temperatura pokoju z ikoną pogody z zegara (pkt 10.2).
  final dev = w.device == null ? null : hub.device(w.device!);
  if (dev?.type == DeviceType.clock && w.point == 'temp') {
    final o = hub.controller(dev!.id)?.stateJson?['outdoor'];
    if (o is Map && o['icon'] is num) return weatherIconAt(o['icon'], day: o['day'] != false);
  }
  if (w.device != null && (w.view == WidgetView.thermostat || w.point == 'on')) {
    final own = appIcon(DeviceIcons.instance.of(w.device!));
    if (own != null) return own.icon;
  }
  final type = w.device == null ? null : hub.device(w.device!)?.type;
  return appIcon(widgetIconKey(view: w.view, point: w.point, type: type))!.icon;
}

enum TileBadgeKind { heat, cool, error }

/// Siatka pozycji kafelka `values`: tyle kolumn, ile się mieści (min. ~76 px), wierszy tyle, ile pozwala wysokość
/// (min. ~30 px) - w jednym wierszu kafelka wszystko w linii; treść komórek zmniejsza się, nie wychodzi poza kafelek.
class _ValueGrid extends StatelessWidget {
  const _ValueGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final n = children.length;
      final rowsFit = box.maxHeight.isFinite ? math.max(1, box.maxHeight ~/ 30) : n;
      var cols = (box.maxWidth ~/ 76).clamp(1, n);
      if ((n / cols).ceil() > rowsFit) cols = (n / rowsFit).ceil();
      final rows = (n / cols).ceil();
      return Column(
        children: [
          for (var r = 0; r < rows; r++)
            Expanded(
              child: Row(
                children: [
                  for (var k = 0; k < cols; k++)
                    Expanded(child: r * cols + k < n ? children[r * cols + k] : const SizedBox.shrink()),
                ],
              ),
            ),
        ],
      );
    },
  );
}

/// Plakietka w rogu kafelka (GRZEJE, MRÓZ, USTERKA…).
class TileBadge {
  const TileBadge(this.text, this.kind);

  final String text;
  final TileBadgeKind kind;
}

/// Kolor plakietki grzania - ten sam pomarańcz co akcent aplikacji.
const tileHeatColor = Color(0xFFE8590C);

/// Wspólny wygląd kafelka: ikona-przycisk (akcja główna), nazwa, druga linia, plakietka, treść na dole.
/// Włączony kafelek ([active]) ma tło w kolorze akcentu (pomarańcz z motywu) albo w kolorze [color] (pkt 13.1).
/// Niski kafelek (jeden wiersz siatki 4, 64 px): wszystko w jednej linii, treść (np. suwak) obok nazwy.
class TileShell extends StatelessWidget {
  const TileShell({
    super.key,
    required this.icon,
    required this.title,
    this.secondary,
    this.active = false,
    this.onIcon,
    this.iconKey,
    this.onTap,
    this.onLongPress,
    this.badge,
    this.body,
    this.fillBody = false,
    this.large = false,
    this.dimmed = false,
    this.offline = false,
    this.busy = false,
    this.color,
    this.iconSize,
  });

  final IconData icon;
  final String title;
  final String? secondary;
  final bool active;

  /// Akcja ikony; null = ikona tylko pokazuje stan (dotyk jak w reszcie kafelka).
  final VoidCallback? onIcon;
  final Key? iconKey;
  final VoidCallback? onTap;

  /// Przytrzymanie kafelka lub ikony (np. „wyłącz za…”).
  final VoidCallback? onLongPress;
  final TileBadge? badge;
  final Widget? body;

  /// Treść wypełnia resztę kafelka (wykres, pokrętło); inaczej przylega do dołu.
  final bool fillBody;

  /// Kafelek na dwa wiersze dawnej siatki - większa ikona (w siatce 4 decyduje wysokość).
  final bool large;
  final bool dimmed;
  final bool offline;

  /// Akcja w toku (kółko w ikonie).
  final bool busy;

  /// `amber|blue|green|red|purple|grey`; null / `auto` - akcent motywu.
  final String? color;

  /// `s|m|l|auto`.
  final String? iconSize;

  static final _schemes = <(String, Brightness), ColorScheme>{};

  /// Kolory aktywnego kafelka dla nazwanego koloru (z tego samego wzoru co motyw aplikacji).
  static ColorScheme schemeFor(String? color, ThemeData theme) {
    if (color == null || color == 'auto') return theme.colorScheme;
    return _schemes.putIfAbsent((
      color,
      theme.brightness,
    ), () => ColorScheme.fromSeed(seedColor: namedColor(color, theme.colorScheme), brightness: theme.brightness));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) => _build(context, box));
  }

  Widget _build(BuildContext context, BoxConstraints box) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final t = theme.textTheme;
    final acc = schemeFor(color, theme);
    final bg = active ? acc.primaryContainer : cs.surfaceContainerHigh;
    final fg = active ? acc.onPrimaryContainer : cs.onSurface;
    final muted = fg.withValues(alpha: 0.72);
    final tiny = box.maxHeight < 90;
    final size = switch (iconSize) {
      's' => 30.0,
      'm' => 40.0,
      'l' => 56.0,
      _ => tiny ? 36.0 : (large || box.maxHeight >= 200 ? 52.0 : 40.0),
    };
    final iconBox = tiny ? math.min(size, box.maxHeight - 16) : size;
    final iconButton = Material(
      key: iconKey,
      shape: const CircleBorder(),
      color: active ? acc.primary : cs.surface,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onIcon ?? onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onLongPress,
        child: SizedBox.square(
          dimension: iconBox,
          child: busy
              ? Padding(
                  padding: EdgeInsets.all(iconBox / 4),
                  child: CircularProgressIndicator(strokeWidth: 2, color: active ? acc.onPrimary : cs.primary),
                )
              : Icon(icon, size: iconBox * 0.55, color: active ? acc.onPrimary : cs.onSurfaceVariant),
        ),
      ),
    );
    final b = badge;
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: t.titleSmall?.copyWith(color: fg, fontWeight: FontWeight.w600),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (secondary != null)
          Text(
            secondary!,
            style: t.bodySmall?.copyWith(color: muted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
    final extras = [
      if (offline) Icon(Icons.cloud_off, size: 16, color: muted),
      if (b != null)
        // Najwyżej 40% szerokości kafelka - na wąskim kafelku napis się skraca, nazwa zostaje.
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: box.maxWidth * 0.4),
          child: Container(
            margin: const EdgeInsets.only(left: 4),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: switch (b.kind) {
                TileBadgeKind.heat => tileHeatColor,
                TileBadgeKind.cool => const Color(0xFF1C6FB8),
                TileBadgeKind.error => cs.error,
              },
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              b.text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.labelSmall?.copyWith(
                color: b.kind == TileBadgeKind.error ? cs.onError : Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 10,
              ),
            ),
          ),
        ),
    ];
    final Widget content;
    final narrow = !tiny && box.maxWidth < 120;
    if (narrow) {
      // Wąski, wysoki kafelek (1×2, 1×4): ikona u góry, nazwa i stan wyśrodkowane, treść (pasek) wypełnia środek.
      content = Column(
        children: [
          iconButton,
          const SizedBox(height: 4),
          Text(
            title,
            textAlign: TextAlign.center,
            style: t.labelMedium?.copyWith(color: fg, fontWeight: FontWeight.w600),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (body != null) ...[
            const SizedBox(height: 6),
            Expanded(
              child: fillBody
                  ? Center(child: FractionallySizedBox(widthFactor: 0.6, child: body!))
                  : Align(
                      alignment: Alignment.bottomCenter,
                      child: DefaultTextStyle.merge(
                        style: TextStyle(color: fg),
                        child: body!,
                      ),
                    ),
            ),
          ] else
            const Spacer(),
          if (secondary != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                secondary!,
                textAlign: TextAlign.center,
                style: t.labelSmall?.copyWith(color: muted),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          if (extras.isNotEmpty) Row(mainAxisAlignment: MainAxisAlignment.center, children: extras),
        ],
      );
    } else if (tiny && box.maxWidth < 130) {
      // Kafelek 1×1: sama ikona na środku (nazwa w podpowiedzi i w ustawieniach).
      content = Tooltip(
        message: secondary == null ? title : '$title · $secondary',
        child: Center(child: iconButton),
      );
    } else if (tiny) {
      // Jeden wiersz: ikona, nazwa, treść obok (gdy jest miejsce), plakietka.
      final inline = body != null && box.maxWidth >= 240;
      content = Row(
        children: [
          iconButton,
          const SizedBox(width: 8),
          if (inline) ...[
            Flexible(child: texts),
            const SizedBox(width: 8),
            Expanded(
              child: DefaultTextStyle.merge(
                style: TextStyle(color: fg),
                child: body!,
              ),
            ),
          ] else
            Expanded(child: texts),
          ...extras,
        ],
      );
    } else if (body == null) {
      // Bez treści na dole: ikona u góry, nazwa i stan na dole (jak kafelki Apple Home) - bez pustego środka.
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [iconButton, const Spacer(), ...extras]),
          const Spacer(),
          texts,
        ],
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              iconButton,
              const SizedBox(width: 10),
              Expanded(child: texts),
              ...extras,
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: fillBody
                ? body!
                : Align(
                    alignment: Alignment.bottomLeft,
                    child: DefaultTextStyle.merge(
                      style: TextStyle(color: fg),
                      child: body!,
                    ),
                  ),
          ),
        ],
      );
    }
    return Opacity(
      opacity: dimmed ? 0.55 : 1,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(tiny ? 16 : 20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          // Komputer: prawy przycisk myszy = przytrzymanie (timery, menu kafelka).
          onSecondaryTap: onLongPress,
          child: Padding(
            padding: tiny
                ? const EdgeInsets.symmetric(horizontal: 10, vertical: 8)
                : const EdgeInsets.fromLTRB(10, 10, 10, 8),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// Wartość dużą cyfrą, dopasowana do miejsca.
class _BigValue extends StatelessWidget {
  const _BigValue({required this.text, required this.large});

  final String text;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return FittedBox(
      alignment: Alignment.bottomLeft,
      fit: BoxFit.scaleDown,
      child: Text(
        text,
        style: (large ? t.displaySmall : t.headlineMedium)?.copyWith(
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

/// Przyciski kanałów węzła; [compact] - same numery (kafelek 1×1).
class _Channels extends StatelessWidget {
  const _Channels({
    required this.widgetId,
    this.channels,
    required this.names,
    required this.on,
    this.enabled,
    required this.compact,
    required this.rows,
    required this.onToggle,
  });

  final String widgetId;

  /// Numery kanałów (od 1) w kolejności przycisków; null = 1..n.
  final List<int>? channels;
  final List<String> names;
  final List<bool> on;

  /// Które przyciski działają (grupa: wyjście bez połączenia albo bez `control` - wyszarzone); null = wszystkie.
  final List<bool>? enabled;
  final bool compact;
  final int rows;
  final void Function(int channel)? onToggle;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final nums = channels ?? [for (var i = 1; i <= names.length; i++) i];
    Widget button(int i) => Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        key: Key('dash-ch-$widgetId-${nums[i - 1]}'),
        color: on[i - 1] ? cs.primary : cs.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onToggle == null || enabled?[i - 1] == false ? null : () => onToggle!(nums[i - 1]),
          child: SizedBox(
            height: compact ? 28 : 34,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  compact ? '${nums[i - 1]}' : names[i - 1],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.labelMedium?.copyWith(
                    color: on[i - 1] ? cs.onPrimary : cs.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final n = names.length;
    final perRow = rows > 1 && !compact ? (n / 2).ceil() : n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var r = 0; r * perRow < n; r++)
          Row(
            children: [
              for (var i = r * perRow + 1; i <= math.min(n, (r + 1) * perRow); i++)
                Expanded(child: enabled?[i - 1] == false ? Opacity(opacity: 0.4, child: button(i)) : button(i)),
            ],
          ),
      ],
    );
  }
}

class _StepperBody extends StatelessWidget {
  const _StepperBody({
    required this.point,
    required this.value,
    required this.enabled,
    required this.onSet,
    this.compact = false,
  });

  final DataPoint point;
  final Object? value;
  final bool enabled;
  final ValueChanged<Object?> onSet;

  /// Same przyciski − / + (wartość jest gdzie indziej, np. w drugiej linii termostatu).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = point;
    final v = value is num ? (value as num).toDouble() : null;
    final step = p.step ?? 1;
    Object? next(int dir) {
      final x = snapToStep(v! + dir * step, step);
      final c = x.clamp(p.min ?? double.negativeInfinity, p.max ?? double.infinity);
      return step % 1 == 0 ? c.round() : c;
    }

    final can = enabled && v != null;
    final style = compact
        ? IconButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.surface,
            foregroundColor: Theme.of(context).colorScheme.onSurface,
          )
        : null;
    final minus = IconButton.filledTonal(
      style: style,
      onPressed: can ? () => onSet(next(-1)) : null,
      icon: const Icon(Icons.remove),
    );
    final plus = IconButton.filledTonal(
      style: style,
      onPressed: can ? () => onSet(next(1)) : null,
      icon: const Icon(Icons.add),
    );
    if (compact) return Row(mainAxisSize: MainAxisSize.min, children: [minus, plus]);
    return Row(
      children: [
        minus,
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(p.format(value), style: Theme.of(context).textTheme.headlineSmall),
          ),
        ),
        plus,
      ],
    );
  }
}

/// Scena (`sceneId`): ikona uruchamia; z hubem wykonuje ją hub, bez huba aplikacja wysyła akcje po kolei.
class _SceneTile extends StatefulWidget {
  const _SceneTile({required this.widget, required this.hub, required this.icon});

  final DashWidget widget;
  final DeviceHub hub;
  final IconData icon;

  @override
  State<_SceneTile> createState() => _SceneTileState();
}

class _SceneTileState extends State<_SceneTile> {
  bool _running = false;

  Future<void> _run(Scene scene) async {
    unawaited(HapticFeedback.selectionClick());
    setState(() => _running = true);
    final problems = await widget.hub.runScene(scene);
    if (!mounted) return;
    setState(() => _running = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(problems.isEmpty ? 'Wykonano „${widget.widget.label ?? scene.name}”.' : problems.join('\n')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.widget;
    final large = w.size.rows > 1;
    final scene = w.sceneId == null ? null : widget.hub.scene(w.sceneId!);
    if (scene == null) {
      return TileShell(
        icon: widget.icon,
        title: w.label ?? 'Scena',
        secondary: 'Scena usunięta albo niedostępna',
        dimmed: true,
        large: large,
      );
    }
    // Bez huba: kroki, których nie mogę wykonać (brak urządzenia albo poziomu).
    final blocked = [
      for (final a in scene.actions)
        if (a.isSet &&
            (widget.hub.controller(a.device!) == null ||
                !widget.hub.accessFor(a.device!).atLeast(requiredLevelFor(a.set!))))
          a,
    ];
    final steps = scene.actions.where((a) => a.isSet).length;
    final all = steps > 0 && blocked.length == steps;
    final can = !_running && !all && scene.actions.isNotEmpty;
    return TileShell(
      icon: widget.icon,
      title: w.label ?? scene.name,
      secondary: _running
          ? 'Wykonuję…'
          : blocked.isEmpty
          ? 'Scena · $steps ${steps == 1 ? 'krok' : 'kroki'}'
          : all
          ? 'Brak dostępu'
          : 'Część kroków bez dostępu',
      active: _running,
      busy: _running,
      dimmed: all,
      large: large,
      iconKey: Key('scene-${w.id}'),
      onIcon: can ? () => _run(scene) : null,
      onTap: can ? () => _run(scene) : null,
    );
  }
}

/// Linia wykresu (ostatnie 24 h).
class SparklinePainter extends CustomPainter {
  SparklinePainter(this.data, this.color);

  final List<HistoryPoint> data;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final t0 = data.first.at.millisecondsSinceEpoch.toDouble();
    final span = math.max(1.0, data.last.at.millisecondsSinceEpoch - t0);
    final lo = data.map((p) => p.value).reduce(math.min), hi = data.map((p) => p.value).reduce(math.max);
    final range = hi - lo < 0.1 ? 1.0 : hi - lo;
    final path = Path();
    for (final (i, p) in data.indexed) {
      final x = (p.at.millisecondsSinceEpoch - t0) / span * size.width;
      final y = size.height - (p.value - lo) / range * (size.height - 4) - 2;
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    // Pole pod linią, potem linia i kropka na ostatnim odczycie.
    final area = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(area, Paint()..color = color.withValues(alpha: 0.14));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
    final last = data.last;
    canvas.drawCircle(
      Offset(size.width, size.height - (last.value - lo) / range * (size.height - 4) - 2),
      3,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(SparklinePainter old) => old.data != data || old.color != color;
}

/// Krótki opis Set do list (np. „mode = auto, on = nie”).
String describeSet(Json set, [String prefix = '']) => [
  for (final e in set.entries)
    if (e.value is Map)
      describeSet((e.value as Map).cast<String, dynamic>(), '$prefix${e.key}.')
    else
      '${fallbackPoint('$prefix${e.key}').name} = ${switch (e.value) {
        true => 'tak',
        false => 'nie',
        final String s => optionLabel(s),
        final v => '$v',
      }}',
].join(', ');

/// Ikona pogody z `outdoor.icon`: numer ikony termostatu (1-9, `WeatherManager`) albo kod OpenWeatherMap (200-804).
IconData weatherIcon(Object? code) => switch (_weatherKind(code)) {
  1 => Icons.wb_sunny_outlined,
  2 => Icons.wb_cloudy_outlined,
  3 => Icons.cloud_outlined,
  4 || 5 => Icons.water_drop_outlined,
  6 => Icons.thunderstorm_outlined,
  7 => Icons.ac_unit,
  8 => Icons.foggy,
  9 => Icons.air,
  _ => Icons.wb_sunny_outlined,
};

String weatherLabel(Object? code) => switch (_weatherKind(code)) {
  1 => 'Bezchmurnie',
  2 => 'Małe zachmurzenie',
  3 => 'Pochmurno',
  4 => 'Deszcz',
  5 => 'Mżawka',
  6 => 'Burza',
  7 => 'Śnieg',
  8 => 'Mgła',
  9 => 'Wiatr',
  _ => 'Pogoda',
};

/// Ikona pogody z nocą (`day: false` - księżyc zamiast słońca przy bezchmurnym i małym zachmurzeniu).
IconData weatherIconAt(Object? code, {bool day = true}) => switch (_weatherKind(code)) {
  1 when !day => Icons.nightlight_outlined,
  2 when !day => Icons.nights_stay_outlined,
  _ => weatherIcon(code),
};

/// Kolor poziomu jakości powietrza (European AQI, poziomy z huba).
Color aqiColor(String? level) => switch (level) {
  'dobra' => const Color(0xFF2E9E4F),
  'umiarkowana' => const Color(0xFF8BBF3A),
  'średnia' => const Color(0xFFE0B400),
  'zła' => const Color(0xFFE07A1F),
  'bardzo zła' => const Color(0xFFD03A2F),
  'fatalna' => const Color(0xFF7D2A8C),
  _ => Colors.grey,
};

/// Prognoza huba w kafelku: szeroki - pasek godzin (co 3 h) i dni, wąski - dni w wierszach; tyle, ile się mieści.
/// Nad nią wiersze słońca i księżyca ([astro]) oraz powietrza ([air]), gdy zostaje miejsce na prognozę.
class HubForecastView extends StatelessWidget {
  const HubForecastView({super.key, this.forecast, this.astro, this.air, this.now});

  final HubForecast? forecast;
  final HubAstro? astro;
  final HubAir? air;

  /// Do testów; null = teraz.
  final DateTime? now;

  static String _deg(double? v) => v == null ? '–' : '${v.round()}°';

  static const _lineH = 20.0;

  /// „06:41–16:12 · 86% · pełnia za 3 dni”.
  Widget? _astroLine(BuildContext context, DateTime at) {
    final a = astro;
    if (a == null || (a.sunrise == null && a.moonIllum == null)) return null;
    final t = Theme.of(context).textTheme.labelMedium;
    final today = DateTime(at.year, at.month, at.day);
    final toFull = a.fullMoon?.difference(today).inDays;
    final full = toFull == 0
        ? ' · pełnia'
        : (toFull != null && toFull > 0 && toFull <= 3 ? ' · pełnia za $toFull d' : '');
    return Row(
      key: const Key('astroLine'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (a.sunrise != null && a.sunset != null) ...[
          const Icon(Icons.wb_twilight, size: 16),
          const SizedBox(width: 4),
          Text('${a.sunrise}–${a.sunset}', style: t),
          const SizedBox(width: 10),
        ],
        if (a.moonIllum != null) ...[
          const Icon(Icons.nightlight_outlined, size: 16),
          const SizedBox(width: 4),
          Text('${a.moonIllum}%$full', style: t),
        ],
      ],
    );
  }

  /// „● AQI 38 umiarkowana · UV 2 · pyłki niskie (trawy)”.
  Widget? _airLine(BuildContext context) {
    final a = air;
    if (a == null || a.aqi == null) return null;
    final t = Theme.of(context).textTheme.labelMedium;
    final pollen = a.pollenLevel != null && a.pollenLevel != 'brak'
        ? ' · pyłki ${a.pollenLevel}${a.topPollen == null ? '' : ' (${a.topPollen})'}'
        : '';
    return Row(
      key: const Key('airLine'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: aqiColor(a.aqiLevel), shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          'AQI ${a.aqi}${a.aqiLevel == null ? '' : ' ${a.aqiLevel}'}'
          '${a.uv == null ? '' : ' · UV ${a.uv!.round()}'}$pollen',
          style: t,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final at = now ?? DateTime.now();
    final lines = [?_astroLine(context, at), ?_airLine(context)];
    final f = forecast;
    final hasForecast = f != null && (f.daily.isNotEmpty || f.hourly.isNotEmpty);
    return LayoutBuilder(
      builder: (context, box) {
        // Wiersze tylko, gdy zostaje miejsce na prognozę (wąsko - dwa dni, szeroko - jeden pasek).
        final minForecast = !hasForecast ? 0.0 : (box.maxWidth < 220 ? 48.0 : 60.0);
        var k = 0;
        while (k < lines.length && box.maxHeight - (k + 1) * _lineH >= minForecast) {
          k++;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final l in lines.take(k))
              SizedBox(
                height: _lineH,
                child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: l),
              ),
            if (hasForecast) Expanded(child: LayoutBuilder(builder: (context, box) => _forecast(context, box, f, at))),
          ],
        );
      },
    );
  }

  Widget _forecast(BuildContext context, BoxConstraints box, HubForecast forecast, DateTime at) {
    final days = forecast.daysFrom(at);
    final hours = [
      for (final (i, h) in forecast.hoursFrom(at).indexed)
        if (i % 3 == 0) h,
    ];
    final t = Theme.of(context).textTheme;
    final muted = DefaultTextStyle.of(context).style.color?.withValues(alpha: 0.72);
    String dayName(DateTime d) {
      final today = DateTime(at.year, at.month, at.day);
      return DateTime(d.year, d.month, d.day) == today ? 'Dziś' : dayShort(d.weekday);
    }

    Widget cell(String top, int? icon, String bottom, {bool day = true, String? extra}) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(top, style: t.labelSmall?.copyWith(color: muted)),
          Icon(weatherIconAt(icon, day: day), size: 20),
          Text(bottom, style: t.labelMedium?.copyWith(fontWeight: FontWeight.w600)),
          if (extra != null) Text(extra, style: t.labelSmall?.copyWith(color: muted)),
        ],
      ),
    );

    if (box.maxHeight < 36 || (days.isEmpty && hours.isEmpty)) return const SizedBox.shrink();
    if (box.maxWidth < 220) {
      // Wąski kafelek: dni w wierszach.
      final n = math.min(days.length, (box.maxHeight / 24).floor());
      return Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          for (final d in days.take(n))
            SizedBox(
              height: 24,
              child: Row(
                children: [
                  SizedBox(width: 36, child: Text(dayName(d.date), style: t.labelMedium)),
                  Icon(weatherIconAt(d.icon), size: 18),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text('${_deg(d.tMax)} / ${_deg(d.tMin)}', style: t.labelMedium),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }
    final perRow = math.max(1, (box.maxWidth / 52).floor());
    final rowH = box.maxHeight >= 150 ? 72.0 : 60.0;
    final both = hours.isNotEmpty && days.isNotEmpty && box.maxHeight >= rowH * 2 + 8;
    Widget row(List<Widget> cells) => SizedBox(
      height: rowH,
      child: Row(children: [for (final c in cells) Expanded(child: c)]),
    );
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (both || days.isEmpty)
          row([
            for (final h in hours.take(perRow))
              cell(
                '${h.ts.hour.toString().padLeft(2, '0')}:00',
                h.icon,
                _deg(h.t),
                day: h.ts.hour >= 6 && h.ts.hour < 20,
                extra: rowH > 60 && (h.pp ?? 0) >= 30 ? '${h.pp}%' : null,
              ),
          ]),
        if (both) const SizedBox(height: 8),
        if (days.isNotEmpty)
          row([
            for (final d in days.take(perRow))
              cell(
                dayName(d.date),
                d.icon,
                '${_deg(d.tMax)} ${_deg(d.tMin)}',
                extra: rowH > 60 && (d.pp ?? 0) >= 30 ? '${d.pp}%' : null,
              ),
          ]),
      ],
    );
  }
}

int _weatherKind(Object? code) {
  if (code is! num) return 0;
  final id = code.toInt();
  if (id >= 1 && id <= 9) return id;
  if (id >= 200 && id < 300) return 6;
  if (id >= 300 && id < 400) return 5;
  if (id >= 500 && id < 600) return 4;
  if (id >= 600 && id < 700) return 7;
  if (id == 771 || id == 781) return 9;
  if (id >= 700 && id < 800) return 8;
  if (id == 800) return 1;
  if (id == 801 || id == 802) return 2;
  if (id >= 803) return 3;
  return 0;
}
