import 'package:flutter/foundation.dart';

import '../controllers/device_controller.dart';
import '../controllers/field_errors.dart';
import '../models/describe.dart';
import '../models/device_type.dart';
import '../models/hub.dart';
import '../models/hub_var.dart';
import '../models/json_utils.dart';
import 'errors.dart';

/// Punkt kafelka ze zmienną huba [c]: z opisu huba jest tylko do odczytu, a tu da się ją zmieniać. null = to nie
/// zmienna albo hub jej (już) nie ma.
DataPoint? varTilePoint(DeviceController<Object?, Object?>? c, String? key) {
  final id = c?.device.type == DeviceType.hub ? varIdOf(key) : null;
  return id == null ? null : HubVars.of(c!).all.where((v) => v.id == id).firstOrNull?.control;
}

/// Zmienne huba (docs/ZMIENNE.md): definicje z Config `vars`, wartości ze State `vars`, zmiany przez Set `varDef`
/// i `vars` - tak samo w domu i przez chmurę.
class HubVars {
  HubVars(this.hub, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static final _shared = Expando<HubVars>();

  /// Wspólne dla ekranów tego huba, żeby każdy od razu widział świeżo utworzoną zmienną.
  factory HubVars.of(DeviceController<Object?, Object?> hub) => _shared[hub] ??= HubVars(hub);

  /// Kontroler huba.
  final DeviceController<Object?, Object?> hub;
  final DateTime Function() _clock;

  final _defined = ValueNotifier(0);

  /// Nowe wartości, Config huba albo własna zmiana.
  late final Listenable changes = Listenable.merge([hub, _defined]);

  /// Własne zmiany, których Config huba jeszcze nie pokazał (przez chmurę dochodzi chwilę po potwierdzeniu).
  final _mine = <String, ({HubVar? v, DateTime until})>{};

  /// Hub zna zmienne; bez tego nic ich nie pokazuje.
  bool get supported => hubBlocks(hub.stateJson).contains(varFeature);

  /// Hub podał już Config. Bez pola `vars` nie ma żadnych zmiennych.
  bool get known => hub.config is Map;

  List<HubVar> get all {
    final now = {for (final v in hubVars(hub.config)) v.id: v}, t = _clock();
    _mine.removeWhere((id, m) => t.isAfter(m.until) || '${now[id]?.toJson()}' == '${m.v?.toJson()}');
    for (final e in _mine.entries) {
      e.value.v == null ? now.remove(e.key) : now[e.key] = e.value.v!;
    }
    return now.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// Bieżąca wartość; świeża zmienna ma od razu swoją początkową.
  Object? value(HubVar v) {
    final now = hubVarValue(hub.stateJson, v.id);
    return now ?? (_mine.containsKey(v.id) ? v.startValue : null);
  }

  Future<void> set(String id, Object value) => _send('vars', {id: value});

  /// Tworzy zmienną albo zmienia jej nazwę, wartość początkową i wygląd liczby. Bieżąca wartość zostaje.
  Future<void> define(HubVar v) => _define(v.id, v);

  Future<void> remove(String id) => _define(id, null);

  /// Usunięcie to `false`, bo `null` baza wyrzuca z polecenia.
  Future<void> _define(String id, HubVar? v) async {
    await _send('varDef', {id: v?.toJson() ?? false});
    _mine[id] = (v: v, until: _clock().add(const Duration(seconds: 30)));
    _defined.value++;
  }

  Future<void> _send(String field, Json values) async {
    final r = await hub.sendJson({field: values});
    if (r.errors.isEmpty) return;
    final code = r.errors[field];
    throw ThermostatException(switch (code) {
      'limit' => 'Hub mieści $maxHubVars zmiennych. Usuń którąś, żeby dodać następną.',
      'not_found' => 'Hub nie ma już tej zmiennej.',
      'type' => 'Typu zmiennej nie da się zmienić.',
      'value' => 'Hub nie przyjął tej wartości.',
      null => describeErrors(r.errors),
      _ => describeErrorCode(code),
    });
  }
}
