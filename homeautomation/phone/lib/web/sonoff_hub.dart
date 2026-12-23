// Polecenia eWeLink dla huba przez bazę w chmurze: szyfrowane polecenie w `commands`, przebieg i wynik w węźle
// `devices/{hub}/ewelink` (API.md pkt 11, hub od 0.3.65).

import 'dart:async';

import '../controllers/device_controller.dart';
import '../data/cloud_connection.dart';
import '../data/cloud_store.dart';
import '../data/errors.dart';
import '../models/json_utils.dart';
import 'hub_seal.dart';
import 'web_sonoffs.dart';

const sonoffHubVersion = '0.3.65';

class CloudSonoffHub extends SonoffHub {
  CloudSonoffHub({
    required this.hub,
    required this.store,
    required this.homeId,
    this.loginLimit = const Duration(seconds: 100),
    this.shortLimit = const Duration(seconds: 60),
  }) {
    _subs
      ..add(
        store.watch('$_path/ewelink').listen((v) {
          _node = toJsonObject(v);
          _known = true;
          _changes.add(null);
        }, onError: (_) {}),
      )
      ..add(
        store.watch('$_path/info/fw').listen((v) {
          _fw = v is String ? v : null;
          _changes.add(null);
        }, onError: (_) {}),
      )
      ..add(store.watch('.info/serverTimeOffset').listen((v) => _offset = v is num ? v.toInt() : 0, onError: (_) {}));
  }

  final DeviceController<Object?, Object?> hub;
  final CloudStore store;
  final String homeId;

  /// Ile czekamy na listę z konta (wymiana kodu, kilka domów, szukanie w sieci).
  final Duration loginLimit;
  final Duration shortLimit;

  final _subs = <StreamSubscription<Object?>>[];
  final _changes = StreamController<void>.broadcast(sync: true);
  Json? _node;
  bool _known = false;
  String? _fw;
  int _offset = 0;

  /// Hub trzyma klucze z konta - po skończeniu trzeba kazać mu je zapomnieć.
  bool _open = false;

  String get _path => cloudDevicePath(homeId, hub.device.id);

  @override
  Stream<void> get changes => _changes.stream;

  @override
  bool get known => _known;

  @override
  String? get unavailable {
    if (!_known || (_node?['v'] == 1 && HubKey.fromJson(_node!) != null)) return null;
    return 'Dodawanie, usuwanie i wymiana kluczy ze strony działają od wersji huba $sonoffHubVersion'
        '${_fw == null ? '' : ', a Twój ma $_fw'}. Zaktualizuj hub w aplikacji HomeAutomation.';
  }

  final _waits = <_Wait>{};
  bool _disposed = false;

  static const _lost = HubSilentException(
    'Hub nie odpowiedział na czas. Sprawdź listę Sonoffów, zanim spróbujesz jeszcze raz.',
  );

  Future<Json> _run(Json content, {required Duration limit, void Function(Json node)? onNode}) async {
    if (!hub.live) throw const ThermostatException('Hub jest offline. Spróbuj, gdy wróci do internetu.');
    if (unavailable != null) throw ThermostatException(unavailable!);
    final before = HubKey.fromJson(_node ?? const {})?.kid;
    try {
      return await _once(content, limit, onNode);
    } on _OldKey {
      // Hub właśnie zmienił klucz (restart albo koniec poprzedniej sesji) - czekamy na nowy i ponawiamy raz.
      try {
        await _until((n) => HubKey.fromJson(n)?.kid != before, const Duration(seconds: 5)).result;
      } on HubSilentException {
        // próbujemy z tym, który jest
      }
      try {
        return await _once(content, limit, onNode);
      } on _OldKey {
        throw const ThermostatException('Hub zmienił klucz w trakcie. Spróbuj jeszcze raz.');
      }
    }
  }

