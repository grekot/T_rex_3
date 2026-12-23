import 'package:web/web.dart' as web;

import 'login_tab.dart';

LoginTab createLoginTab() => const _BrowserTab();

class _BrowserTab implements LoginTab {
  const _BrowserTab();

  @override
  bool open(Uri page) {
    final tab = web.window.open(page.toString(), '_blank');
    // Tamta strona nie dostaje dostępu do naszej karty („noopener” nie powiedziałby, czy karta się otworzyła).
    tab?.opener = null;
    return tab != null;
  }
}
