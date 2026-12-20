import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/mapa/punkty_nazwane.dart';
import 'package:mapychodzone/trasa/brouter.dart';
import 'package:mapychodzone/trasa/plan.dart';
import 'package:mapychodzone/trasa/trasa.dart';
import 'package:mapychodzone/trasa/trasy_na_szczyt.dart';
import 'package:mapychodzone/ui/karta_miejsca.dart';
import 'package:mapychodzone/mapa/o_miejscu.dart';
import 'package:mapychodzone/ui/trasy_na_szczyt.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Szczyt i parkingi wokół (ok. 111 m na 0,001° szerokości).
const szczyt = ObiektNaMapie('szczyt', 'Turbacz', 20.0, 49.5, 1310, ranga: 1);

ObiektNaMapie parking(String nazwa, double dLat, {int ranga = 3}) =>
    ObiektNaMapie('parking', nazwa, 20.0, 49.5 + dLat, null, ranga: ranga);

/// Trasa na północ od [lat] o długości [m] metrów, wysokość liniowo od [h0] do [h1].
List<List<double>> linia(double lat, double m, double h0, double h1, {int kroki = 50}) => [
      for (var i = 0; i <= kroki; i++)
        [20.0, lat + m / 111195 * i / kroki, h0 + (h1 - h0) * i / kroki],
    ];

String geojson(List<List<double>> wsp) => jsonEncode({
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'properties': {
            'messages': [
              ['Distance', 'WayTags'],
              ['10', 'highway=path'],
            ],
          },
          'geometry': {'type': 'LineString', 'coordinates': wsp},
        },
      ],
    });

/// BRouter na niby: trasa zależy od parkingu (szerokości startu) i od unikania stromych.
class _Udawany extends Trasownik {
  _Udawany(this.trasy);
  final List<List<double>>? Function(double latStartu, bool strome) trasy;
  int zapytan = 0;

  @override
  Future<String> geojson(
    List<(double, double)> punkty,
    Map<String, String> parametry, {
    List<Omijanie> omijaj = const [],
    String profil = profilPieszy,
  }) async {
    zapytan++;
    final t = trasy(punkty.first.$2, parametry.containsKey('uphillcostvalue'));
    if (t == null) throw BladTrasy('Punkt poza danymi tras');
    return _geojson(t);
  }
}

String _geojson(List<List<double>> t) => geojson(t);

