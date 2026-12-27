// Zakładanie klucza kopii huba i sprawdzanie, czyim kluczem hub naprawdę szyfruje (API.md pkt 11 „Klucz kopii”).
// Każdy krok można przerwać: hub trzyma dotychczasową kopię, dopóki nie dostanie dowodu, że odczytaliśmy nową.

import 'dart:async';

import '../models/json_utils.dart';
import 'backup_key.dart';
import 'cloud_store.dart';
import 'errors.dart';
import 'hub_api.dart';
import 'local_api.dart';

enum BackupSafety {
  /// Hub nie zapisał jeszcze żadnej kopii.
  none,

  /// Jawna, klucza nikt nie założył.
  plain,

  /// Zakładanie przerwane - można dokończyć.
  unfinished,

  /// Zaszyfrowana kluczem, który jest w tym telefonie.
  sealed,

  /// Zaszyfrowana, ale tego klucza tu nie ma (strona, nowy telefon).
  sealedElsewhere,

  /// Ten telefon ma potwierdzony klucz, a hub szyfruje innym.
  foreign,

  /// Ten telefon ma potwierdzony klucz, a w chmurze znów leży jawna kopia (np. starszy firmware).
  plainAgain,
}

/// Co leży w `homes/{h}/hubBackups/{hub}` - bez pobierania samej kopii.
typedef BackupInCloud = ({String? enc, String? next, bool plain, DateTime? at});

/// Jawna kopia huba, którego nie ma już w domu.
typedef OldBackup = ({String hubId, String? name, DateTime? at});

class BackupKeySetup {
  BackupKeySetup({
    required this.store,
    required this.homeId,
    required this.hubId,
    required this.keys,
    this.api,
    this.poll = const Duration(seconds: 2),
    this.patience = const Duration(minutes: 3),
  });

  final CloudStore store;
  final String homeId;
  final String hubId;
  final BackupKeyStore keys;

  /// Hub w sieci domowej; null = klucza nie da się teraz zmienić.
  final LocalApi? api;
  final Duration poll, patience;

  String get _node => 'homes/$homeId/hubBackups/$hubId';

  Future<BackupInCloud> inCloud() async {
    final v = await Future.wait([
      store.read('$_node/enc/kid'),
      store.read('$_node/next/kid'),
      store.read('$_node/data/hub'),
      store.read('$_node/ts'),
    ]);
    return (
      enc: v[0] is String ? v[0] as String : null,
      next: v[1] is String ? v[1] as String : null,
      plain: v[2] != null,
      at: _date(v[3]),
    );
  }

  static DateTime? _date(Object? ts) => ts is num ? DateTime.fromMillisecondsSinceEpoch(ts.toInt()) : null;

  /// Kolejność ma znaczenie: ostrzeżenia przed stanami „w porządku”.
  static BackupSafety judge(BackupInCloud c, {String? mine, String? pending, bool known = false}) {
    if (c.enc != null) {
      if (c.enc == mine || c.enc == pending) {
        return pending != null && c.enc != pending ? BackupSafety.unfinished : BackupSafety.sealed;
      }
      if (mine != null) return BackupSafety.foreign;
      if (pending != null) return BackupSafety.unfinished;
      return known ? BackupSafety.sealed : BackupSafety.sealedElsewhere;
    }
    if (c.plain) {
      return mine != null
          ? BackupSafety.plainAgain
          : pending != null
          ? BackupSafety.unfinished
          : BackupSafety.plain;
    }
    return pending != null ? BackupSafety.unfinished : BackupSafety.none;
  }

  Future<({BackupSafety safety, DateTime? at})> status() async {
    final ring = await keys.read(homeId);
    final c = await inCloud();
    final mine = ring.kidOf(hubId), pending = ring.nextOf(hubId);
    final safety = judge(c, mine: mine, pending: pending, known: await ring.key(c.enc) != null);
    // Hub potwierdził, tylko telefon nie zdążył tego zapisać (albo to klucz znany z innego huba)
    if (safety == BackupSafety.sealed && c.enc != mine) {
      final k = await ring.key(c.enc);
      if (k != null) await keys.write(homeId, ring..confirm(hubId, k));
    }
    return (safety: safety, at: c.at);
  }

  // ------------------------------------------------------------ zakładanie
  /// Klucz najpierw w telefonie, potem w hubie: hub nigdy nie szyfruje kluczem, którego nikt nie ma.
  Future<void> propose(BackupKey key) async {
    await keys.write(homeId, (await keys.read(homeId))..propose(hubId, key));
    await _call('PUT', '/api/backup/key', {'pub': key.publicHex});
  }

