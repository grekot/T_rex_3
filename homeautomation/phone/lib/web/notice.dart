// Ekrany strony, gdy nie ma czego pokazać: czekanie i jedno zdanie z przyciskiem.

import 'package:flutter/material.dart';

class Busy extends StatelessWidget {
  const Busy({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: CircularProgressIndicator()));
}

class Notice extends StatelessWidget {
  const Notice({super.key, required this.text, this.title, this.actions = const [], this.retry});

  final String text;
  final Widget? title;
  final List<Widget> actions;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: title ?? const Text('HomeAutomation'), actions: actions),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(text, textAlign: TextAlign.center),
              if (retry != null) ...[
                const SizedBox(height: 16),
                FilledButton(onPressed: retry, child: const Text('Ponów')),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
