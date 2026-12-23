// Hub (kontrakt pkt 11, ARCHITEKTURA pkt 4.4-4.6): urządzenia podrzędne, wykrywanie, automatyki, dziennik.

import 'json_utils.dart';

/// Adaptery huba (`POST /api/devices`).
enum HubAdapter {
  ownNode('ownNode', 'Własny węzeł'),
  shelly('shelly', 'Shelly'),
  sonoffDiy('sonoffDiy', 'Sonoff DIY'),

  /// Sonoff z eWeLink i „Kontrolą LAN” - zostaje na koncie eWeLink, hub steruje lokalnie (pkt 11 „eWeLink LAN”).
  ewelink('ewelink', 'Sonoff (eWeLink)'),
  tasmota('tasmota', 'Tasmota'),
  tuya('tuya', 'Tuya'),

  /// Czujnik Bluetooth (BTHome) przez węzeł `btnode` (pkt 11 „Czujniki Bluetooth”); bez adresu IP, `deviceId` = MAC.
  ble('ble', 'Czujnik Bluetooth');

  const HubAdapter(this.wire, this.label);

  final String wire;
  final String label;

  static HubAdapter fromWire(Object? v) => values.firstWhere((a) => a.wire == v, orElse: () => ownNode);

  /// Czy przy dodawaniu można podać hasło urządzenia.
  bool get hasPassword => this == shelly || this == tasmota;
}

/// Klucz szyfrowania czujnika BTHome (16 B hex, 32 znaki) - `localKey` przy dodawaniu do huba.
final bleKeyPattern = RegExp(r'^[0-9a-fA-F]{32}$');

/// Węzeł `btnode` w `GET /api/ble/seen`.
class BleNode {
  const BleNode({required this.id, this.online = false, this.bleOk, this.scanAll, this.received, this.lost, this.age});

  final String id;
  final bool online;
  final bool? bleOk;
  final bool? scanAll;

  /// Komunikaty odebrane przez hub od tego węzła i zgubione po drodze (luki w `seq`).
  final int? received;
  final int? lost;

  /// s od ostatniego komunikatu.
  final int? age;

  factory BleNode.fromJson(Json j) => BleNode(
    id: asString(j['id'], 'id'),
    online: asBool(j['online'], 'online'),
    bleOk: j['bleOk'] is bool ? j['bleOk'] as bool : null,
    scanAll: j['scanAll'] is bool ? j['scanAll'] as bool : null,
    received: asIntOrNull(j['received'], 'received'),
    lost: asIntOrNull(j['lost'], 'lost'),
    age: asIntOrNull(j['age'], 'age'),
  );
}

/// Słyszany, niedodany czujnik Bluetooth (`GET /api/ble/seen` `found`).
class BleFound {
  const BleFound({
    required this.mac,
    this.kind = 'bthome',
    this.encrypted = false,
    this.trigger = false,
    this.rssi,
    this.via,
    this.age,
    this.values = const {},
    this.buttons = const [],
  });

  final String mac;
  final String kind;

  /// Szyfrowany - potrzebny `localKey`.
  final bool encrypted;

  /// Nadaje tylko przy zdarzeniu (przycisk).
  final bool trigger;
  final int? rssi;

  /// Węzeł `btnode`, który go słyszy najlepiej.
  final String? via;

  /// s od ostatniego pakietu.
  final int? age;

  /// Podgląd wartości (`temp`, `hum`, `battery`...).
  final Json values;
  final List<String> buttons;

  /// Id urządzenia w hubie: `ble-<mac bez dwukropków>`.
  String get hubId => 'ble-${mac.replaceAll(':', '').toLowerCase()}';

  factory BleFound.fromJson(Json j) => BleFound(
    mac: asString(j['mac'], 'mac'),
    kind: asString(j['kind'], 'kind', 'bthome'),
    encrypted: asBool(j['encrypted'], 'encrypted'),
    trigger: asBool(j['trigger'], 'trigger'),
    rssi: asIntOrNull(j['rssi'], 'rssi'),
    via: asStringOrNull(j['via'], 'via'),
    age: asIntOrNull(j['age'], 'age'),
    values: asObjectOrNull(j['values'], 'values') ?? const {},
    buttons: [
      for (final b in (j['buttons'] is List ? j['buttons'] as List : const []))
        if (b is String) b,
    ],
  );
}

