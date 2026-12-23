// Dział „Sonoffy” na stronie: szyfrowanie zgodne z hubem, logowanie eWeLink, dodawanie, nazwy, usuwanie.
// Najważniejsze: samo otwarcie, dodanie, zmiana nazwy i usunięcie nie wysyłają żadnego przełączenia światła.
// ignore_for_file: depend_on_referenced_packages (pamięć przeglądarki w testach)

import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/data/errors.dart';
import 'package:homeautomation/data/ewelink_cloud.dart';
import 'package:homeautomation/web/hub_seal.dart';
import 'package:homeautomation/web/login_tab.dart';
import 'package:homeautomation/web/web_app.dart';
import 'package:homeautomation/web/web_sonoffs.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../tool/web_demo/demo_home.dart';
import '../../tool/web_demo/demo_sonoffs.dart';

const _appId = 'zmyslony-appid', _secret = 'zmyslony-sekret';
const _done = 'ewelink-1000demo03';

class _Tab implements LoginTab {
  _Tab({this.pageAddress});

  final pages = <Uri>[];
  final _replies = StreamController<EwelinkReply>.broadcast();

  @override
  String? expected;
  @override
  final String? pageAddress;
  bool blocked = false;

  Uri get last => pages.last;

  /// Adres, który przeglądarka pokazałaby po zalogowaniu.
  String back({String code = 'demo-kod', String? state}) => Uri.parse(last.queryParameters['redirectUrl']!)
      .replace(queryParameters: {'code': code, 'region': 'eu', 'state': state ?? last.queryParameters['state']!})
      .toString();

  void reply(String address) => _replies.add(EwelinkReply.parse(address)!);

  @override
  bool open(Uri page) {
    pages.add(page);
    return !blocked;
  }

  @override
  Stream<EwelinkReply> get replies => _replies.stream;
  @override
  void dispose() {}
}

class _Account implements WebAccount {
  _Account(this.home);

  final DemoHome home;
  final _users = StreamController<String?>()..add(DemoHome.owner);

  @override
  late final Stream<String?> user = _users.stream;
  @override
  CloudAccess access() => DemoAccess(home);
  @override
  Future<void> signOut() async => _users.add(null);
  @override
  Widget login() => const Scaffold(body: Text('LOGOWANIE'));
}

/// Zamknięcie nasłuchu po poleceniu kończy się w prawdziwej pętli zdarzeń, nie w sztucznym czasie testu.
Future<void> _step(WidgetTester t, [Duration time = const Duration(milliseconds: 50)]) async {
  await t.runAsync(() => Future<void>.delayed(Duration.zero));
  await t.pump(time);
}

Future<void> _pumps(WidgetTester t, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await _step(t);
  }
}

/// Szyfrowanie liczy się między klatkami, więc czekamy na wynik, nie na stały czas.
Future<void> _see(WidgetTester t, Finder what) async {
  for (var i = 0; i < 200 && what.evaluate().isEmpty; i++) {
    await _step(t);
  }
  expect(what, findsWidgets);
  await _pumps(t);
}

Finder _key(String k) => find.byKey(Key(k));

Future<void> _tap(WidgetTester t, String key) async {
  await t.ensureVisible(_key(key).first);
  await t.tap(_key(key).first);
  await _pumps(t);
}

/// Wymyślony dom z hubem 0.3.65, otwarty na liście Sonoffów.
Future<(DemoHome, DemoSonoffs, _Tab)> _open(
  WidgetTester t, {
  bool sonoffs = true,
  DemoHub hub = DemoHub.ok,
  _Tab? tab,
  Size size = const Size(1200, 1000),
}) async {
  t.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final home = DemoHome(hub: hub, answer: const Duration(milliseconds: 20), sonoffs: sonoffs);
  final login = tab ?? _Tab();
  await t.pumpWidget(HomeWebApp(account: _Account(home), loginTab: () => login));
  await _see(t, _key('webSection-sonoffs'));
  await _tap(t, 'webSection-sonoffs');
  await _pumps(t);
  return (home, home.sonoffs ?? DemoSonoffs(home), login);
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await t.pumpAndSettle();
}

