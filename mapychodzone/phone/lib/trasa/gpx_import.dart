import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../konto/zapisana_trasa.dart';
import 'plan.dart';
import 'trasa.dart';

/// Wczytywanie trasy z pliku GPX (z bloga, od znajomych, z Garmina, Komoota, Mapy.com, Stravy,
/// Wikiloc…). Geometria zostaje taka jak w pliku: bez przeliczania BRouterem.
///
/// GPX 1.0 i 1.1 różnią się przestrzenią nazw, a niektóre programy dopisują przedrostki
/// (`gpx:trkpt`) albo własne rozszerzenia; patrzymy tylko na lokalne nazwy elementów.

/// Czytelny komunikat o pliku, którego nie da się wczytać.
class BladGpx implements Exception {
  const BladGpx(this.komunikat);
  final String komunikat;

  @override
  String toString() => komunikat;
}

/// Punkt z pliku: współrzędne i wysokość (null, gdy plik jej nie podaje).
typedef PunktPliku = ({double lon, double lat, double? wysokosc});

/// Nazwany punkt z pliku (`wpt`): schronisko, parking, widok…
class PunktGpx {
  const PunktGpx(this.lon, this.lat, this.nazwa);
  final double lon;
  final double lat;
  final String? nazwa;
}

/// Zawartość pliku GPX po odczytaniu.
class PlikGpx {
  const PlikGpx({required this.nazwa, required this.segmenty, required this.punkty, required this.tylkoPunktyTrasy});

  /// Nazwa trasy z pliku (metadata, trk albo rte); null, gdy jej nie ma.
  final String? nazwa;

  /// Kolejne kawałki śladu (`trkseg`) albo trasy (`rte`), każdy co najmniej z jednym punktem.
  final List<List<PunktPliku>> segmenty;

  /// Punkty `wpt`.
  final List<PunktGpx> punkty;

  /// Plik ma tylko trasę `rte` (punkty zwrotne), bez śladu `trk`: linia idzie prosto między nimi.
  final bool tylkoPunktyTrasy;

  int get liczbaPunktow => segmenty.fold(0, (a, s) => a + s.length);
}

/// Największy plik, jaki wczytujemy (ślad z całego tygodnia z Garmina ma kilka MB).
const maksRozmiarGpx = 30 * 1024 * 1024;

/// Najwięcej punktów śladu po imporcie: zapis w Firestore ma limit 1 MB na dokument,
/// a ślad zajmuje ok. 12 znaków na punkt.
const maksPunktowImportu = 20000;

/// Bajty pliku → tekst. Zwykle UTF-8 (z BOM albo bez); gdy plik nie jest poprawnym UTF-8,
/// to najpewniej Windows-1250/ISO-8859-x ze starego programu: wtedy Latin-1, żeby chociaż
/// współrzędne się wczytały.
String tekstPliku(Uint8List bajty) {
  var dane = bajty;
  if (dane.length >= 3 && dane[0] == 0xEF && dane[1] == 0xBB && dane[2] == 0xBF) dane = Uint8List.sublistView(dane, 3);
  try {
    return utf8.decode(dane);
  } on FormatException {
    return latin1.decode(dane);
  }
}

/// Czyta plik GPX. Rzuca [BladGpx] z komunikatem dla użytkownika.
PlikGpx czytajGpxBajty(Uint8List bajty) {
  if (bajty.isEmpty) throw const BladGpx('Plik jest pusty.');
  if (bajty.length > maksRozmiarGpx) {
    throw BladGpx('Plik jest za duży (${(bajty.length / 1024 / 1024).toStringAsFixed(0)} MB). Największy to 30 MB.');
  }
  // plik ZIP (np. KMZ albo spakowany GPX)
  if (bajty.length > 4 && bajty[0] == 0x50 && bajty[1] == 0x4B) {
    throw const BladGpx('To plik spakowany (ZIP/KMZ), a nie GPX. Rozpakuj go i wczytaj plik .gpx.');
  }
  return czytajGpx(tekstPliku(bajty));
}

