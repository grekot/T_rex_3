import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/wedrowki/slad.dart';

final _t0 = DateTime.utc(2026, 11, 28, 9);

/// Marsz na wschód 1,2 m/s przez [sekundy] (pozycja co sekundę), wysokość rośnie 0,1 m/s
/// plus szum GPS ±3 m; potem [postoj] sekund w miejscu z drganiem ±2 m.
List<PunktSladu> _slad({int sekundy = 600, int postoj = 300}) {
  final los = math.Random(1);
  final punkty = <PunktSladu>[];
  const kx = 111320 * 0.6494; // m na stopień długości na 49,5°N
  for (var s = 0; s <= sekundy; s++) {
    punkty.add(
      PunktSladu(
        czas: _t0.add(Duration(seconds: s)),
        lat: 49.5,
        lon: 20.0 + 1.2 * s / kx,
        wysokosc: 600 + 0.1 * s + (los.nextDouble() * 6 - 3),
        dokladnosc: 8,
      ),
    );
  }
  final koniec = punkty.last;
  for (var s = 1; s <= postoj; s++) {
    punkty.add(
      PunktSladu(
        czas: koniec.czas.add(Duration(seconds: s)),
        lat: koniec.lat + (los.nextDouble() * 4 - 2) / 111000,
        lon: koniec.lon + (los.nextDouble() * 4 - 2) / kx,
        wysokosc: koniec.wysokosc,
        dokladnosc: 8,
      ),
    );
  }
  return punkty;
}

void main() {
  test('statystyki: dystans, czas ruchu i postoju, podejścia bez szumu', () {
    final s = statystykiSladu(_slad());
    // 600 s × 1,2 m/s = 720 m; drgania na postoju dodają najwyżej kilkadziesiąt metrów
    expect(s.dystans, inInclusiveRange(700, 800));
    expect(s.czasCalkowity, const Duration(seconds: 900));
    expect(s.czasRuchu.inSeconds, inInclusiveRange(560, 680));
    expect(s.czasPostoju.inSeconds, greaterThan(220));
    // 600 s × 0,1 m/s = 60 m w górę; szum ±3 m nie może dawać setek metrów
    expect(s.podejscia, inInclusiveRange(45, 75));
    expect(s.zejscia, lessThan(15));
    expect(s.najwyzej, closeTo(660, 4));
    expect(s.predkoscRuchu, closeTo(4.3, 0.6));
  });

  test('słabe pozycje i skoki GPS są pomijane', () {
    final p = _slad(sekundy: 100, postoj: 0);
    final zSkokiem = [
      ...p.sublist(0, 50),
      PunktSladu(czas: p[50].czas, lat: 49.6, lon: 20.0, dokladnosc: 8), // 11 km w sekundę
      PunktSladu(czas: p[51].czas, lat: p[51].lat, lon: p[51].lon + 0.01, dokladnosc: 120), // słaba
      ...p.sublist(52),
    ];
    expect(oczyscSlad(zSkokiem).length, p.length - 2);
    expect(statystykiSladu(zSkokiem).dystans, closeTo(statystykiSladu(p).dystans, 10));
  });

  test('wiersz z pliku usługi i zapis wędrówki w JSON', () {
    final w = PunktSladu.zWiersza('1795900000000;49.68876;20.19143;1071.5;6.0')!;
    expect(w.lat, 49.68876);
    expect(w.wysokosc, 1071.5);
    expect(w.dokladnosc, 6);
    expect(PunktSladu.zWiersza('1795900000000;49.6;20.1')!.wysokosc, isNull);
    expect(PunktSladu.zWiersza('śmieci'), isNull);

    final wedrowka = Wedrowka(
      id: '1795900000000',
      nazwa: 'Ćwilin',
      region: 'wyspowy-gorce',
      punkty: _slad(sekundy: 60, postoj: 0),
    );
    final odczyt = Wedrowka.zJson(jsonDecode(wedrowka.zakoduj()) as Map<String, dynamic>);
    expect(odczyt.nazwa, 'Ćwilin');
    expect(odczyt.punkty.length, wedrowka.punkty.length);
    expect(odczyt.statystyki.dystans, closeTo(wedrowka.statystyki.dystans, 0.01));

    final gpx = gpxSladu(odczyt);
    expect(RegExp('<trkpt ').allMatches(gpx).length, 61);
    expect(gpx, contains('<time>2026-11-28T09:00:00.000Z</time>'));
    expect(gpx, contains('<type>hiking</type>'));
  });
}
