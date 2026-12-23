import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../controllers/device_controller.dart';
import '../controllers/device_hub.dart';
import '../controllers/field_errors.dart';
import '../data/cloud_access.dart';
import '../data/device_store.dart';
import '../data/errors.dart';
import '../data/hub_api.dart';
import '../data/hub_weather.dart';
import '../data/local_api.dart';
import '../models/device_type.dart';
import '../models/home.dart';
import '../models/hub.dart';
import '../models/hub_warnings.dart';
import '../models/hub_weather.dart';
import '../models/json_utils.dart';
import '../models/thermostat_config.dart';
import '../models/weather_compare.dart';
import '../platform.dart';
import '../services.dart';
import 'automations_screen.dart';
import 'ble_wifi_sensor_screen.dart';
import 'dashboard_tiles.dart' show weatherLabel;
import 'device_admin_section.dart';
import 'format.dart';
import 'hub_ble_screen.dart';
import 'hub_replace_screen.dart';
import 'hub_warnings_screen.dart';
import 'weather_compare_screen.dart';
import 'widget_editor.dart';
import 'widgets.dart';

/// Hub (pkt 11): stan, urządzenia podrzędne, automatyki, sceny, położenie domu i czas, ustawienia wspólne
/// (chmura, telefony, firmware, WiFi).
class HubScreen extends StatefulWidget {
  const HubScreen({super.key, required this.controller, required this.hub, this.locate = phoneLocation});

  final DeviceController<Object?, Object?> controller;
  final DeviceHub hub;

  /// Położenie telefonu (do testów podmieniane).
  final Future<({double lat, double lon})> Function() locate;

  @override
  State<HubScreen> createState() => _HubScreenState();
}

class _HubScreenState extends State<HubScreen> {
  DeviceController<Object?, Object?> get c => widget.controller;

  @override
  void initState() {
    super.initState();
    if (c.connection == null) c.connect();
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _rename() async {
    final name = await showTextInputDialog(context, title: 'Nazwa huba', initial: c.device.name, maxLength: 32);
    if (name == null || !mounted) return;
    final r = await c.sendJson({'name': name});
    if (mounted) showSaveResult(context, r.errors, describeErrors);
  }

  /// Położenie domu - wschód i zachód słońca w automatykach (Set `location`).
  Future<void> _location(Json? current) async {
    // Podpowiedź z ustawień pogody termostatu.
    String? lat = current?['lat']?.toString(), lon = current?['lon']?.toString();
    if (lat == null) {
      for (final t in widget.hub.devices.where((d) => d.type == DeviceType.thermostat)) {
        final cfg = widget.hub.controller(t.id)?.config;
        if (cfg is ThermostatConfig && cfg.weather.lat.isNotEmpty) {
          lat = cfg.weather.lat;
          lon = cfg.weather.lon;
          break;
        }
      }
    }
    final r = await showDialog<(double, double)>(
      context: context,
      builder: (_) => _LocationDialog(lat: lat ?? '', lon: lon ?? '', locate: widget.locate),
    );
    if (r == null || !mounted) return;
    final res = await c.sendJson({
      'location': {'lat': r.$1, 'lon': r.$2},
    });
    if (mounted) showSaveResult(context, res.errors, describeErrors);
  }

  /// Pogoda w hubie (pkt 11): włączenie i nazwa miejsca; bez położenia domu - od razu okno położenia.
  Future<void> _weather(Json? current, Json? location, {String? active}) async {
    final r = await showDialog<(bool, String, String?)>(
      context: context,
      builder: (_) => _WeatherDialog(
        enabled: current?['enabled'] == true,
        place: current?['place'] is String ? current!['place'] as String : '',
        hasLocation: location != null,
        // Wybór źródła - hub 0.3.43+ (pole `source` w Config albo w State `weather`).
        source: current?['source'] is String
            ? current!['source'] as String
            : (active != null ? weatherSourceOpenMeteo : null),
        active: active,
      ),
    );
    if (r == null || !mounted) return;
    final (enabled, place, source) = r;
    final res = await c.sendJson({
      'weather': {'enabled': enabled, if (place.isNotEmpty) 'place': place, 'source': ?source},
    });
    if (!mounted) return;
    showSaveResult(context, res.errors, describeErrors);
    if (res.errors.isEmpty && enabled && location == null) await _location(null);
  }

  Future<void> _calendarNotifyAt(Object? current) async {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(current is String ? current : '19:00');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.parse(m?.group(1) ?? '19'), minute: int.parse(m?.group(2) ?? '0')),
      builder: (ctx, child) =>
          MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (t == null || !mounted) return;
    final res = await c.sendJson({
      'calendarNotifyAt': '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}',
    });
    if (mounted) showSaveResult(context, res.errors, describeErrors);
  }

  Future<void> _setTime() async {
    final api = c.localApi;
    if (api == null) return;
    try {
      await HubApi(api).setTime(DateTime.now());
      _snack('Ustawiono czas huba z telefonu.');
    } on ThermostatException catch (e) {
      _snack(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final s = c.stateJson;
        final cfg = c.config is Map ? (c.config! as Map).cast<String, dynamic>() : null;
        return Scaffold(
          appBar: AppBar(
            title: Text(c.device.name),
            actions: [
              if (s != null && c.canConfig)
                IconButton(tooltip: 'Zmień nazwę', icon: const Icon(Icons.edit), onPressed: _rename),
            ],
          ),
          body: switch (c.phase) {
            ConnectPhase.connecting => ConnectingView(step: c.step),
            _ when s == null => FailedView(
              message: c.error ?? 'Nie udało się połączyć z hubem.',
              needsPairing: c.needsPairing,
              onRetry: c.connect,
              onPair: c.connect,
            ),
            _ => RefreshIndicator(onRefresh: c.connect, child: _body(context, s, cfg)),
          },
        );
      },
    );
  }

