import 'dart:io';

import 'package:flutter/foundation.dart';

import '../mapa/mvt.dart';
import '../teren/pmtiles.dart';
import 'magazyn.dart';
import 'mozaika.dart';

/// Serwer kafelków mapy w telefonie (tylko 127.0.0.1): jedna mozaika ze wszystkich regionów.
///
/// MapLibre Native umie czytać pojedynczy plik PMTiles, ale nie kilka naraz jako jedno źródło,
/// a mapa ma działać płynnie na wszystkich regionach – pobranych (pliki w telefonie) i pozostałych
/// (z serwera, kawałkami przez nagłówek Range). Dlatego styl wskazuje adresy
/// `http://127.0.0.1:<port>/<warstwa>/{z}/{x}/{y}`, a serwer wybiera region ([Mozaika.plikiKafelka])
/// i czyta kafelek z pliku albo z sieci. Szlaki z kilku regionów łączy w jeden kafelek.
class SerwerKafli {
  SerwerKafli._(this._serwer, this._dane, this._przerwaPoBledzie);

  final HttpServer _serwer;
  final Magazyn _dane;

  /// Jak długo po błędzie sieci nie próbujemy serwera.
  final Duration _przerwaPoBledzie;
  Mozaika? mozaika;

  /// Archiwa PMTiles według pliku i miejsca (telefon / sieć: po pobraniu regionu ten sam plik
  /// czytamy już z telefonu, a katalogi archiwum z sieci mogłyby nie pasować do nowszej wersji).
  final Map<String, PMTiles> _archiwa = {};

  /// Po błędzie sieci przez chwilę nie próbujemy serwera (bez internetu każdy kafelek czekałby).
  DateTime _bezSieciDo = DateTime(2000);

  static SerwerKafli? _jedyny;

  /// Serwer na czas działania aplikacji (jeden, uruchamiany przy pierwszej mapie).
  static Future<SerwerKafli> uruchom(Magazyn dane) async {
    final s = _jedyny;
    if (s != null) return s;
    return _jedyny = await osobny(dane);
  }

  /// Osobny serwer (testy: własny magazyn i krótsza przerwa po błędzie sieci); [zamknij] po użyciu.
  @visibleForTesting
  static Future<SerwerKafli> osobny(Magazyn dane, {Duration przerwaPoBledzie = const Duration(seconds: 20)}) async {
    final serwer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final nowy = SerwerKafli._(serwer, dane, przerwaPoBledzie);
    serwer.listen(nowy._obsluz);
    return nowy;
  }

  @visibleForTesting
  Future<void> zamknij() => _serwer.close(force: true);

  /// Po pobraniu, aktualizacji albo usunięciu regionu: pliki w telefonie mogły się zmienić.
  void zapomnijArchiwa() => _archiwa.clear();

  String szablon(Warstwa w) => 'http://127.0.0.1:${_serwer.port}/${w.name}/{z}/{x}/{y}';

  bool get _siecDostepna => DateTime.now().isAfter(_bezSieciDo);

  Future<void> _obsluz(HttpRequest zadanie) async {
    final odp = zadanie.response;
    try {
      final c = zadanie.uri.pathSegments;
      if (c.length == 3 && c[0] == 'glify') return await _glify(odp, c[1], c[2]);
      final w = c.length == 4 ? Warstwa.values.where((w) => w.name == c[0]).firstOrNull : null;
      final (z, x, y) = (
        int.tryParse(c.elementAtOrNull(1) ?? ''),
        int.tryParse(c.elementAtOrNull(2) ?? ''),
        int.tryParse(c.elementAtOrNull(3) ?? ''),
      );
      final m = mozaika;
      if (w == null || z == null || x == null || y == null || m == null) {
        odp.statusCode = HttpStatus.notFound;
      } else {
        final dane = await kafelek(m, w, z, x, y);
        if (dane == null) {
          odp.statusCode = HttpStatus.noContent;
        } else {
          odp.headers.contentType = w.png ? ContentType('image', 'png') : ContentType('application', 'x-protobuf');
          odp.add(dane);
        }
      }
    } on KafelekChwilowoNiedostepny {
      // MapLibre po 5xx ponawia (po 1, 2, 4… s), a 204 zapamiętuje jako pusty kafelek na stałe
      odp.statusCode = HttpStatus.serviceUnavailable;
    } on Object {
      odp.statusCode = HttpStatus.noContent;
    }
    await odp.close();
  }

