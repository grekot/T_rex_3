// Panel ścienny z przyciskami `panel` (SmartTermostatOLED docs/PANEL-PRZYCISKI-WF43.md pkt 5.4, firmware 0.2,
// hub 0.3.60): strony z klawiszami L1-L4 / R1-R4, akcje wykonuje hub. Config zapisany przez aplikację musi mieć
// dokładnie postać ze wspólnego przykładu `docs/panel-config-przyklad.json` (test/panel_test.dart, kopia
// w test/fixtures) - ten sam plik czytają testy firmware i huba.

import 'dart:convert';

import 'json_utils.dart';

/// Klawisze akcji w kolejności panelu: lewa strona od góry, potem prawa.
const panelKeys = ['L1', 'L2', 'L3', 'L4', 'R1', 'R2', 'R3', 'R4'];

/// Limity firmware 0.2: do 6 stron, `pages` do 6 kB (JSON bez odstępów).
const panelMaxPages = 6;
const panelMaxPagesBytes = 6144;

/// „lewa, u góry”, „prawa, 3. od góry”…
String panelKeyPlace(String key) {
  final side = key.startsWith('L') ? 'lewa' : 'prawa';
  final n = int.tryParse(key.substring(1)) ?? 1;
  return switch (n) {
    1 => '$side, u góry',
    4 => '$side, na dole',
    _ => '$side, $n. od góry',
  };
}

/// Para urządzenie / punkt (stan kafla, drugi wiersz, temperatura w nagłówku).
class PanelPoint {
  const PanelPoint(this.device, this.point, {this.unit, this.decimals});

  final String device;
  final String point;

  /// Tylko drugi wiersz (`value`): jednostka i miejsca po przecinku (0-3).
  final String? unit;
  final int? decimals;

  static PanelPoint? fromJson(Object? v) {
    if (v is! Map) return null;
    final d = v['device'], p = v['point'];
    if (d is! String || p is! String || d.isEmpty || p.isEmpty) return null;
    final u = v['unit'], dec = v['decimals'];
    return PanelPoint(d, p, unit: u is String && u.isNotEmpty ? u : null, decimals: dec is num ? dec.toInt() : null);
  }

  Json toJson() => {'device': device, 'point': point, 'unit': ?unit, 'decimals': ?decimals};

  @override
  bool operator ==(Object other) =>
      other is PanelPoint &&
      other.device == device &&
      other.point == point &&
      other.unit == unit &&
      other.decimals == decimals;

  @override
  int get hashCode => Object.hash(device, point, unit, decimals);
}

/// Co robi akcja z punktem (pkt 1.1 i 5.2 planu): dwustanowy - przełącz / włącz / wyłącz; lista - następna albo
/// konkretna opcja; liczba - zmniejsz / zwiększ o krok albo ustaw.
enum PanelMode {
  toggle('Przełącz'),
  on('Włącz'),
  off('Wyłącz'),
  next('Następna'),
  down('Zmniejsz'),
  up('Zwiększ'),
  set('Ustaw');

  const PanelMode(this.label);
  final String label;
}

/// Akcja klawisza: scena, sygnał dla automatyk (hub 0.3.64, panel z `event` w `keyActions`) albo Set do urządzenia
/// (jedno pole - tak zapisuje edytor; więcej pól przyjmujemy z Config).
class PanelAction {
  const PanelAction.scene(String this.scene) : event = null, device = null, set = null, _source = null;
  const PanelAction.event(String this.event) : scene = null, device = null, set = null, _source = null;
  const PanelAction.device(String this.device, Json this.set) : scene = null, event = null, _source = null;
  const PanelAction._read(this._source, {this.scene, this.device, this.set}) : event = null;

  final String? scene;

  /// Nazwa sygnału.
  final String? event;
  final String? device;
  final Json? set;

  /// JSON z panelu, gdy ma coś, czego ta wersja nie zna; wraca bez zmian.
  final Object? _source;

  bool get isScene => scene != null;
  bool get isEvent => event != null;

  /// Akcja z nowszej wersji aplikacji: można ją zachować, zmienić na inną albo usunąć.
  bool get isUnknown => scene == null && event == null && device == null;

  /// Pierwsze pole Set (punkt akcji) i jego wartość.
  String? get key => set == null || set!.isEmpty ? null : set!.keys.first;
  Object? get value => key == null ? null : set![key];

  /// Punkt stanu kafla domyślnie: `toggleN` → `onN`, inne pole → ten sam punkt (jak firmware `actKind`).
  String? get statePoint {
    final k = key;
    if (k == null) return null;
    if (k.startsWith('radio')) return 'radioOn';
    return k.startsWith('toggle') ? 'on${k.substring(6)}' : k;
  }

