import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/app.dart';
import 'package:homeautomation/controllers/thermostat_controller.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/pairing.dart';
import 'package:homeautomation/data/room_store.dart';
import 'package:homeautomation/models/describe.dart';
import 'package:homeautomation/models/set_values.dart';
import 'package:homeautomation/models/thermostat_config.dart';
import 'package:homeautomation/models/thermostat_state.dart';
import 'package:homeautomation/provisioning/ble_transport.dart';
import 'package:homeautomation/provisioning/provisioner.dart';
import 'package:homeautomation/services.dart';
import 'package:homeautomation/ui/schedule_screen.dart';
import 'package:homeautomation/ui/settings_screen.dart';
import 'package:homeautomation/ui/thermostat_screen.dart';

import '../tool/fake/fake_thermostat_server.dart';
import 'models_test.dart' show configJson, stateJson;
import 'support/memory_cloud_store.dart';
import 'widget_test.dart' show FakeConnection, StubManager;

/// Firmware do 2.1.0: przyjmuje nastawę co 0,1, ale zaokrągla ją do 0,5 (pkt 7).
class _OldFirmwareConnection extends FakeConnection {
  _OldFirmwareConnection(super.state, super.config);

  @override
  Future<SetResult> sendSet(Map<String, dynamic> values) async {
    sent.add(values);
    final t = values['target'];
    if (t is num) push({'target': (t * 2).round() / 2});
    return const SetResult(ok: true);
  }
}

ThermostatState _state() => ThermostatState.fromJson(jsonDecode(stateJson) as Map<String, dynamic>);

ThermostatConfig _config({bool wf43 = false, int night = 10}) {
  final j = jsonDecode(configJson) as Map<String, dynamic>;
  if (wf43) (j['screen'] as Map<String, dynamic>).addAll({'brightness': 60, 'nightBrightness': night});
  return ThermostatConfig.fromJson(j);
}

ThermostatController _controller(FakeConnection conn) => ThermostatController(
  device: const PairedDevice(id: 'termostat-ab12cd', name: 'Salon'),
  manager: StubManager(conn),
  targetDebounce: const Duration(milliseconds: 300),
  confirmTimeout: const Duration(milliseconds: 500),
);

class _NoBle extends ProvisioningBackend {
  @override
  bool get supported => false;
  @override
  Stream<List<ProvCandidate>> scan() => const Stream.empty();
  @override
  Future<ProvTransport> connect(ProvCandidate candidate) => throw UnimplementedError();
}

class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredThermostat>> watch() => Stream.value(const []);
}

/// Ekran z usługami aplikacji - sekcja administracji na dole ustawień ich wymaga.
Widget _app(FakeConnection conn, Widget home) {
  final store = MemoryDeviceStore();
  return Services(
    store: store,
    discovery: _NoDiscovery(),
    manager: StubManager(conn),
    pairing: PairingService(store: store),
    cloud: NoCloudAccess(),
    provisioning: _NoBle(),
    rooms: CloudRoomStore(MemoryCloudStore(), 'test'),
    child: TermostatApp(home: home),
  );
}

