import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../models/hub.dart';
import '../models/json_utils.dart';
import 'errors.dart';

// Konto eWeLink (CoolKit Open API v2) - tylko po to, żeby pobrać `devicekey` Sonoffa, którego hub potrzebuje do
// sterowania w sieci domowej (API.md pkt 11 „eWeLink LAN”). Ten sam przepływ co `tools/ewelink_klucze.py`.
// APPID, APP SECRET, tokeny i klucze: tylko szyfrowany magazyn telefonu ([SecureEwelinkStore]), nigdy w logach.
// https://github.com/CoolKit-Technologies/eWeLink-API (OAuth2.0, APICenterV2)

/// Adres przekierowania po logowaniu - ten sam co w skrypcie; taki sam musi być wpisany na dev.ewelink.cc.
const ewelinkRedirectPort = 8765;
const ewelinkRedirectPath = '/ewelink';
const ewelinkRedirectUrl = 'http://127.0.0.1:$ewelinkRedirectPort$ewelinkRedirectPath';

/// Region z przekierowania trafia do adresu serwera, więc tylko krótki kod literowy.
final _regionPattern = RegExp(r'^[a-z]{2,3}$');

enum EwelinkProblem {
  /// Zły APPID albo APP SECRET.
  credentials,

  /// Brak tokenu, wygasł albo eWeLink go odrzucił.
  loginNeeded,

  /// Logowanie przerwane, przeterminowane albo z obcą odpowiedzią.
  loginFailed,
  network,

  /// Limit zapytań APPID.
  limit,

  /// Urządzenia nie ma na podłączonym koncie.
  notOnAccount,

  /// Urządzenie jest na koncie, ale eWeLink nie podał klucza (np. udostępnione).
  noKey,
  other,
}

class EwelinkException extends ThermostatException {
  const EwelinkException(this.problem, super.message);

  final EwelinkProblem problem;

  static const loginNeeded = EwelinkException(
    EwelinkProblem.loginNeeded,
    'Logowanie do eWeLink wygasło. Zaloguj się ponownie.',
  );
  static const network = EwelinkException(
    EwelinkProblem.network,
    'Brak połączenia z eWeLink. Sprawdź internet i spróbuj ponownie.',
  );

  /// Pole `error` / `msg` odpowiedzi eWeLink.
  factory EwelinkException.fromReply(int error, String msg) {
    final m = msg.toLowerCase();
    if (m.contains('appid') || m.contains('sign') || m.contains('secret')) {
      return const EwelinkException(
        EwelinkProblem.credentials,
        'eWeLink nie przyjął APPID albo APP SECRET. Sprawdź, czy są przepisane w całości z dev.ewelink.cc.',
      );
    }
    return switch (error) {
      401 || 402 => loginNeeded,
      407 => const EwelinkException(
        EwelinkProblem.credentials,
        'Ten APPID nie ma uprawnień do listy urządzeń. Sprawdź swoją aplikację na dev.ewelink.cc.',
      ),
      403 || 412 => const EwelinkException(
        EwelinkProblem.limit,
        'eWeLink odmówił: wyczerpany limit zapytań tego APPID. Spróbuj później albo wpisz klucz ręcznie.',
      ),
      _ => EwelinkException(EwelinkProblem.other, 'eWeLink zgłosił błąd $error. Spróbuj ponownie za chwilę.'),
    };
  }
}

/// Zapisane konto: dane aplikacji z dev.ewelink.cc i (po zalogowaniu) tokeny.
class EwelinkSession {
  const EwelinkSession({
    required this.appId,
    required this.appSecret,
    this.region,
    this.accessToken,
    this.accessExpires,
    this.refreshToken,
    this.refreshExpires,
  });

  final String appId;
  final String appSecret;
  final String? region;
  final String? accessToken;
  final DateTime? accessExpires;
  final String? refreshToken;
  final DateTime? refreshExpires;

  /// Da się pobierać klucze bez logowania: ważny token albo ważny token odświeżania.
  bool loggedIn(DateTime now) =>
      region != null &&
      ((accessToken != null && accessExpires!.isAfter(now)) || (refreshToken != null && refreshExpires!.isAfter(now)));

  EwelinkSession withTokens({
    required String region,
    required String accessToken,
    required DateTime accessExpires,
    required String refreshToken,
    required DateTime refreshExpires,
  }) => EwelinkSession(
    appId: appId,
    appSecret: appSecret,
    region: region,
    accessToken: accessToken,
    accessExpires: accessExpires,
    refreshToken: refreshToken,
    refreshExpires: refreshExpires,
  );

  EwelinkSession withoutTokens() => EwelinkSession(appId: appId, appSecret: appSecret);

  static DateTime? _time(Object? v) => v is int ? DateTime.fromMillisecondsSinceEpoch(v) : null;

