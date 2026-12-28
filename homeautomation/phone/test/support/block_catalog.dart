// Wymyślony dom do testów edytora puzli i zrzutów.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/app.dart';
import 'package:homeautomation/blocks/block_catalog.dart';
import 'package:homeautomation/blocks/block_drafts.dart';
import 'package:homeautomation/blocks/block_editor_screen.dart';
import 'package:homeautomation/controllers/device_controller.dart';
import 'package:homeautomation/controllers/device_hub.dart';
import 'package:homeautomation/data/automation_store.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/data/connection_manager.dart';
import 'package:homeautomation/data/dashboard_store.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/errors.dart';
import 'package:homeautomation/data/hub_api.dart';
import 'package:homeautomation/models/home.dart';
import 'package:homeautomation/models/describe.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:homeautomation/models/light.dart';
import 'package:homeautomation/data/pairing.dart';
import 'package:homeautomation/data/room_store.dart';
import 'package:homeautomation/data/scene_store.dart';
import 'package:homeautomation/models/room.dart';
import 'package:homeautomation/models/scene.dart';
import 'package:homeautomation/models/signals.dart';
import 'package:homeautomation/provisioning/ble_transport.dart';
import 'package:homeautomation/provisioning/provisioner.dart';
import 'package:homeautomation/services.dart';
import 'package:homeautomation/ui/automations_screen.dart';
import 'package:homeautomation/ui/widget_editor.dart' show ScenePickerScreen;

import 'var_hub.dart';

DataPoint _p(String key, String name, PointKind kind, {String? unit, int? decimals, List<String> options = const []}) =>
    DataPoint(
      key: key,
      name: name,
      kind: kind,
      unit: unit,
      decimals: decimals,
      min: key == 'target' ? 5 : null,
      max: key == 'target' ? 30 : null,
      step: key == 'target' ? 0.5 : null,
      options: options,
      access: AccessLevel.control,
    );

BlockCatalog testCatalog({List<SignalPanel> Function()? panels, List<Scene> sceneBodies = const []}) => BlockCatalog(
  panels: panels ?? () => const [],
  sceneBodies: sceneBodies,
  scenes: const [(id: 'wieczor', name: 'Wieczór'), (id: 'wychodze', name: 'Wychodzę')],
  devices: [
    CatalogDevice(
      id: 'switch4-hol',
      name: 'Przekaźniki w holu',
      type: DeviceType.onOff,
      typeLabel: 'Przełącznik',
      inputKinds: const {'in1': InputKind.button, 'in3': InputKind.motion},
      points: [
        _p('on1', 'Światło w holu', PointKind.switchKind),
        _p('on2', 'Kinkiet', PointKind.switchKind),
        _p('in1', 'Przycisk przy drzwiach', PointKind.status),
        _p('in3', 'Czujka w holu', PointKind.status),
      ],
      state: () => {'on1': false, 'on2': true, 'in1': false, 'in3': true},
    ),
    CatalogDevice(
      id: 'sonoff-salon',
      name: 'Lampa w salonie',
      type: DeviceType.onOff,
      typeLabel: 'Włącznik',
      points: [_p('on', 'Włączone', PointKind.switchKind)],
      state: () => {'on': false},
    ),
    CatalogDevice(
      id: 'ble-okno',
      name: 'Okno w kuchni',
      type: DeviceType.sensor,
      typeLabel: 'Czujnik Bluetooth',
      points: [_p('window', 'Okno', PointKind.status)],
      state: () => {'window': true},
    ),
    CatalogDevice(
      id: 'ble-salon',
      name: 'Czujnik w salonie',
      type: DeviceType.sensor,
      typeLabel: 'Czujnik Bluetooth',
      points: [
        _p('temp', 'Temperatura', PointKind.sensor, unit: '°C', decimals: 1),
        _p('hum', 'Wilgotność', PointKind.sensor, unit: '%', decimals: 0),
      ],
      state: () => {'temp': 22.4, 'hum': 48},
    ),
    CatalogDevice(
      id: 'ble-przycisk',
      name: 'Przycisk przy łóżku',
      type: DeviceType.sensor,
      typeLabel: 'Czujnik Bluetooth',
      points: [_p('btn1', 'Przycisk', PointKind.button)],
    ),
    CatalogDevice(
      id: 'termostat-dol',
      name: 'Termostat na dole',
      type: DeviceType.thermostat,
      typeLabel: 'Termostat',
      points: [
        _p('target', 'Nastawa', PointKind.setpoint, unit: '°C', decimals: 1),
        _p('mode', 'Tryb', PointKind.select, options: const ['auto', 'manual', 'off']),
      ],
      state: () => {'target': 21.0, 'mode': 'auto'},
    ),
    const CatalogDevice(
      id: 'zegar-biurko',
      name: 'Zegar na biurku',
      type: DeviceType.clock,
      typeLabel: 'Zegar',
      hasBubbles: true,
    ),
    CatalogDevice(
      id: 'hub-dom',
      name: 'Hub',
      type: DeviceType.hub,
      typeLabel: 'Hub',
      points: [_p('weather.temp', 'Temperatura na dworze', PointKind.sensor, unit: '°C', decimals: 1)],
      state: () => {
        'weather': {'temp': 6.5},
      },
    ),
  ],
);

