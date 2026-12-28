// Podgląd ekranów klucza kopii i wymiany huba na zmyślonym domu: bez konta, internetu i prawdziwego huba.
// flutter build web -t tool/web_demo/backup_demo.dart; adres: ?widok=zaszyfrowana|gotowe|brak-sieci|przerwane|znow-jawna|inny-klucz|dawne|wymiana[-telefon]

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:homeautomation/app_shell.dart';
import 'package:homeautomation/controllers/device_hub.dart';
import 'package:homeautomation/data/backup_key.dart';
import 'package:homeautomation/data/backup_key_setup.dart';
import 'package:homeautomation/data/connection_manager.dart';
import 'package:homeautomation/data/dashboard_store.dart';
import 'package:homeautomation/data/device_icons.dart';
import 'package:homeautomation/data/device_store.dart';
import 'package:homeautomation/data/discovery.dart';
import 'package:homeautomation/data/hub_replace.dart';
import 'package:homeautomation/data/pairing.dart';
import 'package:homeautomation/data/room_store.dart';
import 'package:homeautomation/models/device_type.dart';
import 'package:homeautomation/models/home.dart';
import 'package:homeautomation/provisioning/ble_transport.dart';
import 'package:homeautomation/services.dart';
import 'package:homeautomation/ui/backup_key_screen.dart';
import 'package:homeautomation/ui/hub_replace_screen.dart';

import 'demo_backup_hub.dart';
import 'demo_home.dart';

const _hub = 'hub-demo01', _old = 'hub-demo00';

class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredThermostat>> watch() => const Stream.empty();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  DeviceIcons.instance = DeviceIcons(cache: MemoryTextCache());
  final view = Uri.base.queryParameters['widok'] ?? 'jawna';
  final access = DemoAccess(DemoHome())
    ..homeId = 'dom'
    ..homeOwnerUid = DemoHome.owner;
  final store = access.home.store, keys = MemoryBackupKeyStore();
  final hub = DemoBackupHub(
    store,
    id: _hub,
    home: 'dom',
    devices: const ['lampa-salon', 'gniazdko-kuchnia', 'czujnik-ogrod', 'rolety-taras'],
  );
  final setup = BackupKeySetup(
    store: store,
    homeId: 'dom',
    hubId: _hub,
    keys: keys,
    api: hub.api,
    poll: const Duration(milliseconds: 300),
    patience: Duration(seconds: view == 'brak-sieci' ? 2 : 20),
  );
  store.set('homes/dom/deviceIndex', {
    _hub: {'type': 'hub', 'name': 'Hub nowy'},
    if (view.startsWith('wymiana')) _old: {'type': 'hub', 'name': 'Hub stary'},
    for (final d in hub.devices) d: {'type': 'switch', 'name': d, 'via': _old},
  });
  await hub.sync();

  final key = await BackupKey.random();
  Future<void> seal() async {
    await setup.propose(key);
    await setup.finish(key);
  }

  Widget screen = BackupKeyScreen(setup: setup);
  switch (view) {
    case 'zaszyfrowana':
      await seal();
    case 'gotowe':
      screen = BackupKeySetupScreen(setup: setup, ready: key);
    case 'brak-sieci':
      hub.online = false;
      screen = BackupKeySetupScreen(setup: setup, ready: key);
    case 'przerwane':
      hub.online = false;
      await setup.propose(key);
    case 'znow-jawna':
      await seal();
      await hub.flash(withKeys: false);
    case 'inny-klucz':
      await seal();
      hub.active = (await BackupKey.random()).publicHex;
      await hub.sync();
    case 'dawne':
      for (final (id, name) in const [('hub-demo98', 'Hub testowy'), ('hub-demo99', 'Hub w piwnicy')]) {
        store.set('homes/dom/hubBackups/$id', {
          'ts': 1796000000000,
          'data': {
            'hub': id,
            'config': {'name': name},
          },
        });
      }
      screen = OldBackupsScreen(setup: setup, list: await setup.oldPlain());
    case 'wymiana' || 'wymiana-telefon':
      final sealed = await BackupKey.seal(
        key.publicKey,
        _old,
        jsonEncode({...hub.data, 'hub': _old, 'backupKey': key.publicHex}),
      );
      store.set('homes/dom/hubBackups/$_old', {
        'ts': 1798300000000,
        'fw': '0.3.68',
        'enc': {'v': 2, 'kid': sealed.kid, 'box': sealed.box},
      });
      if (view == 'wymiana-telefon') await keys.write('dom', BackupKeyRing()..confirm(_old, key));
  }

  final devices = MemoryDeviceStore(), discovery = _NoDiscovery();
  await devices.saveDevice(const PairedDevice(id: _hub, name: 'Hub nowy', type: DeviceType.hub));
  final manager = ConnectionManager(store: devices, discovery: discovery, cloud: access);
  if (view.startsWith('wymiana')) {
    final list = DeviceHub(
      store: devices,
      manager: manager,
      cloud: access,
      home: const Home(id: 'dom', name: 'Dom', ownerUid: DemoHome.owner),
    );
    await list.load();
    screen = HubReplaceScreen(
      newHub: list.controller(_hub)!,
      hub: list,
      newHubDevices: () async => hub.devices,
      restore: (_) async => const HubRestoreResult(devices: 4, config: true, backupKey: 'adopted'),
    );
  }
  runApp(
    Services(
      store: devices,
      discovery: discovery,
      manager: manager,
      pairing: PairingService(store: devices),
      cloud: access,
      provisioning: BleProvisioningBackend(),
      rooms: AccountRoomStore(access),
      backupKeys: keys,
      child: AppShell(home: screen),
    ),
  );
}
