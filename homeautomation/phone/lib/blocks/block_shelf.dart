// Półka: grupy klocków do wstawienia, z wartościami z tego domu. Czysty Dart (rysuje edytor).

import '../models/describe.dart';
import '../models/json_utils.dart';
import 'block_catalog.dart';
import 'block_layout.dart' show BlockColor;
import 'block_model.dart';

/// Klocek na półce; [requires] - nazwa z listy `blocks` huba, bez której się nie pokazuje.
class ShelfItem {
  const ShelfItem(this.block, {this.requires});

  final Block block;
  final String? requires;

  /// Świeży egzemplarz do wstawienia.
  Block create() => switch (block) {
    final EventBlock b => b.clone(fresh: true),
    final ValueBlock b => b.clone(fresh: true),
    final CondBlock b => b.clone(fresh: true),
    final StepBlock b => b.clone(fresh: true),
  };
}

class ShelfGroup {
  const ShelfGroup(this.name, this.color, this.items);

  final String name;
  final BlockColor color;
  final List<ShelfItem> items;
}

/// Blokada z planu (pkt 5): blok, którego hub nie zna, wykonałby się źle, więc nie ma go na półce.
List<ShelfItem> allowedItems(List<ShelfItem> items, Set<String> features) => [
  for (final i in items)
    if (i.requires == null || features.contains(i.requires)) i,
];

Json _on(CatalogPoint? p, {Object? value = true, bool toggle = false}) => {
  'device': p?.device.id ?? '',
  'set': setJson((key: p?.point.key ?? 'on', value: value, toggle: toggle)),
};

/// Grupy w kolejności z makiety. [features] - lista `blocks` huba, [timer] - nazwa wpisana na klockach timera.
List<ShelfGroup> shelfGroups(BlockCatalog c, {Set<String> features = const {}, String timer = 'Timer 1'}) {
  EventBlock event(Json j) => EventBlock(j);
  final inputs = c.inputs, states = c.states, numbers = c.numbers, outputs = c.outputs;
  bool contact(CatalogPoint p) => c.isContact(p.device.id, p.point.key);

  Json press(CatalogPoint? p, String press) => {
    'device': p?.device.id ?? '',
    'input': p?.point.key ?? '',
    'press': press,
  };
  final sensorInput = inputs.where(contact).firstOrNull, buttonInput = inputs.where((p) => !contact(p)).firstOrNull;

  // Stan na przykład: najpierw okna, drzwi i czujki, potem reszta.
  final state =
      states.where((p) => p.point.kind == PointKind.status && !RegExp(r'^in\d+$').hasMatch(p.point.key)).firstOrNull ??
      states.firstOrNull;
  Json stateJson(CatalogPoint? p, {int? held}) => {
    'device': p?.device.id ?? '',
    'point': p?.point.key ?? '',
    'eq': p == null ? true : defaultStateValue(p.point),
    'for': ?held,
  };

  int rank(CatalogPoint p) => switch (p.point.key) {
    'temp' => 0,
    'weather.temp' => 1,
    'hum' => 2,
    'weather.rain3h' => 3,
    _ => 4,
  };
  // Po jednym pomiarze każdego rodzaju; pełna lista jest po dotknięciu pola.
  final samples = <String, CatalogPoint>{};
  for (final p in [...numbers]..sort((a, b) => rank(a).compareTo(rank(b)))) {
    samples.putIfAbsent(p.point.key, () => p);
  }
  final measured = samples.values.firstOrNull;
  ValueBlock? sample() => measured == null ? null : ValueBlock(measured.device.id, measured.point.key);

  final switches = [
    for (final p in outputs)
      if (p.point.kind == PointKind.switchKind) p,
  ];
  final toggles = switches.where((p) => canToggle(p.point.key)).toList();
  final settable = [
    for (final p in outputs)
      if (p.point.kind == PointKind.setpoint || p.point.kind == PointKind.select) p,
  ];
  final set = settable.where((p) => p.point.key == 'target').firstOrNull ?? settable.firstOrNull;
  final action = outputs.where((p) => p.point.kind == PointKind.action).firstOrNull;
  final clock = c.bubbleClocks.firstOrNull;

  ShelfItem step(Json j) => ShelfItem(LeafStep(j));
  final groups = [
    ShelfGroup('Kiedy', BlockColor.event, [
      if (sensorInput != null || buttonInput == null) ShelfItem(event(press(sensorInput, 'down'))),
      if (buttonInput != null) ShelfItem(event(press(buttonInput, 'short'))),
      ShelfItem(event({'time': '06:30'})),
      ShelfItem(event({'sun': 'sunset'})),
      ShelfItem(event(stateJson(state, held: 600))),
      ShelfItem(event({'device': measured?.device.id ?? '', 'point': measured?.point.key ?? '', 'lt': 18})),
      ShelfItem(event({'scene': c.scenes.firstOrNull?.id ?? ''})),
      ShelfItem(event({'timer': timer}), requires: 'timer'),
    ]),
    ShelfGroup('Urządzenia', BlockColor.device, [
      step(_on(switches.firstOrNull)),
      step(_on(switches.length > 1 ? switches[1] : switches.firstOrNull, value: false)),
      step(_on(toggles.firstOrNull, toggle: true)),
      if (set != null) step(_on(set, value: defaultSetValue(set.point))),
      if (action != null) step(_on(action)),
      if (clock != null)
        step({
          'device': clock.id,
          'set': {
            'bubble': {'text': 'Obiad!'},
          },
        }),
    ]),
    ShelfGroup('Czas', BlockColor.time, [
      step({'delay': 60}),
      step({'delay': 7200}),
      for (final j in [
        {'timer': timer, 'start': 600},
        {'timer': timer, 'reset': true},
        {'timer': timer, 'cancel': true},
      ])
        ShelfItem(LeafStep(j), requires: 'timer'),
    ]),
    ShelfGroup('Logika', BlockColor.logic, [ShelfItem(IfStep(null, [])), ShelfItem(IfStep(null, [], otherwise: []))]),
    ShelfGroup('Warunki', BlockColor.cond, [
      ShelfItem(LeafCond(stateJson(state))),
      ShelfItem(LeafCond({'sun': 'night'})),
      ShelfItem(LeafCond({'time': '22:00-06:00'})),
      ShelfItem(
        LeafCond({
          'days': [1, 2, 3, 4, 5],
        }),
      ),
      for (final p in samples.values.take(6)) ShelfItem(ValueBlock(p.device.id, p.point.key)),
      if (samples.isEmpty) ShelfItem(ValueBlock('', '')),
    ]),
    ShelfGroup('Operatory', BlockColor.op, [
      ShelfItem(AndCond(null, null)),
      ShelfItem(CmpCond(sample(), 'gt', 20)),
      ShelfItem(CmpCond(sample(), 'lt', 20)),
      ShelfItem(CmpCond(sample(), 'eq', 20)),
    ]),
    ShelfGroup('Sceny', BlockColor.scene, [
      step({'scene': c.scenes.firstOrNull?.id ?? ''}),
    ]),
    ShelfGroup('Wiadomości', BlockColor.note, [
      step({'notify': 'Okno jest otwarte', 'level': 'info'}),
      step({'log': 'Reguła zadziałała'}),
    ]),
  ];
  return [for (final g in groups) ShelfGroup(g.name, g.color, allowedItems(g.items, features))];
}
