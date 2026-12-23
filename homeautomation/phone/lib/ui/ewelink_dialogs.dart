import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/ewelink_account.dart';
import '../data/ewelink_cloud.dart';
import '../models/hub.dart';
import '../models/json_utils.dart';
import 'ewelink_account_screen.dart';

// Sonoff z eWeLink w hubie (API.md pkt 11 „eWeLink LAN”): dodawanie i nowy klucz. Klucz pobiera się z konta
// eWeLink ([EwelinkAccount]); ręczne wklejenie zostaje jako droga zapasowa.

/// Klucz urządzenia: z konta eWeLink (z podłączeniem konta po drodze) albo wpisany ręcznie.
class EwelinkKeySource extends StatefulWidget {
  const EwelinkKeySource({
    super.key,
    required this.account,
    required this.deviceId,
    required this.onKey,
    this.onDevice,
    this.auto = false,
    this.fetchLabel = 'Pobierz klucz z konta eWeLink',
  });

  final EwelinkAccount account;
  final String? deviceId;

  /// Poprawny klucz (małe litery) albo null.
  final ValueChanged<String?> onKey;

  /// Dane z konta (po [onKey]).
  final ValueChanged<EwelinkDevice>? onDevice;

  /// Przy podłączonym koncie pobierz od razu po otwarciu okna.
  final bool auto;
  final String fetchLabel;

  @override
  State<EwelinkKeySource> createState() => _EwelinkKeySourceState();
}

class _EwelinkKeySourceState extends State<EwelinkKeySource> {
  final _key = TextEditingController();
  EwelinkStatus? _status;
  EwelinkException? _error;
  bool _busy = false;
  bool _fetched = false;
  bool _manual = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final status = await widget.account.status();
    if (!mounted) return;
    setState(() => _status = status);
    if (status == EwelinkStatus.ready && widget.auto) await _fetch();
  }

  /// Jeden przycisk: w razie potrzeby najpierw podłączenie konta albo logowanie, potem klucz.
  Future<void> _connectAndFetch() async {
    if (_status != EwelinkStatus.ready) {
      final ok = await openEwelinkAccount(context, account: widget.account, forDevice: true);
      if (!mounted) return;
      final status = await widget.account.status();
      if (!mounted) return;
      setState(() => _status = status);
      if (!ok || status != EwelinkStatus.ready) return;
    }
    await _fetch();
  }

  Future<void> _fetch() async {
    final id = widget.deviceId;
    if (id == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    EwelinkDevice? device;
    EwelinkException? error;
    try {
      device = await widget.account.device(id);
    } on EwelinkException catch (e) {
      error = e;
    }
    final status = await widget.account.status();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      _fetched = device != null;
      // Złe APPID / SECRET i odrzucone logowanie: następne dotknięcie przycisku otwiera konto.
      _status = error?.problem == EwelinkProblem.credentials || error?.problem == EwelinkProblem.loginNeeded
          ? EwelinkStatus.loggedOut
          : status;
      if (device != null) _manual = false;
    });
    if (device == null) return;
    widget.onKey(device.key);
    widget.onDevice?.call(device);
  }

  void _typed() {
    final text = _key.text.trim();
    setState(() {});
    widget.onKey(ewelinkKeyPattern.hasMatch(text) ? text.toLowerCase() : null);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final status = _status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_busy || status == null)
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2)),
            title: Text('Pobieram klucz z eWeLink…'),
          )
        else if (_fetched)
          ListTile(
            key: const Key('ewelinkFetched'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.check_circle, color: t.colorScheme.primary),
            title: const Text('Klucz pobrany z konta eWeLink'),
          )
        else ...[
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _error!.message,
                key: const Key('ewelinkError'),
                style: TextStyle(color: t.colorScheme.error),
              ),
            )
          else if (status != EwelinkStatus.ready)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                status == EwelinkStatus.none
                    ? 'Hub potrzebuje klucza tego urządzenia. Podłącz raz swoje konto eWeLink, a aplikacja pobierze go '
                          'sama - teraz i przy następnych Sonoffach.'
                    : 'Zaloguj się ponownie do eWeLink, żeby pobrać klucz.',
              ),
            ),
          FilledButton.tonalIcon(
            key: const Key('ewelinkFetch'),
            onPressed: widget.deviceId == null ? null : _connectAndFetch,
            icon: const Icon(Icons.key),
            label: Text(switch (status) {
              EwelinkStatus.none => 'Podłącz konto eWeLink',
              EwelinkStatus.loggedOut => 'Zaloguj się w eWeLink',
              EwelinkStatus.ready => _error == null ? widget.fetchLabel : 'Spróbuj ponownie',
            }),
          ),
          if (!_manual)
            TextButton(
              key: const Key('ewelinkManual'),
              onPressed: () => setState(() => _manual = true),
              child: const Text('Mam klucz, wpiszę go ręcznie'),
            )
          else
            EwelinkKeyField(controller: _key, onChanged: _typed),
        ],
      ],
    );
  }
}

/// Pole `devicekey` (UUID, 36 znaków) z wklejaniem ze schowka.
class EwelinkKeyField extends StatelessWidget {
  const EwelinkKeyField({super.key, required this.controller, required this.onChanged});

  final TextEditingController controller;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final text = controller.text.trim();
    return TextField(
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
            if (v == null || v.isEmpty || !context.mounted) return;
            controller.text = v;
            onChanged();
          },
        ),
      ),
      onChanged: (_) => onChanged(),
    );
  }
}