/// Czujnik `btsensor` sparowany w tym szukaniu (`GET /api/ble/seen` `paired`, pkt 15.6): klucz ustalony z hubem,
/// czeka na zatwierdzenie w aplikacji. `id` = czujnik już dodany (nowy klucz do zatwierdzenia).
class BlePaired {
  const BlePaired({required this.mac, this.id});

  final String mac;
  final String? id;

  factory BlePaired.fromJson(Json j) => BlePaired(mac: asString(j['mac'], 'mac'), id: asStringOrNull(j['id'], 'id'));
}

/// Wynik `GET /api/ble/seen`: szukanie trwa (`remaining` s), węzły `btnode`, sparowane i znalezione czujniki.
/// Hub sprzed 0.3.33 nie zwraca `paired` (pusta lista).
class BleSeen {
  const BleSeen({
    this.scanning = false,
    this.remaining,
    this.nodes = const [],
    this.paired = const [],
    this.found = const [],
  });

  final bool scanning;
  final int? remaining;
  final List<BleNode> nodes;
  final List<BlePaired> paired;
  final List<BleFound> found;

  factory BleSeen.fromJson(Json j) => BleSeen(
    scanning: asBool(j['scanning'], 'scanning'),
    remaining: asIntOrNull(j['remaining'], 'remaining'),
    paired: [
      for (final p in (j['paired'] is List ? j['paired'] as List : const []))
        if (p is Map) BlePaired.fromJson(p.cast<String, dynamic>()),
    ],
    nodes: [
      for (final n in (j['nodes'] is List ? j['nodes'] as List : const []))
        if (n is Map) BleNode.fromJson(n.cast<String, dynamic>()),
    ],
    found: [
      for (final f in (j['found'] is List ? j['found'] as List : const []))
        if (f is Map) BleFound.fromJson(f.cast<String, dynamic>()),
    ],
  );
}

/// `devicekey` urządzenia eWeLink (UUID, 36 znaków) - `localKey` przy dodawaniu do huba.
final ewelinkKeyPattern = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

/// Model eWeLink z kilkoma kanałami (cały moduł jako jedno urządzenie huba z `channels`, pkt 10.1).
bool ewelinkMultiChannel(String? model) => model == 'strip';

/// Urządzenie podrzędne (`GET /api/devices`).
class HubChild {
  const HubChild({
    required this.id,
    required this.adapter,
    required this.host,
    this.type,
    this.name,
    this.model,
    this.channel,
    this.channels,
    this.mirror = true,
    this.linked = false,
    this.online = false,
    this.error,
    this.state = const {},
    this.deviceId,
  });

  final String id;
  final HubAdapter adapter;
  final String host;

  /// `switch` / `dimmer` / `sensor`; null = hub jeszcze wykrywa.
  final String? type;
  final String? name;
  final String? model;
  final int? channel;

  /// eWeLink: cały moduł jako jedno urządzenie (2-4 kanały; starsze wpisy - osobny wpis na [channel]).
  final int? channels;

  /// false = bez lustra w chmurze (np. termostat tylko do automatyk).
  final bool mirror;

  /// Zapis w chmurze działa (właściciel wpisał `deviceIndex/{id}/via`).
  final bool linked;
  final bool online;

  /// `offline`, `unauthorized`, `password`, `not_gen2`, `key` (eWeLink: zły klucz), `HTTP 404`…
  final String? error;
  final Json state;

  /// eWeLink: `deviceId` (z odpowiedzi huba albo z id `ewelink-<deviceId>[-N]`).
  final String? deviceId;

  String get label => name?.isNotEmpty == true ? name! : id;

