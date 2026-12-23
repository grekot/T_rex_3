import 'open_url_channel.dart' if (dart.library.js_interop) 'open_url_web.dart';

/// Otwieranie adresu w innej aplikacji (ntfy, przeglądarka), na stronie WWW w nowej karcie. false = nic go nie
/// obsłużyło.
typedef OpenUrl = Future<bool> Function(Uri uri);

Future<bool> openExternalUrl(Uri uri) => openUrl(uri);
