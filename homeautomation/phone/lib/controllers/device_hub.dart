import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/cloud_access.dart';
import '../data/connection_manager.dart';
import '../data/device_icons.dart';
import '../data/device_store.dart';
import '../data/home_repository.dart';
import '../data/hub_timers.dart';
import '../data/scene_store.dart';
import '../models/device_type.dart';
import '../models/home.dart';
import '../models/hub_timer.dart';
import '../models/json_utils.dart';
import '../models/scene.dart';
import 'light_controller.dart';
import 'thermostat_controller.dart';

/// Urządzenia bieżącego domu i ich kontrolery - wspólne dla zakładek „Urządzenia” i „Pulpit”.
/// Łączy urządzenia sparowane w telefonie z tymi z domu w chmurze i nakłada moje uprawnienia (pkt 12).
class DeviceHub extends ChangeNotifier {
  DeviceHub({
    required this.store,
    required this.manager,
    required this.cloud,
    this.home,
    this.repo,
    this.sceneStore,
    this.wanted,
  });

  final DeviceStore store;
  final ConnectionManager manager;
  final CloudAccess cloud;

  /// Bieżący dom (null bez konta).
  final Home? home;
  final HomeRepository? repo;

  /// Sceny domu (`homes/{h}/scenes`, bez konta - w telefonie).
  final SceneStore? sceneStore;

  /// Usługa widżetów: łączy się tylko z tymi urządzeniami; null = ze wszystkimi.
  final Set<String> Function()? wanted;

  /// Dom w magazynach (pulpity, sceny); bez konta - jeden dom „w telefonie”.
  String get homeId => home?.id ?? 'local';
  List<Scene> _scenes = const [];
  StreamSubscription<List<Scene>>? _scenesSub;

  /// Nazwy urządzeń zapisane w `deviceIndex` (właściciel uzupełnia przy zmianie nazwy).
  final _indexed = <String, String>{};

  List<PairedDevice> _local = const [];
  List<PairedDevice> _hubChildren = const [];
  List<CloudDeviceSummary> _cloud = const [];
  bool _loaded = false;
  bool _cloudLoading = false;
  String? _cloudError;
  HomeAccess? _myAccess;
  StreamSubscription<HomeAccess>? _accessSub;
  StreamSubscription<Object?>? _membersSub;
  final _controllers = <String, DeviceController<Object?, Object?>>{};
  bool _disposed = false;

  bool get loaded => _loaded;
  bool get cloudLoading => _cloudLoading;
  String? get cloudError => _cloudError;

  /// Moje uprawnienia w domu; null = bez konta (wszystko wg tokenów telefonu).
  HomeAccess? get myAccess => _myAccess;

  bool get isOwner => home?.isOwner(cloud.uid) ?? false;

  /// Sceny i pulpity wspólne zmienia właściciel (bez konta - każdy).
  bool get canEditShared => home == null || isOwner;

  List<Scene> get scenes => _scenes;

  Scene? scene(String id) => _scenes.where((s) => s.id == id).firstOrNull;

  /// Urządzenia sparowane w tym telefonie.
  List<PairedDevice> get paired => _local;

  /// Wszystkie znane urządzenia domu (bez powtórzeń). Urządzenia lokalne bez dostępu w domu
  /// (np. cudze) i tak są pokazane - dostęp sprawdza urządzenie.
  List<PairedDevice> get devices {
    final seen = {for (final d in _local) d.id};
    // Sparowane w telefonie, a potem dodane do huba (np. zegar): `via` z listy huba albo z chmury
    final viaOf = {
      for (final c in _cloud)
        if (c.via != null) c.id: c.via!,
      for (final d in _hubChildren)
        if (d.via != null) d.id: d.via!,
    };
    // Wariant firmware (nazwa handlowa): samo urządzenie (kontroler) wie najlepiej, potem zapamiętany, hub i chmura
    final fwIdOf = {
      for (final c in _cloud) c.id: ?c.fwId,
      for (final d in [..._hubChildren, ..._local]) d.id: ?d.fwId,
      for (final c in _controllers.values) c.device.id: ?c.device.fwId,
    };
    return [
      for (final d in _local) d.copyWith(via: d.via ?? viaOf[d.id], fwId: fwIdOf[d.id]),
      for (final d in _hubChildren)
        if (seen.add(d.id)) d.copyWith(fwId: fwIdOf[d.id]),
      for (final c in _cloud)
        if (seen.add(c.id))
          PairedDevice(id: c.id, name: c.name ?? c.id, type: c.type, via: c.via, fwId: fwIdOf[c.id]),
    ];
  }

  PairedDevice? device(String id) => devices.where((d) => d.id == id).firstOrNull;

  DeviceController<Object?, Object?>? controller(String id) => _controllers[id];

