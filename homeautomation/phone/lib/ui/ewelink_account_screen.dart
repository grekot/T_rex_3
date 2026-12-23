import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/ewelink_account.dart';
import '../data/ewelink_cloud.dart';
import '../data/links.dart';
import '../platform.dart';
import '../services.dart';

/// Ekran konta eWeLink; true = konto jest gotowe do pobierania kluczy. [forDevice]: po udanym logowaniu
/// ekran sam się zamyka, żeby wrócić do dodawania urządzenia.
Future<bool> openEwelinkAccount(BuildContext context, {EwelinkAccount? account, bool forDevice = false}) async {
  final a = account ?? Services.of(context).ewelink;
  final ok = await Navigator.of(context, rootNavigator: true).push<bool>(
    MaterialPageRoute(
      builder: (_) => EwelinkAccountScreen(account: a, closeWhenReady: forDevice),
    ),
  );
  return ok ?? false;
}

/// Jednorazowe podłączenie konta: APPID i APP SECRET z dev.ewelink.cc, logowanie w przeglądarce, odłączenie.
class EwelinkAccountScreen extends StatefulWidget {
  const EwelinkAccountScreen({
    super.key,
    required this.account,
    this.closeWhenReady = false,
    this.openUrl = openExternalUrl,
  });

  final EwelinkAccount account;
  final bool closeWhenReady;
  final OpenUrl openUrl;

  @override
  State<EwelinkAccountScreen> createState() => _EwelinkAccountScreenState();
}

class _EwelinkAccountScreenState extends State<EwelinkAccountScreen> {
  final _appId = TextEditingController();
  final _secret = TextEditingController();
  EwelinkStatus? _status;
  String? _error;
  bool _loggingIn = false;
  bool _showSecret = false;

  /// Zmiana APPID / SECRET przy podłączonym albo wylogowanym koncie.
  bool _edit = false;

