import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/mapa/punkty_nazwane.dart';
import 'package:mapychodzone/mapa/wyszukiwanie.dart';
import 'package:mapychodzone/miejsca/magazyn_miejsc.dart';
import 'package:mapychodzone/miejsca/miejsce.dart';
import 'package:mapychodzone/ui/ekran_miejsc.dart';
import 'package:mapychodzone/ui/ekran_wyszukiwania.dart';
import 'package:mapychodzone/ui/okna_miejsc.dart';

/// Atrapa Firestore: zapisuje wywołania, a listę z konta podaje test ([nadaj]).
class AtrapaChmury implements ChmuraMiejsc {
  final utworzone = <Miejsce>[];
  final zmienione = <Miejsce>[];
  final usuniete = <String>[];
  final _strumien = StreamController<(List<Miejsce>, bool)>.broadcast();
  Completer<void> usuwanie = Completer<void>()..complete();

  void nadaj(List<Miejsce> l, {bool zSerwera = true}) => _strumien.add((l, zSerwera));

  @override
  Stream<(List<Miejsce>, bool)> obserwuj() => _strumien.stream;

  @override
  Future<void> utworz(Miejsce m) async => utworzone.add(m);

  @override
  Future<void> zmien(Miejsce m) async => zmienione.add(m);

  @override
  Future<void> usun(String id) {
    usuniete.add(id);
    return usuwanie.future;
  }
}

