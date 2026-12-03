import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'miejsce.dart';

/// Znaczek rodzaju miejsca (lista, karta, wyszukiwarka i obrazek na mapie).
IconData ikonaMiejsca(RodzajMiejsca r) => switch (r) {
  RodzajMiejsca.parking => Icons.local_parking,
  RodzajMiejsca.nocleg => Icons.bed,
  RodzajMiejsca.ladne => Icons.star,
  RodzajMiejsca.zrodlo => Icons.water_drop,
  RodzajMiejsca.inne => Icons.bookmark,
};

Color kolorMiejsca(RodzajMiejsca r) => switch (r) {
  RodzajMiejsca.parking => const Color(0xFF1565C0),
  RodzajMiejsca.nocleg => const Color(0xFF6A1B9A),
  RodzajMiejsca.ladne => const Color(0xFFEF6C00),
  RodzajMiejsca.zrodlo => const Color(0xFF00838F),
  RodzajMiejsca.inne => const Color(0xFFC2185B),
};

/// Warstwa moich miejsc na mapie: kółko w kolorze rodzaju ze znaczkiem i podpis pod nim.
class WarstwaMiejsc {
  static const zrodlo = 'moje-miejsca';
  static const _warstwa = 'moje-miejsca-znaczki';

  /// Obrazki rysowane 3× większe niż na ekranie (ostre na gęstych ekranach).
  static const _bok = 30.0, _skala = 3.0;

  bool _dodana = false;

  /// Dodaje obrazki, źródło i warstwę (po każdym wczytaniu stylu) i rysuje [miejsca]
  /// (funkcja: lista mogła się zmienić, np. wczytać z pliku, w trakcie dodawania).
  Future<void> dodaj(MapLibreMapController c, List<Miejsce> Function() miejsca) async {
    _dodana = false;
    for (final r in RodzajMiejsca.values) {
      try {
        await c.addImage('miejsce-${r.name}', await _obrazek(r));
      } on Object catch (e) {
        debugPrint('Moje miejsca: obrazek ${r.name} ($e)');
      }
    }
    await c.addGeoJsonSource(zrodlo, _geojson(const []));
    await c.addSymbolLayer(
      zrodlo,
      _warstwa,
      SymbolLayerProperties(
        iconImage: ['concat', 'miejsce-', ['get', 'r']],
        // w przeglądarce obrazek ma skalę 1 (piksel obrazka = piksel CSS); w telefonie MapLibre
        // bierze gęstość ekranu, więc obrazek 90 px to ok. 30 dp
        iconSize: kIsWeb ? 1 / _skala : 1.0,
        iconAllowOverlap: true,
        iconIgnorePlacement: true,
        textField: ['get', 'n'],
        textFont: const ['NotoSans-Medium'],
        textSize: 12,
        textAnchor: 'top',
        textOffset: const [0, 1.3],
        textColor: '#333333',
        textHaloColor: '#ffffff',
        textHaloWidth: 1.6,
        textOptional: true,
        textMaxWidth: 9,
      ),
      enableInteraction: false,
    );
    _dodana = true;
    await odswiez(c, miejsca());
  }

  Future<void> odswiez(MapLibreMapController c, List<Miejsce> miejsca) async {
    if (!_dodana) return;
    await c.setGeoJsonSource(zrodlo, _geojson(miejsca));
  }

  /// Miejsce pod palcem (do ok. 24 px od środka znaczka), najbliższe.
  /// [ekran] w pikselach, które podaje mapa (telefon: fizyczne, przeglądarka: CSS), [skalaEkranu]
  /// to ile tych pikseli ma piksel logiczny.
  Future<Miejsce?> pod(
    MapLibreMapController c,
    Point<double> ekran,
    List<Miejsce> miejsca, {
    required double skalaEkranu,
  }) async {
    if (!_dodana || miejsca.isEmpty) return null;
    final List<Point<num>> naEkranie;
    try {
      naEkranie = await c.toScreenLocationBatch([for (final m in miejsca) LatLng(m.lat, m.lon)]);
    } on Object {
      return null;
    }
    final prog = 24 * skalaEkranu;
    Miejsce? wynik;
    var najblizej = double.infinity;
    for (var i = 0; i < naEkranie.length && i < miejsca.length; i++) {
      final q = naEkranie[i];
      final d = sqrt(pow(q.x - ekran.x, 2) + pow(q.y - ekran.y, 2));
      if (d < prog && d < najblizej) (wynik, najblizej) = (miejsca[i], d);
    }
    return wynik;
  }

  static Map<String, dynamic> _geojson(List<Miejsce> miejsca) => {
    'type': 'FeatureCollection',
    'features': [
      for (final m in miejsca)
        {
          'type': 'Feature',
          'id': m.id,
          'properties': {'r': m.rodzaj.name, 'n': m.nazwa},
          'geometry': {
            'type': 'Point',
            'coordinates': [m.lon, m.lat],
          },
        },
    ],
  };

  /// PNG: kółko w kolorze rodzaju z białą obwódką i białym znaczkiem.
  static Future<Uint8List> _obrazek(RodzajMiejsca r) async {
    const bok = _bok * _skala;
    final nagrywanie = ui.PictureRecorder();
    final p = Canvas(nagrywanie);
    const srodek = Offset(bok / 2, bok / 2);
    p.drawCircle(srodek + const Offset(0, 1.5 * _skala), bok / 2 - 2 * _skala, Paint()..color = const Color(0x55000000));
    p.drawCircle(srodek, bok / 2 - 2 * _skala, Paint()..color = Colors.white);
    p.drawCircle(srodek, bok / 2 - 4 * _skala, Paint()..color = kolorMiejsca(r));
    final ikona = ikonaMiejsca(r);
    final tekst = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(ikona.codePoint),
        style: TextStyle(
          fontFamily: ikona.fontFamily,
          package: ikona.fontPackage,
          fontSize: 17 * _skala,
          color: Colors.white,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tekst.paint(p, srodek - Offset(tekst.width / 2, tekst.height / 2));
    final obraz = await nagrywanie.endRecording().toImage(bok.round(), bok.round());
    final dane = await obraz.toByteData(format: ui.ImageByteFormat.png);
    obraz.dispose();
    return dane!.buffer.asUint8List();
  }
}
