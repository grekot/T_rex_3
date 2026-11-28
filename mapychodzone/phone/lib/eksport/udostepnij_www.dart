import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// W przeglądarce: pobranie pliku (link z Blob, kliknięty i usunięty).
Future<void> udostepnijPlik({
  required String nazwaPliku,
  required String tresc,
  required String typ,
  String? tekst,
}) async {
  final dane = utf8.encode(tresc);
  final blob = web.Blob([dane.toJS].toJS, web.BlobPropertyBag(type: typ));
  final adres = web.URL.createObjectURL(blob);
  final link = web.HTMLAnchorElement()
    ..href = adres
    ..download = nazwaPliku
    ..style.display = 'none';
  web.document.body?.append(link);
  link.click();
  link.remove();
  // przeglądarka zaczyna pobieranie od razu; adres zwalniamy po chwili
  Future<void>.delayed(const Duration(seconds: 5), () => web.URL.revokeObjectURL(adres));
}
