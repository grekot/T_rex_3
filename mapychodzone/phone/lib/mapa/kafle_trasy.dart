import 'dart:math' as math;

/// Kafelek mapy w schemacie XYZ (Web Mercator, jak Geoportal EPSG:3857 i ČÚZK).
typedef Kafel = (int z, int x, int y);

int kafelX(double lon, int z) => ((lon + 180) / 360 * (1 << z)).floor().clamp(0, (1 << z) - 1);

int kafelY(double lat, int z) {
  final r = lat * math.pi / 180;
  final y = (1 - math.log(math.tan(r) + 1 / math.cos(r)) / math.pi) / 2 * (1 << z);
  return y.floor().clamp(0, (1 << z) - 1);
}

/// Kafelki pasa wokół trasy: każdy kafelek, który leży bliżej niż [margines] metrów od trasy
/// (w przybliżeniu: prostokąt ±margines wokół punktów trasy zagęszczonych co pół kafelka),
/// na zoomach [zMin]..[zMax].
Set<Kafel> kafleTrasy(List<(double lon, double lat)> punkty, {double margines = 300, int zMin = 12, int zMax = 17}) {
  final wynik = <Kafel>{};
  if (punkty.isEmpty) return wynik;
  for (var z = zMin; z <= zMax; z++) {
    // bok kafelka w metrach na szerokości trasy; próbki co pół kafelka (i nie rzadziej niż co 100 m)
    final lat0 = punkty.first.$2 * math.pi / 180;
    final bok = 40075016.7 * math.cos(lat0) / (1 << z);
    final krok = math.min(bok / 2, 100.0);
    void dodaj(double lon, double lat) {
      final dLat = margines / 111320;
      final dLon = margines / (111320 * math.cos(lat * math.pi / 180));
      final x0 = kafelX(lon - dLon, z), x1 = kafelX(lon + dLon, z);
      final y0 = kafelY(lat + dLat, z), y1 = kafelY(lat - dLat, z);
      for (var x = x0; x <= x1; x++) {
        for (var y = y0; y <= y1; y++) {
          wynik.add((z, x, y));
        }
      }
    }

    dodaj(punkty.first.$1, punkty.first.$2);
    for (var i = 1; i < punkty.length; i++) {
      final (lonA, latA) = punkty[i - 1];
      final (lonB, latB) = punkty[i];
      final dx = (lonB - lonA) * 111320 * math.cos(latA * math.pi / 180), dy = (latB - latA) * 111320;
      final n = math.max(1, (math.sqrt(dx * dx + dy * dy) / krok).ceil());
      for (var k = 1; k <= n; k++) {
        dodaj(lonA + (lonB - lonA) * k / n, latA + (latB - latA) * k / n);
      }
    }
  }
  return wynik;
}

/// Szacowany rozmiar w bajtach (JPEG z Geoportalu: średnio ok. 15 kB, mniejsze zoomy więcej szczegółów
/// na kafelek, ale ich mało).
int szacowanyRozmiar(int liczbaKafli) => liczbaKafli * 15000;