Future<void> _enterApp(WidgetTester t, {bool remember = false}) async {
  await t.enterText(_key('ewelinkAppId'), _appId);
  await t.enterText(_key('ewelinkSecret'), ' $_secret ');
  if (remember) await _tap(t, 'ewelinkRemember');
  await _pumps(t, 2);
  await _tap(t, 'ewelinkNext');
}

/// Dane aplikacji, logowanie i wklejenie adresu z paska.
Future<void> _logIn(WidgetTester t, _Tab tab, {String code = 'demo-kod'}) async {
  await _enterApp(t);
  await _tap(t, 'ewelinkOpen');
  await t.enterText(_key('ewelinkPaste'), tab.back(code: code));
}

void main() {
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  group('szyfrowanie', () {
    List<int> hex(String s) => [for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];

    test('wektor z kontraktu huba', () async {
      final hub = HubKey.fromJson({'kid': '07a37cbc', 'pub': 'B6N8vBQgk8i3VdwbEOhstCY3StFqqFPtC9/AsrhtHHw='})!;
      final sealed = await sealForHub(
        hub,
        hubId: 'hub-0a1b2c',
        id: 'AbCdEfGhIjKlMnOp',
        ts: 1798000000,
        content: {
          'op': 'add',
          'devices': [
            {'deviceId': '1000abcdef', 'name': 'Lampa'},
          ],
        },
        keyPair: await X25519().newKeyPairFromSeed(
          hex('4142434445464748494a4b4c4d4e4f505152535455565758595a5b5c5d5e5f60'),
        ),
        iv: base64Decode('oKGio6Slpqeoqaqr'),
      );
      expect(sealed, {
        'v': 1,
        'kid': '07a37cbc',
        'id': 'AbCdEfGhIjKlMnOp',
        'ts': 1798000000,
        'epk': 'ZLEBsdC+WocEvQePmJUAH8A+jp+VIvGI3RKNmEbUhGY=',
        'iv': 'oKGio6Slpqeoqaqr',
        'ct':
            'm154pxUbKgd0JK+DV35xWaKUQrreGAwl6rY5tkGvDx9CycoL8M3rMMmEzFu+gPKgxAewuD34UeKa7OiwW8qdtHDEfOBaiOFAuYcmVOT/IaUN',
      });
    });

    test('klucz ze złym skrótem albo długością jest odrzucany, id poleceń się nie powtarzają', () {
      expect(HubKey.fromJson({'kid': '00000000', 'pub': 'B6N8vBQgk8i3VdwbEOhstCY3StFqqFPtC9/AsrhtHHw='}), isNull);
      expect(HubKey.fromJson({'kid': '07a37cbc', 'pub': 'B6N8vA=='}), isNull);
      expect(HubKey.fromJson({'kid': '07a37cbc', 'pub': '@@'}), isNull);
      final ids = {for (var i = 0; i < 50; i++) newSealId()};
      expect(ids, hasLength(50));
      expect(ids.every(RegExp(r'^[A-Za-z0-9_-]{16,32}$').hasMatch), isTrue);
    });
  });

  test('podpis logowania zgodny z hubem; dziwne odpowiedzi eWeLink odrzucone', () {
    SonoffLogin login({String code = 'kod-30s', String region = 'eu'}) => SonoffLogin.signed(
      appId: 'x',
      appSecret: 'sekret-aplikacji',
      code: code,
      region: region,
      redirectUrl: 'https://x.example/e',
    );
    expect(login().sign, 'xXsA/YEM1T0jSjJz8Hk6E9OgCGfNT5P1NNKK6Rfa1KY=');
    expect(() => login(region: 'zlo.example/'), throwsA(isA<ThermostatException>()));
    for (final code in ['a"b', r'a\b', 'a b', 'ż', '']) {
      expect(() => login(code: code), throwsA(isA<ThermostatException>()), reason: code);
    }
  });

  test('adres z paska: pełny, bez http i śmieci', () {
    final r = EwelinkReply.parse('http://127.0.0.1:8765/ewelink?code=abc&region=eu&state=xyz')!;
    expect((r.code, r.region, r.state), ('abc', 'eu', 'xyz'));
    expect(EwelinkReply.parse('127.0.0.1:8765/ewelink?code=abc&region=eu&state=xyz#/')!.state, 'xyz');
    expect(EwelinkReply.parse('https://example.com/?q=1'), isNull);
    expect(EwelinkReply.parse('cokolwiek'), isNull);
    expect(EwelinkReply.parse('http://x/?code=%ZZ&state=1'), isNull);
    expect('$r', isNot(contains('abc')));
  });

  test('nazwy przycinane do bajtów, jak liczy hub', () {
    expect(fitBytes('Oświetlenie łazienki górnej', 24), 'Oświetlenie łazienki g');
    expect(fitBytes(' Lampa ', 24), 'Lampa');
  });

  group('dodawanie', () {
    testWidgets('cała droga: dane, logowanie, lista z konta, dodanie - bez przełączania świateł', (t) async {
      final (home, demo, tab) = await _open(t);
      await _tap(t, 'sonoffAdd');
      await _enterApp(t);
      await _tap(t, 'ewelinkOpen');

      // Strona logowania eWeLink: podpis i dotychczasowy adres przekierowania, bez APP SECRET.
      expect(tab.last.host, 'c2ccdn.coolkit.cc');
      final q = tab.last.queryParameters;
      expect(q['redirectUrl'], ewelinkRedirectUrl);
      expect(q['authorization'], EwelinkClient.sign(_secret, '${_appId}_${q['seq']}'));
      expect('${tab.last}', isNot(contains(_secret)));

      await t.enterText(_key('ewelinkPaste'), tab.back());
      await _see(t, _key('found-1000demo01'));
      expect(find.text('3 kanały: Blat, Stół, Okap'), findsOneWidget);
      expect(find.textContaining('Kontrolę LAN'), findsOneWidget);
      expect(find.textContaining('konto właściciela'), findsOneWidget);
      // Tylko to, co da się dodać: dwa z pięciu.
      expect(find.text('Dodaj do huba (2)'), findsOneWidget);
      expect(demo.holdsKeys, isTrue);

      await _tap(t, 'rename-1000demo01');
      await t.enterText(_key('sonoffName'), 'Kuchnia');
      await t.enterText(_key('sonoffChannel-2'), 'Jadalnia');
      await _pumps(t, 2);
      await _tap(t, 'sonoffNamesSave');

      // „Kontrola LAN” włączona w trakcie: bez nowego logowania, zmieniona nazwa zostaje.
      await _tap(t, 'ewelinkRescan');
      await _see(t, find.text('Dodaj do huba (3)'));
      expect(find.text('Kuchnia'), findsOneWidget);
      expect(_key('ewelinkRescan'), findsNothing);
      await _tap(t, 'ewelinkAddPicked');
      await _see(t, _key('ewelinkDone'));
      expect(find.text('Gotowe'), findsOneWidget);
      expect(home.store.get('homes/dom/deviceIndex/ewelink-1000demo01'), {
        'type': 'switch',
        'name': 'Kuchnia',
        'via': demoHubId,
      });

      await _tap(t, 'ewelinkClose');
      await _see(t, _key('sonoff-ewelink-1000demo01'));
      expect(find.text('Jadalnia'), findsOneWidget);
      expect(find.text('Lampa w holu'), findsOneWidget);

      // Po wyjściu hub zapomina klucze z konta.
      for (var i = 0; i < 40 && demo.holdsKeys; i++) {
        await _pumps(t);
      }
      expect(demo.holdsKeys, isFalse);
      expect(demo.opened.map((c) => c['op']), ['login', 'scan', 'add', 'end']);
      // APP SECRET nie idzie nawet do huba.
      expect('${demo.opened}', isNot(contains(_secret)));
      expect(demo.switched, isEmpty);
      // W bazie nie ma nic jawnego.
      final all = '${home.store.root} ${home.commands}';
      for (final secret in [_appId, _secret, 'demo-kod']) {
        expect(all, isNot(contains(secret)));
      }
      expect(await SharedPreferencesAsync().getKeys(), isNot(contains(startsWith('ewelink_app'))));
      await _close(t);
    });

    testWidgets('powrót na podstronę strony: bez kopiowania, obcy znacznik odrzucony', (t) async {
      const page = 'https://strona.example/ewelink.html';
      final (_, demo, tab) = await _open(t, tab: _Tab(pageAddress: page));
      await _tap(t, 'sonoffAdd');
      await _enterApp(t);
      await _tap(t, 'ewelinkAuto');
      await _pumps(t);
      expect(find.textContaining('przestanie działać logowanie do eWeLink w aplikacji'), findsOneWidget);
      await _tap(t, 'ewelinkPageRedirect');
      expect(_key('ewelinkPaste'), findsNothing);
      await _tap(t, 'ewelinkOpen');
      expect(tab.last.queryParameters['redirectUrl'], page);
      expect(tab.expected, tab.last.queryParameters['state']);
      tab.reply(tab.back(state: 'obcy'));
      await _pumps(t);
      expect(find.textContaining('z innego logowania'), findsOneWidget);
      tab.reply(tab.back());
      await _see(t, _key('found-1000demo01'));
      expect(demo.opened.single['redirectUrl'], page);
      // Drugi raz ten sam adres nic nie robi.
      tab.reply(tab.back());
      await _pumps(t);
      expect(demo.opened, hasLength(1));
      await _close(t);
    });

    testWidgets('zły adres, przeterminowany kod, zablokowana karta', (t) async {
      final (_, demo, tab) = await _open(t);
      await _tap(t, 'sonoffAdd');
      await _enterApp(t);
      tab.blocked = true;
      await _tap(t, 'ewelinkOpen');
      expect(find.textContaining('zablokowała nową kartę'), findsOneWidget);
      tab.blocked = false;
      await _tap(t, 'ewelinkOpen');
      await t.enterText(_key('ewelinkPaste'), 'https://dev.ewelink.cc/');
      await _pumps(t);
      expect(find.textContaining('To nie jest adres z logowania'), findsOneWidget);
      await t.enterText(_key('ewelinkPaste'), tab.back(state: 'stary'));
      await _pumps(t);
      expect(find.textContaining('z innego logowania'), findsOneWidget);
      expect(demo.opened, isEmpty);
      await t.enterText(_key('ewelinkPaste'), tab.back(code: 'zly-kod'));
      await _see(t, find.textContaining('eWeLink nie przyjął logowania'));
      // Można od razu próbować dalej, bez wpisywania danych.
      expect(_key('ewelinkOpen'), findsOneWidget);
      await _tap(t, 'ewelinkOpen');
      await t.enterText(_key('ewelinkPaste'), tab.back());
      await _see(t, _key('found-1000demo01'));
      await _close(t);
    });

    testWidgets('hub zmienił klucz tuż przed poleceniem - strona ponawia z nowym', (t) async {
      final (home, demo, tab) = await _open(t);
      await _tap(t, 'sonoffAdd');
      final old = home.store.get('${DemoHome.path}/ewelink');
      await demo.newKey();
      final fresh = home.store.get('${DemoHome.path}/ewelink');
      home.store.set('${DemoHome.path}/ewelink', old);
      await _logIn(t, tab);
      await _pumps(t, 2);
      home.store.set('${DemoHome.path}/ewelink', fresh);
      await _see(t, _key('found-1000demo01'));
      expect(demo.opened, hasLength(1));
      await _close(t);
    });

    testWidgets('dodanie nieudane: wpis w bazie znika, przy ciszy huba zostaje', (t) async {
      final (home, demo, tab) = await _open(t);
      await _tap(t, 'sonoffAdd');
      await _logIn(t, tab);
      await _see(t, _key('found-1000demo01'));
      demo.failNext = 'memory';
      await _tap(t, 'ewelinkAddPicked');
      await _see(t, find.textContaining('zbyt zajęty'));
      expect(home.store.get('homes/dom/deviceIndex/ewelink-1000demo01'), isNull);
      expect(_key('ewelinkAddPicked'), findsOneWidget);

      demo.silent = true;
      await _tap(t, 'ewelinkAddPicked');
      for (var i = 0; i < 70; i++) {
        await _step(t, const Duration(seconds: 1));
      }
      expect(find.textContaining('Hub nie odpowiedział na czas'), findsOneWidget);
      expect(home.store.get('homes/dom/deviceIndex/ewelink-1000demo01'), isNotNull);
      await _close(t);
    });

    testWidgets('dane zapamiętane tylko na życzenie, usunięcie i wylogowanie je kasują', (t) async {
      final prefs = SharedPreferencesAsync();
      Future<Iterable<String>> saved() async =>
          (await prefs.getKeys()).where((k) => k == 'ewelink_app_id' || k == 'ewelink_app_secret');
      final (_, _, _) = await _open(t);
      await _tap(t, 'sonoffAdd');
      expect(t.widget<CheckboxListTile>(_key('ewelinkRemember')).value, isFalse);
      await _enterApp(t, remember: true);
      expect(await saved(), hasLength(2));
      await _tap(t, 'ewelinkForget');
      expect(await saved(), isEmpty);
      expect(_key('ewelinkAppId'), findsOneWidget);

      await _enterApp(t, remember: true);
      expect(await saved(), hasLength(2));
      await t.tap(find.byType(BackButton));
      await _pumps(t);
      await _tap(t, 'webAccount');
      await _tap(t, 'webSignOut');
      await _pumps(t);
      expect(find.text('LOGOWANIE'), findsOneWidget);
      expect(await saved(), isEmpty);
      await _close(t);
    });
  });

  group('dodane', () {
    testWidgets('nowy klucz: nazwy zostają, zły klucz znika', (t) async {
      final (_, demo, tab) = await _open(t);
      expect(find.textContaining('Zły klucz'), findsOneWidget);
      await _tap(t, 'sonoffFixKey-$_done');
      await _logIn(t, tab);
      await _see(t, find.text('Klucz wymieniony'));
      expect(demo.opened.last, {
        'op': 'add',
        'devices': [
          {'deviceId': '1000demo03'},
        ],
      });
      await _tap(t, 'ewelinkClose');
      await _pumps(t);
      expect(find.textContaining('Zły klucz'), findsNothing);
      expect(demo.switched, isEmpty);
      await _close(t);
    });

    testWidgets('nazwy i pokój: bez polecenia dla światła', (t) async {
      final (home, demo, _) = await _open(t);
      demo.register('1000demo03');
      await _pumps(t);
      await _tap(t, 'sonoffMenu-$_done');
      await _tap(t, 'sonoffEdit');
      await t.enterText(_key('sonoffName'), 'Zdecydowanie za długa nazwa urządzenia');
      await _pumps(t, 2);
      expect(find.text('Za długa nazwa'), findsOneWidget);
      await t.enterText(_key('sonoffName'), 'Ogródek');
      await t.enterText(_key('sonoffChannel-2'), 'Girlanda');
      await _tap(t, 'sonoffRoom');
      await t.tap(find.text('Salon').last);
      await _pumps(t);
      await _tap(t, 'sonoffNamesSave');
      await _see(t, find.text('Ogródek'));
      await _see(t, find.widgetWithText(ListTile, 'Girlanda'));
      expect(find.textContaining('Salon'), findsOneWidget);
      expect(home.store.get('homes/dom/rooms/r1/devices'), ['node-salon', _done]);
      expect(home.store.get('homes/dom/rooms/r2/devices'), isEmpty);
      expect(demo.switched, isEmpty);
      await _close(t);
    });

    testWidgets('przełącznik działa tylko po kliknięciu, a offline nie wysyła nic', (t) async {
      final (home, demo, _) = await _open(t);
      // Zły klucz = niedostępny.
      expect(t.widget<Switch>(_key('switch-$_done-1')).onChanged, isNull);
      demo.register('1000demo03');
      await _pumps(t);
      expect(demo.switched, isEmpty);
      await _tap(t, 'switch-$_done-2');
      await _pumps(t);
      expect(demo.switched, [
        {'on2': true},
      ]);
      expect(t.widget<Switch>(_key('switch-$_done-2')).value, isTrue);
      expect(t.widget<Switch>(_key('switch-$_done-1')).value, isFalse);

      home.store.set('homes/dom/devices/$_done/state/online', false);
      await _pumps(t);
      expect(t.widget<Switch>(_key('switch-$_done-2')).onChanged, isNull);
      await _close(t);
    });

    testWidgets('usunięcie: potwierdzenie z listą automatyzacji i sprzątanie bazy', (t) async {
      final (home, demo, _) = await _open(t);
      home.store.set('homes/dom/automations/taras', {
        'name': 'Taras wieczorem',
        'when': [
          {'sun': 'sunset'},
        ],
        'then': [
          {
            'device': _done,
            'set': {'on1': true},
          },
        ],
      });
      await _tap(t, 'sonoffMenu-$_done');
      await _tap(t, 'sonoffRemove');
      expect(find.textContaining('„Taras wieczorem”'), findsOneWidget);
      await t.tap(find.text('Anuluj'));
      await _pumps(t);
      expect(demo.registry, contains(_done));

      await _tap(t, 'sonoffMenu-$_done');
      await _tap(t, 'sonoffRemove');
      await _tap(t, 'sonoffRemoveOk');
      await _see(t, find.textContaining('Nie ma jeszcze żadnego Sonoffa'));
      expect(demo.registry, isEmpty);
      expect(home.store.get('homes/dom/deviceIndex/$_done'), isNull);
      expect(home.store.get('homes/dom/devices/$_done'), isNull);
      expect(home.store.get('homes/dom/rooms/r2/devices'), isEmpty);
      expect(demo.switched, isEmpty);
      await _close(t);
    });
  });

  group('hub', () {
    testWidgets('starszy niż 0.3.65: zdanie zamiast przycisku', (t) async {
      await _open(t, sonoffs: false);
      expect(find.textContaining('od wersji huba 0.3.65, a Twój ma 0.3.62'), findsOneWidget);
      expect(_key('sonoffAdd'), findsNothing);
      await _close(t);
    });

    testWidgets('offline: lista jest, polecenia nie idą', (t) async {
      final (home, _, _) = await _open(t, hub: DemoHub.offline);
      expect(_key('sonoffHubOffline'), findsOneWidget);
      expect(_key('sonoff-$_done'), findsOneWidget);
      expect(home.commands, isEmpty);
      await _close(t);
    });
  });

  testWidgets('strona startowa: dwa działy i powrót', (t) async {
    await _open(t, size: const Size(390, 844));
    await t.tap(find.byType(BackButton));
    await _pumps(t);
    expect(find.text('HomeAutomation · Dom'), findsOneWidget);
    expect(find.text('Dodane: 1, zły klucz: 1'), findsOneWidget);
    await _tap(t, 'webSection-automations');
    await _pumps(t);
    expect(find.text('Światło w holu po zmroku'), findsOneWidget);
    expect(t.takeException(), isNull);
    await _close(t);
  });
}
