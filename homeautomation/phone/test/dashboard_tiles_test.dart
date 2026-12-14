// Kafelki pulpitu (etap 1 przebudowy): dwie strefy dotyku, kolor wg stanu, natychmiastowa reakcja,
// wszystkie wyjścia węzła, stan wejścia z usterką, plakietki termostatu, arkusz szczegółów.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/controllers/device_hub.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/data/connection_manager.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/thermostat_connection.dart';
import 'package:homeautomation/models/dashboard.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/light.dart';
import 'package:homeautomation/models/set_values.dart';
import 'package:homeautomation/models/thermostat_config.dart';
import 'package:homeautomation/models/thermostat_state.dart';
import 'package:homeautomation/data/history.dart';
import 'package:homeautomation/ui/dashboard_summary.dart';
import 'package:homeautomation/ui/dashboard_tiles.dart';
import 'package:homeautomation/ui/widget_editor.dart';
import 'package:homeautomation/models/home.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/scene.dart';
import 'package:homeautomation/ui/automations_screen.dart';
import 'package:homeautomation/ui/values_editor.dart';
import 'package:homeautomation/ui/gate_editor.dart';
import 'package:homeautomation/ui/point_controls.dart';
import 'package:homeautomation/ui/tile_charts.dart';
import 'package:homeautomation/ui/tile_settings.dart' show sizesFor;
import 'package:homeautomation/models/room.dart';

import 'support/memory_cloud_store.dart';
import 'package:homeautomation/models/describe.dart';

import 'models_test.dart' show configJson, stateJson;

class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredThermostat>> watch() => const Stream.empty();
}

/// Połączenie w pamięci; [hold] wstrzymuje odpowiedź na Set (sprawdzenie natychmiastowej reakcji kafelka).
class _Conn<S, C> implements DeviceConnection<S, C> {
  _Conn(this.deviceId, this.codec, this._state, this._config);

  @override
  final String deviceId;
  final DeviceCodec<S, C> codec;
  Json _state;
  Json _config;
  final sent = <Json>[];
  Json? describe;
  Completer<void>? hold;
  final _states = StreamController<S>.broadcast();

  @override
  ConnectionKind get kind => ConnectionKind.local;
  @override
  String get routeDescription => '192.168.1.30';
  @override
  S get state => codec.state(_state);
  @override
  C get config => codec.config(_config);
  @override
  LinkStatus get status => LinkStatus.online;
  @override
  Stream<S> get states => _states.stream;
  @override
  Stream<C> get configs => _configs.stream;
  final _configs = StreamController<C>.broadcast();

  /// Nowy State z urządzenia.
  void pushState(Json j) {
    _state = j;
    _states.add(state);
  }

  /// Nowy Config z urządzenia (np. po zmianie nazwy kanału).
  void pushConfig(Json j) {
    _config = j;
    _configs.add(codec.config(j));
  }

  @override
  Stream<LinkStatus> get statuses => const Stream.empty();
  @override
  Future<void> open() async {}
  @override
  Future<Json?> describeJson() async => describe;

  @override
  Future<SetResult> sendSet(Json values) async {
    sent.add(values);
    await hold?.future;
    // Węzeł wielokanałowy: `on` = wszystkie kanały.
    final n = _state['channels'];
    final applied = {...values};
    if (n is int && values['on'] is bool) {
      for (var i = 1; i <= n; i++) {
        applied['on$i'] = values['on'];
      }
    }
    _state = {..._state, ...applied};
    _states.add(state);
    return const SetResult(ok: true);
  }

  @override
  Future<void> close() async {}
}

class _Manager extends ConnectionManager {
  _Manager(this.connections, DeviceStore store) : super(store: store, discovery: _NoDiscovery());

  final Map<String, DeviceConnection<Object?, Object?>> connections;

  @override
  Future<DeviceConnection<S, C>> connectWith<S, C>(
    PairedDevice device,
    DeviceCodec<S, C> codec, {
    void Function(String step)? onStep,
  }) async => connections[device.id]! as DeviceConnection<S, C>;
}

