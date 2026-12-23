// Karta przeglądarki z logowaniem eWeLink i adres, który użytkownik z niej kopiuje. Portal eWeLink ma jedno pole adresu
// powrotu, zajęte przez logowanie w aplikacji (127.0.0.1:8765), więc strona nie może odebrać odpowiedzi sama.

import 'login_tab_stub.dart' if (dart.library.js_interop) 'login_tab_web.dart' as platform;

/// Odpowiedź z logowania: jednorazowy kod (ważny 30 s), region konta i nasz znacznik logowania.
class EwelinkReply {
  const EwelinkReply({this.code, this.region, this.state});

  final String? code;
  final String? region;
  final String? state;

  bool get hasCode => code != null && code!.isNotEmpty;

  factory EwelinkReply.fromQuery(Map<String, String> q) =>
      EwelinkReply(code: q['code'], region: q['region'], state: q['state']);

  /// Adres skopiowany z paska przeglądarki; null = to nie jest adres z odpowiedzią eWeLink.
  static EwelinkReply? parse(String text) {
    final at = text.indexOf('?');
    if (at < 0) return null;
    try {
      final r = EwelinkReply.fromQuery(Uri.splitQueryString(text.substring(at + 1).split('#').first.trim()));
      return r.state == null && !r.hasCode ? null : r;
    } on Object {
      return null; // Złe kodowanie znaków w adresie
    }
  }

  // Kod nie może trafić do komunikatu błędu.
  @override
  String toString() => 'EwelinkReply';
}

abstract class LoginTab {
  /// false = przeglądarka zablokowała nową kartę.
  bool open(Uri page);
}

LoginTab openLoginTab() => platform.createLoginTab();
