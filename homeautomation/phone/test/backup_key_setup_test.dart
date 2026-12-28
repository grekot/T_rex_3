// Zakładanie klucza kopii huba: przerwanie po każdym kroku, zanik sieci, ostrzeżenia, ekrany. Klucze i dom zmyślone.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/data/backup_key.dart';
import 'package:homeautomation/data/backup_key_setup.dart';
import 'package:homeautomation/data/errors.dart';
import 'package:homeautomation/data/hub_replace.dart';
import 'package:homeautomation/data/local_api.dart';
import 'package:homeautomation/ui/backup_key_screen.dart';
import 'package:homeautomation/ui/secret_view.dart';

import '../tool/web_demo/demo_backup_hub.dart';
import 'support/memory_cloud_store.dart';

const _hub = 'hub-demo01';

class _World {
  final store = MemoryCloudStore();
  final keys = MemoryBackupKeyStore();
  late final hub = DemoBackupHub(store);

  Future<_World> start() async {
    store.set('homes/h1/deviceIndex', {
      _hub: {'type': 'hub'},
    });
    await hub.sync();
    return this;
  }

  BackupKeySetup setup({BackupKeyStore? keys, bool home = true, int ms = 40, LocalApi? api}) => BackupKeySetup(
    store: store,
    homeId: 'h1',
    hubId: _hub,
    keys: keys ?? this.keys,
    api: home ? api ?? hub.api : null,
    poll: const Duration(milliseconds: 1),
    patience: Duration(milliseconds: ms),
  );

  Map<Object?, Object?> get node => store.get(hub.node)! as Map;
  Future<BackupSafety> safety() async => (await setup().status()).safety;

  /// Czy właściciel odczyta kopię tym, co na pewno ma: jawną albo potwierdzonym kluczem.
  Future<bool> recoverable() async {
    final b = HubBackup.fromJson(_hub, node);
    if (b == null) return false;
    if (!b.locked) return b.devices.isNotEmpty;
    final ring = await keys.read('h1');
    for (final kid in b.boxes.keys) {
      final k = await ring.key(kid);
      if (k != null && ((await b.unlock(k))?.devices.isNotEmpty ?? false)) return true;
    }
    return false;
  }
}

