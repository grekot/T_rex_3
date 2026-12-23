import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'ui/widgets.dart' show aboveSystemBars;

/// Motyw, język, zegar 24-godzinny, Esc i przewijanie myszą - wspólne dla aplikacji i strony z edytorem automatyk.
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.home, this.title = 'HomeAutomation'});

  final Widget home;

  /// Na stronie: tekst karty przeglądarki.
  final String title;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  /// Własny w każdej instancji: wspólny przenosiłby na stronie stary ekran przy logowaniu i wylogowaniu.
  final _navigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFE8590C), brightness: b),
      useMaterial3: true,
    );
    return MaterialApp(
      title: widget.title,
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      locale: const Locale('pl', 'PL'),
      supportedLocales: const [Locale('pl', 'PL')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // Komputer: przeciąganie myszą przewija i przełącza pulpity jak palec.
      scrollBehavior: const _AppScrollBehavior(),
      navigatorKey: _navigator,
      // Zegar 24-godzinny w wybieraniu godzin harmonogramu niezależnie od ustawień telefonu.
      // Komputer: Esc - wstecz (zamyka też okna i menu), jak przycisk „wstecz” w telefonie.
      builder: (context, child) => CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => unawaited(_back())},
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: aboveSystemBars(context, child!),
        ),
      ),
      home: widget.home,
    );
  }

  /// Esc: najpierw nawigator, w którym jest fokus (np. panel szczegółów obok listy urządzeń), potem główny.
  Future<void> _back() async {
    final ctx = FocusManager.instance.primaryFocus?.context;
    final nav = ctx == null || !ctx.mounted ? null : Navigator.maybeOf(ctx);
    if (nav != null && nav != _navigator.currentState && await nav.maybePop()) return;
    await _navigator.currentState?.maybePop();
  }
}

class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {...super.dragDevices, PointerDeviceKind.mouse};
}
