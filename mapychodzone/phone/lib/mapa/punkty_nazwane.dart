import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../trasa/trasa.dart';
import 'wyszukiwanie.dart';

/// Nazwany obiekt z warstwy punktów paczki (szczyt, schronisko, przełęcz…).
class ObiektNaMapie {
  const ObiektNaMapie(
    this.typ,
    this.nazwa,
    this.lon,
    this.lat,
    this.wysokosc, {
    this.ranga,
    this.oryginalna,
    this.tagi,
  });
  final String typ;
  final String nazwa;

  /// Nazwa w języku miejsca, gdy inna niż [nazwa] (np. „Lysá hora” przy „Łysa Góra”).
  final String? oryginalna;
  final double lon;
  final double lat;
  final int? wysokosc;

  /// Ranga na mapie (1 = najważniejsze, widoczne od małego zoomu), z `narzedzia/punkty.mjs`.
  final int? ranga;

  /// Wybrane tagi OSM schroniska (website, phone, beds, food…), pole `k` punktów regionu, jeśli
  /// dane je mają (karta schroniska: [InfoSchroniska.zTagow] w `o_miejscu.dart`).
  final Map<String, Object?>? tagi;

  /// „Turbacz (1310 m)”
  String get opis => wysokosc == null ? nazwa : '$nazwa ($wysokosc m)';
}

/// Szczyt z warstwy mapy bazowej (Protomaps `pois`, kind=peak) z zapytania o cechy na ekranie:
/// nazwa polska, gdy jest, inaczej pierwsza z dwujęzycznej („Mont Blanc / Monte Bianco”).
/// Null, gdy cecha nie jest nazwanym punktem.
ObiektNaMapie? szczytZMapyBazowej(Map<dynamic, dynamic> cecha) {
  final w = cecha['properties'];
  final g = cecha['geometry'];
  if (w is! Map || g is! Map || g['type'] != 'Point') return null;
  final nazwa = w['name']?.toString().trim();
  final xy = g['coordinates'];
  if (nazwa == null || nazwa.isEmpty || xy is! List || xy.length < 2) return null;
  final pl = w['name:pl']?.toString().trim();
  final pierwsza = nazwa.split(' / ').first.trim();
  final wybrana = pl == null || pl.isEmpty ? pierwsza : pl;
  final wysokosc = switch (w['elevation']) {
    final num n => n.round(),
    final String s => double.tryParse(s.replaceAll(',', '.'))?.round(),
    _ => null,
  };
  return ObiektNaMapie(
    // warstwa szczytów bazy ma dziś tylko szczyty; inne rodzaje na wypadek, gdyby ją poszerzyć
    switch (w['kind']) {
      'saddle' || 'mountain_pass' => 'przelecz',
      'alpine_hut' => 'schronisko',
      'wilderness_hut' => 'chatka',
      _ => 'szczyt',
    },
    wybrana,
    (xy[0] as num).toDouble(),
    (xy[1] as num).toDouble(),
    wysokosc,
    oryginalna: nazwa == wybrana ? null : nazwa,
  );
}

/// Indeks punktów Europy z pliku `punkty-europa.tsv.gz`, z nazwami już przygotowanymi do szukania.
/// Do `compute` (w telefonie w osobnym wątku: setki tysięcy nazw).
PunktyNazwane punktyEuropyZGzip(Uint8List dane) {
  final p = PunktyNazwane.zTsv(utf8.decode(const GZipDecoder().decodeBytes(dane)));
  p._ciag; // liczone tu, w tle, a nie przy pierwszej wpisanej literze
  return p;
}

/// Wyszukiwanie najbliższego nazwanego obiektu, żeby przystanek dostał nazwę z mapy.
class PunktyNazwane {
  PunktyNazwane(this.obiekty);

  final List<ObiektNaMapie> obiekty;

  /// Nazwy obiektów do porównań ([doSzukania]): polska i oryginalna (null, gdy jej nie ma).
  /// Liczone raz; dla indeksu Europy (setki tysięcy nazw) już przy wczytaniu, w tle.
  late final List<(String, String?)> nazwyDoSzukania = [
    for (final o in obiekty) (doSzukania(o.nazwa), o.oryginalna == null ? null : doSzukania(o.oryginalna!)),
  ];