  /// Adres glifów do stylu (`{GLIFY}/{fontstack}/{range}.pbf`).
  String get adresGlifow => 'http://127.0.0.1:${_serwer.port}/glify';

  /// Glify z katalogu zasobów; zakresu, którego nie ma, pusta odpowiedź (204).
  ///
  /// MapLibre Native przez `file://` brak pliku glifów traktuje jako błąd, a wtedy kafelek z choćby
  /// jedną nazwą w tym zakresie (np. cyrylica przy granicy z Ukrainą, łemkowskie nazwy w Beskidzie
  /// Niskim) czeka na glify w nieskończoność i się nie rysuje. Pusta odpowiedź to „nie ma tych znaków”:
  /// napis bez nich, ale reszta kafelka jest.
  Future<void> _glify(HttpResponse odp, String fonty, String zakres) async {
    final plik = RegExp(r'^\d+-\d+\.pbf$').hasMatch(zakres)
        ? fonty
              .split(',')
              .map((f) => f.trim())
              .where((f) => f.isNotEmpty && !f.contains('/') && !f.contains('\\') && !f.startsWith('.'))
              .map((f) => File('${_dane.glify}/$f/$zakres'))
              .where((f) => f.existsSync())
              .firstOrNull
        : null;
    if (plik == null) {
      odp.statusCode = HttpStatus.noContent;
    } else {
      odp.headers.contentType = ContentType('application', 'x-protobuf');
      odp.add(await plik.readAsBytes());
    }
    await odp.close();
  }

  /// Kafelek warstwy z regionów (rozpakowany), a gdy żaden go nie ma – z sieci ([Mozaika.online]);
  /// null, gdy nigdzie go nie ma.
  ///
  /// Z sieci każdy plik to 2–3 zapytania (katalogi archiwum, kafelek), więc regiony czytamy naraz,
  /// nie po kolei: szlaki ze wszystkich, inne warstwy najpierw z pierwszego (zwykle ma kafelek),
  /// a dopiero gdy go nie ma – z pozostałych równocześnie.
  ///
  /// Gdy kafelka nie ma, bo nie dało się go teraz przeczytać z sieci (błąd, przerwa po błędzie),
  /// rzuca [KafelekChwilowoNiedostepny]: pusty kafelek MapLibre pamiętałby, dopóki go nie wyrzuci
  /// z pamięci (dawniej po jednym błędzie sieci przez 20 s znikały całe kawałki mapy).
  ///
  /// Najpierw mapa trasy offline (pas wokół pobranych tras). Z [bladSieci] (pobieranie tego pasa)
  /// brak internetu kończy się wyjątkiem [BrakSieci], a nie pustym kafelkiem.
  Future<Uint8List?> kafelek(Mozaika m, Warstwa w, int z, int x, int y, {bool bladSieci = false}) async {
    if (!bladSieci) {
      if (_dane.trasyOffline.kafelek(w, z, x, y) case final zPasa?) return zPasa.isEmpty ? null : zPasa;
    }
    final siec = bladSieci || _siecDostepna;
    final pliki = m.plikiKafelka(w, z, x, y, online: siec);
    final proba = _Proba();
    // bez sieci (przerwa po błędzie) pomijamy pliki z serwera i serwisy online: brak kafelka nie jest pewny
    // (z siecią szlaki bywają z innego pliku: Europy zamiast pobranych regionów)
    if (!siec && (m.plikiKafelka(w, z, x, y).any((p) => !pliki.contains(p)) || m.adresOnline(w, z, x, y) != null)) {
      proba.blad = true;
    }
    if (w.laczona) {
      final wszystkie = [
        for (final d in await Future.wait(pliki.map((p) => _czytaj(m, p, z, x, y, proba, bladSieci: bladSieci)))) ?d,
      ];
      if (wszystkie.isNotEmpty) return polaczKafleMvt(wszystkie);
    } else if (pliki.isNotEmpty) {
      final pierwszy = await _czytaj(m, pliki.first, z, x, y, proba, bladSieci: bladSieci);
      if (pierwszy != null) return pierwszy;
      final reszta = await Future.wait(pliki.skip(1).map((p) => _czytaj(m, p, z, x, y, proba, bladSieci: bladSieci)));
      if (reszta.nonNulls.firstOrNull case final d?) return d;
    }
    final adres = siec && !w.laczona ? m.adresOnline(w, z, x, y) : null;
    final dane = adres == null ? null : await _zOnline(w, adres, proba, bladSieci: bladSieci);
    if (dane == null && proba.blad) throw const KafelekChwilowoNiedostepny();
    return dane;
  }

