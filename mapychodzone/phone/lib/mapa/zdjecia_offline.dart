import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'kafle_trasy.dart';
import 'zdjecia.dart';

/// Postęp pobierania zdjęć trasy.
class PostepZdjec {
  const PostepZdjec(this.gotowe, this.wszystkie, this.bajty, this.brak);
  final int gotowe;
  final int wszystkie;
  final int bajty;

  /// Kafelki, których żadne źródło nie ma (np. po słowackiej stronie granicy).
  final int brak;
}

/// Zdjęcia lotnicze zapisane w telefonie (tylko pas wokół wybranych tras): pliki
/// `zdjecia/{z}/{x}/{y}.jpg` w katalogu aplikacji, wspólne dla wszystkich tras. Mapa czyta je
/// warstwą `file://` nad zdjęciami z sieci, więc działają bez internetu.
class ZdjeciaOffline {
  ZdjeciaOffline(String katalogAplikacji) : _katalog = Directory('$katalogAplikacji/zdjecia');

  final Directory _katalog;

  /// Szablon adresu kafelków dla MapLibre.
  String get szablon => 'file://${_katalog.path}/{z}/{x}/{y}.jpg';

  File _plik(Kafel k) => File('${_katalog.path}/${k.$1}/${k.$2}/${k.$3}.jpg');

  /// Kafelki, których jeszcze nie ma w telefonie.
  Future<List<Kafel>> brakujace(Set<Kafel> kafle) async => [
    for (final k in kafle)
      if (!await _plik(k).exists()) k,
  ];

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

  /// Pobiera kafelki (po kilka naraz). Najpierw Geoportal; gdy daje biały kafelek (poza Polską,
  /// < 1,5 kB) – ČÚZK (Czechy). Przerywa, gdy [anulowano] zwróci true.
  Stream<PostepZdjec> pobierz(List<Kafel> kafle, {bool Function()? anulowano, int naRaz = 4}) {
    final kontroler = StreamController<PostepZdjec>();
    () async {
      final klient = http.Client();
      var gotowe = 0, bajty = 0, brak = 0;
      var i = 0;
      Future<void> pracownik() async {
        while (i < kafle.length && !(anulowano?.call() ?? false)) {
          final k = kafle[i++];
          final dane = await _pobierzKafel(klient, k);
          if (dane == null) {
            brak++;
          } else {
            final plik = _plik(k);
            await plik.parent.create(recursive: true);
            await plik.writeAsBytes(dane);
            bajty += dane.length;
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
        klient.close();
        await kontroler.close();
      }
    }();
    return kontroler.stream;
  }

  Future<List<int>?> _pobierzKafel(http.Client klient, Kafel k) async {
    for (final zrodlo in zrodlaZdjec) {
      final adres = zrodlo.adres.replaceAll('{z}', '${k.$1}').replaceAll('{x}', '${k.$2}').replaceAll('{y}', '${k.$3}');
      for (var proba = 0; proba < 3; proba++) {
        try {
          final odp = await klient.get(Uri.parse(adres)).timeout(const Duration(seconds: 30));
          if (odp.statusCode == 200 && odp.bodyBytes.length > 1500) return odp.bodyBytes;
          break; // 404, biały kafelek: następne źródło
        } on Object {
          // brak sieci albo przerwane połączenie: jeszcze raz
          await Future<void>.delayed(Duration(seconds: 1 + proba * 2));
        }
      }
    }
    return null;
  }
}
