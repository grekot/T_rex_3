import 'login_tab.dart';

/// Poza przeglądarką (testy, budowa Androida i Windows): nie ma jak otworzyć karty.
LoginTab createLoginTab() => _NoTab();

class _NoTab implements LoginTab {
  @override
  String? expected;
  @override
  String? get pageAddress => null;
  @override
  bool open(Uri page) => false;
  @override
  Stream<EwelinkReply> get replies => const Stream.empty();
  @override
  void dispose() {}
}
