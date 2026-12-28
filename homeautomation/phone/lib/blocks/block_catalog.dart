// Co można wybrać w puzlach: urządzenia domu z punktami z `describe`, sceny, nazwy i słowa („jest otwarte”,
// „wykryje ruch”). Bez interfejsu, więc testy i podgląd budują katalog wprost.

import '../controllers/device_controller.dart';
import '../controllers/device_hub.dart';
import '../data/device_store.dart';
import '../models/clock.dart';
import '../models/describe.dart';
import '../models/device_type.dart';
import '../models/home.dart';
import '../models/hub.dart';
import '../models/hub_var.dart';
import '../models/json_utils.dart';
import '../models/light.dart';
import '../models/scene.dart';
import '../models/signals.dart';
import '../ui/dashboard_tiles.dart' show fallbackPoint;
import '../ui/point_controls.dart' show optionLabel;
import '../ui/widget_editor.dart' show pointsOf;
import 'block_model.dart';

/// Punkty huba w regułach: pogoda, słońce i księżyc, powietrze (pkt 11).
const _skyPrefixes = ['weather.', 'astro.', 'air.'];

/// Z opisu huba tylko odczyty pogody, słońca i powietrza; bez opisu - zapasowe wg State huba.
List<DataPoint> hubRulePoints(List<DataPoint> points, Json? state) {
  final sky = [
    for (final p in points)
      if (_skyPrefixes.any(p.key.startsWith) && (p.kind == PointKind.sensor || p.kind == PointKind.status)) p,
  ];
  if (sky.isNotEmpty) return sky;
  final s = state ?? const {};
  return [
    if (s.containsKey('weather'))
      for (final k in ['temp', 'hum', 'wind', 'gust', 'rain3h', 'tMin24h']) fallbackPoint('weather.$k'),
    if (s.containsKey('astro'))
      for (final k in ['moonIllum', 'fullMoonToday']) fallbackPoint('astro.$k'),
    if (s.containsKey('air'))
      for (final k in ['aqi', 'pm25', 'pm10', 'uv']) fallbackPoint('air.$k'),
  ];
}

final _channel = RegExp(r'^on\d*$');
final _input = RegExp(r'^in\d+$');

/// Urządzenie w katalogu.
class CatalogDevice {
  const CatalogDevice({
    required this.id,
    required this.name,
    required this.type,
    this.typeLabel = '',
    this.points = const [],
    this.access = AccessLevel.config,
    this.inputKinds = const {},
    this.hasBubbles = false,
    this.config,
    this.state = _noState,
  });

  static Json? _noState() => null;

  final String id;
  final String name;
  final DeviceType type;
  final String typeLabel;
  final List<DataPoint> points;
  final AccessLevel access;

  /// Co jest podłączone do wejścia `inN` (Config węzła).
  final Map<String, InputKind> inputKinds;

  /// Zegar z dymkami.
  final bool hasBubbles;

  /// Config zegara (ostrzeżenie o przyciskach radia).
  final Json? config;

  /// Bieżący stan (próba); null = nie wiadomo.
  final Json? Function() state;

  DataPoint? point(String key) => points.where((p) => p.key == key).firstOrNull;
}

/// Punkt urządzenia do wyboru.
typedef CatalogPoint = ({CatalogDevice device, DataPoint point});

/// Słowa dla stanu dwustanowego: „jest otwarte” / „jest zamknięte”, jako zdarzenie „zostanie otwarte” / …
typedef BoolWords = ({String on, String off, String becomesOn, String becomesOff});

BoolWords _words(String on, String off, [String? becomesOn, String? becomesOff]) => (
  on: 'jest $on',
  off: 'jest $off',
  becomesOn: becomesOn ?? 'zostanie $on',
  becomesOff: becomesOff ?? 'zostanie $off',
);

const BoolWords _motion = (
  on: 'jest ruch',
  off: 'nie ma ruchu',
  becomesOn: 'wykryje ruch',
  becomesOff: 'przestanie widzieć ruch',
);
final _open = _words('otwarte', 'zamknięte');

/// Panele domu z klawiszami, z tego, co telefon już wie.
List<SignalPanel> signalPanels(DeviceHub hub) => [
  for (final d in hub.devices)
    if (d.type == DeviceType.panel)
      (
        id: d.id,
        name: d.name,
        config: switch (hub.controller(d.id)?.config) {
          final Map<Object?, Object?> c => c.cast<String, dynamic>(),
          _ => null,
        },
      ),
];