void main() {
  test('snapToStep: krok 0,1 bez ogonów binarnych', () {
    expect(snapToStep(21.0 + 0.1 + 0.1 + 0.1, 0.1), 21.3);
    expect(snapToStep(21.26, 0.1), 21.3);
    expect(snapToStep(21.3, 0.5), 21.5);
    expect(snapToStep(7, 1), 7);
    expect(roundTenth(20.9 + 0.1), 21.0);
  });

  test('Config: jasność WF43 tylko, gdy jest w JSON', () {
    final oled = _config();
    expect(oled.screen.brightness, isNull);
    expect(oled.screen.nightBrightness, isNull);
    expect((oled.toJson()['screen'] as Map).containsKey('brightness'), isFalse);
    final wf = _config(wf43: true);
    expect(wf.screen.brightness, 60);
    expect(wf.screen.nightBrightness, 10);
    expect(ThermostatConfig.fromJson(wf.toJson()).screen.nightBrightness, 10);
  });

  group('ekran termostatu', () {
    late FakeConnection conn;
    late ThermostatController controller;

    Future<void> pumpScreen(WidgetTester tester) async {
      await tester.pumpWidget(TermostatApp(home: ThermostatScreen(controller: controller)));
      await tester.pumpAndSettle();
    }

    tearDown(() => controller.dispose());

    testWidgets('przytrzymanie + powtarza krok, puszczenie nie dodaje kolejnego', (tester) async {
      conn = FakeConnection(_state(), _config());
      controller = _controller(conn);
      await pumpScreen(tester);
      final g = await tester.startGesture(tester.getCenter(find.byKey(const Key('targetUp'))));
      // 400 ms do pierwszego powtórzenia, potem co 100 ms: 5 kroków po 0,1.
      await tester.pump(const Duration(milliseconds: 400));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await g.up();
      await tester.pump();
      expect(find.text('21,5 °C'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(conn.sent, [
        {'target': 21.5},
      ]);
    });

    testWidgets('starszy firmware zaokrągla do 0,5 - po chwili widać wartość z termostatu', (tester) async {
      conn = _OldFirmwareConnection(_state(), _config());
      controller = _controller(conn);
      await pumpScreen(tester);
      await tester.tap(find.byKey(const Key('targetUp')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(conn.sent, [
        {'target': 21.1},
      ]);
      expect(find.text('21,1 °C'), findsOneWidget, reason: 'czekamy na potwierdzenie');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(find.text('21,0 °C'), findsOneWidget);
      expect(find.text('wysyłanie…'), findsNothing);
    });
  });

  group('harmonogram i ustawienia', () {
    late FakeConnection conn;
    late ThermostatController controller;

    Future<void> open(WidgetTester tester, Widget Function() screen) async {
      await controller.connect();
      await tester.pumpWidget(_app(conn, screen()));
      await tester.pumpAndSettle();
    }

    tearDown(() => controller.dispose());

    testWidgets('komfort i eko co 0,1 °C', (tester) async {
      conn = FakeConnection(_state(), _config());
      controller = _controller(conn);
      await open(tester, () => ScheduleScreen(controller: controller));
      final plus = find.byIcon(Icons.add_circle_outline);
      final minus = find.byIcon(Icons.remove_circle_outline);
      for (var i = 0; i < 3; i++) {
        await tester.tap(plus.first);
        await tester.pump();
      }
      await tester.tap(minus.at(1));
      await tester.pump();
      expect(find.text('21,3 °C'), findsWidgets);
      expect(find.text('17,9 °C'), findsOneWidget);
      await tester.tap(find.byKey(const Key('saveSchedule')));
      await tester.pumpAndSettle();
      expect(conn.sent.single, {'comfort': 21.3, 'eco': 17.9});
    });

    testWidgets('termostat OLED: bez suwaków jasności', (tester) async {
      conn = FakeConnection(_state(), _config());
      controller = _controller(conn);
      await open(tester, () => SettingsScreen(controller: controller));
      expect(find.byKey(const Key('screenBrightness')), findsNothing);
      expect(find.byKey(const Key('screenNightBrightness')), findsNothing);
      expect(find.text('Jasność w dzień'), findsNothing);
    });

    testWidgets('termostat WF43: suwaki jasności zapisują screen.brightness i nightBrightness', (tester) async {
      conn = FakeConnection(_state(), _config(wf43: true));
      controller = _controller(conn);
      await open(tester, () => SettingsScreen(controller: controller));
      final day = find.byKey(const Key('screenBrightness'));
      final night = find.byKey(const Key('screenNightBrightness'));
      final list = find.byType(Scrollable).first;
      // Dzień: 10-100 (18 działek) - lewy brzeg = 10 %. Noc: 5-50 (9 działek) - lewy brzeg = 5 %.
      Future<void> tapLeft(Finder slider) async {
        await tester.scrollUntilVisible(slider, 150, scrollable: list);
        await tester.pumpAndSettle();
        await tester.tapAt(tester.getTopLeft(slider) + Offset(24, tester.getSize(slider).height / 2));
        await tester.pump();
      }

      await tester.scrollUntilVisible(day, 150, scrollable: list);
      expect(find.text('60 %'), findsOneWidget);
      await tapLeft(day);
      // Wiersz z wartością jest tuż nad suwakiem, pod paskiem aplikacji (poza ekranem, ale zbudowany).
      expect(find.text('60 %', skipOffstage: false), findsNothing);
      expect(find.text('10 %', skipOffstage: false), findsWidgets);
      await tester.scrollUntilVisible(night, 150, scrollable: list);
      expect(find.text('10 %'), findsWidgets);
      await tapLeft(night);
      expect(find.text('5 %', skipOffstage: false), findsOneWidget);
      await tester.tap(find.byKey(const Key('saveSettings')));
      await tester.pumpAndSettle();
      expect(conn.sent.single, {
        'screen': {'brightness': 10, 'nightBrightness': 5},
      });
    });
  });

  for (final wf43 in [true, false]) {
    testWidgets('ustawienia ${wf43 ? 'WF43: „po użyciu”, bez progu ciemności' : 'OLED: ruch i próg ciemności'}', (
      tester,
    ) async {
      final conn = FakeConnection(_state(), _config(wf43: wf43, night: 0));
      final c = _controller(conn);
      addTearDown(c.dispose);
      await c.connect();
      await tester.pumpWidget(_app(conn, SettingsScreen(controller: c)));
      await tester.pumpAndSettle();
      Future<void> scrollTo(Finder f) => tester.scrollUntilVisible(f, 100, scrollable: find.byType(Scrollable).first);
      final ruch = find.textContaining(RegExp(r'\bruch', caseSensitive: false), skipOffstage: false);
      await scrollTo(find.text('Wygaszanie po'));
      expect(find.text('Po użyciu'), wf43 ? findsOneWidget : findsNothing);
      expect(ruch, wf43 ? findsNothing : findsWidgets);
      await tester.tap(find.text(wf43 ? 'Po użyciu' : 'Po wykryciu ruchu'));
      await tester.pump();
      expect(find.textContaining('dotknięcia gałki'), wf43 ? findsOneWidget : findsNothing);
      expect(ruch, wf43 ? findsNothing : findsWidgets);
      if (wf43) {
        // 0 zapisane wersją 1.49.0 firmware traktuje jako 5.
        await scrollTo(find.text('Jasność nocą'));
        expect(find.text('5 %'), findsOneWidget);
        expect(ruch, findsNothing);
      }
      await scrollTo(find.text(wf43 ? 'Pilnuj najniższej temperatury' : 'Próg ciemności'));
      expect(find.text('Próg ciemności', skipOffstage: false), wf43 ? findsNothing : findsOneWidget);
      // Samo otwarcie z nightBrightness 0 nie jest zmianą - zapis wysyła tylko tryb.
      await tester.tap(find.byKey(const Key('saveSettings')));
      await tester.pumpAndSettle();
      expect(conn.sent.single, {
        'screen': {'mode': 'motion'},
      });
    });
  }

  test('atrapa: nastawa co 0,1, jasność tylko w wariancie WF43', () {
    final oled = FakeThermostat(simulate: false);
    expect(oled.applySet({'target': 21.3, 'comfort': 21.7, 'eco': 17.4}), isEmpty);
    expect(oled.config.comfort, 21.7);
    expect(oled.config.eco, 17.4);
    oled.applySet({
      'screen': {'brightness': 50},
    });
    expect(oled.config.screen.brightness, isNull);
    final wf = FakeThermostat(simulate: false, wf43: true);
    expect(wf.fwId, 'thermostat-wf43');
    expect(wf.config.screen.brightness, 60);
    expect(
      wf.applySet({
        'screen': {'brightness': 5, 'nightBrightness': 25},
      }),
      {'screen.brightness': 'range'},
    );
    expect(wf.config.screen.nightBrightness, 25);
    wf.applySet({
      'screen': {'nightBrightness': 0},
    });
    expect(wf.config.screen.nightBrightness, 5, reason: '0 z wersji 1.49.0 przyjmowane jako 5');
  });
}