/// Czyta tekst pliku GPX. Rzuca [BladGpx] z komunikatem dla użytkownika.
PlikGpx czytajGpx(String tekst) {
  final XmlDocument dok;
  try {
    dok = XmlDocument.parse(tekst.startsWith('﻿') ? tekst.substring(1) : tekst);
  } on XmlParserException catch (e) {
    throw BladGpx('To nie jest poprawny plik GPX: błąd w wierszu ${e.line} (${e.message}). Plik może być uszkodzony albo niepełny.');
  } on XmlException catch (e) {
    throw BladGpx('To nie jest poprawny plik GPX (${e.message}).');
  }
  final korzen = dok.rootElement;
  switch (korzen.localName.toLowerCase()) {
    case 'gpx':
      break;
    case 'kml':
      throw const BladGpx('To plik KML (Google Earth), a nie GPX. Zapisz trasę jako GPX i wczytaj ją jeszcze raz.');
    case 'trainingcenterdatabase':
      throw const BladGpx('To plik TCX (Garmin), a nie GPX. Wyeksportuj trasę jako GPX.');
    default:
      throw BladGpx('To nie jest plik GPX (główny element to <${korzen.localName}>).');
  }

  final segmenty = <List<PunktPliku>>[];
  String? nazwaSladu, nazwaTrasy;
  for (final trk in _dzieci(korzen, 'trk')) {
    nazwaSladu ??= _tekst(trk, 'name');
    for (final seg in _dzieci(trk, 'trkseg')) {
      final punkty = [for (final p in _dzieci(seg, 'trkpt')) ?_punkt(p)];
      if (punkty.isNotEmpty) segmenty.add(punkty);
    }
  }
  // trasa `rte` tylko wtedy, gdy nie ma śladu (plik z obiema to zwykle ten sam przebieg dwa razy)
  final zRte = segmenty.isEmpty;
  for (final rte in _dzieci(korzen, 'rte')) {
    nazwaTrasy ??= _tekst(rte, 'name');
    if (!zRte) continue;
    final punkty = [for (final p in _dzieci(rte, 'rtept')) ?_punkt(p)];
    if (punkty.isNotEmpty) segmenty.add(punkty);
  }
  final wpt = [
    for (final w in _dzieci(korzen, 'wpt'))
      if (_punkt(w) case final p?) PunktGpx(p.lon, p.lat, _tekst(w, 'name') ?? _tekst(w, 'desc')),
  ];

  final metadane = _dzieci(korzen, 'metadata').firstOrNull;
  // GPX 1.0 ma <name> bezpośrednio w <gpx>
  final nazwa = ((metadane == null ? null : _tekst(metadane, 'name')) ?? _tekst(korzen, 'name') ?? nazwaSladu ?? nazwaTrasy)
      // Wikiloc dopisuje swoją nazwę przed nazwą trasy
      ?.replaceFirst(RegExp(r'^Wikiloc\s*-\s*'), '');

  final liczba = segmenty.fold(0, (a, s) => a + s.length);
  if (liczba < 2) {
    if (wpt.isNotEmpty) {
      throw BladGpx(
        'W pliku są tylko pojedyncze punkty (${wpt.length}), bez śladu trasy. '
        'Wczytać można plik ze śladem (trk) albo trasą (rte).',
      );
    }
    throw const BladGpx('W pliku nie ma śladu ani trasy do pokazania.');
  }
  return PlikGpx(
    nazwa: nazwa,
    segmenty: _bezZerowychWysokosci(segmenty),
    punkty: wpt,
    tylkoPunktyTrasy: zRte,
  );
}

Iterable<XmlElement> _dzieci(XmlElement e, String nazwa) =>
    e.childElements.where((c) => c.localName.toLowerCase() == nazwa);

