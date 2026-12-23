// „Dodaj z konta eWeLink”: dane aplikacji → logowanie w drugiej karcie → lista z konta → dodanie w hubie.
// Ten sam ekran pobiera nowy klucz dodanego Sonoffa ([SonoffAddScreen.refreshId]).

import 'dart:async';

import 'package:flutter/material.dart';

import '../data/errors.dart';
import '../data/ewelink_cloud.dart';
import 'login_tab.dart';
import 'web_page.dart';
import 'web_sonoff_screen.dart';
import 'web_sonoffs.dart';

enum _Step { app, login, waiting, pick, adding, done }

class SonoffAddScreen extends StatefulWidget {
  const SonoffAddScreen({super.key, required this.service, this.refreshId});

  final WebSonoffs service;

  /// Dodany Sonoff, któremu trzeba pobrać nowy klucz.
  final String? refreshId;

  @override
  State<SonoffAddScreen> createState() => _SonoffAddScreenState();
}

class _SonoffAddScreenState extends State<SonoffAddScreen> {
  late final LoginTab _tab = widget.service.loginTab();
  final _client = EwelinkClient();
  final _appId = TextEditingController();
  final _secret = TextEditingController();
  final _pasted = TextEditingController();
  final _pasteFocus = FocusNode();

  WebSonoffs get _service => widget.service;
  EwelinkAppData get _app => _service.app;

  late _Step _step = _app.ready ? _Step.login : _Step.app;
  bool _remember = false;
  bool _showSecret = false;
  bool _opened = false;
  LoginStage _stage = LoginStage.sending;
  String? _error;

  /// Znacznik bieżącego logowania; po odebraniu odpowiedzi nie przyjmujemy drugiej.
  String? _state;

  List<AccountSonoff> _found = const [];
  final _picked = <String>{};
  bool _scanning = false;
  Map<String, SonoffResult> _result = const {};

  @override
  void initState() {
    super.initState();
    _remember = _app.remembered;
  }

  @override
  void dispose() {
    unawaited(_service.api.end());
    for (final c in [_appId, _secret, _pasted]) {
      c.dispose();
    }
    _pasteFocus.dispose();
    super.dispose();
  }

  // ---- krok 1: dane aplikacji

  Future<void> _saveApp() async {
    final id = _appId.text.trim(), secret = _secret.text.trim();
    final ok = await _app.set(id, secret, remember: _remember);
    if (!mounted) return;
    _appId.clear();
    _secret.clear();
    setState(() {
      _remember = _app.remembered;
      _error = ok ? null : 'Przeglądarka nie pozwoliła zapamiętać danych. Zostają do zamknięcia tej karty.';
      _step = _Step.login;
    });
  }

