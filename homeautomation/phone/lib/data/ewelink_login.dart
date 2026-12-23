import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'ewelink_cloud.dart';
import 'links.dart';

/// Otwarcie strony logowania i utrzymanie aplikacji przy życiu, gdy na wierzchu jest przeglądarka.
abstract class EwelinkBrowser {
  /// false = nie ma czym otworzyć strony.
  Future<bool> open(Uri page);

  /// Koniec logowania; [ok] = wróć do aplikacji.
  Future<void> close({required bool ok});
}

/// Android: karta przeglądarki nad aplikacją i usługa pierwszoplanowa (EwelinkLoginService.kt) - bez niej system
/// uśpiłby aplikację, a kod logowania jest ważny 30 s. Inne systemy: zwykła przeglądarka.
class PlatformEwelinkBrowser implements EwelinkBrowser {
  static const _channel = MethodChannel('pl.grekot.homeautomation/login');

  @override
  Future<bool> open(Uri page) async {
    try {
      return await _channel.invokeMethod<bool>('open', {'url': page.toString()}) ?? false;
    } on MissingPluginException {
      return openExternalUrl(page);
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> close({required bool ok}) async {
    try {
      await _channel.invokeMethod<void>('close', {'ok': ok});
    } on Object {
      // komputer: użytkownik wraca sam (mówi o tym strona)
    }
  }
}

/// Jedno logowanie: nasłuch na 127.0.0.1:8765 tylko na jego czas, strona eWeLink w przeglądarce, wymiana kodu.
class EwelinkLogin {
  EwelinkLogin(this.client, this.browser, {this.timeout = const Duration(minutes: 5), this.port = ewelinkRedirectPort});

  final EwelinkClient client;
  final EwelinkBrowser browser;
  final Duration timeout;

  /// Inny niż [ewelinkRedirectPort] tylko w testach.
  final int port;

  final _done = Completer<EwelinkSession>();
  Uri? _page;

  static const _cancelled = EwelinkException(EwelinkProblem.loginFailed, 'Logowanie przerwane.');
  static const _expired = EwelinkException(
    EwelinkProblem.loginFailed,
    'Nie było logowania przez 5 minut. Jeśli strona eWeLink pokazała błąd, sprawdź APPID, APP SECRET i adres '
    'przekierowania na dev.ewelink.cc.',
  );

  void cancel() => _fail(_cancelled);

  /// Ta sama strona jeszcze raz (użytkownik zamknął kartę).
  Future<void> reopen() async {
    final page = _page;
    if (page != null && !_done.isCompleted) await browser.open(page);
  }

  void _fail(EwelinkException e) {
    if (!_done.isCompleted) _done.completeError(e);
  }

  Future<EwelinkSession> run(EwelinkSession account) async {
    final result = _done.future;
    unawaited(result.then<void>((_) {}, onError: (_) {}));
    final HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    } on SocketException {
      throw const EwelinkException(
        EwelinkProblem.loginFailed,
        'Port $ewelinkRedirectPort jest zajęty przez inny program. Zamknij go i spróbuj ponownie.',
      );
    }
    final state = client.randomText(24);
    final sub = server.listen((r) => unawaited(_handle(r, account, state)), onError: (_) {});
    final timer = Timer(timeout, () => _fail(_expired));
    var ok = false;
    try {
      final page = _page = client.loginPage(account, state);
      if (!_done.isCompleted && !await browser.open(page)) {
        _fail(const EwelinkException(EwelinkProblem.loginFailed, 'Nie udało się otworzyć przeglądarki.'));
      }
      final session = await result;
      ok = true;
      return session;
    } finally {
      timer.cancel();
      await sub.cancel();
      await server.close();
      await browser.close(ok: ok);
    }
  }

  bool _busy = false;

  Future<void> _handle(HttpRequest r, EwelinkSession account, String state) async {
    final q = r.uri.queryParameters;
    // Obce żądania (favicon, inna aplikacja w telefonie) nie przerywają logowania.
    if (r.method != 'GET' || r.uri.path != ewelinkRedirectPath || q['state'] != state || _busy || _done.isCompleted) {
      return _reply(r, HttpStatus.badRequest, 'To nie jest odpowiedź na bieżące logowanie.');
    }
    _busy = true;
    final code = q['code'];
    if (code == null || code.isEmpty) {
      await _reply(r, HttpStatus.ok, 'Logowanie przerwane. Wróć do aplikacji HomeAutomation.');
      return _fail(_cancelled);
    }
    try {
      final session = await client.exchange(account, code: code, region: q['region'] ?? 'eu');
      await _reply(r, HttpStatus.ok, 'Gotowe. Zamknij tę kartę i wróć do aplikacji HomeAutomation.');
      if (!_done.isCompleted) _done.complete(session);
    } on EwelinkException catch (e) {
      await _reply(r, HttpStatus.ok, '${e.message} Wróć do aplikacji HomeAutomation.');
      _fail(e);
    }
  }

  /// Zerwane połączenie z przeglądarką nie ma znaczenia - o wyniku decyduje wymiana kodu.
  static Future<void> _reply(HttpRequest r, int status, String text) async {
    try {
      r.response
        ..statusCode = status
        ..headers.contentType = ContentType.html
        ..headers.set('Cache-Control', 'no-store')
        ..persistentConnection = false
        ..write(
          '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width">'
          '<title>HomeAutomation</title><p style="font:18px sans-serif;margin:2em">${htmlEscape.convert(text)}</p>',
        );
      await r.response.close().timeout(const Duration(seconds: 2));
    } on Object {
      return;
    }
  }
}