String? _tekst(XmlElement e, String nazwa) {
  final t = _dzieci(e, nazwa).firstOrNull?.innerText.trim().replaceAll(RegExp(r'\s+'), ' ');
  return t == null || t.isEmpty ? null : t;
}

double? _liczba(String? s) {
  if (s == null) return null;
  // zdarzają się przecinki dziesiętne i jednostki („512.4 m”)
  final t = s.trim().replaceAll(',', '.').replaceAll(RegExp(r'[^0-9eE.+\-]'), '');
  return double.tryParse(t);
}

PunktPliku? _punkt(XmlElement e) {
  final lat = _liczba(e.getAttribute('lat'));
  final lon = _liczba(e.getAttribute('lon'));
  if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) return null;
  if (lat.abs() > 90 || lon.abs() > 180 || (lat == 0 && lon == 0)) return null;
  final h = _liczba(_tekst(e, 'ele'));
  // -32768 i podobne: „brak danych” w niektórych urządzeniach
  final wysokosc = h == null || !h.isFinite || h < -500 || h > 9000 ? null : h;
  return (lon: lon, lat: lat, wysokosc: wysokosc);
}

/// Część programów zapisuje `<ele>0</ele>` zamiast pominąć wysokość: same zera to brak wysokości.
List<List<PunktPliku>> _bezZerowychWysokosci(List<List<PunktPliku>> segmenty) {
  final same0 = segmenty.every((s) => s.every((p) => p.wysokosc == null || p.wysokosc == 0));
  if (!same0) return segmenty;
  return [
    for (final s in segmenty) [for (final p in s) (lon: p.lon, lat: p.lat, wysokosc: null)],
  ];
}

/// Ślad z pliku jako [Trasa]: segmenty po kolei (przerwa między nimi to prosty odcinek),
/// bez powtórzonych punktów, najwyżej [maks] punktów.
///
/// Wysokości: gdy ma je większość punktów, brakujące uzupełnia się z sąsiednich;
/// gdy ma je mniej niż 80 % punktów, trasa nie ma wysokości wcale (pokaże je model terenu,
/// [uzupelnijWysokosci]), bo mieszanie dwóch źródeł daje skoki na profilu.
Trasa trasaZPliku(PlikGpx plik, {int maks = maksPunktowImportu}) {
  final surowe = [for (final s in plik.segmenty) ...s];
  final zWysokoscia = surowe.where((p) => p.wysokosc != null).length;
  final wysokosci = zWysokoscia >= surowe.length * 0.8 ? _uzupelnione(surowe) : List<double?>.filled(surowe.length, null);

  // długość śladu, żeby przy bardzo gęstym zapisie (co sekundę) wybrać odstęp punktów
  var dlugosc = 0.0;
  for (var i = 1; i < surowe.length; i++) {
    dlugosc += odlegloscM(surowe[i - 1].lat, surowe[i - 1].lon, surowe[i].lat, surowe[i].lon);
  }
  final minOdstep = surowe.length > maks ? dlugosc / maks : 0.5;

  final punkty = <PunktTrasy>[];
  var suma = 0.0;
  for (var i = 0; i < surowe.length; i++) {
    final p = surowe[i];
    if (punkty.isNotEmpty) {
      final d = odlegloscM(punkty.last.lat, punkty.last.lon, p.lat, p.lon);
      // ostatni punkt zostaje zawsze (koniec trasy)
      if (d < minOdstep && i != surowe.length - 1) continue;
      if (d < 0.01) continue;
      suma += d;
    }
    punkty.add(PunktTrasy(p.lon, p.lat, wysokosci[i], suma));
  }
  return Trasa(punkty);
}

