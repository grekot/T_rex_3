import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/konto/zapisana_trasa.dart';
import 'package:mapychodzone/trasa/plan.dart';
import 'package:mapychodzone/trasa/trasa.dart';

/// Trasa przez punkty (lon, lat) z wysokością 500 m i odległościami od startu.
Trasa _trasa(List<(double, double)> wsp, {bool przelaj = false}) {
  final punkty = <PunktTrasy>[];
  for (final (lon, lat) in wsp) {
    final ost = punkty.isEmpty ? null : punkty.last;
    punkty.add(PunktTrasy(lon, lat, 500, ost == null ? 0 : ost.odStartu + odlegloscM(ost.lat, ost.lon, lat, lon)));
  }
  return Trasa(
    punkty,
    przelaj: przelaj ? [(0, punkty.length - 1)] : const [],
    azymuty: przelaj ? const [OdcinekAzymutu(90, 100)] : const [],
    uwagi: przelaj ? const ['Trasa przechodzi przez rzekę (bród).'] : const [],
  );
}

void main() {
  PlanTrasy plan4() => const PlanTrasy()
      .dodajNaKoncu(20.00, 49.50)
      .dodajNaKoncu(20.01, 49.50)
      .dodajNaKoncu(20.02, 49.50)
      .dodajNaKoncu(20.03, 49.50);

  test('części planu: kolejne odcinki po drogach razem, na przełaj osobno', () {
    final plan = plan4();
    expect(plan.maPrzelaj, isFalse);
    expect(plan.czesci, [(od: 0, do_: 3, przelaj: false)]);

    final p2 = plan.ustawPrzelaj(2, true);
    expect(p2.maPrzelaj, isTrue);
    expect(p2.czesci, [
      (od: 0, do_: 1, przelaj: false),
      (od: 1, do_: 2, przelaj: true),
      (od: 2, do_: 3, przelaj: false),
    ]);
    // dwa kolejne odcinki na przełaj w jednej części; start nie ma znaczenia
    expect(p2.ustawPrzelaj(3, true).czesci, [
      (od: 0, do_: 1, przelaj: false),
      (od: 1, do_: 3, przelaj: true),
    ]);
    expect(plan.ustawPrzelaj(0, true).maPrzelaj, isFalse);
    expect(p2.ustawPrzelaj(2, false).maPrzelaj, isFalse);
  });

  test('przełaj zostaje przy przenoszeniu, zmianie rodzaju i wstawianiu w ten odcinek', () {
    final p = plan4().ustawPrzelaj(2, true);
    expect(p.przesun(2, 20.021, 49.501).punkty[2].naPrzelaj, isTrue);
    expect(p.zmienRodzaj(2, RodzajPunktu.przez).punkty[2].naPrzelaj, isTrue);
    // punkt w połowie odcinka 1 → 2 (na przełaj): obie połowy na przełaj
    final w = p.wstaw(20.015, 49.5005, RodzajPunktu.przez);
    expect([for (final q in w.punkty) q.naPrzelaj], [false, false, true, true, false]);
    // usunięty punkt przed odcinkiem: dojście do punktu 2 dalej na przełaj (teraz od startu)
    expect(p.usun(1).punkty[1].naPrzelaj, isTrue);
  });

  test('sklejanie kawałków: odległości, łączniki i kawałki na przełaj', () {
    final a = _trasa([(20.000, 49.5), (20.005, 49.5), (20.0099, 49.5001)]); // BRouter: koniec obok punktu
    final b = _trasa([(20.010, 49.5), (20.015, 49.501), (20.020, 49.5)], przelaj: true);
    final c = _trasa([(20.020, 49.5), (20.030, 49.5)]);
    final t = polaczTrasy([a, b, c]);
    // a: 3 punkty, b: 3 (z łącznikiem od końca a), c: 1 nowy (wspólny początek z końcem b)
    expect(t.punkty.length, 7);
    expect(t.dlugosc, closeTo(a.dlugosc + odlegloscM(49.5001, 20.0099, 49.5, 20.010) + b.dlugosc + c.dlugosc, 0.01));
    for (var i = 1; i < t.punkty.length; i++) {
      expect(t.punkty[i].odStartu, greaterThanOrEqualTo(t.punkty[i - 1].odStartu));
    }
    // przerywana linia od końca kawałka szlakiem (łącznik) do końca kawałka na przełaj
    expect(t.przelaj, [(2, 5)]);
    expect(t.azymuty.length, 1);
    expect(t.uwagi, ['Trasa przechodzi przez rzekę (bród).']);
    expect(t.geojsonPrzelaj['features'], hasLength(1));

    // z powrotem: drugi kawałek na przełaj w lustrzanym miejscu (n = 7, indeksy 0…12)
    expect(t.zPowrotem().przelaj, [(2, 5), (7, 10)]);
  });

  test('na przełaj na końcu z przerwą do następnego kawałka: łącznik też przerywany', () {
    final a = _trasa([(20.000, 49.5), (20.010, 49.5)], przelaj: true);
    final b = _trasa([(20.0101, 49.5002), (20.020, 49.5)]);
    expect(polaczTrasy([a, b]).przelaj, [(0, 2)]);
  });

  test('zapis na koncie zachowuje przełaj w planie i w śladzie', () {
    final plan = plan4().ustawPrzelaj(2, true);
    final tam = polaczTrasy([
      _trasa([(20.00, 49.5), (20.01, 49.5)]),
      _trasa([(20.01, 49.5), (20.02, 49.5)], przelaj: true),
      _trasa([(20.02, 49.5), (20.03, 49.5)]),
    ]);
    final z = ZapisanaTrasa(
      nazwa: 'Test',
      region: 'wyspowy-gorce',
      plan: plan,
      tryb: TrybTrasy.szlakiISkroty,
      powrot: false,
      unikajStromych: false,
      tam: tam,
    );
    final w = ZapisanaTrasa.zMapy('id', z.doMapy());
    expect([for (final p in w.plan.punkty) p.naPrzelaj], [false, false, true, false]);
    expect(w.tam.przelaj, tam.przelaj);
  });
}
