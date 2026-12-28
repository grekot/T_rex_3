// Półka: grupy klocków do wstawienia, z wartościami z tego domu. Czysty Dart (rysuje edytor).

import '../models/calc.dart';
import '../models/describe.dart';
import '../models/hub_var.dart';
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
    final OvalBlock b => b.clone(fresh: true),
    final CondBlock b => b.clone(fresh: true),
    final StepBlock b => b.clone(fresh: true),
  };
}

/// Najdłuższa przerwa (s), którą telefon odczeka w scenie bez huba.
const maxPhoneDelay = 60;

class ShelfGroup {
  const ShelfGroup(this.name, this.color, this.items, {this.hint});

  final String name;
  final BlockColor color;
  final List<ShelfItem> items;

  /// Zdanie pod przyciskiem, gdy grupa nie ma jeszcze klocków.
  final String? hint;
}

/// Klocki zmiennych z tego domu; [newest] - świeżo utworzona, na wszystkich klockach swojego typu.
ShelfGroup variableGroup(BlockCatalog c, {bool scene = false, String? newest}) {
  final all = [...?c.vars]..sort((a, b) => (a.id == newest ? 0 : 1).compareTo(b.id == newest ? 0 : 1));
  final flags = [...all.where((v) => !v.number)];
  final flag = flags.firstOrNull?.id, count = all.where((v) => v.number).firstOrNull?.id;
  return ShelfGroup(
    'Zmienne',
    BlockColor.variable,
    [
      if (!scene) ...[
        if (flag != null) ShelfItem(EventBlock({'var': flag, 'eq': true})),
        if (count != null) ShelfItem(EventBlock({'var': count, 'gte': 5})),
      ],
      if (flag != null) ...[
        ShelfItem(VarStep({'var': flag, 'set': true})),
        ShelfItem(VarStep({'var': flag, 'toggle': true})),
      ],
      if (count != null) ...[
        ShelfItem(VarStep({'var': count, 'set': 0})),
        ShelfItem(VarStep({'var': count, 'add': 1})),
      ],
      if (flag != null) ShelfItem(LeafCond({'var': flag, 'eq': true})),
      if (count != null) ShelfItem(CmpCond(ValueBlock.variable(count), 'gt', 0)),
      if (flags.length > 1)
        ShelfItem(
          CmpCond(ValueBlock.variable(flags[0].id), 'eq', true, other: ValueBlock.variable(flags[1].id)),
          requires: calcFeature,
        ),
      for (final v in all.where((v) => v.number).take(8)) ShelfItem(ValueBlock.variable(v.id)),
      for (final v in flags.take(8)) ShelfItem(ValueBlock.variable(v.id), requires: calcFeature),
    ],
    hint: all.isEmpty
        ? 'Zmienna pamięta jedną wartość dla wszystkich automatyk i scen, np. „Goście” (tak / nie) albo '
              '„Ile razy otwarto drzwi” (liczba).'
        : null,
  );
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
/// [scene] - półka do sceny (bez „Kiedy”), [sceneId] - ta scena, żeby nie uruchamiała sama siebie. Bez huba ([hub])
/// scenę wykonuje telefon, a on umie tylko ustawić urządzenie, chwilę poczekać i uruchomić inną scenę.
List<ShelfGroup> shelfGroups(
  BlockCatalog c, {
  Set<String> features = const {},
  String timer = 'Timer 1',
  bool scene = false,
  String? sceneId,
  bool hub = true,
  String? newVar,
}) {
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
  // „czekaj, aż” na przykład: czujka przestanie widzieć ruch.
  final still = states
      .where((p) => p.device.id == sensorInput?.device.id && p.point.key == sensorInput?.point.key)
      .firstOrNull;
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
  // Drugi pomiar tego samego rodzaju, np. temperatura na dworze.
  final second = samples.values.skip(1).where((p) => p.point.unit == measured?.point.unit).firstOrNull;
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

  final otherScene = c.scenes.where((s) => s.id != sceneId).firstOrNull?.id ?? '';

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
      ShelfItem(event({'event': ''}), requires: 'event'),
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
      ShelfItem(
        WaitStep(LeafCond(still == null ? stateJson(state) : {...stateJson(still), 'eq': false}), {
          'for': 60,
          'timeout': 1800,
        }),
        requires: 'wait',
      ),
    ]),
    ShelfGroup('Logika', BlockColor.logic, [
      ShelfItem(IfStep(null, [])),
      ShelfItem(IfStep(null, [], otherwise: [])),
      ShelfItem(RepeatStep(3, []), requires: 'repeat'),
      ShelfItem(LeafStep({'stop': true}), requires: 'stop'),
    ]),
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
      ShelfItem(JoinCond(null, null)),
      ShelfItem(JoinCond(null, null, any: true), requires: 'any'),
      ShelfItem(NotCond(null), requires: 'not'),
      ShelfItem(CmpCond(sample(), 'gt', 20)),
      ShelfItem(CmpCond(sample(), 'lt', 20)),
      ShelfItem(CmpCond(sample(), 'eq', 20)),
      ShelfItem(
        CmpCond(sample(), 'lt', 20, other: ValueBlock(second?.device.id ?? '', second?.point.key ?? '')),
        requires: 'cmpPoint',
      ),
      for (final op in calcOps) ShelfItem(CalcBlock.fresh(op), requires: calcFeature),
    ]),
    if (features.contains(varFeature)) variableGroup(c, scene: scene, newest: newVar),
    ShelfGroup(hub && features.contains('event') ? 'Sceny i sygnały' : 'Sceny', BlockColor.scene, [
      step({'scene': otherScene}),
      if (hub) ShelfItem(LeafStep({'event': ''}), requires: 'event'),
    ]),
    ShelfGroup('Wiadomości', BlockColor.note, [
      step({'notify': 'Okno jest otwarte', 'level': 'info'}),
      step({'log': scene ? 'Scena zadziałała' : 'Reguła zadziałała'}),
    ]),
  ];
  if (!hub) {
    return [
      groups.firstWhere((g) => g.color == BlockColor.device),
      ShelfGroup('Czas', BlockColor.time, [
        step({'delay': 5}),
        step({'delay': maxPhoneDelay}),
      ]),
      groups.firstWhere((g) => g.color == BlockColor.scene),
    ];
  }
  return [
    for (final g in groups)
      if (!scene || g.color != BlockColor.event)
        ShelfGroup(g.name, g.color, allowedItems(g.items, features), hint: g.hint),
  ];
}
