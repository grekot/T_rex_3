import 'dart:convert';
import 'dart:math' as math;

import '../trasa/trasa.dart';

/// Jedna pozycja z GPS zapisana podczas wędrówki.
class PunktSladu {
  const PunktSladu({
    required this.czas,
    required this.lat,
    required this.lon,
    this.wysokosc,
    this.dokladnosc,
    this.cisnienie,
  });

  final DateTime czas;
  final double lat;
  final double lon;

  /// Wysokość z GPS (m n.p.m.), może być pusta.
  final double? wysokosc;

  /// Dokładność położenia w metrach (promień), może być pusta.
  final double? dokladnosc;

  /// Ciśnienie z barometru telefonu (hPa), gdy telefon go ma; z niego [wysokosciSladu].
  final double? cisnienie;

  /// Wiersz pliku usługi nagrywania (Nagrywanie.kt): `ms;lat;lon;wysokość;dokładność;ciśnienie`.
  static PunktSladu? zWiersza(String wiersz) {
    final p = wiersz.trim().split(';');
    if (p.length < 3) return null;
    final ms = int.tryParse(p[0]), lat = double.tryParse(p[1]), lon = double.tryParse(p[2]);
    if (ms == null || lat == null || lon == null) return null;
    return PunktSladu(
      czas: DateTime.fromMillisecondsSinceEpoch(ms),
      lat: lat,
      lon: lon,
      wysokosc: p.length > 3 ? double.tryParse(p[3]) : null,
      dokladnosc: p.length > 4 ? double.tryParse(p[4]) : null,
      cisnienie: p.length > 5 ? double.tryParse(p[5]) : null,
    );
  }
}

/// Wysokość z ciśnienia (atmosfera standardowa): dokładna co do zmian, ale przesunięta
/// o pogodę (1 hPa ≈ 8 m), dlatego [wysokosciSladu] dopasowuje ją do GPS.
double wysokoscZCisnienia(double hPa) => 44330 * (1 - math.pow(hPa / 1013.25, 1 / 5.255).toDouble());

/// Najlepsza wysokość każdej pozycji (null, gdy brak): z barometru, jeśli jest przy większości
/// pozycji, inaczej z GPS.
///
/// Barometr: zmiany wysokości dokładne do ok. 1 m (GPS skacze o kilka–kilkanaście), ale poziom
/// zależy od pogody i dryfuje przez dzień. Poprawka = mediana różnic (GPS − barometr) z pozycji
/// o dobrej dokładności w oknie ±10 minut (minutowe kubełki), więc dryf pogody znika, a drobne
/// zmiany wysokości zostają z barometru.
List<double?> wysokosciSladu(List<PunktSladu> punkty) {
  final zBaro = punkty.where((p) => p.cisnienie != null).length;
  if (punkty.isEmpty || zBaro < punkty.length * 0.8) return [for (final p in punkty) p.wysokosc];
  final t0 = punkty.first.czas;
  int minuta(PunktSladu p) => p.czas.difference(t0).inMinutes;
  final roznice = <int, List<double>>{};
  for (final p in punkty) {
    final c = p.cisnienie, h = p.wysokosc;
    if (c == null || h == null || (p.dokladnosc ?? 99) > 20) continue;
    (roznice[minuta(p)] ??= []).add(h - wysokoscZCisnienia(c));
  }
  double mediana(List<double> l) {
    final s = [...l]..sort();
    return s.length.isOdd ? s[s.length ~/ 2] : (s[s.length ~/ 2 - 1] + s[s.length ~/ 2]) / 2;
  }

  final wszystkie = [for (final l in roznice.values) ...l];
  // bez żadnej dobrej wysokości z GPS: sam barometr (zmiany dobre, poziom z atmosfery standardowej)
  final calosc = wszystkie.isEmpty ? 0.0 : mediana(wszystkie);
  final kubelki = {for (final e in roznice.entries) e.key: mediana(e.value)};
  final poprawki = <int, double>{};
  double poprawka(int m) => poprawki[m] ??= () {
    final okno = [
      for (var k = m - 10; k <= m + 10; k++)
        ?kubelki[k],
    ];
    return okno.length < 3 ? calosc : mediana(okno);
  }();
  return [
    for (final p in punkty)
      switch (p.cisnienie) {
        final c? => wysokoscZCisnienia(c) + poprawka(minuta(p)),
        null => p.wysokosc,
      },
  ];
}