  /// Mój poziom dostępu do urządzenia (do ukrywania elementów; urządzenie i tak pilnuje).
  AccessLevel accessFor(String id) =>
      _controllers[id]?.access ?? _myAccess?.levelFor(id) ?? device(id)?.access ?? AccessLevel.config;

  void start() {
    final h = home, r = repo, uid = cloud.uid;
    if (h != null && cloud.available) {
      DeviceIcons.instance.attach(cloud.store, h.id, canEdit: isOwner, owner: this);
    }
    if (h != null && r != null && uid != null) {
      _accessSub = r.accessOf(h, uid).listen((a) {
        _myAccess = a;
        for (final c in _controllers.values) {
          c.homeAccess = a;
        }
        _notify();
      }, onError: (_) {});
    }
    // Właściciel dopisuje wyjątki z zaproszeń, gdy zobaczy nowego domownika (pkt 12).
    if (h != null && r != null && isOwner) {
      _membersSub = r.members(h.id).asyncMap((m) => r.applyInviteExceptions(h.id, m)).listen((_) {}, onError: (_) {});
    }
    _scenesSub = sceneStore?.watch(homeId).listen((s) {
      _scenes = s;
      if (wanted != null) _sync();
      _notify();
    }, onError: (_) {});
    unawaited(load());
  }

  /// Huby domu z połączonym kontrolerem.
  List<DeviceController<Object?, Object?>> get hubs => [
    for (final d in devices)
      if (d.type == DeviceType.hub && _controllers[d.id] != null) _controllers[d.id]!,
  ];

  /// Odliczanie dla urządzenia [id]: hub, przez który jest dostępne (albo pierwszy), o ile ma timery
  /// (pole `timers` w State, pkt 11); null = opcji „wyłącz za…” nie pokazujemy.
  HubTimers? timersFor(String id) {
    final ready = hubs.where((h) => hubTimers(h.stateJson) != null).toList();
    final via = device(id)?.via;
    final h = ready.where((h) => h.device.id == via).firstOrNull ?? ready.firstOrNull;
    return h == null ? null : HubTimers(h);
  }

  /// Po zapisie scen / automatyk w chmurze: Set `{"reload":true}` - hub pobiera je od razu (pkt 11).
  Future<void> reloadHubs() async {
    for (final c in hubs) {
      if (c.canConfig) await c.sendJson({'reload': true});
    }
  }

  /// Uruchamia scenę (pkt 4.6): z hubem - polecenie `runScene` do huba (wykonuje ją hub), bez huba -
  /// aplikacja wysyła akcje po kolei, każde urządzenie sprawdza moje uprawnienia. Zwraca problemy.
  Future<List<String>> runScene(Scene scene, {Duration maxDelay = const Duration(seconds: 60)}) async {
    final hubDevice = devices
        .where((d) => d.type == DeviceType.hub && accessFor(d.id).canControl && _controllers[d.id] != null)
        .firstOrNull;
    if (hubDevice != null) {
      final r = await _controllers[hubDevice.id]!.sendJson({'runScene': scene.id});
      return r.errors.isEmpty ? const [] : ['Hub: ${describeErrors(r.errors)}'];
    }
    return _runLocally(scene, maxDelay, 0);
  }

  Future<List<String>> _runLocally(Scene scene, Duration maxDelay, int depth) async {
    final problems = <String>[];
    for (final a in scene.actions) {
      if (a.isSet) {
        final c = _controllers[a.device!];
        final name = device(a.device!)?.name ?? a.device!;
        if (c == null) {
          problems.add('$name: niedostępne');
          continue;
        }
        final r = await c.sendJson(a.set!);
        if (r.errors.isNotEmpty) problems.add('$name: ${describeErrors(r.errors)}');
      } else if (a.delay != null) {
        final wait = Duration(milliseconds: (a.delay! * 1000).round());
        if (wait > maxDelay) {
          problems.add('Opóźnienie ${a.delay} s wykona tylko hub - dalsze kroki pominięte.');
          break;
        }
        await Future<void>.delayed(wait);
      } else if (a.notify != null) {
        problems.add('Powiadomienie „${a.notify}” wysyła tylko hub.');
      } else if (a.raw != null) {
        problems.add(a.isBranch ? 'Krok „Jeśli…” wykonuje tylko hub - pominięty.' : 'Krok huba pominięty.');
      } else if (a.scene != null) {
        final inner = this.scene(a.scene!);
        if (inner == null || depth >= 3) {
          problems.add('Scena ${a.scene}: niedostępna');
        } else {
          problems.addAll(await _runLocally(inner, maxDelay, depth + 1));
        }
      }
    }
    return problems;
  }