  Future<Json> _once(Json content, Duration limit, void Function(Json node)? onNode) async {
    final key = HubKey.fromJson(_node ?? const {});
    if (key == null) throw const ThermostatException('Hub nie podał jeszcze swojego klucza. Spróbuj za chwilę.');
    final id = newSealId();
    final sealed = await sealForHub(
      key,
      hubId: hub.device.id,
      id: id,
      ts: (DateTime.now().millisecondsSinceEpoch + _offset) ~/ 1000,
      content: content,
    );
    // Wynik może przyjść przed potwierdzeniem polecenia, więc słuchamy od razu.
    final result = _until((n) {
      if (n['req'] != id) return false;
      onNode?.call(n);
      return n['ok'] is bool;
    }, limit);
    final r = await hub.sendJson({'ewelink': sealed});
    final refused = r.errors['ewelink'];
    if (refused != null) result.drop();
    if (refused == 'key') throw const _OldKey();
    if (refused != null) throw ThermostatException(_refusal(refused));
    // Bez potwierdzenia (`_`) polecenie i tak mogło dojść - rozstrzyga węzeł z wynikiem.
    final node = await result.result;
    if (node['ok'] == true) return node;
    if (node['error'] == 'not_found') throw const _NotFound();
    throw ThermostatException(_failure(node));
  }

  /// Pierwszy stan węzła spełniający [ok], także bieżący.
  _Wait _until(bool Function(Json) ok, Duration limit) {
    if (_disposed) throw _lost;
    final w = _Wait(limit, onEnd: _waits.remove);
    void check() {
      final n = _node;
      if (n != null && !w.ended && ok(n)) w.finish(n);
    }

    _waits.add(w);
    w.sub = _changes.stream.listen((_) => check());
    check();
    return w;
  }

  static String _refusal(String code) => switch (code) {
    'forbidden' => 'Sonoffy dodaje i usuwa tylko właściciel domu.',
    'time' =>
      'Zegar huba albo tego komputera źle chodzi, dlatego hub odrzucił polecenie. Popraw czas i spróbuj ponownie.',
    'busy' => 'Hub jest zajęty innym poleceniem albo aktualizacją. Spróbuj za chwilę.',
    'memory' => 'Hub jest teraz zbyt zajęty. Spróbuj ponownie za minutę.',
    _ => 'Hub nie przyjął polecenia ($code). Spróbuj jeszcze raz.',
  };

  static String _failure(Json n) {
    if (n['error'] == 'ewelink') {
      if (n['step'] != 'token') {
        return 'eWeLink zalogował, ale odmówił podania listy urządzeń (błąd ${n['detail'] ?? '?'}). Spróbuj za chwilę.';
      }
      return n['detail'] == 405
          ? 'Kod wygasł, zaloguj się jeszcze raz.'
          : 'eWeLink nie przyjął logowania (błąd ${n['detail'] ?? '?'}). Zaloguj się jeszcze raz, a jeśli to się '
                'powtórzy, sprawdź APPID i APP SECRET.';
    }
    return switch (n['error']) {
      'network' => 'Hub nie połączył się z eWeLink. Spróbuj jeszcze raz za chwilę.',
      'memory' => 'Hub jest teraz zbyt zajęty. Spróbuj ponownie za minutę.',
      'empty' => 'Na tym koncie nie ma Sonoffów, a hub nie widzi żadnego w sieci.',
      'decrypt' => 'Hub nie odczytał polecenia. Odśwież stronę i spróbuj jeszcze raz.',
      final code => 'Hub zgłosił błąd (${code ?? 'nieznany'}). Spróbuj jeszcze raz.',
    };
  }

  static String? _result(Object? code) => switch (code) {
    'ok' => null,
    'no_key' => 'eWeLink nie podał klucza tego urządzenia.',
    'not_lan' => 'Hub nie widzi go w sieci. Włącz „Kontrolę LAN” w aplikacji eWeLink i sprawdź zasilanie.',
    'too_many_devices' => 'Hub ma już 30 urządzeń i więcej nie przyjmie.',
    'name' => 'Hub nie przyjął nazwy.',
    'fields' => 'Hub nie przyjął kanałów.',
    'deviceId' || 'localKey' => 'eWeLink podał dane, których hub nie rozumie.',
    'key' => 'Dodany, ale klucz nie pasuje. Pobierz nowy klucz.',
    'offline' => 'Dodany, ale na razie nie odpowiada w sieci.',
    'no_channel' => 'Dodany, ale hub nie zna tego modelu.',
    null => 'Hub nie odpowiedział w sprawie tego urządzenia.',
    _ => 'Hub zgłosił błąd ($code).',
  };

  /// Te wyniki znaczą, że urządzenie jest już w hubie.
  static const _added = {'ok', 'key', 'offline', 'no_channel'};

  static List<AccountSonoff> _devices(Json node) {
    final all = node['devices'];
    return [
      for (final e in (all is Map ? all : const {}).entries)
        if (e.value is Map) _device('${e.key}', (e.value as Map).cast<String, dynamic>()),
    ];
  }