/// Dom z urządzeniami o wielu punktach i dwoma zegarami o tej samej nazwie; pokoje w [bigHomeRooms].
BlockCatalog bigCatalog() {
  final clock = [
    _p('screen', 'Ekran', PointKind.switchKind),
    _p('photo', 'Zdjęcie', PointKind.action),
    _p('identify', 'Pokaż, który to', PointKind.action),
    _p('brightness', 'Jasność', PointKind.setpoint, unit: '%'),
    _p('page', 'Strona', PointKind.select, options: const ['zegar', 'pogoda']),
    _p('temp', 'Temperatura', PointKind.sensor, unit: '°C', decimals: 1),
    _p('hum', 'Wilgotność', PointKind.sensor, unit: '%', decimals: 0),
  ];
  CatalogDevice clockOf(String id, String name, String model) =>
      CatalogDevice(id: id, name: name, type: DeviceType.clock, typeLabel: model, points: clock, hasBubbles: true);
  final home = testCatalog();
  return BlockCatalog(
    scenes: home.scenes,
    devices: [
      clockOf('zegar-aa11', 'Aura Radio', 'Aura Radio'),
      clockOf('zegar-bb22', 'Zegar salon', 'Aura Duet'),
      clockOf('zegar-cc33', 'Zegar salon', 'Aura Solo'),
      ...home.devices.where((d) => d.id != 'zegar-biurko'),
    ],
  );
}

const bigHomeRooms = [
  Room(id: 'r1', name: 'Salon', order: 0, devices: ['zegar-bb22', 'zegar-cc33', 'sonoff-salon', 'ble-salon']),
  Room(id: 'r2', name: 'Sypialnia', order: 1, devices: ['zegar-aa11', 'ble-przycisk']),
  Room(id: 'r3', name: 'Przedpokój', order: 2, devices: ['switch4-hol']),
];

/// Teksty lokalne w pamięci.
class MemCache implements TextCache {
  final items = <String, String>{};

  @override
  Future<String?> get(String key) async => items[key];

  @override
  Future<void> set(String key, String value) async => items[key] = value;
}

/// Hub w pamięci: zapisuje to, co dostał; [reject] - problemy zwracane przy zapisie.
class MemRules extends HubAutomations {
  MemRules(DeviceController<Object?, Object?> hub) : super(hub: hub);

  final saved = <Automation>[];
  final ran = <String>[];
  final removed = <String>[];
  List<String> reject = const [];

  /// Odrzucaj tylko tę regułę.
  String? rejectId;

  /// Następny zapis trafia na cudzą zmianę.
  bool changedElsewhere = false;

  /// Tej reguły nie da się usunąć.
  String? failRemove;

  @override
  bool get isLocal => true;

  @override
  Future<AutomationsInfo> load() async => AutomationsInfo(items: saved);

  @override
  Future<void> save(Automation a) async {
    if (changedElsewhere) {
      changedElsewhere = false;
      throw RuleChangedException(a.name);
    }
    if (reject.isNotEmpty && (rejectId == null || rejectId == a.id)) throw HubInvalidException(reject);
    saved.add(a);
  }

