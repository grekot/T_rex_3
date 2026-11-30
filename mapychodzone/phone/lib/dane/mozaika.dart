import 'dart:convert';
import 'dart:math';

import 'katalog.dart';

/// Warstwy kafelkowe mapy. Każda jest jedną mozaiką ze wszystkich regionów: kafelek bierzemy
/// z regionu, który go obejmuje (najpierw pobranego do telefonu, potem z serwera).
enum Warstwa {
  /// Mapa bazowa (Protomaps), źródło `protomaps` w stylu.
  mapa('protomaps', 0, 15),

  /// Szlaki (kafelki z8–14); na granicy regionów kafelki są łączone ([polaczKafleMvt]).
  szlaki('szlaki', 8, 14),
  poziomice('poziomice', 11, 12),

  /// Model terenu (PNG terrarium) do cieniowania.
  teren('teren', 8, 12);

  const Warstwa(this.zrodlo, this.minZoom, this.maxZoom);

  /// Id źródła w styl.json.
  final String zrodlo;
  final int minZoom, maxZoom;

  bool get laczona => this == szlaki;

  PlikPaczki? plik(RegionPaczki r) => switch (this) {
    mapa => r.mapa,
    // region pobrany przed 29.11.2026 ma szlaki w GeoJSON: tych nie da się czytać kafelkami
    szlaki => r.szlaki.plik.endsWith('.pmtiles') ? r.szlaki : null,
    poziomice => r.poziomice,
    teren => r.teren,
  };
}

/// Regiony katalogu jako jedna mapa: który region daje kafelek, punkty, model terenu.
class Mozaika {
  Mozaika(this.katalog, {required this.lokalny});

  final Katalog katalog;

  /// Czy plik paczki leży w telefonie (w przeglądarce zawsze false).
  final bool Function(String plik) lokalny;

  List<RegionPaczki> get regiony => katalog.regiony;

  bool regionLokalny(RegionPaczki r) => lokalny(r.mapa.plik);

  /// Prostokąt obejmujący wszystkie regiony [w, s, e, n].
  List<double> get granice {
    var w = 180.0, s = 90.0, e = -180.0, n = -90.0;
    for (final r in regiony) {
      w = min(w, r.bbox[0]);
      s = min(s, r.bbox[1]);
      e = max(e, r.bbox[2]);
      n = max(n, r.bbox[3]);
    }
    return [w, s, e, n];
  }

  /// Region w punkcie: najpierw pobrany, potem pierwszy z katalogu; null poza wszystkimi regionami.
  RegionPaczki? regionW(double lon, double lat) {
    RegionPaczki? online;
    for (final r in regiony) {
      if (!r.zawiera(lon, lat)) continue;
      if (regionLokalny(r)) return r;
      online ??= r;
    }
    return online;
  }

  /// Regiony nachodzące na prostokąt [w, s, e, n].
  List<RegionPaczki> regionyW(List<double> bbox) => [
    for (final r in regiony)
      if (_nachodzi(r.bbox, bbox)) r,
  ];

  /// Pliki, z których czytać kafelek z/x/y warstwy [w], w kolejności prób: pobrane przed
  /// serwerowymi, region obejmujący środek kafelka przed tymi, które tylko na niego nachodzą.
  /// Dla warstwy łączonej (szlaki) czytamy wszystkie i łączymy, dla innych pierwszy, który ma kafelek.
  List<String> plikiKafelka(Warstwa w, int z, int x, int y, {bool online = true}) {
    if (z < w.minZoom || z > w.maxZoom) return const [];
    final bbox = granicaKafelka(z, x, y);
    final lon = (bbox[0] + bbox[2]) / 2, lat = (bbox[1] + bbox[3]) / 2;
    final kandydaci = <(int, String)>[];
    for (final r in regiony) {
      final p = w.plik(r);
      if (p == null || !_nachodzi(r.bbox, bbox)) continue;
      final lok = lokalny(p.plik);
      if (!lok && !online) continue;
      final ocena = (lok ? 0 : 2) + (r.zawiera(lon, lat) ? 0 : 1);
      kandydaci.add((ocena, p.plik));
    }
    kandydaci.sort((a, b) => a.$1.compareTo(b.$1));
    final pliki = [for (final (_, p) in kandydaci) p];
    // ten sam plik w kilku regionach się nie zdarza, ale łączenie dwa razy tego samego dubluje szlaki
    return pliki.toSet().toList();
  }

  /// Regiony do przekazania stronie (web/index.html): granice i pliki warstw, w kolejności katalogu.
  String jsonDlaStrony(String Function(String plik) adres) => jsonEncode([
    for (final r in regiony)
      {
        'bbox': r.bbox,
        for (final w in Warstwa.values)
          if (w.plik(r) case final p?) w.name: adres(p.plik),
      },
  ]);
}

bool _nachodzi(List<double> a, List<double> b) => a[0] < b[2] && a[2] > b[0] && a[1] < b[3] && a[3] > b[1];

/// Prostokąt kafelka z/x/y [w, s, e, n] w stopniach.
List<double> granicaKafelka(int z, int x, int y) {
  final n = pow(2, z).toDouble();
  double lon(int x) => x / n * 360 - 180;
  double lat(int y) => atan(_sinh(pi * (1 - 2 * y / n))) * 180 / pi;
  return [lon(x), lat(y + 1), lon(x + 1), lat(y)];
}

double _sinh(double x) => (exp(x) - exp(-x)) / 2;

/// Styl mapy z jednym źródłem na warstwę dla wszystkich regionów: adresy kafelków [kafle]
/// (telefon: lokalny serwer `http://127.0.0.1:…/{z}/{x}/{y}`, przeglądarka: `mozaika://…`),
/// punkty jako pusty GeoJSON (aplikacja dokłada punkty regionów widocznych na mapie).
String stylMozaiki(
  String szablon, {
  required String Function(Warstwa w) kafle,
  required List<double> granice,
  required String glify,
  required String sprite,
}) {
  final j = jsonDecode(szablon.replaceAll('{GLIFY}', glify).replaceAll('{SPRITE}', sprite)) as Map<String, dynamic>;
  final zrodla = j['sources'] as Map<String, dynamic>;
  for (final w in Warstwa.values) {
    final z = zrodla[w.zrodlo] as Map<String, dynamic>?;
    if (z == null) continue;
    z
      ..remove('url')
      ..['tiles'] = [kafle(w)]
      ..['minzoom'] = w.minZoom
      ..['maxzoom'] = w.maxZoom
      ..['bounds'] = granice;
  }
  final punkty = zrodla['punkty'] as Map<String, dynamic>?;
  if (punkty != null) punkty['data'] = pustyGeojson;
  return jsonEncode(j);
}

const pustyGeojson = <String, dynamic>{'type': 'FeatureCollection', 'features': <Object>[]};
