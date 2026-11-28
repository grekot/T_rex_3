import 'dart:convert';
import 'dart:io';

import 'slad.dart';

/// Zapisane wędrówki: pliki JSON w `wedrowki/` w katalogu aplikacji (tylko w telefonie,
/// bez kopii w chmurze – plan, sekcja 7). Kopia: eksport GPX.
class MagazynWedrowek {
  MagazynWedrowek(String katalogAplikacji) : _katalog = Directory('$katalogAplikacji/wedrowki');

  final Directory _katalog;

  File _plik(String id) => File('${_katalog.path}/$id.json');

  Future<void> zapisz(Wedrowka w) async {
    await _katalog.create(recursive: true);
    await _plik(w.id).writeAsString(w.zakoduj());
  }

  /// Wszystkie wędrówki, od najnowszej.
  Future<List<Wedrowka>> wszystkie() async {
    if (!await _katalog.exists()) return const [];
    final wynik = <Wedrowka>[];
    await for (final f in _katalog.list()) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      try {
        wynik.add(Wedrowka.zJson(jsonDecode(await f.readAsString()) as Map<String, dynamic>));
      } on Object {
        // uszkodzony plik pomijamy
      }
    }
    wynik.sort((a, b) => b.id.compareTo(a.id));
    return wynik;
  }

  Future<void> usun(String id) async {
    final f = _plik(id);
    if (await f.exists()) await f.delete();
  }

  Future<void> zmienNazwe(Wedrowka w, String nazwa) =>
      zapisz(Wedrowka(id: w.id, nazwa: nazwa, region: w.region, punkty: w.punkty));
}