  factory HubChild.fromJson(Json j) => HubChild(
    id: asString(j['id'], 'id'),
    adapter: HubAdapter.fromWire(j['adapter']),
    host: asString(j['host'], 'host'),
    type: asStringOrNull(j['type'], 'type'),
    name: asStringOrNull(j['name'], 'name'),
    model: asStringOrNull(j['model'], 'model'),
    channel: asIntOrNull(j['channel'], 'channel'),
    channels: asIntOrNull(j['channels'], 'channels'),
    mirror: j['mirror'] != false,
    linked: asBool(j['linked'], 'linked'),
    online: asBool(j['online'], 'online'),
    error: asStringOrNull(j['error'], 'error'),
    state: asObjectOrNull(j['state'], 'state') ?? const {},
    deviceId:
        asStringOrNull(j['deviceId'], 'deviceId') ??
        RegExp(r'^ewelink-([0-9a-zA-Z]+)').firstMatch(asString(j['id'], 'id'))?.group(1),
  );
}

/// Znalezione w sieci, jeszcze niedodane (`GET /api/discover`).
class HubFound {
  const HubFound({required this.adapter, required this.host, this.id, this.model, this.type, this.deviceId});

  final HubAdapter adapter;
  final String host;
  final String? id;
  final String? model;
  final String? type;

  /// eWeLink: identyfikator urządzenia z TXT `id`.
  final String? deviceId;

  factory HubFound.fromJson(Json j) => HubFound(
    adapter: HubAdapter.fromWire(j['adapter']),
    host: asString(j['host'], 'host'),
    id: asStringOrNull(j['id'], 'id'),
    model: asStringOrNull(j['model'], 'model'),
    type: asStringOrNull(j['type'], 'type'),
    deviceId: asStringOrNull(j['deviceId'], 'deviceId'),
  );
}

/// Wynik wykrywania: skan trwa ~10 s w tle, aplikacja odpytuje, aż `scanning: false`.
class HubDiscovery {
  const HubDiscovery({required this.scanning, this.age, this.found = const []});

  final bool scanning;
  final int? age;
  final List<HubFound> found;

  factory HubDiscovery.fromJson(Json j) => HubDiscovery(
    scanning: asBool(j['scanning'], 'scanning'),
    age: asIntOrNull(j['age'], 'age'),
    found: [
      for (final f in (j['found'] is List ? j['found'] as List : const []))
        if (f is Map) HubFound.fromJson(f.cast<String, dynamic>()),
    ],
  );
}

/// Automatyka (`homes/{h}/automations/{id}`, ARCHITEKTURA pkt 4.5). Wyzwalacze, warunki i akcje zostają
/// mapami JSON - edytor buduje znane rodzaje, nieznane przenosi bez zmian.
class Automation {
  const Automation({
    required this.id,
    required this.name,
    this.enabled = true,
    this.when = const [],
    this.conditions = const [],
    this.then = const [],
    this.mode = 'single',
    this.updatedAt,
    this.owner,
    this.extra = const {},
    this.omitted = const {},
  });

  final String id;
  final String name;
  final bool enabled;
  final List<Json> when;

  /// `if`.
  final List<Json> conditions;
  final List<Json> then;

  /// `single` albo `restart` - nowe wyzwolenie przerywa trwające wykonanie i zaczyna od początku.
  final String mode;

  /// ms; przy uzgadnianiu z chmurą wygrywa nowszy.
  final int? updatedAt;

  /// Urządzenie, z którego ekranu automatykę utworzono (np. „Przyciski zdalne” zegara, ARCHITEKTURA 4.5).
  final String? owner;

  /// Pola najwyższego poziomu, których ta wersja nie zna (np. z nowszej aplikacji) - zapisują się bez zmian.
  /// Jawne `"mode":"single"` też tu zostaje, żeby zapis bez zmian dał ten sam dokument.
  final Json extra;

  /// Pola (`enabled`, `if`), których w dokumencie nie było - z domyślną wartością dalej się ich nie dopisuje.
  final Set<String> omitted;