  /// [nazwyDoSzukania] jednym ciągiem bajtów („polska\noryginalna\n” kolejnych obiektów; po
  /// [doSzukania] same litery a–z, cyfry i spacje) i początek każdego obiektu w nim (na końcu długość).
  /// Przejście po bajtach jest kilka razy szybsze niż `contains` na setkach tysięcy krótkich napisów.
  late final (Uint8List, Int32List) _ciag = () {
    final b = BytesBuilder(copy: false);
    final poczatki = Int32List(obiekty.length + 1);
    for (var i = 0; i < obiekty.length; i++) {
      poczatki[i] = b.length;
      final (pl, org) = nazwyDoSzukania[i];
      b
        ..add(pl.codeUnits)
        ..addByte(0x0a);
      if (org != null) {
        b
          ..add(org.codeUnits)
          ..addByte(0x0a);
      }
    }
    poczatki[obiekty.length] = b.length;
    return (b.takeBytes(), poczatki);
  }();

  /// Indeksy obiektów (rosnąco, każdy raz), których nazwa polska albo oryginalna zawiera [slowo]
  /// (już po [doSzukania]).
  Iterable<int> zawierajace(String slowo) sync* {
    if (slowo.isEmpty || slowo.codeUnits.any((c) => c > 0x7f)) {
      for (var i = 0; i < obiekty.length; i++) {
        final (pl, org) = nazwyDoSzukania[i];
        if (pl.contains(slowo) || (org?.contains(slowo) ?? false)) yield i;
      }
      return;
    }
    final (t, poczatki) = _ciag;
    final w = slowo.codeUnits;
    final c0 = w[0], koniec = t.length - w.length;
    var obiekt = 0;
    for (var i = 0; i <= koniec; i++) {
      if (t[i] != c0) continue;
      var j = 1;
      while (j < w.length && t[i + j] == w[j]) {
        j++;
      }
      if (j < w.length) continue;
      while (poczatki[obiekt + 1] <= i) {
        obiekt++;
      }
      yield obiekt;
      i = poczatki[obiekt + 1] - 1; // dalej od następnego obiektu
    }
  }

  static const _typyEuropy = {
    's': 'szczyt',
    'p': 'przelecz',
    'h': 'schronisko',
    'c': 'chatka',
    'w': 'wieza',
    'm': 'miasto',
    't': 'miasteczko',
    'v': 'wies',
    'o': 'przysiolek',
  };

  /// Indeks punktów Europy (`narzedzia/punkty_europa.mjs`): wiersz na obiekt, pola po tabulatorze:
  /// typ (s, p, h, c, w; miejscowości m, t, v, o), nazwa, nazwa oryginalna, wysokość, ranga
  /// (u miejscowości z liczby mieszkańców), lon, lat.
  /// Pola czytane wprost z tekstu, bez dzielenia na wiersze i pola: przy setkach tysięcy wierszy
  /// `LineSplitter` i `split` zajmowały większość czasu wczytywania.
  factory PunktyNazwane.zTsv(String tekst) {
    final obiekty = <ObiektNaMapie>[];
    final pola = List<int>.filled(8, 0); // początki pól i (na końcu) koniec wiersza + 1
    for (var s = 0; s < tekst.length;) {
      var k = tekst.indexOf('\n', s);
      if (k < 0) k = tekst.length;
      final koniec = k > s && tekst.codeUnitAt(k - 1) == 0x0d ? k - 1 : k;
      var p = 0;
      pola[0] = s;
      for (var i = s; i < koniec && p < 7; i++) {
        if (tekst.codeUnitAt(i) == 0x09) pola[++p] = i + 1;
      }
      final wiersz = s;
      s = k + 1;
      if (p < 6) continue;
      if (p == 6) pola[7] = koniec + 1;
      final typ = pola[1] - pola[0] == 2 ? _typyEuropy[tekst[wiersz]] : null;
      final lon = _liczba(tekst, pola[5], pola[6] - 1), lat = _liczba(tekst, pola[6], pola[7] - 1);
      if (typ == null || pola[2] - pola[1] < 2 || lon == null || lat == null) continue;
      obiekty.add(
        ObiektNaMapie(
          typ,
          tekst.substring(pola[1], pola[2] - 1),
          lon,
          lat,
          _liczba(tekst, pola[3], pola[4] - 1)?.round(),
          ranga: _liczba(tekst, pola[4], pola[5] - 1)?.round(),
          oryginalna: pola[3] - pola[2] < 2 ? null : tekst.substring(pola[2], pola[3] - 1),
        ),
      );
    }
    return PunktyNazwane(obiekty);
  }

