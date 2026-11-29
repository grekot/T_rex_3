import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/mapa/kafle_trasy.dart';

void main() {
  test('kafelek pod Ćwilinem jak w usłudze (sprawdzony kafelek z16 Geoportalu)', () {
    expect(kafelX(20.19143, 16), 36443);
    expect(kafelY(49.68876, 16), 22314);
  });

  test('pas wokół trasy: każdy zoom pokrywa punkty trasy, liczba kafli rozsądna', () {
    // ok. 10 km na wschód wzdłuż 49,7°N
    final trasa = [for (var i = 0; i <= 100; i++) (20.0 + i * 0.0014, 49.7)];
    final kafle = kafleTrasy(trasa);
    for (var z = 12; z <= 17; z++) {
      for (final (lon, lat) in trasa) {
        expect(kafle.contains((z, kafelX(lon, z), kafelY(lat, z))), isTrue, reason: 'z$z $lon');
      }
    }
    final z17 = kafle.where((k) => k.$1 == 17).length;
    // 10 km / ok. 197 m na kafelek × (600 m / 197 m + zapas) ≈ 51 × 4–5
    expect(z17, inInclusiveRange(150, 320));
    expect(kafle.length, lessThan(600));
    // 300 m w bok od trasy jeszcze w pasie, 1 km już nie
    expect(kafle.contains((17, kafelX(20.07, 17), kafelY(49.7 + 280 / 111320, 17))), isTrue);
    expect(kafle.contains((17, kafelX(20.07, 17), kafelY(49.7 + 1000 / 111320, 17))), isFalse);
  });

  test('długi odcinek bez punktów pośrednich też ma ciągły pas', () {
    final kafle = kafleTrasy([(20.0, 49.7), (20.1, 49.7)], zMin: 17, zMax: 17);
    final xs = {for (final k in kafle) k.$2};
    // bez dziur między końcami (plus margines ±300 m za końcami)
    for (var x = kafelX(20.0, 17); x <= kafelX(20.1, 17); x++) {
      expect(xs.contains(x), isTrue, reason: 'x=$x');
    }
    expect(xs.length, lessThanOrEqualTo(kafelX(20.1, 17) - kafelX(20.0, 17) + 3));
  });
}
