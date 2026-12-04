import '../trasa/plan.dart';
import '../trasa/trasa.dart';

/// Rola punktu trasy w prognozie (do ikony i podpisu).
enum RolaPunktu { start, przystanek, najwyzej, naTrasie, cel, powrot }

/// Punkt trasy, dla którego pokazujemy pogodę: gdzie jest i kiedy tam będziesz (czas DIN od startu).
class PunktPogody {
  const PunktPogody({
    required this.nazwa,
    required this.rola,
    required this.indeks,
    required this.lat,
    required this.lon,
    required this.wysokosc,
    required this.odStartu,
    required this.poCzasie,
    this.najwyzej = false,
  });

  /// Np. „Start: Palenica Białczańska”, „Najwyżej”, „Na trasie”.
  final String nazwa;
  final RolaPunktu rola;

  /// Indeks w [Trasa.punkty].
  final int indeks;
  final double lat;
  final double lon;

  /// m n.p.m. z trasy (BRouter, model terenu); null, gdy trasa nie ma wysokości.
  final double? wysokosc;

  /// Metry od startu.
  final double odStartu;

  /// Czas dojścia od startu według normy DIN 33466.
  final Duration poCzasie;

  /// Najwyższy punkt trasy (także wtedy, gdy to zarazem cel albo przystanek).
  final bool najwyzej;

  PunktPogody _zNajwyzej() => PunktPogody(
    nazwa: nazwa,
    rola: rola,
    indeks: indeks,
    lat: lat,
    lon: lon,
    wysokosc: wysokosc,
    odStartu: odStartu,
    poCzasie: poCzasie,
    najwyzej: true,
  );
}

/// Czas dojścia (trasy rowerowej: dojazdu) od startu do punktu [indeks] trasy według DIN 33466: liczony dla kawałka trasy
/// od startu do tego punktu (długość, podejścia, zejścia), tak samo jak czas całej trasy.
Duration czasDoPunktu(Trasa t, int indeks) {
  if (t.punkty.isEmpty || indeks <= 0) return Duration.zero;
  final i = indeks.clamp(0, t.punkty.length - 1);
  final (gora, dol) = sumaPrzewyzszen([
    for (final p in t.punkty.take(i + 1))
      if (p.wysokosc != null) p.wysokosc!,
  ]);
  return czasPrzejscia(dlugoscM: t.punkty[i].odStartu, podejsciaM: gora, zejsciaM: dol, rowerem: t.rowerem);
}

/// Najbliższy punkt trasy do (lat, lon), szukany od indeksu [od] (kolejne punkty planu leżą na
/// trasie po kolei, więc przy pętli i powrocie nie łapiemy tego samego miejsca z drugiej strony).
int najblizszyIndeks(Trasa t, double lat, double lon, {int od = 0}) {
  var najlepszy = od.clamp(0, t.punkty.length - 1);
  var min = double.infinity;
  for (var i = najlepszy; i < t.punkty.length; i++) {
    final p = t.punkty[i];
    final d = odlegloscM(lat, lon, p.lat, p.lon);
    if (d < min) {
      min = d;
      najlepszy = i;
    }
  }
  return najlepszy;
}

