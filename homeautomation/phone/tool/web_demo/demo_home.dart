// Wymyślony dom w pamięci: baza i hub, który odpowiada na „pobierz reguły”. Do testów i podglądu strony.

import 'dart:async';

import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/data/cloud_store.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/web/web_store.dart';

import '../../test/support/memory_cloud_store.dart';
import 'demo_sonoffs.dart';

/// Jak zachowuje się hub.
enum DemoHub {
  ok,

  /// Ostatni kontakt przed godziną.
  offline,

  /// Bez listy nowych bloków.
  old,

  /// Pomija reguły, które mają w nazwie „zła”.
  picky,

  /// Nie potwierdza polecenia.
  mute,

  /// Potwierdza każdą regułę (od hub 0.3.63). Z „zła” w nazwie nie wykonuje, „duża” nie przyjmuje, przy „uwaga”
  /// pomija krok.
  confirms,

  /// Potwierdza, ale bardzo późno: dopiero po [DemoHome.confirm].
  late,
}

const demoBlocks = ['any', 'all', 'not', 'wait', 'repeat', 'stop', 'skip', 'condFor', 'cmpPoint', 'timer', 'event'];

const demoHubId = 'hub-demo';

Json _point(String key, String name, String kind, [Json more = const {}]) => {
  'key': key,
  'name': name,
  'kind': kind,
  'access': 'control',
  ...more,
};

const _temp = {'unit': '°C', 'decimals': 1};

const demoRules = <String, Json>{
  'hol-po-zmroku': {
    'name': 'Światło w holu po zmroku',
    'enabled': true,
    'mode': 'restart',
    'when': [
      {'device': 'node-hol', 'point': 'motion', 'eq': true},
    ],
    'if': [
      {'sun': 'night'},
    ],
    'then': [
      {
        'device': 'node-hol',
        'set': {'lamp': true},
      },
      {'delay': 120},
      {
        'device': 'node-hol',
        'set': {'lamp': false},
      },
    ],
    'updatedAt': 1000,
  },
  'cieplo-w-salonie': {
    'name': 'Ciepło w salonie',
    'enabled': true,
    'when': [
      {'device': 'node-salon', 'point': 'temp', 'lt': 19},
    ],
    'if': <Object>[],
    'then': [
      {'notify': 'W salonie jest chłodno', 'level': 'info'},
    ],
    'updatedAt': 1000,
  },
};

class DemoHome {
  /// [sonoffs]: hub umie Sonoffy z konta eWeLink (od 0.3.65).
  DemoHome({
    this.hub = DemoHub.ok,
    this.answer = const Duration(milliseconds: 600),
    Map<String, Json>? rules,
    bool sonoffs = false,
  }) {
    if (sonoffs) this.sonoffs = DemoSonoffs(this);
    for (final (id, name) in const [('dom', 'Dom'), ('domek', 'Domek nad jeziorem')]) {
      store.set('users/$owner/homes/$id', true);
      store.set('homes/$id/name', name);
      store.set('homes/$id/ownerUid', owner);
    }
    // Tylko domownik, nie właściciel.
    store.set('users/$owner/homes/rodzice', true);
    store.set('homes/rodzice/name', 'U rodziców');
    store.set('homes/rodzice/ownerUid', 'ktos-inny');

    store.set('homes/dom/scenes', {
      'wieczor': {'name': 'Wieczór', 'actions': <Object>[]},
    });
    _device(
      demoHubId,
      'hub',
      'Hub',
      {
        'automations': 0,
        if (hub != DemoHub.old) 'blocks': demoBlocks,
        'timeKnown': true,
        'weather': {'temp': 6.5},
        'astro': {'sunrise': '06:41', 'sunset': '16:32'},
      },
      [_point('weather.temp', 'Temperatura na dworze', 'sensor', _temp)],
    );
    _device(
      'node-hol',
      'sensor',
      'Hol',
      {'motion': true, 'lamp': false, 'door': false},
      [
        _point('lamp', 'Światło w holu', 'switch'),
        _point('motion', 'Czujka ruchu', 'status'),
        _point('door', 'Drzwi wejściowe', 'status'),
      ],
    );
    _device(
      'node-salon',
      'sensor',
      'Salon',
      {'temp': 21.4, 'hum': 48, 'lamp': true},
      [
        _point('temp', 'Temperatura', 'sensor', _temp),
        _point('hum', 'Wilgotność', 'sensor', {'unit': '%', 'decimals': 0}),
        _point('lamp', 'Lampa stojąca', 'switch'),
      ],
    );
    _device(
      'panel-demo',
      'panel',
      'Panel salon',
      {'page': 'salon'},
      const [],
      {
        'pages': [
          {
            'id': 'salon',
            'title': 'Salon',
            'buttons': [
              {
                'key': 'R2',
                'icon': 'movie',
                'label': 'Kino',
                'press': {'event': 'kino'},
              },
            ],
          },
        ],
      },
    );
    store.set('homes/dom/automations', rules ?? demoRules);
    _count();
    if (_confirms) confirm();
    store.onPush = _command;
    this.sonoffs?.start();
  }