  static AccountSonoff _device(String id, Json j) => AccountSonoff(
    deviceId: id,
    name: j['name'] is String ? fitBytes(j['name'] as String, sonoffNameBytes) : '',
    channels: j['channels'] is num ? (j['channels'] as num).toInt() : 1,
    channelNames: [
      for (final n in (j['channelNames'] is List ? j['channelNames'] as List : const []))
        n is String ? fitBytes(n, channelNameBytes) : '',
    ],
    hasKey: j['key'] == true,
    added: j['added'] == true,
    lan: j['lan'] == true,
  );

  @override
  Future<List<AccountSonoff>> login(SonoffLogin data, {void Function(LoginStage)? onStage}) async {
    _open = true;
    final node = await _run(
      {
        'op': 'login',
        'appId': data.appId,
        'sign': data.sign,
        'code': data.code,
        'region': data.region,
        'redirectUrl': data.redirectUrl,
      },
      limit: loginLimit,
      onNode: (n) => switch (n['phase']) {
        'login' => onStage?.call(LoginStage.login),
        'list' => onStage?.call(LoginStage.list),
        _ => null,
      },
    );
    return _devices(node);
  }

  @override
  Future<List<AccountSonoff>> scan() async => _devices(await _run({'op': 'scan'}, limit: shortLimit));

  @override
  Future<Map<String, SonoffResult>> add(List<AccountSonoff> picked) async {
    final node = await _run({
      'op': 'add',
      'devices': [
        for (final p in picked)
          {
            'deviceId': p.deviceId,
            // Przy samej wymianie klucza nazwy zostają takie, jakie są w hubie.
            if (!p.added) ...{
              if (p.name.isNotEmpty) 'name': p.name,
              if (p.channels > 1) ...{
                'channels': p.channels,
                if (p.channelNames.any((n) => n.isNotEmpty)) 'channelNames': p.channelNames,
              },
            },
          },
      ],
    }, limit: shortLimit);
    final all = node['devices'];
    return {
      for (final p in picked)
        p.deviceId: () {
          final d = all is Map ? all[p.deviceId] : null;
          final code = d is Map ? d['result'] : null;
          return (inHub: _added.contains(code), problem: _result(code));
        }(),
    };
  }

  @override
  Future<void> remove(String id) async {
    try {
      await _run({
        'op': 'remove',
        'ids': [id],
      }, limit: shortLimit);
    } on _NotFound {
      // Usunięte już wcześniej, np. w aplikacji - zostaje sprzątnięcie bazy
    }
  }

  @override
  Future<void> end() async {
    if (!_open) return;
    _open = false;
    // Bez czekania na wynik: przejście do innego działu zamyka tę usługę od razu, a polecenie ma i tak dojść.
    try {
      final key = HubKey.fromJson(_node ?? const {});
      if (key == null || !hub.live) return;
      await hub.sendJson({
        'ewelink': await sealForHub(
          key,
          hubId: hub.device.id,
          id: newSealId(),
          ts: (DateTime.now().millisecondsSinceEpoch + _offset) ~/ 1000,
          content: const {'op': 'end'},
        ),
      });
    } on Object {
      // Hub i tak zapomina klucze sam po 15 minutach
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final w in _waits.toList()) {
      w.fail();
    }
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    unawaited(_changes.close());
  }
}

/// Oczekiwanie na stan węzła, które da się porzucić bez zostawiania licznika.
class _Wait {
  _Wait(Duration limit, {required this.onEnd}) {
    // Wynik może przyjść, gdy nikt jeszcze na niego nie czeka.
    unawaited(result.then<void>((_) {}, onError: (_) {}));
    _timer = Timer(limit, fail);
  }

  final void Function(_Wait) onEnd;
  final _done = Completer<Json>();
  StreamSubscription<void>? sub;
  late final Timer _timer;
  bool ended = false;

  Future<Json> get result => _done.future;

  void finish(Json node) {
    if (ended) return;
    drop();
    _done.complete(node);
  }

  void fail() {
    if (ended) return;
    drop();
    _done.completeError(CloudSonoffHub._lost);
  }

  void drop() {
    ended = true;
    _timer.cancel();
    unawaited(sub?.cancel());
    onEnd(this);
  }
}

class _OldKey implements Exception {
  const _OldKey();
}

class _NotFound extends ThermostatException {
  const _NotFound() : super('Hub nie zna już tego urządzenia.');
}
