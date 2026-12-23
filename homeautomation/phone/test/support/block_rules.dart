// Przykładowe reguły do testów edytora puzli. Nazwy urządzeń są umowne.
// Pierwsze trzy to przykłady z planu (AUTOMATYZACJE-PUZLE.md pkt 4.3), „dokladniej” używa bloków z etapu 2.

import 'package:homeautomation/models/json_utils.dart';

const ruleExamples = <String, Map<String, dynamic>>{
  'hol': {
    'name': 'Światło w holu po zmroku',
    'enabled': true,
    'mode': 'restart',
    'when': [
      {'device': 'switch4-hol', 'point': 'in3', 'eq': true},
    ],
    'if': [
      {'sun': 'night'},
    ],
    'then': [
      {
        'device': 'switch4-hol',
        'set': {'on1': true},
      },
      {'delay': 120},
      {
        'device': 'switch4-hol',
        'set': {'on1': false},
      },
    ],
  },
  'przycisk': {
    'name': 'Przycisk przy łóżku',
    'enabled': true,
    'when': [
      {'device': 'ble-przycisk', 'button': 'btn1', 'press': 'short'},
    ],
    'if': <Object>[],
    'then': [
      {
        'if': [
          {'sun': 'night'},
        ],
        'then': [
          {'scene': 'wieczor'},
        ],
        'else': [
          {
            'device': 'sonoff-salon',
            'set': {'toggle': true},
          },
        ],
      },
    ],
  },
  'dokladniej': {
    'name': 'Światło w holu, dokładniej',
    'enabled': true,
    'when': [
      {'device': 'switch4-hol', 'point': 'in3', 'eq': true},
    ],
    'if': [
      {
        'any': [
          {'sun': 'night'},
          {'device': 'hub-dom', 'point': 'weather.rain3h', 'gt': 0},
        ],
      },
    ],
    'then': [
      {
        'device': 'switch4-hol',
        'set': {'on1': true},
      },
      {
        'wait': [
          {'device': 'switch4-hol', 'point': 'in3', 'eq': false},
        ],
        'for': 120,
        'timeout': 1800,
      },
      {
        'device': 'switch4-hol',
        'set': {'on1': false},
      },
    ],
  },
  'wszystko': {
    'name': 'Wszystkie bloki, które hub zna',
    'enabled': false,
    'mode': 'single',
    'updatedAt': 1700000000000,
    'owner': 'zegar-biurko',
    'nowePole': {'a': 1},
    'when': [
      {
        'time': '06:30',
        'days': [1, 2, 3, 4, 5],
      },
      {'sun': 'sunset', 'offset': -15},
      {
        'sun': 'sunrise',
        'days': [6, 7],
      },
      {'device': 'ble-okno', 'point': 'window', 'eq': true, 'for': 600},
      {'device': 'ble-salon', 'point': 'temp', 'lt': 18.5},
      {'device': 'switch4-hol', 'input': 'in1', 'press': 'double'},
      {'scene': 'wychodze'},
      {'cosNowego': 1},
    ],
    'if': [
      {
        'time': '22:00-06:00',
        'days': [5],
      },
      {
        'days': [6, 7],
      },
      {'device': 'termostat-dol', 'point': 'mode', 'ne': 'auto'},
      {'device': 'hub-dom', 'point': 'weather.temp', 'gte': -2.5, 'for': 60},
      {'sun': 'day', 'dopisek': true},
    ],
    'then': [
      {
        'device': 'termostat-dol',
        'set': {'target': 21.5},
      },
      {'delay': 0.5},
      {'scene': 'wieczor'},
      {'notify': 'Okno otwarte', 'level': 'warning'},
      {'notify': 'Bez wagi'},
      {'log': 'wpis'},
      {
        'device': 'zegar-biurko',
        'set': {
          'bubble': {'text': 'Obiad', 'id': 'obiad'},
        },
      },
      {
        'if': [
          {'device': 'switch4-hol', 'point': 'on1', 'eq': false},
          {'device': 'ble-salon', 'point': 'hum', 'gt': 60},
          {'sun': 'night'},
        ],
        'else': [
          {
            'if': [
              {'sun': 'day'},
            ],
            'then': [
              {'log': 'głębiej'},
            ],
            'else': <Object>[],
          },
        ],
      },
      {'repeat': 3, 'do': <Object>[]},
    ],
  },
  // „jeżeli” jako jedyny krok: zapisane tak jak dziś robi to formularz, a nie jako warunek reguły.
  'krok': {
    'name': 'Jeżeli jako krok',
    'enabled': true,
    'when': [
      {'scene': 'wychodze'},
    ],
    'if': <Object>[],
    'then': [
      {
        'if': [
          {'device': 'ble-okno', 'point': 'window', 'eq': true},
        ],
        'then': [
          {'notify': 'Okno w kuchni jest otwarte', 'level': 'warning'},
        ],
      },
    ],
  },
};

