// „Wymiana huba” (właściciel, nowy hub w sieci domowej z tokenem `config`): przeniesienie urządzeń ze starego huba
// na nowy bez ponownego przypisywania. Kroki: wybór starego huba → kopia z `hubBackups` (data, liczba urządzeń) →
// `POST nowy/api/backup/restore` → `deviceIndex/{id}/via` i inne odwołania na nowe id → na koniec, po potwierdzeniu,
// stary hub znika z domu (opcjonalnie też jego kopia). Kopia ma poświadczenia - na ekranie tylko id, nazwy, rodzaje.

import 'dart:async';

import 'package:flutter/material.dart';

import '../controllers/device_controller.dart';
import '../controllers/device_hub.dart';
import '../data/backup_key.dart';
import '../data/errors.dart';
import '../data/hub_api.dart';
import '../data/hub_replace.dart';
import '../models/device_type.dart';
import '../models/json_utils.dart';
import '../services.dart';
import 'secret_view.dart';

enum _Step { choose, review, running, done }

/// Wynik jednego kroku na liście postępu.
typedef _Line = ({String text, bool ok, String? detail});

class HubReplaceScreen extends StatefulWidget {
  const HubReplaceScreen({
    super.key,
    required this.newHub,
    required this.hub,
    this.replace,
    this.restore,
    this.newHubDevices,
  });

  /// Nowy hub (`config`, z [DeviceController.adminApi]).
  final DeviceController<Object?, Object?> newHub;
  final DeviceHub hub;

  /// Do testów: operacje w chmurze i przywracanie kopii.
  final HubReplace? replace;
  final Future<HubRestoreResult> Function(Json data)? restore;

  /// Do testów: id urządzeń z `GET /api/devices` nowego huba po przywróceniu kopii.
  final Future<List<String>> Function()? newHubDevices;

  @override
  State<HubReplaceScreen> createState() => _HubReplaceScreenState();
}

class _HubReplaceScreenState extends State<HubReplaceScreen> {
  _Step _step = _Step.choose;
  String? _old;
  HubBackup? _backup;

  /// Klucz do kopii: z telefonu albo z przepisanego kodu. Na stronie żyje tylko tutaj i znika po przeniesieniu.
  BackupKey? _key;
  List<String> _via = const [];
  String? _error;
  bool _loading = false;
  final _lines = <_Line>[];
  HubRestoreResult? _result;
  HubReplaceReport? _report;
  bool _deleteBackup = false;
  bool _forgotten = false;

  String get _new => widget.newHub.device.id;

  HubReplace get _replace {
    final r = widget.replace;
    if (r != null) return r;
    final cloud = Services.of(context).cloud;
    return HubReplace(store: cloud.store, homeId: cloud.homeId!, uid: cloud.uid!);
  }

  List<_HubOption> get _oldHubs => [
    for (final d in widget.hub.devices)
      if (d.type == DeviceType.hub && d.id != _new) _HubOption(d.id, d.name),
  ];