void main() {
  const turbacz = Miejsce(
    id: 'a1',
    nazwa: 'Parking pod Turbaczem',
    rodzaj: RodzajMiejsca.parking,
    notatka: 'płatny 20 zł',
    lat: 49.5428,
    lon: 20.1114,
    zmienione: 1000,
  );

  group('Miejsce', () {
    test('JSON w urządzeniu: tam i z powrotem, z właścicielem', () {
      final m = turbacz.zmien(wlasciciel: 'u1');
      final j = jsonDecode(jsonEncode(m.doJson())) as Map<String, dynamic>;
      expect(Miejsce.zJson(j), m);
      expect(Miejsce.zJson(turbacz.doJson()).wlasciciel, isNull);
    });

    test('dokument Firestore: pola, właściciel z ownerId, braki i nieznany rodzaj', () {
      final d = turbacz.doMapy();
      expect(d, {
        'v': 1,
        'nazwa': 'Parking pod Turbaczem',
        'rodzaj': 'parking',
        'notatka': 'płatny 20 zł',
        'lat': 49.5428,
        'lon': 20.1114,
        't': 1000,
      });
      expect(Miejsce.zMapy('a1', {...d, 'ownerId': 'u1'}), turbacz.zmien(wlasciciel: 'u1'));
      final pusty = Miejsce.zMapy('x', {'rodzaj': 'wulkan', 'lat': 1, 'lon': 2});
      expect(pusty.nazwa, 'Miejsce');
      expect(pusty.rodzaj, RodzajMiejsca.inne);
      expect(pusty.notatka, '');
      expect(pusty.zmienione, 0);
    });

    test('nowe id jak w Firestore, nazwa bez wysokości', () {
      final id = noweIdMiejsca();
      expect(id, matches(RegExp(r'^[A-Za-z0-9]{20}$')));
      expect(noweIdMiejsca(), isNot(id));
      expect(nazwaBezWysokosci('Turbacz (1310 m)'), 'Turbacz');
      expect(nazwaBezWysokosci(null), '');
    });
  });

  group('MagazynMiejsc w urządzeniu', () {
    test('dodaj, zmień, usuń – zapisane i wczytane od nowa', () async {
      final plik = PlikMiejscWPamieci();
      var czas = 100;
      final m = MagazynMiejsc(plik, zegar: () => czas++);
      await m.wczytaj();
      final a = await m.dodaj(nazwa: 'Źródło', rodzaj: RodzajMiejsca.zrodlo, lat: 49.5, lon: 20.1);
      final b = await m.dodaj(nazwa: 'Nocleg', rodzaj: RodzajMiejsca.nocleg, notatka: 'u Jana', lat: 49.6, lon: 20.2);
      await m.zmien(a, notatka: 'woda całe lato');
      await m.usun(b.id);
      expect(a.wlasciciel, isNull);

      final od = MagazynMiejsc(plik);
      await od.wczytaj();
      expect(od.miejsca, hasLength(1));
      expect(od.miejsca.single.notatka, 'woda całe lato');
      expect(od.miejsca.single.zmienione, 102);
      // miejsce bez konta nie czeka na usunięcie z konta
      expect(od.usuniete, isEmpty);
    });

    test('lista od ostatnio zmienionego; uszkodzony plik nie psuje wczytania', () async {
      var czas = 0;
      final m = MagazynMiejsc(PlikMiejscWPamieci(), zegar: () => czas += 10);
      final a = await m.dodaj(nazwa: 'A', rodzaj: RodzajMiejsca.inne, lat: 0, lon: 0);
      await m.dodaj(nazwa: 'B', rodzaj: RodzajMiejsca.inne, lat: 0, lon: 0);
      await m.zmien(a, nazwa: 'A2');
      expect([for (final x in m.miejsca) x.nazwa], ['A2', 'B']);

      final zly = MagazynMiejsc(PlikMiejscWPamieci('{nie json'));
      await zly.wczytaj();
      expect(zly.wczytane, isTrue);
      expect(zly.miejsca, isEmpty);
    });
  });

  group('MagazynMiejsc z kontem', () {
    test('po zalogowaniu miejsca bez konta idą na konto, nowe od razu', () async {
      final m = MagazynMiejsc(PlikMiejscWPamieci(), zegar: () => 500);
      final a = await m.dodaj(nazwa: 'A', rodzaj: RodzajMiejsca.ladne, lat: 1, lon: 2);
      final c = AtrapaChmury();
      await m.polacz(c, 'u1');
      expect(c.utworzone.single.id, a.id);
      expect(c.utworzone.single.wlasciciel, 'u1');
      expect(m.miejsce(a.id)!.wlasciciel, 'u1');
      final b = await m.dodaj(nazwa: 'B', rodzaj: RodzajMiejsca.parking, lat: 1, lon: 2);
      expect(b.wlasciciel, 'u1');
      expect(c.utworzone.map((x) => x.id), [a.id, b.id]);
      // to samo konto jeszcze raz (np. odświeżenie tokenu): nic nie wysyła ponownie
      await m.polacz(AtrapaChmury(), 'u1');
      expect(c.utworzone, hasLength(2));
    });

    test('scalanie: nowsza wersja wygrywa w obie strony, nowe z konta dochodzą', () async {
      final m = MagazynMiejsc(PlikMiejscWPamieci());
      final c = AtrapaChmury();
      await m.polacz(c, 'u1');
      final tu = turbacz.zmien(wlasciciel: 'u1', zmienione: 2000);
      m.scal([tu], zSerwera: true);
      expect(m.miejsce('a1'), tu);
      // starsza wersja z konta nie nadpisuje, a nowsza z urządzenia idzie na konto
      final zmienioneTu = (await m.zmien(tu, notatka: 'bez opłat'))!;
      c.zmienione.clear();
      m.scal([tu], zSerwera: true);
      expect(m.miejsce('a1')!.notatka, 'bez opłat');
      expect(c.zmienione.single, zmienioneTu);
      // nowsza z konta (np. z przeglądarki) zastępuje
      final zKonta = zmienioneTu.zmien(nazwa: 'Parking Koninki', zmienione: zmienioneTu.zmienione + 1);
      m.scal([zKonta], zSerwera: true);
      expect(m.miejsce('a1')!.nazwa, 'Parking Koninki');
    });

    test('usunięte na innym urządzeniu znika dopiero po liście z serwera; lokalne zostają', () async {
      final m = MagazynMiejsc(PlikMiejscWPamieci());
      final lokalne = await m.dodaj(nazwa: 'Bez konta', rodzaj: RodzajMiejsca.inne, lat: 0, lon: 0);
      final c = AtrapaChmury();
      await m.polacz(c, 'u1');
      final tu = turbacz.zmien(wlasciciel: 'u1');
      m.scal([tu, lokalne.zmien(wlasciciel: 'u1')], zSerwera: true);
      expect(m.miejsca, hasLength(2));
      // z pamięci podręcznej Firestore: brak nie znaczy usunięcia
      m.scal([], zSerwera: false);
      expect(m.miejsca, hasLength(2));
      m.scal([lokalne.zmien(wlasciciel: 'u1')], zSerwera: true);
      expect(m.miejsce('a1'), isNull);
      expect(m.miejsca, hasLength(1));
    });

    test('usunięte w urządzeniu czeka na odpowiedź serwera i nie wraca z konta', () async {
      final plik = PlikMiejscWPamieci();
      final m = MagazynMiejsc(plik);
      final c = AtrapaChmury()..usuwanie = Completer<void>();
      await m.polacz(c, 'u1');
      m.scal([turbacz.zmien(wlasciciel: 'u1')], zSerwera: true);
      await m.usun('a1');
      expect(c.usuniete, ['a1']);
      expect(m.usuniete, {'a1'});
      // serwer jeszcze nie odpowiedział, a lista z konta ma to miejsce: nie wraca
      m.scal([turbacz.zmien(wlasciciel: 'u1')], zSerwera: true);
      expect(m.miejsce('a1'), isNull);
      c.usuwanie.complete();
      await pumpEventQueue();
      expect(m.usuniete, isEmpty);
    });

    test('usunięte bez sieci i bez konta: przy następnym logowaniu usuwa się z konta', () async {
      final plik = PlikMiejscWPamieci();
      final m = MagazynMiejsc(plik);
      await m.wczytaj();
      // miejsce z konta zostało w urządzeniu (aplikacja wystartowała bez zalogowania)
      final tu = turbacz.zmien(wlasciciel: 'u1');
      plik.tekst = jsonEncode({
        'miejsca': [tu.doJson()],
      });
      final od = MagazynMiejsc(plik);
      await od.wczytaj();
      await od.usun('a1');
      expect(od.usuniete, {'a1'});
      final c = AtrapaChmury();
      await od.polacz(c, 'u1');
      expect(c.usuniete, ['a1']);
      await pumpEventQueue();
      expect(od.usuniete, isEmpty);
    });

    test('wylogowanie: miejsca konta znikają z urządzenia, bez konta zostają', () async {
      final m = MagazynMiejsc(PlikMiejscWPamieci());
      final c = AtrapaChmury();
      await m.polacz(c, 'u1');
      m.scal([turbacz.zmien(wlasciciel: 'u1')], zSerwera: true);
      await m.polacz(null, null);
      expect(m.miejsca, isEmpty);
      final bez = await m.dodaj(nazwa: 'Bez konta', rodzaj: RodzajMiejsca.inne, lat: 0, lon: 0);
      expect(bez.wlasciciel, isNull);
      // po wylogowaniu lista z konta już nic nie zmienia
      c.nadaj([turbacz.zmien(wlasciciel: 'u1')]);
      await pumpEventQueue();
      expect(m.miejsca.single.id, bez.id);
    });

    test('lista z konta przychodzi strumieniem', () async {
      final m = MagazynMiejsc(PlikMiejscWPamieci());
      final c = AtrapaChmury();
      await m.polacz(c, 'u1');
      c.nadaj([turbacz.zmien(wlasciciel: 'u1')]);
      await pumpEventQueue();
      expect(m.miejsce('a1')?.nazwa, 'Parking pod Turbaczem');
    });
  });

  group('wyszukiwarka', () {
    final gorce = PunktyNazwane(const [ObiektNaMapie('szczyt', 'Turbacz', 20.11138, 49.54282, 1310, ranga: 1)]);

    test('moje miejsca przed szczytami tak samo dopasowanymi', () {
      final wyniki = szukaj('turbacz', {'gorce': gorce, regionMoje: punktyMiejsc([turbacz.zmien(nazwa: 'Turbacz parking')])});
      expect(wyniki.map((z) => z.obiekt.nazwa), ['Turbacz parking', 'Turbacz']);
      expect(wyniki.first.region, regionMoje);
      expect((wyniki.first.obiekt as ObiektMiejsca).miejsce.id, 'a1');
      expect(nazwaRodzaju(wyniki.first.obiekt.typ), 'Moje miejsce');
    });

    testWidgets('wynik z rodzajem i notatką, wybór zwraca miejsce', (t) async {
      Object? wybrany;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => wybrany = await Navigator.of(context).push<Object>(
                MaterialPageRoute(
                  builder: (_) => EkranWyszukiwania(
                    biezacy: 'gorce',
                    punktyBiezace: gorce,
                    nazwyRegionow: const {'gorce': 'Gorce'},
                    pozostale: Future.value(const {}),
                    mojeMiejsca: punktyMiejsc([turbacz]),
                  ),
                ),
              ),
              child: const Text('szukaj'),
            ),
          ),
        ),
      );
      await t.tap(find.text('szukaj'));
      await t.pumpAndSettle();
      expect(find.textContaining('regionach: 1'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'parking tur');
      await t.pump();
      expect(find.text('Parking pod Turbaczem'), findsOneWidget);
      expect(find.text('Moje miejsce · Parking · płatny 20 zł'), findsOneWidget);
      await t.tap(find.text('Parking pod Turbaczem'));
      await t.pumpAndSettle();
      expect(((wybrany! as Znaleziony).obiekt as ObiektMiejsca).miejsce, turbacz);
    });
  });

  group('okna', () {
    Future<void> otworz(WidgetTester t, Future<void> Function(BuildContext) akcja) async {
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(onPressed: () => akcja(context), child: const Text('start')),
          ),
        ),
      );
      await t.tap(find.text('start'));
      await t.pumpAndSettle();
    }

    testWidgets('zapisz miejsce: nazwa spod palca, rodzaj i notatka', (t) async {
      DaneMiejsca? wynik;
      await otworz(t, (c) async => wynik = await oknoMiejsca(c, nazwa: 'Turbacz'));
      expect(find.text('Turbacz'), findsOneWidget);
      await t.tap(find.text('Źródło wody'));
      await t.enterText(find.widgetWithText(TextField, 'Notatka'), ' woda całe lato ');
      await t.tap(find.text('Zapisz'));
      await t.pumpAndSettle();
      expect(wynik, (nazwa: 'Turbacz', rodzaj: RodzajMiejsca.zrodlo, notatka: 'woda całe lato'));
    });

    testWidgets('pusta nazwa: nazwa rodzaju', (t) async {
      DaneMiejsca? wynik;
      await otworz(t, (c) async => wynik = await oknoMiejsca(c));
      await t.tap(find.text('Parking'));
      await t.tap(find.text('Zapisz'));
      await t.pumpAndSettle();
      expect(wynik?.nazwa, 'Parking');
    });

    testWidgets('karta: edycja wraca do karty z nowymi danymi, usuwanie z potwierdzeniem', (t) async {
      final magazyn = MagazynMiejsc(PlikMiejscWPamieci());
      final m = await magazyn.dodaj(nazwa: 'Wiata', rodzaj: RodzajMiejsca.ladne, notatka: 'widok na Tatry', lat: 49, lon: 20);
      bool? naTrase;
      await otworz(t, (c) async => naTrase = await kartaMiejsca(c, magazyn, m));
      expect(find.text('widok na Tatry'), findsOneWidget);
      await t.tap(find.text('Edytuj'));
      await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextField, 'Nazwa'), 'Wiata pod Kudłoniem');
      await t.tap(find.text('Zapisz'));
      await t.pumpAndSettle();
      expect(find.text('Wiata pod Kudłoniem'), findsOneWidget);
      await t.tap(find.text('Usuń'));
      await t.pumpAndSettle();
      expect(find.text('Usunąć miejsce?'), findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, 'Usuń'));
      await t.pumpAndSettle();
      expect(magazyn.miejsca, isEmpty);
      expect(naTrase, isFalse);
    });

    testWidgets('lista: od najbliższego środka mapy, z odległością; dotknięcie zwraca miejsce', (t) async {
      final magazyn = MagazynMiejsc(PlikMiejscWPamieci());
      await magazyn.wczytaj();
      await magazyn.dodaj(nazwa: 'Daleko', rodzaj: RodzajMiejsca.nocleg, lat: 50.0, lon: 20.0);
      await magazyn.dodaj(nazwa: 'Blisko', rodzaj: RodzajMiejsca.zrodlo, notatka: 'zimna', lat: 49.001, lon: 20.0);
      Object? wybrane;
      await otworz(
        t,
        (c) async => wybrane = await Navigator.of(c).push<Object>(
          MaterialPageRoute(builder: (_) => EkranMiejsc(magazyn: magazyn, lat: 49.0, lon: 20.0)),
        ),
      );
      final tytuly = t.widgetList<ListTile>(find.byType(ListTile)).map((l) => (l.title! as Text).data).toList();
      expect(tytuly, ['Blisko', 'Daleko']);
      expect(find.text('Źródło wody · 111 m\nzimna'), findsOneWidget);
      expect(find.text('Nocleg · 111,2 km'), findsOneWidget);
      await t.tap(find.text('Daleko'));
      await t.pumpAndSettle();
      expect((wybrane! as Miejsce).nazwa, 'Daleko');
    });
  });
}
