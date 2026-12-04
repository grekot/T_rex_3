import 'dart:math' as math;

import 'plan.dart';
import 'trasa.dart';

/// Miejsce, do którego prowadzi nawigacja: przystanek, cel albo powrót do startu.
/// Punkty „przez” nie są celami (nawigacja ich nie ogłasza).
class CelNawigacji {
  const CelNawigacji({required this.nazwa, required this.odStartu, this.indeksPlanu});

  final String nazwa;

  /// Metry od początku pokazywanej trasy (z powrotem: także cały powrót).
  final double odStartu;

  /// Punkt planu; null dla końca powrotu do startu.
  final int? indeksPlanu;
}

/// Gdzie jesteśmy względem trasy.
class StanNawigacji {
  const StanNawigacji({
    required this.odStartu,
    required this.odTrasy,
    required this.pozaTrasa,
    required this.cel,
    required this.doCelu,
    required this.czasDoCelu,
    required this.podejsciaDoCelu,
    required this.doKonca,
    required this.czasDoKonca,
    required this.naMiejscu,
  });

  /// Metry trasy przebyte do miejsca, nad którym jesteśmy (rzut pozycji na trasę).
  final double odStartu;

  /// Odległość od trasy w metrach.
  final double odTrasy;

  /// Zszedł z trasy (potwierdzone kilkoma pozycjami, z histerezą).
  final bool pozaTrasa;

  /// Następny cel; null po dojściu do końca.
  final CelNawigacji? cel;
  final double doCelu;
  final Duration czasDoCelu;
  final double podejsciaDoCelu;
  final double doKonca;
  final Duration czasDoKonca;

  /// Koniec trasy osiągnięty.
  final bool naMiejscu;
}

/// Prowadzenie po trasie: rzutuje kolejne pozycje GPS na trasę, liczy, ile zostało do następnego
/// przystanku i do końca, i wykrywa zejście z trasy.
///
/// Rzut szuka najpierw w oknie wokół poprzedniego miejsca (trochę wstecz, sporo do przodu), żeby
/// na trasie „tam i z powrotem” albo przy pętli nie przeskakiwać na drugi przebieg tej samej
/// ścieżki. Dopiero gdy w oknie nic nie pasuje, szuka po całej trasie.
class Nawigator {
  Nawigator(
    this.trasa,
    this.cele, {
    this.progZejscia = 50,
    this.progPowrotu = 30,
    this.potwierdzenia = 2,
    this.oknoWstecz = 150,
    this.oknoNaprzod = 1500,
  }) : _podejscia = List.filled(trasa.punkty.length, 0),
       _zejscia = List.filled(trasa.punkty.length, 0) {
    // narastające podejścia i zejścia (z tą samą histerezą 5 m co suma dla całej trasy)
    var odniesienie = trasa.punkty.isEmpty ? null : trasa.punkty.first.wysokosc;
    double gora = 0, dol = 0;
    for (var i = 0; i < trasa.punkty.length; i++) {
      final h = trasa.punkty[i].wysokosc;
      if (h != null) {
        odniesienie ??= h;
        final r = h - odniesienie;
        if (r >= 5) {
          gora += r;
          odniesienie = h;
        } else if (r <= -5) {
          dol -= r;
          odniesienie = h;
        }
      }
      _podejscia[i] = gora;
      _zejscia[i] = dol;
    }
  }

  /// Cele z planu: przystanki i cel (bez punktów „przez”); przy powrocie dochodzi start na końcu.
  factory Nawigator.dlaPlanu(Trasa pokazywana, Trasa tam, PlanTrasy plan, {required bool powrot}) {
    final indeksy = indeksyNaTrasie(tam, plan.punkty);
    final cele = <CelNawigacji>[
      if (indeksy != null)
        for (final k in plan.indeksyCelow)
          CelNawigacji(
            nazwa: _nazwa(plan, k, powrot: powrot),
            odStartu: tam.punkty[indeksy[k]].odStartu,
            indeksPlanu: k,
          ),
      if (powrot) CelNawigacji(nazwa: 'Start (powrót)', odStartu: pokazywana.dlugosc, indeksPlanu: 0),
    ];
    if (cele.isEmpty || cele.last.odStartu < pokazywana.dlugosc - 1) {
      cele.add(CelNawigacji(nazwa: 'Koniec trasy', odStartu: pokazywana.dlugosc));
    }
    return Nawigator(pokazywana, cele);
  }

  static String _nazwa(PlanTrasy plan, int i, {required bool powrot}) {
    final p = plan.punkty[i];
    final rodzaj = switch (p.rodzaj) {
      RodzajPunktu.cel => powrot ? 'Punkt zawrócenia' : 'Cel',
      RodzajPunktu.przystanek => 'Przystanek ${plan.numerPrzystanku(i)}',
      _ => 'Punkt',
    };
    return p.nazwa == null ? rodzaj : '$rodzaj: ${p.nazwa}';
  }

  final Trasa trasa;
  final List<CelNawigacji> cele;

  /// Dalej niż tyle metrów od trasy (i niż dokładność GPS) = poza trasą.
  final double progZejscia;

  /// Bliżej niż tyle metrów = znów na trasie (histereza, żeby alarm nie migał).
  final double progPowrotu;

  /// Ile kolejnych pozycji musi to potwierdzić.
  final int potwierdzenia;
  final double oknoWstecz;
  final double oknoNaprzod;

  final List<double> _podejscia;
  final List<double> _zejscia;

  double? _ostatnio;
  bool _poza = false;
  int _licznik = 0;