  /// Kafelek z serwisu online; null, gdy go tam nie ma, nie ma sieci albo logowania.
  Future<Uint8List?> _zOnline(Warstwa w, String adres, _Proba proba, {bool bladSieci = false}) async {
    try {
      return await _dane.kafelekOnline(adres, zTokenem: KafleOnline.zTokenem(w));
    } on BrakLogowania {
      if (bladSieci) rethrow;
      return null;
    } on BrakSieci {
      _bezSieciDo = DateTime.now().add(_przerwaPoBledzie);
      if (bladSieci) rethrow;
      proba.blad = true;
      return null;
    }
  }

  /// Kafelek z jednego pliku; null, gdy go tam nie ma albo nie da się przeczytać (błąd sieci
  /// zaznacza w [proba]; uszkodzony plik w telefonie to po prostu brak kafelka).
  Future<Uint8List?> _czytaj(Mozaika m, String plik, int z, int x, int y, _Proba proba, {bool bladSieci = false}) async {
    final lokalny = m.lokalny(plik);
    try {
      final dane = await _archiwum(plik, lokalny: lokalny).kafelek(z, x, y);
      return dane == null || dane.isEmpty ? null : dane;
    } on BrakLogowania {
      if (bladSieci) rethrow;
      return null;
    } on BrakSieci {
      _bezSieciDo = DateTime.now().add(_przerwaPoBledzie);
      if (bladSieci) rethrow;
      proba.blad = true;
      return null;
    } on Object {
      // z serwera (np. chwilowy błąd Workera) spróbujemy później; plik w telefonie jest uszkodzony
      if (!lokalny) proba.blad = true;
      return null;
    }
  }

  PMTiles _archiwum(String plik, {required bool lokalny}) => _archiwa.putIfAbsent(
    '$plik|${lokalny ? 'telefon' : 'siec'}',
    () => PMTiles(
      lokalny ? (od, dl) => _dane.zakresZTelefonu(plik, od, dl) : (od, dl) => _dane.zakresZSieci(plik, od, dl),
    ),
  );
}

/// Czy przy czytaniu kafelka coś się nie udało z powodu sieci (wtedy brak kafelka nie jest pewny).
class _Proba {
  bool blad = false;
}

/// Kafelka nie dało się teraz przeczytać (sieć); serwer odpowiada 503, żeby MapLibre spróbował
/// ponownie, a pobieranie mapy wzdłuż trasy zostawia go na później.
class KafelekChwilowoNiedostepny implements Exception {
  const KafelekChwilowoNiedostepny();
  @override
  String toString() => 'Kafelek chwilowo niedostępny (sieć)';
}
