// Potwierdzenia reguł z huba: odczyt wg wspólnych przykładów (docs/automatyzacje-potwierdzenia.json w repo huba), zdania,
// spóźniona odpowiedź i telefon poza domem.
// ignore_for_file: depend_on_referenced_packages (pamięć telefonu w testach)

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/blocks/block_automation.dart';
import 'package:homeautomation/controllers/device_controller.dart';
import 'package:homeautomation/controllers/device_hub.dart';
import 'package:homeautomation/data/automation_store.dart';
import 'package:homeautomation/data/cloud_store.dart';
import 'package:homeautomation/data/connection_manager.dart';
import 'package:homeautomation/data/dashboard_store.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/pairing.dart';
import 'package:homeautomation/data/room_store.dart';
import 'package:homeautomation/data/rule_acks.dart';
import 'package:homeautomation/data/scene_store.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/home.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/room.dart';
import 'package:homeautomation/models/rule_status.dart';
import 'package:homeautomation/models/scene.dart';
import 'package:homeautomation/provisioning/ble_transport.dart';
import 'package:homeautomation/provisioning/provisioner.dart';
import 'package:homeautomation/services.dart';
import 'package:homeautomation/ui/automations_screen.dart';
import 'package:homeautomation/ui/widget_editor.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../tool/web_demo/demo_home.dart';
import 'support/memory_cloud_store.dart';
import 'support/until.dart';

const _notes = {'at': 200, 'runs': 200};

/// Część „odczyt” wspólnych przykładów: nazwa, `updatedAt`, wpis, wynik.
const _read = <(String, int?, Object?, RuleAck)>[
  ('przyjęta i wykonywana', 200, 200, RuleAck.runs),
  (
    'działa z uwagami',
    200,
    {
      ..._notes,
      'warnings': ['then[1] unknown'],
    },
    RuleAck.runs,
  ),
  (
    'działa bez jednego wyzwalacza',
    200,
    {
      ..._notes,
      'problems': ['when[1] time'],
    },
    RuleAck.runs,
  ),
  ('dokument bez updatedAt', null, 0, RuleAck.runs),
  (
    'przyjęta, niewykonywana',
    200,
    {
      'at': 200,
      'problems': ['if[0] point'],
    },
    RuleAck.problem,
  ),
  ('nieprzyjęta, działa poprzednia', 200, {'at': 200, 'runs': 100, 'error': 'too_large'}, RuleAck.rejected),
  ('nieprzyjęta, hub jej nie ma', 200, {'at': 200, 'error': 'limit'}, RuleAck.rejected),
  ('hub ma starszą wersję', 200, 100, RuleAck.waiting),
  ('powód dotyczy starszej wersji', 200, {'at': 100, 'error': 'json'}, RuleAck.waiting),
  ('hub jeszcze jej nie pobrał', 200, null, RuleAck.waiting),
  ('hub ma nowszą', 200, 300, RuleAck.hubNewer),
];

RuleStatus _status(Object? entry, {int? at = 200, bool deleted = false, bool scene = false}) => HubRuleStatus({
  'fw': '1',
  scene ? 'scenes' : 'automations': {'r': ?entry},
}, '1').of('r', updatedAt: at, deleted: deleted, scene: scene);

class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredThermostat>> watch() => const Stream.empty();
}