  static EwelinkSession? fromJson(Json j) {
    final id = j['appId'], secret = j['appSecret'];
    if (id is! String || secret is! String) return null;
    final base = EwelinkSession(appId: id, appSecret: secret);
    final region = j['region'], at = j['at'], rt = j['rt'];
    final atExp = _time(j['atExp']), rtExp = _time(j['rtExp']);
    if (region is! String || !_regionPattern.hasMatch(region)) return base;
    if (at is! String || rt is! String || atExp == null || rtExp == null) return base;
    return base.withTokens(
      region: region,
      accessToken: at,
      accessExpires: atExp,
      refreshToken: rt,
      refreshExpires: rtExp,
    );
  }

  Json toJson() => {
    'appId': appId,
    'appSecret': appSecret,
    'region': ?region,
    'at': ?accessToken,
    'atExp': ?accessExpires?.millisecondsSinceEpoch,
    'rt': ?refreshToken,
    'rtExp': ?refreshExpires?.millisecondsSinceEpoch,
  };

  // Bez sekretów, gdyby obiekt trafił do komunikatu błędu.
  @override
  String toString() => 'EwelinkSession(region: $region)';
}

abstract class EwelinkStore {
  Future<EwelinkSession?> read();
  Future<void> write(EwelinkSession session);
  Future<void> clear();
}

/// Ten sam szyfrowany magazyn co tokeny urządzeń (Android Keystore, na komputerze magazyn Windows).
class SecureEwelinkStore implements EwelinkStore {
  SecureEwelinkStore({FlutterSecureStorage? secure}) : _secure = secure ?? const FlutterSecureStorage();

  static const _key = 'ewelink_account';
  final FlutterSecureStorage _secure;

  @override
  Future<EwelinkSession?> read() async {
    try {
      final raw = await _secure.read(key: _key);
      return raw == null ? null : EwelinkSession.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
    } on Object {
      return null; // Uszkodzony wpis = konto niepodłączone
    }
  }

  @override
  Future<void> write(EwelinkSession session) => _secure.write(key: _key, value: jsonEncode(session.toJson()));

  @override
  Future<void> clear() => _secure.delete(key: _key);
}

/// Magazyn w pamięci - do testów i podglądu.
class MemoryEwelinkStore implements EwelinkStore {
  MemoryEwelinkStore([this.session]);

  EwelinkSession? session;

  @override
  Future<EwelinkSession?> read() async => session;
  @override
  Future<void> write(EwelinkSession session) async => this.session = session;
  @override
  Future<void> clear() async => session = null;
}

/// Sonoff z konta eWeLink: to, czego potrzebuje `POST /api/devices` huba.
class EwelinkDevice {
  const EwelinkDevice({
    required this.deviceId,
    required this.key,
    this.name,
    this.channels,
    this.channelNames = const [],
  });

  final String deviceId;

  /// `devicekey` = `localKey` w hubie.
  final String key;
  final String? name;

  /// 2-4 dla modułów wielokanałowych; null = jeden kanał albo nie wiadomo.
  final int? channels;

  /// Nazwy kanałów z eWeLink (puste = bez nazwy); pusta lista = żaden kanał nie ma nazwy.
  final List<String> channelNames;

  /// Moduły, które w `switches` zgłaszają zawsze 4 pozycje, rozpoznaje dopiero `uiid`.
  static const _channelsByUiid = {
    2: 2, 3: 3, 4: 4, 7: 2, 8: 3, 9: 4, 29: 2, 30: 3, 31: 4, 82: 2, 83: 3, 84: 4, //
    113: 2, 114: 3, 115: 4, 126: 2, 139: 2, 140: 3, 141: 4, 161: 2, 162: 3,
  };

  /// `itemData` z `/v2/device/thing`; [EwelinkProblem.noKey], gdy eWeLink nie podał poprawnego klucza.
  factory EwelinkDevice.fromItem(Json d) {
    final key = d['devicekey'];
    if (key is! String || !ewelinkKeyPattern.hasMatch(key)) {
      throw const EwelinkException(
        EwelinkProblem.noKey,
        'eWeLink nie podał klucza tego urządzenia. Jeśli ktoś je tylko udostępnił, zaloguj się na konto właściciela.',
      );
    }
    Object? at(Object? m, String k) => m is Map ? m[k] : null;
    final uiid = at(d['extra'], 'uiid');
    final switches = at(d['params'], 'switches');
    final n = _channelsByUiid[uiid] ?? (switches is List ? switches.length : 1);
    final channels = n < 2 ? null : min(n, 4);
    final tags = at(d['tags'], 'ck_channel_name');
    final names = [for (var i = 0; i < (channels ?? 0); i++) _fit(at(tags, '$i'), 32)];
    final name = _fit(d['name'], 32);
    return EwelinkDevice(
      deviceId: '${d['deviceid']}',
      key: key.toLowerCase(),
      name: name.isEmpty ? null : name,
      channels: channels,
      channelNames: names.every((n) => n.isEmpty) ? const [] : names,
    );
  }