class BlockCatalog {
  const BlockCatalog({
    this.devices = const [],
    this.scenes = const [],
    this.sceneBodies = const [],
    this.panels = _noPanels,
    this.vars,
    this.varValue = _noValue,
  });

  static Object? _noValue(HubVar v) => null;

  /// Zmienne huba; null = jeszcze nieznane.
  final List<HubVar>? vars;

  /// Bieżąca wartość zmiennej (próba); null = nie wiadomo.
  final Object? Function(HubVar v) varValue;

  BlockCatalog withVars(List<HubVar>? vars, Object? Function(HubVar v) value) => BlockCatalog(
    devices: devices,
    scenes: scenes,
    sceneBodies: sceneBodies,
    panels: panels,
    vars: vars,
    varValue: value,
  );

  HubVar? variable(String id) => vars?.where((v) => v.id == id).firstOrNull;

  /// Hub na pewno nie ma zmiennej [id].
  bool varMissing(String id) => vars != null && variable(id) == null;

  /// Zmienne jako urządzenie, żeby wybór i nazwy działały tak samo jak dla pomiarów.
  CatalogDevice get _varDevice => CatalogDevice(
    id: varDevice,
    name: 'Zmienne',
    type: DeviceType.hub,
    points: [for (final v in vars ?? const <HubVar>[]) v.point],
    state: () => {
      'vars': {for (final v in vars ?? const <HubVar>[]) v.id: varValue(v)},
    },
  );

  /// Zmienne liczbowe do porównań.
  List<CatalogPoint> get varNumbers {
    final d = _varDevice;
    return [
      for (final p in d.points)
        if (p.kind == PointKind.sensor) (device: d, point: p),
    ];
  }

  /// Zmienne tak / nie do porównań i przepisania.
  List<CatalogPoint> get varYesNo {
    final d = _varDevice;
    return [
      for (final p in d.points)
        if (p.kind != PointKind.sensor) (device: d, point: p),
    ];
  }

  static List<SignalPanel> _noPanels() => const [];

  final List<CatalogDevice> devices;
  final List<({String id, String name})> scenes;

  /// Sceny z krokami i panele z klawiszami: kto wysyła sygnały. Panele pytane na bieżąco, bo Config przychodzi później.
  final List<Scene> sceneBodies;
  final List<SignalPanel> Function() panels;

  /// Sygnały domu z regułami [rules] (null = jeszcze nieznane); [exceptScene] - bez tej sceny.
  SignalBook signals(List<Automation>? rules, {String? exceptScene}) => SignalBook(
    rules: rules,
    scenes: [
      for (final s in sceneBodies)
        if (s.id != exceptScene) s,
    ],
    panels: panels(),
  );

  static CatalogDevice _device(DeviceHub hub, PairedDevice d, List<DataPoint> described) {
    final c = hub.controller(d.id);
    final cfg = c?.config;
    var points = d.type == DeviceType.hub ? hubRulePoints(described, c?.stateJson) : described;
    if (d.type.isLight && !points.any((p) => _input.hasMatch(p.key))) {
      // Bez opisu: wejścia wg stanu węzła.
      final n = c?.stateJson?['inputs'];
      points = [...points, for (var k = 1; k <= (n is int ? n : 0); k++) fallbackPoint('in$k')];
    }
    final clockCfg = d.type == DeviceType.clock && cfg is Map ? cfg.cast<String, dynamic>() : null;
    return CatalogDevice(
      id: d.id,
      name: d.name,
      type: d.type,
      typeLabel: d.typeLabel,
      points: points,
      access: hub.accessFor(d.id),
      inputKinds: cfg is LightConfig ? {for (final (i, x) in cfg.inputs.indexed) 'in${i + 1}': x.kind} : const {},
      hasBubbles: clockHasBubbles(clockCfg),
      config: clockCfg,
      state: () {
        final DeviceController<Object?, Object?>? now = hub.controller(d.id);
        return now != null && now.live ? now.stateJson : null;
      },
    );
  }

  static List<({String id, String name})> _scenes(DeviceHub hub) => [
    for (final s in hub.scenes) (id: s.id, name: s.name),
  ];

  /// Od razu, z tego, co telefon już wie (nazwy urządzeń i sceny).
  factory BlockCatalog.now(DeviceHub hub) => BlockCatalog(
    devices: [
      for (final d in hub.devices) _device(hub, d, hub.controller(d.id)?.cachedDescription?.points ?? const []),
    ],
    scenes: _scenes(hub),
    sceneBodies: hub.scenes,
    panels: () => signalPanels(hub),
  );

