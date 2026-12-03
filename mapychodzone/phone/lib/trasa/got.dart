// Punkty GOT PTTK (Górska Odznaka Turystyczna) – szacunek według zasady ogólnej regulaminu.
//
// Regulamin GOT PTTK obowiązujący od 1 stycznia 2026 r. (uchwała KTG ZG PTTK nr 48/XXI/2025,
// zatwierdzona uchwałą Prezydium ZG PTTK nr 108/XX/2025):
// - § 6 pkt 2: trasa spoza wykazu „Tras punktowanych do GOT PTTK” – 1 pkt za każdy przebyty
//   kilometr i 1 pkt za każde pokonane 100 m sumy podejść, zaokrąglane w górę do 1 pkt po
//   przebyciu min. 0,5 km trasy lub min. 50 m sumy podejść;
// - § 6 pkt 3: najwyżej 50 pkt na trasie dziennej;
// - § 18 pkt 3: odcinki spoza wykazu wpisuje się do książeczki osobno (km i podejścia w pełnych
//   setkach metrów), więc zaokrąglamy każdy odcinek osobno;
// - § 7 i § 18 pkt 4: góry polskie oraz Sudety i Karpaty w Niemczech, Czechach, na Słowacji
//   i Ukrainie; za granicą według § 6 pkt 2, najwyżej 50 % normy popularnej i małych stopni.
//
// Oficjalny wykaz punktowanych tras w Polsce istnieje tylko jako ok. 100 szkiców w książce COTG
// PTTK „Górskie odznaki turystyczne PTTK. Regulaminy”, więc aplikacja go nie zna: wynik to
// szacunek, w książeczce na trasach z wykazu może wyjść inaczej.

import '../wedrowki/slad.dart';

/// Najwięcej punktów GOT zaliczanych za jeden dzień (§ 6 pkt 3).
const gotNaDzien = 50;

/// Normy punktów (§ 12 pkt 2): popularna i małe stopnie.
const normyGot = {'popularna': 60, 'mała brązowa': 120, 'mała srebrna': 360, 'mała złota': 720};

/// Punkty za długość: 1 pkt za każdy km, od 0,5 km w górę (12,5 km → 13 pkt, 12,4 km → 12 pkt).
int punktyGotZaKm(double metry) => metry <= 0 ? 0 : (metry / 1000 + 0.5 + 1e-9).floor();

/// Punkty za podejścia: 1 pkt za każde 100 m sumy podejść, od 50 m w górę (150 m → 2 pkt).
int punktyGotZaPodejscia(double metry) => metry <= 0 ? 0 : (metry / 100 + 0.5 + 1e-9).floor();

/// Odcinek trasy wpisywany osobno: długość i suma podejść.
class OdcinekGot {
  const OdcinekGot({required this.opis, required this.dlugosc, required this.podejscia});

  /// Np. „do: Turbacz” albo „2.12.2026”.
  final String opis;

  /// Metry.
  final double dlugosc;

  /// Suma podejść w metrach.
  final double podejscia;

  int get zaKm => punktyGotZaKm(dlugosc);
  int get zaPodejscia => punktyGotZaPodejscia(podejscia);
  int get punkty => zaKm + zaPodejscia;
}

/// Punkty GOT trasy albo wędrówki: odcinki (każdy zaokrąglany osobno) i suma.
class PunktyGot {
  const PunktyGot(this.odcinki, {this.dniami = false});

  /// Trasa w jednym odcinku.
  factory PunktyGot.calosc(double dlugosc, double podejscia) =>
      PunktyGot([OdcinekGot(opis: 'Cała trasa', dlugosc: dlugosc, podejscia: podejscia)]);

  final List<OdcinekGot> odcinki;

  /// Odcinki to kolejne dni (wędrówka): każdy dzień obcięty do [gotNaDzien].
  final bool dniami;

  /// Suma punktów odcinków (bez limitu dziennego).
  int get suma => odcinki.fold(0, (s, o) => s + o.punkty);

  /// Punkty do zaliczenia: przy wędrówce z limitem dziennym, przy planie bez (nie wiadomo,
  /// w ile dni pójdziesz; [ponadLimit] mówi, czy w jeden dzień byłoby za dużo).
  int get zaliczone => dniami ? odcinki.fold(0, (s, o) => s + (o.punkty > gotNaDzien ? gotNaDzien : o.punkty)) : suma;

  /// Trasa (albo któryś dzień wędrówki) ma więcej niż [gotNaDzien] punktów.
  bool get ponadLimit => dniami ? odcinki.any((o) => o.punkty > gotNaDzien) : suma > gotNaDzien;

  /// „ok. 23 pkt GOT”.
  String get krotko => 'ok. $zaliczone pkt GOT';
}

/// Obszar, w którym GOT PTTK liczy wycieczki (§ 7): prostokąty [lonMin, latMin, lonMax, latMax].
///
/// Zgrubnie, bez granic państw: Sudety z Przedgórzem (PL, CZ i skrawek DE), Karpaty w Polsce,
/// Czechach i na Słowacji (bez Ukrainy) oraz Góry Świętokrzyskie. Prostokąt Karpat obejmuje też
/// kotliny i skrawki nizin; to wystarcza, by nie pokazywać punktów na trasie np. w Alpach.
const obszaryGot = <(String, List<double>)>[
  ('Sudety', [14.55, 49.95, 17.65, 51.05]),
  ('Sudety Wschodnie (CZ)', [16.9, 49.55, 17.95, 50.35]),
  ('Karpaty', [16.95, 47.95, 22.95, 50.02]),
  ('Góry Świętokrzyskie', [20.3, 50.6, 21.75, 51.1]),
];

/// Czy punkt leży w górach, w których GOT liczy wycieczki (zgrubnie, [obszaryGot]).
bool wObszarzeGot(double lat, double lon) => obszaryGot.any((o) {
      final p = o.$2;
      return lon >= p[0] && lat >= p[1] && lon <= p[2] && lat <= p[3];
    });

/// Czy trasa (pary lat, lon) przebiega głównie (co najmniej w połowie punktów) w obszarze GOT.
bool trasaWObszarzeGot(Iterable<(double, double)> punkty) {
  var w = 0, wszystkie = 0;
  for (final (lat, lon) in punkty) {
    wszystkie++;
    if (wObszarzeGot(lat, lon)) w++;
  }
  return wszystkie > 0 && w * 2 >= wszystkie;
}

/// Punkty GOT nagranej wędrówki: osobno każdy dzień (limit 50 pkt dziennie), null poza górami GOT.
PunktyGot? punktyGotWedrowki(List<PunktSladu> punkty) {
  if (!trasaWObszarzeGot([for (final p in punkty) (p.lat, p.lon)])) return null;
  final dni = <List<PunktSladu>>[];
  for (final p in punkty) {
    final c = p.czas;
    if (dni.isEmpty || !_tenSamDzien(dni.last.last.czas, c)) dni.add([]);
    dni.last.add(p);
  }
  return PunktyGot(dniami: true, [
    for (final d in dni)
      if (statystykiSladu(d) case final s)
        OdcinekGot(
          opis: '${d.first.czas.day}.${d.first.czas.month.toString().padLeft(2, '0')}.${d.first.czas.year}',
          dlugosc: s.dystans,
          podejscia: s.podejscia,
        ),
  ]);
}

bool _tenSamDzien(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