void main() {
  group('odczyt', () {
    for (final (name, at, entry, want) in _read) {
      test(name, () {
        expect(_status(entry, at: at).ack, want);
        expect(_status(entry, at: at, scene: true).ack, want, reason: 'sceny tak samo');
      });
    }

    test('czy działa poprzednia wersja', () {
      expect(_status({'at': 200, 'runs': 100, 'error': 'too_large'}).previousRuns, isTrue);
      expect(_status({'at': 200, 'error': 'limit'}).previousRuns, isFalse);
    });

    test('usunięcie: potwierdza je dopiero brak wpisu', () {
      expect(_status(null, deleted: true).ack, RuleAck.removed);
      expect(_status(200, deleted: true).ack, RuleAck.waiting);
      expect(_status({'at': 200, 'error': 'limit'}, deleted: true).ack, RuleAck.waiting);
    });

    test('zapis po innej wersji firmware i hub bez potwierdzeń', () {
      const rules = {
        'fw': '0.3.63',
        'automations': {'r': 200},
      };
      expect(HubRuleStatus(rules, '0.3.62').of('r', updatedAt: 200).ack, RuleAck.unsupported);
      expect(HubRuleStatus(null, '0.3.62').of('r', updatedAt: 200).ack, RuleAck.unsupported);
      expect(HubRuleStatus(rules, null).supported, isFalse);
      expect(HubRuleStatus(const {'fw': '0.3.63'}, '0.3.63').of('r', updatedAt: 200).ack, RuleAck.waiting);
    });
  });

  group('zdania', () {
    test('konkretny powód i miejsce', () {
      expect(_status(200).text(), 'Hub przyjął.');
      expect(
        _status({
          'at': 200,
          'runs': 200,
          'warnings': ['then[1] unknown'],
        }).text(),
        'Hub przyjął, ale: krok 2: hub nie zna tego bloku i go pomija.',
      );
      expect(
        _status({
          'at': 200,
          'problems': ['if[0].any[1] point'],
        }).text(),
        'Hub nie wykonuje tej reguły: warunek 1, warunek 2: brakuje urządzenia albo pomiaru.',
      );
      expect(
        _status({'at': 200, 'runs': 100, 'error': 'too_large'}).text(),
        'Hub nie przyjął tej wersji: jest za duża. Działa poprzednia.',
      );
      expect(_status({'at': 200, 'error': 'limit'}).text(scene: true), contains('50 scen. Tej sceny nie wykonuje.'));
      expect(
        hubRemarkText('actions[0].then[0].do[1] unknown'),
        startsWith('krok 1, w środku krok 1, w środku krok 2:'),
      );
      expect(hubRemarkText('then[0] cos nowego'), 'krok 1: cos nowego', reason: 'nieznany kod zostaje');
      expect(hubRemarkText('brak akcji'), 'brakuje kroków');
    });

    test('`more` bez uwag: limit tekstów huba się wyczerpał', () {
      expect(_status({'at': 200, 'runs': 200, 'more': true}).text(), 'Hub przyjął, ale są uwagi.');
      expect(_status({'at': 200, 'more': true}).text(), 'Hub nie wykonuje tej reguły.');
      expect(
        _status({
          'at': 200,
          'problems': ['mode'],
          'more': true,
        }).text(),
        endsWith('; są też inne uwagi.'),
      );
    });
  });

  group('ostatni zapis', () {
    const path = 'homes/dom/devices/hub';
    // Zegar stoi; czas mija tylko tam, gdzie test go przesunie.
    var now = DateTime(2026);
    (MemoryCloudStore, RuleAcks) open() {
      final db = MemoryCloudStore();
      db.set('$path/info/fw', '1');
      db.set('$path/rules', {'fw': '1'});
      final acks = RuleAcks(store: db, homeId: 'dom', hubId: 'hub', clock: () => now)..addListener(() {});
      addTearDown(acks.dispose);
      return (db, acks);
    }

    test('czeka, mówi, że jeszcze nie potwierdził, a potem przyjmuje spóźnioną odpowiedź', () async {
      final (db, acks) = open();
      await until(() => acks.status.supported, 'gałąź z huba');
      expect(acks.note(), isNull, reason: 'nic nie zapisano');
      acks.track('a', (name: 'A', at: 5, deleted: false));
      expect(acks.note()!.kind, SyncKind.waiting);
      expect(acks.note(live: false)!.kind, SyncKind.offline);
      now = now.add(acks.settleTime);
      expect(acks.note()!.kind, SyncKind.unconfirmed);
      expect(acks.note()!.text, contains('jeszcze nie potwierdził'));
      db.set('$path/rules/automations', {'a': 5});
      await until(() => acks.note()!.kind == SyncKind.confirmed, 'odpowiedź');
    });

    testWidgets('po czasie ekran sam się odświeża', (t) async {
      final db = MemoryCloudStore();
      final acks = RuleAcks(store: db, homeId: 'dom', hubId: 'hub', clock: t.binding.clock.now);
      var seen = 0;
      acks
        ..addListener(() => seen++)
        ..track('a', (name: 'A', at: 5, deleted: false));
      await t.pump(acks.settleTime - const Duration(seconds: 1));
      final before = seen;
      await t.pump(const Duration(seconds: 1));
      expect(seen, before + 1);
      acks.dispose();
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
    });

    testWidgets('licznik obudzony ułamek milisekundy za wcześnie sprawdza jeszcze raz', (t) async {
      final db = MemoryCloudStore();
      var early = Duration.zero;
      final acks = RuleAcks(
        store: db,
        homeId: 'dom',
        hubId: 'hub',
        // Spóźnia się tylko przy pierwszym odczycie: czas kończy się tuż po nim.
        clock: () {
          final now = t.binding.clock.now().subtract(early);
          early = Duration.zero;
          return now;
        },
      );
      var seen = 0;
      acks
        ..addListener(() => seen++)
        ..track('a', (name: 'A', at: 5, deleted: false));
      await t.pump(acks.settleTime - const Duration(seconds: 1));
      final before = seen;
      early = const Duration(microseconds: 400);
      await t.pump(const Duration(seconds: 1));
      expect(seen, before, reason: 'czas jeszcze nie minął');
      await t.pump(const Duration(milliseconds: 2));
      expect(seen, before + 1);
      acks.dispose();
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
    });

    test('kilka stosów naraz: zły wygrywa, a nazwa mówi, który', () async {
      final (db, acks) = open();
      await until(() => acks.status.supported, 'gałąź z huba');
      acks
        ..track('a', (name: 'A', at: 5, deleted: false))
        ..track('b', (name: 'B', at: 6, deleted: false));
      db.set('$path/rules/automations', {
        'a': 5,
        'b': {'at': 6, 'error': 'json'},
      });
      await until(() => acks.note()!.kind == SyncKind.rejected, 'odpowiedź');
      expect(acks.note()!.text, startsWith('„B”: Hub nie przyjął'));
      // Stosy zapisują się po kolei, więc świeży powód nie znika przy następnym; dawny już tak.
      acks.track('c', (name: 'C', at: 7, deleted: false));
      expect(acks.note()!.text, contains('„B”'));
      now = now.add(acks.settleTime);
      acks.track('d', (name: 'D', at: 8, deleted: false));
      expect(acks.note()!.kind, SyncKind.waiting);
    });

    test('zapis kończy się po zamknięciu ekranu', () {
      final acks = RuleAcks(store: MemoryCloudStore(), homeId: 'dom', hubId: 'hub')..dispose();
      acks.track('a', (name: 'A', at: 5, deleted: false));
      expect(acks.note(), isNull);
    });

    test('usunięcie i nowsza wersja w hubie', () async {
      final (db, acks) = open();
      db.set('$path/rules/automations', {'a': 5});
      await until(() => acks.status.supported, 'gałąź z huba');
      acks.track('a', (name: 'A', at: null, deleted: true));
      expect(acks.note()!.kind, SyncKind.waiting);
      db.set('$path/rules', {'fw': '1'});
      await until(() => acks.note()!.kind == SyncKind.confirmed, 'usunięcie');
      expect(acks.note()!.text, startsWith('Usunięte'));
      db.set('$path/rules/automations', {'b': 9});
      acks.track('b', (name: 'B', at: 8, deleted: false));
      await until(() => acks.note()!.kind == SyncKind.replaced, 'nowsza');
    });

    test('hub cofnięty do starszej wersji: bez potwierdzeń', () async {
      final (db, acks) = open();
      await until(() => acks.status.supported, 'gałąź z huba');
      acks.track('a', (name: 'A', at: 5, deleted: false));
      db.set('$path/info/fw', '0');
      await until(() => acks.note() == null, 'brak potwierdzeń');
      expect(acks.remark('a', 5), isNull);
    });
  });

  group('zapis przez chmurę', () {
    Future<(DemoHome, HubAutomations)> away(DemoHub kind) async {
      final home = DemoHome(hub: kind, answer: const Duration(milliseconds: 1));
      final cloud = DemoAccess(home)..homeId = 'dom';
      final hub = DeviceController<Json, Json>(
        device: const PairedDevice(id: 'hub-demo', name: 'Hub', type: DeviceType.hub),
        manager: ConnectionManager(store: MemoryDeviceStore(), discovery: _NoDiscovery(), cloud: cloud),
        codec: rawCodec,
      );
      addTearDown(hub.dispose);
      await hub.connect();
      final s = HubAutomations(hub: hub, store: cloud.store, homeId: 'dom');
      s.acks!.addListener(() {});
      addTearDown(s.acks!.dispose);
      return (home, s);
    }

    Automation rule(String name) => Automation(
      id: 'nowa',
      name: name,
      when: const [
        {'time': '07:00'},
      ],
      then: const [
        {'log': 'x'},
      ],
    );

    test('telefon poza domem: przyjęta, odrzucona z powodem, usunięta', () async {
      final (_, s) = await away(DemoHub.confirms);
      expect(s.isLocal, isFalse);
      await s.save(rule('Dobra'));
      await until(() => s.acks!.note()!.kind == SyncKind.confirmed, 'przyjęcie');
      await s.save(rule('Za duża'));
      await until(() => s.acks!.note()!.kind == SyncKind.rejected, 'odrzucenie');
      expect(s.acks!.note()!.text, contains('Działa poprzednia'));
      await s.remove('nowa', name: 'Za duża');
      await until(() => s.acks!.note()!.kind == SyncKind.confirmed, 'usunięcie');
    });

    test('starszy hub: żadnych potwierdzeń', () async {
      final (_, s) = await away(DemoHub.ok);
      await s.save(rule('Zła'));
      expect(s.acks!.status.supported, isFalse);
      expect(s.acks!.note(), isNull);
      expect(s.acks!.remark('nowa', 1), isNull);
    });
  });

  group('równoczesna edycja sceny', () {
    const path = 'homes/dom/scenes/s';
    Json doc(String name, int? at) => {'name': name, 'actions': <Object>[], 'updatedAt': ?at};
    (MemoryCloudStore, CloudSceneStore) open() {
      final db = MemoryCloudStore();
      final now = DateTime.fromMillisecondsSinceEpoch(5000);
      return (db, CloudSceneStore(db, cache: MemoryTextCache(), clock: () => now));
    }

    test('zapis zwraca wersję, o którą pytamy hub; późny zegar jej nie cofa', () async {
      final (db, store) = open();
      expect(await store.save('dom', const Scene(id: 's', name: 'S')), 5000);
      expect((db.get(path)! as Map)['updatedAt'], 5000);
      // Dalszy zapis bez odczytu: to moja wersja, a zegar stoi.
      expect(await store.save('dom', const Scene(id: 's', name: 'S2')), 5001);
      db.set(path, doc('Z huba', 9000));
      expect(await store.save('dom', Scene.fromJson('s', doc('Moja', 9000))), 9001);
    });

    test('cudza zmiana: pierwszy zapis ostrzega, drugi zastępuje', () async {
      final (db, store) = open();
      final mine = Scene.fromJson('s', doc('Moja', 100));
      db.set(path, doc('Cudza', 200));
      await expectLater(
        store.save('dom', mine),
        throwsA(isA<RuleChangedException>().having((e) => e.message, 'treść', contains('„Moja” zmieniono'))),
      );
      expect((db.get(path)! as Map)['name'], 'Cudza');
      await store.save('dom', mine);
      expect((db.get(path)! as Map)['name'], 'Moja');
      // Kolejna cudza zmiana ostrzega od nowa.
      db.set(path, doc('Znowu cudza', 9000));
      await expectLater(store.save('dom', mine), throwsA(isA<RuleChangedException>()));
    });

    test('cudze usunięcie: nie wraca po cichu; własne nie ostrzega', () async {
      final (db, store) = open();
      final mine = Scene.fromJson('s', doc('Moja', 100));
      await expectLater(
        store.save('dom', mine),
        throwsA(isA<RuleChangedException>().having((e) => e.gone, 'usunięta', isTrue)),
      );
      expect(db.get(path), isNull);
      await store.save('dom', mine);
      expect((db.get(path)! as Map)['name'], 'Moja');
      await store.remove('dom', 's');
      await store.save('dom', mine);
      expect(db.get(path), isNotNull);
    });

    test('szkic pamięta wersję, z której powstał', () {
      final scene = AutomationDoc.scene(Automation(id: 's', name: 'S', updatedAt: 100));
      scene.name = 'Szkic';
      final draft = jsonDecode(jsonEncode(scene.toDraft())) as Json;
      final now = [Automation(id: 's', name: 'Cudza', updatedAt: 200)];
      expect(AutomationDoc.fromDraft(draft, now, scene: true).stacks.single.source.updatedAt, 100);
      expect(AutomationDoc.fromDraft(draft, now).toAutomations(newId: 'x').single.updatedAt, 100);
      // Szkice ze starszej aplikacji nie mają tego pola.
      ((draft['stacks'] as List).single as Map).remove('updatedAt');
      expect(AutomationDoc.fromDraft(draft, now, scene: true).stacks.single.source.updatedAt, 200);
    });
  });

  group('ekrany telefonu poza domem', () {
    setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

    late DeviceHub opened;
    Future<void> close(WidgetTester t) async {
      await t.pumpWidget(const SizedBox());
      opened.dispose();
      await _settle(t);
    }

    Future<DemoHome> open(WidgetTester t, DemoHub kind, Widget Function(DeviceHub hub) screen) async {
      t.view
        ..physicalSize = const Size(420, 900)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final home = DemoHome(hub: kind, answer: const Duration(milliseconds: 1));
      home.store.set('homes/dom/scenes/wieczor/actions', [
        {
          'device': 'node-hol',
          'set': {'lamp': true},
        },
      ]);
      final access = _Phone(home)..homeId = 'dom';
      final devices = MemoryDeviceStore();
      final manager = ConnectionManager(store: devices, discovery: _NoDiscovery(), cloud: access);
      final scenes = CloudSceneStore(access.store, cache: MemoryTextCache());
      final hub = opened = DeviceHub(
        store: devices,
        manager: manager,
        cloud: access,
        home: const Home(id: 'dom', name: 'Dom', ownerUid: DemoHome.owner),
        sceneStore: scenes,
      )..start();
      await t.pumpWidget(
        Services(
          store: devices,
          discovery: _NoDiscovery(),
          manager: manager,
          pairing: PairingService(store: devices),
          cloud: access,
          provisioning: _NoBle(),
          rooms: _MemRooms(),
          scenes: scenes,
          child: MaterialApp(
            home: ListenableBuilder(
              listenable: hub,
              builder: (_, _) => hub.hubs.isEmpty ? const SizedBox() : screen(hub),
            ),
          ),
        ),
      );
      await _settle(t);
      return home;
    }

    Widget rules(DeviceHub hub) => AutomationsScreen(hub: hub, controller: hub.hubs.first);

    testWidgets('automatyka: zdanie o zapisie i wiersz przy regule; starszy hub bez zmian', (t) async {
      for (final kind in [DemoHub.confirms, DemoHub.ok]) {
        final home = await open(t, kind, rules);
        await t.tap(find.text('Ciepło w salonie'));
        await _settle(t);
        await t.tap(find.byKey(const Key('blockMenu')));
        await _settle(t);
        await t.tap(find.text('Zmień nazwę'));
        await _settle(t);
        await t.enterText(find.byKey(const Key('blockName')), 'Zła');
        await t.tap(find.text('OK'));
        await _settle(t);
        await t.tap(find.byKey(const Key('blockSave')));
        await _settle(t);
        final confirms = kind == DemoHub.confirms;
        expect((home.store.get('homes/dom/automations/cieplo-w-salonie')! as Map)['name'], 'Zła');
        expect(find.byKey(const Key('syncNote-rejected')), confirms ? findsOneWidget : findsNothing);
        expect(find.byKey(const Key('ack-cieplo-w-salonie')), confirms ? findsOneWidget : findsNothing);
        await close(t);
      }
    });

    for (final form in [false, true]) {
      testWidgets('scena zmieniona gdzie indziej: ostrzeżenie w ${form ? 'formularzu' : 'puzlach'}', (t) async {
        final home = await open(t, DemoHub.ok, (hub) => ScenePickerScreen(hub: hub, pick: false));
        String name() => (home.store.get('homes/dom/scenes/wieczor')! as Map)['name'] as String;
        await t.tap(find.byKey(const Key('pickScene-wieczor')));
        await _settle(t);
        if (form) {
          await t.tap(find.byKey(const Key('blockMenu')));
          await _settle(t);
          await t.tap(find.text('Edytuj w formularzu'));
          await _settle(t);
        }
        home.store.set('homes/dom/scenes/wieczor/name', 'Cudza');
        home.store.set('homes/dom/scenes/wieczor/updatedAt', 77);
        await _settle(t);
        final save = find.byKey(Key(form ? 'sceneSave' : 'blockSave'));
        await t.tap(save);
        await _settle(t);
        expect(find.textContaining('zmieniono w międzyczasie w innym miejscu'), findsOneWidget);
        expect(name(), 'Cudza');
        expect(save, findsOneWidget, reason: 'edytor zostaje otwarty');
        await t.tap(save);
        await _settle(t);
        expect(name(), 'Wieczór');
        await close(t);
      });
    }

    testWidgets('scena: przyjęta, a potem powód odrzucenia', (t) async {
      final home = await open(t, DemoHub.confirms, (hub) => ScenePickerScreen(hub: hub, pick: false));
      Future<void> rename(String name) async {
        await t.tap(find.byKey(const Key('pickScene-wieczor')));
        await _settle(t);
        await t.tap(find.byKey(const Key('blockMenu')));
        await _settle(t);
        await t.tap(find.text('Zmień nazwę'));
        await _settle(t);
        await t.enterText(find.byKey(const Key('blockName')), name);
        await t.tap(find.text('OK'));
        await _settle(t);
        await t.tap(find.byKey(const Key('blockSave')));
        await _settle(t);
      }

      expect(find.byKey(const Key('ack-wieczor')), findsNothing);
      await rename('Wieczorek');
      expect(find.byKey(const Key('syncNote-confirmed')), findsOneWidget);
      await rename('Za duża');
      expect(find.byKey(const Key('syncNote-rejected')), findsOneWidget);
      expect(find.textContaining('Działa poprzednia'), findsNWidgets(2), reason: 'nad listą i przy scenie');
      expect((home.store.get('homes/dom/scenes/wieczor')! as Map)['name'], 'Za duża');
      await close(t);
    });
  });
}

/// Telefon właściciela: pełna baza, bez osłony strony.
class _Phone extends DemoAccess {
  _Phone(super.home);

  @override
  CloudStore get store => home.store;
}

class _NoBle extends ProvisioningBackend {
  @override
  bool get supported => false;
  @override
  Stream<List<ProvCandidate>> scan() => const Stream.empty();
  @override
  Future<ProvTransport> connect(ProvCandidate candidate) => throw UnimplementedError();
}

class _MemRooms extends RoomStore {
  @override
  Stream<List<Room>> watch() => Stream.value(const []);
  @override
  Future<void> save(Room room) async {}
  @override
  Future<void> remove(String roomId) async {}
}

/// Domknięcie nasłuchu bazy kończy się poza sztucznym czasem testu.
Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
    await t.pump(const Duration(milliseconds: 50));
  }
}
