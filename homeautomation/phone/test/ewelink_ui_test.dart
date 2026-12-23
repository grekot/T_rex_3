// Okna konta eWeLink: podłączenie, dodanie Sonoffa z kluczem z konta, nowy klucz jednym przyciskiem, odłączenie,
// komunikaty błędów. Chmura i logowanie udawane, dane zmyślone.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/data/ewelink_account.dart';
import 'package:homeautomation/data/ewelink_cloud.dart';
import 'package:homeautomation/data/ewelink_login.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/ui/ewelink_account_screen.dart';
import 'package:homeautomation/ui/ewelink_dialogs.dart';

import 'support/fake_ewelink.dart';

class _NoBrowser implements EwelinkBrowser {
  @override
  Future<bool> open(Uri page) async => true;
  @override
  Future<void> close({required bool ok}) async {}
}

/// Logowanie bez gniazd: wynik podaje test.
class _FakeLogin extends EwelinkLogin {
  _FakeLogin(EwelinkClient client) : super(client, _NoBrowser());

  final result = Completer<EwelinkSession>();
  EwelinkSession? asked;

  @override
  Future<EwelinkSession> run(EwelinkSession account) {
    asked = account;
    return result.future;
  }

  @override
  void cancel() {
    if (!result.isCompleted) {
      result.completeError(const EwelinkException(EwelinkProblem.loginFailed, 'Logowanie przerwane.'));
    }
  }
}

const _strip = HubFound(adapter: HubAdapter.ewelink, host: '192.168.1.52', deviceId: '1000a1b2c3', model: 'strip');

