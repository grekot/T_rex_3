// Wywołania API huba przez chmurę (API.md pkt 11a): zaszyfrowane polecenie w `commands`, zaszyfrowana odpowiedź
// w `hubReplies`. Tylko właściciel domu. Ekrany dostają zwykłe [LocalApi], więc nie wiedzą, którą drogą idą.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/json_utils.dart';
import 'cloud_store.dart';
import 'errors.dart';
import 'local_api.dart';
import 'local_endpoint.dart';
import 'sealed_box.dart';

/// Pole `calls` w Config huba; [key] = klucz publiczny (hex).
class HubCallsInfo {
  const HubCallsInfo({required this.key, required this.enabled, this.sensitive = false});

  final String key;
  final bool enabled;

  /// Zgoda na telefony, zmianę WiFi i odtworzenie kopii.
  final bool sensitive;

  /// null = hub bez wywołań (starszy firmware).
  static HubCallsInfo? fromConfig(Object? config) {
    final j = config is Map ? config['calls'] : null;
    if (j is! Map || j['v'] != 1 || j['key'] is! String) return null;
    final key = (j['key'] as String).toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) return null;
    return HubCallsInfo(key: key, enabled: j['enabled'] == true, sensitive: j['sensitive'] == true);
  }

  /// Do porównania z ekranem huba albo drugim urządzeniem.
  String get fingerprint => [for (var i = 0; i < 16; i += 4) key.substring(i, i + 4)].join(' ');

  Uint8List get bytes =>
      Uint8List.fromList([for (var i = 0; i < 64; i += 2) int.parse(key.substring(i, i + 2), radix: 16)]);
}

/// Klucze hubów zapamiętane przy pierwszym użyciu: podmieniony klucz w bazie nie przejdzie niezauważony.
class HubKeyStore {
  HubKeyStore([SharedPreferencesAsync? prefs]) : _prefs = prefs;

  SharedPreferencesAsync? _prefs;
  SharedPreferencesAsync get _p => _prefs ??= SharedPreferencesAsync();

  // async: niedostępna pamięć to błąd w Future, a nie wyjątek przy budowaniu ekranu.
  Future<String?> read(String hubId) async => _p.getString('hubKey_$hubId');
  Future<void> write(String hubId, String key) async => _p.setString('hubKey_$hubId', key);
}

/// Hub ma inny klucz niż zapamiętany.
class HubKeyChangedException extends ThermostatException {
  const HubKeyChangedException()
    : super(
        'Hub ma nowy klucz szyfrowania. Jeśli był właśnie wymieniony albo wyczyszczony, potwierdź nowy klucz '
        'na ekranie huba.',
      );
}

class HubTunnel {
  HubTunnel({
    required this.store,
    required this.homeId,
    required this.uid,
    required this.hubId,
    HubKeyStore? keys,
    this.timeout = const Duration(seconds: 25),
  }) : keys = keys ?? HubKeyStore();

  final CloudStore store;
  final String homeId;
  final String uid;
  final String hubId;
  final HubKeyStore keys;
  final Duration timeout;

  String get _hub => 'homes/$homeId/devices/$hubId';

  /// Klucz huba z bazy, sprawdzony z zapamiętanym. Czytany przed każdym wywołaniem: przy okazji wiadomo, że jest
  /// internet - inaczej polecenie poczekałoby w przeglądarce i poszło dużo później.
  Future<HubCallsInfo> _info() async {
    final j = await store.read('$_hub/config/calls');
    final info = HubCallsInfo.fromConfig({'calls': j});
    if (info == null) {
      throw const ThermostatException('Hub nie umie jeszcze tego przez internet. Zaktualizuj hub do 0.3.66.');
    }
    if (!info.enabled) throw const ThermostatException(_disabled);
    final known = await keys.read(hubId);
    if (known == null) {
      await keys.write(hubId, info.key);
    } else if (known != info.key) {
      throw const HubKeyChangedException();
    }
    return info;
  }

  static String _plain(String method, String path, {String? id, int? tail, String? body}) =>
      jsonEncode({'method': method, 'path': path, 'id': ?id, 'tail': ?tail, 'body': ?body});

  /// Czy wywołanie zmieści się w jednej zaszyfrowanej wiadomości (z [body] ok. 48 kB: dochodzą znaki ucieczki).
  static bool fits(String method, String path, {String? body}) =>
      utf8.encode(_plain(method, path, body: body)).length <= sealedBoxMax;

  static const _disabled =
      'Konfiguracja przez internet jest wyłączona w hubie. Włączysz ją w aplikacji w sieci domowej, na ekranie huba.';