  EwelinkAccount get _account => widget.account;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    if (_loggingIn) _account.cancelLogin();
    _appId.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final status = await _account.status();
    if (mounted) setState(() => _status = status);
  }

  Future<void> _login() async {
    final saved = await _account.session();
    if (!mounted || _loggingIn) return;
    final typed = _edit || saved == null;
    final id = typed ? _appId.text.trim() : saved.appId;
    final secret = typed ? _secret.text.trim() : saved.appSecret;
    setState(() {
      _loggingIn = true;
      _error = null;
    });
    String? error;
    try {
      await _account.login(appId: id, appSecret: secret);
    } on EwelinkException catch (e) {
      error = e.message;
    } on Object {
      error = 'Nie udało się zapisać konta w tym urządzeniu. Spróbuj ponownie.';
    }
    if (!mounted) return;
    setState(() {
      _loggingIn = false;
      _error = error;
    });
    if (error != null) return;
    _appId.clear();
    _secret.clear();
    _edit = false;
    if (widget.closeWhenReady) {
      Navigator.of(context).pop(true);
    } else {
      await _load();
    }
  }

  Future<void> _disconnect() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Odłączyć konto eWeLink?'),
        content: Text(
          'APPID, APP SECRET i logowanie zostaną skasowane z tego urządzenia ($thisDeviceName). Sonoffy dodane do '
          'huba działają dalej.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
          FilledButton(
            key: const Key('ewelinkDisconnectOk'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Odłącz'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _account.disconnect();
    if (!mounted) return;
    setState(() {
      _edit = false;
      _error = null;
    });
    await _load();
  }

  Future<void> _copyRedirect() async {
    await Clipboard.setData(const ClipboardData(text: ewelinkRedirectUrl));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Skopiowano adres.')));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final status = _status;
    return Scaffold(
      appBar: AppBar(title: const Text('Konto eWeLink')),
      body: status == null
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_loggingIn)
                      ..._waiting()
                    else if (status == EwelinkStatus.none || _edit)
                      ..._form()
                    else
                      ..._connected(status == EwelinkStatus.ready),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Text(
                          _error!,
                          key: const Key('ewelinkLoginError'),
                          style: TextStyle(color: cs.error),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  List<Widget> _waiting() => [
    const SizedBox(height: 24),
    const Center(child: CircularProgressIndicator()),
    const SizedBox(height: 24),
    const Text(
      'Zaloguj się na stronie eWeLink, która otworzyła się w przeglądarce. Hasło podajesz tylko tam, ta aplikacja go '
      'nie widzi.\n\nPo zalogowaniu wróć tutaj.',
      textAlign: TextAlign.center,
    ),
    const SizedBox(height: 16),
    OutlinedButton(
      key: const Key('ewelinkReopen'),
      onPressed: _account.reopenLogin,
      child: const Text('Otwórz stronę jeszcze raz'),
    ),
    TextButton(key: const Key('ewelinkCancelLogin'), onPressed: _account.cancelLogin, child: const Text('Przerwij')),
  ];

  List<Widget> _connected(bool ready) => [
    Card(
      child: ListTile(
        leading: Icon(ready ? Icons.check_circle : Icons.info_outline),
        title: Text(ready ? 'Konto podłączone' : 'Logowanie wygasło'),
        subtitle: Text(
          ready
              ? 'Przy dodawaniu Sonoffa aplikacja sama pobierze jego klucz.'
              : 'Zaloguj się ponownie. APPID i APP SECRET są zapamiętane.',
        ),
      ),
    ),
    const SizedBox(height: 16),
    if (ready)
      OutlinedButton(key: const Key('ewelinkLogin'), onPressed: _login, child: const Text('Zaloguj się ponownie'))
    else
      FilledButton(key: const Key('ewelinkLogin'), onPressed: _login, child: const Text('Zaloguj się w eWeLink')),
    TextButton(
      key: const Key('ewelinkEdit'),
      onPressed: () => setState(() => _edit = true),
      child: const Text('Zmień APPID i APP SECRET'),
    ),
    TextButton(key: const Key('ewelinkDisconnect'), onPressed: _disconnect, child: const Text('Odłącz konto')),
  ];

  List<Widget> _form() {
    final t = Theme.of(context).textTheme;
    final ok = _appId.text.trim().isNotEmpty && _secret.text.trim().isNotEmpty;
    return [
      const Text(
        'Dzięki temu aplikacja sama pobierze klucze Twoich Sonoffów. Robisz to raz. Jeśli używasz już skryptu na '
        'komputerze, wpisz te same dane i pomiń kroki 1-3.',
      ),
      const SizedBox(height: 16),
      Text('Skąd wziąć APPID i APP SECRET', style: t.titleMedium),
      const SizedBox(height: 8),
      const Text('1. Wejdź na dev.ewelink.cc i zaloguj się swoim kontem eWeLink.'),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('ewelinkDev'),
          onPressed: () => widget.openUrl(Uri.parse('https://dev.ewelink.cc/')),
          icon: const Icon(Icons.open_in_new),
          label: const Text('Otwórz dev.ewelink.cc'),
        ),
      ),
      const Text('2. Utwórz aplikację (typ OAuth 2.0).'),
      const SizedBox(height: 8),
      const Text('3. Jako adres przekierowania (Redirect URL) wpisz dokładnie:'),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text(ewelinkRedirectUrl, style: TextStyle(fontFamily: 'monospace', fontSize: 14)),
        trailing: IconButton(
          key: const Key('ewelinkCopyRedirect'),
          tooltip: 'Kopiuj',
          icon: const Icon(Icons.copy),
          onPressed: _copyRedirect,
        ),
      ),
      const Text('4. Przepisz tutaj APPID i APP SECRET tej aplikacji:'),
      const SizedBox(height: 8),
      TextField(
        key: const Key('ewelinkAppId'),
        controller: _appId,
        autocorrect: false,
        enableSuggestions: false,
        decoration: const InputDecoration(labelText: 'APPID'),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 8),
      TextField(
        key: const Key('ewelinkSecret'),
        controller: _secret,
        obscureText: !_showSecret,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: 'APP SECRET',
          suffixIcon: IconButton(
            tooltip: _showSecret ? 'Ukryj' : 'Pokaż',
            icon: Icon(_showSecret ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => _showSecret = !_showSecret),
          ),
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 8),
      Text(
        'Zostają tylko w tym urządzeniu ($thisDeviceName), w szyfrowanym schowku. Nie trafiają do chmury ani do huba.',
        style: t.bodySmall,
      ),
      const SizedBox(height: 16),
      FilledButton(
        key: const Key('ewelinkLogin'),
        onPressed: ok ? _login : null,
        child: const Text('Zaloguj się w eWeLink'),
      ),
      if (_edit)
        TextButton(
          key: const Key('ewelinkEditCancel'),
          onPressed: () => setState(() => _edit = false),
          child: const Text('Anuluj'),
        ),
    ];
  }
}
