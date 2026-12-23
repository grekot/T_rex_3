import 'dart:async';

import 'package:flutter/foundation.dart';

import '../controllers/device_controller.dart';
import '../models/hub.dart';
import '../models/json_utils.dart';
import 'cloud_store.dart';
import 'doc_versions.dart';
import 'errors.dart';
import 'hub_api.dart';
import 'rule_acks.dart';

export 'doc_versions.dart' show RuleChangedException;

/// Automatyki huba (pkt 11, ARCHITEKTURA pkt 4.5). W domu - wprost w hubie (`/api/automations`, z diagnostyką
/// i „uruchom teraz”; hub sam przenosi zmiany do chmury); poza domem - `homes/{h}/automations/{id}` z `updatedAt`
/// = teraz i Set `{"reload":true}` do huba (pobiera od razu). Pisze tylko właściciel / `config` na hubie.
class HubAutomations {
  HubAutomations({required this.hub, this.store, this.homeId, DateTime Function()? clock})
    : clock = clock ?? DateTime.now;

  /// Kontroler huba (lokalnie albo przez chmurę).
  final DeviceController<Object?, Object?> hub;
  final CloudStore? store;
  final String? homeId;
  final DateTime Function() clock;

  HubApi? get _local => hub.localApi == null ? null : HubApi(hub.localApi!);

  /// W domu: edycja bez internetu, diagnostyka i dziennik z huba.
  bool get isLocal => _local != null;

  /// Hub da się zapytać (próba, „uruchom teraz”): w domu wprost, poza domem przez chmurę u właściciela.
  HubApi? get _ask => hub.adminApi == null ? null : HubApi(hub.adminApi!);
  bool get canAsk => isLocal || _ask != null;

  bool get _cloud => store != null && homeId != null;

  Future<AutomationsInfo> load() async {
    final local = _local;
    if (local != null) return local.automations();
    if (!_cloud) throw const ThermostatException('Połącz się z hubem w sieci domowej.');
    final j = toJsonObject(await store!.read('homes/$homeId/automations')) ?? const {};
    return AutomationsInfo(
      items: [
        for (final e in j.entries)
          if (e.value is Map) Automation.fromJson(e.key, (e.value as Map).cast<String, dynamic>()),
      ]..sort((a, b) => a.name.compareTo(b.name)),
    );
  }

  /// Potwierdzenia z huba zapisów przez chmurę; null = bez chmury.
  late final RuleAcks? acks = _cloud ? makeAcks() : null;

  @protected
  RuleAcks makeAcks() => RuleAcks(store: store!, homeId: homeId!, hubId: hub.device.id);

  final _versions = DocVersions();

  /// Moje zapisy: id → `updatedAt`, null = usunięta.
  @protected
  Map<String, int?> get mine => _versions.mine;

  /// Reguła, którą zapis by zastąpił: w domu z huba, poza domem z bazy.
  @protected
  Future<Json?> readRule(String id) async {
    final local = _local;
    if (local != null) return local.automation(id);
    // Bez internetu baza sama czeka bez końca.
    return toJsonObject(
      await store!
          .read('homes/$homeId/automations/$id')
          .timeout(
            const Duration(seconds: 15),
            onTimeout: () => throw const ThermostatException(
              'Baza nie odpowiada, nic nie zapisano. Sprawdź internet i spróbuj jeszcze raz.',
            ),
          ),
    );
  }

  /// `updatedAt` do zapisu [a] albo [RuleChangedException], patrz [DocVersions.stamp].
  @protected
  Future<int> stamp(Automation a) async =>
      _versions.stamp(a.id, name: a.name, base: a.updatedAt, current: await readRule(a.id), now: clock());

  /// Rzuca [HubInvalidException] z listą problemów, gdy hub odrzuci regułę, i [RuleChangedException].
  Future<void> save(Automation a) async {
    final local = _local;
    if (local == null && !_cloud) throw const ThermostatException('Połącz się z hubem w sieci domowej.');
    final now = await stamp(a);
    if (local != null) {
      final before = mine[a.id], had = mine.containsKey(a.id);
      mine[a.id] = now;
      try {
        await local.putAutomation(a, updatedAt: now);
      } on HubInvalidException {
        had ? mine[a.id] = before : mine.remove(a.id);
        rethrow;
      }
      return;
    }
    mine[a.id] = now;
    await store!.write('homes/$homeId/automations/${a.id}', a.toJson(updatedAt: now));
    acks?.track(a.id, (name: a.name, at: now, deleted: false));
    await hub.sendJson({'reload': true});
  }

  /// [name] - do zdania o potwierdzeniu.
  Future<void> remove(String id, {String? name}) async {
    final local = _local;
    if (local != null) {
      await local.deleteAutomation(id);
      mine[id] = null;
      return;
    }
    if (!_cloud) throw const ThermostatException('Połącz się z hubem w sieci domowej.');
    await store!.write('homes/$homeId/automations/$id', null);
    mine[id] = null;
    acks?.track(id, (name: name ?? id, at: null, deleted: true));
    await hub.sendJson({'reload': true});
  }

  /// „Uruchom teraz” - akcje bez wyzwalaczy i warunków.
  Future<void> run(String id) async {
    final local = _ask;
    if (local == null) throw const ThermostatException('„Uruchom teraz” działa w sieci domowej.');
    await local.runAutomation(id);
  }

  /// Próba: hub sprawdza regułę i liczy jej warunki na swoich stanach, niczym nie steruje.
  Future<RuleTest> test(Json rule) async {
    final local = _ask;
    if (local == null) throw const ThermostatException('Próba w hubie działa w sieci domowej.');
    return local.testAutomation(rule);
  }

  /// Dziennik: w domu z huba, poza domem `homes/{h}/automationLog` (najnowsze pierwsze).
  Future<List<HubLogEntry>> log() async {
    final local = _local;
    if (local != null) return local.automationLog();
    if (!_cloud) return const [];
    final j = toJsonObject(await store!.read('homes/$homeId/automationLog')) ?? const {};
    return [
      for (final e in j.entries)
        if (e.value is Map) HubLogEntry.fromJson((e.value as Map).cast<String, dynamic>()),
    ]..sort((a, b) => b.ts.compareTo(a.ts));
  }
}