  Widget _body(BuildContext context, Json s, Json? cfg) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final location = asObjectOrNull(cfg?['location'], 'location');
    final lastRun = asObjectOrNull(s['lastRun'], 'lastRun');
    final link = switch (s['link']) {
      'ethernet' => 'Ethernet',
      'wifi' => 'WiFi',
      _ => 'brak sieci',
    };
    final local = c.isLocal;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        RouteChip(controller: c),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Urządzenia: ${s['online'] ?? 0} z ${s['devices'] ?? 0} dostępne', style: t.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'Sceny: ${s['scenes'] ?? 0} · automatyki: ${s['automations'] ?? 0}'
                  '${(s['running'] as num? ?? 0) > 0 ? ' · trwa: ${s['running']}' : ''}',
                ),
                Text('Łącze: $link · chmura: ${s['cloud'] == true ? 'połączona' : 'niepołączona'}'),
                if (lastRun != null)
                  Text(
                    'Ostatnio: ${lastRun['kind'] == 'scene' ? 'scena' : 'automatyka'} ${lastRun['id']}'
                    '${lastRun['ok'] == false ? ' (błąd)' : ''}',
                  ),
              ],
            ),
          ),
        ),
        if (s['timeKnown'] == false)
          Card(
            color: cs.errorContainer,
            child: ListTile(
              key: const Key('hubTimeUnknown'),
              leading: Icon(Icons.schedule, color: cs.onErrorContainer),
              title: Text('Hub nie zna czasu', style: TextStyle(color: cs.onErrorContainer)),
              subtitle: Text(
                'Automatyki o godzinie i od słońca czekają. Hub weźmie czas z internetu, RTC albo termostatu.',
                style: TextStyle(color: cs.onErrorContainer),
              ),
              trailing: local && c.canConfig ? TextButton(onPressed: _setTime, child: Text(fromThisDevice)) : null,
            ),
          ),
        const SectionHeader('Hub'),
        ListTile(
          key: const Key('hubDevices'),
          leading: const Icon(Icons.device_hub),
          title: const Text('Urządzenia huba'),
          subtitle: Text(local ? 'Shelly, Sonoff, Tasmota, własne węzły' : 'Dodawanie i usuwanie w sieci domowej'),
          enabled: local,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => HubDevicesScreen(controller: c, hub: widget.hub),
            ),
          ),
        ),
        ListTile(
          key: const Key('hubAutomations'),
          leading: const Icon(Icons.auto_mode),
          title: const Text('Automatyki'),
          subtitle: const Text('Godzina, słońce, stan urządzeń, przyciski - działają w hubie, także bez internetu'),
          enabled: c.canConfig,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => AutomationsScreen(hub: widget.hub, controller: c),
            ),
          ),
        ),
        ListTile(
          key: const Key('hubScenes'),
          leading: const Icon(Icons.auto_awesome),
          title: const Text('Sceny'),
          subtitle: const Text('Wykonuje je hub (całe, z przerwami)'),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => ScenePickerScreen(hub: widget.hub, pick: false)),
          ),
        ),
        ListTile(
          key: const Key('hubLocation'),
          leading: const Icon(Icons.place_outlined),
          title: const Text('Położenie domu'),
          subtitle: Text(
            location == null
                ? 'Nieustawione - potrzebne do wschodu i zachodu słońca'
                : '${location['lat']}, ${location['lon']}',
          ),
          enabled: c.canConfig,
          onTap: () => _location(location),
        ),
        // Pogoda z huba - tylko hub, który ją ma (pole `weather` w State albo Config).
        if (hubHasWeather(s) || (cfg?.containsKey('weather') ?? false))
          ListTile(
            key: const Key('hubWeather'),
            leading: const Icon(Icons.wb_cloudy_outlined),
            title: const Text('Pogoda'),
            subtitle: Text(_weatherText(s, asObjectOrNull(cfg?['weather'], 'weather'), location)),
            enabled: c.canConfig,
            onTap: () => _weather(
              asObjectOrNull(cfg?['weather'], 'weather'),
              location,
              active: HubWeatherNow.fromJson(s['weather'])?.source,
            ),
          ),
        // Dwa źródła (hub 0.3.43+): porównanie prognoz - tylko w sieci domowej (`GET /api/weather/compare`
        // nie ma lustra w chmurze).
        if (_hasSources(s, cfg))
          ListTile(
            key: const Key('hubWeatherCompare'),
            leading: const Icon(Icons.compare_arrows),
            title: const Text('Porównanie prognoz'),
            subtitle: Text(
              c.localApi == null
                  ? 'Tylko w sieci domowej'
                  : 'Open-Meteo i MET Norway obok siebie - które lepiej trafia',
            ),
            enabled: c.localApi != null,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => WeatherCompareScreen(load: () => HubApi(c.localApi!).weatherCompare()),
              ),
            ),
          ),
        // Ostrzeżenia IMGW, alerty i dzień liturgiczny (hub 0.3.44+): ustawienia i bieżące dane ze State.
        if (hubHasWarnings(cfg)) ...[
          ListTile(
            key: const Key('hubWarnings'),
            leading: const Icon(Icons.warning_amber_outlined),
            title: const Text('Ostrzeżenia i alerty'),
            subtitle: Text(hubWarningsSummary(cfg!, s)),
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => HubWarningsScreen(controller: c))),
          ),
          HubWarningsStatus(state: s),
        ],
        // Kalendarz domu (pkt 11): godzina przypomnień „jutro: Plastik” - hub z polem `calendarNotifyAt` w Config.
        if (cfg?.containsKey('calendarNotifyAt') ?? false)
          ListTile(
            key: const Key('hubCalendarNotifyAt'),
            leading: const Icon(Icons.event_note_outlined),
            title: const Text('Przypomnienia z kalendarza'),
            subtitle: Text('Dzień wcześniej o ${cfg?['calendarNotifyAt'] ?? '19:00'} (wywóz śmieci, urodziny, daty)'),
            enabled: c.canConfig,
            onTap: () => _calendarNotifyAt(cfg?['calendarNotifyAt']),
          ),
        // Wymiana huba (kontrakt „Kopia konfiguracji”): ten hub przejmuje urządzenia innego huba z jego kopii w chmurze.
        if (canReplaceHub(widget.hub, c.device.id))
          ListTile(
            key: const Key('hubReplace'),
            leading: const Icon(Icons.swap_horiz),
            title: const Text('Wymiana huba'),
            subtitle: Text(
              local && c.canConfig
                  ? 'Przejmij urządzenia starego huba z jego kopii w chmurze'
                  : 'W sieci domowej, z pełnym dostępem do tego huba',
            ),
            enabled: local && c.canConfig,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<bool>(builder: (_) => HubReplaceScreen(newHub: c, hub: widget.hub)),
            ),
          ),
        DeviceAdminSection(
          controller: c,
          cloudLinked: s['cloud'] == true,
          uptime: s['uptime'] is num ? (s['uptime'] as num).toInt() : null,
        ),
      ],
    );
  }
}