  /// Hub mierzy nazwy w bajtach UTF-8, więc przycinamy po znakach do [bytes] bajtów.
  static String _fit(Object? v, int bytes) {
    if (v is! String) return '';
    final out = StringBuffer();
    var used = 0;
    for (final r in v.trim().runes) {
      final c = String.fromCharCode(r);
      used += utf8.encode(c).length;
      if (used > bytes) break;
      out.write(c);
    }
    return out.toString().trim();
  }

  @override
  String toString() => 'EwelinkDevice($name)';
}

/// Zapytania do eWeLink: podpis, wymiana kodu, odświeżanie tokenu, szukanie urządzenia.
class EwelinkClient {
  EwelinkClient({
    http.Client? client,
    DateTime Function()? now,
    this.gap = const Duration(milliseconds: 600),
    this.timeout = const Duration(seconds: 15),
    Random? random,
  }) : _http = client ?? http.Client(),
       now = now ?? DateTime.now,
       _random = random ?? Random.secure();

  final http.Client _http;
  final DateTime Function() now;

  /// eWeLink wymaga co najmniej 500 ms między wywołaniami z jednego adresu.
  final Duration gap;
  final Duration timeout;
  final Random _random;
  Future<void>? _turn;

  static const _alnum = 'abcdefghijklmnopqrstuvwxyz0123456789';

  String randomText(int length) =>
      String.fromCharCodes([for (var i = 0; i < length; i++) _alnum.codeUnitAt(_random.nextInt(_alnum.length))]);

  static String sign(String secret, String data) =>
      base64Encode(Hmac(sha256, utf8.encode(secret)).convert(utf8.encode(data)).bytes);

  /// Strona logowania eWeLink (hasło podaje się tam, nie w aplikacji).
  /// [redirectUrl]: strona WWW może podać własny adres powrotu; musi być wpisany na dev.ewelink.cc.
  Uri loginPage(EwelinkSession s, String state, {String redirectUrl = ewelinkRedirectUrl}) {
    final seq = '${now().millisecondsSinceEpoch}';
    return Uri.https('c2ccdn.coolkit.cc', '/oauth/index.html', {
      'state': state,
      'clientId': s.appId,
      'authorization': sign(s.appSecret, '${s.appId}_$seq'),
      'seq': seq,
      'redirectUrl': redirectUrl,
      'nonce': randomText(8),
      'grantType': 'authorization_code',
    });
  }

  static Uri _url(String region, String path, [Map<String, String>? query]) =>
      Uri.https('$region-apia.coolkit.${region == 'cn' ? 'cn' : 'cc'}', '/v2$path', query);

  /// Kolejka z odstępem [gap] - także między równoległymi wywołaniami.
  Future<void> _wait() async {
    final before = _turn;
    final mine = Completer<void>();
    _turn = mine.future;
    await before;
    Timer(gap, mine.complete);
  }

  Future<Json> _call(String method, Uri url, EwelinkSession s, {Json? body, bool signed = false}) async {
    await _wait();
    final data = body == null ? '' : jsonEncode(body);
    final req = http.Request(method, url)
      ..headers['X-CK-Appid'] = s.appId
      ..headers['X-CK-Nonce'] = randomText(8)
      ..headers['Authorization'] = signed ? 'Sign ${sign(s.appSecret, data)}' : 'Bearer ${s.accessToken}';
    if (body != null) {
      req.bodyBytes = utf8.encode(data);
      req.headers['Content-Type'] = 'application/json';
    }
    final int status;
    final Object? reply;
    try {
      final r = await _http.send(req).then(http.Response.fromStream).timeout(timeout);
      status = r.statusCode;
      reply = _decode(r.bodyBytes);
    } on Object {
      throw EwelinkException.network; // Bez treści wyjątku: bywa w niej adres z danymi
    }
    if (reply is! Map) throw EwelinkException.fromReply(status, '');
    final error = reply['error'];
    if (error is int && error != 0) throw EwelinkException.fromReply(error, '${reply['msg'] ?? ''}');
    if (status != 200) throw EwelinkException.fromReply(status, '');
    final d = reply['data'];
    return d is Map ? d.cast<String, dynamic>() : {};
  }

  static Object? _decode(List<int> bytes) {
    try {
      return jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return null;
    }
  }

