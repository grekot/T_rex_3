// Automatyki na stronie: tylko przez chmurę. Hub nie potwierdza tą drogą pojedynczej reguły, więc strona mówi
// osobno, co jest w bazie, a co wiadomo o hubie.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/automation_store.dart';
import '../data/cloud_store.dart';
import '../data/errors.dart';
import '../models/hub.dart';
import '../models/hub_weather.dart';

/// Co wiadomo o ostatnim zapisie.
enum SyncKind {
  /// Zapisane w bazie, czekamy na hub.
  waiting,

  /// Hub offline: pobierze zmiany po powrocie.
  offline,

  /// Hub nie odpowiedział na polecenie albo je odrzucił.
  noAnswer,

  /// Hub dostał polecenie, ale nic nie potwierdza, że przyjął samą regułę.
  unconfirmed,

  /// Liczba reguł wykonywanych przez hub zmieniła się zgodnie z zapisem.
  confirmed,

  /// Hub pominął regułę.
  rejected,

  /// W bazie jest już inna wersja (nowsza z huba albo z telefonu).
  replaced,
}

typedef SyncNote = ({SyncKind kind, String text});

class WebAutomations extends HubAutomations {
  WebAutomations({
    required super.hub,
    required CloudStore super.store,
    required String super.homeId,
    super.clock,
    this.storeTimeout = const Duration(seconds: 15),
    this.gather = const Duration(milliseconds: 400),
    this.settleTime = const Duration(seconds: 25),
    this.step = const Duration(seconds: 1),
  });

  final Duration storeTimeout;

  /// Kilka stosów jednej automatyki zapisuje się po kolei - hub dostaje jedno polecenie na koniec.
  final Duration gather;

  /// Ile czekamy, aż hub pobierze reguły i odeśle nowy stan.
  final Duration settleTime;
  final Duration step;

  /// Wynik ostatniego zapisu; null = nic nie zapisano od otwarcia strony.
  final note = ValueNotifier<SyncNote?>(null);

  /// Rośnie, gdy po zapisie wiadomo już wszystko, co da się wiedzieć (lista czyta się od nowa).
  final settled = ValueNotifier<int>(0);

  /// Włączone reguły w bazie przy ostatnim odczycie.
  int? _enabledInCloud;

  /// Moje zapisy: id → `updatedAt`, null = usunięta.
  final _mine = <String, int?>{};
  final _names = <String, String>{};

  /// O tej wersji cudzej zmiany już ostrzegliśmy: id → jej `updatedAt`.
  final _warned = <String, int?>{};

  /// Od pierwszego zapisu serii: ile reguł liczyła baza i ilu brakowało w hubie.
  ({int cloud, int? missing, int at})? _before;
  final _batch = <String>{};
  Timer? _timer;
  int _run = 0;
  bool _disposed = false;

  String get _path => 'homes/$homeId/automations';

  /// Ile włączonych reguł hub naprawdę wykonuje (`automations` w State: bez wyłączonych i bez błędnych).
  int? get _running {
    final n = hub.stateJson?['automations'];
    return n is num ? n.toInt() : null;
  }

  /// Ilu włączonych reguł z bazy hub nie wykonuje; null = nie wiadomo (hub offline, zmiany w drodze).
  int? get missing {
    final run = _running, cloud = _enabledInCloud;
    if (!hub.live || run == null || cloud == null || _busy) return null;
    return cloud > run ? cloud - run : 0;
  }

  bool get _busy => _timer != null || note.value?.kind == SyncKind.waiting;

  Future<T> _io<T>(Future<T> Function() f, {required String slow}) async {
    try {
      return await f().timeout(storeTimeout);
    } on TimeoutException {
      throw ThermostatException(slow);
    } on ThermostatException {
      rethrow;
    } on Object catch (e) {
      throw ThermostatException(
        '$e'.toLowerCase().contains('permission')
            ? 'Baza odmówiła dostępu. Automatyki przez internet widzi i zmienia tylko właściciel domu.'
            : 'Błąd połączenia z bazą. Sprawdź internet i spróbuj jeszcze raz.',
      );
    }
  }

