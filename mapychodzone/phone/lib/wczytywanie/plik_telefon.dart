import 'package:flutter/services.dart';

import 'plik_typy.dart';

export 'plik_typy.dart';

/// Kanał „pl.grekot.mapychodzone/pliki” (MainActivity.kt): systemowe okno wyboru pliku
/// (ACTION_OPEN_DOCUMENT) i pliki otwarte z innej aplikacji (ACTION_VIEW / ACTION_SEND).
const _kanal = MethodChannel('pl.grekot.mapychodzone/pliki');

WybranyPlik? _zMapy(Object? wynik) {
  if (wynik is! Map) return null;
  final bajty = wynik['bajty'];
  if (bajty is! Uint8List) return null;
  return (nazwa: wynik['nazwa'] as String?, bajty: bajty);
}

/// Systemowe okno wyboru pliku; null, gdy użytkownik nic nie wybrał.
/// Błąd odczytu (np. plik w chmurze bez internetu) to [PlatformException] z opisem.
Future<WybranyPlik?> wybierzPlik() async => _zMapy(await _kanal.invokeMethod<Object?>('wybierz'));

/// Wywołuje [obsluz] dla pliku otwartego z innej aplikacji: od razu dla pliku, z którym
/// aplikacja się uruchomiła, i później dla kolejnych (aplikacja już działa).
void sluchajOtwartychPlikow(void Function(WybranyPlik plik) obsluz, void Function(Object blad) onBlad) {
  Future<void> odbierz() async {
    try {
      final p = _zMapy(await _kanal.invokeMethod<Object?>('otwarty'));
      if (p != null) obsluz(p);
    } on PlatformException catch (e) {
      onBlad(e.message ?? e.code);
    } on MissingPluginException {
      // test bez Androida
    }
  }

  _kanal.setMethodCallHandler((call) async {
    // Android daje znać, że czeka nowy plik; odbieramy go tak samo jak przy starcie
    if (call.method == 'nowyPlik') await odbierz();
  });
  odbierz();
}

void przestanSluchacOtwartychPlikow() => _kanal.setMethodCallHandler(null);
