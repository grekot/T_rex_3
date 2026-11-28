import 'plan.dart';
import 'trasa.dart';

/// Plik GPX 1.1 z trasą do zaimportowania w aplikacji Zepp (nawigacja na zegarku) albo w innej
/// aplikacji z mapą: ślad z wysokościami (`trk`) i punkty planu z nazwami (`wpt`: start,
/// przystanki, cel; punkty „przez” pomijamy, bo to nie cele).
///
/// [trasa] to trasa pokazywana (przy „powrocie tą samą drogą” razem z powrotem).
String gpxTrasy({required String nazwa, required Trasa trasa, required PlanTrasy plan, DateTime? czas}) {
  final t = (czas ?? DateTime.now()).toUtc().toIso8601String();
  final n = _xml(nazwa);
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<gpx version="1.1" creator="MapyChodzone" xmlns="http://www.topografix.com/GPX/1/1">')
    ..writeln('  <metadata>')
    ..writeln('    <name>$n</name>')
    ..writeln('    <time>$t</time>')
    ..writeln('  </metadata>');
  for (final (i, p) in plan.punkty.indexed) {
    if (!p.jestCelem && i != 0) continue;
    final rodzaj = switch (p.rodzaj) {
      RodzajPunktu.start => 'Start',
      RodzajPunktu.cel => 'Cel',
      RodzajPunktu.przystanek => 'Przystanek ${plan.numerPrzystanku(i)}',
      RodzajPunktu.przez => 'Punkt',
    };
    final opis = p.nazwa == null ? rodzaj : '$rodzaj: ${p.nazwa}';
    b
      ..writeln('  <wpt lat="${_c(p.lat)}" lon="${_c(p.lon)}">')
      ..writeln('    <name>${_xml(opis)}</name>')
      ..writeln('  </wpt>');
  }
  b
    ..writeln('  <trk>')
    ..writeln('    <name>$n</name>')
    ..writeln('    <trkseg>');
  for (final p in trasa.punkty) {
    final h = p.wysokosc;
    b.writeln(
      h == null
          ? '      <trkpt lat="${_c(p.lat)}" lon="${_c(p.lon)}"/>'
          : '      <trkpt lat="${_c(p.lat)}" lon="${_c(p.lon)}"><ele>${h.toStringAsFixed(1)}</ele></trkpt>',
    );
  }
  b
    ..writeln('    </trkseg>')
    ..writeln('  </trk>')
    ..writeln('</gpx>');
  return b.toString();
}

/// Nazwa pliku bez polskich znaków i spacji: „Rabka → Turbacz” → „rabka-turbacz.gpx”.
String nazwaPlikuGpx(String nazwa) {
  const z = 'ąćęłńóśźżĄĆĘŁŃÓŚŹŻ';
  const na = 'acelnoszzACELNOSZZ';
  final b = StringBuffer();
  for (final ch in nazwa.split('')) {
    final i = z.indexOf(ch);
    b.write(i >= 0 ? na[i] : ch);
  }
  final slug = b.toString().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  return '${slug.isEmpty ? 'trasa' : slug}.gpx';
}

String _c(double v) => v.toStringAsFixed(6);

String _xml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');