  /// Wywołanie [path] huba. Kod i treść odpowiedzi jak w API lokalnym.
  Future<({int code, String body})> call(String method, String path, {String? id, int? tail, String? body}) async {
    if (!fits(method, path, body: body)) {
      throw const ThermostatException('To za duże, żeby przesłać przez internet. Zrób to w domu, w sieci huba.');
    }
    final HubCallsInfo info;
    try {
      info = await _info().timeout(const Duration(seconds: 15));
    } on ThermostatException {
      rethrow;
    } on Object {
      throw const UnreachableException('Baza nie odpowiada. Sprawdź internet i spróbuj jeszcze raz.');
    }
    final sealed = await SealedCall.seal(hubId, info.bytes, _plain(method, path, id: id, tail: tail, body: body));
    final done = Completer<Object?>();
    String? key;
    final early = <Json>[];
    // `lastCommand` niesie tylko błędy, odpowiedź przychodzi osobno; słuchamy przed wysłaniem.
    void last(Json j) {
      if (key == null) return early.add(j);
      if (j['key'] == key && j['ok'] == false && !done.isCompleted) done.completeError(_refused(j['error']));
    }

    final path0 = 'commands/$homeId/$hubId';
    final subs = <StreamSubscription<Object?>>[
      store.watch('$_hub/lastCommand').listen((v) {
        final j = toJsonObject(v);
        if (j != null) last(j);
      }, onError: (_) {}),
    ];
    final push = store.push(path0, {
      'call': {'v': 1, 'box': sealed.box},
      'ts': serverTimestamp,
      'by': uid,
    });
    try {
      final reply = await () async {
        key = await push;
        early.forEach(last);
        subs.add(
          store.watch('homes/$homeId/hubReplies/$hubId/$key').listen((v) {
            final box = v is Map ? v['box'] : null;
            if (box is String && !done.isCompleted) done.complete(box);
          }, onError: (Object e) => done.isCompleted ? null : done.completeError(e)),
        );
        return await done.future as String;
      }().timeout(timeout);
      unawaited(store.write('homes/$homeId/hubReplies/$hubId/$key', null).catchError((_) {}));
      final j = jsonDecode(sealed.open(reply)) as Map<String, dynamic>;
      return (code: j['code'] as int, body: j['body'] as String? ?? '');
    } on TimeoutException {
      // Nieodebrane polecenie wycofujemy, także to, które dopiero się zapisze.
      unawaited(push.then((k) => store.write('$path0/$k', null)).catchError((_) {}));
      throw UnreachableException(
        method == 'GET'
            ? 'Hub nie odpowiada przez internet.'
            : 'Hub nie potwierdził zmiany. Sprawdź, czy weszła, zanim spróbujesz jeszcze raz.',
      );
    } on ThermostatException {
      rethrow;
    } on FormatException {
      throw const ThermostatException('Odpowiedź huba jest uszkodzona. Spróbuj jeszcze raz.');
    } on Object {
      throw const ThermostatException(
        'Baza odrzuciła wywołanie huba. Konfiguruje tylko właściciel domu, a reguły bazy muszą być aktualne.',
      );
    } finally {
      for (final s in subs) {
        unawaited(s.cancel());
      }
    }
  }

  static ThermostatException _refused(Object? code) => switch (code) {
    'forbidden' => const ForbiddenException(),
    'disabled' => const ThermostatException(_disabled),
    'version' || 'not_supported' => const ThermostatException('Hub nie zna tego wywołania. Zaktualizuj hub.'),
    'key' => const HubKeyChangedException(),
    'expired' => const ThermostatException('Hub odebrał wywołanie za późno i go nie wykonał.'),
    'reply' => const ThermostatException('Hub wykonał polecenie, ale nie zapisał odpowiedzi. Odśwież widok.'),
    'memory' => const ThermostatException('Hub ma chwilowo za mało pamięci. Spróbuj za chwilę.'),
    final c => ThermostatException(describeApiError(c as String?)),
  };

  /// API huba albo jego własnego węzła [node].
  LocalApi api({String? node}) => LocalApi(
    LocalEndpoint('${node ?? hubId}.local'),
    client: _TunnelClient(this, node),
    timeout: const Duration(seconds: 60),
    atLeast: const Duration(seconds: 90),
  );
}

/// Zamienia żądania [LocalApi] na wywołania huba.
class _TunnelClient extends http.BaseClient {
  _TunnelClient(this.tunnel, this.node);

  final HubTunnel tunnel;
  final String? node;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request is! http.Request) throw const ThermostatException('Pliki wgrywa się w sieci domowej.');
    final path = request.url.path;
    final r = await tunnel.call(
      request.method,
      switch ((node, path)) {
        (null, _) => path,
        (final n, '/api/set') => '/api/devices/$n/set',
        (final n, _) => '/api/nodes/$n${path.substring('/api'.length)}',
      },
      id: request.url.queryParameters['id'],
      // Dziennik huba: najwięcej, ile mieści odpowiedź (API.md pkt 3c). Hub przed 0.3.67 pomija to pole.
      tail: node == null && path == '/api/log' ? 40000 : null,
      body: request.bodyBytes.isEmpty ? null : request.body,
    );
    final bytes = utf8.encode(r.body);
    return http.StreamedResponse(Stream.value(bytes), r.code, contentLength: bytes.length, request: request);
  }
}
