// Próba reguły w hubie (`POST /api/automations/test`) na atrapie huba - prawdziwe gniazdo, więc bez testWidgets.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_model.dart';
import 'package:homeautomation/blocks/block_trial.dart';
import 'package:homeautomation/data/errors.dart';
import 'package:homeautomation/data/hub_api.dart';
import 'package:homeautomation/data/local_api.dart';
import 'package:homeautomation/data/local_endpoint.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/ui/automations_screen.dart';

import '../../tool/fake/fake_thermostat_server.dart';
import '../support/block_catalog.dart';
import '../support/block_rules.dart';

void main() {
  late FakeHub fake;
  late HubApi api;

  setUp(() async {
    fake = FakeHub();
    await fake.start(port: 0, address: InternetAddress.loopbackIPv4);
    api = HubApi(LocalApi(LocalEndpoint('127.0.0.1', fake.port), token: fake.token));
  });
  tearDown(() => fake.stop());

  test('wyniki trafiają do bloków, reguła nie zostaje zapisana ani uruchomiona', () async {
    fake
      ..blocks = ['any', 'wait']
      ..testProblems = ['then[0] set']
      ..testConditions = [
        {'path': 'if[0]', 'result': true},
        {'path': 'if[0].any[0]', 'result': false},
        {'path': 'if[0].any[1]', 'result': true},
        {'path': 'then[1].wait[0]', 'result': null, 'now': true},
      ];
    expect((await api.automations()).blocks, {'any', 'wait'});
    final doc = RuleDoc.of(Automation.fromJson('r', ruleExamples['dokladniej']!));
    final test = await api.testAutomation(doc.toTest());
    expect(test.problems, ['then[0] set'], reason: 'odrzucona reguła to zwykła odpowiedź, nie wyjątek');
    final root = doc.then.single as IfStep, or = root.cond! as JoinCond;
    final answers = hubAnswers(doc, test);
    expect(
      {for (final e in answers.entries) e.key: e.value.ok},
      {or.id: true, or.a!.id: false, or.b!.id: true, (root.then[1] as WaitStep).cond!.id: null},
    );
    expect(fake.tested.single['if'], ruleExamples['dokladniej']!['if']);
    expect(fake.automations, isEmpty);
  });

  test('opisy nowych bloków na liście i w formularzu', () {
    final hub = EditorBench().hub;
    addTearDown(hub.dispose);
    expect(
      describeCondition(hub, {
        'any': [
          {'sun': 'night'},
          {
            'not': {'sun': 'day'},
          },
        ],
      }),
      '(po zmroku lub nie: za dnia)',
    );
    expect(
      describeAction(hub, {
        'skip': {
          'wait': [
            {'sun': 'night'},
          ],
          'for': 60,
          'timeout': 600,
        },
      }),
      'pominięte: czekaj, aż po zmroku przez 60 s, najdłużej 600 s',
    );
    expect(
      describeAction(hub, {
        'repeat': 3,
        'do': [
          {'stop': true},
        ],
      }),
      'powtórz 3 razy → 1 akcja',
    );
    expect(describeAction(hub, {'stop': true}), 'zakończ regułę');
  });

  test('starszy hub bez próby zgłasza błąd', () async {
    expect((await api.automations()).blocks, isEmpty);
    await expectLater(api.testAutomation(const {}), throwsA(isA<ThermostatException>()));
  });
}
