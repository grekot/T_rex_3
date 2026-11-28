import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/trasa/gpx.dart';
import 'package:mapychodzone/trasa/plan.dart';
import 'package:mapychodzone/trasa/trasa.dart';

void main() {
  test('GPX: ślad z wysokościami, punkty planu bez „przez”, znaki XML', () {
    final plan = const PlanTrasy()
        .dodajNaKoncu(20.0, 49.5, nazwa: 'Rabka & okolice')
        .dodajNaKoncu(20.2, 49.5, nazwa: 'Turbacz')
        .wstaw(20.1, 49.5, RodzajPunktu.przystanek, nazwa: 'Schronisko "Pod Bańkami"')
        .wstaw(20.05, 49.5, RodzajPunktu.przez);
    final trasa = Trasa(const [
      PunktTrasy(20.0, 49.5, 650, 0),
      PunktTrasy(20.1, 49.5, null, 7000),
      PunktTrasy(20.2, 49.5, 1310.25, 14000),
    ]);
    final gpx = gpxTrasy(nazwa: 'Rabka → Turbacz', trasa: trasa, plan: plan, czas: DateTime.utc(2026, 11, 28));
    expect(gpx, startsWith('<?xml version="1.0" encoding="UTF-8"?>'));
    expect(gpx, contains('<name>Rabka → Turbacz</name>'));
    expect(gpx, contains('<time>2026-11-28T00:00:00.000Z</time>'));
    expect(RegExp('<trkpt ').allMatches(gpx).length, 3);
    expect(gpx, contains('<trkpt lat="49.500000" lon="20.000000"><ele>650.0</ele></trkpt>'));
    expect(gpx, contains('<trkpt lat="49.500000" lon="20.100000"/>'));
    expect(gpx, contains('<ele>1310.3</ele>'));
    // start, przystanek, cel; bez punktu „przez”
    expect(RegExp('<wpt ').allMatches(gpx).length, 3);
    expect(gpx, contains('<name>Start: Rabka &amp; okolice</name>'));
    expect(gpx, contains('<name>Przystanek 1: Schronisko &quot;Pod Bańkami&quot;</name>'));
    expect(gpx, contains('<name>Cel: Turbacz</name>'));
    expect(gpx.trim(), endsWith('</gpx>'));
  });

  test('nazwa pliku GPX', () {
    expect(nazwaPlikuGpx('Rabka → Turbacz'), 'rabka-turbacz.gpx');
    expect(nazwaPlikuGpx('Ćwilin · 28.11.2026'), 'cwilin-28-11-2026.gpx');
    expect(nazwaPlikuGpx('→'), 'trasa.gpx');
  });
}
