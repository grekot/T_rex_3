import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/backup_key.dart';

/// Treść, której nie wolno utrwalić: na Androidzie okno z blokadą zrzutów i podglądu na liście ostatnich aplikacji.
/// Pokazuje [builder] dopiero po założeniu blokady.
class SecretView extends StatefulWidget {
  const SecretView({super.key, required this.builder});

  final WidgetBuilder builder;

  static const channel = MethodChannel('pl.grekot.homeautomation/secret');

  @override
  State<SecretView> createState() => _SecretViewState();
}

class _SecretViewState extends State<SecretView> {
  static int _open = 0;
  static bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  bool _ready = !_android;
  String? _error;

  static Future<void> _set(bool on) => SecretView.channel.invokeMethod<void>('set', on);

  @override
  void initState() {
    super.initState();
    if (!_android) return;
    _open++;
    _set(true).then(
      (_) {
        if (mounted) setState(() => _ready = true);
      },
      onError: (Object _) {
        if (!mounted) return;
        setState(() => _error = 'Nie udało się zablokować zrzutów ekranu, więc kod nie zostanie pokazany.');
      },
    );
  }

  @override
  void dispose() {
    if (_android && --_open == 0) unawaited(_set(false).catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _ready ? widget.builder(context) : Center(child: _error == null ? const SizedBox.shrink() : Text(_error!));
}

/// Kod w grupach po 4, bez zaznaczania i kopiowania.
class RecoveryCodeText extends StatelessWidget {
  const RecoveryCodeText(this.code, {super.key});

  final String code;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Kod odzyskiwania',
    child: Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.center,
      children: [
        for (final g in code.split('-'))
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              g,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 24,
                fontWeight: FontWeight.w600,
                letterSpacing: 2,
              ),
            ),
          ),
      ],
    ),
  );
}

/// Pole na kod z kartki. [onKey] dostaje klucz, a gdy rzuci [RecoveryCodeException] albo inny błąd - pokazuje jego treść.
/// Przepisany kod znika z pola zaraz po użyciu.
class RecoveryCodeField extends StatefulWidget {
  const RecoveryCodeField({super.key, required this.button, required this.onKey});

  final String button;
  final Future<void> Function(BackupKey key) onKey;

  @override
  State<RecoveryCodeField> createState() => _RecoveryCodeFieldState();
}

class _RecoveryCodeFieldState extends State<RecoveryCodeField> {
  final _text = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _text
      ..clear()
      ..dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final key = await BackupKey.fromCode(_text.text);
      await widget.onKey(key);
      if (mounted) _text.clear();
    } on Object catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SecretView(
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('recoveryCode'),
          controller: _text,
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          keyboardType: TextInputType.visiblePassword,
          textCapitalization: TextCapitalization.characters,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 18, letterSpacing: 1),
          maxLines: 2,
          minLines: 1,
          decoration: InputDecoration(
            labelText: 'Kod z kartki',
            hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX',
            helperText: 'Wielkość liter i kreski nie mają znaczenia.',
            errorText: _error,
            errorMaxLines: 3,
            border: const OutlineInputBorder(),
          ),
          onSubmitted: _busy ? null : (_) => _submit(),
        ),
        const SizedBox(height: 12),
        FilledButton(
          key: const Key('recoveryCodeOk'),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? 'Sprawdzam…' : widget.button),
        ),
      ],
    ),
  );
}
