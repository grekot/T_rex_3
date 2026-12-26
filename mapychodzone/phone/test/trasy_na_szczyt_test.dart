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

  /// Przycisk otwierający okno tras jak na ekranie mapy; [wynik] dostaje wybór z okna.
  Widget zOknem(TrasyZParkingow trasy, void Function(PodgladTras?) wynik) => MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async => wynik(
                await showModalBottomSheet<PodgladTras>(
                  context: ctx,
                  isScrollControlled: true,
                  builder: (_) => OknoTrasNaSzczyt(trasy: trasy),
                ),
              ),
              child: const Text('otwórz'),
            ),
          ),
        ),
      );

  testWidgets('okno: trzy wersje, dotknięcie trasy daje jej podgląd', (t) async {
    final a = parking('Parking Koninki', -0.009), b = parking('B', -0.036);
    final trasownik = _Udawany((lat, strome) => (lat - a.lat).abs() < 1e-6 ? linia(lat, 1000, 1010, 1310) : linia(lat, 4000, 1010, 1310));
    final trasy = TrasyZParkingow(szczyt, [a, b], trasownik)..licz();
    addTearDown(trasy.dispose);
    PodgladTras? wybor;
    await t.pumpWidget(zOknem(trasy, (w) => wybor = w));
    await t.tap(find.text('otwórz'));
    await t.pumpAndSettle();
    expect(find.text('Trasy na Turbacz (1310 m)'), findsOneWidget);
    for (final w in WariantTrasy.values) {
      expect(find.text(w.etykieta), findsOneWidget);
    }
    expect(find.text('Parking Koninki · 1,00 km na pd.'), findsNWidgets(3));
    await t.tap(find.text('Parking Koninki · 1,00 km na pd.').first);
    await t.pumpAndSettle();
    final wybrana = wybor?.trasa;
    expect(wybrana?.parking.nazwa, 'Parking Koninki');
    // domyślnie tam i z powrotem: 2 × 1 km
    expect(wybrana?.rodzaj, RodzajWycieczki.tamIZPowrotem);
    expect(wybrana?.trasa.dlugosc, closeTo(2000, 10));
    expect(wybrana?.wejscie.dlugosc, closeTo(1000, 5));
    // ponownie otwarte okno ma te same trasy; przycisk: same parkingi, bez trasy
    wybor = null;
    await t.tap(find.text('otwórz'));
    await t.pumpAndSettle();
    await t.tap(find.text('Pokaż parkingi na mapie'));
    await t.pumpAndSettle();
    expect(wybor, isNotNull);
    expect(wybor!.trasa, isNull);
  });

  testWidgets('okno: w jedną stronę i pętla (liczona dopiero po wybraniu)', (t) async {
    final a = parking('A', -0.009);
    final petle = _UdawanyPetli({a.lat: true});
    final trasy = TrasyZParkingow(szczyt, [a], petle)..licz();
    addTearDown(trasy.dispose);
    PodgladTras? wybor;
    await t.pumpWidget(zOknem(trasy, (w) => wybor = w));
    await t.tap(find.text('otwórz'));
    await t.pumpAndSettle();
    expect(petle.zejscia, 0);
    await t.tap(find.text('W jedną stronę'));
    await t.pumpAndSettle();
    expect(find.textContaining('1,00 km · '), findsWidgets);
    await t.tap(find.text('Pętla'));
    await t.pumpAndSettle();
    expect(petle.zejscia, 1);
    // pętle raz policzone zostają
    await t.tap(find.text('Tam i z powrotem'));
    await t.pumpAndSettle();
    await t.tap(find.text('Pętla'));
    await t.pumpAndSettle();
    expect(petle.zejscia, 1);
    await t.tap(find.textContaining('pętla ·').first);
    await t.pumpAndSettle();
    expect(wybor?.trasa?.rodzaj, RodzajWycieczki.petla);
    expect(wybor?.trasa?.punktZejscia, isNotNull);
  });

  test('podgląd: tylko parkingi z trasą, wersje z tą samą trasą razem', () async {
    final a = parking('A', -0.009), b = parking('B', -0.02), bez = parking('Bez trasy', -0.03);
    // z A bez stromych inna, dłuższa droga (1,9 km); z B zawsze ta sama
    final trasownik = _Udawany((lat, strome) {
      if ((lat - bez.lat).abs() < 1e-6) return null;
      if ((lat - a.lat).abs() < 1e-6) return strome ? linia(lat, 1900, 1010, 1310) : linia(lat, 1000, 1010, 1310);
      return linia(lat, 2200, 1010, 1310);
    });
    final trasy = TrasyZParkingow(szczyt, [a, b, bez], trasownik);
    expect(trasy.trasy, isNull);
    expect(trasy.zTrasami, isEmpty);
    await trasy.licz();
    expect(trasy.zTrasami.map((p) => p.nazwa), ['A', 'B']);
    final zA = trasy.opcje(a);
    expect(zA.map((o) => o.warianty), [
      [WariantTrasy.najkrotsza, WariantTrasy.najszybsza],
      [WariantTrasy.najlagodniejsza],
    ]);
    expect(zA.last.trasa.trasa.dlugosc, closeTo(3800, 20));
    // z B ponad 2× dłużej niż najkrótsza z A: nie jest „najłagodniejsza”
    expect(trasy.opcje(b).single.warianty, [WariantTrasy.najkrotsza, WariantTrasy.najszybsza]);
    // ta sama trasa co na liście (wersja z listy zaznaczy się na karcie)
    final zListy = wybierzWarianty(trasy.trasy!)[WariantTrasy.najlagodniejsza]!.first;
    expect(trasy.opcje(zListy.parking).any((o) => identical(o.trasa, zListy)), isTrue);
    trasy.dispose();
  });

  testWidgets('karta podglądu: podpowiedź, opis trasy, inna wersja, krzyżyk i wybór', (t) async {
    final a = parking('A', -0.009);
    final trasownik = _Udawany((lat, strome) => strome ? linia(lat, 1900, 1010, 1310) : linia(lat, 1000, 1010, 1310));
    final trasy = TrasyZParkingow(szczyt, [a], trasownik);
    addTearDown(trasy.dispose);
    await trasy.licz();
    TrasaZParkingu? wybrana;
    final zdarzenia = <String>[];
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (_, ustaw) => KartaPodgladuTras(
            trasy: trasy,
            wybrana: wybrana,
            onPokaz: (x) => ustaw(() => wybrana = x),
            onWybierz: () => zdarzenia.add('wybierz'),
            onLista: () => zdarzenia.add('lista'),
            onZakoncz: () => zdarzenia.add('koniec'),
          ),
        ),
      ),
    ));
    expect(find.textContaining('Dotknij parkingu P'), findsOneWidget);
    expect(find.text('Wybierz trasę'), findsNothing);
    await t.tap(find.text('Lista tras'));
    await t.tap(find.text('Zakończ podgląd'));

    // dotknięty parking (jak na mapie): pierwsza opcja
    wybrana = trasy.opcje(a).first.trasa;
    (t.element(find.byType(StatefulBuilder)) as StatefulElement).markNeedsBuild();
    await t.pump();
    expect(find.text('A · 1,00 km na pd.'), findsOneWidget);
    expect(find.textContaining('2,00 km · '), findsOneWidget);
    expect(find.textContaining('↑ 300 m · ↓ 300 m'), findsOneWidget);
    await t.tap(find.text('Najłagodniejsza'));
    await t.pump();
    expect(find.textContaining('3,80 km · '), findsOneWidget);
    expect(t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Najłagodniejsza')).selected, isTrue);
    expect(t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Najkrótsza i najszybsza')).selected, isFalse);
    await t.tap(find.text('Wybierz trasę'));
    // krzyżyk chowa trasę, podgląd trwa dalej
    await t.tap(find.byTooltip('Schowaj trasę'));
    await t.pump();
    expect(wybrana, isNull);
    expect(find.textContaining('Dotknij parkingu P'), findsOneWidget);
    expect(zdarzenia, ['lista', 'koniec', 'wybierz']);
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

  test('tam i z powrotem: ta sama droga dwa razy, ranking z całej wycieczki', () {
    final w = TrasaZParkingu(parking('A', -0.009), TrybTrasy.szlakami, false, Trasa.zGeojsonBRoutera(geojson(linia(49.491, 1000, 1010, 1310))));
    final t = w.tamIZPowrotem();
    expect(t.rodzaj, RodzajWycieczki.tamIZPowrotem);
    expect(t.trasa.dlugosc, closeTo(2000, 10));
    expect(t.trasa.podejscia, closeTo(300, 1));
    expect(t.trasa.zejscia, closeTo(300, 1));
    expect(t.nachylenie, closeTo(30, 0.5));
  });

  test('wspólna część tras i miejsca do omijania na drodze wejścia', () {
    final gora = Trasa.zGeojsonBRoutera(geojson(linia(49.491, 1000, 1010, 1310)));
    final obok = Trasa.zGeojsonBRoutera(geojson([
      for (final w in linia(49.491, 1000, 1010, 1310)) [w[0] + 0.005, w[1], w[2]], // ok. 360 m na wschód
    ]));
    expect(wspolnaCzesc(gora, gora), closeTo(1, 0.01));
    expect(wspolnaCzesc(gora, obok), 0);
    // 1 km: od 400 m do 600 m co ≥ 250 m → jedno miejsce; 3 km (punkty co 60 m): 420, 720 … 2520 m → 8
    expect(omijanieWejscia(gora).length, 1);
    expect(omijanieWejscia(Trasa.zGeojsonBRoutera(geojson(linia(49.491, 3000, 500, 1310)))).length, 8);
    expect(omijanieWejscia(Trasa.zGeojsonBRoutera(geojson(linia(49.491, 700, 1010, 1310)))), isEmpty);
  });

  test('pętla: zejście inną drogą; zejście tą samą drogą to nie pętla; podobne wejścia raz', () async {
    final a = parking('A', -0.009), b = parking('B', -0.02);
    final trasownik = _UdawanyPetli({a.lat: true, b.lat: false});
    final wejscia = await policzTrasyNaSzczyt(trasownik, szczyt, [a, b]);
    final petle = await policzPetle(trasownik, szczyt, wejscia);
    expect(trasownik.zejscia, 2); // 3 takie same wejścia z każdego parkingu → po jednym zejściu
    expect(trasownik.zOmijaniem, 2);
    expect(petle.map((p) => p.parking.nazwa), ['A']);
    final p = petle.single;
    expect(p.rodzaj, RodzajWycieczki.petla);
    // 1 km w górę, zejście: 360 m na wschód, 1 km w dół, 360 m na zachód
    expect(p.trasa.dlugosc, closeTo(2725, 20));
    expect(p.trasa.punkty.last.lat, closeTo(a.lat, 1e-6));
    expect(p.punktZejscia!.$1, closeTo(20.005, 1e-3));
    expect(wspolnaCzesc(p.wejscie, p.trasa), lessThan(0.5));
    // plan jak w mapie: parking, szczyt (przystanek), punkt na zejściu, parking → dwa odcinki
    final plan = PlanTrasy([
      PunktPlanu(a.lon, a.lat, RodzajPunktu.start),
      PunktPlanu(szczyt.lon, szczyt.lat, RodzajPunktu.przystanek),
      PunktPlanu(p.punktZejscia!.$1, p.punktZejscia!.$2, RodzajPunktu.przez),
      PunktPlanu(a.lon, a.lat, RodzajPunktu.cel),
    ]);
    final o = odcinki(p.trasa, plan);
    expect(o.map((x) => x.dlugosc.round() ~/ 10 * 10), [1000, 1720]);
    expect(o.first.podejscia, closeTo(300, 1));
  });
}

/// BRouter na niby dla pętli: wejście prosto na północ; zejście ze szczytu (pierwszy punkt to
/// szczyt) z omijaniem: dla parkingów z [obejscie] = true objazdem ok. 360 m na wschód,
/// dla pozostałych tą samą drogą.
class _UdawanyPetli extends Trasownik {
  _UdawanyPetli(this.obejscie);
  final Map<double, bool> obejscie;
  int zejscia = 0;
  int zOmijaniem = 0;

  @override
  Future<String> geojson(
    List<(double, double)> punkty,
    Map<String, String> parametry, {
    List<Omijanie> omijaj = const [],
    String profil = profilPieszy,
  }) async {
    final ze = punkty.first, doK = punkty.last;
    if ((ze.$2 - szczyt.lat).abs() > 1e-9) {
      final m = (szczyt.lat - ze.$2) * 111195;
      return _geojson(linia(ze.$2, m, 1010, 1310));
    }
    zejscia++;
    if (omijaj.isNotEmpty) zOmijaniem++;
    final latP = doK.$2;
    final m = (szczyt.lat - latP) * 111195;
    if (omijaj.isNotEmpty && (obejscie[latP] ?? false)) {
      return _geojson([
        [20.0, szczyt.lat, 1310],
        for (final w in linia(latP, m, 1010, 1300).reversed) [20.005, w[1], w[2]],
        [20.0, latP, 1010],
      ]);
    }
    return _geojson(linia(latP, m, 1010, 1310).reversed.toList());
  }
}