  @override
  Future<void> remove(String id, {String? name}) async {
    if (id == failRemove) throw const ThermostatException('Hub nie odpowiada.');
    removed.add(id);
    saved.removeWhere((a) => a.id == id);
  }

  @override
  Future<void> run(String id) async => ran.add(id);

  /// Próba: treść wysłana do huba i jego odpowiedź; null = hub nie odpowiada.
  final tested = <Json>[];
  RuleTest? answer;

  /// Odpowiedź przychodzi dopiero po zakończeniu tego.
  Future<void>? delay;

  @override
  Future<RuleTest> test(Json rule) async {
    tested.add(rule);
    await delay;
    return answer ?? (throw const ThermostatException('Hub nie odpowiada.'));
  }
}

class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredThermostat>> watch() => const Stream.empty();
}

class _NoBle extends ProvisioningBackend {
  @override
  bool get supported => false;
  @override
  Stream<List<ProvCandidate>> scan() => const Stream.empty();
  @override
  Future<ProvTransport> connect(ProvCandidate candidate) => throw UnimplementedError();
}

class _NoRooms extends RoomStore {
  @override
  Stream<List<Room>> watch() => Stream.value(const []);
  @override
  Future<void> save(Room room) async {}
  @override
  Future<void> remove(String roomId) async {}
}

/// Usługi aplikacji bez sieci i Bluetootha.
Widget testServices({
  required Widget child,
  DeviceStore? store,
  ConnectionManager? manager,
  CloudAccess? cloud,
  SceneStore? scenes,
}) {
  final devices = store ?? MemoryDeviceStore();
  return Services(
    store: devices,
    discovery: _NoDiscovery(),
    manager: manager ?? ConnectionManager(store: devices, discovery: _NoDiscovery()),
    pairing: PairingService(store: devices),
    cloud: cloud ?? NoCloudAccess(),
    provisioning: _NoBle(),
    rooms: _NoRooms(),
    scenes: scenes,
    child: child,
  );
}

/// Edytor na wymyślonym domu.
class EditorBench {
  EditorBench({
    this.initial,
    this.stacks = const [],
    this.others = const [],
    this.blocks = const {},
    this.openForm,
    this.draftId,
    this.start,
    this.panels = const [],
    this.sceneBodies = const [],
    this.catalog,
    this.varHub,
    this.hubDevice = const PairedDevice(id: 'hub-dom', name: 'Hub', type: DeviceType.hub),
  }) {
    hub = DeviceHub(store: _store, manager: _manager, cloud: NoCloudAccess(), sceneStore: scenes);
    rules = MemRules(DeviceController(device: hubDevice, manager: _manager, codec: rawCodec));
  }

  final Json? initial;

  /// Zamiast [initial]: stosy jednej automatyki.
  final List<Automation> stacks;

  /// Pozostałe reguły huba.
  final List<Automation> others;
  final Set<String> blocks;
  final String? draftId;
  final Json? start;

  /// Panele i sceny, które mogą wysyłać sygnały.
  List<SignalPanel> panels;
  final List<Scene> sceneBodies;

  /// Zamiast [testCatalog].
  final BlockCatalog? catalog;
  final Future<String?> Function(BuildContext, Automation)? openForm;
  final cache = MemCache();
  late final RuleDrafts drafts = RuleDrafts('dom', cache: cache);
  final _store = MemoryDeviceStore();
  late final ConnectionManager _manager = varHub == null
      ? ConnectionManager(store: _store, discovery: _NoDiscovery())
      : VarManager(varHub!, _store);
  late final DeviceHub hub;
  late MemRules rules;

  /// Hub w pamięci ze zmiennymi; przed ekranem trzeba go połączyć ([connect]).
  final VarHub? varHub;
  final PairedDevice hubDevice;

  Future<void> connect() async {
    await _store.saveDevice(hubDevice);
    hub.start();
    await hub.load();
    await pumpEventQueue();
    rules = MemRules(hub.controller('hub-dom')!);
  }

  /// Wynik ekranu po zamknięciu.
  final results = <bool?>[];

