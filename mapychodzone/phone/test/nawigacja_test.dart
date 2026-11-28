import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/trasa/nawigacja.dart';
import 'package:mapychodzone/trasa/plan.dart';
import 'package:mapychodzone/trasa/trasa.dart';

/// Prosta trasa na wschód wzdłuż 49,5°N od 20,0° do 20,1° (ok. 7,2 km), co ok. 72 m,
/// najpierw pod górę (do połowy +300 m), potem w dół.
Trasa _trasa() {
  final punkty = <PunktTrasy>[];
  double suma = 0;
  for (var i = 0; i <= 100; i++) {
    final lon = 20.0 + i * 0.001;
    final h = 500.0 + (i <= 50 ? i * 6 : (100 - i) * 6);
    if (i > 0) suma += odlegloscM(49.5, punkty.last.lon, 49.5, lon);
    punkty.add(PunktTrasy(lon, 49.5, h, suma));
  }
  return Trasa(punkty);
}

void main() {
  final tam = _trasa();

  test('postęp, odległość i czas do przystanku i do końca', () {
    final plan = const PlanTrasy()
        .dodajNaKoncu(20.0, 49.5, nazwa: 'Dolina')
        .dodajNaKoncu(20.1, 49.5, nazwa: 'Wieś')
        .wstaw(20.05, 49.5, RodzajPunktu.przystanek, nazwa: 'Szczyt')
        .wstaw(20.02, 49.5, RodzajPunktu.przez);
    final n = Nawigator.dlaPlanu(tam, tam, plan, powrot: false);
    // punkt „przez” nie jest celem
    expect(n.cele.map((c) => c.nazwa), ['Przystanek 1: Szczyt', 'Cel: Wieś']);

    // 10 m na północ od trasy, ok. 1,45 km od startu
    final s = n.aktualizuj(49.50009, 20.02);
    expect(s.odTrasy, closeTo(10, 1));
    expect(s.odStartu, closeTo(tam.punkty[20].odStartu, 1));
    expect(s.pozaTrasa, isFalse);
    expect(s.cel!.nazwa, 'Przystanek 1: Szczyt');
    expect(s.doCelu, closeTo(tam.punkty[50].odStartu - tam.punkty[20].odStartu, 1));
    // do szczytu 30 kroków po 6 m w górę
    expect(s.podejsciaDoCelu, closeTo(180, 1));
    expect(s.czasDoCelu.inMinutes, greaterThan(30));
    expect(s.doKonca, closeTo(tam.dlugosc - s.odStartu, 1));
    expect(s.czasDoKonca, greaterThan(s.czasDoCelu));

    // za szczytem następnym celem jest cel trasy
    expect(n.aktualizuj(49.5, 20.06).cel!.nazwa, 'Cel: Wieś');
    // na końcu
    final koniec = n.aktualizuj(49.5, 20.0998);
    expect(koniec.naMiejscu, isTrue);
    expect(koniec.cel, isNull);
  });

  test('zejście z trasy: dopiero po 2 pozycjach, powrót z histerezą', () {
    final n = Nawigator(tam, [CelNawigacji(nazwa: 'Koniec', odStartu: tam.dlugosc)]);
    expect(n.aktualizuj(49.5, 20.03).pozaTrasa, isFalse);
    // 80 m na północ: pierwsza pozycja jeszcze nie alarmuje
    expect(n.aktualizuj(49.50072, 20.031).pozaTrasa, isFalse);
    final poza = n.aktualizuj(49.50072, 20.032);
    expect(poza.pozaTrasa, isTrue);
    expect(poza.odTrasy, closeTo(80, 2));
    // 40 m: wciąż poza (powrót dopiero poniżej 30 m)
    n.aktualizuj(49.50036, 20.033);
    expect(n.aktualizuj(49.50036, 20.033).pozaTrasa, isTrue);
    n.aktualizuj(49.5001, 20.034);
    expect(n.aktualizuj(49.5001, 20.034).pozaTrasa, isFalse);
    // słaby GPS (dokładność 100 m): 80 m od trasy to jeszcze nie zejście
    n.aktualizuj(49.50072, 20.035, dokladnosc: 100);
    expect(n.aktualizuj(49.50072, 20.035, dokladnosc: 100).pozaTrasa, isFalse);
  });

  test('tam i z powrotem: w drodze powrotnej nie przeskakuje na drogę tam', () {
    final plan = const PlanTrasy().dodajNaKoncu(20.0, 49.5).dodajNaKoncu(20.1, 49.5);
    final calosc = tam.zPowrotem();
    final n = Nawigator.dlaPlanu(calosc, tam, plan, powrot: true);
    expect(n.cele.map((c) => c.nazwa), ['Punkt zawrócenia', 'Start (powrót)']);
    // idziemy tam
    for (var k = 0; k <= 10; k++) {
      n.aktualizuj(49.5, 20.0 + k / 100);
    }
    // i z powrotem: ten sam punkt (20,05) to teraz ok. 3/4 trasy, a nie 1/4
    double? postep;
    for (var k = 10; k >= 5; k--) {
      postep = n.aktualizuj(49.5, 20.0 + k / 100).odStartu;
    }
    expect(postep, closeTo(tam.dlugosc * 1.5, 80));
    final s = n.aktualizuj(49.5, 20.05);
    expect(s.cel!.nazwa, 'Start (powrót)');
    expect(s.doKonca, closeTo(tam.dlugosc / 2, 80));
  });

  test('punkt na trasie po odległości', () {
    final (lon, lat) = punktNaTrasie(tam, tam.punkty[30].odStartu);
    expect(lon, closeTo(20.03, 1e-6));
    expect(lat, 49.5);
    expect(punktNaTrasie(tam, 1e9), (20.1, 49.5));
  });
}
