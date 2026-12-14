// Atrapa urządzenia HomeAutomation (kontrakt v2) do testów aplikacji bez sprzętu.
//
//   dart run tool/fake_device.dart [--type thermostat|switch|dimmer|hub|btnode] [--port 8080]
//       [--id termostat-ab12cd] [--name Salon] [--token <hex>] [--no-mdns] [--fast]
//       [--channels 4] [--prov softap] [--pop ab12cd34] [--no-cloud] [--wf43]
//
// Węzeł switch4 (pkt 9.4, 10.1): --type switch --channels 4 --prov softap --pop ab12cd34 --no-cloud
// (wielokanałowy ma 2 wejścia na kanał: wejścia k i k+N → kanał k)
//
// Kilka urządzeń naraz: osobne procesy z innym --port i --id.
// Klawisze (Enter po każdym): k/j = gałka +/-0,5 (termostat), f = awaria czujnika (termostat),
// w = przycisk na ścianie (światło; w1..w8 = wejście węzła wielokanałowego, l1..l8 = długie naciśnięcie,
// x1..x8 = usterka wejścia, h65 = temperatura w obudowie 65 °C), c / u = bramka Bluetooth: zegarek połączony /
// układ Bluetooth nie odpowiada, b = zajęty (503 busy), p = kod parowania, s = stan,
// t = token, q = koniec.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';

import 'fake/fake_thermostat_server.dart';
import 'fake/mdns_responder.dart';