  @override
  Future<AutomationsInfo> load() async {
    final info = await _io(super.load, slow: 'Baza nie odpowiada. Sprawdź internet i odśwież listę.');
    _enabledInCloud = info.items.where((a) => a.enabled).length;
    final state = hub.stateJson, sun = HubAstro.fromJson(state?['astro']);
    return AutomationsInfo(
      items: info.items,
      blocks: hubBlocks(state),
      sunrise: sun?.sunrise,
      sunset: sun?.sunset,
      timeKnown: state?['timeKnown'] != false,
    );
  }

  /// Wersja w bazie przed moim zapisem; rzuca, gdy ktoś ją zmienił od odczytu.
  Future<int?> _check(String id, String name, int? known) async {
    final j = toJsonObject(
      await _io(
        () => store!.read('$_path/$id'),
        slow: 'Baza nie odpowiada, nic nie zapisano. Sprawdź internet i spróbuj jeszcze raz.',
      ),
    );
    final at = j?['updatedAt'] is num ? (j!['updatedAt'] as num).toInt() : null;
    // Moja wersja liczy się także wtedy, gdy baza nie zdążyła potwierdzić zapisu.
    bool same(int? v) => at == v && (j != null || v == null);
    if (!same(known) &&
        !(_mine.containsKey(id) && same(_mine[id])) &&
        !(_warned.containsKey(id) && _warned[id] == at)) {
      _warned[id] = at;
      throw ThermostatException(
        j == null
            ? '„$name” usunięto w międzyczasie w innym miejscu. Nic nie zapisano. Zapisz jeszcze raz, żeby ją przywrócić.'
            : '„$name” zmieniono w międzyczasie w innym miejscu (telefon, druga karta). Nic nie zapisano. '
                  'Zapisz jeszcze raz, żeby zastąpić tamtą wersję swoją.',
      );
    }
    return at;
  }

  void _start() {
    _timer?.cancel();
    final cloud = _enabledInCloud ?? 0, run = _running;
    _before ??= (
      cloud: cloud,
      missing: run == null || run > cloud ? null : cloud - run,
      at: DateTime.now().millisecondsSinceEpoch,
    );
  }

  void _wrote(String id, String name) {
    _names[id] = name;
    _batch.add(id);
    _warned.remove(id);
    note.value = (kind: SyncKind.waiting, text: 'Zapisane w chmurze. Czekam, aż hub pobierze zmiany…');
    _timer?.cancel();
    _timer = Timer(gather, () => unawaited(_settle()));
  }

  static const _unsure =
      'Baza nie potwierdziła zapisu. Zmiana może jeszcze dojść, gdy wróci internet i ta strona będzie otwarta. '
      'Odśwież listę i sprawdź.';

  @override
  Future<void> save(Automation a) async {
    final at = await _check(a.id, a.name, a.updatedAt);
    // Zegar tego komputera może się spóźniać, a wygrywa nowszy zapis.
    var now = clock().millisecondsSinceEpoch;
    if (at != null && at >= now) now = at + 1;
    _start();
    _mine[a.id] = now;
    await _io(() => store!.write('$_path/${a.id}', a.toJson(updatedAt: now)), slow: _unsure);
    _wrote(a.id, a.name);
  }

  @override
  Future<void> remove(String id) async {
    final j = toJsonObject(await _io(() => store!.read('$_path/$id'), slow: 'Baza nie odpowiada, nic nie usunięto.'));
    final name = j?['name'] is String ? j!['name'] as String : id;
    _start();
    await _io(() => store!.write('$_path/$id', null), slow: _unsure);
    _mine[id] = null;
    _wrote(id, name);
  }

