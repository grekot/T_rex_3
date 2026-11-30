import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/mapa/punkty_nazwane.dart';

void main() {
  test('promień przyciągania zależy od powiększenia', () {
    // z daleka: najwyżej 150 m
    expect(PunktyNazwane.promienPrzyciagania(49.9, 12), 150);
    // z14: ok. 36 px × 3,1 m
    expect(PunktyNazwane.promienPrzyciagania(49.9, 14), closeTo(110, 5));
    // z bliska (zdjęcia lotnicze, z17): kilkanaście metrów
    expect(PunktyNazwane.promienPrzyciagania(49.9, 17), closeTo(13.8, 0.5));
  });

  test('punkt 110 m od szczytu z bliska zostaje tam, gdzie kliknięto (Zawadzka)', () {
    final p = PunktyNazwane([const ObiektNaMapie('szczyt', 'Zawadzka', 20.0, 49.9, 337, ranga: 3)]);
    // 0,001° długości ≈ 72 m, 0,0006° szerokości ≈ 67 m → ok. 98 m
    const lon = 20.001, lat = 49.9006;
    expect(p.najblizszy(lon, lat), isNotNull, reason: 'stary stały promień 150 m');
    expect(p.najblizszy(lon, lat, promienM: PunktyNazwane.promienPrzyciagania(lat, 17)), isNull);
    expect(p.najblizszy(lon, lat, promienM: PunktyNazwane.promienPrzyciagania(lat, 12))?.nazwa, 'Zawadzka');
  });

  test('obiekt z punktem trasy nie przyciąga; bierze następny wolny', () {
    final p = PunktyNazwane([
      const ObiektNaMapie('szczyt', 'Zawadzka', 20.0, 49.9, 337, ranga: 3),
      const ObiektNaMapie('zrodlo', 'Źródło', 20.0012, 49.9, null),
    ]);
    // kliknięcie między szczytem (ok. 43 m) a źródłem (ok. 43 m, z karą 30 m za typ)
    const lon = 20.0006, lat = 49.9;
    expect(p.najblizszy(lon, lat)?.nazwa, 'Zawadzka');
    // na szczycie stoi już cel: zostaje źródło
    expect(p.najblizszy(lon, lat, zajete: [(20.0, 49.9)])?.nazwa, 'Źródło');
    // oba zajęte: punkt zostaje tam, gdzie kliknięto
    expect(p.najblizszy(lon, lat, zajete: [(20.0, 49.9), (20.0012, 49.9)]), isNull);
  });
}