/// Hub z dwoma źródłami pogody (0.3.43+): `source` w Config `weather` albo w State `weather`.
bool _hasSources(Json s, Json? cfg) {
  final w = cfg?['weather'];
  return (w is Map && w.containsKey('source')) || HubWeatherNow.fromJson(s['weather'])?.source != null;
}

/// Opis pogody na liście: bieżąca pogoda albo dlaczego jej nie ma.
String _weatherText(Json s, Json? cfg, Json? location) {
  final now = HubWeatherNow.fromJson(s['weather']);
  if (now != null) {
    return [
      if (now.temp != null) fmtTemp(now.temp),
      weatherLabel(now.icon),
      ?now.place,
      if (now.source != null) weatherSourceName(now.source),
      if ((now.age ?? 0) > 3600) 'sprzed ${now.age! ~/ 60} min',
    ].join(' · ');
  }
  if (cfg?['enabled'] != true) return 'Wyłączona - hub może pobierać pogodę i prognozę dla domu';
  if (location == null) return 'Ustaw położenie domu';
  return 'Hub jeszcze nie pobrał pogody';
}

class _WeatherDialog extends StatefulWidget {
  const _WeatherDialog({
    required this.enabled,
    required this.place,
    required this.hasLocation,
    this.source,
    this.active,
  });

  final bool enabled;
  final String place;
  final bool hasLocation;

  /// Wybrane źródło (`openmeteo` / `metno`); null = hub bez wyboru źródła (przed 0.3.43).
  final String? source;

  /// Źródło, z którego hub teraz podaje dane (pole `source` w State `weather`).
  final String? active;

  @override
  State<_WeatherDialog> createState() => _WeatherDialogState();
}

class _WeatherDialogState extends State<_WeatherDialog> {
  // Pierwsze otwarcie (bez nazwy miejsca) - od razu włączona.
  late bool _enabled = widget.enabled || widget.place.isEmpty;
  late final _place = TextEditingController(text: widget.place);
  late String? _source = widget.source;

