// Strona z edytorem automatyk: osłona bazy, co wiadomo o zapisie, równoczesna edycja, ekrany i wylogowanie.
// ignore_for_file: depend_on_referenced_packages (pamięć przeglądarki w testach)

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_drafts.dart';
import 'package:homeautomation/controllers/device_controller.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/data/cloud_store.dart';
import 'package:homeautomation/data/connection_manager.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/errors.dart';
import 'package:homeautomation/data/rule_acks.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/set_values.dart';
import 'package:homeautomation/web/web_app.dart';
import 'package:homeautomation/web/web_automations.dart';
import 'package:homeautomation/web/web_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../tool/web_demo/demo_home.dart';
import '../support/memory_cloud_store.dart';
import '../support/until.dart';

class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredThermostat>> watch() => const Stream.empty();
}

const _ms = Duration(milliseconds: 1);

/// Hub ma dużo czasu na odpowiedź; [settle] skracają testy, w których ona nie przychodzi.
WebAutomations _quick(
  DeviceController<Object?, Object?> hub,
  CloudAccess cloud, [
  Duration settle = const Duration(seconds: 20),
]) => WebAutomations(
  hub: hub,
  store: cloud.store,
  homeId: 'dom',
  storeTimeout: const Duration(seconds: 20),
  gather: _ms * 5,
  settleTime: settle,
  step: _ms,
);

/// Wymyślony dom i połączony hub, bez ekranu.
Future<(DemoHome, WebAutomations)> _open(DemoHub kind, {Duration settle = const Duration(seconds: 20)}) async {
  final home = DemoHome(hub: kind, answer: _ms);
  final cloud = DemoAccess(home)..homeId = 'dom';
  final store = MemoryDeviceStore();
  final hub = DeviceController(
    device: const PairedDevice(id: 'hub-demo', name: 'Hub', type: DeviceType.hub),
    manager: ConnectionManager(store: store, discovery: _NoDiscovery(), cloud: cloud),
    codec: rawCodec,
  );
  await hub.connect();
  final service = _quick(hub, cloud, settle);
  addTearDown(() {
    service.dispose();
    hub.dispose();
  });
  return (home, service);
}

/// Odpowiedź na polecenie nie przychodzi (bez czekania 20 s jak w aplikacji).
class _Mute extends DeviceController<Json, Json> {
  _Mute(CloudAccess cloud)
    : super(
        device: const PairedDevice(id: 'hub-demo', name: 'Hub', type: DeviceType.hub),
        manager: ConnectionManager(store: MemoryDeviceStore(), discovery: _NoDiscovery(), cloud: cloud),
        codec: rawCodec,
      );

  @override
  Future<SetResult> sendJson(Json values) async => const SetResult(ok: false, errors: {'_': 'timeout'});
}

Future<SyncKind> _after(WebAutomations s) async {
  await until(() => s.settled.value > 0, 'wynik zapisu');
  return s.note.value!.kind;
}

Automation _rule(String id, String name) => Automation(
  id: id,
  name: name,
  when: const [
    {'time': '07:00'},
  ],
  then: const [
    {'log': 'x'},
  ],
);

class _Account implements WebAccount {
  _Account(this.home, {this.signedIn = true});

  final DemoHome home;
  final bool signedIn;
  final _users = StreamController<String?>();

  @override
  late final Stream<String?> user = () {
    _users.add(signedIn ? DemoHome.owner : null);
    return _users.stream;
  }();

  @override
  CloudAccess access() => DemoAccess(home);

  @override
  Future<void> signOut() async => _users.add(null);

  @override
  Widget login() => const Scaffold(body: Text('LOGOWANIE'));
}