  Future<void> _choose(String id) async {
    setState(() {
      _old = id;
      _loading = true;
      _error = null;
    });
    final services = Services.of(context);
    final keys = services.backupKeys, home = services.cloud.homeId ?? '';
    try {
      final r = _replace;
      _key = null;
      var backup = await r.backup(id);
      final sealed = backup;
      if (sealed != null && sealed.locked) {
        final ring = await keys.read(home);
        for (final kid in sealed.boxes.keys) {
          final k = await ring.key(kid);
          final open = k == null ? null : await sealed.unlock(k);
          if (open == null) continue;
          backup = open;
          _key = k;
          break;
        }
      }
      final via = await r.devicesToMove(id, _new, also: [for (final d in backup?.devices ?? const []) d.id]);
      if (!mounted) return;
      setState(() {
        _backup = backup;
        _via = via;
        _step = _Step.review;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _error = 'Nie udało się odczytać kopii: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _unlock(BackupKey key) async {
    final open = await _backup!.unlock(key);
    if (open == null) throw const RecoveryCodeException('Kod jest poprawny, ale tę kopię zaszyfrowano innym kluczem.');
    final via = await _replace.devicesToMove(_old!, _new, also: [for (final d in open.devices) d.id]);
    if (!mounted) return;
    setState(() {
      _key = key;
      _backup = open;
      _via = via;
    });
  }

  /// Czyj klucz szyfruje kopię nowego huba. Własnego klucza hub nie zamienia na ten z kopii.
  Future<void> _keyResult(HubRestoreResult res) async {
    final key = _key;
    if (key == null) return;
    final services = Services.of(context);
    final keys = services.backupKeys, home = services.cloud.homeId ?? '';
    switch (res.backupKey) {
      case 'adopted' || 'same':
        if (keys.keeps) await keys.write(home, (await keys.read(home))..confirm(_new, key));
        _log('Kopię nowego huba szyfruje ten sam klucz', detail: 'Kod na kartce zostaje ważny.');
      case 'kept':
        final known = (await keys.read(home)).kidOf(_new) != null;
        _log(
          'Nowy hub zostaje przy swoim kluczu kopii',
          detail: known
              ? 'Obowiązuje klucz zapisany w tej aplikacji dla nowego huba. Kod starego huba otwiera tylko jego dawną kopię.'
              : 'Założono go wcześniej, a ta aplikacja go nie zna. Sprawdź kartę kopii na ekranie nowego huba.',
        );
      default:
        _log(
          'Kopia nowego huba nie jest jeszcze zaszyfrowana',
          detail: 'Załóż klucz w domu: karta kopii na ekranie nowego huba.',
        );
    }
  }

  /// Przedrostek zegarków i pilotów w `skipped`.
  static const _remote = 'remote:';

  /// Hub nie dostał kluczy wszystkich zegarków i pilotów: starsza kopia, starszy nowy hub albo pominięte wpisy.
  bool get _pairAgain {
    final got = _result?.remotes ?? 0;
    return got < (_backup?.remotes ?? 0) || (got == 0 && (_report?.remotes ?? 0) > 0);
  }

  void _log(String text, {bool ok = true, String? detail}) =>
      setState(() => _lines.add((text: text, ok: ok, detail: detail)));

  Future<void> _run() async {
    final old = _old!, backup = _backup!;
    final r = _replace;
    final store = Services.of(context).store;
    setState(() {
      _step = _Step.running;
      _lines.clear();
      _error = null;
    });
    // 1. Kopia do nowego huba (lokalnie, token config).
    try {
      final restore = widget.restore ?? (Json data) => HubApi(widget.newHub.adminApi!).restoreBackup(data);
      final res = await restore(backup.data);
      _result = res;
      _log(
        'Nowy hub przyjął ${res.devices} ${_devices(res.devices)}${res.config ? ' i ustawienia (nazwa, położenie, '
                  'powiadomienia)' : ''}',
        detail: res.skipped.isEmpty
            ? null
            : 'Pominięte: ${res.skipped.entries.map((e) => '${e.key.replaceFirst(_remote, '')} - '
                  '${describeRestoreSkip(e.value)}').join('; ')}',
      );
      if (res.remotes > 0) {
        _log('Zegarki i piloty Bluetooth: ${res.remotes}', detail: 'Działają z nowym hubem bez ponownego parowania.');
      }
      await _keyResult(res);
      _key = null;
    } on ThermostatException catch (e) {
      _log('Nowy hub nie przyjął kopii', ok: false, detail: e.message);
      setState(() => _error = 'Nic nie zostało przepisane. Popraw i spróbuj ponownie.');
      return;
    }
    // 2-3. Chmura: via i odwołania. Na nowy hub przechodzi też wszystko z kopii i z jego własnej listy - nie tylko
    // wpisy z `via` == stary (puste / inne `via` dawało nowemu hubowi 401 przy lustrze).
    final also = <String>{for (final d in backup.devices) d.id};
    try {
      final list =
          widget.newHubDevices ?? () async => [for (final d in await HubApi(widget.newHub.adminApi!).devices()) d.id];
      also.addAll(await list().timeout(const Duration(seconds: 10)));
    } on Object {
      // Lista nowego huba to tylko uzupełnienie - wystarczy kopia i `via` == stary.
    }
    List<String> moved;
    try {
      moved = await r.devicesToMove(old, _new, also: also);
      final n = await r.rewriteVia(old, _new, also: also);
      final report = await r.rewriteReferences(old, _new)
        ..via = n;
      _report = report;
      _log('Urządzenia przypisane w chmurze do nowego huba: $n', detail: 'Hub sprawdza to co 5 min.');
      _log(
        'Inne odwołania do starego huba: pulpity ${report.dashboards}, automatyki ${report.automations}, '
        'sceny ${report.scenes}, zegarki i piloty ${report.remotes}, dostęp domowników ${report.access}',
      );
    } on Object catch (e) {
      _log('Nie udało się przepisać danych w chmurze', ok: false, detail: '$e');
      setState(() => _error = 'Kopia jest już w nowym hubie - spróbuj ponownie, przepisanie jest bezpieczne.');
      return;
    }
    // 4. Ten telefon: urządzenia sparowane tutaj ze starym `via` albo przeniesione na nowy hub.
    var local = 0;
    for (final d in await store.devices()) {
      if (d.via == _new || (d.via != old && !moved.contains(d.id))) continue;
      await store.saveDevice(d.copyWith(via: _new));
      local++;
    }
    if (local > 0) _log('W tym telefonie: $local ${_devices(local)} przy nowym hubie');
    // 5. Zegary: strony i czujniki z punktami huba (np. pogoda) - Set, gdy zegar jest dostępny.
    final clocks = await _clocks(old);
    if (clocks.$1 + clocks.$2 > 0) {
      _log(
        'Zegary: ${clocks.$1} zmienione${clocks.$2 > 0 ? ', ${clocks.$2} niedostępne - zmień później' : ''}',
        ok: clocks.$2 == 0,
      );
    }
    unawaited(widget.hub.load());
    if (mounted) setState(() => _step = _Step.done);
  }

  /// Zegary z id starego huba w `pages` / `outdoor` / `room`: (zmienione, niedostępne).
  Future<(int, int)> _clocks(String old) async {
    var done = 0, failed = 0;
    for (final d in widget.hub.devices.where((d) => d.type == DeviceType.clock)) {
      final c = widget.hub.controller(d.id);
      final cfg = c?.config;
      if (c == null || cfg is! Map) continue;
      final changes = <String, Object?>{};
      for (final k in const ['pages', 'outdoor', 'room']) {
        final (v, n) = replaceIdDeep(cfg[k], old, _new);
        if (n > 0) changes[k] = v;
      }
      if (changes.isEmpty) continue;
      try {
        final res = await c.sendJson(changes.cast<String, dynamic>());
        res.errors.isEmpty ? done++ : failed++;
      } on Object {
        failed++;
      }
    }
    return (done, failed);
  }

  Future<void> _forgetOld() async {
    final old = _old!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Usunąć stary hub z domu?'),
        content: Text(
          'Hub $old zniknie z listy urządzeń${_deleteBackup ? ' razem ze swoją kopią w chmurze' : ''}. '
          'Najpierw wyłącz go (odłącz zasilanie) - dwa huby nie mogą sterować tymi samymi urządzeniami.'
          '${_deleteBackup ? ' Usuniętej kopii nie da się odzyskać.' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
          FilledButton(
            key: const Key('hubReplaceForgetOk'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Usuń'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _replace.forgetOld(old, deleteBackup: _deleteBackup);
      if (widget.hub.paired.any((d) => d.id == old)) await widget.hub.removeLocal(old);
      unawaited(widget.hub.load());
      if (mounted) setState(() => _forgotten = true);
    } on Object catch (e) {
      if (mounted) setState(() => _error = 'Nie usunięto starego huba: $e');
    }
  }

  static String _devices(int n) => n == 1
      ? 'urządzenie'
      : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14))
      ? 'urządzenia'
      : 'urządzeń';

  static String _date(DateTime t) =>
      '${t.day}.${t.month.toString().padLeft(2, '0')}.${t.year} '
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step != _Step.running,
      child: Scaffold(
        appBar: AppBar(title: const Text('Wymiana huba')),
        body: ListView(padding: const EdgeInsets.all(16), children: _content(context)),
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final error = _error == null
        ? null
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              _error!,
              key: const Key('hubReplaceError'),
              style: TextStyle(color: cs.error),
            ),
          );
    switch (_step) {
      case _Step.choose:
        final hubs = _oldHubs;
        return [
          Text(
            'Urządzenia, ustawienia (nazwa, położenie, powiadomienia) i poświadczenia starego huba przejdą na '
            '${widget.newHub.device.name} ($_new) z kopii, którą stary hub zapisuje w chmurze. Sceny i automatyki '
            'nowy hub pobierze sam.',
            style: t.bodyMedium,
          ),
          const SizedBox(height: 12),
          Text('Który hub wymieniasz?', style: t.titleMedium),
          if (hubs.isEmpty) const ListTile(title: Text('W domu nie ma innego huba.')),
          for (final h in hubs)
            ListTile(
              key: Key('hubReplaceOld-${h.id}'),
              leading: const Icon(Icons.hub_outlined),
              title: Text(h.name),
              subtitle: Text(h.id),
              trailing: _loading && _old == h.id
                  ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.chevron_right),
              onTap: _loading ? null : () => _choose(h.id),
            ),
          ?error,
        ];
      case _Step.review:
        final b = _backup;
        final old = _old!;
        if (b == null) {
          return [
            Text(
              'Hub $old nie ma kopii w chmurze (zapisuje ją po każdej zmianie, gdy jest połączony z chmurą). '
              'Włącz go na chwilę z internetem albo zrób kopię z komputera: tools/hub_backup.py save $old.',
              key: const Key('hubReplaceNoBackup'),
              style: t.bodyMedium,
            ),
            TextButton(onPressed: () => setState(() => _step = _Step.choose), child: const Text('Wstecz')),
          ];
        }
        if (b.locked) {
          return [
            Text('Kopia huba $old jest zaszyfrowana', style: t.titleMedium),
            const SizedBox(height: 8),
            Text(
              'W tej aplikacji nie ma do niej klucza. Wpisz kod odzyskiwania z kartki.',
              key: const Key('hubReplaceLocked'),
              style: t.bodyMedium,
            ),
            const SizedBox(height: 16),
            RecoveryCodeField(button: 'Otwórz kopię', onKey: _unlock),
            TextButton(onPressed: () => setState(() => _step = _Step.choose), child: const Text('Wstecz')),
          ];
        }
        final devices = b.devices;
        final problem = restoreSizeProblem(b.data, remote: widget.newHub.localApi == null);
        return [
          Text('Kopia huba $old', style: t.titleMedium),
          Text(
            [
              if (b.at != null) 'z ${_date(b.at!)}',
              if (b.fw != null) 'firmware ${b.fw}',
              '${devices.length} ${_devices(devices.length)}',
              '${(b.bytes / 1024).toStringAsFixed(1).replaceAll('.', ',')} kB',
            ].join(' · '),
            key: const Key('hubReplaceSummary'),
          ),
          if (_key != null)
            const ListTile(
              key: Key('hubReplaceUnlocked'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.lock_open),
              title: Text('Kopia odszyfrowana'),
            ),
          const SizedBox(height: 8),
          for (final d in devices)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.devices_other, size: 20),
              title: Text(d.name ?? d.id),
              subtitle: Text([d.id, ?d.adapter, ?d.type].join(' · ')),
            ),
          const SizedBox(height: 8),
          Text(
            'W chmurze do przeniesienia na nowy hub: ${_via.length} ${_devices(_via.length)} (za starym hubem '
            'i z kopii). Wrócą online w ciągu ok. 5 min.',
            style: t.bodySmall,
          ),
          const SizedBox(height: 4),
          Text(
            '${switch (b.remotes) {
              null => 'W tej kopii nie ma zegarków i pilotów Bluetooth: jeśli ich używasz, połącz je potem z nowym hubem. ',
              0 => '',
              final n => 'Zegarki i piloty Bluetooth ($n) przejdą na nowy hub bez ponownego parowania. ',
            }}Prywatne pulpity innych domowników z pogodą starego huba zmieni każdy u siebie.',
            key: const Key('hubReplaceNotes'),
            style: t.bodySmall,
          ),
          if (problem != null)
            Text(
              problem,
              key: const Key('hubReplaceTooBig'),
              style: TextStyle(color: cs.error),
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('hubReplaceRun'),
            icon: const Icon(Icons.swap_horiz),
            label: Text('Przenieś na $_new'),
            onPressed: problem != null ? null : _run,
          ),
          TextButton(onPressed: () => setState(() => _step = _Step.choose), child: const Text('Wstecz')),
          ?error,
        ];
      case _Step.running:
      case _Step.done:
        final done = _step == _Step.done;
        return [
          for (final l in _lines)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(l.ok ? Icons.check_circle : Icons.error, color: l.ok ? cs.primary : cs.error),
              title: Text(l.text),
              subtitle: l.detail == null ? null : Text(l.detail!),
            ),
          if (!done && _error == null) const LinearProgressIndicator(),
          ?error,
          if (!done && _error != null) FilledButton(onPressed: _run, child: const Text('Spróbuj ponownie')),
          if (done) ...[
            const SizedBox(height: 12),
            Card(
              color: cs.errorContainer,
              child: ListTile(
                key: const Key('hubReplaceTurnOff'),
                leading: Icon(Icons.power_off, color: cs.onErrorContainer),
                title: Text('Wyłącz stary hub ($_old)', style: TextStyle(color: cs.onErrorContainer)),
                subtitle: Text(
                  'Dwa huby nie mogą sterować tymi samymi urządzeniami. Urządzenia wrócą online w nowym hubie '
                  'w ciągu ok. 5 min.',
                  style: TextStyle(color: cs.onErrorContainer),
                ),
              ),
            ),
            if (!_forgotten) ...[
              CheckboxListTile(
                key: const Key('hubReplaceDeleteBackup'),
                contentPadding: EdgeInsets.zero,
                value: _deleteBackup,
                onChanged: (v) => setState(() => _deleteBackup = v ?? false),
                title: const Text('Usuń też kopię starego huba z chmury'),
              ),
              OutlinedButton.icon(
                key: const Key('hubReplaceForget'),
                icon: const Icon(Icons.delete_outline),
                label: const Text('Usuń stary hub z domu'),
                onPressed: _forgetOld,
              ),
            ] else
              ListTile(
                key: const Key('hubReplaceForgotten'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.check_circle, color: cs.primary),
                title: Text('Hub $_old usunięty z domu'),
              ),
            const SizedBox(height: 8),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Zakończ')),
            if (_result?.skipped.keys.any((k) => !k.startsWith(_remote)) ?? false)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  'Pominięte urządzenia dodasz w nowym hubie ręcznie (Szukaj w sieci albo „Przypisz do huba” '
                  'na ekranie urządzenia).',
                  style: t.bodySmall,
                ),
              ),
            if (_pairAgain)
              Text(
                'Nie wszystkie zegarki i piloty przeszły na nowy hub. Zegarek, który nie steruje domem przez Bluetooth, '
                'odłącz i połącz ponownie na jego ekranie.',
                key: const Key('hubReplacePairAgain'),
                style: t.bodySmall,
              ),
          ],
        ];
    }
  }
}

class _HubOption {
  const _HubOption(this.id, this.name);

  final String id;
  final String name;
}

/// Kiedy pokazać wejście „Wymiana huba” na ekranie huba: właściciel, chmura, w domu jest inny hub.
bool canReplaceHub(DeviceHub hub, String hubId) =>
    hub.isOwner && hub.home != null && hub.devices.any((d) => d.type == DeviceType.hub && d.id != hubId);