  Future<void> load() async {
    _local = await store.devices();
    _loaded = true;
    _sync();
    _notify();
    // W tle: hub poza zasięgiem to do 5 s czekania, a load() trzymałoby widżety i chmurę.
    unawaited(_loadHubChildren());
    if (cloud.available && cloud.homeId != null) {
      _cloudLoading = true;
      _cloudError = null;
      _notify();
      try {
        _cloud = await cloud.devices().timeout(const Duration(seconds: 10));
        _sync();
      } on Object {
        _cloudError = 'Nie udało się pobrać urządzeń z chmury.';
      } finally {
        _cloudLoading = false;
        _notify();
      }
    }
  }

  Future<void> _loadHubChildren() async {
    final List<PairedDevice> list;
    try {
      list = await manager.hubChildren();
    } on Object {
      return;
    }
    if (_disposed) return;
    _hubChildren = list;
    _sync();
    _notify();
  }

  /// Nowe dane urządzenia (np. po parowaniu) - kontroler od nowa.
  Future<void> reloadDevice(String id) async {
    _controllers.remove(id)?.dispose();
    await load();
  }

  Future<void> removeLocal(String id) async {
    await store.removeDevice(id);
    _controllers.remove(id)?.dispose();
    await load();
  }

  /// Urządzenie jest na liście domu w chmurze (`deviceIndex`, u właściciela też `devices`).
  bool inCloud(String id) => _cloud.any((c) => c.id == id);

  /// Właściciel może usunąć urządzenie z domu (wpisy w chmurze).
  bool canRemoveFromHome(String id) => home != null && isOwner && cloud.available && inCloud(id);

  /// „Usuń z domu”: wpisy w chmurze (`deviceIndex`, `devices`, `deviceAccounts`), a gdy sparowane w tym
  /// telefonie - także token. Urządzenie w hubie zostaje w hubie (to osobno, `DELETE /api/devices`).
  Future<void> removeFromHome(String id) async {
    final h = home;
    if (h == null || !isOwner || !cloud.available) {
      throw StateError('Usuwać z domu może tylko właściciel z dostępem do chmury.');
    }
    await removeDeviceFromHome(cloud.store, h.id, id);
    _indexed.remove(id);
    _cloud = [for (final c in _cloud) if (c.id != id) c];
    if (_local.any((d) => d.id == id)) await store.removeDevice(id);
    _controllers.remove(id)?.dispose();
    await load();
  }

  void refreshRoutes() {
    if (_hubChildren.isEmpty) unawaited(_loadHubChildren());
    for (final c in _controllers.values) {
      c.refreshRoute();
    }
  }

  /// Zmienił się zestaw [wanted] - łączy nowe urządzenia i zamyka zbędne.
  void resync() => _sync();

  void _sync() {
    final only = wanted?.call();
    final byId = {
      for (final d in devices)
        if (only == null || only.contains(d.id)) d.id: d,
    };
    for (final id in _controllers.keys.where((id) => !byId.containsKey(id)).toList()) {
      _controllers.remove(id)?.dispose();
    }
    for (final d in byId.values) {
      final old = _controllers[d.id];
      if (old != null) {
        old
          ..takeVia(d.via)
          ..takeFwId(d.fwId);
        continue;
      }
      final DeviceController<Object?, Object?> c = switch (d.type) {
        DeviceType.thermostat => ThermostatController(device: d, manager: manager),
        DeviceType.onOff || DeviceType.dimmer => LightController(device: d, manager: manager),
        // Jawne <Json, Json>: z kontekstu <Object?, Object?> odczyt codec.stateToJson rzucałby TypeError.
        _ => DeviceController<Json, Json>(device: d, manager: manager, codec: rawCodec),
      };
      c.homeAccess = _myAccess;
      c.addListener(_notify);
      _controllers[d.id] = c;
      unawaited(c.connect());
    }
  }

  void _notify() {
    if (_disposed) return;
    _syncIndex();
    notifyListeners();
  }

  /// Właściciel: nowa nazwa urządzenia trafia do `homes/{h}/deviceIndex` (lista dla domowników, pkt 12).
  void _syncIndex() {
    final h = home;
    if (h == null || !isOwner || !cloud.available) return;
    for (final c in _controllers.values) {
      final d = c.device;
      if (c.state == null) continue; // dopiero po połączeniu (nazwa z Config)
      if (d.via != null && !_cloud.any((x) => x.id == d.id)) continue; // do chmury dopisuje je „Do chmury”
      final name = d.name;
      if (_indexed[d.id] == name) continue;
      _indexed[d.id] = name;
      unawaited(writeDeviceIndex(cloud.store, h.id, d.id, d.type, name).catchError((_) {}));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    DeviceIcons.instance.detach(this);
    _accessSub?.cancel();
    _scenesSub?.cancel();
    _membersSub?.cancel();
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }
}