void main() {
  late _Conn<LightState, LightConfig> node;
  late _Conn<ThermostatState, ThermostatConfig> thermo;
  late DeviceHub hub;
  late _Conn<Json, Json> hubConn;

  Future<void> setUpHub(WidgetTester tester, {CloudAccess? cloud, Home? home}) async {
    final store = MemoryDeviceStore();
    await store.saveDevice(const PairedDevice(id: 'parter', name: 'Parter', type: DeviceType.onOff));
    await store.saveDevice(const PairedDevice(id: 'termostat-ab12cd', name: 'Salon'));
    await store.saveDevice(const PairedDevice(id: 'hub1', name: 'Hub', type: DeviceType.hub));
    hubConn = _Conn<Json, Json>(
      'hub1',
      rawCodec,
      {
        'id': 'hub1',
        'devices': 4,
        'online': 3,
        'automations': 2,
        'running': 0,
        'lastRun': {'id': 'zmrok', 'kind': 'automation', 'ok': true, 'at': 1793000000},
        'cloud': false,
      },
      {'name': 'Hub'},
    );
    node =
        _Conn(
            'parter',
            lightCodec,
            {
              'id': 'parter',
              'on': true,
              'channels': 4,
              'on1': true,
              'on2': false,
              'on3': true,
              'on4': false,
              'inputs': 4,
              'in1': false,
              'in2': true,
              'in3': false,
              'in4': false,
              'in3Fault': true,
            },
            {'name': 'Parter'},
          )
          ..describe = {
            'type': 'switch',
            'points': [
              for (final (i, n) in ['Schody', 'Hol', 'Taras', 'Garaż'].indexed)
                {'key': 'on${i + 1}', 'name': n, 'kind': 'switch', 'access': 'control'},
              {'key': 'in2', 'name': 'Łącznik taras', 'kind': 'status'},
              {'key': 'in3', 'name': 'Wejście 3', 'kind': 'status'},
            ],
          };
    thermo = _Conn('termostat-ab12cd', thermostatCodec, {
      ...jsonDecode(stateJson) as Json,
      'heating': true,
    }, jsonDecode(configJson) as Json);
    hub = DeviceHub(
      store: store,
      manager: _Manager({'parter': node, 'termostat-ab12cd': thermo, 'hub1': hubConn}, store),
      cloud: cloud ?? NoCloudAccess(),
      home: home,
    );
    await hub.load();
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester, DashWidget w, {double width = 360}) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFE8590C))),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              height: w.size.rows * dashRowHeight + (w.size.rows - 1) * dashGap,
              child: DashTile(widget: w, hub: hub),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Color tileColor(WidgetTester tester) => tester
      .widget<Material>(find.descendant(of: find.byType(TileShell), matching: find.byType(Material)).first)
      .color!;

  testWidgets('jedno wyjście: ikona przełącza od razu (zanim urządzenie odpowie), kolor = stan', (tester) async {
    await setUpHub(tester);
    await show(tester, const DashWidget(id: 'w1', view: WidgetView.toggle, device: 'parter', point: 'on2'));
    expect(find.text('Hol'), findsOneWidget, reason: 'nazwa kanału z describe');
    expect(find.textContaining('Wyłączone'), findsOneWidget);
    final off = tileColor(tester);

    node.hold = Completer<void>();
    await tester.tap(find.byKey(const Key('dash-toggle-w1')));
    await tester.pump();
    expect(find.textContaining('Włączone'), findsOneWidget, reason: 'stan pokazany przed odpowiedzią');
    expect(tileColor(tester), isNot(off), reason: 'włączony kafelek w kolorze akcentu');
    node.hold!.complete();
    await tester.pumpAndSettle();
    expect(node.sent.single, {'on2': true});

    // Dotyk poza ikoną: arkusz szczegółów z pełną kontrolką i przejściem do urządzenia.
    await tester.tap(find.text('Hol'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('point-on2')), findsOneWidget);
    expect(find.byKey(const Key('tileOpenDevice')), findsOneWidget);
  });

  testWidgets('wszystkie wyjścia węzła: kanały z nazwami, „2 z 4”, ikona wyłącza wszystkie, usterka wejścia', (
    tester,
  ) async {
    await setUpHub(tester);
    await show(
      tester,
      const DashWidget(id: 'w2', view: WidgetView.toggle, size: WidgetSize.s2x1, device: 'parter', point: 'on'),
    );
    expect(find.text('2 z 4 włączone'), findsOneWidget);
    expect(find.text('Taras'), findsOneWidget);
    expect(find.text('USTERKA WEJŚCIA'), findsOneWidget);

    await tester.tap(find.byKey(const Key('dash-ch-w2-2')));
    await tester.pumpAndSettle();
    expect(node.sent.last, {'on2': true});
    expect(find.text('3 z 4 włączone'), findsOneWidget);

    await tester.tap(find.byKey(const Key('dash-toggle-w2')));
    await tester.pumpAndSettle();
    expect(node.sent.last, {'on': false});
    expect(find.text('0 z 4 włączone'), findsOneWidget);

    // Kafelek 1×1: same numery kanałów.
    await show(tester, const DashWidget(id: 'w3', view: WidgetView.toggle, device: 'parter', point: 'on'), width: 170);
    expect(find.text('Schody'), findsNothing);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('stan wejścia: zwarte / rozwarte, usterka', (tester) async {
    await setUpHub(tester);
    await show(tester, const DashWidget(id: 'w4', view: WidgetView.status, device: 'parter', point: 'in2'));
    expect(find.text('Łącznik taras'), findsOneWidget);
    expect(find.textContaining('Zwarte'), findsOneWidget);
    await show(tester, const DashWidget(id: 'w5', view: WidgetView.status, device: 'parter', point: 'in3'));
    expect(find.text('USTERKA'), findsOneWidget);
    expect(find.textContaining('zablokowane'), findsOneWidget);
  });

  testWidgets('termostat: temperatura, nastawa w drugiej linii, plakietka GRZEJE, + od razu', (tester) async {
    await setUpHub(tester);
    await show(
      tester,
      const DashWidget(id: 'w6', view: WidgetView.thermostat, size: WidgetSize.s2x1, device: 'termostat-ab12cd'),
    );
    expect(find.text('21,4 °C'), findsOneWidget);
    expect(find.text('GRZEJE'), findsOneWidget);
    expect(find.textContaining('nastawa 21,0 °C'), findsOneWidget);
    thermo.hold = Completer<void>();
    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();
    expect(find.textContaining('nastawa 21,1 °C'), findsOneWidget);
    thermo.hold!.complete();
    await tester.pumpAndSettle();
    expect(thermo.sent.single, {'target': 21.1});
  });

  testWidgets('każdy rodzaj w najmniejszym kafelku 1×1 (170 px) - bez przepełnień', (tester) async {
    await setUpHub(tester);
    for (final w in const [
      DashWidget(id: 'a', view: WidgetView.thermostat, device: 'termostat-ab12cd'),
      DashWidget(id: 'b', view: WidgetView.toggle, device: 'parter', point: 'on'),
      DashWidget(id: 'c', view: WidgetView.toggle, device: 'parter', point: 'on1', label: 'Bardzo długa nazwa kanału'),
      DashWidget(id: 'd', view: WidgetView.status, device: 'parter', point: 'in3'),
      DashWidget(id: 'e', view: WidgetView.value, device: 'termostat-ab12cd', point: 'temp'),
      DashWidget(id: 'f', view: WidgetView.value, device: 'termostat-ab12cd', point: 'mode'),
      DashWidget(id: 'g', view: WidgetView.slider, device: 'termostat-ab12cd', point: 'target'),
      DashWidget(id: 'h', view: WidgetView.stepper, device: 'termostat-ab12cd', point: 'target'),
      DashWidget(id: 'i', view: WidgetView.chart, device: 'termostat-ab12cd', point: 'temp'),
      DashWidget(id: 'j', view: WidgetView.thermostat, size: WidgetSize.s2x2, device: 'termostat-ab12cd'),
    ]) {
      await show(tester, w, width: w.size == WidgetSize.s1x1 ? 170 : 360);
      expect(tester.takeException(), isNull, reason: '${w.view} ${w.point}');
    }
  });

  // ---- pkt 13.1: siatka 4 i ustawienia kafelka

  final historyCalls = <(String, String, int)>[];
  Future<List<HistoryPoint>> history(String id, String field, {int hours = 24}) async {
    historyCalls.add((id, field, hours));
    final now = DateTime(2026, 10, 29, 20);
    return [
      for (var i = 0; i <= 24; i++)
        (at: now.subtract(Duration(hours: 24 - i)), value: field == 'heat' ? (i % 6 < 2 ? 1.0 : 0.0) : 20 + i % 3 / 2),
    ];
  }

  Future<void> show4(WidgetTester tester, DashWidget w) async {
    final size = dashTileSize(w, 4, 380);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFE8590C))),
        home: Scaffold(
          body: Center(
            child: SizedBox.fromSize(
              size: size,
              child: DashTile(widget: w, hub: hub, history: history),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('13.1: kolor, druga linia, rozmiar ikony, napisy stanu, wybrane kanały', (tester) async {
    await setUpHub(tester);
    const on1 = DashWidget(id: 'a', view: WidgetView.toggle, device: 'parter', point: 'on1');
    await show4(tester, on1.resized(2, 2));
    final auto = tileColor(tester);
    await show4(tester, on1.resized(2, 2).patch({'color': 'blue'}));
    expect(tileColor(tester), isNot(auto), reason: 'inny kolor włączonego kafelka');

    await show4(tester, on1.resized(2, 2).patch({'secondary': 'none'}));
    expect(find.textContaining('Włączone'), findsNothing);
    await show4(tester, on1.resized(2, 2).patch({'secondary': 'point:in2'}));
    expect(find.textContaining('Łącznik taras'), findsOneWidget);

    await show4(tester, on1.resized(2, 2).patch({'iconSize': 'l'}));
    expect(tester.getSize(find.byKey(const Key('dash-toggle-a'))), const Size(56, 56));

    await show4(
      tester,
      const DashWidget(id: 'b', view: WidgetView.status, device: 'parter', point: 'in2').resized(2, 1).patch({
        'labels': ['Otwarte', 'Zamknięte'],
      }),
    );
    expect(find.text('Zamknięte'), findsOneWidget);

    await show4(
      tester,
      const DashWidget(id: 'c', view: WidgetView.toggle, device: 'parter', point: 'on').resized(4, 2).patch({
        'points': ['on3', 'on1'],
      }),
    );
    expect(find.text('2 z 2 włączone'), findsOneWidget);
    expect(find.text('Taras'), findsOneWidget);
    expect(find.text('Hol'), findsNothing);
    await tester.tap(find.byKey(const Key('dash-ch-c-3')));
    await tester.pumpAndSettle();
    expect(node.sent.last, {'on3': false});
    // Ikona: tylko wybrane kanały (nie `on` dla wszystkich).
    await tester.tap(find.byKey(const Key('dash-toggle-c')));
    await tester.pumpAndSettle();
    expect(node.sent.last, {'on3': true, 'on1': true}.map((k, v) => MapEntry(k, false)));
  });

  testWidgets('13.1: potwierdzenie przed akcją, dotyk ikony „nic”', (tester) async {
    await setUpHub(tester);
    const w = DashWidget(id: 'd', view: WidgetView.toggle, device: 'parter', point: 'on2');
    await show4(tester, w.resized(2, 2).patch({'confirm': true}));
    await tester.tap(find.byKey(const Key('dash-toggle-d')));
    await tester.pumpAndSettle();
    expect(node.sent, isEmpty, reason: 'najpierw pytanie');
    await tester.tap(find.byKey(const Key('tileConfirm')));
    await tester.pumpAndSettle();
    expect(node.sent.single, {'on2': true});

    await show4(tester, w.resized(2, 2).patch({'iconTap': 'none'}));
    await tester.tap(find.byKey(const Key('dash-toggle-d')));
    await tester.pumpAndSettle();
    expect(node.sent.length, 1);
  });

  testWidgets('13.1: pokrętło - przeciągnięcie po łuku, nastawa wysłana po puszczeniu', (tester) async {
    await setUpHub(tester);
    await show4(
      tester,
      const DashWidget(id: 'e', view: WidgetView.dial, device: 'termostat-ab12cd', point: 'target').resized(4, 3),
    );
    expect(find.text('21,0 °C'), findsOneWidget);
    expect(find.textContaining('teraz 21,4'), findsOneWidget);
    final box = tester.getRect(find.byKey(const Key('dial')));
    final g = await tester.startGesture(Offset(box.left + 20, box.bottom - 14));
    await g.moveTo(Offset(box.center.dx, box.top + 10));
    await g.moveTo(Offset(box.right - 30, box.top + 40));
    await tester.pump();
    expect(thermo.sent, isEmpty, reason: 'w trakcie przeciągania nic nie idzie');
    await g.up();
    await tester.pumpAndSettle();
    final v = thermo.sent.single['target'] as num;
    expect(v, greaterThan(24));
    expect(v, closeTo((v * 10).round() / 10, 1e-9), reason: 'krok 0,1');
    expect(v.toString().length, lessThanOrEqualTo(4), reason: 'bez ogonów binarnych (24.3, nie 24.300000000000001)');
  });

  testWidgets('13.1: wskaźnik, tryby w kafelku, wykres z seriami i przełącznikiem zakresu, pasek 4×1', (tester) async {
    await setUpHub(tester);
    await show4(
      tester,
      const DashWidget(id: 'f', view: WidgetView.gauge, device: 'termostat-ab12cd', point: 'hum').resized(2, 2).patch({
        'min': 0,
        'max': 100,
        'zones': [
          [0, 30, 'amber'],
          [30, 60, 'green'],
          [60, 100, 'blue'],
        ],
      }),
    );
    expect(find.byKey(const Key('gauge-f')), findsOneWidget);
    expect(find.text('45 %'), findsOneWidget);

    await show4(
      tester,
      const DashWidget(id: 'g', view: WidgetView.value, device: 'termostat-ab12cd', point: 'temp').resized(4, 2).patch({
        'features': [
          {'type': 'modes', 'point': 'mode'},
        ],
      }),
    );
    await tester.tap(find.byKey(const Key('feat-g-mode-manual')));
    await tester.pumpAndSettle();
    expect(thermo.sent.single, {'mode': 'manual'});

    historyCalls.clear();
    await show4(
      tester,
      const DashWidget(id: 'h', view: WidgetView.chart, device: 'termostat-ab12cd', point: 'temp').resized(4, 3).patch({
        'series': [
          {'device': 'termostat-ab12cd', 'point': 'temp', 'line': 'smooth'},
          {'device': 'termostat-ab12cd', 'point': 'target', 'line': 'step'},
          {'device': 'termostat-ab12cd', 'point': 'heating', 'line': 'band'},
        ],
        'rangeSwitch': true,
        'ref': 21,
      }),
    );
    expect(historyCalls.map((c) => (c.$2, c.$3)), [('t', 24), ('target', 24), ('heat', 24)]);
    await tester.tap(find.byKey(const Key('chartRange-7d')));
    await tester.pumpAndSettle();
    expect(historyCalls.last.$3, 168);

    await show4(
      tester,
      const DashWidget(id: 'i', view: WidgetView.slider, device: 'termostat-ab12cd', point: 'target').resized(4, 1),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(Slider), findsOneWidget, reason: 'pasek 4×1 - suwak obok nazwy');
  });

  testWidgets('podsumowanie domu: światła, grzanie, alarmy; „Wyłącz wszystkie”', (tester) async {
    await setUpHub(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DashSummary(hub: hub)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 światła'), findsOneWidget);
    expect(find.text('Grzeje · 21,4°'), findsOneWidget);
    expect(find.text('1 alarm'), findsOneWidget, reason: 'usterka wejścia 3 węzła');
    await tester.tap(find.byKey(const Key('summaryLights')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('summaryAllOff')));
    await tester.pumpAndSettle();
    expect(node.sent.single, {'on': false});
  });

  testWidgets('switch4 1.4: odliczanie i impuls w kafelku, przegrzanie, rodzaj wejścia, alarmy w podsumowaniu', (
    tester,
  ) async {
    await setUpHub(tester);
    node.describe = {
      'type': 'switch',
      'points': [
        {'key': 'on1', 'name': 'Schody', 'kind': 'switch', 'access': 'control'},
        {'key': 'on2', 'name': 'Brama', 'kind': 'action', 'access': 'control'},
        {'key': 'in2', 'name': 'Drzwi', 'kind': 'status', 'inputKind': 'contact'},
      ],
    };
    node.pushConfig({
      'name': 'Parter',
      'channels': 4,
      'inputs': 4,
      'indicator': {'on': 60, 'off': 5},
      'tempWarn': 60,
      'tempOff': 70,
      'ch1': {'name': 'Schody', 'autoOff': 300},
      'ch2': {'name': 'Brama', 'pulse': 500},
      'input2': {'name': 'Drzwi', 'kind': 'contact', 'out': 0},
      'input4': {'name': 'Piwnica', 'kind': 'leak', 'out': 0},
    });
    node.pushState({...node._state, 'ch1OffIn': 245, 'overheat': true, 'in4': true}..remove('in3Fault'));
    await tester.pumpAndSettle();

    await show(tester, const DashWidget(id: 'a', view: WidgetView.toggle, device: 'parter', point: 'on1'));
    expect(find.textContaining('Włączone · wył. za 5 min'), findsOneWidget);

    await show(tester, const DashWidget(id: 'b', view: WidgetView.toggle, device: 'parter', point: 'on2'));
    expect(find.textContaining('Impuls - dotknij ikony'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dash-toggle-b')));
    await tester.pumpAndSettle();
    expect(node.sent.last, {'on2': true});

    await show(tester, const DashWidget(id: 'c', view: WidgetView.status, device: 'parter', point: 'in2'));
    expect(find.textContaining('Otwarte'), findsOneWidget, reason: 'kontaktron wg rodzaju z Config');

    await show(
      tester,
      const DashWidget(id: 'd', view: WidgetView.toggle, size: WidgetSize.s2x1, device: 'parter', point: 'on'),
    );
    expect(find.text('GORĄCO'), findsOneWidget);
    node.pushState({...node._state, 'overheatOff': true});
    await tester.pumpAndSettle();
    expect(find.text('PRZEGRZANIE'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DashSummary(hub: hub)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 alarm'));
    await tester.pumpAndSettle();
    expect(find.textContaining('przegrzanie - kanały wyłączone'), findsOneWidget);
    expect(find.textContaining('zalanie: Piwnica'), findsOneWidget);
  });

  testWidgets('automatyka: akcja „Przełącz” kanału (toggleN), opis z nazwą kanału, reguła z toggle4 bez zmian', (
    tester,
  ) async {
    await setUpHub(tester);
    node.describe = {
      'type': 'switch',
      'points': [
        {'key': 'on', 'name': 'Wszystkie', 'kind': 'switch', 'access': 'control'},
        ...(node.describe!['points'] as List),
      ],
    };
    // Reguła zrobiona na hubie ręcznie: wejście 1 → przełącz kanał 4.
    final rule = Automation.fromJson('test-in1-on4', {
      'name': 'Test',
      'enabled': true,
      'when': [
        {'device': 'parter', 'point': 'in1', 'eq': true},
      ],
      'then': [
        {
          'device': 'parter',
          'set': {'toggle4': true},
        },
      ],
    });
    expect(rule.toJson()['then'], [
      {
        'device': 'parter',
        'set': {'toggle4': true},
      },
    ]);
    expect(describeAction(hub, rule.then.single), 'Parter: Kanał 4 - przełącz');
    expect(describeTrigger(hub, rule.when.single), 'gdy Parter: Wejście 1 = tak');
    node.pushConfig({
      'name': 'Parter',
      'channels': 4,
      'inputs': 4,
      'ch4': {'name': 'Taras'},
      'input1': {'name': 'Schody dół', 'out': 1},
    });
    await tester.pump();
    expect(describeAction(hub, rule.then.single), 'Parter: Taras - przełącz');
    expect(describeTrigger(hub, rule.when.single), 'gdy Parter: Schody dół = tak');
    expect(
      describeAction(hub, {
        'device': 'parter',
        'set': {'toggle': true},
      }),
      'Parter: wszystkie kanały - przełącz',
    );
    expect(
      describeAction(hub, {
        'device': 'parter',
        'set': {'on2': false},
      }),
      'Parter: Kanał 2 - wył.',
    );

    // Krok „Ustaw urządzenie”: włącz / wyłącz / przełącz dla kanału i dla wszystkich (`toggle`).
    SceneAction? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                picked = await Navigator.of(context).push(MaterialPageRoute(builder: (_) => SceneStepScreen(hub: hub))),
            child: const Text('krok'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('krok'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('step-device-parter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('step-point-on4')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Przełącz'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('stepDone')));
    await tester.pumpAndSettle();
    expect(picked!.toJson(), {
      'device': 'parter',
      'set': {'toggle4': true},
    });

    await tester.tap(find.text('krok'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('step-device-parter')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('step-point-on')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Przełącz'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('stepDone')));
    await tester.pumpAndSettle();
    expect(picked!.toJson(), {
      'device': 'parter',
      'set': {'toggle': true},
    });
  });

  testWidgets('edytor sceny z hubem: krok „Jeśli…” z opisem, edycja i dodawanie', (tester) async {
    await setUpHub(tester);
    final scene = Scene.fromJson('s1', {
      'name': 'Taras',
      'actions': [
        {
          'if': [
            {'device': 'parter', 'point': 'on4', 'eq': false},
          ],
          'then': [
            {
              'device': 'parter',
              'set': {'on4': true},
            },
          ],
          'else': [
            {
              'device': 'parter',
              'set': {'on4': false},
            },
          ],
        },
      ],
    });
    await tester.pumpWidget(MaterialApp(home: SceneEditorScreen(hub: hub, initial: scene)));
    await tester.pumpAndSettle();
    expect(find.text('Jeśli…'), findsWidgets);
    expect(
      find.text('Jeśli Parter: Kanał 4 = wył. → 1 akcja, inaczej → 1 akcja (wykonuje hub)'),
      findsOneWidget,
    );
    await tester.tap(find.textContaining('Jeśli Parter'));
    await tester.pumpAndSettle();
    expect(find.text('Parter: Kanał 4 - wł.'), findsOneWidget, reason: '„to” w edytorze bloku');
    expect(find.text('Parter: Kanał 4 - wył.'), findsOneWidget, reason: '„w przeciwnym razie”');
    await tester.tap(find.byKey(const Key('branchOk')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sceneAddIf')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('branchAddIf-1')), findsOneWidget);
    expect(tester.widget<TextButton>(find.byKey(const Key('branchOk'))).onPressed, isNull, reason: 'pusty blok');
  });

  testWidgets('kafelek „Kilka wartości” (values): pozycje z dwóch urządzeń, przełącznik, niedostępne wyszarzone, rozmiary', (
    tester,
  ) async {
    await setUpHub(tester);
    final j = {
      'id': 'w7',
      'view': 'values',
      'size': '2x1',
      'label': 'Rozdzielnia',
      'w': 4,
      'h': 2,
      'items': [
        {'device': 'termostat-ab12cd', 'point': 'temp'},
        {'device': 'termostat-ab12cd', 'point': 'hum'},
        {'device': 'parter', 'point': 'on3', 'label': 'Pompa'},
        {
          'device': 'parter',
          'point': 'in2',
          'labels': ['zamknięte', 'otwarte'],
        },
        {'device': 'nieznane-1', 'point': 'temp', 'label': 'Piwnica'},
      ],
    };
    final w = DashWidget.fromJson(j);
    expect((w.view, w.items.length, w.items[2].label), (WidgetView.valueList, 5, 'Pompa'));
    expect(w.items[3].labels, ['zamknięte', 'otwarte']);
    expect(w.toJson(), j, reason: 'zapis bez zmian');

    Future<void> pump(DashWidget w) async {
      final size = dashTileSize(w, 4, 360);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox.fromSize(size: size, child: DashTile(widget: w, hub: hub)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump(w);
    expect(find.text('Rozdzielnia'), findsOneWidget);
    expect(find.text('21,4 °C'), findsOneWidget);
    expect(find.text('Pompa'), findsOneWidget);
    expect(find.text('wł.'), findsOneWidget);
    expect(find.text('otwarte'), findsOneWidget, reason: 'in2 = true, własne napisy');
    expect(find.text('Piwnica'), findsOneWidget);
    expect(
      tester.widget<Opacity>(find.ancestor(of: find.byKey(const Key('valueItem-w7-4')), matching: find.byType(Opacity)).first).opacity,
      0.4,
      reason: 'urządzenie niedostępne - tylko ta pozycja wyszarzona',
    );
    expect(
      tester.widget<Opacity>(find.ancestor(of: find.byKey(const Key('valueItem-w7-0')), matching: find.byType(Opacity)).first).opacity,
      1,
    );

    // Przełącznik w kafelku (poziom control).
    await tester.tap(find.byKey(const Key('valueItem-w7-2')));
    await tester.pumpAndSettle();
    expect(node.sent.last, {'on3': false});
    expect(find.text('wył.'), findsOneWidget);

    // Bez przepełnień w innych rozmiarach: 2×2, 4×1, 2×1, 1×1.
    for (final (cw, ch) in const [(2, 2), (4, 1), (2, 1), (1, 1), (4, 4)]) {
      await pump(w.resized(cw, ch));
      expect(tester.takeException(), isNull, reason: '$cw×$ch');
    }
  });

  testWidgets('edytor „Kilka wartości”: dodawanie z dwóch urządzeń, etykieta, kolejność, limit', (tester) async {
    await setUpHub(tester);
    ValuesEdit? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => ValuesEditorScreen(hub: hub, askLabel: true)),
            ),
            child: const Text('edytor'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('edytor'));
    await tester.pumpAndSettle();
    Future<void> add(String device, String point) async {
      await tester.ensureVisible(find.byKey(const Key('valuesAdd')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('valuesAdd')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('values-device-$device')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('values-point-$point')));
      await tester.pumpAndSettle();
    }

    await add('termostat-ab12cd', 'temp');
    await add('parter', 'on4');
    expect(find.text('Garaż'), findsOneWidget, reason: 'nazwa kanału z describe');
    await tester.tap(find.byKey(const Key('valuesItem-1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Brama garażu');
    await tester.tap(find.widgetWithText(FilledButton, 'OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Wyżej'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('valuesLabel')), 'Garaż i salon');
    await tester.tap(find.byKey(const Key('valuesDone')));
    await tester.pumpAndSettle();
    expect(result!.label, 'Garaż i salon');
    expect([for (final i in result!.items) valueItemJson(i)], [
      {'device': 'parter', 'point': 'on4', 'label': 'Brama garażu'},
      {'device': 'termostat-ab12cd', 'point': 'temp'},
    ]);

    // Limit 6 pozycji.
    await tester.tap(find.text('edytor'));
    await tester.pumpAndSettle();
    for (var k = 1; k <= 4; k++) {
      await add('parter', 'on$k');
    }
    await add('parter', 'in2');
    await add('parter', 'in3');
    expect(find.text('Najwyżej 6 wartości'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.byKey(const Key('valuesAdd'))).onPressed, isNull);
  });

  /// Węzeł jak switch4 1.4: kanał 2 impulsowy, czujnik temperatury z historią, diody przycisków.
  void switch4Node() {
    node.describe = {
      'type': 'switch',
      'points': [
        {'key': 'on1', 'name': 'Schody', 'kind': 'switch', 'access': 'control'},
        {'key': 'on2', 'name': 'Brama', 'kind': 'action', 'access': 'control'},
        {'key': 'on3', 'name': 'Taras', 'kind': 'switch', 'access': 'control'},
        {'key': 'on4', 'name': 'Garaż', 'kind': 'switch', 'access': 'control'},
        {'key': 'in2', 'name': 'Kontaktron bramy', 'kind': 'status'},
        {'key': 'temp', 'name': 'Temperatura w obudowie', 'kind': 'sensor', 'unit': '°C', 'decimals': 1, 'history': 't'},
        {'key': 'hum', 'name': 'Wilgotność', 'kind': 'sensor', 'unit': '%'},
      ],
    };
    node.pushConfig({
      'name': 'Parter',
      'channels': 4,
      'inputs': 4,
      'indicator': {'on': 60, 'off': 5},
      'tempWarn': 60,
      'tempOff': 0,
      'ch2': {'name': 'Brama', 'pulse': 500},
    });
  }

  testWidgets('gotowe kafelki węzła: wykres temperatury z historii, temperatura i wilgotność, jasność diod, brama', (
    tester,
  ) async {
    await setUpHub(tester);
    switch4Node();
    await tester.pump();
    final c = hub.controller('parter')!;
    final points = (await c.description())!.points;
    final presets = tilePresets(hub.device('parter')!, points, c.stateJson, c.config);
    final byTitle = {for (final p in presets) p.title: p.widget};
    expect(byTitle.keys, containsAll(['Temperatura i wilgotność', 'Wykres temperatury (linia)', 'Jasność diod przycisków', 'Brama: Brama']));
    expect(byTitle['Wykres temperatury (linia)']!.view, WidgetView.chart);
    expect((byTitle['Jasność diod przycisków']!.view, byTitle['Jasność diod przycisków']!.point), (WidgetView.slider, 'indicator.on'));
    expect((byTitle['Brama: Brama']!.view, byTitle['Brama: Brama']!.point), (WidgetView.gate, 'on2'));
    expect(byTitle.containsKey('Wykres wilgotności (linia)'), isFalse, reason: 'hum bez historii');

    // Termostat: wykres zaraz pod kafelkiem termostatu.
    final t = tilePresets(hub.device('termostat-ab12cd')!, const [], null);
    expect(t[1].title, 'Wykres temperatury (linia)');
  });

  testWidgets('suwak jasności diod przycisków: wartość z Config, zapis indicator z dotychczasowym off', (tester) async {
    await setUpHub(tester);
    switch4Node();
    await tester.pump();
    await show(
      tester,
      DashWidget(id: 'ind', view: WidgetView.slider, device: 'parter', point: 'indicator.on', label: 'Diody').resized(4, 1),
    );
    expect(find.textContaining('60 %'), findsOneWidget);
    tester.widget<SetpointSlider>(find.byType(SetpointSlider)).onChanged(80.0);
    await tester.pumpAndSettle();
    expect(node.sent.last, {
      'indicator': {'on': 80, 'off': 5},
    });
  });

  testWidgets('brama: stan z kontaktronu, potwierdzenie, impuls, „W ruchu…”; bez czujnika i bez pytania', (tester) async {
    await setUpHub(tester);
    switch4Node();
    await tester.pump();
    final w = DashWidget(id: 'g', view: WidgetView.gate, device: 'parter', point: 'on2', label: 'Brama').resized(2, 2).patch({
      'sensor': {'device': 'parter', 'point': 'in2'},
    });
    expect(w.confirm, isTrue, reason: 'brama pyta domyślnie');
    await show(tester, w);
    expect(find.text('Otwarta'), findsOneWidget, reason: 'in2 = true');
    await tester.tap(find.byKey(const Key('dash-toggle-g')));
    await tester.pumpAndSettle();
    expect(find.text('Zamknąć?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('gateConfirm')));
    await tester.pumpAndSettle();
    expect(node.sent.last, {'on2': true});
    expect(find.text('W ruchu…'), findsOneWidget);
    node.pushState({...node._state, 'in2': false});
    await tester.pumpAndSettle();
    expect(find.text('Zamknięta'), findsOneWidget, reason: 'czujnik się zmienił - koniec ruchu');

    // Bez czujnika, bez pytania: od razu polecenie; zwykły kanał - przełączenie.
    final plain = DashWidget(id: 'g2', view: WidgetView.gate, device: 'parter', point: 'on3').resized(2, 2).patch({'confirm': false});
    await show(tester, plain);
    expect(find.text('Dotknij ikony, aby otworzyć lub zamknąć'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dash-toggle-g2')));
    await tester.pumpAndSettle();
    expect(node.sent.last, {'toggle3': true});
  });

  testWidgets('pokój: temperatura z termostatu, światła „2 z 4”, GRZEJE; ikona gasi światła, dotyk - lista', (tester) async {
    await setUpHub(tester);
    const room = Room(id: 'r1', name: 'Salon', order: 0, devices: ['termostat-ab12cd', 'parter']);
    final w = const DashWidget(id: 'room', view: WidgetView.room).resized(4, 1).patch({'room': 'r1'});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox.fromSize(
              size: dashTileSize(w, 4, 380),
              child: DashTile(widget: w, hub: hub, rooms: const [room]),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Salon'), findsOneWidget);
    expect(find.textContaining('21,4 °C'), findsOneWidget);
    expect(find.textContaining('2 z 4 świateł'), findsOneWidget);
    expect(find.text('GRZEJE'), findsOneWidget);

    await tester.tap(find.byKey(const Key('dash-toggle-room')));
    await tester.pumpAndSettle();
    expect(node.sent.last, {'on': false});
    expect(find.textContaining('światła zgaszone'), findsOneWidget);

    await tester.tap(find.text('Salon'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('roomDevice-parter')), findsOneWidget);
    expect(find.byKey(const Key('roomDevice-termostat-ab12cd')), findsOneWidget);

    // Pokój usunięty.
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DashTile(widget: w, hub: hub))));
    await tester.pumpAndSettle();
    expect(find.text('Pokój usunięty albo niedostępny'), findsOneWidget);
  });

  testWidgets('edytor bramy: wyjście, czujnik stanu, bez pytania → kafelek gate', (tester) async {
    await setUpHub(tester);
    switch4Node();
    await tester.pump();
    DashWidget? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => GateEditorScreen(hub: hub))),
            child: const Text('brama'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('brama'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(find.byKey(const Key('gateDone'))).onPressed, isNull, reason: 'bez wyjścia');
    await tester.tap(find.byKey(const Key('gateOutput-parter-on2')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('gateSensor')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gateSensor-parter-in2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gateConfirmSwitch')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('gateName')), 'Wjazd');
    await tester.tap(find.byKey(const Key('gateDone')));
    await tester.pumpAndSettle();
    expect((result!.view, result!.device, result!.point, result!.label, result!.confirm), (
      WidgetView.gate,
      'parter',
      'on2',
      'Wjazd',
      false,
    ));
    expect(result!.toJson()['sensor'], {'device': 'parter', 'point': 'in2'});
  });

  testWidgets('13.1: grupa wyjść - „1 z 2”, ikona wyłącza wszystko, lista z przełącznikami', (tester) async {
    await setUpHub(tester);
    final g = const DashWidget(id: 'gr', view: WidgetView.group, label: 'Parter').resized(2, 2).patch({
      'members': [
        {'device': 'parter', 'point': 'on1'},
        {'device': 'parter', 'point': 'on2'},
      ],
    });
    await show4(tester, g);
    expect(find.text('1 z 2 włączone'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dash-toggle-gr')));
    await tester.pumpAndSettle();
    expect(
      node.sent,
      unorderedEquals([
        {'on1': false},
        {'on2': false},
      ]),
    );
    expect(find.text('0 z 2 włączone'), findsOneWidget);
    // Przycisk na każde wyjście grupy (jak kanały węzła), z nazwą kanału z modułu.
    expect(find.byKey(const Key('dash-ch-gr-1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('dash-ch-gr-2')));
    await tester.pumpAndSettle();
    expect(node.sent.last, {'on2': true});
    expect(find.text('1 z 2 włączone'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dash-ch-gr-2')));
    await tester.pumpAndSettle();
    expect(node.sent.last, {'on2': false});
    await tester.tap(find.text('Parter'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('groupMember-parter-on2')));
    await tester.pumpAndSettle();
    expect(node.sent.last, {'on2': true});
  });

  testWidgets('13.1: pogoda z termostatu i stan huba', (tester) async {
    await setUpHub(tester);
    await show4(tester, const DashWidget(id: 'we', view: WidgetView.weather, device: 'termostat-ab12cd').resized(2, 2));
    expect(find.text('4,2 °C'), findsOneWidget);
    expect(find.text('Na zewnątrz'), findsOneWidget);
    expect(
      (weatherLabel(3), weatherLabel(803), weatherLabel(4), weatherLabel(611)),
      ('Pochmurno', 'Pochmurno', 'Deszcz', 'Śnieg'),
    );

    await show4(tester, const DashWidget(id: 'hb', view: WidgetView.hub, device: 'hub1').resized(4, 2));
    expect(find.text('3 z 4 urządzeń · 2 automatyk'), findsOneWidget);
    expect(find.text('BEZ CHMURY'), findsOneWidget);
    expect(find.textContaining('Ostatnio: zmrok'), findsOneWidget);
  });

  test('gotowe kafelki: termostat, węzeł wielokanałowy, ściemniacz, hub', () {
    List<String> titles(PairedDevice d, List<DataPoint> points, [Json? state]) => [
      for (final p in tilePresets(d, points, state)) p.title,
    ];
    expect(titles(const PairedDevice(id: 't', name: 'Salon'), const []), [
      'Termostat',
      'Wykres temperatury (linia)',
      'Pokrętło nastawy',
      'Temperatura i wilgotność',
      'Wilgotność - wskaźnik',
      'Harmonogram',
      'Pogoda',
      'Pogoda z wykresem',
    ]);
    final node = tilePresets(
      const PairedDevice(id: 'p', name: 'Parter', type: DeviceType.onOff),
      const [
        DataPoint(key: 'on1', name: 'Schody', kind: PointKind.switchKind),
        DataPoint(key: 'in2', name: 'Łącznik', kind: PointKind.status),
      ],
      {'channels': 2},
    );
    expect(
      [for (final p in node) (p.title, p.widget.view, p.widget.point, p.widget.gridW, p.widget.gridH)],
      [
        ('Wszystkie wyjścia', WidgetView.toggle, 'on', 4, 2),
        ('Schody', WidgetView.toggle, 'on1', 2, 1),
        ('Kanał 2', WidgetView.toggle, 'on2', 2, 1),
        ('Łącznik', WidgetView.status, 'in2', 2, 1),
      ],
    );
    expect(titles(const PairedDevice(id: 'd', name: 'Lampa', type: DeviceType.dimmer), const []), [
      'Przełącznik',
      'Jasność - pasek',
      'Jasność - pokrętło',
    ]);
    expect(titles(const PairedDevice(id: 'h', name: 'Hub', type: DeviceType.hub), const []), ['Stan huba']);
  });

  testWidgets('kreator grupy: nazwa, wyjścia (kanały węzła osobno), kafelek group 2×2', (tester) async {
    await setUpHub(tester);
    DashWidget? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => result = await Navigator.of(
                context,
              ).push<DashWidget>(MaterialPageRoute(builder: (_) => GroupPickerScreen(hub: hub))),
              child: const Text('start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    expect(find.text('Parter · Schody'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('groupName')), 'Schody i hol');
    await tester.tap(find.byKey(const Key('groupPick-parter-on1')));
    await tester.tap(find.byKey(const Key('groupPick-parter-on2')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('groupDone')));
    await tester.pumpAndSettle();
    expect((result!.view, result!.label, result!.gridW, result!.gridH), (WidgetView.group, 'Schody i hol', 2, 2));
    expect(result!.members.map((m) => m.point), ['on1', 'on2']);
  });

  testWidgets('hub: nazwa ostatniej automatyki z homes/{h}/automations', (tester) async {
    final cloud = MemoryCloudStore()..set('homes/h1/automations/zmrok', {'name': 'Zmrok - światła'});
    await setUpHub(
      tester,
      cloud: TestCloudAccess(cloud, uid: 'u1')..homeOwnerUid = 'u1',
      home: const Home(id: 'h1', name: 'Dom', ownerUid: 'u1'),
    );
    await show4(tester, const DashWidget(id: 'hb', view: WidgetView.hub, device: 'hub1').resized(4, 2));
    await tester.pumpAndSettle();
    expect(find.textContaining('Ostatnio: Zmrok - światła'), findsOneWidget);
  });

  testWidgets('harmonogram termostatu: okres i następna zmiana, pasek dnia; dotyk - arkusz na zakładce Harmonogram', (
    tester,
  ) async {
    await setUpHub(tester);
    await show4(
      tester,
      const DashWidget(id: 'sc', view: WidgetView.schedule, device: 'termostat-ab12cd').resized(4, 2),
    );
    expect(find.text('Komfort do 22:30, potem eko 18,0°'), findsOneWidget);
    expect(find.byKey(const Key('schedule-sc')), findsOneWidget);
    await tester.tap(find.text('Harmonogram'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('thermoTab-schedule')), findsOneWidget);
    expect(find.text('Komfort'), findsWidgets, reason: 'ekran harmonogramu w arkuszu');
  });

  testWidgets('kafelek termostatu: dotyk otwiera arkusz - sterowanie, harmonogram, ustawienia', (tester) async {
    await setUpHub(tester);
    await show4(
      tester,
      const DashWidget(id: 'th', view: WidgetView.thermostat, device: 'termostat-ab12cd').resized(4, 2),
    );
    await tester.tap(find.text('21,4 °C'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('thermoTab-control')), findsOneWidget);
    await tester.tap(find.byKey(const Key('thermoTab-settings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('saveSettings')), findsOneWidget, reason: 'ustawienia termostatu w arkuszu');
  });

  testWidgets('nazwa kanału zmieniona w ustawieniach modułu od razu na kafelku (opis odświeżany po zmianie Config)', (
    tester,
  ) async {
    await setUpHub(tester);
    await show4(
      tester,
      const DashWidget(id: 'nm', view: WidgetView.toggle, device: 'parter', point: 'on1').resized(2, 2),
    );
    expect(find.text('Schody'), findsOneWidget);
    // Najpierw sam Config (opis z urządzenia jeszcze stary) - nazwa z `chN.name`.
    node.pushConfig({
      'name': 'Parter',
      'channels': 4,
      for (final (i, n) in ['Wjazd', 'Hol', 'Taras', 'Garaż'].indexed) 'ch${i + 1}': {'name': n},
    });
    await tester.pumpAndSettle();
    expect(find.text('Wjazd'), findsOneWidget);
    final points = (node.describe!['points'] as List).cast<Map<String, dynamic>>();
    node.describe = {
      'type': 'switch',
      'points': [
        for (final p in points) p['key'] == 'on1' ? {...p, 'name': 'Garaż'} : p,
      ],
    };
    node.pushConfig({
      'name': 'Parter',
      'channels': 4,
      for (final (i, n) in ['Garaż', 'Hol', 'Taras', 'Brama'].indexed) 'ch${i + 1}': {'name': n},
    });
    await tester.pumpAndSettle();
    expect(find.text('Garaż'), findsOneWidget);
    expect(find.text('Schody'), findsNothing);
  });

  // ---- poziom, pionowy suwak, słupki, wąskie rozmiary

  test('słupki z historii: na godzinę (średnia), na dzień (czas włączenia z ułamków heat)', () {
    final now = DateTime(2026, 11, 4, 12, 30);
    final data = [
      for (var m = 0; m < 6 * 60; m += 15)
        (at: DateTime(2026, 11, 4, 6).add(Duration(minutes: m)), value: m < 60 ? 20.0 : 22.0),
    ];
    final hourly = historyBars(data, 24, 'avg', now);
    expect(hourly.length, 24);
    expect(hourly.last.from, DateTime(2026, 11, 4, 12));
    final six = hourly.firstWhere((b) => b.from.hour == 6 && b.from.day == 4);
    expect(six.value, 20.0);
    expect(hourly.where((b) => b.value != null).length, 6);
    expect(historyBars(data, 24, 'max', now).firstWhere((b) => b.value != null).value, 20.0);

    // heat 0,5 przez 2 h (8 próbek co 15 min) = 1 h grzania tego dnia.
    final heat = [
      for (var m = 0; m < 120; m += 15) (at: DateTime(2026, 11, 3, 18).add(Duration(minutes: m)), value: 0.5),
    ];
    final daily = historyBars(heat, 24 * 7, 'on', now);
    expect(daily.length, 7);
    expect(daily.last.from, DateTime(2026, 11, 4));
    expect(daily[5].value, closeTo(1.0, 1e-9));
    expect(daily.last.value, isNull);
    expect((fmtHours(1), fmtHours(0.5), fmtHours(3.25), fmtHours(12)), ('1 h', '30 min', '3,3 h', '12 h'));
    expect((defaultAgg(fallbackPoint('heating')), defaultAgg(fallbackPoint('temp'))), ('on', 'avg'));
  });

  test('zakres poziomu: z kafelka, z describe, % = 0-100, odwrócony; wąskie rozmiary tylko dla prostych widoków', () {
    const w = DashWidget(id: 'l', view: WidgetView.level, device: 'x', point: 'water');
    const p = DataPoint(key: 'water', name: 'Woda', kind: PointKind.sensor, unit: 'cm', min: 0, max: 200);
    expect(levelRange(w, p), (0.0, 200.0), reason: 'z describe');
    expect(levelRange(w.patch({'min': 150, 'max': 20}), p), (150.0, 20.0), reason: 'kafelek, odwrócony');
    expect(levelRange(w, fallbackPoint('hum')), (0.0, 100.0));
    expect(levelRange(w, fallbackPoint('temp')), (null, null));
    expect(sizesFor(WidgetView.level), contains((1, 4)));
    expect(sizesFor(WidgetView.chart), isNot(contains((1, 2))));
    expect(sizesFor(WidgetView.chart), containsAll([(2, 3), (2, 4)]));
    expect(
      (w.resized(1, 4).tall, w.resized(2, 4).tall, w.resized(2, 2).tall, w.resized(4, 4).tall),
      (true, true, false, false),
    );
  });

  testWidgets('poziom: pionowo na 1×4, procent, zakres odwrócony, poziomo na 4×1, bez zakresu - podpowiedź', (
    tester,
  ) async {
    await setUpHub(tester);
    const lv = DashWidget(id: 'lv', view: WidgetView.level, device: 'termostat-ab12cd', point: 'hum');
    await show4(tester, lv.resized(1, 4));
    var bar = tester.widget<LevelBar>(find.byKey(const Key('level-lv')));
    expect(bar.vertical, isTrue);
    expect(bar.fraction, closeTo(0.45, 1e-9));
    expect(find.text('45 %'), findsOneWidget);

    await show4(tester, lv.resized(1, 4).patch({'show': 'percent', 'min': 100, 'max': 0}));
    bar = tester.widget<LevelBar>(find.byKey(const Key('level-lv')));
    expect(bar.fraction, closeTo(0.55, 1e-9));
    expect(find.text('55 %'), findsOneWidget);

    await show4(
      tester,
      lv.resized(4, 1).patch({
        'zones': [
          [0, 20, 'red'],
          [20, 100, 'green'],
        ],
      }),
    );
    bar = tester.widget<LevelBar>(find.byKey(const Key('level-lv')));
    expect((bar.vertical, bar.zones.length), (false, 2));

    await show4(
      tester,
      const DashWidget(id: 'lv', view: WidgetView.level, device: 'termostat-ab12cd', point: 'temp').resized(2, 3),
    );
    expect(find.text('Ustaw zakres w ustawieniach kafelka'), findsOneWidget);
  });

  testWidgets('pionowy suwak (1×4): przeciągnięcie do góry ustawia maksimum po puszczeniu palca', (tester) async {
    await setUpHub(tester);
    await show4(
      tester,
      const DashWidget(id: 'sv', view: WidgetView.slider, device: 'termostat-ab12cd', point: 'target').resized(1, 4),
    );
    final f = find.byKey(const Key('level-sv'));
    expect(tester.widget<LevelBar>(f).vertical, isTrue);
    final box = tester.getRect(f);
    await tester.dragFrom(box.bottomCenter - const Offset(0, 4), Offset(0, -box.height));
    await tester.pumpAndSettle();
    expect(thermo.sent.last, {'target': 30.0});
  });

  testWidgets('wykres słupkowy: kafelek 2×4, czas grzania na dzień', (tester) async {
    await setUpHub(tester);
    final now = DateTime.now();
    Future<List<HistoryPoint>> recent(String id, String field, {int hours = 24}) async => [
      for (var m = 0; m < 24 * 60 * 3; m += 15)
        (at: now.subtract(Duration(minutes: m)), value: m % 60 < 30 ? 1.0 : 0.0),
    ];
    final w = const DashWidget(id: 'bc', view: WidgetView.chart, device: 'termostat-ab12cd', point: 'heating')
        .resized(2, 4)
        .patch({
          'range': '7d',
          'series': [
            {'device': 'termostat-ab12cd', 'point': 'heating', 'line': 'bars'},
          ],
        });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox.fromSize(
              size: dashTileSize(w, 4, 380),
              child: DashTile(widget: w, hub: hub, history: recent),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chartBars')), findsOneWidget);
    expect(find.text('0 min'), findsOneWidget, reason: 'oś od zera, w godzinach');
    expect(find.text('12 h'), findsOneWidget, reason: 'pół każdej godziny grzania = 12 h na dobę');
  });

  testWidgets('„wyłącz za…”: odliczanie huba na kafelku, przytrzymanie ustawia nowe; hub bez timerów - nic', (
    tester,
  ) async {
    await setUpHub(tester);
    const w = DashWidget(id: 'w1', view: WidgetView.toggle, device: 'parter', point: 'on1');
    await show(tester, w);
    await tester.longPress(find.text('Schody'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timerStart')), findsNothing, reason: 'hub bez pola timers');
    expect(find.byKey(const Key('tileOpenDevice')), findsOneWidget, reason: 'przytrzymanie jak dotyk - szczegóły');
    Navigator.of(tester.element(find.byKey(const Key('tileOpenDevice')))).pop();
    await tester.pumpAndSettle();

    final at = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 25 * 60;
    hubConn.pushState({
      'id': 'hub1',
      'timers': [
        {
          'id': 't1',
          'device': 'parter',
          'set': {'on1': false},
          'at': at,
        },
      ],
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('wył. za 25 min'), findsOneWidget);

    await tester.longPress(find.text('Schody'));
    await tester.pumpAndSettle();
    expect(find.text('Odliczanie · Schody'), findsOneWidget);
    await tester.tap(find.byKey(const Key('timerIn-60')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('timerStart')));
    await tester.pumpAndSettle();
    expect(hubConn.sent.last, {
      'timerAdd': {
        'device': 'parter',
        'set': {'on1': false},
        'in': 3600,
      },
    });
    expect(find.textContaining('Schody wyłączy się o'), findsOneWidget);
  });
}
