import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/mapa/punkty_nazwane.dart';
import 'package:mapychodzone/mapa/wyszukiwanie.dart';

void main() {
  final gorce = PunktyNazwane(const [
    ObiektNaMapie('schronisko', 'Schronisko PTTK na Turbaczu', 20.1183, 49.54365, 1283, ranga: 1),
    ObiektNaMapie('szczyt', 'Turbacz', 20.11138, 49.54282, 1310, ranga: 1),
    ObiektNaMapie('szczyt', 'Czoło Turbacza', 20.11529, 49.55225, 1259, ranga: 3),
    ObiektNaMapie('szczyt', 'Ćwilin', 20.19143, 49.68876, 1072, ranga: 1),
    ObiektNaMapie('zrodlo', 'Źródło pod Ćwilinem', 20.19, 49.687, null, ranga: 4),
    ObiektNaMapie('przelecz', 'Przełęcz Długa', 20.12942, 49.54545, 1204, ranga: 3),
  ]);
  final tatry = PunktyNazwane(const [
    ObiektNaMapie('szczyt', 'Kozi Wierch', 20.0283, 49.2186, 2291, ranga: 1),
    // ten sam Turbacz na styku regionów: w wynikach raz
    ObiektNaMapie('szczyt', 'Turbacz', 20.11139, 49.54281, 1310, ranga: 1),
  ]);
  final regiony = {'wyspowy-gorce': gorce, 'tatry-pieniny': tatry};

  test('czeskie i słowackie litery, nazwa oryginalna', () {
    expect(doSzukania('Lysá hora'), 'lysa hora');
    expect(doSzukania('Kráľova hoľa'), 'kralova hola');
    expect(doSzukania('Sněžka, Řip'), 'snezka rip');
    final beskidy = {
      'beskidy-morawskie': PunktyNazwane(const [
        ObiektNaMapie('szczyt', 'Łysa Góra', 18.44727, 49.54598, 1324, ranga: 1, oryginalna: 'Lysá hora'),
        ObiektNaMapie('szczyt', 'Lysá hora', 18.1, 49.3, 577, ranga: 3),
      ]),
    };
    // po czesku i po polsku; najwyższa (ranga 1) pierwsza
    expect(szukaj('Lysá hora', beskidy).map((z) => z.obiekt.wysokosc), [1324, 577]);
    expect(szukaj('lysa gora', beskidy).single.obiekt.wysokosc, 1324);
  });

  test('bez polskich znaków i wielkości liter', () {
    expect(doSzukania('Ćwilin (1072 m)'), 'cwilin 1072 m');
    expect(szukaj('cwilin', regiony).map((z) => z.obiekt.nazwa), ['Ćwilin', 'Źródło pod Ćwilinem']);
    expect(szukaj('ŹRÓDŁO', regiony).single.obiekt.typ, 'zrodlo');
  });

  test('kolejność: początek nazwy, potem słowo, szczyty przed schroniskami', () {
    expect(szukaj('turb', regiony).map((z) => z.obiekt.nazwa), [
      'Turbacz', // nazwa zaczyna się od frazy
      'Czoło Turbacza', // słowo zaczyna się od frazy, szczyt
      'Schronisko PTTK na Turbaczu', // słowo zaczyna się od frazy, schronisko
    ]);
    expect(szukaj('turbacz', regiony).first.region, 'wyspowy-gorce');
  });

  test('kilka słów, region i pusta fraza', () {
    expect(szukaj('przel dlu', regiony).single.obiekt.nazwa, 'Przełęcz Długa');
    expect(szukaj('kozi', regiony).single.region, 'tatry-pieniny');
    expect(szukaj('  ', regiony), isEmpty);
    expect(szukaj('xyz', regiony), isEmpty);
  });

  group('indeks Europy', () {
    const tsv = 's\tSlemenova špica\t\t1911\t4\t13.7265\t46.4460\n'
        's\tTurbacz\t\t1310\t1\t20.1114\t49.5428\n' // ten sam co w regionie Gorce
        'p\tPrzełęcz Vršič\tVršič\t1611\t3\t13.7433\t46.4329\n'
        'h\tTičarjev dom\t\t\t1\t13.7445\t46.4335\n'
        'x\tnieznany typ\t\t\t1\t1\t1\n'
        'zly wiersz\n';

    test('wiersze TSV: typ, nazwy, wysokość, ranga, położenie', () {
      final e = PunktyNazwane.zTsv(tsv);
      expect(e.obiekty.map((o) => o.nazwa), ['Slemenova špica', 'Turbacz', 'Przełęcz Vršič', 'Tičarjev dom']);
      final v = e.obiekty[2];
      expect((v.typ, v.oryginalna, v.wysokosc, v.ranga, v.lon, v.lat), ('przelecz', 'Vršič', 1611, 3, 13.7433, 46.4329));
      expect(e.obiekty[3].wysokosc, isNull);
    });

    test('z pliku gzip, z nazwami gotowymi do szukania', () {
      final gz = Uint8List.fromList(const GZipEncoder().encodeBytes(utf8.encode(tsv)));
      final e = punktyEuropyZGzip(gz);
      expect(e.obiekty, hasLength(4));
      expect(e.nazwyDoSzukania[2], ('przelecz vrsic', 'vrsic'));
    });

    test('szukanie: słoweńskie litery, Europa od 3 liter i po regionach, bez powtórzeń', () {
      expect(doSzukania('Slemenova špica'), 'slemenova spica');
      expect(doSzukania('Đurđevac, Mont-Blanc  (Aosta)'), 'durdevac mont blanc aosta');
      final z = {...regiony, regionEuropa: PunktyNazwane.zTsv(tsv)};
      final s = szukaj('slemen', z).single;
      expect((s.obiekt.nazwa, s.region), ('Slemenova špica', regionEuropa));
      expect(szukaj('sl', z), isEmpty); // Europa dopiero od 3 liter
      // Turbacz z regionu, nie drugi raz z Europy
      expect(szukaj('turbacz', z).where((w) => w.obiekt.nazwa == 'Turbacz').map((w) => w.region), ['wyspowy-gorce']);
      expect(szukaj('vrsic', z).map((w) => w.obiekt.typ), ['przelecz']);
    });
  });

  group('miejscowości z indeksu Europy', () {
    const tsv = 'm\tWiedeń\tWien\t\t1\t16.373\t48.208\n'
        't\tZakopane\t\t838\t2\t19.950\t49.299\n'
        's\tRysy\t\t2501\t1\t20.0881\t49.1795\n'
        'h\tZakopane Hostel\t\t\t1\t19.9500\t49.2950\n'
        'v\tŠtrbské Pleso\t\t\t3\t20.063\t49.120\n'
        'v\tKranjska Gora\t\t\t3\t13.786\t46.486\n'
        'o\tRysy\t\t\t4\t18.9\t50.1\n'
        'o\tZakopane\t\t\t4\t21.0\t50.0\n';
    final z = {...regiony, regionEuropa: PunktyNazwane.zTsv(tsv)};

    test('typy m, t, v, o: miasto, wieś, przysiółek; podpis i powiększenie', () {
      final e = PunktyNazwane.zTsv(tsv);
      expect(e.obiekty.map((o) => o.typ), [
        'miasto',
        'miasteczko',
        'szczyt',
        'schronisko',
        'wies',
        'wies',
        'przysiolek',
        'przysiolek',
      ]);
      expect((e.obiekty.first.oryginalna, e.obiekty.first.ranga), ('Wien', 1));
      expect(['miasto', 'miasteczko', 'wies', 'przysiolek'].map(nazwaRodzaju), ['Miasto', 'Miasto', 'Wieś', 'Przysiółek']);
      expect(['miasto', 'miasteczko', 'wies', 'szczyt'].map(zoomWyniku), [12, 13, 14, 14.5]);
    });

    test('„Zakopane”: miasto przed schroniskiem i przysiółkiem o tej nazwie', () {
      expect(szukaj('Zakopane', z).map((w) => (w.obiekt.nazwa, w.obiekt.typ)), [
        ('Zakopane', 'miasteczko'),
        ('Zakopane', 'przysiolek'),
        ('Zakopane Hostel', 'schronisko'),
      ]);
      expect(szukaj('zakop', z).first.obiekt.typ, 'miasteczko');
    });

    test('„Rysy”: szczyt przed przysiółkiem; słowackie i słoweńskie nazwy bez znaków', () {
      expect(szukaj('rysy', z).map((w) => w.obiekt.typ), ['szczyt', 'przysiolek']);
      expect(szukaj('strbske pleso', z).single.obiekt.nazwa, 'Štrbské Pleso');
      expect(szukaj('kranjska', z).single.obiekt.typ, 'wies');
      expect(szukaj('wien', z).single.obiekt.nazwa, 'Wiedeń');
      expect(doSzukania('Brașov, Sânpetru, Þingvellir'), 'brasov sanpetru tingvellir');
    });

    test('obiekty z nazwą zawierającą słowo: każdy raz, polska albo oryginalna nazwa', () {
      final e = PunktyNazwane.zTsv(tsv);
      expect(e.zawierajace('zakopane'), [1, 3, 7]);
      expect(e.zawierajace('wien'), [0]); // tylko oryginalna „Wien”
      expect(e.zawierajace('e'), [0, 1, 3, 4, 7]); // „Wiedeń” i „Wien”: raz
      expect(e.zawierajace('xyz'), isEmpty);
      expect(e.zawierajace('ł'), isEmpty); // nie po doSzukania: bez ciągu bajtów
      expect(PunktyNazwane(const []).zawierajace('a'), isEmpty);
    });
  });
}