  bool get _confirms => hub == DemoHub.confirms || hub == DemoHub.late;
  String get fw => sonoffs != null ? '0.3.65' : (_confirms ? '0.3.63' : '0.3.62');

  /// null = starszy hub.
  DemoSonoffs? sonoffs;

  final _runs = <String, int>{};

  /// Zapis potwierdzeń jak w hubie (API.md „Potwierdzenie reguł w chmurze”).
  void confirm() {
    Json of(String kind) {
      final all = store.get('homes/dom/$kind');
      return {
        for (final e in (all is Map ? all : const <Object?, Object?>{}).entries)
          '${e.key}': _entry('$kind/${e.key}', (e.value as Map).cast<String, dynamic>()),
      };
    }

    store.set('$path/rules', {'fw': fw, 'automations': of('automations'), 'scenes': of('scenes')});
  }

  Object _entry(String key, Json doc) {
    final at = doc['updatedAt'] as int? ?? 0, name = '${doc['name']}'.toLowerCase();
    if (name.contains('duża')) return {'at': at, 'runs': ?_runs[key], 'error': 'too_large'};
    if (name.contains('zła')) {
      return {
        'at': at,
        'problems': ['if[0] point'],
      };
    }
    _runs[key] = at;
    if (!name.contains('uwaga')) return at;
    return {
      'at': at,
      'runs': at,
      'warnings': ['then[1] unknown'],
    };
  }

  static const owner = 'demo-uid';
  static const path = 'homes/dom/devices/$demoHubId';

  final DemoHub hub;
  final Duration answer;
  final store = MemoryCloudStore();

  /// Polecenia, które doszły do huba.
  final commands = <Object>[];

  void _device(String id, String type, String name, Json state, List<Json> points, [Json config = const {}]) {
    final seen = DateTime.now().subtract(hub == DemoHub.offline ? const Duration(hours: 1) : Duration.zero);
    store.set('homes/dom/deviceIndex/$id', {'type': type, 'name': name, if (type != 'hub') 'via': demoHubId});
    store.set('homes/dom/devices/$id', {
      'info': {'type': type, 'name': name, if (type != 'hub') 'via': demoHubId, if (type == 'hub') 'fw': fw},
      'state': {'id': id, ...state},
      'config': {'name': name, ...config},
      'describe': {'type': type, 'points': points},
      'lastSeen': seen.millisecondsSinceEpoch,
    });
  }

  /// Podgląd: hub cały czas daje znak życia.
  void keepAlive() => Timer.periodic(const Duration(minutes: 1), (_) {
    if (hub == DemoHub.offline) return;
    for (final id in [demoHubId, 'node-hol', 'node-salon', 'panel-demo', ...?sonoffs?.onlineIds]) {
      store.set('homes/dom/devices/$id/lastSeen', DateTime.now().millisecondsSinceEpoch);
    }
  });

  bool _bad(Object? rule) => hub == DemoHub.picky && '${(rule as Map)['name']}'.toLowerCase().contains('zła');

  void _count() {
    final rules = store.get('homes/dom/automations');
    final n = rules is Map ? rules.values.where((r) => (r as Map)['enabled'] != false && !_bad(r)).length : 0;
    store.set('$path/state/automations', n);
  }

  Future<void> _command(String where, String key, Object value) async {
    commands.add(value);
    if (hub == DemoHub.offline || hub == DemoHub.mute) return;
    if (await sonoffs?.command(where, key, value as Map) ?? false) return;
    await Future<void>.delayed(answer);
    store.set('$path/lastCommand', {'key': key, 'ok': true});
    await Future<void>.delayed(answer);
    _count();
    if (hub == DemoHub.confirms) confirm();
  }
}

/// Zalogowany właściciel [home]; baza za tą samą osłoną co na prawdziwej stronie.
class DemoAccess extends CloudAccess {
  DemoAccess(this.home);

  final DemoHome home;

  @override
  late final CloudStore store = WebPageStore(home.store);

  @override
  String? get unavailableReason => null;
  @override
  String get uid => DemoHome.owner;
  @override
  String get email => 'przyklad@example.com';
  @override
  String get apiKey => '';
  @override
  String get dbUrl => '';
}