/// Liczby wędrówki.
class StatystykiSladu {
  const StatystykiSladu({
    required this.dystans,
    required this.czasCalkowity,
    required this.czasRuchu,
    required this.podejscia,
    required this.zejscia,
    this.najwyzej,
  });

  final double dystans;
  final Duration czasCalkowity;
  final Duration czasRuchu;
  final double podejscia;
  final double zejscia;
  final double? najwyzej;

  Duration get czasPostoju => czasCalkowity - czasRuchu;

  /// Średnia prędkość w ruchu (km/h).
  double get predkoscRuchu => czasRuchu.inSeconds == 0 ? 0 : dystans / czasRuchu.inSeconds * 3.6;
}

/// Pozycje słabsze niż tyle metrów pomijamy (np. pierwsze sekundy po włączeniu GPS).
const _najgorszaDokladnosc = 35.0;

/// Ruch szybszy niż ok. 0,5 km/h między pozycjami liczy się do czasu ruchu.
const _minPredkoscRuchu = 0.15; // m/s

/// Postój: GPS „pływa” o kilka metrów, więc krok krótszy niż tyle metrów nie dodaje dystansu.
const _minKrok = 4.0;

/// Pozycje użyte do liczenia: bez słabych i bez skoków szybszych niż 15 m/s (ok. 54 km/h, błąd GPS).
List<PunktSladu> oczyscSlad(List<PunktSladu> punkty) {
  final wynik = <PunktSladu>[];
  for (final p in punkty) {
    if ((p.dokladnosc ?? 0) > _najgorszaDokladnosc) continue;
    if (wynik.isNotEmpty) {
      final o = wynik.last;
      final s = p.czas.difference(o.czas).inMilliseconds / 1000;
      final d = odlegloscM(o.lat, o.lon, p.lat, p.lon);
      if (s > 0 && d / s > 15) continue;
    }
    wynik.add(p);
  }
  return wynik;
}

/// Statystyki: dystans bez drgań postoju, czas ruchu, podejścia z wygładzonej wysokości.
StatystykiSladu statystykiSladu(List<PunktSladu> surowe) {
  final punkty = oczyscSlad(surowe);
  if (punkty.length < 2) {
    return StatystykiSladu(
      dystans: 0,
      czasCalkowity: surowe.length < 2 ? Duration.zero : surowe.last.czas.difference(surowe.first.czas),
      czasRuchu: Duration.zero,
      podejscia: 0,
      zejscia: 0,
      najwyzej: punkty.isEmpty ? null : punkty.first.wysokosc,
    );
  }
  double dystans = 0;
  var ruch = Duration.zero;
  var kotwica = punkty.first;
  for (final p in punkty.skip(1)) {
    final d = odlegloscM(kotwica.lat, kotwica.lon, p.lat, p.lon);
    final s = p.czas.difference(kotwica.czas);
    // krok liczy się dopiero, gdy odejdziemy od kotwicy dalej niż drgania GPS
    if (d >= _minKrok) {
      dystans += d;
      if (s.inMilliseconds > 0 && d / (s.inMilliseconds / 1000) >= _minPredkoscRuchu) ruch += s;
      kotwica = p;
    } else if (s > const Duration(minutes: 2)) {
      // długi postój: kotwica przechodzi dalej bez dodawania czasu ruchu
      kotwica = p;
    }
  }
  // wysokość z GPS skacze o kilka–kilkanaście metrów: średnia z 5 pozycji, potem histereza 5 m;
  // z barometrem (dokładniejsza) próg 2 m
  final zBarometru = punkty.any((p) => p.cisnienie != null);
  final h = [
    for (final w in wysokosciSladu(punkty)) ?w,
  ];
  final wygladzone = [
    for (var i = 0; i < h.length; i++)
      h.sublist(math.max(0, i - 2), math.min(h.length, i + 3)).reduce((a, b) => a + b) /
          (math.min(h.length, i + 3) - math.max(0, i - 2)),
  ];
  final (gora, dol) = sumaPrzewyzszen(wygladzone, prog: zBarometru ? 2 : 5);
  return StatystykiSladu(
    dystans: dystans,
    czasCalkowity: punkty.last.czas.difference(punkty.first.czas),
    czasRuchu: ruch,
    podejscia: gora,
    zejscia: dol,
    najwyzej: wygladzone.isEmpty ? null : wygladzone.reduce(math.max),
  );
}

