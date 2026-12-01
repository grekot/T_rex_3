import 'dart:io';
import 'dart:typed_data';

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
  SerwerKafli._(this._serwer, this._dane);

  final HttpServer _serwer;
  final Magazyn _dane;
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
    final serwer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final nowy = _jedyny = SerwerKafli._(serwer, dane);
    serwer.listen(nowy._obsluz);
    return nowy;
  }

  /// Po pobraniu, aktualizacji albo usunięciu regionu: pliki w telefonie mogły się zmienić.
  void zapomnijArchiwa() => _archiwa.clear();

  String szablon(Warstwa w) => 'http://127.0.0.1:${_serwer.port}/${w.name}/{z}/{x}/{y}';

  bool get _siecDostepna => DateTime.now().isAfter(_bezSieciDo);

  Future<void> _obsluz(HttpRequest zadanie) async {
    final odp = zadanie.response;
    try {
      final c = zadanie.uri.pathSegments;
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
    } on Object {
      odp.statusCode = HttpStatus.noContent;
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
  /// Najpierw mapa trasy offline (pas wokół pobranych tras). Z [bladSieci] (pobieranie tego pasa)
  /// brak internetu kończy się wyjątkiem [BrakSieci], a nie pustym kafelkiem.
  Future<Uint8List?> kafelek(Mozaika m, Warstwa w, int z, int x, int y, {bool bladSieci = false}) async {
    if (!bladSieci) {
      if (_dane.trasyOffline.kafelek(w, z, x, y) case final zPasa?) return zPasa.isEmpty ? null : zPasa;
    }
    final siec = bladSieci || _siecDostepna;
    final pliki = m.plikiKafelka(w, z, x, y, online: siec);
    if (w.laczona) {
      final wszystkie = [
        for (final d in await Future.wait(pliki.map((p) => _czytaj(m, p, z, x, y, bladSieci: bladSieci)))) ?d,
      ];
      return wszystkie.isEmpty ? null : polaczKafleMvt(wszystkie);
    }
    if (pliki.isNotEmpty) {
      final pierwszy = await _czytaj(m, pliki.first, z, x, y, bladSieci: bladSieci);
      if (pierwszy != null) return pierwszy;
      final reszta = await Future.wait(pliki.skip(1).map((p) => _czytaj(m, p, z, x, y, bladSieci: bladSieci)));
      if (reszta.nonNulls.firstOrNull case final d?) return d;
    }
    final adres = siec ? m.adresOnline(w, z, x, y) : null;
    return adres == null ? null : _zOnline(w, adres, bladSieci: bladSieci);
  }

  /// Kafelek z serwisu online; null, gdy go tam nie ma albo nie ma sieci.
  Future<Uint8List?> _zOnline(Warstwa w, String adres, {bool bladSieci = false}) async {
    try {
      return await _dane.kafelekOnline(adres, zTokenem: KafleOnline.zTokenem(w));
    } on BrakSieci {
      _bezSieciDo = DateTime.now().add(const Duration(seconds: 20));
      if (bladSieci) rethrow;
      return null;
    }
  }

  /// Kafelek z jednego pliku; null, gdy go tam nie ma albo nie da się przeczytać.
  Future<Uint8List?> _czytaj(Mozaika m, String plik, int z, int x, int y, {bool bladSieci = false}) async {
    try {
      final dane = await _archiwum(plik, lokalny: m.lokalny(plik)).kafelek(z, x, y);
      return dane == null || dane.isEmpty ? null : dane;
    } on BrakSieci {
      _bezSieciDo = DateTime.now().add(const Duration(seconds: 20));
      if (bladSieci) rethrow;
      return null;
    } on Object {
      return null; // uszkodzony albo niepełny plik
    }
  }

  PMTiles _archiwum(String plik, {required bool lokalny}) => _archiwa.putIfAbsent(
    '$plik|${lokalny ? 'telefon' : 'siec'}',
    () => PMTiles(
      lokalny ? (od, dl) => _dane.zakresZTelefonu(plik, od, dl) : (od, dl) => _dane.zakresZSieci(plik, od, dl),
    ),
  );
}
