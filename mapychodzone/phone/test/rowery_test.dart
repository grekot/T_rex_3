import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/dane/katalog.dart';
import 'package:mapychodzone/dane/mozaika.dart';
import 'package:mapychodzone/konto/zapisana_trasa.dart';
import 'package:mapychodzone/mapa/styl.dart';
import 'package:mapychodzone/trasa/plan.dart';
import 'package:mapychodzone/trasa/trasa.dart';
import 'package:mapychodzone/ui/punkty_got.dart';

/// Szlaki rowerowe i tryb Rowerem (4.12.2026).
void main() {
  Trasa prosta({bool rowerem = false}) => Trasa(
    [
      const PunktTrasy(20.0, 49.5, 600, 0),
      PunktTrasy(20.0, 49.77, 1200, odlegloscM(49.5, 20.0, 49.77, 20.0)),
    ],
    rowerem: rowerem,
  );

  group('czas jazdy', () {
    test('15 km/h i godzina na 500 m podejść, zjazdy bez dodatkowego czasu', () {
      expect(czasJazdy(dlugoscM: 30000, podejsciaM: 600), const Duration(hours: 3, minutes: 12));
      expect(czasPrzejscia(dlugoscM: 30000, podejsciaM: 600, zejsciaM: 900, rowerem: true), const Duration(hours: 3, minutes: 12));
      // pieszo ta sama trasa trwa ponad dwa razy dłużej
      expect(czasPrzejscia(dlugoscM: 30000, podejsciaM: 600, zejsciaM: 900).inMinutes, greaterThan(400));
    });

    test('trasa rowerowa: czas jazdy w całości, odcinkach i po powrocie; GOT tylko pieszo', () {
      final r = prosta(rowerem: true), p = prosta();
      expect(r.czas, czasJazdy(dlugoscM: r.dlugosc, podejsciaM: r.podejscia));
      expect(r.czas, lessThan(p.czas));
      expect(r.zPowrotem().rowerem, isTrue);
      expect(polaczTrasy([r, prosta(rowerem: true)]).rowerem, isTrue);
      const plan = PlanTrasy([PunktPlanu(20.0, 49.5, RodzajPunktu.start), PunktPlanu(20.0, 49.77, RodzajPunktu.cel)]);
      final o = odcinki(r, plan, powrot: true);
      expect(o.every((x) => x.rowerem), isTrue);
      expect(o.first.czas, r.czas);
      // Beskid Wyspowy leży w obszarze GOT: pieszo są punkty, rowerem nie
      expect(punktyGotTrasy(p, const []), isNotNull);
      expect(punktyGotTrasy(r, const []), isNull);
    });

    test('zapisana trasa rowerowa wraca jako rowerowa', () {
      const plan = PlanTrasy([PunktPlanu(20.0, 49.5, RodzajPunktu.start), PunktPlanu(20.0, 49.77, RodzajPunktu.cel)]);
      final z = ZapisanaTrasa(
        nazwa: 'Rowerem',
        region: 'wyspowy-gorce',
        plan: plan,
        tryb: TrybTrasy.rowerem,
        powrot: false,
        unikajStromych: false,
        tam: prosta(rowerem: true),
      );
      final o = ZapisanaTrasa.zMapy('x', z.doMapy());
      expect(o.tryb, TrybTrasy.rowerem);
      expect(o.tam.rowerem, isTrue);
    });
  });

  group('tryb Rowerem', () {
    test('profil i parametry', () {
      expect(TrybTrasy.rowerem.profil, 'trekking');
      expect(TrybTrasy.szlakami.profil, 'hiking-mountain');
      expect(TrybTrasy.rowerem.poDrogach, isTrue);
      expect(parametryTrasy(TrybTrasy.rowerem), {'ignore_cycleroutes': '0'});
      expect(parametryTrasy(TrybTrasy.rowerem, szlakiRowerowe: false), {'ignore_cycleroutes': '1'});
      // opcja szlaków rowerowych nie zmienia pieszych tras
      expect(parametryTrasy(TrybTrasy.szlakami, szlakiRowerowe: false), parametryTrasy(TrybTrasy.szlakami));
    });

    test('rower nie porównuje się z pieszymi trybami, piesze nie biorą roweru', () {
      expect(trybyDoPorownania(TrybTrasy.rowerem, unikajStromych: true), [TrybTrasy.rowerem]);
      expect(trybyDoPorownania(TrybTrasy.najkrocej, unikajStromych: true), [
        TrybTrasy.najkrocej,
        TrybTrasy.szlakami,
        TrybTrasy.szlakiISkroty,
      ]);
    });
  });

  group('warstwy szlaków rowerowych', () {
    final szablon = jsonEncode({
      'version': 8,
      'sources': {
        'protomaps': {'type': 'vector', 'url': 'pmtiles://{PACZKA}'},
        'szlaki': {'type': 'vector', 'url': 'pmtiles://{SZLAKI}'},
      },
      'layers': [
        {'id': 'woda', 'type': 'fill', 'source': 'protomaps', 'source-layer': 'water'},
        {'id': 'szlaki_obrys', 'type': 'line', 'source': 'szlaki', 'source-layer': 'szlaki'},
        {'id': 'szlaki', 'type': 'line', 'source': 'szlaki', 'source-layer': 'szlaki'},
        {
          'id': 'pois',
          'type': 'symbol',
          'source': 'protomaps',
          'source-layer': 'pois',
          'layout': {
            'text-font': ['NotoSans-Regular'],
          },
        },
      ],
    });

    List<Map<String, dynamic>> warstwy(String styl) =>
        ((jsonDecode(styl) as Map<String, dynamic>)['layers'] as List).cast<Map<String, dynamic>>();

    String styl({required bool rowery}) => stylMozaiki(
      szablon,
      kafle: (w) => 'mozaika://${w.name}/{z}/{x}/{y}',
      granice: const [19.5, 49.4, 20.8, 50.0],
      glify: 'https://x/glify',
      sprite: 'https://x/sprite',
      rowery: rowery,
    );

    test('stary styl dostaje je pod szlakami pieszymi, numery nad nimi; widoczne według opcji', () {
      final l = warstwy(styl(rowery: false));
      final id = [for (final w in l) w['id']];
      expect(id.indexOf('rowery'), lessThan(id.indexOf('szlaki_obrys')));
      expect(id.indexOf('rowery_mtb'), lessThan(id.indexOf('szlaki_obrys')));
      expect(id.indexOf('rowery_opis'), greaterThan(id.indexOf('szlaki')));
      expect(id.indexOf('rowery_opis'), lessThan(id.indexOf('szczyty_baza')));
      for (final w in l.where((w) => warstwyRowerow.contains(w['id']))) {
        expect(w['source'], 'szlaki');
        expect(w['source-layer'], 'rowery');
        expect((w['layout'] as Map)['visibility'], 'none');
      }
      final mtb = l.firstWhere((w) => w['id'] == 'rowery_mtb');
      expect((mtb['paint'] as Map)['line-dasharray'], [1.2, 0.8]);
      expect((l.firstWhere((w) => w['id'] == 'rowery')['paint'] as Map).containsKey('line-dasharray'), isFalse);
      expect(((l.firstWhere((w) => w['id'] == 'rowery_opis')['layout'] as Map)['text-font']), ['NotoSans-Regular']);
      final widoczne = warstwy(styl(rowery: true)).where((w) => warstwyRowerow.contains(w['id']));
      expect(widoczne.map((w) => (w['layout'] as Map)['visibility']), everyElement('visible'));
    });

    test('styl, który już je ma (z danych po 4.12.2026): bez kopii, tylko widoczność', () {
      final raz = szlakiRowerowe(warstwy(szablon), widoczne: false);
      final dwa = szlakiRowerowe(raz, widoczne: true);
      expect(dwa.length, raz.length);
      expect(dwa.where((w) => w['id'] == 'rowery').length, 1);
      expect(dwa.where((w) => warstwyRowerow.contains(w['id'])).map((w) => (w['layout'] as Map)['visibility']), everyElement('visible'));
      // styl bez źródła szlaków bez zmian
      final bez = [
        {'id': 'woda', 'type': 'fill', 'source': 'protomaps'},
      ];
      expect(szlakiRowerowe(bez, widoczne: true), bez);
    });

    test('stara paczka ze szlakami w GeoJSON: warstwy rowerowe znikają (rysowałyby piesze)', () {
      final s = szlakiZGeojson(styl(rowery: true), 'file:///x/szlaki.geojson');
      expect(warstwy(s).where((w) => warstwyRowerow.contains(w['id'])), isEmpty);
      expect(warstwy(s).where((w) => w['id'] == 'szlaki'), hasLength(1));
    });
  });

  test('katalog: region ze szlakami rowerowymi', () {
    Map<String, dynamic> region({bool? rowery}) => {
      'id': 'r',
      'nazwa': 'R',
      'bbox': [19, 49, 20, 50],
      'mapa': {'plik': 'r.pmtiles', 'rozmiar': 1, 'sha256': ''},
      'szlaki': {'plik': 'r-szlaki.pmtiles', 'rozmiar': 1, 'sha256': ''},
      'rd5': ['E15_N45'],
      'rowery': ?rowery,
    };
    expect(RegionPaczki.zJson(region(rowery: true)).rowery, isTrue);
    expect(RegionPaczki.zJson(region()).rowery, isFalse);
  });
}
