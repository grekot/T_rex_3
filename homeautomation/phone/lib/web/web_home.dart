// Strona startowa: działy strony WWW. Nowy dział = kolejny [WebSection] na liście w web_app.dart.

import 'package:flutter/material.dart';

import 'web_page.dart';

class WebSection {
  const WebSection({
    required this.id,
    required this.title,
    required this.description,
    required this.icon,
    required this.build,
    this.status,
    this.listen,
  });

  final String id;
  final String title;
  final String description;
  final IconData icon;

  /// Ekran działu; strzałkę powrotu dodaje sam pasek ekranu.
  final WidgetBuilder build;

  /// Krótki stan pod opisem, np. „4 dodane, 1 offline”; null = nic.
  final String? Function()? status;

  /// Kiedy [status] się zmienia.
  final Listenable? listen;
}

class WebHomePage extends StatelessWidget {
  const WebHomePage({
    super.key,
    required this.title,
    required this.sections,
    required this.open,
    this.actions = const [],
    this.banner,
  });

  final Widget title;
  final List<WebSection> sections;
  final ValueChanged<WebSection> open;
  final List<Widget> actions;
  final Widget? banner;

  @override
  Widget build(BuildContext context) => WebPage(
    title: title,
    actions: actions,
    maxWidth: 880,
    children: [
      ?banner,
      const SizedBox(height: 8),
      LayoutBuilder(
        builder: (context, box) {
          final cols = box.maxWidth >= 600 ? 2 : 1;
          // Karty w rzędzie mają równą wysokość.
          return Column(
            spacing: 16,
            children: [
              for (var i = 0; i < sections.length; i += cols)
                IntrinsicHeight(
                  child: Row(
                    spacing: 16,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var j = i; j < i + cols; j++)
                        Expanded(
                          child: j < sections.length
                              ? _SectionCard(section: sections[j], open: () => open(sections[j]))
                              : const SizedBox(),
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.section, required this.open});

  final WebSection section;
  final VoidCallback open;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), s = section;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('webSection-${s.id}'),
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(s.icon, size: 40, color: t.colorScheme.primary),
              const SizedBox(height: 16),
              Text(s.title, style: t.textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(s.description, style: t.textTheme.bodyMedium),
              if (s.status != null)
                ListenableBuilder(
                  listenable: s.listen ?? const AlwaysStoppedAnimation<double>(0),
                  builder: (context, _) => Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      s.status!() ?? '',
                      style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.onSurfaceVariant),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
