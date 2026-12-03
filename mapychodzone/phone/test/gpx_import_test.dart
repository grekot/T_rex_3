import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/konto/zapisana_trasa.dart';
import 'package:mapychodzone/teren/model_terenu.dart';
import 'package:mapychodzone/teren/pmtiles.dart';
import 'package:mapychodzone/teren/wysokosc_punktu.dart';
import 'package:mapychodzone/trasa/gpx.dart';
import 'package:mapychodzone/trasa/gpx_import.dart';
import 'package:mapychodzone/trasa/plan.dart';
import 'package:mapychodzone/trasa/trasa.dart';

PlikGpx _plik(String nazwa) => czytajGpxBajty(File('test/dane/gpx/$nazwa').readAsBytesSync());

String _blad(String nazwa) {
  try {
    _plik(nazwa);
  } on BladGpx catch (e) {
    return e.komunikat;
  }
  fail('$nazwa: oczekiwany BladGpx');
}

void main() {
  group('czytanie plików z różnych źródeł', () {
    test('Garmin: rozszerzenia, czas, tętno; nazwa śladu', () {
      final p = _plik('garmin.gpx');
      expect(p.segmenty, hasLength(1));
      expect(p.liczbaPunktow, 40);
      expect(p.nazwa, '2026-08-14 08:12:00');
      expect(p.segmenty.first.first.wysokosc, closeTo(1000, 0.01));
      expect(p.tylkoPunktyTrasy, isFalse);
    });

    test('Komoot: BOM, nazwa z metadata', () {
      final p = _plik('komoot.gpx');
      expect(p.nazwa, 'Turbacz z Koninek – Gorce');
      expect(p.liczbaPunktow, 40);
    });

    test('Strava: polskie znaki w nazwie śladu', () {
      final p = _plik('strava.gpx');
      expect(p.nazwa, 'Poranna wędrówka');
      expect(p.liczbaPunktow, 40);
    });

    test('Wikiloc: punkty wpt z CDATA i encjami, przedrostek „Wikiloc - ” w nazwie', () {
      final p = _plik('wikiloc.gpx');
      expect(p.nazwa, 'Gorce: na Turbacz');
      expect(p.punkty.map((w) => w.nazwa), ['Koninki', 'Polana Turbaczyk & widok', 'Sklep w Mszanie', 'Turbacz']);
    });

    test('Mapy.com: przedrostek gpx: i rte obok trk (bierzemy ślad)', () {
      final p = _plik('mapy_com.gpx');
      expect(p.nazwa, 'Koninki – Turbacz');
      expect(p.liczbaPunktow, 40);
      expect(p.tylkoPunktyTrasy, isFalse);
    });

    test('GPX 1.0: nazwa w <gpx>, sama trasa rte bez wysokości', () {
      final p = _plik('gpx10_rte.gpx');
      expect(p.nazwa, 'Stara trasa z bloga');
      expect(p.liczbaPunktow, 5);
      expect(p.tylkoPunktyTrasy, isTrue);
      expect(p.segmenty.first.every((q) => q.wysokosc == null), isTrue);
    });

    test('kilka segmentów i śladów, pusty segment, same zera zamiast wysokości', () {
      final p = _plik('wiele_segmentow_bez_wysokosci.gpx');
      expect(p.segmenty.map((s) => s.length), [10, 10, 10]);
      expect(p.nazwa, 'Dzień 1');
      expect(p.segmenty.expand((s) => s).every((q) => q.wysokosc == null), isTrue);
    });

    test('Windows-1250: współrzędne wczytane mimo kodowania', () {
      final p = _plik('windows1250.gpx');
      expect(p.liczbaPunktow, 2);
      expect(p.nazwa, isNotNull);
    });
  });

  group('błędy z czytelnym komunikatem', () {
    test('urwany plik', () => expect(_blad('uszkodzony.gpx'), contains('uszkodzony')));
    test('KML', () => expect(_blad('trasa.kml'), contains('KML')));
    test('tylko punkty bez śladu', () => expect(_blad('tylko_punkty.gpx'), contains('bez śladu')));
    test('pusty plik', () => expect(() => czytajGpxBajty(Uint8List(0)), throwsA(isA<BladGpx>())));
    test('ZIP', () {
      expect(() => czytajGpxBajty(Uint8List.fromList([0x50, 0x4B, 3, 4, 0, 0])), throwsA(isA<BladGpx>()));
    });
    test('zdjęcie zamiast GPX', () {
      expect(() => czytajGpxBajty(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])), throwsA(isA<BladGpx>()));
    });
    test('HTML zamiast GPX', () => expect(() => czytajGpx('<html><body>404</body></html>'), throwsA(isA<BladGpx>())));
    test('błędne współrzędne pominięte', () {
      final p = czytajGpx(
        '<gpx><trk><trkseg><trkpt lat="x" lon="20"/><trkpt lat="49.5" lon="20.1"/>'
        '<trkpt lat="95" lon="20"/><trkpt lat="49.51" lon="20.1"><ele>-32768</ele></trkpt></trkseg></trk></gpx>',
      );
      expect(p.liczbaPunktow, 2);
      expect(p.segmenty.single.last.wysokosc, isNull);
    });
  });

  group('trasa z pliku', () {
    test('długość, przewyższenia i czas DIN jak dla trasy planowanej', () {
      final t = trasaZPliku(_plik('strava.gpx'));
      expect(t.punkty, hasLength(40));
      final prosto = odlegloscM(49.540, 20.100, 49.548, 20.118);
      expect(t.dlugosc, greaterThan(prosto));
      expect(t.dlugosc, lessThan(prosto * 1.5));
      expect(t.podejscia, greaterThan(240));
      expect(t.czas.inMinutes, greaterThan(30));
      expect(t.najwyzej, greaterThan(1240));
    });

    test('kilka segmentów sklejonych w jeden ślad', () {
      final t = trasaZPliku(_plik('wiele_segmentow_bez_wysokosci.gpx'));
      expect(t.punkty, hasLength(30));
      expect(t.punkty.every((p) => p.wysokosc == null), isTrue);
      expect(t.podejscia, 0);
    });

    test('gęsty ślad przerzedzony do limitu punktów, koniec zostaje', () {
      final pkt = [for (var i = 0; i < 5000; i++) '<trkpt lat="${49.5 + i * 0.00001}" lon="20.1"><ele>${500 + i * 0.01}</ele></trkpt>'];
      final p = czytajGpx('<gpx><trk><trkseg>${pkt.join()}</trkseg></trk></gpx>');
      final t = trasaZPliku(p, maks: 1000);
      expect(t.punkty.length, lessThanOrEqualTo(1001));
      expect(t.punkty.length, greaterThan(900));
      expect(t.punkty.last.lat, closeTo(49.5 + 4999 * 0.00001, 1e-9));
      expect(t.dlugosc, closeTo(odlegloscM(49.5, 20.1, 49.5 + 4999 * 0.00001, 20.1), 1));
    });

    test('pojedyncze braki wysokości uzupełnione z sąsiednich punktów', () {
      final p = czytajGpx(
        '<gpx><trk><trkseg>'
        '<trkpt lat="49.50" lon="20.1"><ele>500</ele></trkpt>'
        '<trkpt lat="49.51" lon="20.1"><ele>600</ele></trkpt>'
        '<trkpt lat="49.52" lon="20.1"></trkpt>'
        '<trkpt lat="49.53" lon="20.1"><ele>800</ele></trkpt>'
        '<trkpt lat="49.54" lon="20.1"><ele>900</ele></trkpt>'
        '</trkseg></trk></gpx>',
      );
      final t = trasaZPliku(p);
      expect(t.punkty[2].wysokosc, closeTo(700, 0.01));
    });
  });

  group('import: plan, punkty wpt, zapis', () {
    test('Wikiloc: start i cel nazwane z wpt, punkt przy trasie przystankiem, sklep tylko znacznikiem', () {
      final p = _plik('wikiloc.gpx');
      final imp = importGpx(p, trasaZPliku(p), region: 'wyspowy-gorce');
      final plan = imp.trasa.plan;
      expect(plan.punkty.map((q) => q.rodzaj), [RodzajPunktu.start, RodzajPunktu.przystanek, RodzajPunktu.cel]);
      expect(plan.punkty.map((q) => q.nazwa), ['Koninki', 'Polana Turbaczyk & widok', 'Turbacz']);
      expect(imp.punktyPoza.map((w) => w.nazwa), ['Sklep w Mszanie']);
      expect(imp.trasa.nazwa, 'Gorce: na Turbacz');
      expect(imp.trasa.id, isNull);
      expect(imp.trasa.region, 'wyspowy-gorce');
      // geometria z pliku, nie z BRoutera
      expect(imp.trasa.tam.punkty, hasLength(40));
      // odcinki jak dla trasy planowanej: start → przystanek → cel
      final o = odcinki(imp.trasa.tam, plan);
      expect(o, hasLength(2));
      expect(o.first.dlugosc + o.last.dlugosc, closeTo(imp.trasa.tam.dlugosc, 0.01));
      expect(o.first.dlugosc, closeTo(imp.trasa.tam.dlugosc / 2, imp.trasa.tam.dlugosc * 0.1));
      expect(geojsonPunktowGpx(imp.punktyPoza)['features'], hasLength(1));
    });

    test('zapis w „Moich trasach” zachowuje ślad z pliku i punkty planu', () {
      final p = _plik('wikiloc.gpx');
      final imp = importGpx(p, trasaZPliku(p));
      final z = ZapisanaTrasa.zMapy('id1', imp.trasa.doMapy());
      expect(z.tam.punkty, hasLength(40));
      expect(z.tam.dlugosc, closeTo(imp.trasa.tam.dlugosc, 1));
      expect(z.tam.podejscia, closeTo(imp.trasa.tam.podejscia, 1));
      expect(z.plan.punkty.map((q) => q.nazwa), ['Koninki', 'Polana Turbaczyk & widok', 'Turbacz']);
    });

    test('nazwa z nazwy pliku, gdy GPX jej nie ma; uwagi o rte i segmentach', () {
      final rte = _plik('gpx10_rte.gpx');
      final a = importGpx(rte, trasaZPliku(rte));
      expect(a.uwagi.join(' '), contains('punkty zwrotne'));
      expect(a.uwagi.join(' '), contains('nie ma wysokości'));
      final bez = czytajGpx('<gpx><trk><trkseg><trkpt lat="49.5" lon="20.1"/><trkpt lat="49.51" lon="20.1"/></trkseg></trk></gpx>');
      expect(importGpx(bez, trasaZPliku(bez), nazwaPliku: 'rabka_turbacz.GPX').trasa.nazwa, 'rabka turbacz');
      final seg = _plik('wiele_segmentow_bez_wysokosci.gpx');
      expect(importGpx(seg, trasaZPliku(seg)).uwagi.join(' '), contains('3 części'));
    });

    test('nasz własny eksport wraca z tymi samymi punktami i śladem', () {
      final plan = const PlanTrasy()
          .dodajNaKoncu(20.100, 49.540, nazwa: 'Koninki')
          .dodajNaKoncu(20.118, 49.548, nazwa: 'Turbacz')
          .wstaw(20.109, 49.544, RodzajPunktu.przystanek, nazwa: 'Polana');
      final trasa = Trasa(const [
        PunktTrasy(20.100, 49.540, 1000, 0),
        PunktTrasy(20.109, 49.544, 1100, 780),
        PunktTrasy(20.118, 49.548, 1250, 1560),
      ]);
      final p = czytajGpx(gpxTrasy(nazwa: 'Koninki → Turbacz', trasa: trasa, plan: plan));
      final imp = importGpx(p, trasaZPliku(p));
      expect(imp.trasa.nazwa, 'Koninki → Turbacz');
      expect(imp.trasa.plan.punkty.map((q) => q.nazwa), ['Koninki', 'Polana', 'Turbacz']);
      expect(imp.trasa.tam.punkty.map((q) => q.wysokosc), [1000, 1100, 1250]);
      expect(imp.punktyPoza, isEmpty);
    });
  });

  test('wysokości z modelu terenu, gdy plik ich nie ma (pod Turbaczem)', () async {
    final plik = File('test/dane/teren_turbacz.pmtiles').readAsBytesSync();
    final model = ModelTerenu(PMTiles((od, dl) async => Uint8List.sublistView(plik, od, od + dl)));
    // szczyt Turbacza 1310 m
    expect(await wysokoscTerenu(model, 20.1109, 49.5432), closeTo(1300, 25));
    expect(await wysokoscTerenu(model, 10, 10), isNull);

    final p = _plik('wiele_segmentow_bez_wysokosci.gpx');
    final t = await uzupelnijWysokosci(trasaZPliku(p), (x, y) => wysokoscTerenu(model, x, y));
    expect(t.punkty.every((q) => q.wysokosc != null), isTrue);
    expect(t.najnizej, greaterThan(800));
    expect(t.podejscia, greaterThan(50));
    expect(t.dlugosc, trasaZPliku(p).dlugosc);
    // trasa z wysokościami z pliku zostaje bez zmian
    final zPliku = trasaZPliku(_plik('strava.gpx'));
    expect(identical(await uzupelnijWysokosci(zPliku, (x, y) async => 1), zPliku), isTrue);
  });
}