/// Dodanie Sonoffa: klucz, nazwa, a dla modułu wielokanałowego (`strip`) liczba kanałów - cały moduł to jedno
/// urządzenie huba (`channels`), jak własny węzeł `switch4`. Zwraca żądania `POST /api/devices`.
class EwelinkAddDialog extends StatefulWidget {
  const EwelinkAddDialog({super.key, required this.found, required this.account});

  final HubFound found;
  final EwelinkAccount account;

  @override
  State<EwelinkAddDialog> createState() => _EwelinkAddDialogState();
}

class _EwelinkAddDialogState extends State<EwelinkAddDialog> {
  final _name = TextEditingController();
  String? _key;
  int _channels = 4;
  List<String> _channelNames = const [];

  bool get _multi => ewelinkMultiChannel(widget.found.model);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _fill(EwelinkDevice d) => setState(() {
    if (_name.text.trim().isEmpty && d.name != null) _name.text = d.name!.characters.take(28).string;
    _channels = d.channels ?? _channels;
    _channelNames = d.channelNames;
  });

  List<Json> _requests() {
    final f = widget.found;
    final name = _name.text.trim();
    return [
      {
        'adapter': f.adapter.wire,
        'host': f.host,
        'deviceId': f.deviceId,
        'localKey': _key,
        'type': 'switch',
        'name': name.isEmpty ? (_multi ? 'Listwa' : 'Sonoff') : name,
        if (_multi) 'channels': _channels,
        if (_multi && _channelNames.length == _channels) 'channelNames': _channelNames,
      },
    ];
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.found;
    final small = Theme.of(context).textTheme.bodySmall;
    return AlertDialog(
      title: Text(_multi ? 'Dodaj Sonoff z kanałami' : 'Dodaj Sonoff'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text([f.host, ?f.model, if (f.deviceId != null) 'id ${f.deviceId}'].join(' · '), style: small),
              const SizedBox(height: 12),
              EwelinkKeySource(
                account: widget.account,
                deviceId: f.deviceId,
                onKey: (k) => setState(() => _key = k),
                onDevice: _fill,
                auto: true,
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('addName'),
                controller: _name,
                maxLength: 28,
                decoration: InputDecoration(labelText: 'Nazwa', hintText: _multi ? 'np. Biurko' : 'np. Taras'),
              ),
              if (_multi) ...[
                const SizedBox(height: 8),
                Text('Liczba kanałów', style: Theme.of(context).textTheme.labelLarge),
                const SizedBox(height: 4),
                SegmentedButton<int>(
                  key: const Key('ewelinkChannels'),
                  segments: [for (var c = 2; c <= 4; c++) ButtonSegment(value: c, label: Text('$c'))],
                  selected: {_channels},
                  onSelectionChanged: (s) => setState(() => _channels = s.first),
                ),
                const SizedBox(height: 4),
                Text('Jedno urządzenie z kanałami. Nazwy kanałów zmienisz w jego ustawieniach.', style: small),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(
          key: const Key('addOk'),
          onPressed: _key == null || f.deviceId == null ? null : () => Navigator.pop(context, _requests()),
          child: const Text('Dodaj'),
        ),
      ],
    );
  }
}

/// Nowy klucz urządzenia (`error: "key"` - hub nie odszyfrował ogłoszenia): pobrany z konta zapisuje się od razu,
/// wpisany ręcznie - po „Zapisz”. Zwraca klucz.
class EwelinkKeyDialog extends StatefulWidget {
  const EwelinkKeyDialog({super.key, required this.device, required this.account});

  final HubChild device;
  final EwelinkAccount account;

  @override
  State<EwelinkKeyDialog> createState() => _EwelinkKeyDialogState();
}

class _EwelinkKeyDialogState extends State<EwelinkKeyDialog> {
  String? _key;

  @override
  Widget build(BuildContext context) {
    final d = widget.device;
    return AlertDialog(
      title: Text('Klucz: ${d.label}'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (d.error == 'key')
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Hub nie może odczytać stanu urządzenia: klucz jest zły albo urządzenie było ponownie parowane '
                    'w eWeLink i ma nowy.',
                  ),
                ),
              EwelinkKeySource(
                account: widget.account,
                deviceId: d.deviceId,
                fetchLabel: 'Pobierz nowy klucz i zapisz',
                onKey: (k) => setState(() => _key = k),
                onDevice: (e) => Navigator.pop(context, e.key),
              ),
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
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(
          key: const Key('ewelinkKeySave'),
          onPressed: _key == null ? null : () => Navigator.pop(context, _key),
          child: const Text('Zapisz'),
        ),
      ],
    );
  }
}

/// Pod wynikami „Szukaj w sieci”: co zrobić, gdy Sonoffa nie ma na liście (hub widzi tylko te z „Kontrolą LAN”).
class EwelinkMissingHint extends StatelessWidget {
  const EwelinkMissingHint({super.key});

  @override
  Widget build(BuildContext context) => ListTile(
    key: const Key('ewelinkMissing'),
    leading: const Icon(Icons.help_outline),
    title: const Text('Nie widzisz swojego Sonoffa?'),
    onTap: () => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sonoffa nie ma na liście'),
        content: const SingleChildScrollView(
          child: Text(
            '1. Dodaj go najpierw w aplikacji eWeLink i sprawdź, czy tam działa.\n\n'
            '2. W aplikacji eWeLink, w ustawieniach tego urządzenia, włącz „Kontrola LAN” (LAN Control). '
            'Bez niej hub go nie widzi.\n\n'
            '3. Urządzenie musi być w tej samej sieci WiFi co hub.\n\n'
            '4. Wróć tutaj i wybierz „Jeszcze raz”.\n\n'
            'Sonoffy, które hub już ma, nie pokazują się na tej liście.',
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Rozumiem'))],
      ),
    ),
  );
}
