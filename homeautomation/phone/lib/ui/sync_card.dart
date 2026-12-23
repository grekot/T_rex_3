import 'package:flutter/material.dart';

import '../data/rule_acks.dart';

/// Nad listą automatyk albo scen: co wiadomo o ostatnim zapisie przez chmurę.
class SyncCard extends StatelessWidget {
  SyncCard(this.note) : super(key: Key('syncNote-${note.kind.name}'));

  final SyncNote note;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      color: note.kind == SyncKind.rejected ? cs.errorContainer : cs.surfaceContainerHighest,
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: ListTile(
        leading: note.kind == SyncKind.waiting
            ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
            : Icon(switch (note.kind) {
                SyncKind.confirmed => Icons.check_circle_outline,
                SyncKind.rejected => Icons.error_outline,
                SyncKind.offline => Icons.cloud_queue,
                SyncKind.replaced => Icons.published_with_changes,
                _ => Icons.help_outline,
              }),
        title: Text(note.text),
      ),
    );
  }
}

/// Wiersz pod nazwą na liście: hub nie wykonuje tej wersji, ma uwagi albo jeszcze jej nie potwierdził.
class AckLine extends StatelessWidget {
  const AckLine(this.text, {super.key, this.error = false});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: error ? TextStyle(color: Theme.of(context).colorScheme.error) : null);
}
