// Okno „Nowy sygnał”, wspólne dla puzli i klawisza panelu.

import 'package:flutter/material.dart';

import '../models/signals.dart';

/// Nazwa bez zbędnych odstępów, 1-32 bajty; [names] - sygnały już użyte w domu. Null = anulowano.
Future<String?> askNewSignal(BuildContext context, Iterable<String> names, {required String hint}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _NewSignalDialog(names: names.toSet(), hint: hint),
    );

class _NewSignalDialog extends StatefulWidget {
  const _NewSignalDialog({required this.names, required this.hint});

  final Set<String> names;
  final String hint;

  @override
  State<_NewSignalDialog> createState() => _NewSignalDialogState();
}

class _NewSignalDialogState extends State<_NewSignalDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = _text.text.trim(), error = signalNameError(name), same = signalLookalike(name, widget.names);
    void done(String v) => Navigator.pop(context, v);
    return AlertDialog(
      title: const Text('Nowy sygnał'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('signalName'),
            controller: _text,
            autofocus: true,
            decoration: InputDecoration(labelText: 'Nazwa', hintText: 'np. kino', errorText: error, errorMaxLines: 2),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (name.isNotEmpty && error == null && same == null) done(name);
            },
          ),
          const SizedBox(height: 12),
          if (same != null) ...[
            Text('Jest już sygnał „$same”. Wielka i mała litera to dla huba dwa różne sygnały.'),
            const SizedBox(height: 4),
            FilledButton.tonal(key: const Key('signalSame'), onPressed: () => done(same), child: Text('Użyj „$same”')),
          ] else
            Text(widget.hint, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
        TextButton(
          key: const Key('signalAdd'),
          onPressed: name.isEmpty || error != null ? null : () => done(name),
          child: Text(same == null ? 'Dodaj' : 'Dodaj mimo to'),
        ),
      ],
    );
  }
}