  Automation copyWith({
    String? id,
    String? name,
    bool? enabled,
    List<Json>? when,
    List<Json>? conditions,
    List<Json>? then,
    String? mode,
    Json? extra,
  }) => Automation(
    id: id ?? this.id,
    name: name ?? this.name,
    enabled: enabled ?? this.enabled,
    when: when ?? this.when,
    conditions: conditions ?? this.conditions,
    then: then ?? this.then,
    mode: mode ?? this.mode,
    updatedAt: updatedAt,
    owner: owner,
    extra: extra ?? this.extra,
    omitted: omitted,
  );

  /// Ta sama reguła, edytowana od wersji [updatedAt] (szkic mógł powstać z dawniejszej).
  Automation basedOn(int? updatedAt) => Automation(
    id: id,
    name: name,
    enabled: enabled,
    when: when,
    conditions: conditions,
    then: then,
    mode: mode,
    updatedAt: updatedAt,
    owner: owner,
    extra: extra,
    omitted: omitted,
  );

  /// Automatyka z kilku stosów to kilka reguł o wspólnym [group] (dopisuje je aplikacja, hub tylko przechowuje).
  String? get group => extra['group'] is String && extra['group'] != '' ? extra['group'] as String : null;

  /// Który to stos w grupie.
  int get order => extra['order'] is num ? (extra['order'] as num).toInt() : 0;

  static const _known = {'name', 'enabled', 'when', 'if', 'then', 'updatedAt', 'owner'};

  static List<Json> _list(Object? v) => [
    for (final x in (v is List ? v : const []))
      if (x is Map) x.cast<String, dynamic>(),
  ];

  factory Automation.fromJson(String id, Json j) => Automation(
    id: id,
    name: asString(j['name'], 'name', id),
    enabled: j['enabled'] != false,
    when: _list(j['when']),
    conditions: _list(j['if']),
    then: _list(j['then']),
    mode: asString(j['mode'], 'mode', 'single'),
    updatedAt: j['updatedAt'] is num ? (j['updatedAt'] as num).toInt() : null,
    owner: j['owner'] is String ? j['owner'] as String : null,
    extra: {
      for (final e in j.entries)
        if (!_known.contains(e.key)) e.key: e.value,
    }..removeWhere((k, v) => k == 'mode' && v != 'single'),
    omitted: {
      for (final k in const ['enabled', 'if'])
        if (!j.containsKey(k)) k,
    },
  );

  Json toJson({int? updatedAt}) => {
    ...extra,
    'name': name,
    if (!enabled || !omitted.contains('enabled')) 'enabled': enabled,
    'when': when,
    if (conditions.isNotEmpty || !omitted.contains('if')) 'if': conditions,
    'then': then,
    if (mode != 'single') 'mode': mode,
    'updatedAt': ?(updatedAt ?? this.updatedAt),
    'owner': ?owner,
  };
}

/// Wynik jednego warunku z próby w hubie: [path] np. `then[0].if[1].any[0]`, null = brak danych; [now] - przy warunku
/// z `for`: wynik bez patrzenia, jak długo trwa.
typedef RuleTestCondition = ({String path, bool? result, bool? now});

/// Odpowiedź `POST /api/automations/test`: hub sprawdza regułę i warunki, niczym nie steruje.
class RuleTest {
  const RuleTest({this.problems = const [], this.conditions = const []});

  /// Dlaczego hub nie przyjąłby reguły.
  final List<String> problems;
  final List<RuleTestCondition> conditions;

  factory RuleTest.fromJson(Json j) {
    bool? flag(Object? v) => v is bool ? v : null;
    return RuleTest(
      problems: [for (final p in (j['problems'] is List ? j['problems'] as List : const [])) '$p'],
      conditions: [
        for (final c in (j['conditions'] is List ? j['conditions'] as List : const []))
          if (c is Map && c['path'] is String)
            (path: c['path'] as String, result: flag(c['result']), now: flag(c['now'])),
      ],
    );
  }
}

/// Lista `blocks` z `GET /api/automations` albo ze State huba (poza domem).
Set<String> hubBlocks(Json? j) => {
  for (final b in (j?['blocks'] is List ? j!['blocks'] as List : const []))
    if (b is String) b,
};

