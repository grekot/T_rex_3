import 'login_tab.dart';

/// Poza przeglądarką (testy, budowa Androida i Windows): nie ma jak otworzyć karty.
LoginTab createLoginTab() => const _NoTab();

class _NoTab implements LoginTab {
  const _NoTab();

  @override
  bool open(Uri page) => false;
}