  /// Nowa pozycja GPS; [dokladnosc] w metrach (jeśli znana).
  StanNawigacji aktualizuj(double lat, double lon, {double? dokladnosc}) {
    final pkt = trasa.punkty;
    if (pkt.length < 2) {
      return _stan(0, 0, 0);
    }
    var rzut = _rzut(
      lat,
      lon,
      od: _ostatnio == null ? 0 : _ostatnio! - oknoWstecz,
      doM: _ostatnio == null ? double.infinity : _ostatnio! + oknoNaprzod,
    );
    // poza oknem (np. skrót albo GPS skoczył): cała trasa
    if (rzut.$2 > progZejscia) {
      final calosc = _rzut(lat, lon, od: 0, doM: double.infinity);
      if (calosc.$2 < rzut.$2 - 20) rzut = calosc;
    }
    final (odStartu, odTrasy, segment) = rzut;
    // zejście z trasy: z histerezą i potwierdzeniem
    final prog = math.max(progZejscia, dokladnosc ?? 0);
    final chcePoza = _poza ? odTrasy > progPowrotu : odTrasy > prog;
    if (chcePoza != _poza) {
      _licznik++;
      if (_licznik >= potwierdzenia) {
        _poza = chcePoza;
        _licznik = 0;
      }
    } else {
      _licznik = 0;
    }
    // poza trasą nie przesuwamy postępu (żeby po powrocie szukać od tego samego miejsca)
    if (!_poza) _ostatnio = odStartu;
    return _stan(_ostatnio ?? odStartu, odTrasy, segment);
  }

  StanNawigacji _stan(double odStartu, double odTrasy, int segment) {
    final dlugosc = trasa.dlugosc;
    CelNawigacji? cel;
    for (final c in cele) {
      // cel uznany za osiągnięty 25 m przed nim (rzut na zakręcie bywa nieco krótszy)
      if (c.odStartu > odStartu + 25) {
        cel = c;
        break;
      }
    }
    final i = _indeksDla(odStartu);
    Duration czas(double doM, int doI) => czasPrzejscia(
      dlugoscM: math.max(0, doM - odStartu),
      podejsciaM: math.max(0, _podejscia[doI] - _podejscia[i]),
      zejsciaM: math.max(0, _zejscia[doI] - _zejscia[i]),
      rowerem: trasa.rowerem,
    );
    final iKonca = trasa.punkty.length - 1;
    final iCelu = cel == null ? iKonca : _indeksDla(cel.odStartu);
    return StanNawigacji(
      odStartu: odStartu,
      odTrasy: odTrasy,
      pozaTrasa: _poza,
      cel: cel,
      doCelu: cel == null ? 0 : math.max(0, cel.odStartu - odStartu),
      czasDoCelu: cel == null ? Duration.zero : czas(cel.odStartu, iCelu),
      podejsciaDoCelu: cel == null ? 0 : math.max(0, _podejscia[iCelu] - _podejscia[i]),
      doKonca: math.max(0, dlugosc - odStartu),
      czasDoKonca: czas(dlugosc, iKonca),
      naMiejscu: cel == null,
    );
  }

  /// Indeks punktu śladu najbliższego odległości [odStartu] (wyszukiwanie binarne).
  int _indeksDla(double odStartu) {
    final p = trasa.punkty;
    var lo = 0, hi = p.length - 1;
    while (lo < hi) {
      final m = (lo + hi) >> 1;
      if (p[m].odStartu < odStartu) {
        lo = m + 1;
      } else {
        hi = m;
      }
    }
    return lo;
  }

  /// Rzut na odcinki śladu w zakresie [od, doM] metrów: (metry od startu, odległość, nr odcinka).
  (double, double, int) _rzut(double lat, double lon, {required double od, required double doM}) {
    final p = trasa.punkty;
    // płaskie współrzędne w metrach wokół pozycji (wystarczą na odległości do kilku km)
    final kx = 111320 * math.cos(lat * math.pi / 180), ky = 110540.0;
    var najlepiej = (0.0, double.infinity, 0);
    for (var s = 0; s + 1 < p.length; s++) {
      final a = p[s], b = p[s + 1];
      if (b.odStartu < od || a.odStartu > doM) continue;
      final ax = (a.lon - lon) * kx, ay = (a.lat - lat) * ky;
      final bx = (b.lon - lon) * kx, by = (b.lat - lat) * ky;
      final dx = bx - ax, dy = by - ay;
      final dl2 = dx * dx + dy * dy;
      final t = dl2 == 0 ? 0.0 : ((-ax * dx - ay * dy) / dl2).clamp(0.0, 1.0);
      final x = ax + t * dx, y = ay + t * dy;
      final d = math.sqrt(x * x + y * y);
      if (d < najlepiej.$2) najlepiej = (a.odStartu + t * (b.odStartu - a.odStartu), d, s);
    }
    return najlepiej;
  }
}

/// Punkt na trasie w odległości [metry] od startu (do symulacji i znacznika na profilu).
(double, double) punktNaTrasie(Trasa trasa, double metry) {
  final p = trasa.punkty;
  if (p.isEmpty) return (0, 0);
  if (metry <= 0) return (p.first.lon, p.first.lat);
  for (var i = 1; i < p.length; i++) {
    if (p[i].odStartu >= metry) {
      final a = p[i - 1], b = p[i];
      final dl = b.odStartu - a.odStartu;
      final t = dl == 0 ? 0.0 : (metry - a.odStartu) / dl;
      return (a.lon + t * (b.lon - a.lon), a.lat + t * (b.lat - a.lat));
    }
  }
  return (p.last.lon, p.last.lat);
}