/// Punkty trasy do prognozy: start, przystanki z planu, najwyższy punkt, cel (przy powrocie
/// także punkt zawrócenia i powrót na start), a gdy między nimi jest dłużej niż [maksPrzerwa]
/// marszu, także punkty pośrednie. Najwyżej [maksPunktow] (open-meteo i ekran telefonu).
///
/// [nazwa] podaje podpis punktu planu (np. „Start: Palenica”); bez planu (np. trasa z GPX)
/// start i cel to po prostu początek i koniec śladu.
List<PunktPogody> punktyPogody(
  Trasa t, {
  PlanTrasy? plan,
  bool powrot = false,
  String Function(int indeksPlanu)? nazwa,
  Duration maksPrzerwa = const Duration(hours: 2, minutes: 30),
  int maksPunktow = 8,
}) {
  final n = t.punkty.length;
  if (n == 0) return const [];

  PunktPogody punkt(int i, String opis, RolaPunktu rola) {
    final p = t.punkty[i];
    return PunktPogody(
      nazwa: opis,
      rola: rola,
      indeks: i,
      lat: p.lat,
      lon: p.lon,
      wysokosc: p.wysokosc,
      odStartu: p.odStartu,
      poCzasie: czasDoPunktu(t, i),
    );
  }

  String nazwaPlanu(int i, String domyslna) => nazwa?.call(i) ?? domyslna;

  final wynik = <PunktPogody>[
    punkt(0, plan != null && plan.dlugosc > 0 ? nazwaPlanu(0, 'Start') : 'Start', RolaPunktu.start),
  ];

  // przystanki i cel z planu, po kolei wzdłuż trasy
  var szukajOd = 0;
  var celIndeks = n - 1;
  if (plan != null && plan.dlugosc > 1) {
    for (final ip in plan.indeksyCelow) {
      final pp = plan.punkty[ip];
      final jestCel = ip == plan.dlugosc - 1;
      // cel bez powrotu to zawsze koniec trasy (BRouter przyciąga punkt do ścieżki)
      final i = jestCel && !powrot ? n - 1 : najblizszyIndeks(t, pp.lat, pp.lon, od: szukajOd);
      szukajOd = i;
      if (jestCel) {
        celIndeks = i;
        wynik.add(punkt(i, nazwaPlanu(ip, powrot ? 'Punkt zawrócenia' : 'Cel'), RolaPunktu.cel));
      } else {
        wynik.add(punkt(i, nazwaPlanu(ip, 'Przystanek'), RolaPunktu.przystanek));
      }
    }
  } else if (n > 1) {
    wynik.add(punkt(n - 1, powrot ? 'Punkt zawrócenia' : 'Cel', RolaPunktu.cel));
  }
  if (powrot && celIndeks < n - 1) wynik.add(punkt(n - 1, 'Powrót na start', RolaPunktu.powrot));

  // najwyższy punkt: osobno albo jako znacznik na punkcie, który i tak jest w prognozie
  // (gdy leży bliżej niż 300 m od niego)
  int? iMax;
  for (var i = 0; i < n; i++) {
    final h = t.punkty[i].wysokosc;
    if (h != null && (iMax == null || h > t.punkty[iMax].wysokosc!)) iMax = i;
  }
  if (iMax != null) {
    final odMax = t.punkty[iMax].odStartu;
    final blisko = wynik.indexWhere((p) => (p.odStartu - odMax).abs() < 300);
    if (blisko >= 0) {
      wynik[blisko] = wynik[blisko]._zNajwyzej();
    } else {
      wynik.add(punkt(iMax, 'Najwyżej', RolaPunktu.najwyzej)._zNajwyzej());
    }
  }
  wynik.sort((a, b) => a.indeks.compareTo(b.indeks));

  // punkty pośrednie: długie przerwy dzielimy po równo w czasie marszu
  for (var k = 0; k < wynik.length - 1 && wynik.length < maksPunktow; k++) {
    final a = wynik[k], b = wynik[k + 1];
    final przerwa = b.poCzasie - a.poCzasie;
    if (przerwa <= maksPrzerwa || b.indeks - a.indeks < 2) continue;
    final czesci = (przerwa.inMinutes / maksPrzerwa.inMinutes).ceil();
    final nowe = <PunktPogody>[];
    for (var c = 1; c < czesci && wynik.length + nowe.length < maksPunktow; c++) {
      final cel = a.poCzasie + przerwa * (c / czesci);
      final i = _indeksPoCzasie(t, a.indeks, b.indeks, cel);
      if (i <= a.indeks || i >= b.indeks || nowe.any((p) => p.indeks == i)) continue;
      nowe.add(punkt(i, 'Na trasie', RolaPunktu.naTrasie));
    }
    wynik.insertAll(k + 1, nowe);
    k += nowe.length;
  }
  return wynik;
}

/// Pierwszy indeks między [od] i [do_], w którym czas DIN dochodzi do [cel] (szukanie połówkowe:
/// czas od startu rośnie wzdłuż trasy).
int _indeksPoCzasie(Trasa t, int od, int do_, Duration cel) {
  var lo = od, hi = do_;
  while (hi - lo > 1) {
    final s = (lo + hi) ~/ 2;
    if (czasDoPunktu(t, s) < cel) {
      lo = s;
    } else {
      hi = s;
    }
  }
  return hi;
}