  /// Z opisami od urządzeń (pytane równocześnie; milczące dostają punkty zapasowe).
  static Future<BlockCatalog> load(DeviceHub hub) async => BlockCatalog(
    devices: await Future.wait([for (final d in hub.devices) pointsOf(hub, d).then((p) => _device(hub, d, p))]),
    scenes: _scenes(hub),
    sceneBodies: hub.scenes,
    panels: () => signalPanels(hub),
  );

  CatalogDevice? device(Object? id) => id == varDevice ? _varDevice : devices.where((d) => d.id == id).firstOrNull;

  String deviceName(Object? id) => device(id)?.name ?? '$id';

  String sceneName(Object? id) => scenes.where((s) => s.id == id).firstOrNull?.name ?? '$id';

  /// Punkt z opisu urządzenia albo ze znanych pól.
  DataPoint point(Object? device, String key) => switch (varIdOf(key)) {
    final id? when device == varDevice || this.device(device)?.type == DeviceType.hub =>
      variable(id)?.point ?? DataPoint(key: key, name: id, kind: PointKind.sensor),
    _ => this.device(device)?.point(key) ?? fallbackPoint(key),
  };

  // ---- co gdzie wybrać

  /// Bez punktów `vars.<id>` huba: zmienne wybiera się osobno, a w regule są jako `var`.
  List<CatalogPoint> _points(bool Function(CatalogDevice, DataPoint) keep) => [
    for (final d in devices)
      if (d.access.canView)
        for (final p in d.points)
          if ((d.type != DeviceType.hub || varIdOf(p.key) == null) && keep(d, p)) (device: d, point: p),
  ];

  /// Wejścia węzłów i przyciski (zdarzenie „naciśnięty”, „wykryje ruch”).
  List<CatalogPoint> get inputs => _points((_, p) => _input.hasMatch(p.key) || p.kind == PointKind.button);

  static bool _isStateKind(DataPoint p) =>
      p.kind == PointKind.status ||
      p.kind == PointKind.switchKind ||
      p.kind == PointKind.select ||
      p.key == 'bubbleReply';

  /// Ostatnie naciśnięcie na panelu to obiekt, a nie stan do porównania.
  static bool _isPanelPress(CatalogDevice d, DataPoint p) => d.type == DeviceType.panel && p.key == 'press';

  /// Stany: włączone, otwarte, tryb, odpowiedź z dymka.
  List<CatalogPoint> get states => _points((d, p) => _isStateKind(p) && !_isPanelPress(d, p));

  /// Stany, które są po prostu „tak” albo „nie”.
  List<CatalogPoint> get yesNoStates => [
    for (final p in states)
      if (isYesNo(p.device.id, p.point.key) ?? false) p,
  ];

  /// Co podaje punkt: true = tak / nie, false = liczba, null = nie wiadomo albo tekst.
  bool? isYesNo(String device, String key) {
    if (device == varDevice) {
      final v = variable(varIdOf(key) ?? '');
      return v == null ? null : !v.number;
    }
    final d = this.device(device);
    if (d == null || key.isEmpty) return null;
    Object? now = d.state();
    for (final part in key.split('.')) {
      now = now is Map ? now[part] : null;
    }
    if (now is bool) return true;
    if (now is num) return false;
    return switch (point(device, key).kind) {
      PointKind.switchKind => true,
      PointKind.status => now == null && key != 'bubbleReply' ? true : null,
      PointKind.sensor || PointKind.setpoint => now == null ? false : null,
      _ => null,
    };
  }

  /// Pomiary i nastawy (liczby).
  List<CatalogPoint> get numbers => _points(
    (d, p) => (p.kind == PointKind.sensor || p.kind == PointKind.setpoint) && !_isStateKind(p) && !_isPanelPress(d, p),
  );

  /// Czym można sterować. Termostat przyjmuje z reguł tylko pola zwykłego sterowania (ARCHITEKTURA pkt 4.6).
  List<CatalogPoint> get outputs => _points(
    (d, p) =>
        d.type != DeviceType.hub &&
        d.access.canControl &&
        p.kind.writable &&
        d.access.atLeast(p.access) &&
        (d.type != DeviceType.thermostat || p.access == AccessLevel.control),
  );

  List<CatalogDevice> get bubbleClocks => [
    for (final d in devices)
      if (d.hasBubbles) d,
  ];

  // ---- nazwy i słowa

