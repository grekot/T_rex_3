// Duży zmyślony dom do podglądu i testów całej strony: baza w pamięci, a za nią atrapy urządzeń z tool/fake.
// Hub odpowiada na zwykłe polecenia i na zaszyfrowane wywołania właściciela tak, jak opisuje API.md pkt 11a.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:homeautomation/models/json_utils.dart';

import '../../test/support/tunnel_hub.dart';
import '../fake/fake_thermostat_server.dart';
import 'demo_home.dart';

const _on = 'control';

/// Zwykłe urządzenie: stan i config zmienia Set, punkty z opisu.
class DemoNode extends FakeDevice {
  DemoNode({
    required super.id,
    required this.typeWire,
    required this.deviceName,
    required this.state,
    required this.points,
    Json config = const {},
    super.fw = '0.3.3',
  }) : config = {'name': deviceName, ...config} {
    wifiApSupported = true;
  }

  @override
  final String typeWire;
  @override
  String deviceName;
  final Json state;
  final Json config;
  final List<Json> points;

  @override
  Json stateJson() => {'id': id, ...state};

  @override
  Json configJson() => config;

  @override
  Json describeJson() => {'type': typeWire, 'points': points};

  @override
  Map<String, String> applySet(Json v) {
    for (final MapEntry(:key, :value) in v.entries) {
      if (key.startsWith('toggle')) {
        final on = key.replaceFirst('toggle', 'on');
        state[on] = state[on] != true;
      } else if (state.containsKey(key)) {
        state[key] = value;
      } else {
        config[key] = value;
        if (key == 'name') deviceName = '$value';
      }
    }
    return const {};
  }
}

Json _p(String key, String name, String kind, [Json more = const {}]) => {
  'key': key,
  'name': name,
  'kind': kind,
  ...more,
};

const _temp = {'unit': '°C', 'decimals': 1}, _ctl = {'access': _on};

class DemoHouse extends DemoHome {
  DemoHouse._({super.answer = const Duration(milliseconds: 300), super.rules})
    : super(hub: DemoHub.confirms, sonoffs: true);

  static const hubId = 'hub-demo';
  static const aura = 'zegar-demo01', radio = 'zegar-demo02', panel = 'panel-demo01', thermostat = 'termostat-demo01';
  static const lights = 'ewelink-1000aa0001', bridge = 'bt-demo01', bedroom = 'ble-a4c1380000aa';

  final fakeHub = FakeHub(id: hubId, name: 'Hub', fw: '0.3.66')
    ..location = {'lat': 52.23, 'lon': 21.01}
    ..blocks = demoBlocks
    ..wifiApSupported = true;

  /// Urządzenia z własnym programem: id → atrapa.
  late final Map<String, FakeDevice> nodes = {
    aura: FakeClock(id: aura, name: 'Zegar w salonie', fw: '0.9.9', withBalance: true, withNightColor: true)
      ..fwId = 'salonduo-n16r8',
    radio: FakeClock(id: radio, name: 'Radio w kuchni', fw: '0.13.1')
      ..radio = {
        ...FakeClock().radio!,
        'stations': [
          {'name': 'Radio Przykład', 'url': 'https://radio.example/przyklad.mp3', 'gain': 0},
          {'name': 'Spokojna Fala', 'url': 'https://radio.example/fala.mp3', 'gain': 0},
        ],
      }
      ..radioStation = 'Radio Przykład',
    panel: DemoNode(
      id: panel,
      typeWire: 'panel',
      deviceName: 'Panel w przedpokoju',
      state: {'page': 'dom'},
      points: [
        _p('page', 'Strona', 'select', {
          'options': ['dom', 'wieczor'],
          ..._ctl,
        }),
      ],
      config: {'pages': _panelPages, 'home': 'dom', 'brightness': 80},
    ),
    bridge: FakeBtNode(id: bridge),
    thermostat: FakeThermostat(id: thermostat, name: 'Ogrzewanie'),
    'node-hol': DemoNode(
      id: 'node-hol',
      typeWire: 'sensor',
      deviceName: 'Hol',
      state: {'motion': false, 'lamp': false, 'door': false},
      points: [
        _p('lamp', 'Światło w holu', 'switch', _ctl),
        _p('motion', 'Czujka ruchu', 'status'),
        _p('door', 'Drzwi wejściowe', 'status'),
      ],
    ),
    'node-salon': DemoNode(
      id: 'node-salon',
      typeWire: 'sensor',
      deviceName: 'Salon',
      state: {'temp': 21.4, 'hum': 48, 'lamp': true},
      points: [
        _p('temp', 'Temperatura', 'sensor', _temp),
        _p('hum', 'Wilgotność', 'sensor', {'unit': '%', 'decimals': 0}),
        _p('lamp', 'Lampa stojąca', 'switch', _ctl),
      ],
    ),
  };

