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
      final (z, x, y) = (int.tryParse(c.elementAtOrNull(1) ?? ''), int.tryParse(c.elementAtOrNull(2) ?? ''),
          int.tryParse(c.elementAtOrNull(3) ?? ''));
      final m = mozaika;
      if (w == null || z == null || x == null || y == null || m == null) {
        odp.statusCode = HttpStatus.notFound;
      } else {
        final dane = await kafelek(m, w, z, x, y);
        if (dane == null) {
          odp.statusCode = HttpStatus.noContent;
        } else {
          odp.headers.contentType = w == Warstwa.teren ? ContentType('image', 'png') : ContentType('application', 'x-protobuf');
          odp.add(dane);
        }
      }
    } on Object {
      odp.statusCode = HttpStatus.noContent;
    }
    await odp.close();
  }

  /// Kafelek warstwy z regionów (rozpakowany); null, gdy żaden region go nie ma.
  Future<Uint8List?> kafelek(Mozaika m, Warstwa w, int z, int x, int y) async {
    final pliki = m.plikiKafelka(w, z, x, y, online: _siecDostepna);
    final znalezione = <Uint8List>[];
    for (final plik in pliki) {
      final Uint8List? dane;
      try {
        dane = await _archiwum(plik, lokalny: m.lokalny(plik)).kafelek(z, x, y);
      } on BrakSieci {
        _bezSieciDo = DateTime.now().add(const Duration(seconds: 20));
        continue;
      } on Object {
        continue; // uszkodzony albo niepełny plik: próbujemy następnego regionu
      }
      if (dane == null || dane.isEmpty) continue;
      if (!w.laczona) return dane;
      znalezione.add(dane);
    }
    if (znalezione.isEmpty) return null;
    return polaczKafleMvt(znalezione);
  }

  PMTiles _archiwum(String plik, {required bool lokalny}) => _archiwa.putIfAbsent(
    '$plik|${lokalny ? 'telefon' : 'siec'}',
    () => PMTiles(
      lokalny ? (od, dl) => _dane.zakresZTelefonu(plik, od, dl) : (od, dl) => _dane.zakresZSieci(plik, od, dl),
    ),
  );
}