  @override
  void dispose() {
    _place.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // `place` 1-32 B (UTF-8) - polskie litery to 2 B.
    final tooLong = utf8.encode(_place.text.trim()).length > 32;
    return AlertDialog(
      title: const Text('Pogoda'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            key: const Key('weatherEnabled'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Pobieraj pogodę'),
            subtitle: Text(
              _source == null
                  ? 'Open-Meteo co 15 min, prognoza co godzinę - dla kafelków, automatyk i zegara'
                  : 'Hub pobiera z obu źródeł - dla kafelków, automatyk i zegarów idzie wybrane',
            ),
            value: _enabled,
            onChanged: (v) => setState(() => _enabled = v),
          ),
          if (_source != null) ...[
            const SizedBox(height: 8),
            Text('Źródło dla zegarów i kafelków', style: Theme.of(context).textTheme.labelLarge),
            RadioGroup<String>(
              groupValue: _source,
              onChanged: (v) => setState(() => _source = v),
              child: Column(
                children: [
                  for (final s in weatherSources)
                    RadioListTile<String>(
                      key: Key('weatherSource-$s'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      enabled: _enabled,
                      value: s,
                      title: Text(weatherSourceName(s)),
                      subtitle: widget.active == s ? const Text('teraz używane') : null,
                    ),
                ],
              ),
            ),
            if (widget.active != null && widget.source != null && widget.active != widget.source)
              Text(
                key: const Key('weatherSourceFallback'),
                'Wybrane ${weatherSourceName(widget.source)} nie ma świeżych danych - hub używa '
                '${weatherSourceName(widget.active)}.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
          TextField(
            key: const Key('weatherPlace'),
            controller: _place,
            enabled: _enabled,
            decoration: InputDecoration(
              labelText: 'Nazwa miejsca (np. Kraków)',
              errorText: tooLong ? 'Za długa (najwyżej 32 bajty)' : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          if (!widget.hasLocation)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('Hub potrzebuje położenia domu - po zapisaniu ustawisz je z telefonu albo ręcznie.'),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(
          key: const Key('weatherOk'),
          onPressed: tooLong ? null : () => Navigator.pop(context, (_enabled, _place.text.trim(), _source)),
          child: const Text('Zapisz'),
        ),
      ],
    );
  }
}

class _LocationDialog extends StatefulWidget {
  const _LocationDialog({required this.lat, required this.lon, required this.locate});

  final String lat;
  final String lon;
  final Future<({double lat, double lon})> Function() locate;

  @override
  State<_LocationDialog> createState() => _LocationDialogState();
}

class _LocationDialogState extends State<_LocationDialog> {
  late final _lat = TextEditingController(text: widget.lat);
  late final _lon = TextEditingController(text: widget.lon);
  bool _locating = false;
  String? _error;

  /// Z telefonu: 3 miejsca po przecinku (ok. 100 m) - dla pogody i słońca wystarczy.
  Future<void> _fromPhone() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      final p = await widget.locate();
      _lat.text = p.lat.toStringAsFixed(3);
      _lon.text = p.lon.toStringAsFixed(3);
    } on ThermostatException catch (e) {
      _error = e.message;
    }
    if (mounted) setState(() => _locating = false);
  }

  @override
  void dispose() {
    _lat.dispose();
    _lon.dispose();
    super.dispose();
  }

  double? _parse(TextEditingController c, double max) {
    final v = double.tryParse(c.text.trim().replaceAll(',', '.'));
    return v == null || v.abs() > max ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    final lat = _parse(_lat, 90), lon = _parse(_lon, 180);
    return AlertDialog(
      title: const Text('Położenie domu'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('lat'),
            controller: _lat,
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            decoration: const InputDecoration(labelText: 'Szerokość (np. 49.894)'),
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            key: const Key('lon'),
            controller: _lon,
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            decoration: const InputDecoration(labelText: 'Długość (np. 20.609)'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          if (hasPhoneLocation)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const Key('locationGps'),
                icon: _locating
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.my_location),
                label: const Text('Z telefonu'),
                onPressed: _locating ? null : _fromPhone,
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(
          key: const Key('locationOk'),
          onPressed: lat == null || lon == null ? null : () => Navigator.pop(context, (lat, lon)),
          child: const Text('Zapisz'),
        ),
      ],
    );
  }
}

/// Urządzenia huba (pkt 11): lista z `GET /api/devices`, sterowanie, „Do chmury” (`deviceIndex/{id}/via`),
/// usuwanie, wykrywanie i dodawanie. Tylko w sieci domowej.
class HubDevicesScreen extends StatefulWidget {
  const HubDevicesScreen({super.key, required this.controller, required this.hub});

  final DeviceController<Object?, Object?> controller;
  final DeviceHub hub;

  @override
  State<HubDevicesScreen> createState() => _HubDevicesScreenState();
}

class _HubDevicesScreenState extends State<HubDevicesScreen> {
  late final HubApi? _api = widget.controller.localApi == null ? null : HubApi(widget.controller.localApi!);
  Future<List<HubChild>>? _load;

  String get _hubId => widget.controller.device.id;

  @override
  void initState() {
    super.initState();
    _load = _api?.devices();
  }

  void _reload() => setState(() {
    _load = _api?.devices();
  });

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  /// Własny węzeł ma nazwę w swoim Config - hub w `GET /api/devices` podaje tę z chwili przypisania, więc
  /// bierzemy bieżącą znaną aplikacji (inaczej po zmianie nazwy trzeba by przypisywać od nowa).
  String _name(HubChild d) => (d.adapter == HubAdapter.ownNode ? widget.hub.device(d.id)?.name : null) ?? d.label;

  CloudAccess get _cloud => Services.of(context).cloud;

  bool get _canLink => _cloud.available && _cloud.isHomeOwner && _cloud.homeId != null;

  /// Właściciel: wpis `deviceIndex/{id}` z `via` - od tego hub pisze lustro i bierze polecenia z chmury.
  Future<void> _link(HubChild d) async {
    final type = d.type;
    if (type == null) {
      _snack('Hub jeszcze sprawdza typ urządzenia - spróbuj za chwilę.');
      return;
    }
    try {
      await writeDeviceIndex(_cloud.store, _cloud.homeId!, d.id, DeviceType.fromWire(type), _name(d), via: _hubId);
      _snack('Zapisano. Hub połączy „${_name(d)}” z chmurą w ciągu 5 minut.');
      await widget.hub.load();
    } on Object catch (e) {
      _snack('Nie zapisano: $e');
    }
  }

  Future<void> _delete(HubChild d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Usunąć „${_name(d)}” z huba?'),
        content: const Text('Hub przestanie nim sterować, a automatyki z tym urządzeniem przestaną działać.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Usuń')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _api!.deleteDevice(d.id);
      // Wpisy w bazie usuwa aplikacja (pkt 11).
      if (_canLink) {
        final h = _cloud.homeId!;
        await _cloud.store.write('homes/$h/deviceIndex/${d.id}', null).catchError((_) {});
        await _cloud.store.write('homes/$h/devices/${d.id}', null).catchError((_) {});
      }
      _reload();
      unawaited(widget.hub.load());
    } on ThermostatException catch (e) {
      _snack(e.message);
    }
  }

  Future<void> _toggle(HubChild d, bool on) async {
    try {
      final r = await _api!.setDevice(d.id, {'on': on});
      if (r.pending) {
        _snack('Urządzenie odpowie za chwilę.');
      } else if (r.errors.isNotEmpty) {
        _snack(describeErrors(r.errors));
      }
      _reload();
    } on ThermostatException catch (e) {
      _snack(e.message);
    }
  }

  /// „Dodaj czujnik Bluetooth” (pkt 11 „Czujniki Bluetooth”, przez węzły `btnode`).
  Future<void> _ble() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => HubBleScreen(api: _api!, canLink: _canLink, hubId: _hubId),
      ),
    );
    if (added == true) {
      _reload();
      unawaited(widget.hub.load());
    }
  }

  /// Czujnik `btsensor` prosto przez WiFi (pkt 15.7, hub 0.3.35+).
  Future<void> _bleWifi() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            BleWifiSensorScreen(api: _api!, hubId: _hubId, hubIp: _api.api.endpoint.host, canLink: _canLink),
      ),
    );
    if (added == true) {
      _reload();
      unawaited(widget.hub.load());
    }
  }

  Future<void> _discover() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => HubDiscoverScreen(api: _api!, canLink: _canLink, hubId: _hubId),
      ),
    );
    if (added == true) {
      _reload();
      unawaited(widget.hub.load());
    }
  }

  String _error(String e) => switch (e) {
    'offline' => 'niedostępne',
    'unauthorized' => 'zły token',
    'password' => 'złe hasło',
    'not_gen2' => 'stary Shelly (Gen1) - nieobsługiwany',
    'key' => 'Zły klucz urządzenia (albo go brak)',
    _ => e,
  };

  /// eWeLink: nowy `devicekey` - ten sam wpis (`id`) z poprawionym `localKey`.
  Future<void> _fixKey(HubChild d) async {
    final ble = d.adapter == HubAdapter.ble;
    final key = await showDialog<String>(
      context: context,
      builder: (_) => ble ? BleKeyDialog(device: d) : _EwelinkKeyDialog(device: d),
    );
    if (key == null || !mounted) return;
    try {
      await _api!.addDevice({
        'adapter': d.adapter.wire,
        // Czujnik Bluetooth nie ma adresu IP.
        if (!ble) 'host': d.host,
        'id': d.id,
        'deviceId': ?d.deviceId,
        'localKey': key,
        'channel': ?d.channel,
        'channels': ?d.channels,
        'name': ?d.name,
        'type': ?d.type,
        if (!d.mirror) 'mirror': false,
      });
      _snack('Zapisano nowy klucz. Hub sprawdzi go przy najbliższym ogłoszeniu urządzenia.');
      _reload();
    } on ThermostatException catch (e) {
      _snack(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Urządzenia huba'),
        actions: [
          if (_api != null)
            IconButton(
              key: const Key('hubBle'),
              tooltip: 'Dodaj czujnik Bluetooth',
              icon: const Icon(Icons.bluetooth_searching),
              onPressed: _ble,
            ),
          if (_api != null && canSetUpDevices)
            IconButton(
              key: const Key('hubBleWifi'),
              tooltip: 'Dodaj czujnik WiFi (zasilanie USB)',
              icon: const Icon(Icons.usb),
              onPressed: _bleWifi,
            ),
          IconButton(tooltip: 'Odśwież', icon: const Icon(Icons.refresh), onPressed: _reload),
        ],
      ),
      floatingActionButton: _api == null
          ? null
          : FloatingActionButton.extended(
              key: const Key('hubDiscover'),
              heroTag: null,
              onPressed: _discover,
              icon: const Icon(Icons.search),
              label: const Text('Szukaj w sieci'),
            ),
      body: _api == null
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Urządzenia huba dodaje się i usuwa w sieci domowej.'),
              ),
            )
          : FutureBuilder<List<HubChild>>(
              future: _load,
              builder: (context, snap) {
                if (snap.hasError) {
                  final e = snap.error;
                  return Center(child: Text(e is ThermostatException ? e.message : '$e'));
                }
                final list = snap.data;
                if (list == null) return const Center(child: CircularProgressIndicator());
                return ListView(
                  padding: const EdgeInsets.only(bottom: 96),
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                      child: Text(
                        'Własne węzły przypisuje się w ich ustawieniach („Przypisz do huba”). '
                        'Obce (Shelly, Sonoff DIY, Sonoff z eWeLink, Tasmota) - „Szukaj w sieci”, czujniki Bluetooth - '
                        'ikona Bluetooth u góry (potrzebny węzeł btnode). Adresy urządzeń '
                        'najlepiej zarezerwować w routerze (hub śledzi zmiany adresu tylko Sonoffów z eWeLink).',
                      ),
                    ),
                    if (list.isEmpty) const ListTile(title: Text('Hub nie ma jeszcze urządzeń.')),
                    for (final d in list)
                      ListTile(
                        key: Key('hubChild-${d.id}'),
                        leading: Icon(
                          d.type == 'sensor' ? Icons.sensors : Icons.lightbulb_outline,
                          color: d.online ? null : cs.outline,
                        ),
                        title: Text(_name(d)),
                        onTap: (d.adapter == HubAdapter.ewelink || d.adapter == HubAdapter.ble) && d.error == 'key'
                            ? () => _fixKey(d)
                            : null,
                        subtitle: Text(
                          [
                            d.adapter.label,
                            if (d.host.isNotEmpty) d.host,
                            if (d.adapter == HubAdapter.ble && d.state['via'] is String) 'przez ${d.state['via']}',
                            if (d.adapter == HubAdapter.ble && d.state['battery'] is num)
                              'bateria ${(d.state['battery'] as num).round()} %',
                            if (d.model != null) d.model!,
                            d.online ? 'dostępne' : 'niedostępne',
                            if (d.error != null) _error(d.error!),
                            if (!d.mirror) 'tylko automatyki' else if (d.linked) 'w chmurze' else 'tylko w domu',
                          ].join(' · '),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (d.online && (d.type == 'switch' || d.type == 'dimmer'))
                              Switch(
                                key: Key('hubChildSwitch-${d.id}'),
                                value: d.state['on'] == true,
                                onChanged: (v) => _toggle(d, v),
                              ),
                            PopupMenuButton<String>(
                              onSelected: (a) => switch (a) {
                                'link' => _link(d),
                                'key' => _fixKey(d),
                                _ => _delete(d),
                              },
                              itemBuilder: (_) => [
                                if (d.mirror && !d.linked && _canLink)
                                  const PopupMenuItem(value: 'link', child: Text('Do chmury')),
                                if (d.adapter == HubAdapter.ewelink || d.adapter == HubAdapter.ble)
                                  const PopupMenuItem(value: 'key', child: Text('Zmień klucz urządzenia')),
                                const PopupMenuItem(value: 'delete', child: Text('Usuń z huba')),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}

/// Wykrywanie (`GET /api/discover`: skan ~10 s w tle, odpytywanie co 1 s) i dodawanie znalezionych.
class HubDiscoverScreen extends StatefulWidget {
  const HubDiscoverScreen({
    super.key,
    required this.api,
    required this.canLink,
    required this.hubId,
    this.interval = const Duration(seconds: 1),
  });

  final HubApi api;
  final bool canLink;
  final String hubId;
  final Duration interval;

  @override
  State<HubDiscoverScreen> createState() => _HubDiscoverScreenState();
}

class _HubDiscoverScreenState extends State<HubDiscoverScreen> {
  HubDiscovery? _result;
  String? _error;
  Timer? _timer;
  bool _added = false;

  @override
  void initState() {
    super.initState();
    _poll();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _poll() async {
    try {
      final r = await widget.api.discover();
      if (!mounted) return;
      setState(() {
        _result = r;
        _error = null;
      });
      if (r.scanning) _timer = Timer(widget.interval, _poll);
    } on ThermostatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _add(HubFound f) async {
    if (f.adapter == HubAdapter.tuya) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tuya hub obsłuży w kolejnej wersji. Można ją przeflashować na Tasmotę.')),
      );
      return;
    }
    // Własny węzeł: token dla huba wystawia sam węzeł (telefon z poziomem `config`) - bez niego hub odpowiada
    // „Zły token węzła”. Droga: ekran urządzenia → „Przypisz do huba”.
    if (f.adapter == HubAdapter.ownNode) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('ownNodeHowTo'),
          title: Text('Dodaj ${f.id ?? f.host} do huba'),
          content: const Text(
            'Węzeł HomeAutomation sam wystawia hubowi token, więc nie dodaje się go stąd.\n\n'
            '1. Sparuj go w tym telefonie: Urządzenia → Dodaj urządzenie → „Urządzenie już działa w sieci '
            'domowej” (kod z ekranu albo z naklejki).\n'
            '2. Na ekranie urządzenia, w ustawieniach: „Przypisz do huba”.',
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Rozumiem'))],
        ),
      );
      return;
    }
    final List<Json>? reqs;
    if (f.adapter == HubAdapter.ewelink) {
      reqs = await showDialog<List<Json>>(
        context: context,
        builder: (_) => _EwelinkDialog(found: f),
      );
    } else {
      final r = await showDialog<Json>(
        context: context,
        builder: (_) => _AddDeviceDialog(found: f),
      );
      reqs = r == null ? null : [r];
    }
    if (reqs == null || reqs.isEmpty || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final cloud = Services.of(context).cloud;
    try {
      final names = <String>[];
      for (final req in reqs) {
        final id = await widget.api.addDevice(req);
        _added = true;
        // Właściciel od razu wpisuje urządzenie do chmury, gdy typ jest znany (pkt 11).
        final type = (req['type'] as String?) ?? f.type;
        if (widget.canLink && type != null) {
          await writeDeviceIndex(
            cloud.store,
            cloud.homeId!,
            id,
            DeviceType.fromWire(type),
            (req['name'] as String?) ?? id,
            via: widget.hubId,
          );
        }
        names.add((req['name'] as String?) ?? id);
      }
      messenger.showSnackBar(SnackBar(content: Text('Dodano ${names.join(', ')}.')));
      setState(
        () => _result = _result == null
            ? null
            : HubDiscovery(scanning: _result!.scanning, age: _result!.age, found: [..._result!.found]..remove(f)),
      );
    } on ThermostatException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_added);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Szukaj w sieci')),
        body: ListView(
          children: [
            if (r == null || r.scanning) const LinearProgressIndicator(),
            ListTile(
              title: Text(
                _error ??
                    (r == null || r.scanning
                        ? 'Hub szuka urządzeń w sieci (ok. 10 s)…'
                        : 'Znalezione, jeszcze niedodane: ${r.found.length}'),
              ),
              trailing: r != null && !r.scanning
                  ? TextButton(onPressed: _poll, child: const Text('Jeszcze raz'))
                  : null,
            ),
            for (final f in r?.found ?? const <HubFound>[])
              ListTile(
                key: Key('found-${f.host}'),
                leading: const Icon(Icons.add_circle_outline),
                title: Text(
                  f.adapter == HubAdapter.ewelink
                      ? 'Sonoff ${ewelinkMultiChannel(f.model) ? '(listwa)' : ''}'.trim()
                      : f.id ?? f.host,
                ),
                subtitle: Text([f.adapter.label, f.host, ?f.model, ?f.type].join(' · ')),
                onTap: () => _add(f),
              ),
          ],
        ),
      ),
    );
  }
}

class _AddDeviceDialog extends StatefulWidget {
  const _AddDeviceDialog({required this.found});

  final HubFound found;

  @override
  State<_AddDeviceDialog> createState() => _AddDeviceDialogState();
}

class _AddDeviceDialogState extends State<_AddDeviceDialog> {
  final _name = TextEditingController();
  final _password = TextEditingController();
  final _channel = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    _channel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.found;
    final channel = int.tryParse(_channel.text);
    return AlertDialog(
      title: Text('Dodaj ${f.model ?? f.adapter.label}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${f.adapter.label} · ${f.host}'),
            TextField(
              key: const Key('addName'),
              controller: _name,
              maxLength: 32,
              decoration: const InputDecoration(labelText: 'Nazwa', hintText: 'np. Taras'),
            ),
            if (f.adapter.hasPassword)
              TextField(
                key: const Key('addPassword'),
                controller: _password,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Hasło urządzenia (gdy ustawione)'),
              ),
            if (f.adapter != HubAdapter.ownNode)
              TextField(
                key: const Key('addChannel'),
                controller: _channel,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Kanał (wielokanałowe, 0-7, opcjonalnie)'),
                onChanged: (_) => setState(() {}),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(
          key: const Key('addOk'),
          onPressed: () => Navigator.pop(context, <String, dynamic>{
            'adapter': f.adapter.wire,
            'host': f.host,
            'id': ?f.id,
            'type': ?f.type,
            if (_name.text.trim().isNotEmpty) 'name': _name.text.trim(),
            if (_password.text.isNotEmpty) 'password': _password.text,
            if (channel != null && channel >= 0 && channel <= 7) 'channel': channel,
          }),
          child: const Text('Dodaj'),
        ),
      ],
    );
  }
}

