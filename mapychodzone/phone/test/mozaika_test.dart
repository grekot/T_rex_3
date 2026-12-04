import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/dane/katalog.dart';
import 'package:mapychodzone/dane/mozaika.dart';
import 'package:mapychodzone/mapa/mvt.dart';

// --- minimalny protobuf do budowy i czytania kafelków w teście ---
List<int> _varint(int v) {
  final b = <int>[];
  while (v >= 0x80) {
    b.add((v & 0x7f) | 0x80);
    v >>= 7;
  }
  return b..add(v);
}

List<int> _pole(int numer, List<int> dane) => [..._varint((numer << 3) | 2), ..._varint(dane.length), ...dane];
List<int> _liczba(int numer, int v) => [..._varint(numer << 3), ..._varint(v)];
List<int> _tekst(String s) => utf8.encode(s);

/// Kafelek z jedną warstwą: cechy jako listy (klucz, wartość tekstowa).
Uint8List _kafel(String warstwa, List<Map<String, String>> cechy) {
  final klucze = <String>[], wartosci = <String>[];
  final cb = <int>[];
  for (final c in cechy) {
    final tagi = <int>[];
    c.forEach((k, v) {
      if (!klucze.contains(k)) klucze.add(k);
      if (!wartosci.contains(v)) wartosci.add(v);
      tagi
        ..addAll(_varint(klucze.indexOf(k)))
        ..addAll(_varint(wartosci.indexOf(v)));
    });
    cb.addAll(_pole(2, [..._pole(2, tagi), ..._liczba(3, 2), ..._pole(4, [9, 0, 0])]));
  }
  final w = [
    ..._liczba(15, 2),
    ..._pole(1, _tekst(warstwa)),
    ...cb,
    for (final k in klucze) ..._pole(3, _tekst(k)),
    for (final v in wartosci) ..._pole(4, _pole(1, _tekst(v))),
    ..._liczba(5, 4096),
  ];
  return Uint8List.fromList(_pole(3, w));
}

/// Odczyt: warstwa → lista cech jako mapy klucz → wartość.
Map<String, List<Map<String, String>>> _czytaj(Uint8List b) {
  Iterable<(int, int, List<int>)> pola(List<int> b) sync* {
    var i = 0;
    int v() {
      var w = 0, s = 0;
      while (true) {
        final x = b[i++];
        w |= (x & 0x7f) << s;
        if (x < 0x80) return w;
        s += 7;
      }
    }

    while (i < b.length) {
      final k = v();
      if ((k & 7) == 0) {
        yield (k >> 3, v(), const []);
      } else {
        final dl = v();
        yield (k >> 3, 0, b.sublist(i, i + dl));
        i += dl;
      }
    }
  }

  List<int> varinty(List<int> b) {
    final w = <int>[];
    var i = 0;
    while (i < b.length) {
      var x = 0, s = 0;
      while (true) {
        final c = b[i++];
        x |= (c & 0x7f) << s;
        if (c < 0x80) break;
        s += 7;
      }
      w.add(x);
    }
    return w;
  }

  final wynik = <String, List<Map<String, String>>>{};
  for (final (n, _, warstwa) in pola(b)) {
    if (n != 3) continue;
    var nazwa = '';
    final klucze = <String>[], wartosci = <String>[], cechy = <List<int>>[];
    for (final (m, _, d) in pola(warstwa)) {
      if (m == 1) nazwa = utf8.decode(d);
      if (m == 2) cechy.add(d);
      if (m == 3) klucze.add(utf8.decode(d));
      if (m == 4) wartosci.add(utf8.decode(pola(d).first.$3));
    }
    expect(wynik.containsKey(nazwa), isFalse, reason: 'warstwa $nazwa dwa razy');
    wynik[nazwa] = [
      for (final c in cechy)
        {
          for (final (m, _, d) in pola(c))
            if (m == 2)
              for (final t in [varinty(d)])
                for (var i = 0; i < t.length; i += 2) klucze[t[i]]: wartosci[t[i + 1]],
        },
    ];
  }
  return wynik;
}

RegionPaczki _region(String id, List<double> bbox) {
  PlikPaczki p(String plik) => PlikPaczki(plik: plik, rozmiar: 1, sha256: '');
  return RegionPaczki(
    id: id,
    nazwa: id,
    opis: '',
    bbox: bbox,
    mapa: p('$id.pmtiles'),
    szlaki: p('$id-szlaki.pmtiles'),
    teren: p('$id-teren.pmtiles'),
    rd5: const [],
  );
}