void main() {
  late FakeEwelink cloud;
  late MemoryEwelinkStore store;
  late List<_FakeLogin> logins;
  late EwelinkAccount account;

  setUp(() {
    cloud = FakeEwelink()
      ..hidden = [
        FakeEwelink.item(
          '1000a1b2c3',
          name: 'Pokój 4CH',
          extra: {
            'extra': {'uiid': 4},
            'tags': {
              'ck_channel_name': {'0': 'Lampa', '2': 'Biurko'},
            },
          },
        ),
      ];
    store = MemoryEwelinkStore();
    logins = [];
    account = EwelinkAccount(
      store: store,
      client: cloud.client(),
      login: (c) {
        final l = _FakeLogin(c);
        logins.add(l);
        return l;
      },
    );
  });

  Future<List<T?>> open<T>(WidgetTester tester, Widget dialog) async {
    final results = <T?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => results.add(await showDialog<T>(context: context, builder: (_) => dialog)),
              child: const Text('otwórz'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('otwórz'));
    await tester.pumpAndSettle();
    return results;
  }

  bool enabled(WidgetTester tester, String key) =>
      tester.widget<ButtonStyleButton>(find.byKey(Key(key))).onPressed != null;

  testWidgets('podłączone konto: klucz, nazwa i kanały same, użytkownik tylko potwierdza', (tester) async {
    store.session = cloud.session();
    final results = await open<List<Json>>(tester, EwelinkAddDialog(found: _strip, account: account));
    expect(find.byKey(const Key('ewelinkFetched')), findsOneWidget);
    expect(find.text('Pokój 4CH'), findsOneWidget);
    expect(find.textContaining(FakeEwelink.key), findsNothing, reason: 'klucza nie pokazujemy');
    await tester.tap(find.byKey(const Key('addOk')));
    await tester.pumpAndSettle();
    expect(results.single, [
      {
        'adapter': 'ewelink',
        'host': '192.168.1.52',
        'deviceId': '1000a1b2c3',
        'localKey': FakeEwelink.key,
        'type': 'switch',
        'name': 'Pokój 4CH',
        'channels': 4,
        'channelNames': ['Lampa', '', 'Biurko', ''],
      },
    ]);
  });

  testWidgets('pierwszy raz: z okna dodawania do konta, logowanie i powrót z kluczem', (tester) async {
    await open<List<Json>>(tester, EwelinkAddDialog(found: _strip, account: account));
    expect(enabled(tester, 'addOk'), isFalse);
    await tester.tap(find.text('Podłącz konto eWeLink'));
    await tester.pumpAndSettle();
    expect(find.text(ewelinkRedirectUrl), findsOneWidget);
    final login = find.byKey(const Key('ewelinkLogin'));
    await tester.scrollUntilVisible(login, 200, scrollable: find.byType(Scrollable).first);
    expect(enabled(tester, 'ewelinkLogin'), isFalse);
    await tester.enterText(find.byKey(const Key('ewelinkAppId')), FakeEwelink.appId);
    await tester.enterText(find.byKey(const Key('ewelinkSecret')), FakeEwelink.secret);
    await tester.pump();
    expect(tester.widget<TextField>(find.byKey(const Key('ewelinkSecret'))).obscureText, isTrue);
    await tester.ensureVisible(login);
    await tester.tap(login);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('ewelinkReopen')), findsOneWidget);
    expect(logins.single.asked!.appSecret, FakeEwelink.secret);
    logins.single.result.complete(cloud.session());
    await tester.pumpAndSettle();
    expect(find.byType(EwelinkAccountScreen), findsNothing);
    expect(find.byKey(const Key('ewelinkFetched')), findsOneWidget);
    expect(enabled(tester, 'addOk'), isTrue);
    expect(store.session!.accessToken, 'a1');
  });

  testWidgets('urządzenie spoza konta: komunikat, ręczny klucz dalej działa', (tester) async {
    store.session = cloud.session();
    cloud.hidden = [];
    await open<List<Json>>(tester, EwelinkAddDialog(found: _strip, account: account));
    expect(find.textContaining('nie ma na podłączonym koncie'), findsOneWidget);
    expect(find.text('Spróbuj ponownie'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ewelinkManual')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ewelinkKey')), FakeEwelink.key.toUpperCase());
    await tester.pump();
    expect(enabled(tester, 'addOk'), isTrue);
  });

  testWidgets('błąd key: jeden przycisk pobiera i zwraca nowy klucz', (tester) async {
    store.session = cloud.session();
    final results = await open<String>(
      tester,
      EwelinkKeyDialog(
        device: const HubChild(
          id: 'ewelink-1000a1b2c3',
          adapter: HubAdapter.ewelink,
          host: '192.168.1.52',
          error: 'key',
          deviceId: '1000a1b2c3',
        ),
        account: account,
      ),
    );
    expect(cloud.requests, isEmpty, reason: 'dopiero po dotknięciu');
    await tester.tap(find.text('Pobierz nowy klucz i zapisz'));
    await tester.pumpAndSettle();
    expect(results, [FakeEwelink.key]);
  });

  testWidgets('ekran konta: przerwane logowanie, wygasłe logowanie bez przepisywania danych, odłączenie', (
    tester,
  ) async {
    store.session = cloud.session(tokens: false);
    await tester.pumpWidget(MaterialApp(home: EwelinkAccountScreen(account: account)));
    await tester.pumpAndSettle();
    expect(find.text('Logowanie wygasło'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ewelinkLogin')));
    await tester.pump();
    await tester.pump();
    expect(logins.single.asked!.appId, FakeEwelink.appId);
    await tester.tap(find.byKey(const Key('ewelinkCancelLogin')));
    await tester.pumpAndSettle();
    expect(find.text('Logowanie przerwane.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ewelinkLogin')));
    await tester.pump();
    await tester.pump();
    logins.last.result.complete(cloud.session());
    await tester.pumpAndSettle();
    expect(find.text('Konto podłączone'), findsOneWidget);
    expect(find.byKey(const Key('ewelinkLoginError')), findsNothing);

    await tester.tap(find.byKey(const Key('ewelinkDisconnect')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ewelinkDisconnectOk')));
    await tester.pumpAndSettle();
    expect(store.session, isNull);
    expect(find.byKey(const Key('ewelinkAppId'), skipOffstage: false), findsOneWidget);
  });

  testWidgets('wyjście z ekranu w trakcie logowania zamyka nasłuch', (tester) async {
    store.session = cloud.session(tokens: false);
    await tester.pumpWidget(MaterialApp(home: EwelinkAccountScreen(account: account)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ewelinkLogin')));
    await tester.pump();
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(logins.single.result.isCompleted, isTrue);
  });
}