  Future<void> _settle() async {
    final run = ++_run, before = _before!;
    _timer = null;
    bool stale() => _disposed || run != _run || _timer != null;
    void done(SyncKind kind, String text) {
      if (stale()) return;
      _before = null;
      _batch.clear();
      note.value = (kind: kind, text: text);
      settled.value++;
    }

    if (!hub.live) {
      return done(
        SyncKind.offline,
        'Zapisane w chmurze, ale hub jest offline. Pobierze zmiany, gdy wróci do internetu. Do tego czasu działa '
        'po staremu, a czy przyjmie zmiany, jeszcze nie wiadomo.',
      );
    }
    final r = await hub.sendJson({'reload': true});
    if (stale()) return;
    if (r.errors.isNotEmpty) {
      return done(
        SyncKind.noAnswer,
        'Zapisane w chmurze, ale hub nie potwierdził polecenia. Nie wiadomo, czy ma już zmiany. '
        'Sam sprawdza bazę co 5 minut.',
      );
    }

    var cloud = await _enabledNow();
    if (stale()) return;
    // Zgodna liczba reguł potwierdza zapis tylko wtedy, gdy miała się zmienić.
    bool confirmed() =>
        cloud != null && cloud != before.cloud && before.missing != null && _running == cloud - before.missing!;
    for (final end = DateTime.now().add(settleTime); !confirmed() && DateTime.now().isBefore(end);) {
      await Future<void>.delayed(step);
      if (stale()) return;
    }

    final skipped = await _skipped(before.at);
    final replaced = await _replaced();
    cloud = await _enabledNow() ?? cloud;
    if (stale()) return;
    final names = _batch.map((id) => '„${_names[id]}”').join(', ');
    final running = _running;
    if (skipped.isNotEmpty) {
      done(SyncKind.rejected, 'Hub nie przyjął zmian: ${skipped.map((id) => '„${_names[id]}”').join(', ')}. $_old');
    } else if (replaced.isNotEmpty) {
      done(
        SyncKind.replaced,
        'W bazie jest już inna, nowsza wersja: ${replaced.map((id) => '„${_names[id]}”').join(', ')}. '
        'Zapisał ją hub albo telefon i to ona działa.',
      );
    } else if (cloud != null && running != null && cloud - running > (before.missing ?? 0)) {
      done(
        SyncKind.rejected,
        'Hub nie wykonuje $names: na liście jest $cloud włączonych reguł, a hub wykonuje $running. '
        'Powód pokaże aplikacja w domu, na liście automatyk.',
      );
    } else if (confirmed()) {
      done(SyncKind.confirmed, 'Zapisane, hub ma już zmiany.');
    } else {
      done(
        SyncKind.unconfirmed,
        'Zapisane w chmurze. Hub dostał polecenie, żeby pobrać zmiany, ale przez internet nie potwierdza, '
        'że je przyjął. Pewność daje aplikacja w domu, na liście automatyk.',
      );
    }
  }

  static const _old = 'Zostaje przy tym, co miał. Reguła może być za duża albo w hubie nie ma już miejsca.';

  Future<int?> _enabledNow() async {
    try {
      final j = toJsonObject(await store!.read(_path).timeout(storeTimeout)) ?? const {};
      return _enabledInCloud = j.values.where((v) => v is Map && v['enabled'] != false).length;
    } on Object {
      return null;
    }
  }

  /// Hub wpisuje do dziennika reguły, których nie dało się odczytać (`unreadable`, w `text` ich id).
  Future<Set<String>> _skipped(int since) async {
    try {
      final log = await super.log().timeout(storeTimeout);
      // Zegary huba i komputera mogą się trochę różnić.
      final fresh = log.where((e) => e.error == 'unreadable' && e.kind == 'automation' && e.ts >= since - 60000);
      final ids = {for (final e in fresh) ...(e.text ?? '').split(',').map((s) => s.trim())};
      return _batch.intersection(ids);
    } on Object {
      return const {};
    }
  }

  Future<Set<String>> _replaced() async {
    try {
      final j = toJsonObject(await store!.read(_path).timeout(storeTimeout)) ?? const {};
      return {
        for (final id in _batch)
          if ((j[id] is Map ? (j[id] as Map)['updatedAt'] : null) != _mine[id]) id,
      };
    } on Object {
      return const {};
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    note.dispose();
    settled.dispose();
  }
}