  late final TunnelHub tunnel;

  static const _panelPages = [
    {
      'id': 'dom',
      'title': 'Dom',
      'buttons': [
        {
          'key': 'L1',
          'icon': 'ceiling',
          'label': 'Sufit',
          'press': {
            'device': lights,
            'set': {'on1': 'toggle'},
          },
          'hold': {'scene': 'wszystko-wyl'},
          'holdIcon': 'all-off',
        },
        {
          'key': 'L2',
          'icon': 'lamp',
          'label': 'Lampa',
          'press': {
            'device': lights,
            'set': {'on2': 'toggle'},
          },
        },
        {
          'key': 'R1',
          'icon': 'radio',
          'label': 'Radio',
          'press': {
            'device': radio,
            'set': {'radioOn': 'toggle'},
          },
        },
        {
          'key': 'R2',
          'icon': 'movie',
          'label': 'Film',
          'press': {'scene': 'film'},
        },
      ],
    },
    {'id': 'wieczor', 'title': 'Wieczór', 'buttons': <Object>[]},
  ];

  static Future<DemoHouse> start({
    Map<String, Json>? rules,
    Duration answer = const Duration(milliseconds: 300),
  }) async {
    final h = DemoHouse._(answer: answer, rules: rules ?? {...demoRules, ..._moreRules});
    await h._fill();
    return h;
  }

  static const _moreRules = <String, Json>{
    'dobranoc': {
      'name': 'Dobranoc',
      'enabled': true,
      'when': [
        {'time': '23:00'},
      ],
      'then': [
        {
          'device': lights,
          'set': {'on1': false, 'on2': false},
        },
      ],
      'updatedAt': 1000,
    },
  };

