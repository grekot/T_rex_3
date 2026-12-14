// Który hub domu naprawdę ma urządzenie (do `deviceIndex/{id}/via`). `via` zapamiętane w telefonie bywa nieaktualne -
// np. po wymianie huba wskazywało stary hub i „Do chmury” wpisywało hub, którego już nie ma (nowy hub dostawał 401
// przy lustrze, 2026-12-14).

import 'cloud_store.dart';
import 'device_store.dart';
import 'hub_api.dart';
import 'local_api.dart';
import '../models/device_type.dart';

/// Huby domu z `deviceIndex` (`type: hub`): id → nazwa.
Future<Map<String, String>> homeHubs(CloudStore cloud, String homeId) async {
  final index = toJsonObject(await cloud.read('homes/$homeId/deviceIndex').catchError((_) => null)) ?? const {};
  return {
    for (final e in index.entries)
      if (e.value is Map && (e.value as Map)['type'] == 'hub')
        e.key: (e.value as Map)['name'] is String ? (e.value as Map)['name'] as String : e.key,
  };
}

/// Hub domu z urządzeniem [deviceId]: najpierw pytamy huby w sieci domowej (`GET /api/devices`), potem - jedyny hub
/// w domu, potem [remembered], jeśli ten hub jest jeszcze w domu (albo w `deviceIndex` nie ma żadnego huba).
/// null - nie wiadomo (kilka hubów, poza domem).
Future<String?> findDeviceHub({
  required CloudStore cloud,
  required String homeId,
  required DeviceStore store,
  required String deviceId,
  String? remembered,
  Future<List<String>> Function(PairedDevice hub, String token)? listDevices,
}) async {
  final hubs = await homeHubs(cloud, homeId);
  final list =
      listDevices ??
      (hub, token) async => [
        for (final d in await HubApi(
          LocalApi(hub.lastEndpoint!, token: token, timeout: const Duration(seconds: 3)),
        ).devices())
          d.id,
      ];
  for (final h in await store.devices()) {
    if (h.type != DeviceType.hub || !hubs.containsKey(h.id) || h.lastEndpoint == null) continue;
    final token = await store.token(h.id);
    if (token == null) continue;
    try {
      if ((await list(h, token)).contains(deviceId)) return h.id;
    } on Object {
      // Hub poza zasięgiem - następny.
    }
  }
  // Dom bez hubów w `deviceIndex` (stare dane) - jak dotąd zapamiętany hub.
  if (hubs.isEmpty) return remembered;
  if (hubs.length == 1) return hubs.keys.single;
  if (remembered != null && hubs.containsKey(remembered)) return remembered;
  return null;
}