/// Zapisana wędrówka (plik JSON w katalogu aplikacji, tylko w telefonie).
class Wedrowka {
  const Wedrowka({required this.id, required this.nazwa, required this.punkty, this.region});

  /// Czas rozpoczęcia w ms (też nazwa pliku).
  final String id;
  final String nazwa;
  final String? region;
  final List<PunktSladu> punkty;

  DateTime? get poczatek => punkty.isEmpty ? null : punkty.first.czas;

  StatystykiSladu get statystyki => statystykiSladu(punkty);

  Map<String, dynamic> doJson() => {
    'v': 1,
    'id': id,
    'nazwa': nazwa,
    'region': region,
    // zwarty zapis: [ms, lat, lon, wysokość, dokładność, ciśnienie]
    'p': [
      for (final p in punkty) [p.czas.millisecondsSinceEpoch, p.lat, p.lon, p.wysokosc, p.dokladnosc, p.cisnienie],
    ],
  };

  factory Wedrowka.zJson(Map<String, dynamic> j) => Wedrowka(
    id: '${j['id']}',
    nazwa: j['nazwa'] as String? ?? 'Wędrówka',
    region: j['region'] as String?,
    punkty: [
      for (final p in (j['p'] as List? ?? const []).cast<List>())
        PunktSladu(
          czas: DateTime.fromMillisecondsSinceEpoch((p[0] as num).toInt()),
          lat: (p[1] as num).toDouble(),
          lon: (p[2] as num).toDouble(),
          wysokosc: (p.length > 3 ? p[3] as num? : null)?.toDouble(),
          dokladnosc: (p.length > 4 ? p[4] as num? : null)?.toDouble(),
          cisnienie: (p.length > 5 ? p[5] as num? : null)?.toDouble(),
        ),
    ],
  );

  String zakoduj() => jsonEncode(doJson());
}

/// Plik GPX nagranego śladu (z czasem każdej pozycji), np. do Stravy albo Zepp.
String gpxSladu(Wedrowka w) {
  String x(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<gpx version="1.1" creator="MapyChodzone" xmlns="http://www.topografix.com/GPX/1/1">')
    ..writeln('  <metadata>')
    ..writeln('    <name>${x(w.nazwa)}</name>')
    ..writeln('    <time>${(w.poczatek ?? DateTime.now()).toUtc().toIso8601String()}</time>')
    ..writeln('  </metadata>')
    ..writeln('  <trk>')
    ..writeln('    <name>${x(w.nazwa)}</name>')
    ..writeln('    <type>hiking</type>')
    ..writeln('    <trkseg>');
  final punkty = oczyscSlad(w.punkty);
  final wysokosci = wysokosciSladu(punkty);
  for (final (i, p) in punkty.indexed) {
    b.write('      <trkpt lat="${p.lat.toStringAsFixed(6)}" lon="${p.lon.toStringAsFixed(6)}">');
    if (wysokosci[i] case final h?) b.write('<ele>${h.toStringAsFixed(1)}</ele>');
    b.writeln('<time>${p.czas.toUtc().toIso8601String()}</time></trkpt>');
  }
  b
    ..writeln('    </trkseg>')
    ..writeln('  </trk>')
    ..writeln('</gpx>');
  return b.toString();
}
