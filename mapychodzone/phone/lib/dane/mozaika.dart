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
  teren('teren', 8, 12),

  /// Mapa tła poza regionami na zoomach większych niż jej najwyższy (MapLibre powiększa jej kafelki);
  /// osobne źródło w stylu, z kopią warstw mapy bazowej od z13. Wewnątrz regionów puste.
  /// W trybie online ([KafleOnline]) niepotrzebne: wyżej mapę bazową daje API Protomaps.
  tlo('tlo', 0, 12),

  /// Szlaki poza regionami w trybie online: obrazki PNG z Waymarked Trails (w regionach nasze
  /// szlaki PTTK). Tylko z sieci ([KafleOnline]), bez plików w regionach.
  szlakiOnline('szlaki-online', 10, 16);

  const Warstwa(this.zrodlo, this.minZoom, this.maxZoom);

  /// Id źródła w styl.json.
  final String zrodlo;
  final int minZoom, maxZoom;

  bool get laczona => this == szlaki;

  /// Kafelki to obrazki PNG (reszta: wektorowe MVT).
  bool get png => this == teren || this == szlakiOnline;

  PlikPaczki? plik(RegionPaczki r) => switch (this) {
    tlo || szlakiOnline => null,
    mapa => r.mapa,
    // region pobrany przed 29.11.2026 ma szlaki w GeoJSON: tych nie da się czytać kafelkami
    szlaki => r.szlaki.plik.endsWith('.pmtiles') ? r.szlaki : null,
    poziomice => r.poziomice,
    teren => r.teren,
  };
}

/// Kafelki z sieci poza regionami (tryb online, cała Europa i dalej): tam, gdzie żaden plik
/// (region, mapa tła) nie ma kafelka.
///
/// - mapa bazowa: API Protomaps (ten sam schemat v4 co nasze paczki) przez naszego Workera, który
///   trzyma klucz API i wpuszcza tylko zalogowanych ([protomaps] = adres Workera + `protomaps`),
/// - szlaki: obrazki Waymarked Trails (bez klucza, CORS dla strony),
/// - model terenu do cieniowania: AWS Terrain Tiles (terrarium, jak nasze paczki).
class KafleOnline {
  const KafleOnline({required this.protomaps});

  final String protomaps;

  static const szlaki = 'https://tile.waymarkedtrails.org/hiking';
  static const teren = 'https://s3.amazonaws.com/elevation-tiles-prod/terrarium';

  /// Adres kafelka z sieci albo null, gdy warstwy nie ma online (poziomice, tło).
  String? adres(Warstwa w, int z, int x, int y) => switch (w) {
    Warstwa.mapa => '$protomaps/$z/$x/$y.mvt',
    Warstwa.szlakiOnline => '$szlaki/$z/$x/$y.png',
    Warstwa.teren => '$teren/$z/$x/$y.png',
    _ => null,
  };

  /// Zapytanie z tokenem logowania (nasz Worker); inne serwisy są publiczne.
  static bool zTokenem(Warstwa w) => w == Warstwa.mapa;
}

/// Regiony katalogu jako jedna mapa: który region daje kafelek, punkty, model terenu.
class Mozaika {
  Mozaika(this.katalog, {required this.lokalny, this.online});

  final Katalog katalog;

  /// Kafelki z sieci tam, gdzie nie ma ich w plikach (null: tylko regiony i mapa tła).
  final KafleOnline? online;

  /// Czy plik paczki leży w telefonie (w przeglądarce zawsze false).
  final bool Function(String plik) lokalny;

  List<RegionPaczki> get regiony => katalog.regiony;

  bool regionLokalny(RegionPaczki r) => lokalny(r.mapa.plik);