  /// Tryb z wartości (polecenie `toggleN: true` = przełącz).
  PanelMode? get mode {
    final k = key, v = value;
    if (k == null) return null;
    if (k.startsWith('toggle') && v == true) return PanelMode.toggle;
    return switch (v) {
      'toggle' => PanelMode.toggle,
      true => PanelMode.on,
      false => PanelMode.off,
      'next' => PanelMode.next,
      final String s when s.startsWith('+') => PanelMode.up,
      final String s when s.startsWith('-') => PanelMode.down,
      _ => PanelMode.set,
    };
  }

  /// Krok `+N` / `-N` jako liczba (bez znaku).
  num? get step {
    final v = value;
    if (v is! String || v.length < 2 || (v[0] != '+' && v[0] != '-')) return null;
    return num.tryParse(v.substring(1));
  }

  /// Wartość Set dla trybu: `"toggle"`, `true`, `false`, `"next"`, `"+5"`, `"-0.5"`, stała.
  static Object? valueFor(PanelMode mode, {num? step, Object? fixed}) => switch (mode) {
    PanelMode.toggle => 'toggle',
    PanelMode.on => true,
    PanelMode.off => false,
    PanelMode.next => 'next',
    PanelMode.up => '+${panelNum(step ?? 1)}',
    PanelMode.down => '-${panelNum(step ?? 1)}',
    PanelMode.set => fixed,
  };

  static PanelAction? fromJson(Object? v) {
    if (v is! Map) return v == null ? null : PanelAction._read(v);
    final s = v['scene'];
    if (s is String && s.isNotEmpty) return PanelAction._read(v.length > 1 ? v : null, scene: s);
    // Sygnał jest sam: z innym polem to już nieznana akcja.
    final e = v['event'];
    if (e is String && e.isNotEmpty && v.length == 1) return PanelAction.event(e);
    final d = v['device'], set = v['set'];
    if (d is String && d.isNotEmpty && set is Map && set.isNotEmpty) {
      return PanelAction._read(v.length > 2 ? v : null, device: d, set: set.cast<String, dynamic>());
    }
    // Same znane pola, ale puste: brak akcji.
    return v.keys.every(const {'scene', 'device', 'set'}.contains) ? null : PanelAction._read(v);
  }

  Object toJson() =>
      _source ?? (isScene ? {'scene': scene} : (isEvent ? {'event': event} : {'device': device, 'set': set}));

  @override
  bool operator ==(Object other) => other is PanelAction && jsonEncode(other.toJson()) == jsonEncode(toJson());

  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}

/// Pola, których ta wersja nie zna; zapis oddaje je bez zmian.
Json _unknown(Map<Object?, Object?> v, Set<String> known) => {
  for (final e in v.entries)
    if (!known.contains(e.key)) '${e.key}': e.value,
};

