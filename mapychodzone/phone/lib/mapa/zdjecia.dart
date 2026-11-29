/// Zdjęcia lotnicze (ortofotomapy) jako warstwa pod drogami, szlakami i napisami. Tylko online.
///
/// - Polska: ortofotomapa GUGiK z Geoportalu (WMTS, zestaw kafelków EPSG:3857, JPEG, do z19).
///   Usługa bezpłatna, bez ograniczeń dostępu; podpis „Geoportal.gov.pl (GUGiK)”.
///   Poza Polską zwraca białe kafelki, więc na granicy:
/// - Czechy (Sudety): ortofotomapa ČÚZK (ArcGIS, Web Mercator), poza Czechami błąd 404,
///   czyli brak kafelka – leży nad Geoportalem i zakrywa jego białe pola po czeskiej stronie.
/// - Słowacja: ZBGIS ma ortofotomapę tylko w układzie S-JTSK, więc po słowackiej stronie granicy
///   (Tatry, Pieniny, Beskid Sądecki, Bieszczady) na razie zostaje białe tło.
///
/// Sprawdzone 29.11.2026: WMTS Geoportalu 15 kafelków w 0,8 s (WMS z przezroczystością 14 s – za
/// wolno), obie usługi z nagłówkiem CORS (wersja przeglądarkowa).
library;

/// Warstwa stylu, pod którą wstawiamy zdjęcia (wyżej: drogi, szlaki, punkty, napisy;
/// niżej: tło, lasy, cieniowanie, poziomice i woda, które zdjęcie zakrywa).
const warstwaNadZdjeciami = 'landuse_pedestrian';

/// Warstwy stylu chowane przy zdjęciach: szare plamy budynków i opisy poziomic (białe prostokąty;
/// same poziomice są pod zdjęciem).
const warstwyBezZdjec = ['buildings', 'poziomice_opisy'];

class ZrodloZdjec {
  const ZrodloZdjec({
    required this.id,
    required this.adres,
    required this.podpis,
    required this.granice,
    this.maxZoom = 19,
  });

  final String id;

  /// Szablon adresu kafelka z {z}, {x}, {y}.
  final String adres;
  final String podpis;

  /// [lon_min, lat_min, lon_max, lat_max] – poza nimi mapa nie pyta o kafelki.
  final List<double> granice;
  final double maxZoom;
}

/// Od dołu do góry.
const zrodlaZdjec = [
  ZrodloZdjec(
    id: 'zdjecia-pl',
    adres:
        'https://mapy.geoportal.gov.pl/wss/service/PZGIK/ORTO/WMTS/StandardResolution?SERVICE=WMTS&REQUEST=GetTile'
        '&VERSION=1.0.0&LAYER=ORTOFOTOMAPA&STYLE=default&FORMAT=image/jpeg&TILEMATRIXSET=EPSG:3857'
        '&TILEMATRIX=EPSG:3857:{z}&TILEROW={y}&TILECOL={x}',
    podpis: 'Ortofotomapa © Geoportal.gov.pl (GUGiK)',
    granice: [14.07, 48.99, 24.16, 54.84],
  ),
  ZrodloZdjec(
    id: 'zdjecia-cz',
    adres: 'https://ags.cuzk.cz/arcgis1/rest/services/ORTOFOTO_WM/MapServer/tile/{z}/{y}/{x}',
    podpis: 'Ortofoto © ČÚZK',
    granice: [12.09, 48.55, 18.86, 51.06],
  ),
];