  /// Liczba („-12.3456”, „1310”) z tekstu od [od] do [doo] bez wycinania; null, gdy pusta albo zła.
  static double? _liczba(String t, int od, int doo) {
    if (od >= doo) return null;
    var i = od;
    final ujemna = t.codeUnitAt(i) == 0x2d;
    if (ujemna) i++;
    var w = 0, mianownik = 1, cyfr = 0;
    var ulamek = false;
    for (; i < doo; i++) {
      final c = t.codeUnitAt(i);
      if (c == 0x2e && !ulamek) {
        ulamek = true;
        continue;
      }
      if (c < 0x30 || c > 0x39) return double.tryParse(t.substring(od, doo));
      w = w * 10 + c - 0x30;
      if (ulamek) mianownik *= 10;
      cyfr++;
    }
    if (cyfr == 0 || cyfr > 15) return cyfr == 0 ? null : double.tryParse(t.substring(od, doo));
    return (ujemna ? -w : w) / mianownik;
  }

  /// GeoJSON z `narzedzia/punkty.mjs` (właściwości t, n, o, e, r).
  /// Parkingi bez nazwy (w OSM prawie wszystkie) też, jako „Parking”: mają kartę po dotknięciu
  /// (opłata, dojazd), a punkt trasy postawiony przy nich dostaje tę nazwę. Pole `p` (płatny)
  /// trafia do tagów jako `fee=yes`, gdy punkt nie ma pola `k`.
  factory PunktyNazwane.zGeojson(String tekst) {
    final cechy = (jsonDecode(tekst) as Map<String, dynamic>)['features'] as List;
    return PunktyNazwane([
      for (final c in cechy.cast<Map<String, dynamic>>())
        if (c['properties'] as Map case final w when w['n'] != null || w['t'] == 'parking')
          ObiektNaMapie(
            w['t'] as String,
            (w['n'] as String?) ?? nazwaParkinguBezNazwy,
            (((c['geometry'] as Map)['coordinates'] as List)[0] as num).toDouble(),
            (((c['geometry'] as Map)['coordinates'] as List)[1] as num).toDouble(),
            (w['e'] as num?)?.toInt(),
            ranga: (w['r'] as num?)?.toInt(),
            oryginalna: w['o'] as String?,
            tagi: (w['k'] as Map?)?.cast<String, Object?>() ?? (w['p'] == 1 ? const {'fee': 'yes'} : null),
          ),
    ]);
  }

  /// Nazwa parkingu, który w OSM nazwy nie ma.
  static const nazwaParkinguBezNazwy = 'Parking';

  /// Promień przyciągania kliknięcia do nazwanego obiektu (m): ok. [piksele] na ekranie przy
  /// powiększeniu [zoom] (MapLibre, kafelki 512 px), najwyżej [maks]. Z bliska (zdjęcia, z17)
  /// to kilkanaście metrów, więc punkt staje tam, gdzie kliknięto, a nie na szczycie obok.
  static double promienPrzyciagania(double lat, double zoom, {double piksele = 36, double maks = 150}) {
    final mNaPiksel = 78271.517 * math.cos(lat * math.pi / 180) / math.pow(2, zoom);
    return math.min(maks, piksele * mNaPiksel);
  }

  /// Najbliższy obiekt w promieniu [promienM] (szczyty, schroniska i przełęcze mają pierwszeństwo
  /// przed wiatami czy źródłami w tej samej odległości ±30 m).
  ///
  /// [zajete]: miejsca (lon, lat), w których stoją już punkty trasy; obiektu pod takim punktem
  /// nie bierzemy, żeby nowy punkt nie wskoczył na istniejący (np. „przez” na cel obok).
  ObiektNaMapie? najblizszy(double lon, double lat, {double promienM = 150, List<(double, double)> zajete = const []}) {
    ObiektNaMapie? wynik;
    var najlepiej = double.infinity;
    for (final o in obiekty) {
      final d = odlegloscM(lat, lon, o.lat, o.lon);
      if (d > promienM) continue;
      if (zajete.any((z) => odlegloscM(z.$2, z.$1, o.lat, o.lon) < 2)) continue;
      final kara = const {'szczyt', 'schronisko', 'przelecz', 'chatka'}.contains(o.typ) ? 0 : 30;
      if (d + kara < najlepiej) {
        najlepiej = d + kara;
        wynik = o;
      }
    }
    return wynik;
  }
}