void main() {
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  group('osłona bazy', () {
    test('przepuszcza automatyki, Sonoffy i ich polecenia, nic więcej', () async {
      final db = MemoryCloudStore();
      final CloudStore store = WebPageStore(db);
      await store.write('homes/dom/automations/a', {'name': 'A'});
      expect(await store.read('homes/dom/automations/a'), {'name': 'A'});
      await store.push('commands/dom/hub', {
        'values': {'reload': true},
        'by': 'ja',
      });

      const sonoff = 'ewelink-1000demo01';
      await store.update('homes/dom/deviceIndex/$sonoff', {'type': 'switch', 'name': 'S', 'via': 'hub'});
      await store.write('homes/dom/rooms/r1', {'name': 'Salon', 'order': 0});
      for (final values in const [
        {'on2': true},
        {'on': false},
        {
          'name': 'Nowa',
          'ch1': {'name': 'Okno'},
        },
      ]) {
        await store.push('commands/dom/$sonoff', {'values': values});
      }
      await store.push('commands/dom/hub', {
        'values': {
          'ewelink': {'v': 1, 'kid': 'k', 'id': 'i', 'ts': 1, 'epk': 'e', 'iv': 'i', 'ct': 'c'},
        },
      });
      await store.write('homes/dom/deviceIndex/$sonoff', null);
      await store.write('homes/dom/devices/$sonoff', null);

      final before = '${db.root}';
      for (final refused in [
        () => store.write('homes/dom/rooms/r1', null),
        () => store.write('homes/dom/devices/$sonoff', {'state': 1}),
        () => store.write('homes/dom/devices/lampa', null),
        () => store.write('homes/dom/deviceIndex/lampa', null),
        () => store.write('homes/dom/deviceIndex/$sonoff', {'type': 'hub'}),
        () => store.push('commands/dom/$sonoff', {
          'values': {'toggle': true},
        }),
        () => store.push('commands/dom/$sonoff', {
          'values': {
            'ch1': {'autoOff': 5},
          },
        }),
        // Jawne dane eWeLink nie przejdą, nawet gdyby ktoś je kiedyś dopisał.
        () => store.push('commands/dom/hub', {
          'values': {
            'ewelink': {'op': 'login', 'appSecret': 'x'},
          },
        }),
        () => store.write('homes/dom/automations', null),
        () => store.write('homes/dom/automations/a/name', 'B'),
        () => store.write('homes/dom/scenes/a', {'name': 'A'}),
        () => store.update('homes/dom/deviceIndex/x', {'name': 'x'}),
        () => store.push('commands/dom/lampa', {
          'values': {'on': true},
        }),
        () => store.push('commands/dom/hub', {
          'values': {'reload': true, 'runScene': 'x'},
        }),
        () => store.push('homes', {'name': 'Nowy'}),
      ]) {
        await expectLater(refused(), throwsUnsupportedError);
      }
      expect('${db.root}', before);
    });
  });

  group('co wiadomo po zapisie', () {
    test('nowa reguła: hub wykonuje o jedną więcej - potwierdzone, jedno polecenie na kilka zapisów', () async {
      final (home, s) = await _open(DemoHub.ok);
      await s.load();
      await s.save(_rule('nowa-1', 'Nowa'));
      await s.save(_rule('nowa-2', 'Nowa'));
      expect(s.note.value!.kind, SyncKind.waiting);
      expect(await _after(s), SyncKind.confirmed);
      expect(home.commands, hasLength(1));
      expect(s.missing, 0);
    });

    test('zmiana istniejącej: strona nie twierdzi, że hub ją przyjął', () async {
      final (_, s) = await _open(DemoHub.ok, settle: _ms * 60);
      final a = (await s.load()).items.first;
      await s.save(a.copyWith(name: 'Inaczej'));
      expect(await _after(s), SyncKind.unconfirmed);
      expect(s.note.value!.text, contains('nie potwierdza'));
    });

    test('hub pominął regułę', () async {
      final (_, s) = await _open(DemoHub.picky, settle: _ms * 60);
      await s.load();
      await s.save(_rule('zla', 'Zła reguła'));
      expect(await _after(s), SyncKind.rejected);
      expect(s.note.value!.text, contains('„Zła reguła”'));
      expect(s.missing, 1);
    });

    test('hub wpisał do dziennika, że reguły nie odczytał', () async {
      final (home, s) = await _open(DemoHub.ok, settle: _ms * 60);
      final a = (await s.load()).items.first;
      home.store.set('homes/dom/automationLog/1', {
        'ts': DateTime.now().millisecondsSinceEpoch,
        'kind': 'automation',
        'ok': false,
        'error': 'unreadable',
        'text': 'inna,${a.id}',
      });
      await s.save(a.copyWith(name: 'Za duża'));
      expect(await _after(s), SyncKind.rejected);
      expect(s.note.value!.text, contains('„Za duża”'));
    });

    test('hub offline: bez polecenia i bez czekania', () async {
      final (home, s) = await _open(DemoHub.offline);
      await s.load();
      await s.save(_rule('nowa', 'Nowa'));
      expect(await _after(s), SyncKind.offline);
      expect(home.commands, isEmpty);
      expect(s.missing, isNull, reason: 'stan huba jest stary');
    });

    test('hub milczy: nie wiadomo, czy ma zmiany', () async {
      final home = DemoHome(hub: DemoHub.mute, answer: _ms);
      final cloud = DemoAccess(home)..homeId = 'dom';
      final hub = _Mute(cloud);
      addTearDown(hub.dispose);
      await hub.connect();
      final s = _quick(hub, cloud);
      addTearDown(s.dispose);
      final a = (await s.load()).items.first;
      await s.save(a.copyWith(name: 'Inaczej'));
      expect(await _after(s), SyncKind.noAnswer);
    });

    test('nowsza wersja z huba wraca do bazy', () async {
      final (home, s) = await _open(DemoHub.ok, settle: _ms * 60);
      final a = (await s.load()).items.first;
      await s.save(a.copyWith(name: 'Moja'));
      home.store.set('homes/dom/automations/${a.id}', a.copyWith(name: 'Z huba').toJson(updatedAt: 9999999999999));
      expect(await _after(s), SyncKind.replaced);
    });
  });

  group('hub potwierdza reguły', () {
    test('przyjęta zmiana istniejącej, której starszy hub nie potwierdza', () async {
      final (home, s) = await _open(DemoHub.confirms);
      final a = (await s.load()).items.first;
      await s.save(a.copyWith(name: 'Inaczej'));
      expect(s.note.value!.kind, SyncKind.waiting);
      await until(() => s.note.value!.kind == SyncKind.confirmed, 'przyjęcie');
      expect(s.note.value!.text, 'Zapisane, hub przyjął zmiany.');
      expect(s.settled.value, greaterThan(0));
      expect(home.commands, hasLength(1));
      expect(s.missing, isNull, reason: 'liczba reguł jest niepotrzebna');
    });

    test('powód: nie przyjął, nie wykonuje, przyjął z uwagą; usunięcie', () async {
      final (_, s) = await _open(DemoHub.confirms);
      final a = (await s.load()).items.first;
      Future<String> save(String name, SyncKind want) async {
        await s.save(a.copyWith(name: name));
        await until(() => s.note.value!.kind == want, name);
        return s.note.value!.text;
      }

      expect(await save('Za duża', SyncKind.rejected), contains('jest za duża. Działa poprzednia.'));
      expect(await save('Zła', SyncKind.rejected), contains('warunek 1: brakuje urządzenia albo pomiaru'));
      expect(await save('Uwaga', SyncKind.confirmed), contains('przyjął, ale: krok 2'));
      await s.remove(a.id);
      await until(() => s.note.value!.text.startsWith('Usunięte'), 'usunięcie');
    });

    test('spóźniona odpowiedź: najpierw „jeszcze nie potwierdził”, potem wynik', () async {
      final (home, s) = await _open(DemoHub.late, settle: _ms * 60);
      final a = (await s.load()).items.first;
      await s.save(a.copyWith(name: 'Inaczej'));
      expect(await _after(s), SyncKind.unconfirmed);
      expect(s.note.value!.text, contains('jeszcze nie potwierdził'));
      home.confirm();
      await until(() => s.note.value!.kind == SyncKind.confirmed, 'odpowiedź');
    });
  });

  group('równoczesna edycja', () {
    test('zmiana z telefonu zatrzymuje pierwszy zapis, drugi ją świadomie zastępuje', () async {
      final (home, s) = await _open(DemoHub.ok);
      final a = (await s.load()).items.first, path = 'homes/dom/automations/${a.id}';
      final other = a.copyWith(name: 'Z telefonu').toJson(updatedAt: 2000);
      home.store.set(path, other);
      await expectLater(
        s.save(a.copyWith(name: 'Ze strony')),
        throwsA(isA<ThermostatException>().having((e) => e.message, 'treść', contains('w innym miejscu'))),
      );
      expect(home.store.get(path), other);
      await s.save(a.copyWith(name: 'Ze strony'));
      expect((home.store.get(path)! as Map)['name'], 'Ze strony');
      // Dalsza edycja własnej wersji nie ostrzega.
      await s.save(a.copyWith(name: 'Ze strony 2'));
      expect((home.store.get(path)! as Map)['name'], 'Ze strony 2');
      // Odczytana na nowo cudza wersja też nie.
      home.store.set(path, other);
      final fresh = (await s.load()).items.firstWhere((x) => x.id == a.id);
      await s.save(fresh.copyWith(name: 'Po odświeżeniu'));
      expect((home.store.get(path)! as Map)['name'], 'Po odświeżeniu');
    });

    test('usunięta w telefonie nie wraca po cichu', () async {
      final (home, s) = await _open(DemoHub.ok);
      final a = (await s.load()).items.first;
      home.store.set('homes/dom/automations/${a.id}', null);
      await expectLater(s.save(a), throwsA(isA<ThermostatException>()));
      expect(home.store.get('homes/dom/automations/${a.id}'), isNull);
    });

    test('spóźniony zegar komputera: zapis i tak jest nowszy', () async {
      final (home, s) = await _open(DemoHub.ok);
      final a = (await s.load()).items.first, path = 'homes/dom/automations/${a.id}';
      home.store.set(path, a.toJson(updatedAt: 9000000000000));
      final fresh = (await s.load()).items.firstWhere((x) => x.id == a.id);
      await s.save(fresh);
      expect((home.store.get(path)! as Map)['updatedAt'], 9000000000001);
    });
  });

  group('ekrany', () {
    Future<_Account> open(
      WidgetTester t, {
      DemoHub hub = DemoHub.ok,
      bool signedIn = true,
      String? homeId,
      String? section = 'automations',
    }) async {
      t.view
        ..physicalSize = const Size(1200, 900)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      if (homeId != null) await SharedPreferencesAsync().setString('currentHome_${DemoHome.owner}', homeId);
      final account = _Account(
        DemoHome(hub: hub, answer: _ms),
        signedIn: signedIn,
      );
      await t.pumpWidget(HomeWebApp(account: account, service: _quick));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      final card = find.byKey(Key('webSection-$section'));
      if (card.evaluate().isNotEmpty) {
        await t.tap(card);
        for (var i = 0; i < 20; i++) {
          await t.pump(const Duration(milliseconds: 50));
        }
      }
      return account;
    }

    /// Zamyka połączenia z bazą (odświeżają się zegarem); kończy się to poza sztucznym czasem testu.
    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pumpAndSettle();
    }

    testWidgets('bez konfiguracji i bez zalogowania', (t) async {
      await t.pumpWidget(const HomeWebApp(account: null));
      expect(find.textContaining('bez konfiguracji Firebase'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await open(t, signedIn: false);
      expect(find.text('LOGOWANIE'), findsOneWidget);
    });

    testWidgets('lista: tylko puzle, bez dziennika, formularza i „Uruchom teraz”', (t) async {
      await open(t);
      expect(find.widgetWithText(AppBar, 'Automatyzacje'), findsOneWidget);
      expect(find.text('Hub jest online'), findsOneWidget);
      expect(find.byKey(const Key('webOldHub')), findsNothing);
      expect(find.byTooltip('Dziennik'), findsNothing);
      await t.tap(
        find.descendant(
          of: find.byKey(const Key('automation-hol-po-zmroku')),
          matching: find.byType(PopupMenuButton<String>),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Usuń'), findsOneWidget);
      expect(find.text('Uruchom teraz'), findsNothing);
      expect(find.text('Edytuj w formularzu'), findsNothing);
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      await t.tap(find.text('Światło w holu po zmroku'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('block-trial')), findsOneWidget);
      await close(t);
    });

    testWidgets('starszy hub i hub offline', (t) async {
      await open(t, hub: DemoHub.old);
      expect(find.byKey(const Key('webOldHub')), findsOneWidget);
      await close(t);
      await open(t, hub: DemoHub.offline);
      expect(find.text('Hub jest offline'), findsOneWidget);
      await close(t);
    });

    testWidgets('hub potwierdza: przy regule widać, czego nie wykonuje', (t) async {
      final account = await open(t, hub: DemoHub.confirms);
      expect(find.byKey(const Key('ack-hol-po-zmroku')), findsNothing);
      account.home.store.set('homes/dom/automations/hol-po-zmroku/name', 'Zła');
      account.home.confirm();
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('Hub nie wykonuje tej reguły: warunek 1: brakuje'), findsOneWidget);
      await close(t);
    });

    testWidgets('dom bez huba i cudzy dom', (t) async {
      await open(t, homeId: 'domek');
      expect(find.textContaining('nie ma huba'), findsOneWidget);
      await t.tap(find.byKey(const Key('webAccount')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('webHome-rodzice')));
      await t.pumpAndSettle();
      expect(find.textContaining('domu „U rodziców” przez internet zmienia tylko jego właściciel'), findsOneWidget);
    });

    testWidgets('wylogowanie pyta o szkice i czyści pamięć przeglądarki', (t) async {
      await open(t);
      final prefs = SharedPreferencesAsync();
      await prefs.setString('inna_aplikacja', 'zostaje');
      await prefs.setString('currentHome_${DemoHome.owner}', 'dom');
      await RuleDrafts('dom').put('hol-po-zmroku', {'name': 'x'});
      const aside = [
        {
          'then': [
            {'delay': 5},
          ],
        },
      ];
      await RuleDrafts('dom').putAside('hol-po-zmroku', aside);
      await RuleDrafts('dom').putAside('taras', aside);
      Future<void> signOut() async {
        await t.tap(find.byKey(const Key('webAccount')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('webSignOut')));
        await t.pumpAndSettle();
      }

      await signOut();
      expect(find.textContaining('(automatyki: 2)'), findsOneWidget);
      await t.tap(find.text('Anuluj'));
      await t.pumpAndSettle();
      expect(await RuleDrafts('dom').load(), hasLength(1));

      await signOut();
      await t.tap(find.byKey(const Key('webSignOutAnyway')));
      await t.pumpAndSettle();
      expect(find.text('LOGOWANIE'), findsOneWidget);
      expect(await prefs.getKeys(), {'inna_aplikacja'});
      await close(t);
    });
  });
}
