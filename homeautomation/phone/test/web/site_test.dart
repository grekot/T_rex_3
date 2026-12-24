// Cała strona na dużym zmyślonym domu: menu, ekrany, wywołania huba przez bazę i konto eWeLink w hubie.
// ignore_for_file: depend_on_referenced_packages (pamięć przeglądarki w testach)

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/web/site_shell.dart';
import 'package:homeautomation/web/web_app.dart';
import 'package:homeautomation/web/web_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../tool/web_demo/demo_home.dart';
import '../../tool/web_demo/demo_house.dart';

class _Account implements WebAccount {
  _Account(this.house, this.uid);

  final DemoHouse house;
  final String uid;

  @override
  late final Stream<String?> user = Stream.value(uid);
  @override
  CloudAccess access() => _Access(house, uid);
  @override
  Future<void> signOut() async {}
  @override
  Widget login() => const Text('LOGOWANIE');
}

class _Access extends DemoAccess {
  _Access(super.home, this.uid);

  @override
  final String uid;
}

void main() {
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  /// Szyfrowanie i atrapa huba liczą się poza sztucznym czasem testu.
  Future<void> settle(WidgetTester t, [int rounds = 12]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 8)));
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> until(WidgetTester t, Finder f) async {
    for (var i = 0; i < 120 && f.evaluate().isEmpty; i++) {
      await settle(t, 1);
    }
    expect(f, findsWidgets);
  }

  /// Przewija ostatnią (prawą) listę do [f].
  Future<void> reach(WidgetTester t, Finder f, [double step = 300]) async {
    await t.scrollUntilVisible(f, step, scrollable: find.byType(Scrollable).last, maxScrolls: 60);
    await settle(t, 2);
  }

  Future<DemoHouse> open(
    WidgetTester t, {
    SiteSection at = SiteSection.dashboard,
    String uid = DemoHome.owner,
    Size size = const Size(1440, 1000),
  }) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final house = (await t.runAsync(() => DemoHouse.start(answer: const Duration(milliseconds: 1))))!;
    if (uid != DemoHome.owner) house.store.set('users/$uid/homes/dom', true);
    await t.pumpWidget(HomeSite(account: _Account(house, uid), initial: at));
    await settle(t);
    return house;
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t, 3);
    await t.pump(const Duration(minutes: 6));
  }

  Future<void> show(WidgetTester t, Finder f) async {
    await t.ensureVisible(f.first);
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> tap(WidgetTester t, Finder f, [int rounds = 8]) async {
    await show(t, f);
    await t.tap(f.first);
    await settle(t, rounds);
  }

  List<String> calls(DemoHouse h) => [for (final c in h.tunnel.calls) '${c['method']} ${c['path']}'];

  testWidgets('każda pozycja menu otwiera swój ekran bez błędu', (t) async {
    await open(t);
    for (final (key, text) in [
      ('devices', 'Dodaj urządzenie'),
      ('sonoffs', 'Dodaj z konta eWeLink'),
      ('automations', 'Dobranoc'),
      ('scenes', 'Wyłącz światła'),
      ('calendar', 'Kalendarz'),
      ('notifications', 'Pranie gotowe'),
      ('watch', 'Zegarek'),
      ('members', 'Tomek'),
      ('updates', 'Aktualizacje'),
      ('hub-hub-demo', 'Konfiguracja przez internet'),
      ('dashboard', 'Sypialnia'),
    ]) {
      await tap(t, find.byKey(Key('site-$key')));
      expect(find.textContaining(text), findsWidgets, reason: key);
      expect(t.takeException(), isNull, reason: key);
    }
    await close(t);
  });

  testWidgets('samo oglądanie niczego nie przełącza: wszystkie działy i ekrany urządzeń', (t) async {
    final h = await open(t);
    h.store.set('homes/dom/devices/hub-demo/config/calls/sensitive', true);
    final before = '${h.store.get('homes/dom/devices/${DemoHouse.lights}/state')}';
    for (final s in SiteSection.values) {
      final item = find.byKey(Key(s == SiteSection.hub ? 'site-hub-hub-demo' : 'site-${s.name}'));
      await tap(t, item);
      expect(t.takeException(), isNull, reason: s.name);
    }
    await tap(t, find.byKey(const Key('hubDevices')));
    await until(t, find.byKey(const Key('hubDiscover')));
    await tap(t, find.byKey(const Key('site-devices')));
    for (final name in [
      'Zegar w salonie',
      'Radio w kuchni',
      'Ogrzewanie',
      'Panel w przedpokoju',
      'Hol',
      'Czujnik w sypialni',
      'Bramka Bluetooth',
    ]) {
      await tap(t, find.text(name));
      for (var i = 0; i < 6; i++) {
        await t.drag(find.byType(Scrollable).last, const Offset(0, -500), warnIfMissed: false);
        await settle(t, 1);
      }
      expect(t.takeException(), isNull, reason: name);
    }
    await tap(t, find.byIcon(Icons.tune));

    final switching = RegExp(r'^(on\d?|toggle\d?|level|runScene|target|mode|power)$');
    Iterable<String> sent() => [
      for (final c in h.commands) ...((c as Map)['values'] as Map? ?? const {}).keys.map((k) => '$k'),
    ].where(switching.hasMatch);
    expect(sent(), isEmpty);
    expect(calls(h).where((c) => c.startsWith('POST') && (c.endsWith('/set') || c.endsWith('/run'))), isEmpty);
    expect('${h.store.get('homes/dom/devices/${DemoHouse.lights}/state')}', before);

    // Wylogowanie musi skasować wszystko, co strona zapisała po drodze (klucz publiczny huba zostaje celowo).
    final left = (await SharedPreferencesAsync().getKeys()).where((k) => !BrowserData.prefixes.any(k.startsWith));
    expect(left, everyElement(startsWith('hubKey_')));

    // Kontrola: kliknięty przełącznik ten test zauważa.
    await tap(t, find.byType(Switch));
    expect(sent(), isNotEmpty);
    await close(t);
  });

  testWidgets('wąskie okno: menu jest wysuwane', (t) async {
    await open(t, size: const Size(420, 900));
    expect(find.byKey(const Key('site-devices')), findsNothing);
    await tap(t, find.byKey(const Key('siteMenu')));
    await tap(t, find.byKey(const Key('site-members')));
    expect(find.text('Tomek'), findsWidgets);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('domownik: bez pozycji właściciela i bez wywołań huba', (t) async {
    final h = await open(t, uid: 'demo-domownik');
    for (final s in ['sonoffs', 'automations', 'members', 'updates', 'hub-hub-demo']) {
      expect(find.byKey(Key('site-$s')), findsNothing, reason: s);
    }
    await tap(t, find.byKey(const Key('site-devices')));
    expect(h.tunnel.calls, isEmpty);
    await close(t);
  });

  testWidgets('Sonoff znaleziony w sieci: strona odsyła do działu „Sonoffy”, nic nie dodaje', (t) async {
    final h = await open(t, at: SiteSection.hub);
    await tap(t, find.byKey(const Key('hubDevices')));
    await until(t, find.byKey(const Key('hubDiscover')));
    await tap(t, find.byKey(const Key('hubDiscover')));
    await until(t, find.textContaining('192.168.1.53'));
    expect(find.byKey(const Key('ewelinkAccount')), findsNothing);
    await tap(t, find.textContaining('192.168.1.53'));
    expect(find.byKey(const Key('siteSonoffs')), findsOneWidget);
    expect(calls(h), isNot(contains('POST /api/devices')));
    await tap(t, find.text('OK'));
    await close(t);
  });

  testWidgets('wyłączona konfiguracja przez internet: strona nie wysyła wywołania', (t) async {
    final h = await open(t);
    h.store.set('homes/dom/devices/hub-demo/config/calls/enabled', false);
    await tap(t, find.byKey(const Key('site-hub-hub-demo')));
    expect(find.text('Tylko w sieci domowej'), findsWidgets);
    await reach(t, find.textContaining('Wyłączona'));
    expect(calls(h), isEmpty);
    await close(t);
  });

  testWidgets('telefony przez internet są domyślnie wyłączone, a włączyć je można tylko w domu', (t) async {
    final h = await open(t, at: SiteSection.hub);
    final sw = find.byKey(const Key('hubCallsSensitive'));
    await reach(t, sw);
    expect(t.widget<SwitchListTile>(sw).value, isFalse);
    expect(t.widget<SwitchListTile>(sw).onChanged, isNull);
    await tap(t, find.byKey(const Key('site-devices')));
    await tap(t, find.text('Zegar w salonie'));
    await until(t, find.text('Ustawienia zegara'));
    await reach(t, find.text('Telefony'));
    await tap(t, find.text('Telefony'));
    await until(t, find.textContaining('odtwarzanie kopii przez internet są wyłączone'));
    h.store.set('homes/dom/devices/hub-demo/config/calls/sensitive', true);
    await tap(t, find.byType(BackButton).last);
    await tap(t, find.byKey(const Key('site-hub-hub-demo')));
    await reach(t, sw);
    await tap(t, sw);
    expect(h.store.get('homes/dom/devices/hub-demo/config/calls/sensitive'), isFalse);
    await close(t);
  });

  testWidgets('obsługa węzła przez hub: diagnostyka zegara', (t) async {
    final h = await open(t, at: SiteSection.devices);
    await tap(t, find.text('Zegar w salonie'));
    await until(t, find.text('Ustawienia zegara'));
    await reach(t, find.byKey(const Key('diag')));
    await tap(t, find.byKey(const Key('diag')));
    await until(t, find.textContaining('włączenie zasilania'));
    expect(calls(h), contains('GET /api/nodes/${DemoHouse.aura}/diag'));
    await close(t);
  });

  testWidgets('hub z innym kluczem: strona nic nie wysyła, dopóki właściciel go nie potwierdzi', (t) async {
    await SharedPreferencesAsync().setString('hubKey_hub-demo', 'ab' * 32);
    final h = await open(t, at: SiteSection.hub);
    await until(t, find.byKey(const Key('hubKeyChanged')));
    await tap(t, find.byKey(const Key('hubDevices')));
    await until(t, find.textContaining('nowy klucz szyfrowania'));
    expect(calls(h), isEmpty);
    await tap(t, find.byType(BackButton).last);
    await reach(t, find.text('Sprawdź'), -300);
    await tap(t, find.text('Sprawdź'));
    await tap(t, find.byKey(const Key('hubKeyTrust')));
    await until(t, find.byKey(const Key('hubCalls')));
    await reach(t, find.byKey(const Key('hubDevices')));
    await tap(t, find.byKey(const Key('hubDevices')));
    await until(t, find.byKey(const Key('hubDiscover')));
    await settle(t, 10);
    expect(calls(h), contains('GET /api/devices'));
    await close(t);
  });

  testWidgets('zegar przez hub: telefony i token ntfy, którego nie widać w bazie', (t) async {
    final h = await open(t, at: SiteSection.devices);
    h.store.set('homes/dom/devices/hub-demo/config/calls/sensitive', true);
    await tap(t, find.text('Zegar w salonie'));
    await until(t, find.text('Ustawienia zegara'));
    await reach(t, find.text('Telefony'));
    await tap(t, find.text('Telefony'));
    await until(t, find.byWidgetPredicate((w) => w.key is ValueKey<String> && '${w.key}'.contains('phone-')));
    expect(calls(h), contains('GET /api/nodes/${DemoHouse.aura}/clients'));
    await tap(t, find.byType(BackButton).last);
    await reach(t, find.text('Powiadomienia na telefon'));
    await tap(t, find.text('Powiadomienia na telefon'));
    await until(t, find.byKey(const Key('notifyEnabled')));
    await tap(t, find.byKey(const Key('notifyServer')));
    await t.enterText(find.byKey(const Key('ntfyToken')), 'tk_zmyslonytoken');
    await tap(t, find.byKey(const Key('ntfySave')));
    await until(t, find.text('Zapisano.'));
    expect(calls(h), contains('POST /api/devices/${DemoHouse.aura}/set'));
    expect('${h.store.root}', isNot(contains('tk_zmyslonytoken')));
    await close(t);
  });
}