/// „Przypisz do huba” (ARCHITEKTURA pkt 4.4): węzeł wystawia hubowi własny token (`POST /api/clients`),
/// hub dostaje go w `POST /api/devices` (`ownNode`), właściciel wpisuje `deviceIndex/{id}` z `via`.
/// Termostat: token `control` i bez lustra - tylko do automatyk. Ekran pokazuje, do którego huba urządzenie
/// już należy (`GET /api/devices` każdego sparowanego huba), i pozwala je odłączyć albo przypisać ponownie.
class AssignToHubScreen extends StatefulWidget {
  const AssignToHubScreen({super.key, required this.controller});

  final DeviceController<Object?, Object?> controller;

  @override
  State<AssignToHubScreen> createState() => _AssignToHubScreenState();
}

/// Hub sparowany z telefonem i to urządzenie w nim (null = nieprzypisane albo hub niedostępny).
typedef _HubEntry = ({PairedDevice hub, HubApi? api, HubChild? child, String? error});

class _AssignToHubScreenState extends State<AssignToHubScreen> {
  Future<List<_HubEntry>>? _hubs;
  PairedDevice? _hub;
  bool _busy = false;
  String? _error;

  DeviceController<Object?, Object?> get c => widget.controller;
  bool get _thermostat => c.device.type == DeviceType.thermostat;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hubs ??= _load();
  }

  Future<List<_HubEntry>> _load() async {
    final store = Services.of(context).store;
    final hubs = [
      for (final d in await store.devices())
        if (d.type == DeviceType.hub && d.lastEndpoint != null) d,
    ];
    final entries = await Future.wait(
      hubs.map((h) async {
        final token = await store.token(h.id);
        if (token == null) return (hub: h, api: null, child: null, error: 'telefon nie jest sparowany z hubem');
        final api = HubApi(LocalApi(h.lastEndpoint!, token: token, timeout: const Duration(seconds: 3)));
        try {
          final child = (await api.devices()).where((x) => x.id == c.device.id).firstOrNull;
          return (hub: h, api: api, child: child, error: null);
        } on ThermostatException catch (e) {
          return (hub: h, api: api, child: null, error: e.message);
        }
      }),
    );
    final assigned = entries.where((e) => e.child != null).firstOrNull;
    if (mounted && _hub == null) {
      setState(() => _hub = assigned?.hub ?? (entries.length == 1 ? entries.first.hub : null));
    }
    return entries;
  }

  void _reload() {
    setState(() {
      _hubs = _load();
    });
  }

  /// Tokeny „hub” u węzła (poprzednie przypisania) - żeby ponowne przypisanie nie mnożyło tokenów.
  Future<void> _removeHubTokens() async {
    try {
      for (final p in await c.phones()) {
        if (p.name == 'hub') await c.removePhone(p.id);
      }
    } on ThermostatException {
      // stary token zostanie; usuniesz go w „Telefony”
    }
  }

  Future<void> _assign(_HubEntry e) async {
    final host = c.device.lastEndpoint?.host;
    if (host == null || !RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(host)) {
      setState(() => _error = 'Hub potrzebuje adresu IPv4 urządzenia - połącz się z nim w sieci domowej.');
      return;
    }
    final api = e.api;
    if (api == null) {
      setState(() => _error = 'Ten telefon nie jest sparowany z hubem ${e.hub.name}.');
      return;
    }
    final cloud = Services.of(context).cloud;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _removeHubTokens();
      final t = await c.createToken('hub', _thermostat ? AccessLevel.control : AccessLevel.config);
      await api.addDevice({
        'adapter': 'ownNode',
        'id': c.device.id,
        'host': host,
        'token': t.token,
        'type': c.device.type.wire,
        'name': c.device.name,
        if (_thermostat) 'mirror': false,
      });
      if (!_thermostat && cloud.available && cloud.isHomeOwner && cloud.homeId != null) {
        await writeDeviceIndex(cloud.store, cloud.homeId!, c.device.id, c.device.type, c.device.name, via: e.hub.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _thermostat ? 'Hub widzi termostat - można go używać w automatykach.' : 'Przypisano do huba ${e.hub.name}.',
          ),
        ),
      );
      _reload();
    } on ThermostatException catch (err) {
      setState(() => _error = err.message);
    } on Object catch (err) {
      setState(() => _error = 'Nie udało się: $err');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unassign(_HubEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Odłączyć od huba ${e.hub.name}?'),
        content: const Text(
          'Hub przestanie zbierać stan tego urządzenia i używać go w automatykach; spoza domu nie będzie '
          'przez hub dostępne. W domu działa dalej normalnie.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Odłącz')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final cloud = Services.of(context).cloud;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await e.api!.deleteDevice(c.device.id);
      await _removeHubTokens();
      if (cloud.available && cloud.isHomeOwner && cloud.homeId != null) {
        await cloud.store.write('homes/${cloud.homeId}/deviceIndex/${c.device.id}/via', null).catchError((_) {});
      }
      _reload();
    } on ThermostatException catch (err) {
      setState(() => _error = err.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Przypisz do huba'),
        actions: [IconButton(tooltip: 'Odśwież', icon: const Icon(Icons.refresh), onPressed: _reload)],
      ),
      body: FutureBuilder<List<_HubEntry>>(
        future: _hubs,
        builder: (context, snap) {
          final hubs = snap.data;
          if (hubs == null) return const Center(child: CircularProgressIndicator());
          final assigned = hubs.where((e) => e.child != null).firstOrNull;
          final selected = hubs.where((e) => e.hub.id == _hub?.id).firstOrNull;
          final child = assigned?.child;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (assigned != null && child != null)
                Card(
                  color: cs.primaryContainer,
                  child: ListTile(
                    key: const Key('assignedTo'),
                    leading: Icon(Icons.check_circle, color: cs.onPrimaryContainer),
                    title: Text(
                      'Przypisane do huba ${assigned.hub.name}',
                      style: TextStyle(color: cs.onPrimaryContainer),
                    ),
                    subtitle: Text(
                      [
                        child.online
                            ? 'hub widzi urządzenie'
                            : 'hub nie widzi urządzenia${child.error == null ? '' : ' (${child.error})'}',
                        if (!child.mirror)
                          'tylko automatyki'
                        else if (child.linked)
                          'w chmurze przez hub'
                        else
                          'jeszcze bez chmury (hub łączy co 5 min, gdy sam jest w chmurze)',
                      ].join(' · '),
                      style: TextStyle(color: cs.onPrimaryContainer),
                    ),
                  ),
                )
              else
                Text(switch (c.device.type) {
                  DeviceType.thermostat =>
                    'Hub dostanie od termostatu token „sterowanie” i będzie mógł używać go w automatykach '
                        '(np. „wszyscy wyszli → eko”). Termostat dalej sam łączy się z chmurą.',
                  DeviceType.btnode =>
                    'Hub dostanie od bramki token „konfiguracja”: odbiera przez nią czujniki Bluetooth i zegarki, '
                        'włącza szukanie czujników i aktualizuje jej oprogramowanie.',
                  DeviceType.panel =>
                    'Hub dostanie od panelu token „konfiguracja”: wykona akcje jego klawiszy (urządzenia i sceny), '
                        'przekaże mu stany do kafli i zaktualizuje oprogramowanie.',
                  DeviceType.clock =>
                    'Hub dostanie od zegara token „konfiguracja”: przekaże mu pogodę, kalendarz i odczyty do stron '
                        'z widżetami, zbierze jego temperaturę (wykres, automatyki, termostat) i zaktualizuje oprogramowanie.',
                  _ =>
                    'Hub dostanie od ${c.device.name} własny token, będzie zbierał jego stan (także dla '
                        'automatyk) i przekaże go do chmury - spoza domu sterujesz nim przez hub.',
                }),
              const SizedBox(height: 16),
              if (hubs.isEmpty) const Text('Ten telefon nie jest sparowany z żadnym hubem w sieci domowej.'),
              RadioGroup<String>(
                groupValue: _hub?.id,
                onChanged: (id) => setState(() => _hub = hubs.firstWhere((e) => e.hub.id == id).hub),
                child: Column(
                  children: [
                    for (final e in hubs)
                      RadioListTile<String>(
                        key: Key('assignHub-${e.hub.id}'),
                        value: e.hub.id,
                        title: Text(e.child != null ? '${e.hub.name} (przypisane)' : e.hub.name),
                        subtitle: Text(e.error ?? e.hub.lastEndpoint!.display),
                      ),
                  ],
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    key: const Key('assignError'),
                    style: TextStyle(color: cs.error),
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('assignGo'),
                onPressed: selected == null || _busy ? null : () => _assign(selected),
                child: _busy
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(selected?.child != null ? 'Przypisz ponownie (nowy token)' : 'Przypisz'),
              ),
              if (assigned != null)
                TextButton(
                  key: const Key('unassign'),
                  onPressed: _busy ? null : () => _unassign(assigned),
                  child: Text('Odłącz od huba ${assigned.hub.name}'),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Pole `devicekey` (UUID, 36 znaków) z wklejaniem ze schowka i podpowiedzią, skąd go wziąć.
class _EwelinkKeyField extends StatelessWidget {
  const _EwelinkKeyField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final text = controller.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const Key('ewelinkKey'),
          controller: controller,
          maxLength: 36,
          autocorrect: false,
          enableSuggestions: false,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          decoration: InputDecoration(
            labelText: 'Klucz urządzenia (devicekey)',
            hintText: 'xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx',
            errorText: text.isEmpty || ewelinkKeyPattern.hasMatch(text) ? null : 'Klucz ma 36 znaków: 8-4-4-4-12',
            suffixIcon: IconButton(
              key: const Key('ewelinkPaste'),
              tooltip: 'Wklej',
              icon: const Icon(Icons.content_paste),
              onPressed: () async {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                final v = data?.text?.trim();
                if (v == null || v.isEmpty) return;
                controller.text = v;
                onChanged();
              },
            ),
          ),
          onChanged: (_) => onChanged(),
        ),
        Text(
          'Klucz pobierasz raz, na komputerze, skryptem tools/ewelink_klucze.py (loguje się do konta eWeLink). '
          'Urządzenie zostaje w eWeLink, a hub steruje nim w domu bez chmury. W aplikacji eWeLink musi być '
          'włączona „Kontrola LAN”.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// Dodanie Sonoffa z eWeLink (pkt 11 „eWeLink LAN”): nazwa, klucz urządzenia, a dla listwy (`strip`) liczba kanałów -
/// cały moduł to jedno urządzenie huba (`channels`), jak własny węzeł `switch4`; nazwy kanałów - w ustawieniach.
class _EwelinkDialog extends StatefulWidget {
  const _EwelinkDialog({required this.found});

  final HubFound found;

  @override
  State<_EwelinkDialog> createState() => _EwelinkDialogState();
}

class _EwelinkDialogState extends State<_EwelinkDialog> {
  final _name = TextEditingController();
  final _key = TextEditingController();
  int _channels = 4;

  bool get _multi => ewelinkMultiChannel(widget.found.model);

  @override
  void dispose() {
    _name.dispose();
    _key.dispose();
    super.dispose();
  }

  List<Json> _requests() {
    final f = widget.found;
    final name = _name.text.trim().isEmpty ? (_multi ? 'Listwa' : 'Sonoff') : _name.text.trim();
    final base = <String, dynamic>{
      'adapter': f.adapter.wire,
      'host': f.host,
      'deviceId': f.deviceId,
      'localKey': _key.text.trim().toLowerCase(),
      'type': 'switch',
    };
    return [
      {...base, 'name': name, if (_multi) 'channels': _channels},
    ];
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.found;
    final ok = ewelinkKeyPattern.hasMatch(_key.text.trim()) && f.deviceId != null;
    return AlertDialog(
      title: Text(_multi ? 'Dodaj listwę Sonoff' : 'Dodaj Sonoff'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text([f.adapter.label, f.host, ?f.model, if (f.deviceId != null) 'id ${f.deviceId}'].join(' · ')),
            TextField(
              key: const Key('addName'),
              controller: _name,
              maxLength: 28,
              decoration: InputDecoration(labelText: 'Nazwa', hintText: _multi ? 'np. Biurko' : 'np. Taras'),
              onChanged: (_) => setState(() {}),
            ),
            _EwelinkKeyField(controller: _key, onChanged: () => setState(() {})),
            if (_multi) ...[
              const SizedBox(height: 12),
              Text('Liczba kanałów', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 4),
              SegmentedButton<int>(
                key: const Key('ewelinkChannels'),
                segments: [for (var c = 2; c <= 4; c++) ButtonSegment(value: c, label: Text('$c'))],
                selected: {_channels},
                onSelectionChanged: (s) => setState(() => _channels = s.first),
              ),
              const SizedBox(height: 4),
              Text(
                'Jedno urządzenie z kanałami, jak przełącznik 4-kanałowy. Nazwy kanałów zmienisz w jego ustawieniach.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(
          key: const Key('addOk'),
          onPressed: ok ? () => Navigator.pop(context, _requests()) : null,
          child: const Text('Dodaj'),
        ),
      ],
    );
  }
}

/// Poprawienie klucza urządzenia eWeLink (`error: "key"` - hub nie odszyfrował ogłoszenia).
class _EwelinkKeyDialog extends StatefulWidget {
  const _EwelinkKeyDialog({required this.device});

  final HubChild device;

  @override
  State<_EwelinkKeyDialog> createState() => _EwelinkKeyDialogState();
}

class _EwelinkKeyDialogState extends State<_EwelinkKeyDialog> {
  final _key = TextEditingController();

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.device;
    final ok = ewelinkKeyPattern.hasMatch(_key.text.trim());
    return AlertDialog(
      title: Text('Klucz: ${d.label}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (d.error == 'key')
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Hub nie może odczytać stanu urządzenia - klucz jest zły albo urządzenie było ponownie '
                  'parowane w eWeLink (nowy klucz).',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            _EwelinkKeyField(controller: _key, onChanged: () => setState(() {})),
            if (d.channel != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Inne kanały tej listwy mają ten sam klucz - popraw go także przy nich.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(
          key: const Key('ewelinkKeySave'),
          onPressed: ok ? () => Navigator.pop(context, _key.text.trim().toLowerCase()) : null,
          child: const Text('Zapisz'),
        ),
      ],
    );
  }
}
