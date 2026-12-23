// Podgląd edytora panelu z przyciskami obok makiet (SmartTermostatOLED nodes/panel/makiety/aplikacja): 1. strony
// i ustawienia, 2. strona z przodem panelu, 3. klawisz, 4. wybór akcji przytrzymania (głośność radia). Config ze
// wspólnego przykładu test/fixtures/panel-config-przyklad.json. Nie jest częścią `flutter test`. Uruchomienie:
//   flutter test tool/preview/panel_preview_test.dart --update-goldens
// Obrazki: tool/preview/panel_1_strony.png … panel_4_akcja.png.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/controllers/device_hub.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/data/connection_manager.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/scene_store.dart';
import 'package:homeautomation/data/thermostat_connection.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/panel.dart';
import 'package:homeautomation/models/scene.dart';
import 'package:homeautomation/models/set_values.dart';
import 'package:homeautomation/ui/panel_pages.dart';

class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredDevice>> watch() => Stream.value(const []);
}

class _Conn implements DeviceConnection<Json, Json> {
  _Conn(this.deviceId, this.state, this.config, [this.describe]);

  @override
  final String deviceId;
  @override
  final Json state;
  @override
  final Json config;
  final Json? describe;

  @override
  ConnectionKind get kind => ConnectionKind.local;
  @override
  String get routeDescription => '192.168.1.40';
  @override
  LinkStatus get status => LinkStatus.online;
  @override
  Stream<Json> get states => const Stream.empty();
  @override
  Stream<Json> get configs => const Stream.empty();
  @override
  Stream<LinkStatus> get statuses => const Stream.empty();
  @override
  Future<void> open() async {}
  @override
  Future<Json?> describeJson() async => describe;
  @override
  Future<SetResult> sendSet(Json values) async => const SetResult(ok: true);
  @override
  Future<void> close() async {}
}

class _Manager extends ConnectionManager {
  _Manager(this.connections, DeviceStore store) : super(store: store, discovery: _NoDiscovery());

  final Map<String, _Conn> connections;

  @override
  Future<DeviceConnection<S, C>> connectWith<S, C>(
    PairedDevice device,
    DeviceCodec<S, C> codec, {
    void Function(String step)? onStep,
  }) async => connections[device.id]! as DeviceConnection<S, C>;
}

class _Scenes implements SceneStore {
  @override
  Stream<List<Scene>> watch(String homeId) =>
      Stream.value(const [Scene(id: 'film', name: 'Film'), Scene(id: 'parter-wyl', name: 'Wyłącz parter')]);
  @override
  Future<int?> save(String homeId, Scene scene) async => null;
  @override
  Future<void> remove(String homeId, String sceneId) async {}
}

Future<void> _font(String family, List<String> files) async {
  final sdk = Platform.environment['FLUTTER_ROOT']!;
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(
      Future.value(ByteData.sublistView(File('$sdk/bin/cache/artifacts/material_fonts/$f').readAsBytesSync())),
    );
  }
  await loader.load();
}

Json _sw(String a, String b) => {
  'type': 'switch',
  'points': [
    {'key': a, 'name': b, 'kind': 'switch', 'access': 'control'},
    {'key': 'power', 'name': 'Moc', 'kind': 'sensor', 'unit': 'W', 'decimals': 0},
  ],
};

