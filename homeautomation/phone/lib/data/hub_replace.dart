// Wymiana huba (kontrakt pkt 11 „Kopia konfiguracji”): nowa płytka ma nowe id. Właściciel czyta kopię starego huba
// z `homes/{h}/hubBackups/{stary}`, wysyła ją do `POST nowy/api/backup/restore`, przepisuje `deviceIndex/{id}/via`
// i inne odwołania do id starego huba w domu, a na końcu usuwa stary hub z domu. Sceny i automatyki nowy hub
// pobiera sam z `homes/{h}/scenes|automations` (uzgadnianie co 5 min) - tu tylko podmiana id w ich treści.
// Kopia zawiera tokeny i hasła urządzeń: nic z niej nie trafia do dziennika ani na ekran poza id, nazwą i typem.

import 'dart:convert';

import '../models/firmware.dart' show compareVersions;
import '../models/json_utils.dart';
import 'backup_key.dart';
import 'cloud_store.dart';
import 'errors.dart';
import 'hub_api.dart';
import 'hub_tunnel.dart';

/// Najwięcej, ile hub przyjmuje w `POST /api/backup/restore` (rozmiar po odszyfrowaniu).
const hubRestoreMaxBytes = 1280 * 1024;

/// To samo w hubie starszym niż [hubRestoreBigSince].
const hubRestoreOldMaxBytes = 64 * 1024;
const hubRestoreBigSince = '0.3.56';

String _kb(int bytes) => '${(bytes / 1024).ceil()} kB';

/// Dlaczego kopii [data] nie da się wysłać; null = zmieści się. [remote] = przez internet.
String? restoreSizeProblem(Json data, {required bool remote}) {
  final body = jsonEncode(data);
  final size = utf8.encode(body).length;
  if (size > hubRestoreMaxBytes) return 'Kopia ma ${_kb(size)}, a hub przyjmuje najwyżej ${_kb(hubRestoreMaxBytes)}.';
  if (remote && !HubTunnel.fits('POST', '/api/backup/restore', body: body)) {
    return 'Kopia ma ${_kb(size)} - za dużo, żeby przesłać ją przez internet. Zrób to w domu, w tej samej sieci co '
        'nowy hub.';
  }
  return null;
}

/// Urządzenie z kopii - bez poświadczeń.
typedef BackupDevice = ({String id, String? name, String? adapter, String? type});

/// Kopia konfiguracji huba z chmury: `{"ts","fw","data"}` albo zaszyfrowana `{"ts","fw","enc","next"?}`.
class HubBackup {
  const HubBackup({required this.hubId, required this.data, this.at, this.fw, this.boxes = const {}});

  final String hubId;

  /// Kopia v1 do wysłania hubowi (z poświadczeniami - nie pokazywać).
  final Json data;
  final DateTime? at;
  final String? fw;

  /// Zaszyfrowana treść: kid klucza → szyfrogram. [data] jest wtedy puste do czasu [unlock].
  final Map<String, String> boxes;

  bool get locked => data.isEmpty && boxes.isNotEmpty;

  /// Ta sama kopia odszyfrowana; null = to nie ten klucz.
  Future<HubBackup?> unlock(BackupKey key) async {
    final box = boxes[key.kid];
    if (box == null) return null;
    return HubBackup(hubId: hubId, data: (await key.open(hubId, box)).data, at: at, fw: fw);
  }

  List<BackupDevice> get devices {
    final d = data['devices'];
    if (d is! Map) return const [];
    return [
      for (final e in d.entries)
        if (e.value is Map)
          (
            id: '${e.key}',
            name: (e.value as Map)['name'] is String ? (e.value as Map)['name'] as String : null,
            adapter: (e.value as Map)['adapter'] is String ? (e.value as Map)['adapter'] as String : null,
            type: (e.value as Map)['type'] is String ? (e.value as Map)['type'] as String : null,
          ),
    ]..sort((a, b) => a.id.compareTo(b.id));
  }

