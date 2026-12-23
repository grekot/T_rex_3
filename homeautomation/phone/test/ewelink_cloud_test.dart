// Klient eWeLink na udawanym serwerze i logowanie na prawdziwym nasłuchu 127.0.0.1 (bez widżetów, bo te
// podmieniają HttpClient). Wszystkie identyfikatory i klucze są zmyślone.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/data/ewelink_account.dart';
import 'package:homeautomation/data/ewelink_cloud.dart';
import 'package:homeautomation/data/ewelink_login.dart';

import 'support/fake_ewelink.dart';

class _Browser implements EwelinkBrowser {
  _Browser(this.onOpen);

  final FutureOr<bool> Function(Uri page) onOpen;
  final closed = <bool>[];

  @override
  Future<bool> open(Uri page) async => onOpen(page);
  @override
  Future<void> close({required bool ok}) async => closed.add(ok);
}

Future<int> _freePort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return port;
}

Future<(int, String)> _get(int port, String path, Map<String, String> query) async {
  final c = HttpClient();
  try {
    final r = await (await c.getUrl(Uri.http('127.0.0.1:$port', path, query))).close();
    return (r.statusCode, await utf8.decodeStream(r));
  } finally {
    c.close(force: true);
  }
}

Matcher _problem(EwelinkProblem p) => throwsA(isA<EwelinkException>().having((e) => e.problem, 'problem', p));