void main() {
  test('parkingi: najbliższe przy początku szlaku (ranga 3), do 12 km, bez powtórzeń, najwyżej 4', () {
    final obiekty = [
      parking('Daleki', -0.12), // ok. 13 km
      parking('Przy drodze', -0.005, ranga: 4),
      parking('A', -0.01),
      parking('A (drugi region)', -0.01001),
      parking('B', 0.02),
      parking('C', -0.03),
      parking('D', 0.04),
      parking('E', 0.05),
      const ObiektNaMapie('schronisko', 'Schronisko', 20.0, 49.501, 1280),
    ];
    expect(parkingiDoSzczytu(obiekty, szczyt.lat, szczyt.lon).map((p) => p.nazwa), ['A', 'B', 'C', 'D']);
    // bez parkingów przy szlaku: najbliższe jakiekolwiek
    expect(
      parkingiDoSzczytu([parking('Przy drodze', -0.005, ranga: 4), parking('Daleki', -0.12)], szczyt.lat, szczyt.lon)
          .map((p) => p.nazwa),
      ['Przy drodze'],
    );
    expect(parkingiDoSzczytu(const [], szczyt.lat, szczyt.lon), isEmpty);
  });

  test('nachylenie: średnie na 100 m, pojedynczy skok modelu terenu go nie zawyża', () {
    // 1 km: 500 m płasko, potem 100 m w górę na 500 m (20 %)
    final wsp = [...linia(49.5, 500, 800, 800), ...linia(49.5 + 500 / 111195, 500, 800, 900).skip(1)];
    final t = Trasa.zGeojsonBRoutera(geojson(wsp));
    expect(maksNachylenie(t), closeTo(20, 0.5));
    // skok o 10 m na 10 m (100 %) w płaskim odcinku: na 100 m to tylko ok. 10 %
    final skok = linia(49.5, 1000, 500, 500, kroki: 100);
    skok[50][2] = 510;
    expect(maksNachylenie(Trasa.zGeojsonBRoutera(geojson(skok))), lessThan(11));
    // trasa krótsza niż 100 m: liczy się cała
    expect(maksNachylenie(Trasa.zGeojsonBRoutera(geojson(linia(49.5, 50, 500, 510)))), closeTo(20, 0.5));
  });

  test('trzy wersje: najkrótsza, najszybsza (czas DIN), najłagodniejsza; parking bez trasy pominięty', () async {
    final a = parking('A', -0.009), b = parking('B', -0.036), c = parking('C', -0.018);
    final d = parking('D', -0.011), e = parking('E', 0.02);
    final trasownik = _Udawany((lat, strome) {
      if ((lat - a.lat).abs() < 1e-6) {
        // A: 1 km stromo (300 m, 30 %); bez stromych 1,9 km po ok. 16 %
        return strome ? linia(lat, 1900, 1010, 1310) : linia(lat, 1000, 1010, 1310);
      }
      if ((lat - b.lat).abs() < 1e-6) return linia(lat, 4000, 1010, 1310); // 7,5 %, ale 4× dłuższa
      if ((lat - c.lat).abs() < 1e-6) return linia(lat, 1800, 810, 1310); // ok. 28 %
      if ((lat - d.lat).abs() < 1e-6) return linia(lat, 1200, 1160, 1310); // wysoko: 150 m podejścia (12,5 %)
      return null; // E: poza danymi tras
    });
    final postep = <int>[];
    final trasy = await policzTrasyNaSzczyt(trasownik, szczyt, [a, b, c, d, e], postep: (z, w) => postep.add(z));
    expect(postep.last, 15); // 5 parkingów × 3 ustawienia
    expect(trasy.where((t) => identical(t.parking, e)), isEmpty);

    final w = wybierzWarianty(trasy);
    expect(w[WariantTrasy.najkrotsza]!.map((t) => t.parking.nazwa), ['A', 'D', 'C']);
    // czas DIN: D 1,2 km i 150 m w górę (39 min), A 1 km i 300 m (68 min), B 4 km i 300 m (1,5 h)
    expect(w[WariantTrasy.najszybsza]!.map((t) => t.parking.nazwa), ['D', 'A', 'B']);
    // B (7,5 %) odpada: 4 km to ponad 2× najkrótsza (1 km)
    expect(w[WariantTrasy.najlagodniejsza]!.map((t) => t.parking.nazwa), ['D', 'A', 'C']);
    // z A najłagodniej wariantem bez stromych (ok. 16 %), nie najkrótszym (30 %)
    final zA = w[WariantTrasy.najlagodniejsza]!.firstWhere((t) => t.parking.nazwa == 'A');
    expect(zA.unikajStromych, isTrue);
    expect(zA.nachylenie, closeTo(15.8, 0.5));
    expect(w[WariantTrasy.najkrotsza]!.first.tryb, isNot(TrybTrasy.szlakiISkroty));
  });

  test('kierunek parkingu od szczytu', () {
    expect(kierunek(49.5, 20.0, 49.4, 20.0), 'pd.');
    expect(kierunek(49.5, 20.0, 49.5, 20.1), 'wsch.');
    expect(kierunek(49.5, 20.0, 49.45, 19.93), 'pd.-zach.');
  });

  testWidgets('okno: trzy wersje, dotknięcie zamyka okno z trasą', (t) async {
    final a = parking('Parking Koninki', -0.009), b = parking('B', -0.036);
    final trasownik = _Udawany((lat, strome) => (lat - a.lat).abs() < 1e-6 ? linia(lat, 1000, 1010, 1310) : linia(lat, 4000, 1010, 1310));
    TrasaZParkingu? wybrana;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async => wybrana = await showModalBottomSheet<TrasaZParkingu>(
              context: ctx,
              isScrollControlled: true,
              builder: (_) => OknoTrasNaSzczyt(szczyt: szczyt, parkingi: [a, b], trasownik: trasownik),
            ),
            child: const Text('otwórz'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('otwórz'));
    await t.pumpAndSettle();
    expect(find.text('Trasy na Turbacz (1310 m)'), findsOneWidget);
    for (final w in WariantTrasy.values) {
      expect(find.text(w.etykieta), findsOneWidget);
    }
    expect(find.text('Parking Koninki · 1,00 km na pd.'), findsNWidgets(3));
    await t.tap(find.text('Parking Koninki · 1,00 km na pd.').first);
    await t.pumpAndSettle();
    expect(wybrana?.parking.nazwa, 'Parking Koninki');
    expect(wybrana?.trasa.dlugosc, closeTo(1000, 5));
  });

  testWidgets('karta: „Trasy z parkingów” tylko przy szczycie', (t) async {
    final zrodlo = OMiejscu(klient: MockClient((r) async => http.Response('{}', 404)));
    var klik = false;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: KartaMiejsca(obiekt: szczyt, zrodlo: zrodlo, trasyZParkingow: () => klik = true)),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('Trasy z parkingów'));
    expect(klik, isTrue);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: KartaMiejsca(obiekt: parking('P', 0), zrodlo: zrodlo, trasyZParkingow: () {})),
    ));
    await t.pumpAndSettle();
    expect(find.text('Trasy z parkingów'), findsNothing);
  });
}