  /// Zegarki i piloty z kluczami; null = kopia huba sprzed 0.3.56, bez tej części.
  int? get remotes => data['remotes'] is Map ? (data['remotes'] as Map).length : null;

  /// Rozmiar treści `restore` (UTF-8).
  int get bytes => utf8.encode(jsonEncode(data)).length;

  static HubBackup? fromJson(String hubId, Object? j) {
    if (j is! Map) return null;
    final data = j['data'];
    final boxes = <String, String>{
      if (data is! Map)
        for (final e in [j['enc'], j['next']])
          if (e is Map && e['v'] == 2 && e['kid'] is String && e['box'] is String)
            e['kid'] as String: e['box'] as String,
    };
    if (data is! Map && boxes.isEmpty) return null;
    final ts = j['ts'];
    return HubBackup(
      hubId: hubId,
      data: data is Map ? data.cast<String, dynamic>() : const {},
      boxes: boxes,
      at: ts is num ? DateTime.fromMillisecondsSinceEpoch((ts < 1e11 ? ts * 1000 : ts).toInt()) : null,
      fw: j['fw'] is String ? j['fw'] as String : null,
    );
  }
}

/// Wynik `POST /api/backup/restore`: `{"ok":true,"devices":n,"config":bool,"scenes":n,"automations":n,"skipped":{…}}`.
class HubRestoreResult {
  const HubRestoreResult({
    this.devices = 0,
    this.config = false,
    this.remotes = 0,
    this.skipped = const {},
    this.backupKey,
  });

  final int devices;
  final bool config;

  /// Zegarki i piloty przyjęte z kluczami - działają bez parowania (0 także w hubie sprzed 0.3.56).
  final int remotes;

  /// Pominięte: id → powód (`adapter`, `host`, `token`, `too_many_devices`…); zegarki i piloty jako `remote:<id>`.
  final Map<String, String> skipped;

  /// Co hub zrobił z kluczem z kopii: `adopted`, `same`, `kept`, `local_only`, `invalid`; null = nie zna kluczy.
  final String? backupKey;

  factory HubRestoreResult.fromJson(Json j) => HubRestoreResult(
    devices: j['devices'] is num ? (j['devices'] as num).toInt() : 0,
    config: j['config'] == true,
    remotes: j['remotes'] is num ? (j['remotes'] as num).toInt() : 0,
    backupKey: j['backupKey'] is String ? j['backupKey'] as String : null,
    skipped: {
      if (j['skipped'] is Map)
        for (final e in (j['skipped'] as Map).entries) '${e.key}': '${e.value}',
    },
  );
}

/// Powód pominięcia urządzenia przy przywracaniu, po polsku.
String describeRestoreSkip(String reason) => switch (reason) {
  'adapter' => 'nieznany rodzaj urządzenia',
  'host' => 'zły adres',
  'token' => 'brak tokenu węzła',
  'too_many_devices' => 'hub ma już 30 urządzeń',
  'unsupported' => 'hub tego jeszcze nie obsługuje',
  // Zegarki i piloty.
  'slot' => 'jego numer ma w tym hubie inny zegarek albo pilot',
  'key' || 'fields' => 'uszkodzony wpis w kopii',
  'too_many' => 'hub ma już 16 zegarków i pilotów',
  _ => reason,
};