/// `GET /api/automations` - wpisy i diagnostyka huba.
class AutomationsInfo {
  const AutomationsInfo({
    this.blocks = const {},
    this.items = const [],
    this.problems = const [],
    this.sunrise,
    this.sunset,
    this.timeKnown = true,
    this.pendingSync = 0,
  });

  /// Bloki spoza podstawowego zestawu, które ten hub wykonuje (`any`, `not`, `wait`…); starszy hub ich nie podaje.
  final Set<String> blocks;

  final List<Automation> items;

  /// Np. `taras: when[0] time` - wpis z błędem hub pomija w całości.
  final List<String> problems;
  final String? sunrise;
  final String? sunset;
  final bool timeKnown;
  final int pendingSync;

  factory AutomationsInfo.fromJson(Json j) {
    final items = asObjectOrNull(j['items'], 'items') ?? const {};
    return AutomationsInfo(
      blocks: hubBlocks(j),
      items: [
        for (final e in items.entries)
          if (e.value is Map) Automation.fromJson(e.key, (e.value as Map).cast<String, dynamic>()),
      ]..sort((a, b) => a.name.compareTo(b.name)),
      problems: [for (final p in (j['problems'] is List ? j['problems'] as List : const [])) '$p'],
      sunrise: asStringOrNull(j['sunrise'], 'sunrise'),
      sunset: asStringOrNull(j['sunset'], 'sunset'),
      timeKnown: j['timeKnown'] != false,
      pendingSync: asInt(j['pendingSync'], 'pendingSync'),
    );
  }
}

/// Wpis dziennika (`homes/{h}/automationLog`, `GET /api/automations/log`).
class HubLogEntry {
  const HubLogEntry({
    required this.ts,
    required this.kind,
    this.id,
    this.name,
    this.trigger,
    this.ok = true,
    this.error,
    this.text,
  });

  final int ts;

  /// `scene` | `automation` | `log`.
  final String kind;
  final String? id;
  final String? name;
  final String? trigger;
  final bool ok;
  final String? error;
  final String? text;

  factory HubLogEntry.fromJson(Json j) => HubLogEntry(
    ts: j['ts'] is num ? (j['ts'] as num).toInt() : 0,
    kind: asString(j['kind'], 'kind', 'log'),
    id: asStringOrNull(j['id'], 'id'),
    name: asStringOrNull(j['name'], 'name'),
    trigger: asStringOrNull(j['trigger'], 'trigger'),
    ok: j['ok'] != false,
    error: asStringOrNull(j['error'], 'error'),
    text: asStringOrNull(j['text'], 'text'),
  );
}

/// Powiadomienie z huba (`homes/{h}/notifications/{klucz}`, akcja `notify`).
class HubNotification {
  const HubNotification({required this.key, required this.ts, required this.text, this.level = 'info', this.id});

  final String key;
  final int ts;
  final String text;

  /// `info` | `warning` | `alarm`.
  final String level;

  /// Automatyka, która je wysłała.
  final String? id;

  factory HubNotification.fromJson(String key, Json j) => HubNotification(
    key: key,
    ts: j['ts'] is num ? (j['ts'] as num).toInt() : 0,
    text: asString(j['text'], 'text'),
    level: asString(j['level'], 'level', 'info'),
    id: asStringOrNull(j['id'], 'id'),
  );
}

/// Identyfikator automatyki / sceny w hubie: `[a-z0-9-]`, 3-40 znaków.
String hubDocId(String name) {
  const pl = {'ą': 'a', 'ć': 'c', 'ę': 'e', 'ł': 'l', 'ń': 'n', 'ó': 'o', 'ś': 's', 'ź': 'z', 'ż': 'z'};
  final base = name
      .toLowerCase()
      .split('')
      .map((c) => pl[c] ?? c)
      .join()
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp('^-+|-+\$'), '');
  final suffix = DateTime.now().millisecondsSinceEpoch.toRadixString(36).substring(4);
  final id = base.isEmpty ? 'a-$suffix' : '${base.length > 30 ? base.substring(0, 30) : base}-$suffix';
  return id.length < 3 ? '$id-x' : id;
}