  /// Czeka na kopię nowym kluczem, czyta ją z chmury, porównuje z hubem i potwierdza. [onStep] - co się dzieje.
  /// true = w chmurze jest już tylko zaszyfrowana kopia; false = hub potwierdził, zapis jeszcze trwa.
  Future<bool> finish(BackupKey key, {void Function(String text)? onStep}) async {
    final end = DateTime.now().add(patience);
    String? why;
    onStep?.call('Hub zapisuje kopię nowym kluczem');
    while (true) {
      final s = await _call('GET', '/api/backup/key');
      if (s['state'] == 'active' && s['kid'] == key.kid) break;
      if (s['pending'] != key.kid) {
        // Hub zrestartowany przed zapisem klucza albo klucz zmieniony skądinąd: podajemy go jeszcze raz
        await _call('PUT', '/api/backup/key', {'pub': key.publicHex});
      } else if (s['stored'] == true) {
        onStep?.call('Sprawdzam, czy ten klucz otwiera kopię');
        why = await _verify(key);
        if (why == null) break;
      } else {
        why = switch (s['problem']) {
          'empty' => 'Hub nie ma jeszcze urządzeń, więc nie robi kopii. Dodaj urządzenie i dokończ później.',
          'storage' => 'Hub ma kłopot z pamięcią i nie zapisał kopii.',
          'rejected' => 'Chmura nie przyjęła kopii od huba.',
          'offline' => 'Hub nie ma połączenia z internetem.',
          _ => 'Hub nie zapisał jeszcze kopii w chmurze.',
        };
        if (s['problem'] == 'empty') throw ThermostatException(why);
      }
      if (DateTime.now().isAfter(end)) throw ThermostatException(why ?? 'Hub nie zapisał jeszcze kopii w chmurze.');
      await Future<void>.delayed(poll);
    }
    await keys.write(homeId, (await keys.read(homeId))..confirm(hubId, key));
    onStep?.call('Hub usuwa dotychczasową kopię');
    while (true) {
      final c = await inCloud();
      if (c.enc == key.kid && !c.plain && c.next == null) return true;
      if (DateTime.now().isAfter(end)) return false;
      await Future<void>.delayed(poll);
    }
  }

  /// null = potwierdzone; inaczej powód, dla którego warto spróbować jeszcze raz.
  Future<String?> _verify(BackupKey key) async {
    final n = await store.read('$_node/next');
    if (n is! Map || n['kid'] != key.kid || n['box'] is! String) {
      return 'Telefon nie widzi jeszcze nowej kopii w chmurze.';
    }
    final ({Json data, String proof}) copy;
    try {
      copy = await key.open(hubId, n['box'] as String);
    } on FormatException catch (e) {
      return '${e.message}.';
    }
    final devices = copy.data['devices'];
    final inCopy = <Object?>{if (devices is Map) ...devices.keys};
    final onHub = {for (final d in await HubApi(api!).devices()) d.id};
    if (!inCopy.containsAll(onHub)) return 'W kopii nie ma jeszcze wszystkich urządzeń huba.';
    try {
      await _call('POST', '/api/backup/key/confirm', {'kid': key.kid, 'proof': copy.proof});
      return null;
    } on _Stale {
      return 'Kopia zmieniła się w trakcie sprawdzania.';
    }
  }

  /// Rezygnacja z niepotwierdzonego klucza. Najpierw hub: inaczej czekałby na klucz, którego już nie mamy.
  Future<void> cancel() async {
    await _call('DELETE', '/api/backup/key');
    await keys.write(homeId, (await keys.read(homeId))..cancel(hubId));
  }

  /// Klucz przepisany z kartki na nowym telefonie; [RecoveryCodeException], gdy to kod do innego klucza.
  Future<void> remember(BackupKey key) async {
    if ((await inCloud()).enc != key.kid) {
      throw const RecoveryCodeException('Kod jest poprawny, ale kopię tego huba zaszyfrowano innym kluczem.');
    }
    await keys.write(homeId, (await keys.read(homeId))..confirm(hubId, key));
  }

  Future<Json> _call(String method, String path, [Json? body]) async {
    final a = api;
    if (a == null) throw const ThermostatException('Klucz kopii ustawisz tylko w sieci domowej.');
    final v = await a.request(method, path, body: body);
    final j = v is Map ? v.cast<String, dynamic>() : const <String, dynamic>{};
    if (j['ok'] == true) return j;
    throw switch (j['error']) {
      'proof' => const _Stale(),
      'not_found' => const ThermostatException(
        'Hub nie umie jeszcze szyfrować kopii. Zaktualizuj go do wersji 0.3.68.',
      ),
      'forbidden' => const ThermostatException('Potrzebny pełny dostęp do huba.'),
      'no_pending' || 'other_key' => const ThermostatException('Klucz huba zmieniono w międzyczasie. Zacznij od nowa.'),
      'storage' => const ThermostatException('Hub nie zapisał klucza w swojej pamięci.'),
      _ => const ThermostatException('Hub nie przyjął klucza.'),
    };
  }

  // ------------------------------------------------------------ jawne kopie dawnych hubów
  Future<List<OldBackup>> oldPlain() async {
    final home = 'homes/$homeId';
    final index = toJsonObject(await store.read('$home/deviceIndex')) ?? const {};
    final out = <OldBackup>[];
    for (final id in await store.childKeys('$home/hubBackups')) {
      if (id == hubId || index.containsKey(id)) continue;
      if (await store.read('$home/hubBackups/$id/data/hub') == null) continue;
      final name = await store.read('$home/hubBackups/$id/data/config/name');
      out.add((
        hubId: id,
        name: name is String && name.isNotEmpty ? name : null,
        at: _date(await store.read('$home/hubBackups/$id/ts')),
      ));
    }
    return out..sort((a, b) => a.hubId.compareTo(b.hubId));
  }

  /// Nieodwracalne - tylko po potwierdzeniu listy przez właściciela.
  Future<void> deletePlain(Iterable<String> ids) async {
    // Lista mogła się zestarzeć: hub, który wrócił do domu, zachowuje kopię
    final still = {for (final o in await oldPlain()) o.hubId};
    for (final id in ids.where(still.contains)) {
      await store.write('homes/$homeId/hubBackups/$id', null);
    }
  }
}

class _Stale implements Exception {
  const _Stale();
}