/// Liczba w JSON-ie kroku: `5`, `0.5` (bez zbędnego `.0`).
String panelNum(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

class PanelButton {
  const PanelButton({
    required this.key,
    this.icon,
    this.label,
    this.press,
    this.hold,
    this.holdIcon,
    this.holdRepeat = false,
    this.show,
    this.value,
    this.extra = const {},
  });

  static const _fields = {'key', 'icon', 'label', 'press', 'hold', 'holdIcon', 'holdRepeat', 'show', 'value'};

  final String key;
  final String? icon;
  final String? label;
  final PanelAction? press;
  final PanelAction? hold;
  final String? holdIcon;
  final bool holdRepeat;
  final PanelPoint? show;
  final PanelPoint? value;

  /// Pola z nowszej wersji.
  final Json extra;

  bool get isEmpty => press == null && hold == null;

  /// Punkt stanu kafla: `show`, a bez niego z akcji głównej (scena i sygnał - bez stanu).
  PanelPoint? get statePoint {
    if (show != null) return show;
    final a = press ?? hold;
    if (a == null || a.device == null) return null;
    final p = a.statePoint;
    return p == null ? null : PanelPoint(a.device!, p);
  }

  static PanelButton? fromJson(Object? v) {
    if (v is! Map) return null;
    final k = v['key'];
    if (k is! String || !panelKeys.contains(k)) return null;
    String? s(String f) => v[f] is String && (v[f] as String).isNotEmpty ? v[f] as String : null;
    return PanelButton(
      key: k,
      icon: s('icon'),
      label: s('label'),
      press: PanelAction.fromJson(v['press']),
      hold: PanelAction.fromJson(v['hold']),
      holdIcon: s('holdIcon'),
      holdRepeat: v['holdRepeat'] == true,
      show: PanelPoint.fromJson(v['show']),
      value: PanelPoint.fromJson(v['value']),
      extra: _unknown(v, _fields),
    );
  }

  /// Kolejność pól jak w przykładzie: key, icon, label, press, hold, holdIcon, holdRepeat, show, value.
  Json toJson() => {
    'key': key,
    'icon': ?icon,
    'label': ?label,
    'press': ?press?.toJson(),
    'hold': ?hold?.toJson(),
    if (hold != null) 'holdIcon': ?holdIcon,
    if (hold != null && holdRepeat) 'holdRepeat': true,
    'show': ?show?.toJson(),
    'value': ?value?.toJson(),
    ...extra,
  };

  PanelButton copyWith({
    String? icon,
    String? label,
    PanelAction? press,
    PanelAction? hold,
    String? holdIcon,
    bool? holdRepeat,
    PanelPoint? show,
    PanelPoint? value,
    bool clearPress = false,
    bool clearHold = false,
    bool clearShow = false,
    bool clearValue = false,
    bool clearHoldIcon = false,
  }) => PanelButton(
    key: key,
    icon: icon ?? this.icon,
    label: label ?? this.label,
    press: clearPress ? null : press ?? this.press,
    hold: clearHold ? null : hold ?? this.hold,
    holdIcon: clearHoldIcon ? null : holdIcon ?? this.holdIcon,
    holdRepeat: holdRepeat ?? this.holdRepeat,
    show: clearShow ? null : show ?? this.show,
    value: clearValue ? null : value ?? this.value,
    extra: extra,
  );
}

class PanelPage {
  const PanelPage({
    required this.id,
    required this.title,
    this.buttons = const [],
    this.others = const [],
    this.extra = const {},
  });

  final String id;
  final String title;

  /// Ustawione klawisze w kolejności [panelKeys]; brakujący = pusty (blady obrys).
  final List<PanelButton> buttons;

  /// Klawisze, których ta wersja nie zna (np. z większego panelu), i pola strony z nowszej wersji.
  final List<Object> others;
  final Json extra;

  PanelButton? button(String key) => buttons.where((b) => b.key == key).firstOrNull;

  int get usedCount => buttons.where((b) => !b.isEmpty).length;

  static PanelPage? fromJson(Object? v) {
    if (v is! Map || v['id'] is! String || (v['id'] as String).isEmpty) return null;
    final id = v['id'] as String;
    final b = v['buttons'];
    return PanelPage(
      id: id,
      title: v['title'] is String ? v['title'] as String : id,
      buttons: _sorted([
        if (b is List)
          for (final x in b) ?PanelButton.fromJson(x),
      ]),
      others: [
        if (b is List)
          for (final x in b)
            if (x is Object && PanelButton.fromJson(x) == null) x,
      ],
      extra: _unknown(v, const {'id', 'title', 'buttons'}),
    );
  }

  Json toJson() => {
    'id': id,
    'title': title,
    'buttons': [for (final b in buttons) b.toJson(), ...others],
    ...extra,
  };

  /// Klawisz zmieniony albo wyczyszczony (null / pusty = usunięty z listy).
  PanelPage withButton(String key, PanelButton? b) => PanelPage(
    id: id,
    title: title,
    buttons: _sorted([
      for (final x in buttons)
        if (x.key != key) x,
      if (b != null && !b.isEmpty) b,
    ]),
    others: others,
    extra: extra,
  );

  PanelPage copyWith({String? title}) =>
      PanelPage(id: id, title: title ?? this.title, buttons: buttons, others: others, extra: extra);

  static List<PanelButton> _sorted(List<PanelButton> l) =>
      l..sort((a, b) => panelKeys.indexOf(a.key).compareTo(panelKeys.indexOf(b.key)));
}

/// Config panelu (bez `name`): strony i ustawienia. Domyślne jak w firmware 0.2 (`PanelConfig`).
class PanelConfig {
  const PanelConfig({
    this.pages = const [],
    this.home = '',
    this.homeAfterS = 60,
    this.header,
    this.brightness = 100,
    this.nightOn = false,
    this.nightFrom = '23:00',
    this.nightTo = '06:00',
    this.nightDim = 10,
    this.offAfterMin = 2,
    this.wakeOnly = true,
    this.look,
  });

  final List<PanelPage> pages;
  final String home;
  final int homeAfterS;
  final PanelPoint? header;
  final int brightness;
  final bool nightOn;
  final String nightFrom;
  final String nightTo;
  final int nightDim;
  final int offAfterMin;
  final bool wakeOnly;

  /// Wygląd kafli (`keys`, `oled`); null = panel go nie ma.
  final String? look;

  /// Strona główna: `home`, a bez niej (albo nieznana) pierwsza.
  int get homeIndex {
    final i = pages.indexWhere((p) => p.id == home);
    return i < 0 ? 0 : i;
  }

  factory PanelConfig.fromJson(Json? j) {
    if (j == null) return const PanelConfig();
    int i(Object? v, int def) => v is num ? v.toInt() : def;
    final n = j['night'] is Map ? (j['night'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final p = j['pages'];
    return PanelConfig(
      pages: [
        if (p is List)
          for (final x in p) ?PanelPage.fromJson(x),
      ],
      home: j['home'] is String ? j['home'] as String : '',
      homeAfterS: i(j['homeAfterS'], 60),
      header: PanelPoint.fromJson(j['header']),
      brightness: i(j['brightness'], 100),
      nightOn: n['on'] == true,
      nightFrom: n['from'] is String ? n['from'] as String : '23:00',
      nightTo: n['to'] is String ? n['to'] as String : '06:00',
      nightDim: i(n['dim'], 10),
      offAfterMin: i(n['offAfterMin'], 2),
      wakeOnly: j['wakeOnly'] is bool ? j['wakeOnly'] as bool : true,
      look: j['look'] is String ? j['look'] as String : null,
    );
  }

  List<Json> pagesJson() => [for (final p in pages) p.toJson()];

  Json nightJson() => {'on': nightOn, 'from': nightFrom, 'to': nightTo, 'dim': nightDim, 'offAfterMin': offAfterMin};

  /// Cały Config w kolejności pól przykładu (pages, home, homeAfterS, header, brightness, night, wakeOnly) i wygląd.
  Json toJson() => {
    'pages': pagesJson(),
    'home': home,
    'homeAfterS': homeAfterS,
    'header': header?.toJson(),
    'brightness': brightness,
    'night': nightJson(),
    'wakeOnly': wakeOnly,
    'look': ?look,
  };

  PanelConfig copyWith({
    List<PanelPage>? pages,
    String? home,
    int? homeAfterS,
    PanelPoint? header,
    bool clearHeader = false,
    int? brightness,
    bool? nightOn,
    String? nightFrom,
    String? nightTo,
    int? nightDim,
    int? offAfterMin,
    bool? wakeOnly,
    String? look,
  }) => PanelConfig(
    pages: pages ?? this.pages,
    home: home ?? this.home,
    homeAfterS: homeAfterS ?? this.homeAfterS,
    header: clearHeader ? null : header ?? this.header,
    brightness: brightness ?? this.brightness,
    nightOn: nightOn ?? this.nightOn,
    nightFrom: nightFrom ?? this.nightFrom,
    nightTo: nightTo ?? this.nightTo,
    nightDim: nightDim ?? this.nightDim,
    offAfterMin: offAfterMin ?? this.offAfterMin,
    wakeOnly: wakeOnly ?? this.wakeOnly,
    look: look ?? this.look,
  );
}

/// Problemy przed zapisem `pages` (jak sprawdza firmware): liczba stron, rozmiar, powtórzone id.
List<String> panelPagesProblems(List<PanelPage> pages) {
  final out = <String>[];
  if (pages.length > panelMaxPages) out.add('Najwyżej $panelMaxPages stron.');
  final bytes = utf8.encode(jsonEncode([for (final p in pages) p.toJson()])).length;
  if (bytes > panelMaxPagesBytes) out.add('Za dużo ustawień ($bytes B, najwyżej $panelMaxPagesBytes B).');
  final ids = <String>{};
  for (final p in pages) {
    if (!ids.add(p.id)) out.add('Strona „${p.title}” ma powtórzony identyfikator.');
  }
  return out;
}

/// Nowy identyfikator strony z nazwy: małe litery bez polskich znaków, do 24 znaków, bez powtórzeń.
String panelPageId(String title, Iterable<String> taken) {
  const pl = {'ą': 'a', 'ć': 'c', 'ę': 'e', 'ł': 'l', 'ń': 'n', 'ó': 'o', 'ś': 's', 'ź': 'z', 'ż': 'z'};
  var base = title.toLowerCase().split('').map((c) => pl[c] ?? c).join();
  base = base.replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  if (base.isEmpty) base = 'strona';
  if (base.length > 20) base = base.substring(0, 20);
  var id = base;
  for (var n = 2; taken.contains(id); n++) {
    id = '$base-$n';
  }
  return id;
}
