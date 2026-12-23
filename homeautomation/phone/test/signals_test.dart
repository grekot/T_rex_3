// Sygnały domu: nazwy, nadawcy, słuchacze i dopiski (models/signals.dart).

import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/scene.dart';
import 'package:homeautomation/models/signals.dart';

Automation _rule(String id, {List<Json> when = const [], List<Json> then = const [], bool on = true, Json? extra}) =>
    Automation(id: id, name: id, when: when, then: then, enabled: on, extra: extra ?? const {});

/// Panel, w którym klawisze [press] i [hold] (klawisz → sygnał) są na jednej stronie.
SignalPanel _panel(String name, {Map<String, String> press = const {}, Map<String, String> hold = const {}}) => (
  id: name,
  name: name,
  config: {
    'pages': [
      {
        'id': 'salon',
        'title': 'Salon',
        'buttons': [
          for (final k in {...press.keys, ...hold.keys})
            {
              'key': k,
              if (press[k] != null) 'press': {'event': press[k]},
              if (hold[k] != null) 'hold': {'event': hold[k]},
            },
        ],
      },
    ],
  },
);

void main() {
  test('nazwa: 32 bajty UTF-8, podobna tylko przy innej wielkości liter', () {
    expect(signalNameError('a' * 32), isNull);
    expect(signalNameError('a' * 33), isNotNull);
    expect(signalNameError('ż' * 16), isNull);
    expect(signalNameError('ż' * 17), isNotNull);
    expect(signalLookalike('Kino', ['noc', 'kino']), 'kino');
    expect(signalLookalike('ŻALUZJE', ['żaluzje']), 'żaluzje');
    expect(signalLookalike('kino', ['Kino', 'kino']), isNull);
    expect(signalLookalike('kino 2', ['kino']), isNull);
  });

  test('nazwy z reguł, scen i paneli, także z pominiętych kroków; pole `event` w Set to nie sygnał', () {
    final book = SignalBook(
      rules: [
        _rule(
          'a',
          when: [
            {'event': 'kino'},
          ],
          then: [
            {
              'if': [
                {'sun': 'night'},
              ],
              'then': [
                {'event': 'rolety w dół'},
              ],
            },
            {
              'skip': {'event': 'cisza'},
            },
            {
              'device': 'x',
              'set': {'event': 'nie sygnał'},
            },
          ],
        ),
      ],
      scenes: [
        Scene.fromJson('s', {
          'name': 'Dobranoc',
          'actions': [
            {'event': 'noc'},
          ],
        }),
      ],
      panels: [
        _panel('Panel salon', press: {'L1': 'Alarm'}, hold: {'L1': 'kino'}),
      ],
    );
    expect(book.names, ['Alarm', 'cisza', 'kino', 'noc', 'rolety w dół']);
    expect(book.senders('cisza'), isEmpty, reason: 'pominięty krok nic nie wysyła');
  });

  test('dopisek: klawisz, ilu jeszcze, automatyka, scena, nikt', () {
    final send = <Json>[
      {'event': 'kino'},
    ];
    SignalBook book({
      List<Automation>? rules = const [],
      List<SignalPanel> panels = const [],
      List<Scene> scenes = const [],
    }) => SignalBook(rules: rules, panels: panels, scenes: scenes);
    final salon = _panel('Panel salon', press: {'R2': 'kino'});
    expect(book(panels: [salon]).caption('kino'), 'Panel salon, R2, krótko');
    expect(
      book(
        panels: [salon],
        rules: [_rule('Wieczór', then: send)],
      ).caption('kino'),
      'Panel salon, R2, krótko i 1 inny',
    );
    expect(
      book(
        panels: [
          _panel('Panel sypialnia', hold: {'L3': 'kino'}),
          salon,
          _panel('Hol', press: {'L1': 'kino'}),
        ],
      ).caption('kino'),
      'Panel sypialnia, L3, przytrzymanie i 2 inne',
    );
    expect(
      book(
        panels: [
          _panel(
            'Hol',
            press: {
              for (final k in ['L1', 'L2', 'L3', 'L4', 'R1', 'R2']) k: 'kino',
            },
          ),
        ],
      ).caption('kino'),
      'Hol, L1, krótko i 5 innych',
    );
    expect(book(rules: [_rule('Wieczór', then: send)]).caption('kino'), 'wysyła automatyka „Wieczór”');
    expect(
      book(
        rules: [
          _rule('Rano', then: send, on: false),
          _rule('Wieczór', then: send),
        ],
      ).caption('kino'),
      'wysyła automatyka „Wieczór” i 1 inna',
      reason: 'włączone najpierw',
    );
    expect(book(rules: [_rule('Rano', then: send, on: false)]).caption('kino'), 'wysyła wyłączona automatyka „Rano”');
    expect(
      book(
        scenes: [
          Scene.fromJson('s', {'name': 'Film', 'actions': send}),
        ],
      ).caption('kino'),
      'wysyła scena „Film”',
    );
    expect(book(panels: [salon]).caption('noc'), 'żaden klawisz go nie wysyła');
    expect(book().caption(''), isNull);
  });

  test('„żaden klawisz” tylko, gdy znane są reguły i Config wszystkich paneli', () {
    final known = _panel('Panel salon');
    const unknown = (id: 'p2', name: 'Panel hol', config: null);
    expect(SignalBook(rules: const [], panels: [known]).caption('kino'), 'żaden klawisz go nie wysyła');
    expect(SignalBook(rules: const [], panels: [known, unknown]).caption('kino'), isNull);
    expect(SignalBook(panels: [known]).caption('kino'), isNull);
  });

  test('krok nie uruchamia własnej reguły, a stosy jednej automatyki liczą się raz', () {
    final send = <Json>[
      {'event': 'kino'},
    ];
    final book = SignalBook(
      rules: [
        _rule('a', when: send, then: send),
        _rule('b', when: send, then: send, extra: {'group': 'g', 'order': 0}),
        _rule('b2', when: send, then: send, extra: {'group': 'g', 'order': 1}),
      ],
    );
    expect([for (final s in book.senders('kino')) s.name], ['a', 'b']);
    expect([for (final s in book.senders('kino', exceptRule: 'a')) s.name], ['b']);
    expect(book.listening('kino'), (text: 'słuchają 2 automatyki', none: false));
  });

  test('ile automatyk słucha', () {
    Automation on(String id, {bool enabled = true}) => _rule(
      id,
      on: enabled,
      when: [
        {'event': 'kino'},
      ],
    );
    String? text(List<Automation>? rules) => SignalBook(rules: rules).listening('kino')?.text;
    expect(text(null), isNull);
    expect(text([]), 'żadna automatyka nie słucha');
    expect(text([on('a', enabled: false)]), 'słucha tylko wyłączona automatyka');
    expect(text([on('a'), on('b', enabled: false)]), 'słucha 1 automatyka');
    expect(text([for (var i = 0; i < 3; i++) on('$i')]), 'słuchają 3 automatyki');
    expect(text([for (var i = 0; i < 12; i++) on('$i')]), 'słucha 12 automatyk');
  });
}