/// Jedna automatyka z dwoma stosami: przycisk i zachód słońca.
const twoStacks = <(String, Json)>[
  (
    'swiatla',
    {
      'group': 'swiatla',
      'order': 0,
      'name': 'Światła',
      'enabled': true,
      'when': [
        {'device': 'ble-przycisk', 'input': 'btn1', 'press': 'short'},
      ],
      'if': <Json>[],
      'then': [
        {
          'device': 'sonoff-salon',
          'set': {'toggle': true},
        },
      ],
    },
  ),
  (
    'swiatla-2',
    {
      'group': 'swiatla',
      'order': 1,
      'name': 'Światła',
      'enabled': true,
      'when': [
        {'sun': 'sunset'},
      ],
      'if': <Json>[],
      'then': [
        {
          'device': 'switch4-hol',
          'set': {'on1': true},
        },
        {'delay': 7200},
      ],
    },
  ),
];

/// Timer: ruch go uruchamia, przycisk resetuje, zamknięcie okna zatrzymuje, koniec gasi światło.
final timerStacks = <(String, Json)>[
  for (final (i, (event, step)) in const [
    ({'device': 'switch4-hol', 'input': 'in3', 'press': 'down'}, {'timer': 'światło', 'start': 600}),
    ({'device': 'ble-przycisk', 'input': 'btn1', 'press': 'short'}, {'timer': 'światło', 'reset': true}),
    ({'device': 'ble-okno', 'point': 'window', 'eq': false}, {'timer': 'światło', 'cancel': true}),
    (
      {'timer': 'światło'},
      {
        'device': 'switch4-hol',
        'set': {'on1': false},
      },
    ),
  ].indexed)
    (
      'timer-$i',
      {
        'group': 'timer-0',
        'order': i,
        'name': 'Światło na czas',
        'enabled': true,
        'when': [event],
        'if': <Json>[],
        'then': [step],
      },
    ),
];

/// Sceny: dwie pierwsze to wspólne przykłady huba i aplikacji (docs/automatyzacje-przyklady.json), „obce” ma pola
/// i kroki, których ta wersja nie zna, i powiadomienie bez wagi.
const sceneExamples = <String, Map<String, dynamic>>{
  'wychodze': {
    'name': 'Wychodzę',
    'actions': [
      {
        'device': 'sonoff-salon',
        'set': {'on': false},
      },
      {
        'wait': [
          {'device': 'czujnik-drzwi', 'point': 'door', 'eq': false},
        ],
        'timeout': 300,
      },
      {
        'if': [
          {'device': 'czujnik-salon', 'point': 'motion', 'eq': true},
        ],
        'then': [
          {'stop': true},
        ],
      },
      {
        'device': 'termostat-dom',
        'set': {'target': 18},
      },
    ],
  },
  'dobranoc': {
    'name': 'Dobranoc',
    'actions': [
      {'timer': 'pranie', 'cancel': true},
      {
        'skip': {'timer': 'światło w holu', 'start': 1},
      },
    ],
  },
  'obce': {
    'name': 'Obce',
    'icon': 'moon',
    'actions': [
      {'notify': 'Idę spać'},
      {'delay': 0.5, 'note': 'chwila'},
      {
        'device': 'lampa',
        'set': {'on': true, 'brightness': 40},
        'retry': 2,
      },
      {'teleport': 5},
      {
        'if': [
          {'sun': 'night'},
        ],
        'then': [
          {'log': 'noc'},
        ],
      },
    ],
  },
};

/// Scena, której hub nie przyjmie, i miejsce, które wskaże (ten sam plik).
const badScene = {
  'actions': [
    {
      'if': [
        {'sun': 'day'},
      ],
      'then': [
        {
          'repeat': 2,
          'do': [
            {'log': 'a'},
            {'teleport': 5},
          ],
        },
      ],
    },
  ],
};
const badSceneProblem = 'actions[0].then[0].do[1] unknown';
