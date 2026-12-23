import 'dart:async';

import '../models/json_utils.dart';
import 'ewelink_cloud.dart';
import 'ewelink_login.dart';

enum EwelinkStatus {
  /// Brak APPID / APP SECRET.
  none,

  /// Dane są, ale trzeba się zalogować.
  loggedOut,
  ready,
}

/// Konto eWeLink zapamiętane w telefonie: dane, logowanie i pobieranie klucza jednego urządzenia.
class EwelinkAccount {
  EwelinkAccount({EwelinkStore? store, EwelinkClient? client, EwelinkLogin Function(EwelinkClient client)? login})
    : _store = store ?? MemoryEwelinkStore(),
      client = client ?? EwelinkClient(),
      _newLogin = login ?? ((c) => EwelinkLogin(c, PlatformEwelinkBrowser()));

  final EwelinkStore _store;
  final EwelinkClient client;
  final EwelinkLogin Function(EwelinkClient client) _newLogin;
  EwelinkLogin? _login;
  Future<EwelinkSession>? _refreshing;

  /// Token odświeżamy dzień przed końcem, żeby nie wygasł w trakcie.
  static const _margin = Duration(days: 1);

  Future<EwelinkSession?> session() => _store.read();

  Future<EwelinkStatus> status() async {
    final s = await _store.read();
    if (s == null) return EwelinkStatus.none;
    return s.loggedIn(client.now()) ? EwelinkStatus.ready : EwelinkStatus.loggedOut;
  }

  /// Logowanie w przeglądarce. Dane trafiają do magazynu dopiero po udanym logowaniu, więc nieudana próba
  /// z nowymi danymi nie psuje działającego konta.
  Future<void> login({required String appId, required String appSecret}) async {
    _login?.cancel();
    final login = _login = _newLogin(client);
    try {
      await _store.write(await login.run(EwelinkSession(appId: appId.trim(), appSecret: appSecret.trim())));
    } finally {
      if (identical(_login, login)) _login = null;
    }
  }

  void cancelLogin() => _login?.cancel();
  Future<void> reopenLogin() async => _login?.reopen();

  /// Kasuje z telefonu dane aplikacji i tokeny.
  Future<void> disconnect() async {
    cancelLogin();
    await _store.clear();
  }

  /// [drop]: odmowa odświeżenia kasuje tokeny (token dostępu też już nie działa).
  Future<EwelinkSession> _refresh(EwelinkSession s, {bool drop = true}) => _refreshing ??= () async {
    try {
      if (!s.refreshExpires!.isAfter(client.now())) throw EwelinkException.loginNeeded;
      final fresh = await client.refresh(s);
      // Konto odłączone w międzyczasie: nie zapisuj go z powrotem.
      if (await _store.read() != null) await _store.write(fresh);
      return fresh;
    } on EwelinkException catch (e) {
      if (drop && e.problem == EwelinkProblem.loginNeeded && await _store.read() != null) {
        await _store.write(s.withoutTokens());
      }
      rethrow;
    } finally {
      _refreshing = null;
    }
  }();

  /// Klucz, nazwa i kanały urządzenia [deviceId] z konta eWeLink.
  Future<EwelinkDevice> device(String deviceId) async {
    final saved = await _store.read();
    if (saved == null || saved.region == null) throw EwelinkException.loginNeeded;
    var s = saved;
    if (!s.accessExpires!.isAfter(client.now())) {
      s = await _refresh(s);
    } else if (!s.accessExpires!.isAfter(client.now().add(_margin))) {
      try {
        s = await _refresh(s, drop: false);
      } on EwelinkException {
        // token jest jeszcze ważny - odświeży się następnym razem
      }
    }
    final Json? item;
    try {
      item = await client.find(s, deviceId);
    } on EwelinkException catch (e) {
      if (e.problem != EwelinkProblem.loginNeeded) rethrow;
      // Token unieważniony przed czasem (np. logowanie gdzie indziej) - jedna próba odświeżenia.
      return _parse(await client.find(await _refresh(s), deviceId));
    }
    return _parse(item);
  }

  static EwelinkDevice _parse(Json? item) {
    if (item == null) {
      throw const EwelinkException(
        EwelinkProblem.notOnAccount,
        'Tego urządzenia nie ma na podłączonym koncie eWeLink. Dodaj je najpierw w aplikacji eWeLink albo zaloguj się '
        'na konto, na którym jest.',
      );
    }
    return EwelinkDevice.fromItem(item);
  }
}
