// Hub w pamięci, który zna zmienne (docs/ZMIENNE.md w repo firmware): Config i State `vars`, Set `varDef` i `vars`.

import 'dart:async';

import 'package:homeautomation/data/connection_manager.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/thermostat_connection.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/home.dart';
import 'package:homeautomation/models/hub_var.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/set_values.dart';

const Json homeVars = {
  'goscie': {'name': 'Goście', 'type': 'bool', 'start': false},
  'drzwi': {'name': 'Ile razy otwarto drzwi', 'type': 'number', 'start': 0},
  'prog': {'name': 'Próg w salonie', 'type': 'number', 'start': 21, 'unit': '°C', 'decimals': 1},
};

class VarHub implements DeviceConnection<Json, Json> {
  VarHub({
    Json vars = homeVars,
    Json? values,
    bool knows = true,
    bool cmpPoint = true,
    bool calc = false,
    this.slowConfig = false,
    this.kind = ConnectionKind.cloud,
  }) : config = {'name': 'Hub', if (vars.isNotEmpty) 'vars': vars},
       state = {
         'id': 'hub-dom',
         'blocks': [if (knows) 'var', if (cmpPoint) 'cmpPoint', if (calc) 'calc', 'any', 'skip'],
         'timers': <Object>[],
         if (vars.isNotEmpty) 'vars': values ?? {'goscie': true, 'drzwi': 4, 'prog': 21.5},
       };

  @override
  Json state;
  @override
  Json config;

  /// Config nie przychodzi sam po zmianie definicji, jak chwilę przez chmurę.
  final bool slowConfig;

  /// Błędy, którymi odpowie na każdy Set.
  Map<String, String>? refuse;
  final sent = <Json>[];
  final _states = StreamController<Json>.broadcast(), _configs = StreamController<Json>.broadcast();

  Map<String, Object?> get values => {...?state['vars'] as Map<String, Object?>?};
  Map<String, Object?> get defs => {...?config['vars'] as Map<String, Object?>?};

  void push(Json values) => _states.add(state = {...state, 'vars': values});

  @override
  String get deviceId => 'hub-dom';
  @override
  final ConnectionKind kind;
  @override
  String get routeDescription => 'chmura';
  @override
  LinkStatus get status => LinkStatus.online;
  @override
  Stream<Json> get states => _states.stream;
  @override
  Stream<Json> get configs => _configs.stream;
  @override
  Stream<LinkStatus> get statuses => const Stream.empty();
  @override
  Future<void> open() async {}
  @override
  Future<void> close() async {}

  /// Zmienne tylko do odczytu, jak w kontrakcie.
  @override
  Future<Json?> describeJson() async => {
    'type': 'hub',
    'points': [
      for (final v in hubVars(config))
        {
          'key': v.point.key,
          'name': v.name,
          'kind': v.number ? 'sensor' : 'status',
          'unit': ?v.unit,
          'decimals': ?v.decimals,
        },
    ],
  };

  @override
  Future<SetResult> sendSet(Json set) async {
    sent.add(set);
    if (refuse case final errors?) return SetResult(ok: false, errors: errors);
    final now = values, all = defs;
    SetResult bad(String field, String code) => SetResult(ok: false, errors: {field: code});
    for (final e in ((set['varDef'] ?? const {}) as Map).entries) {
      final id = '${e.key}', v = e.value;
      if (v == false) {
        if (all.remove(id) == null) return bad('varDef', 'not_found');
        now.remove(id);
        continue;
      }
      final d = HubVar.fromJson(id, v);
      if (d == null || !RegExp(r'^[a-z][a-z0-9-]{0,23}$').hasMatch(id)) return bad('varDef', 'value');
      if (all[id] case final Map<Object?, Object?> old when old['type'] != (v as Map)['type']) {
        return bad('varDef', 'type');
      }
      if (!all.containsKey(id) && all.length >= maxHubVars) return bad('varDef', 'limit');
      all[id] = v;
      now.putIfAbsent(id, () => d.startValue);
    }
    for (final e in ((set['vars'] ?? const {}) as Map).entries) {
      final d = HubVar.fromJson('${e.key}', all[e.key]);
      if (d == null) return bad('vars', 'not_found');
      if (!d.accepts(e.value)) return bad('vars', 'type');
      now['${e.key}'] = e.value;
    }
    if (set.containsKey('varDef') && !slowConfig) _configs.add(config = {...config, 'vars': all});
    push(now);
    return const SetResult(ok: true);
  }
}

/// Dom z jednym hubem [conn].
class VarManager extends ConnectionManager {
  VarManager(this.conn, DeviceStore store) : super(store: store, discovery: _NoDiscovery());

  final VarHub conn;

  @override
  Future<DeviceConnection<S, C>> connectWith<S, C>(
    PairedDevice device,
    DeviceCodec<S, C> codec, {
    void Function(String step)? onStep,
  }) async => conn as DeviceConnection<S, C>;
}

class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredThermostat>> watch() => const Stream.empty();
}

/// Poziom telefonu, który tylko steruje.
const viewerHub = PairedDevice(id: 'hub-dom', name: 'Hub', type: DeviceType.hub, access: AccessLevel.control);