Future<DeviceHub> _home() async {
  final cfg = (jsonDecode(File('test/fixtures/panel-config-przyklad.json').readAsStringSync()) as Map)
      .cast<String, dynamic>();
  final store = MemoryDeviceStore();
  final devices = {
    'hub1': ('Hub', DeviceType.hub),
    'panel-a1b2c3': ('Panel salon', DeviceType.panel),
    'sonoff-a1b2c3': ('Sonoff salon', DeviceType.unknown),
    'light-77aa01': ('Kinkiety', DeviceType.dimmer),
    'zegar-a32af8': ('Aura Radio', DeviceType.clock),
    'sonoff-tv0001': ('Telewizor', DeviceType.unknown),
    'termostat-5e6f70': ('Termostat kuchnia', DeviceType.thermostat),
    'sonoff-k00001': ('Ekspres', DeviceType.unknown),
    'ble-a4c138000001': ('Salon czerwony', DeviceType.sensor),
  };
  for (final MapEntry(:key, value: (name, type)) in devices.entries) {
    await store.saveDevice(PairedDevice(id: key, name: name, type: type, via: key == 'hub1' ? null : 'hub1'));
  }
  final conns = {
    'hub1': _Conn('hub1', {'id': 'hub1'}, {'name': 'Hub'}),
    'panel-a1b2c3': _Conn('panel-a1b2c3', {'page': 'salon'}, {'name': 'Panel salon', ...cfg}),
    'sonoff-a1b2c3': _Conn('sonoff-a1b2c3', {'on1': true, 'on2': false, 'power': 41}, {}, _sw('on1', 'Światło')),
    'light-77aa01': _Conn('light-77aa01', {'on': false, 'level': 40}, {}, _sw('on', 'Światło')),
    'zegar-a32af8': _Conn(
      'zegar-a32af8',
      {'radioOn': true, 'radioVol': 40, 'radioStation': 'Radio 357'},
      {},
      {
        'type': 'clock',
        'points': [
          {'key': 'radioOn', 'name': 'Radio', 'kind': 'switch', 'access': 'control'},
          {
            'key': 'radioStation',
            'name': 'Stacja',
            'kind': 'select',
            'options': [for (var i = 1; i <= 12; i++) 'Stacja $i'],
            'access': 'control',
          },
          {
            'key': 'radioVol',
            'name': 'Głośność',
            'kind': 'setpoint',
            'min': 0,
            'max': 100,
            'step': 5,
            'access': 'control',
          },
          {'key': 'rssi', 'name': 'Siła sygnału WiFi', 'kind': 'sensor', 'unit': 'dBm'},
        ],
      },
    ),
    'sonoff-tv0001': _Conn('sonoff-tv0001', {'on1': true}, {}, _sw('on1', 'Gniazdko')),
    'termostat-5e6f70': _Conn('termostat-5e6f70', {'target': 21.5, 'mode': 'auto'}, {}),
    'sonoff-k00001': _Conn('sonoff-k00001', {'on1': false}, {}, _sw('on1', 'Gniazdko')),
    'ble-a4c138000001': _Conn('ble-a4c138000001', {'temp': 21.4}, {}),
  };
  final hub = DeviceHub(store: store, manager: _Manager(conns, store), cloud: NoCloudAccess(), sceneStore: _Scenes())
    ..start();
  await hub.load();
  return hub;
}

void main() {
  late DeviceHub hub;

  Future<void> shot(WidgetTester tester, Widget screen, String file) async {
    await tester.runAsync(() async {
      await _font('Roboto', ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']);
      await _font('MaterialIcons', ['materialicons-regular.otf']);
    });
    tester.view.physicalSize = const Size(390 * 2.0, 844 * 2.0);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    hub = await _home();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFE8590C), brightness: Brightness.dark),
          useMaterial3: true,
        ),
        home: screen,
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile(file));
    hub.dispose();
  }

  testWidgets('1. strony i ustawienia', (tester) async {
    await shot(
      tester,
      Builder(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Panel salon'),
                Text('panel z przyciskami · 0.2.0', style: TextStyle(fontSize: 13)),
              ],
            ),
          ),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(8),
            child: PanelSection(controller: hub.controller('panel-a1b2c3')!, hub: hub),
          ),
        ),
      ),
      'panel_1_strony.png',
    );
  });

  testWidgets('2. strona', (tester) async {
    await shot(
      tester,
      Builder(
        builder: (_) => PanelPageScreen(controller: hub.controller('panel-a1b2c3')!, hub: hub, pageId: 'salon'),
      ),
      'panel_2_strona.png',
    );
  });

  testWidgets('3. klawisz', (tester) async {
    await shot(
      tester,
      Builder(
        builder: (_) =>
            PanelKeyScreen(controller: hub.controller('panel-a1b2c3')!, hub: hub, pageId: 'salon', keyName: 'L1'),
      ),
      'panel_3_klawisz.png',
    );
  });

  testWidgets('4. wybór akcji', (tester) async {
    await shot(
      tester,
      Builder(
        builder: (_) => PanelActionScreen(
          hub: hub,
          panel: hub.device('panel-a1b2c3')!,
          hold: true,
          current: const PanelAction.device('zegar-a32af8', {'radioVol': '+5'}),
          subtitle: 'klawisz R2 · strona Salon',
        ),
      ),
      'panel_4_akcja.png',
    );
  });
}
