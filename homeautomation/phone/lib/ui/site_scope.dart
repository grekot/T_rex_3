import 'package:flutter/widgets.dart';

/// Ekran jest wewnątrz strony WWW: menu po lewej ma już dom, konto i skróty, więc ekrany ich nie powtarzają.
class SiteScope extends InheritedWidget {
  const SiteScope({super.key, required super.child});

  static bool of(BuildContext context) => context.getInheritedWidgetOfExactType<SiteScope>() != null;

  @override
  bool updateShouldNotify(SiteScope oldWidget) => false;
}