  /// Prostokąt obejmujący wszystkie regiony i mapę tła [w, s, e, n].
  List<double> get granice {
    var w = 180.0, s = 90.0, e = -180.0, n = -90.0;
    for (final b in [for (final r in regiony) r.bbox, ?katalog.tlo?.bbox]) {
      w = min(w, b[0]);
      s = min(s, b[1]);
      e = max(e, b[2]);
      n = max(n, b[3]);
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
  ///
  /// Mapa tła (jeden plik dla całych krajów) jest przed regionami z serwera: na zoomach do jej
  /// najwyższego ma każdy kafelek, więc online wystarczy jeden plik zamiast kilku regionów.
  ///
  /// Szlaki Europy ([Katalog.szlakiEuropa]) zamiast regionów na kafelkach, które nie leżą w całości
  /// w jednym regionie: mają wszystkie szlaki, także te za granicą regionu (regiony je ucinają).
  /// Tylko z siecią; bez niej zostają szlaki pobranych regionów.
  List<String> plikiKafelka(Warstwa w, int z, int x, int y, {bool online = true}) {
    if (z < w.minZoom || z > w.maxZoom) return const [];
    final bbox = granicaKafelka(z, x, y);
    if (w == Warstwa.szlaki && online && _wEuropie(bbox)) return [katalog.szlakiEuropa!.plik.plik];
    final t = katalog.tlo;
    if (w == Warstwa.tlo) {
      // wewnątrz regionu kafelki tła byłyby drugą (uboższą) kopią mapy regionu
      if (t == null || !_nachodzi(t.bbox, bbox) || regiony.any((r) => _obejmuje(r.bbox, bbox))) return const [];
      return online || lokalny(t.plik.plik) ? [t.plik.plik] : const [];
    }
    final lon = (bbox[0] + bbox[2]) / 2, lat = (bbox[1] + bbox[3]) / 2;
    final kandydaci = <(double, String)>[];
    if (w == Warstwa.mapa && t != null && z <= t.maxZoom && _nachodzi(t.bbox, bbox)) {
      final lok = lokalny(t.plik.plik);
      if (lok || online) kandydaci.add((lok ? -1 : 1.5, t.plik.plik));
    }
    for (final r in regiony) {
      final p = w.plik(r);
      if (p == null || !_nachodzi(r.bbox, bbox)) continue;
      final lok = lokalny(p.plik);
      if (!lok && !online) continue;
      final ocena = (lok ? 0.0 : 2.0) + (r.zawiera(lon, lat) ? 0 : 1);
      kandydaci.add((ocena, p.plik));
    }
    kandydaci.sort((a, b) => a.$1.compareTo(b.$1));
    final pliki = [for (final (_, p) in kandydaci) p];
    // ten sam plik w kilku regionach się nie zdarza, ale łączenie dwa razy tego samego dubluje szlaki
    return pliki.toSet().toList();
  }

  /// Kafelek szlaków [bbox] z pliku Europy: plik go obejmuje, a żaden region nie ma go w całości.
  bool _wEuropie(List<double> bbox) {
    final e = katalog.szlakiEuropa;
    return e != null && _nachodzi(e.bbox, bbox) && !regiony.any((r) => _obejmuje(r.bbox, bbox));
  }

  /// Adres kafelka z sieci ([online]), gdy pliki go nie mają; null poza zakresem warstwy.
  /// Szlaki online tylko na kafelkach, które w ogóle nie dotykają regionu (w regionie są nasze),
  /// i tylko bez szlaków Europy w katalogu (te są lepsze: nasz wygląd zamiast obrazków).
  /// Brak kafelka w regionie i tak nic nie zmienia: kafelek nadrzędny też dotyka regionu, więc
  /// MapLibre nie ma czego rozciągnąć (dawniej rozciągał zgrubne z9–z10 na pół ekranu).
  String? adresOnline(Warstwa w, int z, int x, int y) {
    final o = online;
    if (o == null || z < w.minZoom || z > w.maxZoom) return null;
    if (w == Warstwa.szlakiOnline) {
      if (katalog.szlakiEuropa != null) return null;
      final bbox = granicaKafelka(z, x, y);
      if (regiony.any((r) => _nachodzi(r.bbox, bbox))) return null;
    }
    return o.adres(w, z, x, y);
  }

  /// Regiony i mapa tła dla strony (web/index.html): granice i adresy plików warstw.
  String jsonDlaStrony(String Function(String plik) adres) => jsonEncode({
    'regiony': [
      for (final r in regiony)
        {
          'bbox': r.bbox,
          for (final w in Warstwa.values)
            if (w.plik(r) case final p?) w.name: adres(p.plik),
        },
    ],
    if (katalog.tlo case final t?) 'tlo': {'bbox': t.bbox, 'maxZoom': t.maxZoom, 'adres': adres(t.plik.plik)},
    if (katalog.szlakiEuropa case final e?) 'szlakiEuropa': {'bbox': e.bbox, 'adres': adres(e.plik.plik)},
    if (online case final o?)
      'online': {
        Warstwa.mapa.name: o.protomaps,
        if (katalog.szlakiEuropa == null) Warstwa.szlakiOnline.name: KafleOnline.szlaki,
        Warstwa.teren.name: KafleOnline.teren,
      },
  });
}

/// Prostokąt obejmujący [a] i [b].
List<double> _suma(List<double> a, List<double> b) => [
  min(a[0], b[0]),
  min(a[1], b[1]),
  max(a[2], b[2]),
  max(a[3], b[3]),
];

bool _nachodzi(List<double> a, List<double> b) => a[0] < b[2] && a[2] > b[0] && a[1] < b[3] && a[3] > b[1];

/// Prostokąt [a] obejmuje cały [b].
bool _obejmuje(List<double> a, List<double> b) => a[0] <= b[0] && a[1] <= b[1] && a[2] >= b[2] && a[3] >= b[3];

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
///
/// Z mapą tła ([tlo]) styl dostaje źródło `tlo` i kopię warstw mapy bazowej od z13: na niższych
/// zoomach mapa bazowa sama czyta tło ([Mozaika.plikiKafelka]), a wyżej poza regionami nie ma
/// kafelków, więc widać powiększone kafelki tła.
///
/// W trybie [online] (kafelki z sieci poza regionami, [KafleOnline]) tła nie trzeba: mapa bazowa
/// i model terenu obejmują cały świat, a pod naszymi szlakami są szlaki Waymarked Trails –
/// chyba że katalog ma szlaki Europy ([szlakiEuropa]): wtedy źródło `szlaki` sięga ich granic.
///
/// [rowery]: szlaki rowerowe widoczne (opcja „Szlaki rowerowe”, [szlakiRowerowe]).
String stylMozaiki(
  String szablon, {
  required String Function(Warstwa w) kafle,
  required List<double> granice,
  required String glify,
  required String sprite,
  TloMapy? tlo,
  SzlakiEuropy? szlakiEuropa,
  bool online = false,
  bool rowery = false,
}) {
  if (online) tlo = null;
  final granicaSzlakow = szlakiEuropa == null ? granice : _suma(granice, szlakiEuropa.bbox);
  final j = jsonDecode(szablon.replaceAll('{GLIFY}', glify).replaceAll('{SPRITE}', sprite)) as Map<String, dynamic>;
  final zrodla = j['sources'] as Map<String, dynamic>;
  j['layers'] = szlakiRowerowe(
    szczytyBazy(wyrazneGranice((j['layers'] as List).cast<Map<String, dynamic>>())),
    widoczne: rowery,
  );
  if (tlo != null) {
    zrodla[Warstwa.tlo.zrodlo] = {
      ...(zrodla[Warstwa.mapa.zrodlo] as Map<String, dynamic>? ?? const {'type': 'vector'}),
    };
    final warstwy = <Object?>[];
    for (final l in (j['layers'] as List).cast<Map<String, dynamic>>()) {
      if (l['source'] == Warstwa.mapa.zrodlo && ((l['maxzoom'] as num?) ?? 24) > tlo.maxZoom + 1) {
        warstwy.add({
          ...l,
          'id': 'tlo-${l['id']}',
          'source': Warstwa.tlo.zrodlo,
          'minzoom': max(((l['minzoom'] as num?) ?? 0).toDouble(), tlo.maxZoom + 1.0),
        });
      }
      warstwy.add(l);
    }
    j['layers'] = warstwy;
  }
  if (online && szlakiEuropa == null) {
    zrodla[Warstwa.szlakiOnline.zrodlo] = {
      'type': 'raster',
      'tileSize': 256,
      'attribution':
          'Szlaki poza regionami: <a href="https://hiking.waymarkedtrails.org">Waymarked Trails</a> (CC BY-SA)',
    };
    // pod naszymi szlakami (w regionach i tak ich nie ma, ale na granicy kafelki się nakładają)
    final warstwy = (j['layers'] as List).cast<Map<String, dynamic>>();
    final i = warstwy.indexWhere((l) => l['source'] == Warstwa.szlaki.zrodlo);
    warstwy.insert(i < 0 ? warstwy.length : i, {
      'id': 'szlaki-online',
      'type': 'raster',
      'source': Warstwa.szlakiOnline.zrodlo,
      'paint': {'raster-opacity': 0.85},
    });
  }
  if (online) {
    final teren = zrodla[Warstwa.teren.zrodlo] as Map<String, dynamic>?;
    if (teren != null) {
      teren['attribution'] =
          '${teren['attribution'] ?? ''} · poza regionami: <a href="https://registry.opendata.aws/terrain-tiles/">AWS Terrain Tiles</a>';
    }
  }
  // online mapa bazowa, model terenu i szlaki są wszędzie (świat w rzucie Mercatora)
  const swiat = [-180.0, -85.05, 180.0, 85.05];
  for (final w in Warstwa.values) {
    final z = zrodla[w.zrodlo] as Map<String, dynamic>?;
    if (z == null) continue;
    final wszedzie = online && (w == Warstwa.mapa || w == Warstwa.teren || w == Warstwa.szlakiOnline);
    z
      ..remove('url')
      ..['tiles'] = [kafle(w)]
      ..['minzoom'] = w.minZoom
      ..['maxzoom'] = w == Warstwa.tlo ? tlo!.maxZoom : w.maxZoom
      ..['bounds'] = switch (w) {
        Warstwa.tlo => tlo!.bbox,
        _ when wszedzie => swiat,
        Warstwa.szlaki => granicaSzlakow,
        _ => granice,
      };
  }
  final punkty = zrodla['punkty'] as Map<String, dynamic>?;
  if (punkty != null) punkty['data'] = pustyGeojson;
  return jsonEncode(j);
}

/// Granice państw wyraźnie: fioletowa przerywana linia na jasnej, szerokiej wstędze (jak na mapach
/// turystycznych). W stylu bazowym Protomaps to szara linia ~1 px, która ginie pod lasem i cieniowaniem.
///
/// Tu, a nie tylko w `styl.json` z danych (narzedzia/styl.mjs robi to samo od wydania danych po
/// 2.12.2026): styl jest w wydaniu danych i w pobranych regionach, a nowe wydanie to kilka GB.
/// Bez warstwy `boundaries_country` (inny styl) nic nie zmienia; drugi raz też nie.
List<Map<String, dynamic>> wyrazneGranice(List<Map<String, dynamic>> warstwy) {
  final i = warstwy.indexWhere((l) => l['id'] == 'boundaries_country');
  if (i < 0 || warstwy.any((l) => l['id'] == 'boundaries_country_wstega')) return warstwy;
  final granica = warstwy[i];
  final wstega = {
    ...granica,
    'id': 'boundaries_country_wstega',
    'layout': {'line-join': 'round'},
    'paint': {
      'line-color': '#d59ce6',
      'line-opacity': 0.6,
      'line-width': ['interpolate', ['linear'], ['zoom'], 3, 2, 7, 4, 10, 7, 14, 11],
    },
  };
  final linia = {
    ...granica,
    'layout': {'line-join': 'round'},
    'paint': {
      'line-color': '#7a2a90',
      'line-width': ['interpolate', ['linear'], ['zoom'], 3, 0.9, 7, 1.4, 10, 2, 14, 2.8],
      'line-dasharray': [4, 2],
    },
  };
  return [...warstwy.sublist(0, i), wstega, linia, ...warstwy.sublist(i + 1)];
}

/// Id warstwy szczytów z mapy bazowej (do [szczytyBazy] i do szukania szczytu pod palcem).
const warstwaSzczytowBazy = 'szczyty_baza';

/// Szczyty z mapy bazowej (Protomaps: nazwa i wysokość z OSM) tam, gdzie nie ma naszej warstwy
/// punktów: tryb online w Słowenii, Alpach i reszcie Europy. Bez niej mapa poza regionami nie miała
/// nazw szczytów.
///
/// To samo robi `narzedzia/styl.mjs` (`szczytyBazy`) od 2.12.2026, ale telefon trzyma styl zapisany
/// przy pobraniu regionu, a nowe wydanie danych to kilka GB, więc dokładamy ją i tu. Pod naszymi
/// napisami (zaraz za `pois`): w regionie ten sam szczyt z warstwy punktów wygrywa kolizję.
/// Styl, który już ją ma albo nie ma mapy bazowej, zostaje bez zmian.
List<Map<String, dynamic>> szczytyBazy(List<Map<String, dynamic>> warstwy) {
  if (warstwy.any((l) => l['id'] == warstwaSzczytowBazy)) return warstwy;
  final i = warstwy.indexWhere((l) => l['source'] == Warstwa.mapa.zrodlo && l['source-layer'] == 'pois');
  if (i < 0) return warstwy;
  final pois = warstwy[i];
  // „Mont Blanc / Monte Bianco” → „Mont Blanc” (nazwy dwujęzyczne na granicy)
  final pierwszaNazwa = [
    'let',
    'nazwa',
    ['to-string', ['get', 'name']],
    [
      'let',
      'ukosnik',
      ['index-of', ' / ', ['var', 'nazwa']],
      ['case', ['>', ['var', 'ukosnik'], 0], ['slice', ['var', 'nazwa'], 0, ['var', 'ukosnik']], ['var', 'nazwa']],
    ],
  ];
  final szczyty = <String, dynamic>{
    'id': warstwaSzczytowBazy,
    'type': 'symbol',
    'source': Warstwa.mapa.zrodlo,
    'source-layer': 'pois',
    'minzoom': 11,
    'filter': [
      'all',
      ['==', ['get', 'kind'], 'peak'],
      ['has', 'name'],
      ['>=', ['zoom'], ['-', ['coalesce', ['get', 'min_zoom'], 14], 1]],
    ],
    'layout': {
      'icon-image': 'peak',
      'icon-size': 0.8,
      // font jak w stylu (nazwy glifów różnią się między wydaniami danych)
      'text-font': (pois['layout'] as Map<String, dynamic>?)?['text-font'] ?? ['Noto Sans Regular'],
      'text-size': ['interpolate', ['linear'], ['zoom'], 11, 10.5, 16, 12.5],
      'text-field': [
        'format',
        ['coalesce', ['get', 'name:pl'], pierwszaNazwa],
        <String, dynamic>{},
        ['case', ['has', 'elevation'], ['concat', '\n', ['to-string', ['round', ['to-number', ['get', 'elevation']]]], ' m'], ''],
        {'font-scale': 0.85},
      ],
      'text-variable-anchor': ['top', 'bottom', 'right', 'left'],
      'text-radial-offset': 0.7,
      'text-max-width': 8,
      'text-optional': true,
      'symbol-sort-key': ['-', 0, ['coalesce', ['to-number', ['get', 'elevation']], 0]],
    },
    'paint': {'text-color': '#3e2a1c', 'text-halo-color': '#ffffff', 'text-halo-width': 1.6},
  };
  return [...warstwy.sublist(0, i + 1), szczyty, ...warstwy.sublist(i + 1)];
}

/// Id warstw szlaków rowerowych (jak WARSTWY_ROWEROW w narzedzia/styl.mjs).
const warstwyRowerow = ['rowery', 'rowery_mtb', 'rowery_opis'];

/// Kolor szlaków rowerowych (KOLOR_ROWEROW w narzedzia/styl.mjs): różowy, inny niż kolory PTTK.
const kolorRowerow = '#d6188c';

/// Szlaki rowerowe (od 4.12.2026): warstwa „rowery” w kafelkach szlaków (narzedzia/szlaki.mjs
/// --rowery). Szeroki półprzezroczysty różowy pas pod szlakami pieszymi (MTB przerywany) i numery
/// szlaków od z12 – jak w `narzedzia/styl.mjs` (`warstwyRowerow`), z widocznością [widoczne].
///
/// Styl z danych ma je od wydania po 4.12.2026; starszy styl (zapisany w telefonie, w wydaniu
/// dane-2026-11-30b) dostaje je tu, tak jak [szczytyBazy]. Pliki szlaków bez warstwy „rowery”
/// po prostu nic nie rysują. Styl bez źródła szlaków zostaje bez zmian.
List<Map<String, dynamic>> szlakiRowerowe(List<Map<String, dynamic>> warstwy, {required bool widoczne}) {
  final widocznosc = widoczne ? 'visible' : 'none';
  if (warstwy.any((l) => l['id'] == warstwyRowerow.first)) {
    return [
      for (final l in warstwy)
        if (warstwyRowerow.contains(l['id']))
          {
            ...l,
            'layout': {...?(l['layout'] as Map<String, dynamic>?), 'visibility': widocznosc},
          }
        else
          l,
    ];
  }
  final iSzlakow = warstwy.indexWhere((l) => l['source'] == Warstwa.szlaki.zrodlo);
  if (iSzlakow < 0) return warstwy;
  const szerokosc = [9, 1.0, 12, 2.0, 14, 3.0, 17, 5.0];
  final pas = [
    'interpolate',
    ['linear'],
    ['zoom'],
    for (var i = 0; i < szerokosc.length; i += 2) ...[szerokosc[i], szerokosc[i + 1] * 2 + 2],
  ];
  Map<String, dynamic> linia(String id, List<Object> filtr, {List<double>? kreski}) => {
    'id': id,
    'type': 'line',
    'source': Warstwa.szlaki.zrodlo,
    'source-layer': 'rowery',
    'minzoom': 9,
    'filter': filtr,
    'layout': {'line-join': 'round', 'line-cap': kreski == null ? 'round' : 'butt', 'visibility': widocznosc},
    'paint': {
      'line-color': kolorRowerow,
      'line-opacity': ['interpolate', ['linear'], ['zoom'], 9, 0.55, 14, 0.4],
      'line-width': pas,
      'line-dasharray': ?kreski,
    },
  };
  final pois = warstwy.where((l) => l['source'] == Warstwa.mapa.zrodlo && l['source-layer'] == 'pois').firstOrNull;
  final opis = <String, dynamic>{
    'id': warstwyRowerow[2],
    'type': 'symbol',
    'source': Warstwa.szlaki.zrodlo,
    'source-layer': 'rowery',
    'minzoom': 12,
    'filter': ['has', 'r'],
    'layout': {
      'visibility': widocznosc,
      'symbol-placement': 'line',
      'symbol-spacing': 400,
      'text-field': ['get', 'r'],
      'text-font': (pois?['layout'] as Map<String, dynamic>?)?['text-font'] ?? ['NotoSans-Regular'],
      'text-size': 11,
      'text-max-angle': 30,
    },
    'paint': {'text-color': '#9c0d63', 'text-halo-color': '#ffffff', 'text-halo-width': 1.6},
  };
  final wynik = [
    ...warstwy.sublist(0, iSzlakow),
    linia(warstwyRowerow[0], ['!=', ['get', 't'], 'mtb']),
    linia(warstwyRowerow[1], ['==', ['get', 't'], 'mtb'], kreski: [1.2, 0.8]),
    ...warstwy.sublist(iSzlakow),
  ];
  // numery nad szlakami, pod szczytami bazy i napisami punktów (jak w styl.mjs)
  final iSzczytow = wynik.indexWhere((l) => l['id'] == warstwaSzczytowBazy);
  wynik.insert(iSzczytow < 0 ? wynik.length : iSzczytow, opis);
  return wynik;
}

const pustyGeojson = <String, dynamic>{'type': 'FeatureCollection', 'features': <Object>[]};