  Future<void> _forget() async {
    await _app.forget();
    if (!mounted) return;
    setState(() {
      _remember = false;
      _error = null;
      _opened = false;
      _state = null;
      _step = _Step.app;
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Dane usunięte z tej przeglądarki.')));
  }

  // ---- krok 2: logowanie

  void _openLogin() {
    final state = _state = _client.randomText(24);
    final url = _client.loginPage(EwelinkSession(appId: _app.appId, appSecret: _app.appSecret), state);
    // Od razu w obsłudze kliknięcia - inaczej przeglądarka zablokuje nową kartę.
    final ok = _tab.open(url);
    setState(() {
      _opened = ok;
      _error = ok ? null : 'Przeglądarka zablokowała nową kartę. Pozwól tej stronie otwierać karty i spróbuj ponownie.';
    });
    // Dopiero w następnej klatce pole jest włączone i może dostać kursor.
    if (ok) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _pasteFocus.requestFocus() : null);
  }

  void _onPasted() {
    final text = _pasted.text.trim();
    if (text.isEmpty) return;
    final reply = EwelinkReply.parse(text);
    if (reply == null) {
      return setState(
        () => _error = 'To nie jest adres z logowania eWeLink. Skopiuj cały adres z paska karty z błędem.',
      );
    }
    // Kod nie zostaje na ekranie.
    _pasted.clear();
    _take(reply);
  }

  void _take(EwelinkReply r) {
    if (!mounted || _step != _Step.login) return;
    if (_state == null || r.state != _state) {
      return setState(() => _error = 'Ten adres jest z innego logowania. Naciśnij „Otwórz logowanie” jeszcze raz.');
    }
    if (!r.hasCode) return setState(() => _error = 'Logowanie w eWeLink zostało przerwane. Spróbuj jeszcze raz.');
    _state = null;
    unawaited(_login(r.code!, r.region ?? 'eu'));
  }

  Future<void> _login(String code, String region) async {
    setState(() {
      _step = _Step.waiting;
      _stage = LoginStage.sending;
      _error = null;
      _opened = false;
    });
    try {
      final list = await _service.api.login(
        SonoffLogin.signed(
          appId: _app.appId,
          appSecret: _app.appSecret,
          code: code,
          region: region,
          redirectUrl: ewelinkRedirectUrl,
        ),
        onStage: (s) {
          if (mounted) setState(() => _stage = s);
        },
      );
      if (!mounted) return;
      _found = [...list]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
      final target = _refreshDevice;
      if (widget.refreshId != null) {
        final hit = _found.where((d) => d.deviceId == target).firstOrNull;
        if (hit == null || !hit.hasKey) {
          return _back(
            hit == null
                ? 'Na tym koncie eWeLink nie ma tego Sonoffa. Zaloguj się na konto, na którym jest dodany.'
                : 'eWeLink nie podał klucza tego Sonoffa. Zaloguj się na konto właściciela.',
          );
        }
        return _add([hit]);
      }
      setState(() {
        _step = _Step.pick;
        _picked
          ..clear()
          ..addAll([
            for (final d in _found)
              if (_canAdd(d)) d.deviceId,
          ]);
      });
    } on ThermostatException catch (e) {
      _back(e.message);
    }
  }

  void _back(String error) {
    if (!mounted) return;
    setState(() {
      _step = _Step.login;
      _error = error;
    });
  }

  String? get _refreshDevice =>
      widget.refreshId == null ? null : sonoffIdPattern.firstMatch(widget.refreshId!)?.group(1);

  // ---- krok 3: wybór i dodanie

  bool _isAdded(AccountSonoff d) =>
      d.added || _service.items.any((s) => s.deviceId == d.deviceId && !s.badKey && !s.waiting);

  bool _canAdd(AccountSonoff d) => d.hasKey && d.lan && !_isAdded(d);

  Future<void> _rename(AccountSonoff d) => showDialog<void>(
    context: context,
    builder: (_) => SonoffNamesDialog(
      title: 'Nazwy w hubie',
      name: d.label,
      channelNames: d.channels < 2 ? const [] : _names(d),
      save: (name, channels, _) async => setState(() {
        final i = _found.indexWhere((x) => x.deviceId == d.deviceId);
        _found = [..._found]..[i] = d.renamed(name, channels);
      }),
    ),
  );

  static List<String> _names(AccountSonoff d) => [
    for (var i = 0; i < d.channels; i++)
      i < d.channelNames.length && d.channelNames[i].isNotEmpty ? d.channelNames[i] : 'Kanał ${i + 1}',
  ];

  /// Po włączeniu „Kontroli LAN”: bez ponownego logowania, zmienione już nazwy zostają.
  Future<void> _rescan() async {
    setState(() {
      _scanning = true;
      _error = null;
    });
    List<AccountSonoff>? list;
    String? error;
    try {
      list = await _service.api.scan();
    } on ThermostatException catch (e) {
      error = e.message;
    }
    if (!mounted) return;
    setState(() {
      _scanning = false;
      _error = error;
      if (list == null) return;
      final before = {for (final d in _found) d.deviceId: d};
      _found = [
        for (final d in list)
          if (before[d.deviceId] case final old?) d.renamed(old.name, old.channelNames) else d,
      ]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
      _picked.addAll([
        for (final d in _found)
          if (_canAdd(d) && before[d.deviceId]?.lan != true) d.deviceId,
      ]);
    });
  }

  Future<void> _add(List<AccountSonoff> list) async {
    setState(() {
      _step = _Step.adding;
      _error = null;
    });
    Map<String, SonoffResult> result;
    try {
      result = await _service.add(list);
    } on ThermostatException catch (e) {
      if (!mounted) return;
      return widget.refreshId != null
          ? _back(e.message)
          : setState(() {
              _step = _Step.pick;
              _error = e.message;
            });
    }
    if (!mounted) return;
    setState(() {
      _found = list;
      _result = result;
      _step = _Step.done;
    });
  }

  // ---- widok

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_service, _service.hub]),
    builder: (context, _) => _page(context),
  );

  Widget _page(BuildContext context) => WebPage(
    title: Text(widget.refreshId == null ? 'Dodaj z konta eWeLink' : 'Nowy klucz z konta eWeLink'),
    maxWidth: 640,
    children: [
      if (_error != null) WebNote(_error!, key: const Key('ewelinkError'), error: true),
      ...switch (_step) {
        _Step.app => _appView(),
        _Step.login => _loginView(),
        _Step.waiting => _busy(_stage.text),
        _Step.pick => _pickView(),
        _Step.adding => _busy(widget.refreshId == null ? 'Hub dodaje Sonoffy…' : 'Hub zapisuje nowy klucz…'),
        _Step.done => _doneView(),
      },
    ],
  );

  List<Widget> _busy(String text) => [
    const SizedBox(height: 64),
    const Center(child: CircularProgressIndicator()),
    const SizedBox(height: 24),
    Text(text, key: const Key('ewelinkBusy'), textAlign: TextAlign.center),
  ];

  List<Widget> _appView() {
    final t = Theme.of(context).textTheme;
    final ok = _appId.text.trim().isNotEmpty && _secret.text.trim().isNotEmpty;
    return [
      Text('Dane Twojej aplikacji z dev.ewelink.cc', style: t.titleLarge),
      const SizedBox(height: 8),
      const Text(
        'Te same, których używasz w aplikacji HomeAutomation. Znajdziesz je na dev.ewelink.cc, w ustawieniach '
        'swojej aplikacji.',
      ),
      const SizedBox(height: 16),
      TextField(
        key: const Key('ewelinkAppId'),
        controller: _appId,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        decoration: const InputDecoration(labelText: 'APPID', border: OutlineInputBorder()),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 16),
      TextField(
        key: const Key('ewelinkSecret'),
        controller: _secret,
        obscureText: !_showSecret,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: 'APP SECRET',
          border: const OutlineInputBorder(),
          suffixIcon: IconButton(
            tooltip: _showSecret ? 'Ukryj' : 'Pokaż',
            icon: Icon(_showSecret ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => _showSecret = !_showSecret),
          ),
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => ok ? unawaited(_saveApp()) : null,
      ),
      const SizedBox(height: 8),
      CheckboxListTile(
        key: const Key('ewelinkRemember'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: _remember,
        onChanged: (v) => setState(() => _remember = v ?? false),
        title: const Text('Zapamiętaj w tej przeglądarce'),
        subtitle: const Text(
          'Bez tego dane znikną po zamknięciu karty. Zapamiętane może odczytać każdy, kto używa tej przeglądarki.',
        ),
      ),
      const SizedBox(height: 16),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton(key: const Key('ewelinkNext'), onPressed: ok ? _saveApp : null, child: const Text('Dalej')),
      ),
      const SizedBox(height: 16),
      Text(
        'APP SECRET nie opuszcza tej przeglądarki. APPID dostaje tylko eWeLink i, zaszyfrowany, Twój hub.',
        style: t.bodySmall,
      ),
    ];
  }

  List<Widget> _loginView() {
    final t = Theme.of(context), wait = _service.notReady;
    return [
      Text('Zaloguj się do eWeLink', style: t.textTheme.titleLarge),
      const SizedBox(height: 16),
      if (wait != null) WebNote(wait, key: const Key('ewelinkWait'), icon: Icons.cloud_off_outlined),
      _Numbered(
        1,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Otwórz logowanie i wpisz tam hasło do eWeLink. Ta strona go nie widzi.'),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('ewelinkOpen'),
              onPressed: wait == null ? _openLogin : null,
              icon: const Icon(Icons.open_in_new),
              label: Text(_opened ? 'Otwórz jeszcze raz' : 'Otwórz logowanie'),
            ),
          ],
        ),
      ),
      const _Numbered(
        2,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Po zalogowaniu zobaczysz błąd jak na obrazku. Tak ma być. Skopiuj cały adres z paska.'),
            SizedBox(height: 12),
            _ErrorTabPicture(),
          ],
        ),
      ),
      _Numbered(
        3,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Wróć tutaj i od razu wklej (Ctrl+V). Adres jest ważny tylko 30 sekund.'),
            const SizedBox(height: 12),
            TextField(
              key: const Key('ewelinkPaste'),
              controller: _pasted,
              focusNode: _pasteFocus,
              enabled: _opened,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Adres z tamtej karty', border: OutlineInputBorder()),
              onChanged: (_) => _onPasted(),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      const Divider(),
      Row(
        children: [
          Expanded(
            child: Text(
              _app.remembered
                  ? 'APPID i APP SECRET są zapamiętane w tej przeglądarce.'
                  : 'APPID i APP SECRET znikną po zamknięciu karty.',
              style: t.textTheme.bodySmall,
            ),
          ),
          TextButton(
            key: const Key('ewelinkForget'),
            onPressed: _forget,
            child: Text(_app.remembered ? 'Usuń je stąd' : 'Zmień'),
          ),
        ],
      ),
    ];
  }

  List<Widget> _pickView() {
    final t = Theme.of(context).textTheme;
    if (_found.isEmpty) {
      return [
        const WebNote('Na tym koncie eWeLink nie ma żadnych urządzeń.', key: Key('ewelinkEmpty')),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: () => setState(() => _step = _Step.login),
            child: const Text('Zaloguj się na inne konto'),
          ),
        ),
      ];
    }
    final chosen = [
      for (final d in _found)
        if (_picked.contains(d.deviceId) && _canAdd(d)) d,
    ];
    return [
      Text('Sonoffy z Twojego konta', style: t.titleLarge),
      const SizedBox(height: 8),
      const Text('Dodawanie niczego nie włącza ani nie wyłącza.'),
      const SizedBox(height: 16),
      Card(
        margin: EdgeInsets.zero,
        child: Column(children: [for (final d in _found) _foundTile(d)]),
      ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          FilledButton(
            key: const Key('ewelinkAddPicked'),
            onPressed: chosen.isEmpty || _scanning ? null : () => unawaited(_add(chosen)),
            child: Text(chosen.isEmpty ? 'Wybierz, co dodać' : 'Dodaj do huba (${chosen.length})'),
          ),
          if (_found.any((d) => d.hasKey && !d.lan && !_isAdded(d)))
            OutlinedButton(
              key: const Key('ewelinkRescan'),
              onPressed: _scanning ? null : () => unawaited(_rescan()),
              child: Text(_scanning ? 'Szukam…' : 'Szukaj ponownie w sieci'),
            ),
        ],
      ),
    ];
  }

  static String channelsText(AccountSonoff d) {
    if (d.channels < 2) return '1 kanał';
    final named = d.channelNames.where((n) => n.isNotEmpty);
    return '${d.channels} kanały${named.isEmpty ? '' : ': ${_names(d).join(', ')}'}';
  }

  Widget _foundTile(AccountSonoff d) {
    final cs = Theme.of(context).colorScheme, can = _canAdd(d);
    final note = _isAdded(d)
        ? 'Jest już w hubie'
        : !d.hasKey
        ? (d.name.isEmpty
              ? 'Hub widzi go w sieci, ale nie ma go na tym koncie eWeLink.'
              : 'eWeLink nie podał klucza. Zaloguj się na konto właściciela.')
        : !d.lan
        ? 'Hub nie widzi go w sieci. Włącz „Kontrolę LAN” w aplikacji eWeLink.'
        : null;
    return CheckboxListTile(
      key: Key('found-${d.deviceId}'),
      controlAffinity: ListTileControlAffinity.leading,
      value: _isAdded(d) || (can && _picked.contains(d.deviceId)),
      onChanged: can ? (v) => setState(() => v == true ? _picked.add(d.deviceId) : _picked.remove(d.deviceId)) : null,
      title: Text(d.label),
      subtitle: Text.rich(
        TextSpan(
          text: channelsText(d),
          children: [
            if (note != null)
              TextSpan(
                text: '\n$note',
                style: _isAdded(d) ? null : TextStyle(color: cs.error),
              ),
          ],
        ),
      ),
      secondary: can
          ? IconButton(
              key: Key('rename-${d.deviceId}'),
              tooltip: 'Zmień nazwy',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => unawaited(_rename(d)),
            )
          : null,
    );
  }

  List<Widget> _doneView() {
    final cs = Theme.of(context).colorScheme;
    final failed = [
      for (final d in _found)
        if (_failure(d) != null) d,
    ];
    final refresh = widget.refreshId != null;
    return [
      Text(
        failed.isEmpty
            ? (refresh ? 'Klucz wymieniony' : 'Gotowe')
            : failed.length == _found.length
            ? 'Nie udało się'
            : 'Część się nie udała',
        key: const Key('ewelinkDone'),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 16),
      for (final d in _found)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: _failure(d) == null
              ? Icon(Icons.check_circle, color: cs.primary)
              : Icon(Icons.error_outline, color: cs.error),
          title: Text(d.label),
          subtitle: Text(_failure(d) ?? (refresh ? 'Hub ma nowy klucz.' : 'Dodany do huba.')),
        ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          FilledButton(
            key: const Key('ewelinkClose'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Wróć do Sonoffów'),
          ),
          if (failed.isNotEmpty)
            OutlinedButton(
              key: const Key('ewelinkRetry'),
              onPressed: () => unawaited(_add(failed)),
              child: const Text('Spróbuj ponownie'),
            ),
        ],
      ),
    ];
  }

  String? _failure(AccountSonoff d) => _result[d.deviceId]?.problem;
}