  /// Nazwa miejsca w bloku: kanał i wejście z własną nazwą bez nazwy węzła („Taras”), reszta z urządzeniem.
  String placeName(Object? device, String key) {
    final d = this.device(device), p = point(device, key), name = deviceName(device);
    if (key == 'on' && (d?.points.any((x) => x.key == 'on1') ?? false)) return '$name: wszystkie';
    if (key == 'on' || _wordKey(key) != null) return name;
    if (_skyPrefixes.any(key.startsWith) || varIdOf(key) != null) return p.name;
    final generic = p.name == fallbackPoint(key).name;
    if ((_channel.hasMatch(key) || _input.hasMatch(key)) && !generic) return p.name;
    // Jedyny przycisk czujnika: sama nazwa urządzenia.
    if (p.kind == PointKind.button && d!.points.where((x) => x.kind == PointKind.button).length == 1) return name;
    return '$name: ${_lower(p.name)}';
  }

  static String _lower(String s) =>
      s.length > 1 && s[1] == s[1].toLowerCase() ? s[0].toLowerCase() + s.substring(1) : s;

  /// Rodzaj czujnika dwustanowego z klucza punktu (BTHome, pkt 11); `window2` = drugi taki sam.
  static String? _wordKey(String key) => switch (key.replaceFirst(RegExp(r'\d+$'), '')) {
    'window' || 'door' || 'opening' || 'garage' => 'open',
    'motion' || 'occupancy' || 'presence' => 'motion',
    _ => null,
  };

  BoolWords boolWords(Object? device, String key) {
    if (_channel.hasMatch(key)) return _words('włączone', 'wyłączone');
    if (_input.hasMatch(key)) {
      return switch (this.device(device)?.inputKinds[key]) {
        InputKind.motion => _motion,
        InputKind.contact => _open,
        InputKind.button => _words('wciśnięty', 'puszczony'),
        InputKind.switch_ => _words('zwarty', 'rozwarty'),
        InputKind.leak => _words('mokro', 'sucho', 'wykryje wodę', 'wyschnie'),
        _ => _words('aktywne', 'nieaktywne'),
      };
    }
    return switch (_wordKey(key)) {
      'open' => _open,
      'motion' => _motion,
      _ => (on: 'tak', off: 'nie', becomesOn: 'zmieni się na „tak”', becomesOff: 'zmieni się na „nie”'),
    };
  }

  /// Wartość stanu słowami; [event] - jako zdarzenie („zostanie otwarte”).
  String stateValue(Object? device, String key, Object? v, {bool event = false}) {
    if (v is bool) {
      final w = boolWords(device, key);
      return event ? (v ? w.becomesOn : w.becomesOff) : (v ? w.on : w.off);
    }
    return v is String ? '„${optionLabel(v)}”' : '$v';
  }

  /// Wejście „samo z siebie” działa jak czujka albo okno, a nie jak przycisk.
  bool isContact(Object? device, String input) => switch (this.device(device)?.inputKinds[input]) {
    null || InputKind.button => false,
    _ => true,
  };

  /// Rodzaje naciśnięcia do wyboru: przycisk Bluetooth bez stanów, wejście węzła bez potrójnego.
  List<String> presses(Object? device, String input) => point(device, input).kind == PointKind.button
      ? const ['short', 'double', 'triple', 'long']
      : isContact(device, input)
      ? const ['down', 'up', 'change', 'short', 'double', 'long']
      : const ['short', 'double', 'long', 'down', 'up', 'change'];

  String pressName(Object? device, String input, Object? press) {
    final w = isContact(device, input) ? boolWords(device, input) : null;
    return switch (press) {
      'double' => 'naciśnięty dwa razy',
      'triple' => 'naciśnięty trzy razy',
      'long' => 'przytrzymany',
      'down' => w?.becomesOn ?? 'wciśnięty',
      'up' => w?.becomesOff ?? 'puszczony',
      'change' => 'zmieni stan',
      _ => 'naciśnięty krótko',
    };
  }

  /// Liczba z jednostką punktu, z tyloma miejscami, ile wpisano (18,5 °C).
  String number(Object? device, String key, num v) {
    final unit = device == null ? null : point(device, key).unit;
    final s = numberText(v);
    return unit == null ? s : '$s $unit';
  }
}

/// Liczba po polsku, bez zbędnych zer.
String numberText(num v) =>
    (v == v.roundToDouble() ? v.round().toString() : '$v').replaceAll('.', ',').replaceAll('-', '−');