extension HubBackupApi on HubApi {
  /// `POST /api/backup/restore` (token `config`). Zbyt duża kopia - błąd przed wysłaniem.
  Future<HubRestoreResult> restoreBackup(Json data, {Duration timeout = const Duration(seconds: 60)}) async {
    final problem = restoreSizeProblem(data, remote: false); // Drogę przez internet sprawdza HubTunnel
    if (problem != null) throw ThermostatException(problem);
    final size = utf8.encode(jsonEncode(data)).length;
    if (size > hubRestoreOldMaxBytes) {
      String? fw;
      try {
        fw = (await api.info()).fw;
      } on Object {
        // Bez wersji - hub sam odpowie 413.
      }
      if (fw != null && fw.isNotEmpty && compareVersions(fw, hubRestoreBigSince) < 0) {
        throw ThermostatException(
          'Nowy hub ma wersję $fw i przyjmuje kopie do ${_kb(hubRestoreOldMaxBytes)}, a ta ma ${_kb(size)}. '
          'Zaktualizuj go i spróbuj ponownie.',
        );
      }
    }
    final tooLarge = ThermostatException(
      'Kopia ma ${_kb(size)} - to za dużo dla tej wersji huba. Zaktualizuj go (co najmniej do $hubRestoreBigSince) '
      'i spróbuj ponownie.',
    );
    final Object? j;
    try {
      j = await api.request('POST', '/api/backup/restore', body: data, timeout: timeout);
    } on ThermostatException catch (e) {
      if (e.message.contains('HTTP 413')) throw tooLarge;
      if (e.message.contains('HTTP 400')) {
        throw const ThermostatException('Hub nie przyjął kopii (zły format albo wersja kopii).');
      }
      rethrow;
    }
    if (j is Map && j['ok'] == true) return HubRestoreResult.fromJson(j.cast<String, dynamic>());
    final err = j is Map ? j['error'] : null;
    if (err == 'too_large') throw tooLarge;
    throw ThermostatException(switch (err) {
      'json' || 'version' => 'Hub nie przyjął kopii (zły format albo wersja kopii).',
      'sensitive_off' || 'busy' => describeApiError(err as String),
      'forbidden' => 'Brak uprawnień - potrzebny pełny dostęp (config) do nowego huba.',
      _ => 'Hub nie przyjął kopii${err == null ? '' : ' ($err)'}.',
    });
  }
}

/// Podmienia każdą wartość tekstową równą [from] na [to] (id są unikalne, np. `hub-51e96c`); klucze map bez zmian.
/// Zwraca nową wartość i liczbę podmian.
(Object?, int) replaceIdDeep(Object? v, String from, String to) {
  if (v is String) return v == from ? (to, 1) : (v, 0);
  if (v is List) {
    var n = 0;
    final out = [
      for (final x in v)
        () {
          final (y, c) = replaceIdDeep(x, from, to);
          n += c;
          return y;
        }(),
    ];
    return (out, n);
  }
  if (v is Map) {
    var n = 0;
    final out = <String, Object?>{};
    for (final e in v.entries) {
      final (y, c) = replaceIdDeep(e.value, from, to);
      n += c;
      out['${e.key}'] = y;
    }
    return (out, n);
  }
  return (v, 0);
}

/// Co przepisano w chmurze.
class HubReplaceReport {
  int via = 0;
  int dashboards = 0;
  int automations = 0;
  int scenes = 0;
  int remotes = 0;
  int access = 0;

  @override
  String toString() =>
      'via: $via, pulpity: $dashboards, automatyki: $automations, sceny: $scenes, piloty: $remotes, dostęp: $access';
}

