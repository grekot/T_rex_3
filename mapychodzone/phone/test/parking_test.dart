import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mapychodzone/mapa/o_miejscu.dart';
import 'package:mapychodzone/mapa/punkty_nazwane.dart';
import 'package:mapychodzone/ui/karta_miejsca.dart';

/// Odpowiedź Overpass z dwoma parkingami (bliższy płatny, z ceną i miejscami).
String _overpass() => jsonEncode({
  'elements': [
    {
      'type': 'way',
      'center': {'lat': 49.5110, 'lon': 20.2470},
      'tags': {'amenity': 'parking', 'fee': 'no'},
    },
    {
      'type': 'way',
      'center': {'lat': 49.51061, 'lon': 20.24568},
      'tags': {
        'amenity': 'parking',
        'fee': 'yes',
        'charge': '10 PLN/dzień',
        'capacity': '24',
        'surface': 'gravel',
        'maxstay': '12 h',
      },
    },
  ],
});

void main() {
  test('punkty regionu: parking bez nazwy jako „Parking”, płatny jako fee=yes; inne bez nazwy pomijane', () {
    final p = PunktyNazwane.zGeojson(
      jsonEncode({
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'properties': {'t': 'parking', 'r': 3},
            'geometry': {
              'type': 'Point',
              'coordinates': [20.24567, 49.5106],
            },
          },
          {
            'type': 'Feature',
            'properties': {'t': 'parking', 'r': 4, 'n': 'Parking pod kościołem', 'p': 1},
            'geometry': {
              'type': 'Point',
              'coordinates': [20.24636, 49.5101],
            },
          },
          {
            'type': 'Feature',
            'properties': {'t': 'wiata', 'r': 4},
            'geometry': {
              'type': 'Point',
              'coordinates': [20.2, 49.5],
            },
          },
        ],
      }),
    );
    expect(p.obiekty.map((o) => o.nazwa), ['Parking', 'Parking pod kościołem']);
    expect(p.obiekty[0].tagi, isNull);
    expect(p.obiekty[1].tagi, {'fee': 'yes'});
    expect(p.obiekty[0].ranga, 3);
  });

  test('dotknięcie parkingu: karta, gdy znaczek widać (przy początku szlaku od z12, inne od z14)', () {
    const start = ObiektNaMapie('parking', 'Parking', 20.24567, 49.5106, null, ranga: 3);
    const inny = ObiektNaMapie('parking', 'Parking', 20.24636, 49.5101, null, ranga: 4);
    expect(miejsceDoKarty([start], 49.5106, 20.24567, promienM: 50, zoom: 12)?.ranga, 3);
    expect(miejsceDoKarty([start], 49.5106, 20.24567, promienM: 50, zoom: 11.5), isNull);
    expect(miejsceDoKarty([inny], 49.5101, 20.24636, promienM: 50, zoom: 13), isNull);
    expect(miejsceDoKarty([inny], 49.5101, 20.24636, promienM: 50, zoom: 14)?.ranga, 4);
  });

  test('tagi OSM parkingu: opłata, miejsca, nawierzchnia', () {
    final i = InfoParkingu.zTagow({'fee': 'yes', 'charge': '5 zł/h', 'capacity': '22', 'surface': 'asphalt'});
    expect(i.opisOplaty, 'Płatny: 5 zł/h');
    expect(i.opisMiejsc, '22 miejsca');
    expect(i.nawierzchnia, 'utwardzona (asfalt, beton)');
    expect(InfoParkingu.zTagow({'fee': 'no', 'capacity': '5'}).opisOplaty, 'Bezpłatny');
    expect(InfoParkingu.zTagow({'capacity': '5'}).opisMiejsc, '5 miejsc');
    expect(InfoParkingu.zTagow({}).opisOplaty, 'Opłata: brak informacji');
    expect(InfoParkingu.zTagow({'fee': 'Mo-Fr 08:00-18:00'}).opisOplaty, 'Płatny: Mo-Fr 08:00-18:00');
  });

  test('Overpass: najbliższy parking; bez odpowiedzi to, co wiedzą dane regionu', () async {
    const o = ObiektNaMapie('parking', 'Parking', 20.24567, 49.5106, null, ranga: 3, tagi: {'fee': 'yes'});
    final zSieci = await OMiejscu(
      klient: MockClient((r) async => http.Response.bytes(utf8.encode(_overpass()), 200)),
    ).parking(o);
    expect(zSieci.opisOplaty, 'Płatny: 10 PLN/dzień');
    expect(zSieci.opisMiejsc, '24 miejsca');
    expect(zSieci.nawierzchnia, 'szuter');
    expect(zSieci.postoj, '12 h');
    final bezSieci = await OMiejscu(klient: MockClient((r) async => http.Response('# 502', 502))).parking(o);
    expect(bezSieci.opisOplaty, 'Płatny');
    expect(bezSieci.opisMiejsc, isNull);
  });

  test('dojazd: nawigacja samochodem w Google Maps', () {
    expect(
      adresDojazdu(49.5106, 20.24567).toString(),
      'https://www.google.com/maps/dir/?api=1&destination=49.510600%2C20.245670&travelmode=driving',
    );
  });

  testWidgets('karta parkingu: opłata i miejsca z OSM, dojazd, bez Wikipedii', (t) async {
    final pytania = <String>[];
    final zrodlo = OMiejscu(
      klient: MockClient((r) async {
        pytania.add(r.url.host);
        return http.Response.bytes(utf8.encode(_overpass()), 200);
      }),
    );
    var naTrase = false;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KartaMiejsca(
            obiekt: const ObiektNaMapie('parking', 'Parking', 20.24567, 49.5106, null, ranga: 3),
            zrodlo: zrodlo,
            naTrase: () => naTrase = true,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Przy początku szlaku'), findsOneWidget);
    expect(find.text('Płatny: 10 PLN/dzień'), findsOneWidget);
    expect(find.text('24 miejsca'), findsOneWidget);
    expect(find.text('Nawierzchnia: szuter'), findsOneWidget);
    expect(find.text('Dojazd (Google Maps)'), findsOneWidget);
    expect(pytania, ['overpass-api.de']); // ani Wikipedii, ani Commons
    await t.tap(find.text('Dodaj do trasy'));
    expect(naTrase, isTrue);
  });
}