  Future<void> _fill() async {
    // Zegar jest „sparowany” z hubem, więc hub ma jego token; telefony zna każde urządzenie osobno.
    for (final d in [fakeHub, ...nodes.values]) {
      d
        ..addPhone('Telefon Ani', uid: DemoHome.owner)
        ..addPhone('Tablet w kuchni', uid: 'demo-domownik', access: 'control');
    }
    void child(String id, String adapter, String name, Json state, {String host = '', Json more = const {}}) =>
        fakeHub.children[id] = {
          'id': id,
          'type': 'switch',
          'adapter': adapter,
          'host': host,
          'name': name,
          'mirror': true,
          'linked': true,
          'online': true,
          'state': state,
          ...more,
        };
    child(
      lights,
      'ewelink',
      'Światła w salonie',
      {'on': true, 'on1': true, 'on2': false, 'channels': 2},
      host: '192.168.1.60',
      more: {'channels': 2, 'deviceId': '1000aa0001', 'model': 'strip'},
    );
    child(
      bedroom,
      'ble',
      'Czujnik w sypialni',
      {'temp': 19.8, 'hum': 51, 'battery': 87, 'rssi': -64, 'via': bridge},
      more: {'type': 'sensor', 'deviceId': 'a4:c1:38:00:00:aa', 'model': 'BTHome'},
    );
    for (final n in nodes.values) {
      child(n.id, 'ownNode', n.deviceName, n.stateJson(), host: '192.168.1.7', more: {'type': n.typeWire});
    }
    fakeHub.bleNodes = [
      {'id': bridge, 'online': true, 'bleOk': true, 'scanAll': false, 'received': 120, 'lost': 0},
    ];
    fakeHub.nodeUpdates.addAll([
      for (final (id, now, next) in [(aura, '0.9.9', '0.10.0'), (radio, '0.13.1', null)])
        {
          'id': id,
          'fwId': nodes[id]!.fwId,
          'current': now,
          'available': ?next,
          'next': ?next,
          'ready': next != null,
          'state': 'idle',
        },
    ]);

    final now = DateTime.now(), ms = now.millisecondsSinceEpoch;
    store
      ..now = ms
      ..set('homes/dom/rooms', {
        'r1': {
          'name': 'Salon',
          'order': 0,
          'devices': ['node-salon', lights, aura],
        },
        'r2': {
          'name': 'Kuchnia',
          'order': 1,
          'devices': [radio, thermostat],
        },
        'r3': {
          'name': 'Przedpokój',
          'order': 2,
          'devices': [panel, 'node-hol'],
        },
        'r4': {
          'name': 'Sypialnia',
          'order': 3,
          'devices': [bedroom],
        },
      })
      ..set('homes/dom/scenes', {
        'film': {
          'name': 'Film',
          'actions': [
            {
              'device': lights,
              'set': {'on1': false, 'on2': true},
            },
          ],
        },
        'wszystko-wyl': {
          'name': 'Wyłącz światła',
          'actions': [
            {
              'device': lights,
              'set': {'on1': false, 'on2': false},
            },
          ],
        },
      })
      ..set('homes/dom/notifications', {
        'n1': {'ts': ms - 1200000, 'text': 'Pranie gotowe', 'level': 'info'},
        'n2': {'ts': ms - 9000000, 'text': 'Drzwi wejściowe są otwarte od 10 minut', 'level': 'warning'},
      })
      ..set('homes/dom/members', {
        DemoHome.owner: {'role': 'owner', 'name': 'Ania', 'email': 'przyklad@example.com'},
        'demo-domownik': {'role': 'member', 'name': 'Tomek', 'email': 'tomek@example.com'},
      })
      ..set('homes/dom/access/demo-domownik', {'all': 'control'})
      ..set('users/${DemoHome.owner}/dashboards/dom', {'start': _dashboard});
    for (final (id, base, field) in [
      ('node-salon', 21.0, 'temp'),
      (bedroom, 19.6, 'temp'),
      (aura, 21.6, 'temp'),
      (thermostat, 20.8, 'temp'),
    ]) {
      for (var i = 0; i < 24 * 4; i++) {
        final t = now.subtract(Duration(minutes: 15 * i));
        String two(int v) => v.toString().padLeft(2, '0');
        store.set('history/dom/$id/${t.year}-${two(t.month)}-${two(t.day)}/${two(t.hour)}${two(t.minute)}', {
          field: double.parse(
            (base + 0.9 * math.sin((t.hour * 60 + t.minute) / 1440 * 2 * math.pi)).toStringAsFixed(1),
          ),
        });
      }
    }
    mirror();
    tunnel = await TunnelHub.start(store, homeId: 'dom', hubId: hubId)
      ..on = _call;
  }

  static final _dashboard = {
    'name': 'Dom',
    'order': 0,
    'grid': 4,
    'sections': [
      {'id': 's1', 'title': 'Salon', 'room': 'r1'},
      {'id': 's2', 'title': 'Reszta domu'},
    ],
    'widgets': [
      {'id': 'w1', 'view': 'toggle', 'size': '1x1', 'device': lights, 'point': 'on1', 'section': 's1', 'w': 1, 'h': 1},
      {'id': 'w2', 'view': 'toggle', 'size': '1x1', 'device': lights, 'point': 'on2', 'section': 's1', 'w': 1, 'h': 1},
      {
        'id': 'w3',
        'view': 'value',
        'size': '1x1',
        'device': 'node-salon',
        'point': 'temp',
        'section': 's1',
        'w': 2,
        'h': 1,
      },
      {
        'id': 'w4',
        'view': 'chart',
        'size': '2x1',
        'device': 'node-salon',
        'point': 'temp',
        'section': 's1',
        'w': 4,
        'h': 2,
      },
      {
        'id': 'w5',
        'view': 'value',
        'size': '1x1',
        'device': bedroom,
        'point': 'temp',
        'label': 'Sypialnia',
        'section': 's2',
        'w': 2,
        'h': 1,
      },
      {
        'id': 'w6',
        'view': 'toggle',
        'size': '1x1',
        'device': radio,
        'point': 'radioOn',
        'section': 's2',
        'w': 1,
        'h': 1,
      },
      {'id': 'w7', 'view': 'scene', 'size': '1x1', 'sceneId': 'film', 'label': 'Film', 'section': 's2', 'w': 1, 'h': 1},
    ],
  };

