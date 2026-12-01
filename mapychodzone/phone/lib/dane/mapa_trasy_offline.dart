import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../mapa/kafle_trasy.dart';
import '../mapa/zdjecia_offline.dart';
import 'mozaika.dart';

/// Mapa offline tylko wzdłuż tras (bez pobierania całego regionu): kafelki mapy, szlaków,
/// poziomic i cieniowania w pasie wokół trasy oraz pliki punktów regionów, przez które trasa
/// biegnie. Pliki w katalogu aplikacji, wspólne dla wszystkich tras:
///
/// ```
/// kafle_trasy/<warstwa>/<z>/<x>/<y>   kafelek rozpakowany (pusty plik = w tym miejscu nic nie ma)
/// kafle_trasy/pliki/<plik>            np. tatry-pieniny-punkty.geojson
/// ```
///
/// Serwer kafelków ([SerwerKafli]) zagląda tu najpierw, więc w pasie mapa działa bez internetu.
/// Trasę da się wtedy prowadzić, ale nie przeliczyć (dane tras BRoutera są tylko w regionach).
class MapaTrasyOffline {
  MapaTrasyOffline(String katalogAplikacji) : _katalog = Directory('$katalogAplikacji/kafle_trasy');

  final Directory _katalog;

  /// Zoomy pobierane dla każdej warstwy (mapa poniżej z8 to już widok całego kraju).
  static const zoomy = {
    Warstwa.mapa: (8, 15),
    Warstwa.szlaki: (8, 14),
    Warstwa.poziomice: (11, 12),
    Warstwa.teren: (8, 12),
    // poza regionami (w regionie serwer kafelków daje pusty, więc nic nie zajmuje)
    Warstwa.szlakiOnline: (10, 15),
  };

  /// Średni rozmiar kafelka (bajty) do szacunku przed pobraniem.
  static const _sredniRozmiar = {
    Warstwa.mapa: 35000,
    Warstwa.szlaki: 4000,
    Warstwa.poziomice: 25000,
    Warstwa.teren: 30000,
    Warstwa.szlakiOnline: 8000,
  };

  File plikKafla(Warstwa w, int z, int x, int y) => File('${_katalog.path}/${w.name}/$z/$x/$y');

  File plikDanych(String plik) => File('${_katalog.path}/pliki/$plik');

  /// Kafelek z pasa: dane, pusty (w tym miejscu nic nie ma) albo null, gdy go tu nie pobrano.
  Uint8List? kafelek(Warstwa w, int z, int x, int y) {
    final f = plikKafla(w, z, x, y);
    return f.existsSync() ? f.readAsBytesSync() : null;
  }

  /// Kafelki pasa ±[margines] m wokół trasy dla wszystkich warstw.
  List<(Warstwa, Kafel)> kafle(List<(double, double)> punkty, {double margines = 500}) => [
    for (final MapEntry(key: w, value: (zMin, zMax)) in zoomy.entries)
      for (final k in kafleTrasy(punkty, margines: margines, zMin: zMin, zMax: zMax)) (w, k),
  ];

  List<(Warstwa, Kafel)> brakujace(List<(Warstwa, Kafel)> kafle) => [
    for (final (w, k) in kafle)
      if (!plikKafla(w, k.$1, k.$2, k.$3).existsSync()) (w, k),
  ];

  static int szacowanyRozmiar(List<(Warstwa, Kafel)> kafle) =>
      kafle.fold(0, (s, e) => s + (_sredniRozmiar[e.$1] ?? 20000));

  Future<(int, int)> zajete() async {
    if (!await _katalog.exists()) return (0, 0);
    var pliki = 0, bajty = 0;
    await for (final f in _katalog.list(recursive: true)) {
      if (f is File) {
        pliki++;
        bajty += await f.length();
      }
    }
    return (pliki, bajty);
  }

  Future<void> usunWszystkie() async {
    if (await _katalog.exists()) await _katalog.delete(recursive: true);
  }

  /// Zapisuje plik danych (np. punkty regionu) do użycia bez internetu.
  Future<void> zapiszDane(String plik, String tresc) async {
    final f = plikDanych(plik);
    await f.parent.create(recursive: true);
    await f.writeAsString(tresc, flush: true);
  }

  /// Pobiera kafelki przez [zrodlo] (serwer kafelków: z pobranego regionu albo z sieci), po kilka
  /// naraz. [zrodlo] rzuca wyjątkiem przy braku sieci – wtedy kafelek zostaje do dokończenia później.
  Stream<PostepZdjec> pobierz(
    List<(Warstwa, Kafel)> kafle, {
    required Future<Uint8List?> Function(Warstwa w, int z, int x, int y) zrodlo,
    bool Function()? anulowano,
    int naRaz = 6,
  }) {
    final kontroler = StreamController<PostepZdjec>();
    () async {
      var gotowe = 0, bajty = 0, brak = 0, i = 0;
      Future<void> pracownik() async {
        while (i < kafle.length && !(anulowano?.call() ?? false)) {
          final (w, (z, x, y)) = kafle[i++];
          try {
            final dane = await zrodlo(w, z, x, y);
            final f = plikKafla(w, z, x, y);
            await f.parent.create(recursive: true);
            await f.writeAsBytes(dane ?? Uint8List(0));
            bajty += dane?.length ?? 0;
          } on Object {
            brak++;
          }
          gotowe++;
          kontroler.add(PostepZdjec(gotowe, kafle.length, bajty, brak));
        }
      }

      try {
        await Future.wait([for (var p = 0; p < naRaz; p++) pracownik()]);
      } on Object catch (e, s) {
        kontroler.addError(e, s);
      } finally {
        await kontroler.close();
      }
    }();
    return kontroler.stream;
  }
}