  /// Edytor sceny [scene] (null = nowa); [local] - w domu jest hub. Zapisy trafiają do [savedScenes].
  Widget sceneApp({Scene? scene, bool local = true, Key? shot, Object? failSave}) => _host(
    shot,
    (context) async => sceneResults.add(
      await Navigator.of(context).push<Scene>(
        MaterialPageRoute(
          builder: (_) => BlockEditorScreen.scene(
            hub: hub,
            service: local ? rules : null,
            scene: scene,
            draftId: draftId,
            info: AutomationsInfo(blocks: blocks, items: others, sunrise: '06:41', sunset: '16:32'),
            catalog: catalog ?? testCatalog(panels: () => panels, sceneBodies: sceneBodies),
            drafts: sceneDrafts,
            saveScene: (s) async {
              if (failSave != null) throw failSave;
              savedScenes.add(s);
            },
            openSceneForm: (_, s) async => sceneForm?.call(s),
            now: DateTime(2026, 1, 5, 19, 30),
          ),
        ),
      ),
    ),
  );
  late final RuleDrafts sceneDrafts = RuleDrafts('dom', cache: cache, scenes: true);
  final savedScenes = <Scene>[];
  final sceneResults = <Scene?>[];

  /// Formularz sceny: co odda.
  Scene? Function(Scene)? sceneForm;

  static Widget _host(Key? shot, Future<void> Function(BuildContext) open) => RepaintBoundary(
    key: shot,
    child: TermostatApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(onPressed: () => open(context), child: const Text('otwórz')),
          ),
        ),
      ),
    ),
  );

  /// Lista automatyk tego domu.
  Widget list() => _home(AutomationsScreen(hub: hub, controller: rules.hub, service: rules, drafts: drafts));

  /// Lista scen; [scenes] trzyma je w pamięci.
  Widget sceneList({bool pick = false}) => _home(ScenePickerScreen(hub: hub, pick: pick, drafts: sceneDrafts));
  late final SceneStore scenes = LocalSceneStore(cache: cache);

  Widget _home(Widget home) => testServices(
    store: _store,
    manager: _manager,
    scenes: scenes,
    child: TermostatApp(home: home),
  );

  Widget app({Key? shot}) => _host(
    shot,
    (context) async => results.add(
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => BlockEditorScreen(
            hub: hub,
            service: rules,
            initial: initial == null ? stacks.firstOrNull : Automation.fromJson('regula', initial!),
            more: stacks.skip(1).toList(),
            draftId: draftId,
            start: start,
            info: AutomationsInfo(blocks: blocks, items: [...stacks, ...others], sunrise: '06:41', sunset: '16:32'),
            catalog: catalog ?? testCatalog(panels: () => panels, sceneBodies: sceneBodies),
            drafts: drafts,
            openForm: openForm,
            now: DateTime(2026, 1, 5, 19, 30),
          ),
        ),
      ),
    ),
  );
}

/// Prawdziwe kroje do zrzutów (z pamięci podręcznej Fluttera).
/// Obszar zrzutu.
const shotKey = Key('zrzut');

/// Zapisuje [shotKey] do `SHOTS/<name>.png`; bez SHOTS nic nie robi.
Future<void> saveShot(WidgetTester tester, String name) async {
  const dir = String.fromEnvironment('SHOTS');
  if (dir.isEmpty) return;
  // Cienie jak w aplikacji (testy rysują je domyślnie jako czarne ramki).
  debugDisableShadows = false;
  for (final e in find.byWidgetPredicate((w) => w is RenderObjectWidget).evaluate()) {
    e.renderObject?.markNeedsPaint();
  }
  await tester.pump();
  final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(shotKey));
  await tester.runAsync(() async {
    final image = await box.toImage(pixelRatio: 2);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name.png').writeAsBytes(png!.buffer.asUint8List());
  });
  debugDisableShadows = true;
}

Future<void> loadShotFonts() async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  // Zależnie od systemu pliki nazywają się `roboto-regular.ttf` albo `Roboto-Regular.ttf`, a Linux to rozróżnia.
  final files = {for (final f in Directory(dir).listSync().whereType<File>()) f.uri.pathSegments.last.toLowerCase(): f};
  Future<ByteData> font(String f) async => ByteData.sublistView(await files[f]!.readAsBytes());
  final roboto = FontLoader('Roboto');
  for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']) {
    roboto.addFont(font(f));
  }
  await roboto.load();
  await (FontLoader('MaterialIcons')..addFont(font('materialicons-regular.otf'))).load();
}