void main() {
  late FakeEwelink cloud;
  setUp(() => cloud = FakeEwelink());

  EwelinkAccount account(MemoryEwelinkStore store, {DateTime Function()? now, EwelinkBrowser? browser, int? port}) =>
      EwelinkAccount(
        store: store,
        client: cloud.client(now: now),
        login: browser == null ? null : (c) => EwelinkLogin(c, browser, port: port!),
      );

  group('podpis i strona logowania', () {
    test('przykład z dokumentacji CoolKit', () {
      expect(EwelinkClient.sign('abc', 'ABC_123'), 'v1+mfNY2ukxswM8sZOTg99srZsVnUVv9DGXeav1096M=');
    });

    test('adres strony: parametry i podpis, bez APP SECRET', () {
      final now = DateTime.fromMillisecondsSinceEpoch(1766500000000);
      final u = cloud.client(now: () => now).loginPage(cloud.session(tokens: false), 'stan1');
      expect(u.origin + u.path, 'https://c2ccdn.coolkit.cc/oauth/index.html');
      final q = u.queryParameters;
      expect(q['clientId'], FakeEwelink.appId);
      expect(q['seq'], '1766500000000');
      expect(q['authorization'], EwelinkClient.sign(FakeEwelink.secret, '${FakeEwelink.appId}_1766500000000'));
      expect(q['redirectUrl'], 'http://127.0.0.1:8765/ewelink');
      expect(q['state'], 'stan1');
      expect(q['grantType'], 'authorization_code');
      expect(q['nonce'], matches(RegExp(r'^[a-z0-9]{8}$')));
      expect('$u', isNot(contains(FakeEwelink.secret)));
    });
  });

  group('wymiana kodu', () {
    test('tokeny z terminami, serwer regionu', () async {
      final s = await cloud.client().exchange(cloud.session(tokens: false), code: 'kod1', region: 'eu');
      expect(cloud.requests.single.url.host, 'eu-apia.coolkit.cc');
      expect((s.accessToken, s.refreshToken, s.region), ('a1', 'b1', 'eu'));
      expect(s.accessExpires!.isAtSameMomentAs(DateTime.utc(2027, 1, 22)), isTrue);
      expect(s.refreshExpires!.isAtSameMomentAs(DateTime.utc(2027, 2, 21)), isTrue);
    });

    test('podejrzany region nie wysyła niczego', () async {
      for (final r in ['evil.example/', 'EU', 'e', 'euro', 'eu\n', '']) {
        await expectLater(
          cloud.client().exchange(cloud.session(tokens: false), code: 'kod1', region: r),
          _problem(EwelinkProblem.loginFailed),
          reason: r,
        );
      }
      expect(cloud.requests, isEmpty);
    });

    test('przeterminowany kod, zły APPID, zły SECRET, brak sieci', () async {
      final c = cloud.client();
      await expectLater(
        c.exchange(cloud.session(tokens: false), code: 'stary', region: 'eu'),
        _problem(EwelinkProblem.loginFailed),
      );
      await expectLater(
        c.exchange(
          const EwelinkSession(appId: 'inny', appSecret: FakeEwelink.secret),
          code: 'kod1',
          region: 'eu',
        ),
        _problem(EwelinkProblem.credentials),
      );
      await expectLater(
        c.exchange(
          const EwelinkSession(appId: FakeEwelink.appId, appSecret: 'zly'),
          code: 'kod1',
          region: 'eu',
        ),
        _problem(EwelinkProblem.credentials),
      );
      cloud.offline = true;
      await expectLater(
        c.exchange(cloud.session(tokens: false), code: 'kod1', region: 'eu'),
        _problem(EwelinkProblem.network),
      );
    });
  });

  group('szukanie urządzenia', () {
    test('najpierw po deviceId - także moduł, którego lista chmury nie podaje', () async {
      cloud.hidden = [FakeEwelink.item('1000a1b2c3', name: 'Taras')];
      final d = await account(MemoryEwelinkStore(cloud.session())).device('1000a1b2c3');
      expect((d.name, d.key, d.channels), ('Taras', FakeEwelink.key, null));
      expect(cloud.requests.single.method, 'POST');
    });

    test('potem listy wszystkich domów, strona po stronie', () async {
      cloud
        ..pageSize = 2
        ..homes = {
          'dom1': [for (var i = 0; i < 5; i++) FakeEwelink.item('10000000$i')],
          'dom2': [FakeEwelink.item('1000d4e5f6', name: 'Garaż')],
        };
      final d = await account(MemoryEwelinkStore(cloud.session())).device('1000d4e5f6');
      expect(d.name, 'Garaż');
      final pages = [
        for (final r in cloud.requests)
          if (r.method == 'GET' && r.url.path == '/v2/device/thing')
            (r.url.queryParameters['familyid'], r.url.queryParameters['beginIndex']),
      ];
      expect(pages, [('dom1', null), ('dom1', '1'), ('dom1', '3'), ('dom2', null)]);
    });

    test('spoza konta; na koncie bez klucza', () async {
      cloud.homes = {
        'dom1': [FakeEwelink.item('1000a1b2c3', key: null, type: 2)],
      };
      final a = account(MemoryEwelinkStore(cloud.session()));
      await expectLater(a.device('1000ffffff'), _problem(EwelinkProblem.notOnAccount));
      await expectLater(a.device('1000a1b2c3'), _problem(EwelinkProblem.noKey));
    });

    test('odmowa pytania po id nie zatrzymuje szukania na liście, limit - tak', () async {
      cloud.refuse['/v2/device/thing'] = (412, 'limit');
      final a = account(MemoryEwelinkStore(cloud.session()));
      await expectLater(a.device('1000a1b2c3'), _problem(EwelinkProblem.limit));
      expect(cloud.requests, hasLength(1));
      cloud.refuse['/v2/device/thing'] = (405, 'not found');
      await expectLater(a.device('1000a1b2c3'), _problem(EwelinkProblem.other));
      expect(cloud.requests.map((r) => r.url.path), contains('/v2/family'));
    });

    test('liczba i nazwy kanałów', () {
      EwelinkDevice parse(Map<String, dynamic> extra) => EwelinkDevice.fromItem(
        (FakeEwelink.item('1000a1b2c3', extra: extra)['itemData'] as Map).cast<String, dynamic>(),
      );
      final four = {
        'params': {
          'switches': [
            for (var i = 0; i < 4; i++) {'outlet': i},
          ],
        },
      };
      expect(parse(four).channels, 4);
      expect(parse(four).channelNames, isEmpty);
      // Moduł 2-kanałowy zgłasza 4 pozycje - decyduje `uiid`.
      final two = parse({
        ...four,
        'extra': {'uiid': 7},
        'tags': {
          'ck_channel_name': {'0': 'Światło w przedpokoju na górze domu', '1': ''},
        },
      });
      expect(two.channels, 2);
      expect(two.channelNames, hasLength(2));
      expect(utf8.encode(two.channelNames.first).length, lessThanOrEqualTo(32));
      expect(parse(const {}).channels, isNull);
    });

    test('odstęp między zapytaniami', () async {
      cloud.homes = {'dom1': []};
      final c = cloud.client(gap: const Duration(milliseconds: 40));
      final w = Stopwatch()..start();
      await c.find(cloud.session(), '1000a1b2c3');
      expect(cloud.requests, hasLength(3));
      expect(w.elapsedMilliseconds, greaterThanOrEqualTo(75));
    });
  });

  group('odświeżanie tokenu', () {
    final now = DateTime.utc(2026, 12, 23);
    setUp(() => cloud.hidden = [FakeEwelink.item('1000a1b2c3')]);

    test('po wygaśnięciu: nowe tokeny zapisane, bez logowania', () async {
      final store = MemoryEwelinkStore(
        cloud.session(atExp: now.subtract(const Duration(days: 1)), rtExp: now.add(const Duration(days: 20))),
      );
      await account(store, now: () => now).device('1000a1b2c3');
      expect(cloud.requests.map((r) => r.url.path), ['/v2/user/refresh', '/v2/device/thing']);
      expect((store.session!.accessToken, store.session!.refreshToken), ('a1f', 'b1f'));
      expect(store.session!.accessExpires, now.add(const Duration(days: 30)));
      expect(store.session!.refreshExpires, now.add(const Duration(days: 60)));
    });

    test('gdy eWeLink nie przyjmie podpisu, próbuje tokenem', () async {
      cloud.refreshBearerOnly = true;
      final store = MemoryEwelinkStore(
        cloud.session(atExp: now.add(const Duration(hours: 2)), rtExp: now.add(const Duration(days: 20))),
      );
      await account(store, now: () => now).device('1000a1b2c3');
      expect(store.session!.accessToken, 'a1f');
    });

    test('token unieważniony przed czasem: jedno odświeżenie i ponowienie', () async {
      final store = MemoryEwelinkStore(cloud.session());
      cloud.at = 'c9';
      final d = await account(store).device('1000a1b2c3');
      expect(d.key, FakeEwelink.key);
      expect(store.session!.accessToken, 'c9f');
    });

    test('dwa zapytania naraz odświeżają raz', () async {
      final store = MemoryEwelinkStore(
        cloud.session(atExp: now.subtract(const Duration(days: 1)), rtExp: now.add(const Duration(days: 20))),
      );
      final a = account(store, now: () => now);
      await Future.wait([a.device('1000a1b2c3'), a.device('1000a1b2c3')]);
      expect(cloud.requests.where((r) => r.url.path == '/v2/user/refresh'), hasLength(1));
    });

    test('token odświeżania wygasł albo odrzucony: trzeba się zalogować, APPID zostaje', () async {
      final expired = MemoryEwelinkStore(
        cloud.session(atExp: now.subtract(const Duration(days: 40)), rtExp: now.subtract(const Duration(days: 1))),
      );
      final a = account(expired, now: () => now);
      await expectLater(a.device('1000a1b2c3'), _problem(EwelinkProblem.loginNeeded));
      expect(cloud.requests, isEmpty);
      expect(await a.status(), EwelinkStatus.loggedOut);
      expect(expired.session!.appId, FakeEwelink.appId);

      final refused = MemoryEwelinkStore(
        cloud.session(atExp: now.subtract(const Duration(days: 1)), rtExp: now.add(const Duration(days: 9))),
      );
      cloud.rt = 'inny';
      await expectLater(account(refused, now: () => now).device('1000a1b2c3'), _problem(EwelinkProblem.loginNeeded));
      expect(refused.session!.accessToken, isNull);
    });

    test('brak internetu nie wylogowuje', () async {
      cloud.offline = true;
      final store = MemoryEwelinkStore(
        cloud.session(atExp: now.subtract(const Duration(days: 1)), rtExp: now.add(const Duration(days: 9))),
      );
      await expectLater(account(store, now: () => now).device('1000a1b2c3'), _problem(EwelinkProblem.network));
      expect(store.session!.refreshToken, 'b1');
    });
  });

  test('zapis konta: komplet po odczycie, uszkodzony wpis bez tokenów, sekrety poza toString', () {
    final s = cloud.session();
    final back = EwelinkSession.fromJson((jsonDecode(jsonEncode(s.toJson())) as Map).cast<String, dynamic>())!;
    expect(back.toJson(), s.toJson());
    expect(EwelinkSession.fromJson({...s.toJson(), 'region': 'evil.example/'})!.region, isNull);
    expect(EwelinkSession.fromJson({'appId': 'x'}), isNull);
    expect('$s', isNot(anyOf(contains(FakeEwelink.secret), contains(FakeEwelink.appId))));
  });

  group('logowanie przez 127.0.0.1', () {
    late int port;
    setUp(() async => port = await _freePort());

    Future<bool> portClosed() async {
      try {
        (await Socket.connect('127.0.0.1', port)).destroy();
        return false;
      } on SocketException {
        return true;
      }
    }

    test('obce żądania nie przerywają, dobry stan → konto zapisane, nasłuch zamknięty', () async {
      final store = MemoryEwelinkStore();
      late Future<List<(int, String)>> replies;
      final browser = _Browser((page) {
        final state = page.queryParameters['state']!;
        replies = () async {
          return [
            await _get(port, '/favicon.ico', {}),
            await _get(port, '/ewelink', {'code': 'kod1', 'state': 'zly', 'region': 'eu'}),
            await _get(port, '/ewelink', {'code': 'kod1', 'state': state, 'region': 'eu'}),
          ];
        }();
        return true;
      });
      final a = account(store, browser: browser, port: port);
      await a.login(appId: ' ${FakeEwelink.appId} ', appSecret: '${FakeEwelink.secret}\n');
      final r = await replies;
      expect(r.map((e) => e.$1), [400, 400, 200]);
      expect(r.last.$2, contains('Gotowe'));
      expect(await a.status(), EwelinkStatus.ready);
      expect(cloud.requests, hasLength(1), reason: 'zły stan nie wymienia kodu');
      expect(browser.closed, [true]);
      expect(await portClosed(), isTrue);

      await a.disconnect();
      expect(store.session, isNull);
      expect(await a.status(), EwelinkStatus.none);
    });

    test('przerwanie, brak kodu, brak przeglądarki, limit czasu: komunikat i stare konto bez zmian', () async {
      final old = cloud.session();
      final store = MemoryEwelinkStore(old);
      late EwelinkAccount a;
      Future<void> login(EwelinkBrowser b, {Duration timeout = const Duration(minutes: 5)}) {
        a = EwelinkAccount(
          store: store,
          client: cloud.client(),
          login: (c) => EwelinkLogin(c, b, port: port, timeout: timeout),
        );
        return a.login(appId: 'nowy', appSecret: 'nowy');
      }

      await expectLater(
        login(
          _Browser((_) {
            Timer(const Duration(milliseconds: 20), () => a.cancelLogin());
            return true;
          }),
        ),
        _problem(EwelinkProblem.loginFailed),
      );
      await expectLater(
        login(
          _Browser((p) {
            unawaited(_get(port, '/ewelink', {'state': p.queryParameters['state']!}));
            return true;
          }),
        ),
        _problem(EwelinkProblem.loginFailed),
      );
      await expectLater(login(_Browser((_) => false)), _problem(EwelinkProblem.loginFailed));
      final late_ = _Browser((_) => true);
      await expectLater(login(late_, timeout: const Duration(milliseconds: 30)), _problem(EwelinkProblem.loginFailed));
      expect(late_.closed, [false]);
      expect(store.session, same(old));
      expect(await portClosed(), isTrue);
    });

    test('zajęty port', () async {
      final other = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
      addTearDown(other.close);
      await expectLater(
        account(MemoryEwelinkStore(), browser: _Browser((_) => true), port: port).login(appId: 'x', appSecret: 'y'),
        _problem(EwelinkProblem.loginFailed),
      );
    });

    test('zły APPID przy wymianie kodu: komunikat w aplikacji i na stronie', () async {
      late Future<(int, String)> reply;
      final browser = _Browser((p) {
        reply = _get(port, '/ewelink', {'code': 'kod1', 'state': p.queryParameters['state']!, 'region': 'eu'});
        return true;
      });
      final store = MemoryEwelinkStore();
      await expectLater(
        account(store, browser: browser, port: port).login(appId: 'zly', appSecret: FakeEwelink.secret),
        _problem(EwelinkProblem.credentials),
      );
      expect((await reply).$2, contains('APPID'));
      expect(store.session, isNull);
    });
  });
}