Future<void> main(List<String> argv) async {
  final parser = ArgParser()
    ..addOption('type', defaultsTo: 'thermostat', allowed: ['thermostat', 'switch', 'dimmer', 'hub', 'btnode', 'clock'], help: 'Typ urządzenia')
    ..addOption('port', defaultsTo: '8080', help: 'Port HTTP/WebSocket')
    ..addOption('id', help: 'Identyfikator (domyślnie termostat-ab12cd / swiatlo-0c4f21)')
    ..addOption('name', help: 'Nazwa urządzenia')
    ..addOption('token', help: 'Stały token (64 hex); domyślnie losowy przy każdym starcie')
    ..addFlag('mdns', defaultsTo: true, help: 'Ogłaszaj się przez mDNS (_homeauto._tcp)')
    ..addFlag('fast', help: 'Stan co 5 s zamiast co 30 s')
    ..addOption('channels', defaultsTo: '1', help: 'Kanały przełącznika (pkt 10.1)')
    ..addOption('prov', defaultsTo: 'ble', allowed: ['ble', 'softap'], help: 'Konfiguracja WiFi (pkt 9.4)')
    ..addOption('pop', help: 'Kod PoP z naklejki - parowanie kodem PoP zamiast 6 cyfr (pkt 2)')
    ..addFlag('cloud', defaultsTo: true, help: 'Obsługa /api/cloud (--no-cloud = węzeł klasy B)')
    ..addFlag('wf43', help: 'Termostat z ekranem WF43 (fwId thermostat-wf43, jasność ekranu w Config)')
    ..addFlag('help', abbr: 'h', negatable: false);
  final args = parser.parse(argv);
  if (args.flag('help')) {
    stdout.writeln(parser.usage);
    return;
  }

  final type = args.option('type')!;
  final period = Duration(seconds: args.flag('fast') ? 5 : 30);
  final FakeDevice fake = type == 'clock'
      ? FakeClock(
          id: args.option('id') ?? 'zegar-ab12cd',
          name: args.option('name') ?? 'Biurko',
          token: args.option('token'),
          statePeriod: period,
          log: stdout.writeln,
        )
      : type == 'btnode'
      ? FakeBtNode(
          id: args.option('id') ?? 'bt-a1b2c3',
          name: args.option('name') ?? 'Bramka Bluetooth',
          token: args.option('token'),
          statePeriod: period,
          log: stdout.writeln,
        )
      : type == 'hub'
      ? FakeHub(
          id: args.option('id') ?? 'hub-51e96c',
          name: args.option('name') ?? 'Hub',
          token: args.option('token'),
          statePeriod: period,
          log: stdout.writeln,
        )
      : type == 'thermostat'
      ? FakeThermostat(
          id: args.option('id') ?? 'termostat-ab12cd',
          name: args.option('name') ?? 'Salon',
          token: args.option('token'),
          wf43: args.flag('wf43'),
          statePeriod: period,
          log: stdout.writeln,
        )
      : FakeLight(
          id: args.option('id') ?? 'swiatlo-0c4f21',
          name: args.option('name') ?? 'Salon - sufit',
          dimmable: type == 'dimmer',
          channels: int.parse(args.option('channels')!),
          token: args.option('token'),
          statePeriod: period,
          log: stdout.writeln,
        );
  fake
    ..softAp = args.option('prov') == 'softap'
    ..pop = args.option('pop')
    ..cloudCapable = type != 'clock' && args.flag('cloud');
  await fake.start(port: int.parse(args.option('port')!));

  final ips = [
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
      for (final a in i.addresses)
        if (!a.isLoopback) a.address,
  ];
  stdout
    ..writeln('Atrapa ${fake.typeWire} ${fake.id} („${fake.deviceName}”) słucha na porcie ${fake.port}')
    ..writeln('Adresy: ${ips.map((ip) => '$ip:${fake.port}').join(', ')}')
    ..writeln('Emulator Androida: 10.0.2.2:${fake.port}')
    ..writeln('Token: ${fake.token}');

  MdnsResponder? mdns;
  if (args.flag('mdns')) {
    mdns = MdnsResponder(
      instance: fake.id,
      port: fake.port,
      txt: {
        'id': fake.id,
        'type': fake.typeWire,
        'api': '2',
        'fw': fake.fw,
        if (fake.softAp) 'prov': 'softap',
        if (fake.channelCount > 1) 'ch': '${fake.channelCount}',
      },
      log: stdout.writeln,
    );
    await mdns.start();
  }
  stdout.writeln(
    'Klawisze: k/j gałka · f awaria · w / w1..w8 przycisk / wejście · l1..l8 długie naciśnięcie · x1..x8 usterka wejścia '
    '· h65 temperatura w obudowie · b zajęty · p kod · s stan · t token · q koniec',
  );

  late StreamSubscription<String> sub;
  Future<void> quit() async {
    mdns?.stop();
    await fake.stop();
    await sub.cancel();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen((_) => quit());
  sub = stdin.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
    switch ((line.trim(), fake)) {
      case ('k', final FakeThermostat t):
        t.knob(0.1);
      case ('j', final FakeThermostat t):
        t.knob(-0.1);
      case ('f', final FakeThermostat t):
        t.toggleFault();
        stdout.writeln('Awaria czujnika: ${t.sensorFault ? 'TAK' : 'nie'}');
      case ('w', final FakeLight l):
        l.press();
        stdout.writeln('Światło: ${l.on ? 'włączone' : 'wyłączone'}');
      case (final String c, final FakeLight l) when RegExp(r'^x[1-9]$').hasMatch(c) && l.multi:
        final k = int.parse(c.substring(1));
        if (k <= l.inputs) {
          l.setInputFault(k, !l.inFault.contains(k));
          stdout.writeln('Wejście $k: ${l.inFault.contains(k) ? 'USTERKA (zablokowane)' : 'sprawne'}');
        }
      case (final String c, final FakeLight l) when RegExp(r'^[wl][1-9]$').hasMatch(c) && l.multi:
        final k = int.parse(c.substring(1));
        if (k <= l.inputs) {
          l.press(k, c.startsWith('l'));
          stdout.writeln('Wejście $k → kanały: ${[for (final o in l.chOn) o ? 'wł' : '-'].join(' ')}');
        }
      case (final String c, final FakeLight l) when RegExp(r'^h\d+$').hasMatch(c) && l.multi:
        l.setTemp(double.parse(c.substring(1)));
        stdout.writeln(
          'Temperatura ${l.temp} °C · ostrzeżenie: ${l.overheat ? 'TAK' : 'nie'} · '
          'wyłączenie: ${l.overheatOff ? 'TAK' : 'nie'}',
        );
      case ('c', final FakeBtNode n):
        n.toggleConn();
        stdout.writeln('Połączenia Bluetooth: ${n.bleConns}');
      case ('u', final FakeBtNode n):
        n.toggleBle();
        stdout.writeln('Układ Bluetooth: ${n.bleOk ? 'działa' : 'NIE ODPOWIADA'}');
      case ('b', _):
        fake.busy = !fake.busy;
        stdout.writeln('Zajęty (busy): ${fake.busy ? 'TAK' : 'nie'}');
      case ('p', _):
        stdout.writeln('Kod parowania: ${fake.pairCode ?? '(brak - aplikacja jeszcze nie zaczęła parowania)'}');
      case ('s', _):
        stdout.writeln(const JsonEncoder.withIndent('  ').convert(fake.stateJson()));
      case ('t', _):
        stdout.writeln('Token: ${fake.token}');
      case ('q', _):
        quit();
    }
  });
}
