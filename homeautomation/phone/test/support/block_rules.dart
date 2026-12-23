// Przykładowe reguły do testów edytora puzli. Nazwy urządzeń są umowne.
// Pierwsze trzy to przykłady z planu (AUTOMATYZACJE-PUZLE.md pkt 4.3), „dokladniej” używa bloków z etapu 2.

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
