import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mapychodzone/pogoda/open_meteo.dart';
import 'package:mapychodzone/pogoda/ostrzezenia_pogody.dart';
import 'package:mapychodzone/pogoda/prognoza.dart';
import 'package:mapychodzone/pogoda/punkty_pogody.dart';
import 'package:mapychodzone/trasa/plan.dart';
import 'package:mapychodzone/trasa/trasa.dart';
import 'package:mapychodzone/ui/pogoda_trasy.dart';

/// Prawdziwa odpowiedź open-meteo (3 punkty: Palenica 1014 m, Kasprowy 1987 m, Palenica; 4–5.12.2026).
final _probka = File('test/dane/pogoda_open_meteo.json').readAsStringSync();

Trasa _halaKoziWierch() =>
    Trasa.zGeojsonBRoutera(File('test/dane/brouter_hala_kozi_wierch.geojson').readAsStringSync());

PunktPogody _punkt(String nazwa, Duration po, {RolaPunktu rola = RolaPunktu.naTrasie, double? h = 1000}) =>
    PunktPogody(nazwa: nazwa, rola: rola, indeks: 0, lat: 49.2, lon: 19.9, wysokosc: h, odStartu: 0, poCzasie: po);

/// Prognoza na 4.12.2026 z jedną zmienioną godziną.
PrognozaMiejsca _prognoza({Map<int, GodzinaPogody Function(DateTime)> zmiany = const {}}) => PrognozaMiejsca(
  lat: 49.2,
  lon: 19.9,
  wysokosc: 1000,
  godziny: [
    for (var h = 0; h < 48; h++)
      (zmiany[h] ?? (c) => GodzinaPogody(czas: c, kod: 1, porywy: 20))(DateTime(2026, 12, 4, h)),
  ],
  slonce: {
    DateTime(2026, 12, 4): (wschod: DateTime(2026, 12, 4, 7, 17), zachod: DateTime(2026, 12, 4, 15, 42)),
    DateTime(2026, 12, 5): (wschod: DateTime(2026, 12, 5, 7, 18), zachod: DateTime(2026, 12, 5, 15, 42)),
  },
);

