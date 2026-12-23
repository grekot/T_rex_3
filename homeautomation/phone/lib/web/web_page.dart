// Wspólny układ ekranów strony: pasek z domem i kontem, treść na środku szerokiego okna.

import 'package:flutter/material.dart';

class WebPage extends StatelessWidget {
  const WebPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
    this.floating,
    this.maxWidth = 760,
  });

  final Widget title;
  final List<Widget> children;
  final List<Widget> actions;
  final Widget? floating;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: title, actions: actions),
    floatingActionButton: floating,
    body: LayoutBuilder(
      builder: (context, box) {
        // Marginesy zamiast wąskiej kolumny: kółko myszy i pasek działają na całej szerokości okna.
        final side = box.maxWidth > maxWidth + 32 ? (box.maxWidth - maxWidth) / 2 : 16.0;
        return ListView(padding: EdgeInsets.fromLTRB(side, 16, side, floating == null ? 32 : 96), children: children);
      },
    ),
  );
}

/// Ramka z informacją nad treścią.
class WebNote extends StatelessWidget {
  const WebNote(this.text, {super.key, this.icon = Icons.info_outline, this.error = false, this.action});

  final String text;
  final IconData icon;
  final bool error;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = error ? cs.onErrorContainer : cs.onSurfaceVariant;
    return Card(
      color: error ? cs.errorContainer : cs.surfaceContainerHighest,
      margin: const EdgeInsets.only(bottom: 16),
      elevation: 0,
      child: ListTile(
        leading: Icon(error ? Icons.error_outline : icon, color: fg),
        title: Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: fg)),
        trailing: action,
      ),
    );
  }
}