void main() {
  test('pierwszy klucz: jawna kopia znika dopiero po potwierdzeniu, hasła nie zostają w chmurze', () async {
    final w = await _World().start();
    expect(await w.safety(), BackupSafety.plain);
    final k = await BackupKey.random(), s = w.setup(ms: 2000);
    await s.propose(k);
    expect((w.node.containsKey('data'), await w.safety()), (true, BackupSafety.unfinished));
    final steps = <String>[];
    expect(await s.finish(k, onStep: steps.add), isTrue);
    expect(steps.length, 3);
    expect(w.node.keys, unorderedEquals(['ts', 'fw', 'enc']));
    expect(jsonEncode(w.node), isNot(contains('zmyslone')));
    expect((await w.safety(), await w.recoverable()), (BackupSafety.sealed, true));
  });

  // Kroki: 1 telefon ma klucz, 2 hub go przyjął, 3 kopia obok dotychczasowej, 4 hub potwierdził, zapis jeszcze trwa
  for (final change in [false, true]) {
    for (var stop = 1; stop <= 4; stop++) {
      test(
        '${change ? 'zmiana klucza' : 'pierwszy klucz'}: przerwane po kroku $stop, kopia zostaje, da się dokończyć',
        () async {
          final w = await _World().start();
          if (change) {
            final old = await BackupKey.random(), s = w.setup(ms: 2000);
            await s.propose(old);
            await s.finish(old);
          }
          final k = await BackupKey.random();
          switch (stop) {
            case 1:
              w.hub.reachable = false; // Telefon stracił dom, zanim podał klucz
              await expectLater(w.setup().propose(k), throwsA(isA<ThermostatException>()));
            case 2:
              w.hub.online = false; // Hub bez internetu: „next” nie powstanie
              await w.setup().propose(k);
              await expectLater(
                w.setup().finish(k),
                throwsA(isA<ThermostatException>().having((e) => e.message, 'm', contains('internet'))),
              );
            case 3:
              await w.setup().propose(k);
              w.hub.onCall = (m, p) {
                if (p.endsWith('confirm')) w.hub.reachable = false;
              };
              await expectLater(w.setup().finish(k), throwsA(isA<ThermostatException>()));
            case 4:
              await w.setup().propose(k);
              w.hub.onCall = (m, p) {
                if (p.endsWith('confirm')) w.hub.online = false;
              };
              expect(await w.setup().finish(k), isFalse, reason: 'hub potwierdził, w chmurze jeszcze poprzednia');
          }
          expect(await w.recoverable(), isTrue);
          w.hub
            ..reachable = true
            ..online = true
            ..onCall = null
            ..devices = [...w.hub.devices, 'nowe-3']; // W przerwie doszło urządzenie
          await w.hub.sync();
          expect(await w.recoverable(), isTrue);
          final next = await (await w.keys.read('h1')).key((await w.keys.read('h1')).nextOf(_hub) ?? k.kid);
          expect(next?.kid, k.kid, reason: 'klucz jest w telefonie, kartka zostaje ważna');
          final s = w.setup(ms: 2000);
          await s.propose(k);
          expect(await s.finish(k), isTrue);
          expect((await w.safety(), await w.recoverable()), (BackupSafety.sealed, true));
          expect((w.node['enc']! as Map)['kid'], k.kid);
        },
      );
    }
  }

  test('telefon zamknięty tuż po potwierdzeniu: stan sam się wyrównuje', () async {
    final w = await _World().start();
    final k = await BackupKey.random(), s = w.setup(ms: 2000);
    await s.propose(k);
    final ring = await w.keys.read('h1');
    await s.finish(k);
    await w.keys.write('h1', ring);
    expect(await w.safety(), BackupSafety.sealed);
    expect((await w.keys.read('h1')).kidOf(_hub), k.kid);
  });

  test('rezygnacja: hub i telefon zapominają nowy klucz, dotychczasowy działa', () async {
    final w = await _World().start();
    final a = await BackupKey.random(), b = await BackupKey.random(), s = w.setup(ms: 2000);
    await s.propose(a);
    await s.finish(a);
    await s.propose(b);
    expect(await w.safety(), BackupSafety.unfinished);
    w.hub.reachable = false;
    await expectLater(s.cancel(), throwsA(anything));
    expect((await w.keys.read('h1')).nextOf(_hub), b.kid, reason: 'hub jeszcze o nim pamięta');
    w.hub.reachable = true;
    await s.cancel();
    expect((w.hub.pending, await w.safety()), (null, BackupSafety.sealed));
    expect(await (await w.keys.read('h1')).key(b.kid), isNull);
  });

  test('ostrzeżenia: podstawiony klucz i znów jawna kopia po cofnięciu huba', () async {
    final w = await _World().start();
    final mine = await BackupKey.random(), other = await BackupKey.random(), s = w.setup(ms: 2000);
    await s.propose(mine);
    await s.finish(mine);
    await w.hub.flash(withKeys: false);
    expect((w.node.containsKey('data'), await w.safety()), (true, BackupSafety.plainAgain));
    await expectLater(
      s.propose(mine),
      throwsA(isA<ThermostatException>().having((e) => e.message, 'm', contains('0.3.68'))),
    );
    await s.keys.write('h1', (await s.keys.read('h1'))..cancel(_hub));
    await w.hub.flash(withKeys: true);
    expect(await w.safety(), BackupSafety.sealed, reason: 'klucz został w hubie');
    w.hub.active = other.publicHex;
    await w.hub.sync();
    expect(await w.safety(), BackupSafety.foreign);
    await expectLater(s.remember(await BackupKey.random()), throwsA(isA<RecoveryCodeException>()));
    expect(await w.safety(), BackupSafety.foreign);
    await s.remember(other); // Zmieniono na drugim telefonie właściciela
    expect(await w.safety(), BackupSafety.sealed);
  });

  test('strona i nowy telefon: widzą, że zaszyfrowana, ale nic nie zapamiętują i nie ustawiają', () async {
    final w = await _World().start();
    final k = await BackupKey.random(), s = w.setup(ms: 2000);
    await s.propose(k);
    await s.finish(k);
    final web = w.setup(keys: const NoBackupKeyStore(), home: false);
    expect((await web.status()).safety, BackupSafety.sealedElsewhere);
    await expectLater(web.propose(k), throwsA(isA<ThermostatException>()));
    await web.remember(k);
    expect((await web.status()).safety, BackupSafety.sealedElsewhere);
  });

  test('hub bez urządzeń i kopia bez wszystkich urządzeń: bez potwierdzenia', () async {
    final w = await _World().start();
    final k = await BackupKey.random(), s = w.setup();
    await s.propose(k);
    w.hub.online = false;
    w.hub.devices = [...w.hub.devices, 'nowe-3'];
    await expectLater(
      s.finish(k),
      throwsA(isA<ThermostatException>().having((e) => e.message, 'm', contains('wszystkich'))),
    );
    w.hub.devices = const [];
    w.hub.pending = null;
    await expectLater(
      s.finish(k),
      throwsA(isA<ThermostatException>().having((e) => e.message, 'm', contains('urządzeń'))),
    );
    expect(w.node.containsKey('data'), isTrue);
  });

  test('jawne kopie dawnych hubów: tylko spoza domu, zaszyfrowane i wybrane inaczej zostają', () async {
    final w = await _World().start();
    void old(String id, Map<String, Object?> v) => w.store.set('homes/h1/hubBackups/$id', {'ts': 1796000000000, ...v});
    old('hub-stary1', {
      'data': {
        'hub': 'hub-stary1',
        'config': {'name': 'Piwnica'},
      },
    });
    old('hub-stary2', {
      'data': {'hub': 'hub-stary2'},
    });
    old('hub-tajny', {
      'enc': {'v': 2, 'kid': 'x', 'box': 'y'},
    });
    old('hub-drugi', {
      'data': {'hub': 'hub-drugi'},
    });
    w.store.set('homes/h1/deviceIndex/hub-drugi', {'type': 'hub'});
    final s = w.setup();
    final list = await s.oldPlain();
    expect([for (final o in list) (o.hubId, o.name)], [('hub-stary1', 'Piwnica'), ('hub-stary2', null)]);
    await s.deletePlain(['hub-stary1', 'hub-drugi', 'hub-tajny', _hub]);
    expect(
      await w.store.childKeys('homes/h1/hubBackups'),
      unorderedEquals([_hub, 'hub-stary2', 'hub-tajny', 'hub-drugi']),
    );
  });

  // ------------------------------------------------------------ ekrany
  Future<void> show(WidgetTester t, Widget w) async {
    t.view.physicalSize = const Size(900, 2400);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SecretView.channel, (_) async => null);
    await t.pumpWidget(MaterialApp(home: w));
  }

  /// Kryptografia i udawana sieć liczą się poza zegarem testu.
  Future<void> until(WidgetTester t, Finder f) async {
    for (var i = 0; i < 400 && f.evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(f, findsOneWidget);
  }

  String codeOnScreen(WidgetTester t) => t.widget<RecoveryCodeText>(find.byType(RecoveryCodeText)).code;

  testWidgets('ekran: kod, przepisanie z pomyłką i bez, zaszyfrowana kopia; kod nie zostaje w polu', (t) async {
    final w = (await t.runAsync(() => _World().start()))!;
    await show(t, BackupKeyScreen(setup: w.setup(ms: 4000)));
    await until(t, find.byKey(const Key('backupState-plain')));
    await t.tap(find.byKey(const Key('backupKeyNew')));
    await t.pump();
    await until(t, find.byType(RecoveryCodeText));
    final code = codeOnScreen(t);
    expect(find.byType(SelectableText), findsNothing);
    expect(w.hub.pending, isNull, reason: 'do przepisania kodu nic się nie zmienia');
    expect((await w.keys.read('h1')).isEmpty, isTrue);
    await t.tap(find.byKey(const Key('backupKeyWritten')));
    await t.pump();
    final field = find.byKey(const Key('recoveryCode'));
    await until(t, field);
    await t.enterText(field, code.replaceRange(0, 1, code[0] == '2' ? '3' : '2'));
    await t.tap(find.byKey(const Key('recoveryCodeOk')));
    await until(t, find.textContaining('literówka'));
    expect(w.hub.pending, isNull);
    await t.enterText(field, code.toLowerCase());
    await t.tap(find.byKey(const Key('recoveryCodeOk')));
    await until(t, find.byKey(const Key('backupKeyDone')));
    expect(find.textContaining(code.substring(0, 9)), findsNothing);
    expect(w.node.containsKey('data'), isFalse);
    await t.tap(find.byKey(const Key('backupKeyClose')));
    await t.pump();
    await until(t, find.byKey(const Key('backupState-sealed')));
    await t.pumpAndSettle();
    // „Pokaż kod” daje ten sam kod, a sprawdzenie go przyjmuje
    await t.tap(find.byKey(const Key('backupKeyShow')));
    await t.pumpAndSettle();
    await until(t, find.byType(RecoveryCodeText));
    expect(codeOnScreen(t), code);
    await t.pageBack();
    await t.pumpAndSettle();
    await until(t, find.byKey(const Key('backupKeyCheck')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('backupKeyCheck')));
    await t.pumpAndSettle();
    await until(t, field);
    await t.enterText(field, code);
    await t.tap(find.byKey(const Key('recoveryCodeOk')));
    await until(t, find.byKey(const Key('recoveryCodeGood')));
  });

  testWidgets('ekran: przerwane zakładanie mówi, że kopia została, i da się dokończyć bez nowego kodu', (t) async {
    final w = (await t.runAsync(() => _World().start()))!;
    final k = (await t.runAsync(BackupKey.random))!;
    w.hub.online = false;
    await t.runAsync(() => w.setup().propose(k));
    await show(t, BackupKeyScreen(setup: w.setup(ms: 60)));
    await until(t, find.byKey(const Key('backupState-unfinished')));
    await t.tap(find.byKey(const Key('backupKeyResume')));
    await t.pump();
    await until(t, find.byKey(const Key('backupKeySetupError')));
    expect(find.textContaining('nienaruszona'), findsOneWidget);
    expect(find.byType(RecoveryCodeText), findsNothing);
    w.hub.online = true;
    await t.tap(find.byKey(const Key('backupKeyRetry')));
    await until(t, find.byKey(const Key('backupKeyDone')));
  });

  testWidgets('ekran: ostrzeżenia na czerwono, usuwanie dawnych kopii dopiero po osobnym potwierdzeniu', (t) async {
    final w = (await t.runAsync(() => _World().start()))!;
    w.store.set('homes/h1/hubBackups/hub-stary1', {
      'ts': 1796000000000,
      'data': {'hub': 'hub-stary1'},
    });
    final k = (await t.runAsync(BackupKey.random))!;
    await t.runAsync(() async => w.keys.write('h1', BackupKeyRing()..confirm(_hub, k)));
    await show(t, BackupKeyScreen(setup: w.setup()));
    await until(t, find.byKey(const Key('backupState-plainAgain')));
    expect(find.byKey(const Key('backupKeyAgain')), findsOneWidget);
    await t.tap(find.byKey(const Key('backupOld')));
    await t.pumpAndSettle();
    final button = find.byKey(const Key('backupOldDelete'));
    expect(t.widget<FilledButton>(button).onPressed, isNull, reason: 'nic nie jest zaznaczone z góry');
    await t.tap(find.byKey(const Key('backupOld-hub-stary1')));
    await t.pump();
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.textContaining('nie da się cofnąć'), findsOneWidget);
    await t.tap(find.text('Anuluj'));
    await t.pumpAndSettle();
    expect(w.store.get('homes/h1/hubBackups/hub-stary1'), isNotNull);
    await t.tap(button);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('backupOldOk')));
    await t.pumpAndSettle();
    expect(w.store.get('homes/h1/hubBackups/hub-stary1'), isNull);
  });

  testWidgets('Android: kod dopiero po założeniu blokady zrzutów; zdjęta po wyjściu; bez blokady bez kodu', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final calls = <Object?>[];
      var works = true;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SecretView.channel, (c) async {
        if (!works) throw Exception('nie');
        calls.add(c.arguments);
        return null;
      });
      Widget app(Widget child) => MaterialApp(home: Scaffold(body: child));
      await t.pumpWidget(app(SecretView(builder: (_) => const RecoveryCodeText('AAAA-BBBB'))));
      expect(find.text('AAAA'), findsNothing);
      await t.pump();
      expect(calls, [true]);
      expect(find.text('AAAA'), findsOneWidget);
      await t.pumpWidget(app(const SizedBox()));
      expect(calls, [true, false]);
      works = false;
      await t.pumpWidget(app(SecretView(builder: (_) => const RecoveryCodeText('AAAA-BBBB'))));
      await t.pump();
      expect(find.text('AAAA'), findsNothing);
      expect(find.textContaining('zrzutów'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
