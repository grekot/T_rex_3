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
}