/// Wysokości z brakami wypełnionymi liniowo między znanymi (na końcach: najbliższa znana).
List<double?> _uzupelnione(List<PunktPliku> p) {
  final w = [for (final q in p) q.wysokosc];
  final znane = [for (var i = 0; i < w.length; i++) if (w[i] != null) i];
  if (znane.isEmpty) return w;
  for (var i = 0; i < znane.first; i++) {
    w[i] = w[znane.first];
  }
  for (var i = znane.last + 1; i < w.length; i++) {
    w[i] = w[znane.last];
  }
  for (var k = 0; k + 1 < znane.length; k++) {
    final a = znane[k], b = znane[k + 1];
    for (var i = a + 1; i < b; i++) {
      w[i] = w[a]! + (w[b]! - w[a]!) * (i - a) / (b - a);
    }
  }
  return w;
}

/// Trasa z [trasa] z wysokościami z modelu terenu ([wysokosc] zwraca null poza danymi),
/// gdy plik ich nie miał. Gdy model nie zna żadnej wysokości, zwraca [trasa] bez zmian.
Future<Trasa> uzupelnijWysokosci(Trasa trasa, Future<double?> Function(double lon, double lat) wysokosc) async {
  if (trasa.punkty.any((p) => p.wysokosc != null)) return trasa;
  final h = <double?>[for (final p in trasa.punkty) await wysokosc(p.lon, p.lat)];
  if (h.every((e) => e == null)) return trasa;
  // pojedyncze punkty poza modelem (np. kawałek za granicą regionu): z sąsiednich
  final pelne = _uzupelnione([for (final (i, p) in trasa.punkty.indexed) (lon: p.lon, lat: p.lat, wysokosc: h[i])]);
  return Trasa([
    for (final (i, p) in trasa.punkty.indexed) PunktTrasy(p.lon, p.lat, pelne[i], p.odStartu),
  ]);
}

/// Trasa z pliku przygotowana do pokazania na mapie i zapisania w „Moich trasach”.
class ImportGpx {
  const ImportGpx({required this.trasa, required this.punktyPoza, required this.uwagi});

  /// Do zapisania i nawigacji: plan (start, nazwane punkty przy trasie jako przystanki, cel)
  /// i ślad z pliku. Bez id: jeszcze nie zapisana.
  final ZapisanaTrasa trasa;

  /// Punkty `wpt` daleko od trasy (np. parking, sklep): tylko znaczniki na mapie.
  final List<PunktGpx> punktyPoza;

  /// Uwagi do pokazania po wczytaniu (np. plik bez dokładnego śladu).
  final List<String> uwagi;
}

/// Punkt `wpt` bliżej trasy niż tyle metrów to przystanek na trasie (nawigacja go ogłosi).
const odlegloscPrzystanku = 100.0;

/// Najwięcej przystanków z punktów `wpt` (pliki z Wikiloc mają czasem dziesiątki zdjęć).
const maksPrzystankow = 30;