class _Numbered extends StatelessWidget {
  const _Numbered(this.n, {required this.child});

  final int n;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(radius: 13, child: Text('$n', style: Theme.of(context).textTheme.labelLarge)),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(padding: const EdgeInsets.only(top: 2), child: child),
        ),
      ],
    ),
  );
}

/// Karta przeglądarki po zalogowaniu: komunikat o błędzie i zaznaczony adres.
class _ErrorTabPicture extends StatelessWidget {
  const _ErrorTabPicture();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), cs = t.colorScheme;
    return Semantics(
      label: 'Obrazek: karta przeglądarki z błędem i zaznaczonym adresem 127.0.0.1 w pasku',
      child: ExcludeSemantics(
        child: Container(
          key: const Key('ewelinkPicture'),
          decoration: BoxDecoration(
            border: Border.all(color: cs.outlineVariant),
            borderRadius: BorderRadius.circular(12),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Container(
                color: cs.surfaceContainerHighest,
                padding: const EdgeInsets.all(8),
                child: Row(
                  spacing: 8,
                  children: [
                    Icon(Icons.refresh, size: 18, color: cs.onSurfaceVariant),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(16)),
                        child: Text(
                          'http://127.0.0.1:8765/ewelink?code=…&region=eu&state=…',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodySmall?.copyWith(
                            color: cs.onPrimaryContainer,
                            backgroundColor: cs.primaryContainer,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  spacing: 12,
                  children: [
                    Icon(Icons.sentiment_dissatisfied, color: cs.onSurfaceVariant),
                    Expanded(child: Text('Nie można otworzyć tej strony', style: t.textTheme.bodyMedium)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