/// „2 min”, „1 godz.”, „90 s” - jednostka, w której wychodzi liczba całkowita.
String durationText(num s) {
  if (s >= 3600 && s % 3600 == 0) return '${s ~/ 3600} godz.';
  if (s >= 60 && s % 60 == 0) return '${s ~/ 60} min';
  return '${numberText(s)} s';
}

const _dayNames = ['pn', 'wt', 'śr', 'cz', 'pt', 'so', 'nd'];

String daysText(Object? v) {
  final d = {
    for (final x in (v is List ? v : const []))
      if (x is int && x >= 1 && x <= 7) x,
  }.toList()..sort();
  if (d.isEmpty || d.length == 7) return 'codziennie';
  if (d.length == 5 && d.last == 5) return 'pn-pt';
  if (d.length == 2 && d.first == 6) return 'weekend';
  if (d.length == 1) {
    return const ['poniedziałek', 'wtorek', 'środa', 'czwartek', 'piątek', 'sobota', 'niedziela'][d.single - 1];
  }
  return d.map((x) => _dayNames[x - 1]).join(', ');
}

// ------------------------------------------------------------------------------------------------ akcja „ustaw”

/// Jedno pole Set akcji: klucz punktu (z kropką = zagnieżdżony) i wartość; `toggle: true` = przełączenie.
typedef SetTarget = ({String key, Object? value, bool toggle});

/// Rozkłada `set` na jedno pole albo null, gdy pól jest więcej lub nie ma żadnego.
SetTarget? setTarget(Object? set) {
  Object? v = set;
  final path = <String>[];
  while (v is Map) {
    if (v.length != 1) return null;
    path.add('${v.keys.single}');
    v = v.values.single;
  }
  if (path.isEmpty) return null;
  final key = path.join('.');
  final t = RegExp(r'^toggle(\d*)$').firstMatch(key);
  return t != null && v == true
      ? (key: 'on${t.group(1)}', value: true, toggle: true)
      : (key: key, value: v, toggle: false);
}

/// Odwrotność [setTarget].
Json setJson(SetTarget t) {
  if (t.toggle) return {t.key.replaceFirst('on', 'toggle'): true};
  Object? v = t.value;
  for (final p in t.key.split('.').reversed) {
    v = <String, dynamic>{p: v};
  }
  return (v! as Map).cast<String, dynamic>();
}

/// Punkt przełączany słowami „włącz / wyłącz / przełącz”.
bool isSwitchTarget(DataPoint p, SetTarget t) =>
    t.toggle || p.kind == PointKind.switchKind || t.value is bool && p.kind != PointKind.action;

/// `toggle` mają tylko kanały (`on`, `onN`).
bool canToggle(String key) => _channel.hasMatch(key);

/// Wartość początkowa po wyborze punktu.
Object? defaultSetValue(DataPoint p) => switch (p.kind) {
  PointKind.switchKind || PointKind.action || PointKind.status => true,
  PointKind.select => p.options.firstOrNull ?? '',
  // Temperatura zaczyna od pokojowej, nie od najniższej możliwej.
  _ => _whole((p.unit == '°C' ? 21.0 : p.min ?? 0).clamp(p.min ?? 0, p.max ?? double.infinity)),
};

num _whole(double v) => v == v.roundToDouble() ? v.round() : v;

/// Wartość początkowa warunku i zdarzenia o stanie.
Object? defaultStateValue(DataPoint p) => switch (p.kind) {
  PointKind.status || PointKind.switchKind => true,
  PointKind.select => p.options.firstOrNull ?? '',
  _ => p.key == 'bubbleReply' ? 'msg' : true,
};

/// Operatory, które mają sens dla wartości [v].
List<String> opsFor(Object? v) => v is num ? const ['gt', 'lt', 'eq', 'gte', 'lte', 'ne'] : const ['eq', 'ne'];

const opSigns = {'eq': '=', 'ne': '≠', 'gt': '>', 'lt': '<', 'gte': '≥', 'lte': '≤'};
const opNames = {
  'eq': 'równe',
  'ne': 'różne od',
  'gt': 'większe niż',
  'lt': 'mniejsze niż',
  'gte': 'co najmniej',
  'lte': 'co najwyżej',
};

/// Zmienia pole operatora [from] na [to] z wartością [v], na tym samym miejscu dokumentu.
void replaceOp(Json j, String to, Object? v) {
  final entries = [...j.entries];
  j.clear();
  for (final e in entries) {
    if (blockOps.contains(e.key)) {
      j[to] = v;
    } else {
      j[e.key] = e.value;
    }
  }
  j[to] = v;
}
