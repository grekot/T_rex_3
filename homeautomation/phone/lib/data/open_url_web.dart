import 'package:web/web.dart' as web;

/// Nowa karta, bez dostępu do tej strony. Inne schematy (np. `ntfy://`) obsługuje tylko telefon.
Future<bool> openUrl(Uri uri) async {
  if (uri.scheme != 'https' && uri.scheme != 'http') return false;
  web.window.open(uri.toString(), '_blank', 'noopener,noreferrer');
  return true;
}
