import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/trasa/got.dart';
import 'package:mapychodzone/trasa/plan.dart';
import 'package:mapychodzone/trasa/trasa.dart';
import 'package:mapychodzone/ui/punkty_got.dart';
import 'package:mapychodzone/wedrowki/slad.dart';

/// Ślad prosto na północ: [n] pozycji co [krok] m, wysokości z [h], co minutę od [start].
List<PunktSladu> slad(DateTime start, int n, {double krok = 100, double Function(int)? h, double lat0 = 49.5}) => [
  for (var i = 0; i < n; i++)
    PunktSladu(
      czas: start.add(Duration(minutes: i)),
      lat: lat0 + i * krok / 111195,
      lon: 20.1,
      wysokosc: h?.call(i) ?? 800,
      dokladnosc: 5,
    ),
];

void main() {
  group('regulamin § 6 pkt 2: 1 pkt za km i za 100 m podejść, w górę od 0,5 km i 50 m', () {
    test('kilometry', () {
      expect(punktyGotZaKm(0), 0);
      expect(punktyGotZaKm(490), 0);
      expect(punktyGotZaKm(500), 1);
      expect(punktyGotZaKm(1000), 1);
      expect(punktyGotZaKm(1499), 1);
      expect(punktyGotZaKm(1500), 2);
      expect(punktyGotZaKm(12400), 12);
      expect(punktyGotZaKm(12500), 13);
    });

    test('podejścia', () {
      expect(punktyGotZaPodejscia(0), 0);
      expect(punktyGotZaPodejscia(49), 0);
      expect(punktyGotZaPodejscia(50), 1);
      expect(punktyGotZaPodejscia(149), 1);
      expect(punktyGotZaPodejscia(150), 2);
      expect(punktyGotZaPodejscia(650), 7);
    });

    test('odcinek: suma za km i za podejścia (9,5 km i 650 m → 10 + 7)', () {
      const o = OdcinekGot(opis: 'Koninki – Turbacz', dlugosc: 9500, podejscia: 650);
      expect((o.zaKm, o.zaPodejscia, o.punkty), (10, 7, 17));
      expect(PunktyGot.calosc(9500, 650).krotko, 'ok. 17 pkt GOT');
    });

    test('każdy odcinek zaokrąglany osobno (§ 18 pkt 3)', () {
      const pol = OdcinekGot(opis: 'a', dlugosc: 2400, podejscia: 140);
      // osobno: 2 + 1 dwa razy; razem 4,8 km i 280 m dałoby 5 + 3
      expect(const PunktyGot([pol, pol]).suma, 6);
      expect(PunktyGot.calosc(4800, 280).suma, 8);
    });
  });

  group('limit 50 pkt dziennie (§ 6 pkt 3)', () {
    test('plan: suma bez obcinania, ale z ostrzeżeniem', () {
      final got = PunktyGot.calosc(40000, 2000); // 40 + 20
      expect(got.zaliczone, 60);
      expect(got.ponadLimit, isTrue);
    });

    test('wędrówka: każdy dzień obcięty do 50', () {
      const got = PunktyGot(dniami: true, [
        OdcinekGot(opis: '1', dlugosc: 40000, podejscia: 2000), // 60 → 50
        OdcinekGot(opis: '2', dlugosc: 10000, podejscia: 500), // 15
      ]);
      expect(got.suma, 75);
      expect(got.zaliczone, 65);
      expect(got.ponadLimit, isTrue);
    });
  });

  group('obszar GOT (§ 7): góry polskie, Sudety i Karpaty w CZ i SK', () {
    test('szczyty w obszarze', () {
      expect(wObszarzeGot(49.543, 20.111), isTrue, reason: 'Turbacz');
      expect(wObszarzeGot(50.736, 15.740), isTrue, reason: 'Śnieżka');
      expect(wObszarzeGot(50.083, 17.231), isTrue, reason: 'Praděd');
      expect(wObszarzeGot(49.164, 20.134), isTrue, reason: 'Gerlach');
      expect(wObszarzeGot(49.179, 18.985), isTrue, reason: 'Veľký Kriváň, Mała Fatra');
      expect(wObszarzeGot(49.546, 18.446), isTrue, reason: 'Lysá hora');
      expect(wObszarzeGot(50.892, 20.898), isTrue, reason: 'Łysica');
      expect(wObszarzeGot(49.072, 22.725), isTrue, reason: 'Tarnica');
    });

    test('poza obszarem', () {
      expect(wObszarzeGot(45.833, 6.865), isFalse, reason: 'Mont Blanc');
      expect(wObszarzeGot(52.230, 21.010), isFalse, reason: 'Warszawa');
      expect(wObszarzeGot(50.061, 19.937), isFalse, reason: 'Kraków');
      expect(wObszarzeGot(51.110, 17.030), isFalse, reason: 'Wrocław');
      expect(wObszarzeGot(48.160, 24.500), isFalse, reason: 'Howerla (Ukraina, poza zakresem aplikacji)');
    });

    test('trasa liczy się, gdy co najmniej połowa punktów jest w obszarze', () {
      expect(trasaWObszarzeGot([(49.5, 20.1), (49.6, 20.1), (52.2, 21.0)]), isTrue);
      expect(trasaWObszarzeGot([(49.5, 20.1), (52.2, 21.0), (52.3, 21.0)]), isFalse);
      expect(trasaWObszarzeGot(const []), isFalse);
    });
  });

  group('trasa z BRoutera', () {
    test('Koninki → Turbacz: cała trasa jednym odcinkiem', () {
      final t = Trasa.zGeojsonBRoutera(File('test/dane/brouter_koninki_turbacz.geojson').readAsStringSync());
      final got = punktyGotTrasy(t, const [])!;
      expect(got.odcinki, hasLength(1));
      expect(got.suma, punktyGotZaKm(t.dlugosc) + punktyGotZaPodejscia(t.podejscia));
      expect(got.suma, greaterThan(5));
    });

    test('z odcinkami między przystankami: suma odcinków', () {
      final t = Trasa([const PunktTrasy(20.1, 49.5, 800, 0), const PunktTrasy(20.2, 49.5, 1300, 7300)]);
      const odc = [
        Odcinek(odIndeksu: 0, doIndeksu: 1, dlugosc: 3400, podejscia: 360, zejscia: 0),
        Odcinek(odIndeksu: 1, doIndeksu: 2, dlugosc: 3900, podejscia: 140, zejscia: 0),
      ];
      final got = punktyGotTrasy(t, odc, opis: (o) => 'do ${o.doIndeksu}')!;
      expect([for (final o in got.odcinki) (o.opis, o.punkty)], [('do 1', 3 + 4), ('do 2', 4 + 1)]);
      expect(got.suma, 12);
    });

    test('trasa poza górami GOT: brak punktów', () {
      final t = Trasa([const PunktTrasy(6.86, 45.83, 4000, 0), const PunktTrasy(6.87, 45.84, 4800, 1500)]);
      expect(punktyGotTrasy(t, const []), isNull);
    });
  });

  group('wędrówka z zapisanego śladu', () {
    test('jeden dzień: 10 km i 500 m podejścia → 15 pkt', () {
      // 101 pozycji co 100 m = 10 km, wysokość rośnie o 5 m na pozycję = 500 m
      final p = slad(DateTime(2026, 7, 4, 8), 101, h: (i) => 700 + 5.0 * i);
      final got = punktyGotWedrowki(p)!;
      expect(got.odcinki, hasLength(1));
      expect(got.odcinki.single.opis, '4.07.2026');
      expect(got.zaliczone, 15);
      expect(got.krotko, 'ok. 15 pkt GOT');
    });

    test('dwa dni liczą się osobno', () {
      final p = [
        ...slad(DateTime(2026, 7, 4, 8), 31), // 3 km
        ...slad(DateTime(2026, 7, 5, 8), 61, lat0: 49.6), // 6 km
      ];
      final got = punktyGotWedrowki(p)!;
      expect([for (final o in got.odcinki) o.punkty], [3, 6]);
      expect(got.zaliczone, 9);
    });

    test('wędrówka poza górami GOT: brak punktów', () {
      expect(punktyGotWedrowki(slad(DateTime(2026, 7, 4), 20, lat0: 52.2)), isNull);
    });
  });
}