  /// Dokumentacja: token dostępu 30 dni, odświeżania 60 dni; wymiana kodu podaje dokładne terminy.
  EwelinkSession _tokens(EwelinkSession s, String region, Object? at, Object? rt, Object? atExp, Object? rtExp) {
    if (at is! String || at.isEmpty || rt is! String || rt.isEmpty) {
      throw const EwelinkException(EwelinkProblem.other, 'eWeLink odpowiedział bez tokenu. Spróbuj ponownie.');
    }
    DateTime time(Object? v, int days) =>
        v is int ? DateTime.fromMillisecondsSinceEpoch(v) : now().add(Duration(days: days));
    return s.withTokens(
      region: region,
      accessToken: at,
      accessExpires: time(atExp, 30),
      refreshToken: rt,
      refreshExpires: time(rtExp, 60),
    );
  }

  /// Kod z przekierowania → tokeny. Kod jest ważny 30 s, więc od razu po jego odebraniu.
  Future<EwelinkSession> exchange(EwelinkSession s, {required String code, required String region}) async {
    if (!_regionPattern.hasMatch(region)) {
      throw const EwelinkException(EwelinkProblem.loginFailed, 'eWeLink odpowiedział nieznanym regionem konta.');
    }
    final Json d;
    try {
      d = await _call(
        'POST',
        _url(region, '/user/oauth/token'),
        s,
        signed: true,
        body: {'code': code, 'redirectUrl': ewelinkRedirectUrl, 'grantType': 'authorization_code'},
      );
    } on EwelinkException catch (e) {
      if (e.problem != EwelinkProblem.other && e.problem != EwelinkProblem.loginNeeded) rethrow;
      throw const EwelinkException(
        EwelinkProblem.loginFailed,
        'eWeLink nie przyjął kodu logowania (jest ważny tylko 30 sekund). Zaloguj się jeszcze raz.',
      );
    }
    return _tokens(s, region, d['accessToken'], d['refreshToken'], d['atExpiredTime'], d['rtExpiredTime']);
  }

  /// Nowe tokeny bez logowania. Dokumentacja dopuszcza „Token or Sign”; podpis działa też po wygaśnięciu tokenu.
  Future<EwelinkSession> refresh(EwelinkSession s) async {
    final url = _url(s.region!, '/user/refresh');
    final body = {'rt': s.refreshToken};
    Json d;
    try {
      d = await _call('POST', url, s, signed: true, body: body);
    } on EwelinkException catch (e) {
      if (e.problem == EwelinkProblem.network || e.problem == EwelinkProblem.limit) rethrow;
      try {
        d = await _call('POST', url, s, body: body);
      } on EwelinkException catch (e) {
        if (e.problem == EwelinkProblem.network || e.problem == EwelinkProblem.limit) rethrow;
        throw EwelinkException.loginNeeded;
      }
    }
    return _tokens(s, s.region!, d['at'], d['rt'], d['atExpiredTime'], d['rtExpiredTime']);
  }

  /// `itemData` urządzenia albo null, gdy konto go nie ma. Najpierw wprost po `deviceId` (lista pomija moduły
  /// innych marek niż Sonoff), potem listy wszystkich domów (tam są też urządzenia udostępnione).
  Future<Json?> find(EwelinkSession s, String deviceId) async {
    try {
      final d = await _call(
        'POST',
        _url(s.region!, '/device/thing'),
        s,
        body: {
          'thingList': [
            {'itemType': 1, 'id': deviceId},
          ],
        },
      );
      final hit = _pick(d, deviceId);
      if (hit != null) return hit;
    } on EwelinkException catch (e) {
      if (e.problem != EwelinkProblem.other) rethrow; // `other` = m.in. „nie ma takiego urządzenia”
    }
    final families = (await _call('GET', _url(s.region!, '/family'), s))['familyList'];
    final ids = [
      for (final f in (families is List ? families : const []))
        if (f is Map && f['id'] is String) f['id'] as String,
    ];
    for (final family in ids.isEmpty ? <String?>[null] : ids) {
      Object? begin;
      var got = 0;
      for (var page = 0; page < 10; page++) {
        final d = await _call(
          'GET',
          _url(s.region!, '/device/thing', {
            'num': '30',
            'familyid': ?family,
            if (begin != null) 'beginIndex': '$begin',
          }),
          s,
        );
        final hit = _pick(d, deviceId);
        if (hit != null) return hit;
        final list = d['thingList'];
        if (list is! List || list.isEmpty) break;
        got += list.length;
        final last = list.last, total = d['total'];
        final next = last is Map ? last['index'] : null;
        if (next == null || next == begin || got >= (total is int ? total : 0)) break;
        begin = next;
      }
    }
    return null;
  }

  static Json? _pick(Json data, String deviceId) {
    final list = data['thingList'];
    for (final t in (list is List ? list : const [])) {
      final d = t is Map ? t['itemData'] : null;
      if (d is Map && d['deviceid'] == deviceId) return d.cast<String, dynamic>();
    }
    return null;
  }
}
