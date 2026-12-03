import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'plik_typy.dart';

export 'plik_typy.dart';

/// W przeglądarce: ukryte `<input type=file>`, kliknięte z kodu. Null, gdy użytkownik zamknął
/// okno bez wyboru (zdarzenie „cancel”; starsze przeglądarki go nie wysyłają i wtedy
/// Future po prostu nie kończy się, co niczemu nie szkodzi).
Future<WybranyPlik?> wybierzPlik() async {
  final wybor = Completer<web.File?>();
  final pole = web.HTMLInputElement()
    ..type = 'file'
    ..accept = '.gpx,application/gpx+xml,application/xml,text/xml'
    ..style.display = 'none';
  pole.addEventListener(
    'change',
    (web.Event _) {
      final pliki = pole.files;
      if (!wybor.isCompleted) wybor.complete(pliki != null && pliki.length > 0 ? pliki.item(0) : null);
    }.toJS,
  );
  pole.addEventListener(
    'cancel',
    (web.Event _) {
      if (!wybor.isCompleted) wybor.complete(null);
    }.toJS,
  );
  web.document.body?.append(pole);
  pole.click();
  try {
    final plik = await wybor.future;
    if (plik == null) return null;
    final bufor = await plik.arrayBuffer().toDart;
    return (nazwa: plik.name, bajty: bufor.toDart.asUint8List());
  } finally {
    pole.remove();
  }
}

/// W przeglądarce nie ma „Otwórz za pomocą”.
void sluchajOtwartychPlikow(void Function(WybranyPlik plik) obsluz, void Function(Object blad) onBlad) {}

void przestanSluchacOtwartychPlikow() {}