void main() {
  group('odczyt odpowiedzi open-meteo', () {
    test('kilka punktów: tablica w kolejności współrzędnych', () {
      final p = prognozyZOpenMeteo(_probka);
      expect(p, hasLength(3));
      expect(p[0].wysokosc, 1014);
      expect(p[1].wysokosc, 1987);
      expect(p[0].godziny, hasLength(48));

      final g = p[0].oGodzinie(DateTime(2026, 12, 4, 10))!;
      expect(g.temperatura, 2.0);
      expect(g.odczuwalna, -1.4);
      expect(g.dzien, isTrue);
      expect(p[0].oGodzinie(DateTime(2026, 12, 4, 2))!.dzien, isFalse);
      expect(p[0].oGodzinie(DateTime(2026, 12, 4, 9))!.widzialnosc, 29020);
      expect(p[0].oGodzinie(DateTime(2026, 12, 4, 13))!.kod, 1);
      expect(p[1].oGodzinie(DateTime(2026, 12, 4, 8))!.porywy, 21.6);
      // na Kasprowym zimniej niż na Palenicy (przeliczenie na wysokość)
      expect(p[1].oGodzinie(DateTime(2026, 12, 4, 10))!.temperatura!, lessThan(g.temperatura! - 5));

      final s = p[0].slonceW(DateTime(2026, 12, 4, 12))!;
      expect(s.wschod, DateTime(2026, 12, 4, 7, 17));
      expect(s.zachod, DateTime(2026, 12, 4, 15, 42));
      expect(p[0].slonceW(DateTime(2026, 12, 6)), isNull);
    });

    test('jeden punkt: sam obiekt', () {
      final pierwszy = (jsonDecode(_probka) as List).first;
      final p = prognozyZOpenMeteo(jsonEncode(pierwszy));
      expect(p, hasLength(1));
      expect(p.single.oGodzinie(DateTime(2026, 12, 4, 10))!.temperatura, 2.0);
    });

    test('brakujące wartości i błąd API', () {
      final p = prognozyZOpenMeteo(
        '{"latitude":1,"longitude":2,"hourly":{"time":["2026-12-04T10:00"],"temperature_2m":[null],"weather_code":[95]}}',
      );
      final g = p.single.godziny.single;
      expect(g.temperatura, isNull);
      expect(g.widzialnosc, isNull);
      expect(g.burza, isTrue);
      expect(() => prognozyZOpenMeteo('{"error":true,"reason":"zła data"}'), throwsFormatException);
    });

    test('najbliższa pełna godzina', () {
      final p = prognozyZOpenMeteo(_probka).first;
      expect(p.oGodzinie(DateTime(2026, 12, 4, 10, 29))!.czas, DateTime(2026, 12, 4, 10));
      expect(p.oGodzinie(DateTime(2026, 12, 4, 10, 30))!.czas, DateTime(2026, 12, 4, 11));
      expect(p.oGodzinie(DateTime(2026, 12, 4, 23, 45))!.czas, DateTime(2026, 12, 5));
      expect(p.oGodzinie(DateTime(2026, 12, 7, 10)), isNull);
    });

    test('opisy kodów WMO po polsku', () {
      expect(opisKoduWmo(0), 'słonecznie');
      expect(opisKoduWmo(0, dzien: false), 'bezchmurnie');
      expect(opisKoduWmo(3), 'pochmurno');
      expect(opisKoduWmo(45), 'mgła');
      expect(opisKoduWmo(63), 'deszcz');
      expect(opisKoduWmo(75), 'intensywny śnieg');
      expect(opisKoduWmo(81), 'przelotne opady deszczu');
      expect(opisKoduWmo(95), 'burza');
      expect(opisKoduWmo(99), 'burza z gradem');
      expect(opisKoduWmo(20), 'pochmurno'); // kod spoza open-meteo: przedział
      expect(jestBurza(96), isTrue);
      expect(jestBurza(82), isFalse);
    });
  });

  group('punkty i godziny na trasie', () {
    test('czas DIN do końca trasy to czas całej trasy, rośnie wzdłuż trasy', () {
      final t = _halaKoziWierch();
      expect(czasDoPunktu(t, 0), Duration.zero);
      expect(czasDoPunktu(t, t.punkty.length - 1), t.czas);
      var poprzedni = Duration.zero;
      for (var i = 0; i < t.punkty.length; i += 10) {
        final c = czasDoPunktu(t, i);
        expect(c >= poprzedni, isTrue, reason: 'punkt $i');
        poprzedni = c;
      }
    });

    test('start, najwyższy punkt i cel', () {
      final t = _halaKoziWierch();
      final p = punktyPogody(t);
      expect(p.first.rola, RolaPunktu.start);
      expect(p.first.indeks, 0);
      expect(p.last.indeks, t.punkty.length - 1);
      expect(p.last.poCzasie, t.czas);
      final najwyzsze = p.where((x) => x.najwyzej).toList();
      expect(najwyzsze, hasLength(1));
      // najwyższy punkt albo punkt, który i tak jest w prognozie, bliżej niż 300 m od niego
      expect((najwyzsze.single.wysokosc! - t.najwyzej!).abs(), lessThan(30));
      for (var i = 1; i < p.length; i++) {
        expect(p[i].indeks > p[i - 1].indeks, isTrue);
        expect(p[i].poCzasie >= p[i - 1].poCzasie, isTrue);
      }
    });

    test('przystanek z planu trafia w swoje miejsce na trasie, nazwy z planu', () {
      final t = _halaKoziWierch();
      final s = t.punkty[t.punkty.length ~/ 3];
      final plan = PlanTrasy([
        PunktPlanu(t.punkty.first.lon, t.punkty.first.lat, RodzajPunktu.start),
        PunktPlanu(s.lon + 0.0001, s.lat, RodzajPunktu.przystanek, nazwa: 'Schronisko'),
        PunktPlanu(t.punkty.last.lon, t.punkty.last.lat, RodzajPunktu.cel),
      ]);
      final p = punktyPogody(t, plan: plan, nazwa: (i) => 'P$i');
      final przystanek = p.singleWhere((x) => x.rola == RolaPunktu.przystanek);
      expect(przystanek.nazwa, 'P1');
      expect(odlegloscM(przystanek.lat, przystanek.lon, s.lat, s.lon), lessThan(30));
      expect(p.first.nazwa, 'P0');
      expect(p.last.nazwa, 'P2');
    });

    test('powrót tą samą drogą: punkt zawrócenia w połowie, na końcu powrót na start', () {
      final tam = _halaKoziWierch();
      final t = tam.zPowrotem();
      final plan = PlanTrasy([
        PunktPlanu(tam.punkty.first.lon, tam.punkty.first.lat, RodzajPunktu.start),
        PunktPlanu(tam.punkty.last.lon, tam.punkty.last.lat, RodzajPunktu.cel),
      ]);
      final p = punktyPogody(t, plan: plan, powrot: true);
      final cel = p.singleWhere((x) => x.rola == RolaPunktu.cel);
      expect(cel.indeks, tam.punkty.length - 1);
      expect(cel.nazwa, 'Punkt zawrócenia');
      expect(p.last.rola, RolaPunktu.powrot);
      expect(p.last.poCzasie, t.czas);
    });

    test('długa trasa: punkty pośrednie co najwyżej co 2,5 h, razem do 8', () {
      // 40 km po płaskim: 10 h marszu
      final t = Trasa([for (var i = 0; i <= 400; i++) PunktTrasy(19.0 + i * 0.001388, 49.5, 600, i * 100.0)]);
      final p = punktyPogody(t);
      expect(p.length, inInclusiveRange(4, 8));
      expect(p.where((x) => x.rola == RolaPunktu.naTrasie), isNotEmpty);
      for (var i = 1; i < p.length; i++) {
        expect(p[i].poCzasie - p[i - 1].poCzasie, lessThanOrEqualTo(const Duration(hours: 2, minutes: 31)));
      }
      // krótka trasa (8 km, 2 h) bez punktów pośrednich
      final krotka = Trasa([for (var i = 0; i <= 80; i++) PunktTrasy(19.0 + i * 0.001388, 49.5, 600, i * 100.0)]);
      expect(punktyPogody(krotka).map((x) => x.rola), [RolaPunktu.start, RolaPunktu.cel]);
    });

    test('wysokości do zapytania: luki uzupełnione najbliższą znaną', () {
      expect(uzupelnijWysokosci([null, null]), isNull);
      expect(uzupelnijWysokosci([null, 1200, null, 900]), [1200, 1200, 1200, 900]);
    });
  });

  group('ostrzeżenia', () {
    final start = DateTime(2026, 12, 4, 8);

    test('spokojna pogoda i powrót za dnia: brak ostrzeżeń', () {
      final punkty = [_punkt('Start', Duration.zero), _punkt('Cel', const Duration(hours: 5))];
      expect(ostrzezeniaPogody(punkty: punkty, prognozy: [_prognoza(), _prognoza()], start: start), isEmpty);
    });

    test('burza w czasie wędrówki', () {
      final punkty = [_punkt('Start', Duration.zero), _punkt('Szczyt', const Duration(hours: 3))];
      final burza = _prognoza(zmiany: {12: (c) => GodzinaPogody(czas: c, kod: 95)});
      final o = ostrzezeniaPogody(
        punkty: punkty,
        prognozy: [_prognoza(), burza],
        start: start.add(const Duration(hours: 2)),
      );
      expect(o.map((x) => x.rodzaj), [RodzajOstrzezenia.burza]);
      expect(o.single.tekst, contains('12:00'));
      expect(o.single.tekst, contains('Szczyt'));
      // burza po zejściu się nie liczy
      expect(ostrzezeniaPogody(punkty: punkty, prognozy: [_prognoza(), burza], start: start), isEmpty);
    });

    test('porywy od 60 km/h w godzinie przejścia', () {
      final punkty = [_punkt('Start', Duration.zero), _punkt('Grań', const Duration(hours: 4))];
      final wiatr = _prognoza(zmiany: {12: (c) => GodzinaPogody(czas: c, porywy: 72.4)});
      final o = ostrzezeniaPogody(punkty: punkty, prognozy: [_prognoza(), wiatr], start: start);
      expect(o.map((x) => x.rodzaj), [RodzajOstrzezenia.wiatr]);
      expect(o.single.tekst, contains('72 km/h'));
      expect(o.single.tekst, contains('Grań'));
      // 59 km/h jeszcze bez ostrzeżenia
      final slabszy = _prognoza(zmiany: {12: (c) => GodzinaPogody(czas: c, porywy: 59)});
      expect(ostrzezeniaPogody(punkty: punkty, prognozy: [_prognoza(), slabszy], start: start), isEmpty);
    });

    test('dojście po zachodzie słońca', () {
      final punkty = [_punkt('Start', Duration.zero), _punkt('Cel', const Duration(hours: 7, minutes: 50))];
      final o = ostrzezeniaPogody(punkty: punkty, prognozy: [_prognoza(), _prognoza()], start: start);
      expect(o.map((x) => x.rodzaj), [RodzajOstrzezenia.zmrok]);
      expect(o.single.tekst, contains('15:50'));
      expect(o.single.tekst, contains('15:42'));
      // tuż przed zachodem: bez ostrzeżenia
      final wczesniej = [_punkt('Start', Duration.zero), _punkt('Cel', const Duration(hours: 7, minutes: 30))];
      expect(ostrzezeniaPogody(punkty: wczesniej, prognozy: [_prognoza(), _prognoza()], start: start), isEmpty);
      // po północy też
      final noc = ostrzezeniaPogody(
        punkty: [_punkt('Start', Duration.zero), _punkt('Cel', const Duration(hours: 5))],
        prognozy: [_prognoza(), _prognoza()],
        start: DateTime(2026, 12, 4, 21),
      );
      expect(noc.single.tekst, contains('następnego dnia'));
    });
  });

  group('open-meteo: zapytanie, pamięć, brak sieci', () {
    final punkty = [
      _punkt('Start', Duration.zero, h: 1014),
      _punkt('Kasprowy', const Duration(hours: 3), h: 1987),
      _punkt('Powrót', const Duration(hours: 6), h: null),
    ];
    final teraz = DateTime(2026, 12, 4, 6);
    setUp(OpenMeteo.wyczyscPamiec);

    test('adres: punkty, wysokości, dzień i następny', () async {
      Uri? zapytanie;
      var ile = 0;
      final om = OpenMeteo(
        klient: MockClient((r) async {
          zapytanie = r.url;
          ile++;
          return http.Response.bytes(utf8.encode(_probka), 200);
        }),
      );
      final p = await om.prognoza(punkty, DateTime(2026, 12, 4), teraz: teraz);
      expect(p, hasLength(3));
      final q = zapytanie!.queryParameters;
      expect(zapytanie!.host, 'api.open-meteo.com');
      expect(q['elevation'], '1014,1987,1987');
      expect(q['latitude']!.split(','), hasLength(3));
      expect(q['start_date'], '2026-12-04');
      expect(q['end_date'], '2026-12-05');
      expect(q['timezone'], 'auto');
      expect(q['hourly'], contains('wind_gusts_10m'));
      expect(q['daily'], 'sunrise,sunset');

      // drugi raz w ciągu 30 min: z pamięci
      await om.prognoza(punkty, DateTime(2026, 12, 4), teraz: teraz.add(const Duration(minutes: 20)));
      expect(ile, 1);
      // po 30 min: znowu z sieci
      await om.prognoza(punkty, DateTime(2026, 12, 4), teraz: teraz.add(const Duration(minutes: 31)));
      expect(ile, 2);
    });

    test('ostatni dzień prognozy: bez następnego dnia', () async {
      Uri? zapytanie;
      final om = OpenMeteo(
        klient: MockClient((r) async {
          zapytanie = r.url;
          return http.Response.bytes(utf8.encode(_probka), 200);
        }),
      );
      await om.prognoza(punkty, DateTime(2026, 12, 19), teraz: teraz);
      expect(zapytanie!.queryParameters['end_date'], '2026-12-19');
    });

    test('bez internetu: BrakSieciPogody, błąd serwera: BladPogody', () async {
      final offline = OpenMeteo(klient: MockClient((_) async => throw http.ClientException('Failed host lookup')));
      await expectLater(offline.prognoza(punkty, DateTime(2026, 12, 4), teraz: teraz), throwsA(isA<BrakSieciPogody>()));
      final blad = OpenMeteo(klient: MockClient((_) async => http.Response('{"error":true}', 500)));
      await expectLater(blad.prognoza(punkty, DateTime(2026, 12, 4), teraz: teraz), throwsA(isA<BladPogody>()));
      final zaMalo = OpenMeteo(
        klient: MockClient((_) async => http.Response(jsonEncode((jsonDecode(_probka) as List).first), 200)),
      );
      await expectLater(zaMalo.prognoza(punkty, DateTime(2026, 12, 4), teraz: teraz), throwsA(isA<BladPogody>()));
    });
  });

  group('okno pogody', () {
    test('domyślny start: dziś, jeśli zdążysz wrócić za dnia, inaczej jutro 8:00', () {
      final (d1, s1) = domyslnyStart(DateTime(2026, 12, 4, 6, 10), const Duration(hours: 6));
      expect(d1, DateTime(2026, 12, 4));
      expect(s1, const TimeOfDay(hour: 7, minute: 0));
      final (d2, s2) = domyslnyStart(DateTime(2026, 12, 4, 10, 30), const Duration(hours: 5));
      expect((d2, s2), (DateTime(2026, 12, 4), const TimeOfDay(hour: 11, minute: 0)));
      final (d3, s3) = domyslnyStart(DateTime(2026, 12, 4, 15, 30), const Duration(hours: 5));
      expect((d3, s3), (DateTime(2026, 12, 5), const TimeOfDay(hour: 8, minute: 0)));
      // latem dłuższy dzień: wyjście o 14:00 na 5 h jeszcze dziś
      final (d5, s5) = domyslnyStart(DateTime(2026, 7, 4, 13, 30), const Duration(hours: 5));
      expect((d5, s5), (DateTime(2026, 7, 4), const TimeOfDay(hour: 14, minute: 0)));
      final (d6, _) = domyslnyStart(DateTime(2026, 12, 4, 13, 30), const Duration(hours: 5));
      expect(d6, DateTime(2026, 12, 5));
      final (d4, _) = domyslnyStart(DateTime(2026, 12, 4, 23, 30), Duration.zero);
      expect(d4, DateTime(2026, 12, 5));
    });

    test('nazwy dni', () {
      final dzis = DateTime(2026, 12, 3);
      expect(nazwaDnia(dzis, dzis), 'Dziś');
      expect(nazwaDnia(DateTime(2026, 12, 4), dzis), 'Jutro');
      expect(nazwaDnia(DateTime(2026, 12, 5), dzis), 'sb 5.12');
      expect(stopnie(-2.6), '−3°');
      expect(stopnie(4.4), '4°');
    });

    testWidgets('pokazuje punkty, wschód i zachód, ostrzeżenie o zmroku', (tester) async {
      OpenMeteo.wyczyscPamiec();
      final om = OpenMeteo(klient: MockClient((_) async => http.Response.bytes(utf8.encode(_probka), 200)));
      final punkty = [
        _punkt('Start: Palenica', Duration.zero, rola: RolaPunktu.start, h: 1014),
        _punkt('Kasprowy Wierch', const Duration(hours: 4), rola: RolaPunktu.najwyzej, h: 1987),
        _punkt('Powrót na start', const Duration(hours: 9), rola: RolaPunktu.powrot, h: 1014),
      ];
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PogodaTrasy(punkty: punkty, openMeteo: om, teraz: DateTime(2026, 12, 4, 6)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Pogoda na trasie'), findsOneWidget);
      expect(find.text('Dziś'), findsOneWidget);
      expect(find.text('Start 7:00'), findsOneWidget);
      expect(find.text('Wschód 7:17 · zachód 15:42'), findsOneWidget);
      expect(find.text('Kasprowy Wierch'), findsOneWidget);
      expect(find.textContaining('po zachodzie słońca'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('bez internetu: komunikat zamiast błędu', (tester) async {
      OpenMeteo.wyczyscPamiec();
      final om = OpenMeteo(klient: MockClient((_) async => throw http.ClientException('offline')));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PogodaTrasy(punkty: [_punkt('Start', Duration.zero)], openMeteo: om, teraz: DateTime(2026, 12, 4, 6)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Brak internetu'), findsOneWidget);
      expect(find.text('Spróbuj ponownie'), findsOneWidget);
    });
  });
}