/// Buduje trasę do pokazania z pliku i jego śladu ([tam], np. z wysokościami z modelu terenu).
///
/// Plan: start i cel na końcach śladu, punkty `wpt` przy trasie jako przystanki w kolejności
/// przejścia. Nazwa punktu leżącego przy starcie albo celu trafia do startu albo celu.
ImportGpx importGpx(PlikGpx plik, Trasa tam, {String? nazwaPliku, String region = '', DateTime? teraz}) {
  final slad = tam.punkty;
  final pierwszy = slad.first, ostatni = slad.last;
  String? nazwaStartu, nazwaCelu;
  final przy = <({int indeks, PunktGpx p})>[];
  final poza = <PunktGpx>[];
  for (final w in plik.punkty) {
    final doStartu = odlegloscM(w.lat, w.lon, pierwszy.lat, pierwszy.lon);
    final doCelu = odlegloscM(w.lat, w.lon, ostatni.lat, ostatni.lon);
    // pętla: punkt przy starcie i celu naraz nazywa start (cel też, jeśli jeszcze bez nazwy)
    if (doStartu <= 50 && w.nazwa != null && nazwaStartu == null) {
      nazwaStartu = w.nazwa;
      if (doCelu <= 50) nazwaCelu ??= w.nazwa;
      continue;
    }
    if (doCelu <= 50 && w.nazwa != null && nazwaCelu == null) {
      nazwaCelu = w.nazwa;
      continue;
    }
    if (doStartu <= 50 || doCelu <= 50) continue;
    // pierwsze przejście obok punktu, jak w indeksyNaTrasie (trasa tam i z powrotem)
    final odl = [for (final q in slad) odlegloscM(q.lat, q.lon, w.lat, w.lon)];
    final min = odl.reduce((a, b) => a < b ? a : b);
    if (min > odlegloscPrzystanku || przy.length >= maksPrzystankow) {
      poza.add(w);
      continue;
    }
    przy.add((indeks: odl.indexWhere((d) => d <= min + 15), p: w));
  }
  przy.sort((a, b) => a.indeks.compareTo(b.indeks));

  final plan = PlanTrasy([
    PunktPlanu(pierwszy.lon, pierwszy.lat, RodzajPunktu.start, nazwa: _bezPrefiksu(nazwaStartu)),
    for (final q in przy) PunktPlanu(q.p.lon, q.p.lat, RodzajPunktu.przystanek, nazwa: _bezPrefiksu(q.p.nazwa)),
    PunktPlanu(ostatni.lon, ostatni.lat, RodzajPunktu.cel, nazwa: _bezPrefiksu(nazwaCelu)),
  ]);

  final uwagi = <String>[
    if (plik.tylkoPunktyTrasy && tam.punkty.length < 200 && tam.dlugosc / tam.punkty.length > 300)
      'Plik ma tylko punkty zwrotne trasy, bez dokładnego śladu: linia biegnie prosto między nimi.',
    if (plik.segmenty.length > 1) 'Ślad w pliku ma ${plik.segmenty.length} części; przerwy łączy prosty odcinek.',
    if (!tam.punkty.any((p) => p.wysokosc != null)) 'Plik nie ma wysokości, a model terenu nie obejmuje tej trasy: brak profilu.',
  ];

  final nazwa = plik.nazwa ?? _nazwaZPliku(nazwaPliku) ?? proponowanaNazwa(plan, teraz ?? DateTime.now());
  return ImportGpx(
    trasa: ZapisanaTrasa(
      nazwa: nazwa,
      region: region,
      plan: plan,
      tryb: TrybTrasy.szlakami,
      powrot: false,
      unikajStromych: false,
      tam: tam,
    ),
    punktyPoza: poza,
    uwagi: uwagi,
  );
}

/// Nasz własny eksport podpisuje punkty „Start: …”, „Cel: …”, „Przystanek 2: …”.
String? _bezPrefiksu(String? n) {
  if (n == null) return null;
  final m = RegExp(r'^(Start|Cel|Przystanek \d+):\s*(.+)$').firstMatch(n);
  if (m != null) return m.group(2);
  return RegExp(r'^(Start|Cel|Punkt|Przystanek \d+)$').hasMatch(n) ? null : n;
}

/// „rabka-turbacz.gpx” → „rabka turbacz”.
String? _nazwaZPliku(String? plik) {
  if (plik == null) return null;
  final n = plik.replaceAll(RegExp(r'\.gpx$', caseSensitive: false), '').replaceAll(RegExp(r'[_\-]+'), ' ').trim();
  return n.isEmpty ? null : n;
}

/// Punkty `wpt` jako GeoJSON do warstwy znaczników.
Map<String, dynamic> geojsonPunktowGpx(List<PunktGpx> punkty) => {
  'type': 'FeatureCollection',
  'features': [
    for (final p in punkty)
      {
        'type': 'Feature',
        'properties': <String, dynamic>{'n': p.nazwa ?? ''},
        'geometry': {
          'type': 'Point',
          'coordinates': [p.lon, p.lat],
        },
      },
  ],
};