  /// Lustro w bazie, jak robi hub: nowe urządzenia się pojawiają, usunięte znikają.
  void mirror() {
    final index = store.get('homes/dom/deviceIndex');
    for (final id in [...?(index is Map ? index.keys : null)]) {
      if (id != hubId && !fakeHub.children.containsKey(id)) {
        store
          ..set('homes/dom/deviceIndex/$id', null)
          ..set('homes/dom/devices/$id', null);
      }
    }
    void put(String id, String type, String name, Json state, Json config, Json describe, Json info) {
      // Osobno, żeby nie nadpisać `lastCommand` i `calls`.
      final p = 'homes/dom/devices/$id';
      store
        ..set('homes/dom/deviceIndex/$id', {'type': type, 'name': name, if (id != hubId) 'via': hubId})
        ..set('$p/info', {'type': type, 'name': name, if (id != hubId) 'via': hubId, ...info})
        ..set('$p/state', _clean(state))
        ..set('$p/describe', _clean(describe))
        ..set('$p/lastSeen', DateTime.now().millisecondsSinceEpoch);
      final calls = store.get('$p/config/calls');
      store.set('$p/config', _clean({...config, 'calls': ?calls}));
    }

    final rules = store.get('homes/dom/automations'), scenes = store.get('homes/dom/scenes');
    Map<String, Json> docs(Object? v) => {
      for (final e in (v is Map ? v : const <Object?, Object?>{}).entries)
        '${e.key}': (e.value as Map).cast<String, dynamic>(),
    };
    fakeHub.automations
      ..clear()
      ..addAll(docs(rules));
    fakeHub.scenes
      ..clear()
      ..addAll(docs(scenes));
    put(
      hubId,
      'hub',
      fakeHub.deviceName,
      {
        ...fakeHub.stateJson(),
        'cloud': true,
        'blocks': demoBlocks,
        'automations': fakeHub.automations.values.where((a) => a['enabled'] != false).length,
        'weather': {'temp': 6.5},
        'astro': {'sunrise': '06:41', 'sunset': '16:32'},
      },
      fakeHub.fullConfig,
      {
        'type': 'hub',
        'points': [_p('weather.temp', 'Temperatura na dworze', 'sensor', _temp)],
      },
      {'fw': fakeHub.fw, 'fwId': 'hub-n16r8'},
    );
    for (final n in nodes.values) {
      if (!fakeHub.children.containsKey(n.id)) continue;
      put(n.id, n.typeWire, n.deviceName, n.stateJson(), n.fullConfig, n.describeJson(), {
        'fw': n.fw,
        'fwId': ?n.fwId,
        'adapter': 'ownNode',
      });
    }
    for (final c in fakeHub.children.values) {
      if (nodes.containsKey(c['id'])) continue;
      final state = (c['state'] as Map).cast<String, dynamic>(), n = c['channels'];
      put(
        '${c['id']}',
        '${c['type']}',
        '${c['name']}',
        {'id': c['id'], ...state},
        {'name': c['name']},
        {
          'type': c['type'],
          'points': [
            if (n is int)
              for (var i = 1; i <= n; i++)
                _p('on$i', c['id'] == lights ? const ['Sufit', 'Lampa'][i - 1] : 'Kanał $i', 'switch', _ctl)
            else if (state.containsKey('on'))
              _p('on', 'Włączone', 'switch', _ctl),
            if (state.containsKey('temp')) _p('temp', 'Temperatura', 'sensor', _temp),
            if (state.containsKey('hum')) _p('hum', 'Wilgotność', 'sensor', {'unit': '%', 'decimals': 0}),
            if (state.containsKey('battery')) _p('battery', 'Bateria', 'sensor', {'unit': '%', 'decimals': 0}),
          ],
        },
        {'adapter': c['adapter']},
      );
    }
    confirm();
  }

  /// Baza nie przechowuje null ani pustych list.
  static Json _clean(Json v) => (jsonDecode(jsonEncode(v)) as Json)..removeWhere((_, x) => x == null);

  @override
  Future<void> command(String where, String key, Object value) async {
    final call = value is Map && value['call'] is Map;
    if (call) return;
    commands.add(value);
    if (await sonoffs!.command(where, key, value as Map)) return;
    final id = where.split('/').last;
    final values = (value['values'] as Map? ?? const {}).cast<String, dynamic>();
    await Future<void>.delayed(answer);
    final errors = _set(id, values);
    mirror();
    store
      ..set('commands/dom/$id/$key', null)
      ..set('homes/dom/devices/$id/lastCommand', {
        'key': key,
        'ok': errors.isEmpty,
        if (errors.isNotEmpty) 'errors': errors,
      });
  }