void main() {
  group('polaczKafleMvt', () {
    test('łączy warstwy o tej samej nazwie i przesuwa indeksy tagów', () {
      final a = _kafel('szlaki', [
        {'k': 'red', 's': 'Główny'},
      ]);
      final b = _kafel('szlaki', [
        {'k': 'blue', 's': 'Niebieski'},
        {'k': 'red', 'r': '12'},
      ]);
      final w = _czytaj(polaczKafleMvt([a, b]));
      expect(w['szlaki'], [
        {'k': 'red', 's': 'Główny'},
        {'k': 'blue', 's': 'Niebieski'},
        {'k': 'red', 'r': '12'},
      ]);
    });

    test('różne warstwy zostają osobno, jeden kafelek bez zmian', () {
      final a = _kafel('szlaki', [
        {'k': 'red'},
      ]);
      final b = _kafel('inna', [
        {'x': '1'},
      ]);
      expect(_czytaj(polaczKafleMvt([a, b])).keys, unorderedEquals(['szlaki', 'inna']));
      expect(polaczKafleMvt([a]), same(a));
    });
  });

  group('Mozaika', () {
    final tatry = _region('tatry', [19.45, 49.0, 20.65, 49.55]);
    final gorce = _region('gorce', [19.55, 49.45, 20.75, 49.95]);
    final katalog = Katalog(
      wersja: 1,
      wydanie: 't',
      format: 3,
      daneOsm: '2026-11-27',
      styl: const PlikPaczki(plik: 'styl.json', rozmiar: 1, sha256: ''),
      rd5Zrodlo: '',
      regiony: [tatry, gorce],
    );

    test('pobrany region przed serwerowym, obejmujący środek przed nachodzącym', () {
      final m = Mozaika(katalog, lokalny: (p) => p.startsWith('gorce'));
      // kafelek z12 w Tatrach (Zakopane 19.95, 49.29): obejmuje go tylko „tatry”
      final (x, y) = (2274, 1401);
      expect(m.plikiKafelka(Warstwa.mapa, 12, x, y), ['tatry.pmtiles']);
      expect(m.plikiKafelka(Warstwa.mapa, 12, x, y, online: false), isEmpty);
      // kafelek z8 obejmuje oba: pobrane gorce pierwsze
      final w8 = m.plikiKafelka(Warstwa.szlaki, 8, 142, 87);
      expect(w8.first, 'gorce-szlaki.pmtiles');
      expect(w8, contains('tatry-szlaki.pmtiles'));
      // poza zakresem zoomów warstwy
      expect(m.plikiKafelka(Warstwa.szlaki, 7, 71, 43), isEmpty);
      expect(m.plikiKafelka(Warstwa.poziomice, 12, x, y), isEmpty, reason: 'regiony bez poziomic');
    });

    test('mapa tła: mapa bazowa do jej zoomu, źródło tła tylko poza regionami', () {
      final zTlem = Katalog(
        wersja: 1,
        wydanie: 't',
        format: 3,
        daneOsm: '2026-11-27',
        styl: const PlikPaczki(plik: 'styl.json', rozmiar: 1, sha256: ''),
        rd5Zrodlo: '',
        regiony: [tatry, gorce],
        tlo: const TloMapy(
          plik: PlikPaczki(plik: 'tlo.pmtiles', rozmiar: 1, sha256: ''),
          bbox: [12.0, 47.7, 24.2, 54.9],
          maxZoom: 12,
        ),
      );
      final m = Mozaika(zTlem, lokalny: (p) => p.startsWith('gorce'));
      // Zakopane z12: tło (jeden plik) przed regionem z serwera
      expect(m.plikiKafelka(Warstwa.mapa, 12, 2274, 1401), ['tlo.pmtiles', 'tatry.pmtiles']);
      // bez sieci tło (nie pobrane) odpada
      expect(m.plikiKafelka(Warstwa.mapa, 12, 2274, 1401, online: false), isEmpty);
      // z13: tła już nie ma
      expect(m.plikiKafelka(Warstwa.mapa, 13, 4549, 2803), ['tatry.pmtiles']);
      // pobrany region przed tłem
      expect(m.plikiKafelka(Warstwa.mapa, 10, 569, 348).first, 'gorce.pmtiles');
      // źródło tła: Praga (14.42, 50.08) z12 – poza regionami; Zakopane – wewnątrz regionu
      expect(m.plikiKafelka(Warstwa.tlo, 12, 2212, 1387), ['tlo.pmtiles']);
      expect(m.plikiKafelka(Warstwa.tlo, 12, 2274, 1401), isEmpty);
      expect(m.granice, [12.0, 47.7, 24.2, 54.9]);
    });

    test('tryb online: adresy kafelków z sieci, szlaki online tylko poza regionami', () {
      const online = KafleOnline(protomaps: 'https://w.example/protomaps');
      final m = Mozaika(katalog, lokalny: (_) => false, online: online);
      // Praga z14 (poza regionami)
      expect(m.adresOnline(Warstwa.mapa, 14, 8848, 5550), 'https://w.example/protomaps/14/8848/5550.mvt');
      expect(m.adresOnline(Warstwa.szlakiOnline, 14, 8848, 5550), '${KafleOnline.szlaki}/14/8848/5550.png');
      expect(m.adresOnline(Warstwa.teren, 12, 2212, 1387), '${KafleOnline.teren}/12/2212/1387.png');
      // Zakopane z13: w regionie bez szlaków online (są nasze), mapa online jako zapas
      expect(m.adresOnline(Warstwa.szlakiOnline, 13, 4549, 2803), isNull);
      expect(m.adresOnline(Warstwa.mapa, 13, 4549, 2803), isNotNull);
      // kafelek, który tylko zahacza o region, też bez szlaków online (MapLibre rozciągałby go
      // w regionie zamiast brakujących głębszych kafelków), a poniżej z10 wcale
      expect(m.adresOnline(Warstwa.szlakiOnline, 10, 568, 350), isNull);
      expect(m.adresOnline(Warstwa.szlakiOnline, 9, 276, 173), isNull);
      // poza zoomami i warstwy bez wersji online
      expect(m.adresOnline(Warstwa.mapa, 16, 1, 1), isNull);
      expect(m.adresOnline(Warstwa.poziomice, 12, 2212, 1387), isNull);
      expect(m.plikiKafelka(Warstwa.szlakiOnline, 14, 8848, 5550), isEmpty);
      // bez trybu online nic
      expect(Mozaika(katalog, lokalny: (_) => false).adresOnline(Warstwa.mapa, 14, 8848, 5550), isNull);
    });

    test('styl online: świat zamiast granic regionów, bez tła, szlaki online pod naszymi', () {
      final szablon = jsonEncode({
        'version': 8,
        'sources': {
          'protomaps': {'type': 'vector', 'url': 'pmtiles://{PACZKA}'},
          'szlaki': {'type': 'vector', 'url': 'pmtiles://{SZLAKI}'},
          'teren': {'type': 'raster-dem', 'url': 'pmtiles://{TEREN}', 'encoding': 'terrarium'},
        },
        'layers': [
          {'id': 'ziemia', 'type': 'fill', 'source': 'protomaps', 'source-layer': 'earth'},
          {'id': 'szlak', 'type': 'line', 'source': 'szlaki', 'source-layer': 'szlaki'},
        ],
      });
      final s = jsonDecode(stylMozaiki(
        szablon,
        kafle: (w) => 'mozaika://${w.name}/{z}/{x}/{y}',
        granice: const [1, 2, 3, 4],
        glify: 'https://x/glify',
        sprite: 'https://x/sprite',
        tlo: const TloMapy(plik: PlikPaczki(plik: 'tlo.pmtiles', rozmiar: 1, sha256: ''), bbox: [12, 47, 24, 55], maxZoom: 12),
        online: true,
      )) as Map<String, dynamic>;
      final zrodla = s['sources'] as Map<String, dynamic>;
      expect(zrodla.containsKey('tlo'), isFalse);
      expect((zrodla['protomaps'] as Map)['bounds'], [-180.0, -85.05, 180.0, 85.05]);
      expect((zrodla['teren'] as Map)['bounds'], [-180.0, -85.05, 180.0, 85.05]);
      expect((zrodla['szlaki'] as Map)['bounds'], [1, 2, 3, 4]);
      expect(zrodla['szlaki-online'], containsPair('tiles', ['mozaika://szlakiOnline/{z}/{x}/{y}']));
      // szlaki rowerowe (4.12.2026): ukryte warstwy pod i nad szlakami pieszymi (test/rowery_test.dart)
      expect(
        [for (final l in s['layers'] as List) (l as Map)['id']],
        ['ziemia', 'szlaki-online', 'rowery', 'rowery_mtb', 'szlak', 'rowery_opis'],
      );
    });

    test('szlaki Europy: poza wnętrzem regionu jeden plik Europy, bez Waymarked Trails', () {
      final zEuropa = Katalog.zJson({
        'wersja': 1,
        'wydanie': 't',
        'format': 3,
        'daneOsm': '2026-11-27',
        'styl': {'plik': 'styl.json', 'rozmiar': 1, 'sha256': ''},
        'rd5Zrodlo': '',
        'regiony': <Object>[],
        'szlakiEuropa': {
          'plik': 'szlaki-europa.pmtiles',
          'rozmiar': 1,
          'sha256': '',
          'bbox': [-30, 27, 70, 82],
        },
      });
      expect(zEuropa.szlakiEuropa?.bbox, [-30.0, 27.0, 70.0, 82.0]);
      final k = Katalog(
        wersja: 1,
        wydanie: 't',
        format: 3,
        daneOsm: '2026-11-27',
        styl: const PlikPaczki(plik: 'styl.json', rozmiar: 1, sha256: ''),
        rd5Zrodlo: '',
        regiony: [tatry, gorce],
        szlakiEuropa: zEuropa.szlakiEuropa,
      );
      const online = KafleOnline(protomaps: 'https://w.example/protomaps');
      final m = Mozaika(k, lokalny: (p) => p.startsWith('gorce'), online: online);
      // Zakopane z12 – w całości w regionie: szlaki regionu
      expect(m.plikiKafelka(Warstwa.szlaki, 12, 2274, 1401), ['tatry-szlaki.pmtiles']);
      // z8 na obu regionach i poza nimi: sama Europa (regiony ucinają szlaki na swojej granicy)
      expect(m.plikiKafelka(Warstwa.szlaki, 8, 142, 87), ['szlaki-europa.pmtiles']);
      // Praga z14 (poza regionami)
      expect(m.plikiKafelka(Warstwa.szlaki, 14, 8848, 5550), ['szlaki-europa.pmtiles']);
      // bez sieci: szlaki pobranego regionu
      expect(m.plikiKafelka(Warstwa.szlaki, 8, 142, 87, online: false), ['gorce-szlaki.pmtiles']);
      // inne warstwy bez zmian, obrazków Waymarked już nie ma
      expect(m.plikiKafelka(Warstwa.mapa, 12, 2274, 1401), ['tatry.pmtiles']);
      expect(m.adresOnline(Warstwa.szlakiOnline, 14, 8848, 5550), isNull);
      final strona = jsonDecode(m.jsonDlaStrony((p) => 'https://d/$p')) as Map<String, dynamic>;
      expect(strona['szlakiEuropa'], {
        'bbox': [-30.0, 27.0, 70.0, 82.0],
        'adres': 'https://d/szlaki-europa.pmtiles',
      });
      expect((strona['online'] as Map).containsKey('szlakiOnline'), isFalse);

      final s = jsonDecode(stylMozaiki(
        jsonEncode({
          'version': 8,
          'sources': {
            'protomaps': {'type': 'vector', 'url': 'pmtiles://{PACZKA}'},
            'szlaki': {'type': 'vector', 'url': 'pmtiles://{SZLAKI}'},
          },
          'layers': [
            {'id': 'szlak', 'type': 'line', 'source': 'szlaki', 'source-layer': 'szlaki'},
          ],
        }),
        kafle: (w) => 'mozaika://${w.name}/{z}/{x}/{y}',
        granice: const [19.45, 49.0, 20.75, 49.95],
        glify: 'https://x/glify',
        sprite: 'https://x/sprite',
        szlakiEuropa: k.szlakiEuropa,
        online: true,
      )) as Map<String, dynamic>;
      final zrodla = s['sources'] as Map<String, dynamic>;
      expect((zrodla['szlaki'] as Map)['bounds'], [-30.0, 27.0, 70.0, 82.0]);
      expect(zrodla.containsKey('szlaki-online'), isFalse);
      expect([for (final l in s['layers'] as List) (l as Map)['id']], ['rowery', 'rowery_mtb', 'szlak', 'rowery_opis']);
    });

    test('region w punkcie woli pobrany', () {
      final m = Mozaika(katalog, lokalny: (p) => p.startsWith('gorce'));
      expect(m.regionW(20.0, 49.5)?.id, 'gorce'); // zakładka obu regionów
      expect(m.regionW(20.0, 49.2)?.id, 'tatry');
      expect(m.regionW(15.0, 49.2), isNull);
      expect(m.granice, [19.45, 49.0, 20.75, 49.95]);
    });

    test('styl ma jedno źródło kafelków na warstwę i pusty GeoJSON punktów', () {
      final szablon = jsonEncode({
        'version': 8,
        'glyphs': '{GLIFY}/{fontstack}/{range}.pbf',
        'sources': {
          'protomaps': {'type': 'vector', 'url': 'pmtiles://{PACZKA}'},
          'teren': {'type': 'raster-dem', 'url': 'pmtiles://{TEREN}', 'encoding': 'terrarium'},
          'punkty': {'type': 'geojson', 'data': '{PUNKTY}'},
        },
        'layers': <Object>[],
      });
      final s = jsonDecode(stylMozaiki(
        szablon,
        kafle: (w) => 'mozaika://${w.name}/{z}/{x}/{y}',
        granice: const [1, 2, 3, 4],
        glify: 'https://x/glify',
        sprite: 'https://x/sprite',
      )) as Map<String, dynamic>;
      final zrodla = s['sources'] as Map<String, dynamic>;
      expect(zrodla['protomaps'], {
        'type': 'vector',
        'tiles': ['mozaika://mapa/{z}/{x}/{y}'],
        'minzoom': 0,
        'maxzoom': 15,
        'bounds': [1, 2, 3, 4],
      });
      expect((zrodla['teren'] as Map)['encoding'], 'terrarium');
      expect((zrodla['punkty'] as Map)['data'], pustyGeojson);
      expect(s['glyphs'], 'https://x/glify/{fontstack}/{range}.pbf');
    });
  });

  test('wyraźne granice państw: wstęga pod przerywaną linią, granice województw bez zmian, raz', () {
    final warstwy = [
      {'id': 'roads_rail', 'type': 'line'},
      {'id': 'boundaries_country', 'type': 'line', 'source': 'protomaps', 'source-layer': 'boundaries', 'paint': {'line-color': '#adadad'}},
      {'id': 'boundaries', 'type': 'line', 'paint': {'line-color': '#adadad'}},
    ];
    final raz = wyrazneGranice(warstwy);
    expect(raz.map((l) => l['id']), ['roads_rail', 'boundaries_country_wstega', 'boundaries_country', 'boundaries']);
    expect(raz[1]['source-layer'], 'boundaries');
    expect((raz[2]['paint'] as Map)['line-color'], isNot('#adadad'));
    expect((raz[3]['paint'] as Map)['line-color'], '#adadad');
    expect(wyrazneGranice(raz).length, raz.length, reason: 'drugi raz nic nie dokłada');
    expect(wyrazneGranice([warstwy.first]).length, 1, reason: 'styl bez granic bez zmian');
  });

  test('szczyty z mapy bazowej dokładane zaraz za pois, z fontem stylu, raz', () {
    final warstwy = [
      {'id': 'roads', 'type': 'line', 'source': 'protomaps', 'source-layer': 'roads'},
      {
        'id': 'pois',
        'type': 'symbol',
        'source': 'protomaps',
        'source-layer': 'pois',
        'layout': {
          'text-font': ['NotoSans-Regular'],
        },
      },
      {'id': 'szczyty_1', 'type': 'symbol', 'source': 'punkty'},
    ];
    final raz = szczytyBazy(warstwy);
    expect(raz.map((l) => l['id']), ['roads', 'pois', warstwaSzczytowBazy, 'szczyty_1']);
    final s = raz[2];
    expect(s['source-layer'], 'pois');
    expect((s['layout'] as Map)['text-font'], ['NotoSans-Regular']);
    expect((s['layout'] as Map)['icon-image'], 'peak');
    expect(jsonEncode(s['filter']), contains('"peak"'));
    expect(szczytyBazy(raz).length, raz.length, reason: 'styl z warstwą (nowe dane) bez zmian');
    expect(szczytyBazy([warstwy.first, warstwy.last]).length, 2, reason: 'styl bez pois bez zmian');
  });

  test('styl mozaiki ma szczyty z mapy bazowej, także w trybie online', () {
    const szablon = '''
{"version":8,"glyphs":"{GLIFY}","sprite":"{SPRITE}","sources":{"protomaps":{"type":"vector"}},
 "layers":[{"id":"pois","type":"symbol","source":"protomaps","source-layer":"pois","layout":{"text-font":["Noto Sans Regular"]}}]}''';
    final s = jsonDecode(
      stylMozaiki(szablon, kafle: (w) => 'mozaika://${w.name}/{z}/{x}/{y}', granice: [19, 49, 20, 50], glify: 'g', sprite: 's', online: true),
    ) as Map<String, dynamic>;
    expect((s['layers'] as List).map((l) => (l as Map)['id']), containsAllInOrder(['pois', warstwaSzczytowBazy]));
  });
}