/// Przepisanie domu ze starego huba na nowy (właściciel - `.write` na `homes/{h}`).
class HubReplace {
  HubReplace({required this.store, required this.homeId, required this.uid, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final CloudStore store;
  final String homeId;
  final String uid;
  final DateTime Function() _clock;

  String get _home => 'homes/$homeId';

  /// Kopia starego huba (czyta tylko właściciel); null - hub jej nie zapisał.
  Future<HubBackup?> backup(String hubId) async =>
      HubBackup.fromJson(hubId, await store.read('$_home/hubBackups/$hubId'));

  /// Urządzenia domu za hubem [hubId] (`deviceIndex/{id}/via`).
  Future<List<String>> devicesVia(String hubId) async {
    final j = toJsonObject(await store.read('$_home/deviceIndex')) ?? const {};
    return [
      for (final e in j.entries)
        if (e.value is Map && (e.value as Map)['via'] == hubId) e.key,
    ]..sort();
  }

  /// Urządzenia do przypisania nowemu hubowi: `via` == stary oraz [also] (urządzenia z kopii i z listy nowego huba),
  /// o ile są w `deviceIndex`, nie są hubem i nie mają już `via` == [to]. Zdarzało się, że urządzenie huba miało
  /// w `deviceIndex` puste albo inne `via` (np. zegar z własnym kontem chmury, czujnik Bluetooth) - wtedy nowy hub
  /// dostawał 401 przy zapisie lustra (2026-12-11, hub-51e96c → hub-885188).
  Future<List<String>> devicesToMove(String from, String to, {Iterable<String> also = const []}) async {
    final j = toJsonObject(await store.read('$_home/deviceIndex')) ?? const {};
    final extra = also.toSet();
    return [
      for (final e in j.entries)
        if (e.value is Map &&
            (e.value as Map)['type'] != 'hub' &&
            (e.value as Map)['via'] != to &&
            ((e.value as Map)['via'] == from || extra.contains(e.key)))
          e.key,
    ]..sort();
  }

  /// `via` urządzeń starego huba (i [also]) → nowy, jedną operacją. Bez tego nowy hub nie pisze lustra i nie wykonuje
  /// poleceń (sprawdza `via` co 5 min).
  Future<int> rewriteVia(String from, String to, {Iterable<String> also = const []}) async {
    final ids = await devicesToMove(from, to, also: also);
    if (ids.isEmpty) return 0;
    await store.update('$_home/deviceIndex', {for (final id in ids) '$id/via': to});
    return ids.length;
  }

  /// Pozostałe odwołania do id starego huba: pulpity (wspólne i moje prywatne w tym domu), automatyki i sceny
  /// (z nowym `updatedAt`, żeby hub wziął zmienioną wersję), piloty / zegarki (`hub`), wyjątki dostępu domowników.
  Future<HubReplaceReport> rewriteReferences(String from, String to, {HubReplaceReport? report}) async {
    final r = report ?? HubReplaceReport();
    final now = _clock().millisecondsSinceEpoch;

    Future<int> children(String path, {bool bump = false}) async {
      final j = toJsonObject(await store.read(path).catchError((_) => null)) ?? const {};
      final changes = <String, Object?>{};
      for (final e in j.entries) {
        final (v, n) = replaceIdDeep(e.value, from, to);
        if (n == 0) continue;
        changes[e.key] = bump && v is Map && v.containsKey('updatedAt') ? {...v, 'updatedAt': now} : v;
      }
      if (changes.isNotEmpty) await store.update(path, changes);
      return changes.length;
    }

    r.dashboards += await children('$_home/dashboards');
    r.dashboards += await children('users/$uid/dashboards/$homeId');
    r.automations += await children('$_home/automations', bump: true);
    r.scenes += await children('$_home/scenes', bump: true);
    r.remotes += await children('$_home/remotes');
    // Dostęp domowników: wyjątek dla starego huba przechodzi na nowy (gdy nowy go jeszcze nie ma).
    final access = toJsonObject(await store.read('$_home/access').catchError((_) => null)) ?? const {};
    final grants = <String, Object?>{};
    for (final e in access.entries) {
      final m = e.value;
      if (m is Map && m[from] is String && !m.containsKey(to)) grants['${e.key}/$to'] = m[from];
    }
    if (grants.isNotEmpty) await store.update('$_home/access', grants);
    r.access += grants.length;
    return r;
  }

  /// Koniec wymiany: stary hub znika z domu (`deviceIndex`, lustro, konto), opcjonalnie jego kopia.
  Future<void> forgetOld(String hubId, {required bool deleteBackup}) async {
    final accounts = toJsonObject(await store.read('$_home/deviceAccounts').catchError((_) => null)) ?? const {};
    await store.update(_home, {
      'deviceIndex/$hubId': null,
      'devices/$hubId': null,
      for (final e in accounts.entries)
        if (e.value == hubId) 'deviceAccounts/${e.key}': null,
      if (deleteBackup) 'hubBackups/$hubId': null,
    });
  }
}