  Map<String, String> _set(String id, Json values) {
    if (id == hubId) {
      final calls = values.remove('calls');
      if (calls is Map && calls.length == 1 && calls.values.single == false) {
        store.set('homes/dom/devices/$hubId/config/calls/${calls.keys.single}', false);
      } else if (calls != null) {
        return {'calls': 'local_only'};
      }
      if (values.remove('reload') == true && values.isEmpty) return const {};
      final scene = fakeHub.scenes[values['runScene']];
      if (scene != null) {
        for (final a in (scene['actions'] as List? ?? const []).whereType<Map<Object?, Object?>>()) {
          if (a['set'] case final Map<Object?, Object?> s) _set('${a['device']}', s.cast<String, dynamic>());
        }
      }
      return fakeHub.applyCloud(values);
    }
    if (nodes[id] case final FakeDevice n) return n.applyCloud(values);
    final state = fakeHub.children[id]?['state'];
    if (state is! Map) return {'_': 'offline'};
    values.forEach((k, v) {
      final on = k.replaceFirst('toggle', 'on');
      state[on] = v == 'toggle' || k.startsWith('toggle') ? state[on] != true : v;
    });
    return const {};
  }

  // ------------------------------------------------------------ zaszyfrowane wywołania

  Future<(int, String)> _call(Json call) async {
    await Future<void>.delayed(answer);
    final method = call['method'] as String, path = call['path'] as String, id = call['id'] as String?;
    final body = call['body'] as String?;
    final r = await _route(method, path, id, body);
    mirror();
    return r;
  }

  static const _notAllowed = {'/api/backup', '/api/info', '/api/cloud', '/api/wifi/reset'};

  Future<(int, String)> _route(String method, String path, String? id, String? body) async {
    (int, String) json(Object o, [int code = 200]) => (code, jsonEncode(o));
    final node = RegExp(r'^/api/nodes/([^/]+)(/.*)$').firstMatch(path);
    final device = node == null ? fakeHub : nodes[node.group(1)];
    final local = node == null ? path : '/api${node.group(2)}';
    if (device == null) return json({'ok': false, 'error': 'not_found'}, 404);
    if (_notAllowed.contains(local) || (method == 'POST' && const {'/api/clients', '/api/ota'}.contains(local))) {
      return json({'ok': false, 'error': 'not_allowed'}, 403);
    }
    final sensitive =
        local == '/api/clients' || local == '/api/backup/restore' || (method != 'GET' && local.startsWith('/api/wifi'));
    if (sensitive && store.get('homes/dom/devices/$hubId/config/calls/sensitive') != true) {
      return json({'ok': false, 'error': 'sensitive_off'}, 403);
    }
    switch ((method, local)) {
      case ('GET', '/api/diag'):
        return json({
          'fw': device.fw,
          'resetReason': 'poweron',
          'boots': 12,
          'wdtResets': 0,
          'panics': 0,
          'brownouts': 0,
          'heapFree': 61000,
          'heapMin': 39000,
          'heapMaxBlock': 38000,
          'psramFree': 7900000,
          'uptime': 432000,
          'errors': <Object>[],
          'crashes': <Object>[],
          'coreDump': false,
        });
      case ('GET', '/api/log'):
        return (200, '07:00:01 Start\n07:00:04 Sieć: połączono\n07:00:09 Chmura: połączono\n07:15:00 Zapis historii\n');
      case ('GET', '/api/timers') when node == null:
        return json({'items': <Object>[]});
      case ('GET', '/api/weather/compare') when node == null:
        return json({'ok': false, 'error': 'not_found'}, 404);
    }
    final set = RegExp(r'^/api/devices/([^/]+)/set$').firstMatch(local);
    if (node == null && set != null) {
      final errors = _set(set.group(1)!, (jsonDecode(body ?? '{}') as Map).cast<String, dynamic>());
      return json({'ok': errors.isEmpty, if (errors.isNotEmpty) 'errors': errors}, errors.isEmpty ? 200 : 400);
    }
    final r = await device.handle(method, id == null ? local : '$local?id=${Uri.encodeQueryComponent(id)}', body: body);
    return (r.statusCode, await r.readAsString());
  }

  /// Podgląd: urządzenia cały czas dają znak życia.
  @override
  void keepAlive() => Timer.periodic(const Duration(seconds: 45), (_) => mirror());
}
