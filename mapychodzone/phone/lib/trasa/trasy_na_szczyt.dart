import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../mapa/punkty_nazwane.dart';
import 'brouter.dart';
import 'plan.dart';
import 'trasa.dart';

/// „Trasy z parkingów” (od 20.12.2026): z karty szczytu lista tras z najbliższych parkingów
/// przy początku szlaku w trzech wersjach: najkrótsza, najszybsza (czas DIN 33466) i z najłagodniejszymi
/// podejściami (najmniejsze nachylenie na 100 m). Trasy w jedną stronę: z parkingu na szczyt.

/// Ile parkingów sprawdzamy (najbliższych w linii prostej).
const parkingowDoSzczytu = 4;

/// Najdalszy parking w linii prostej od szczytu (m).
const maksOdlegloscParkingu = 12000.0;

/// Parkingi do tras na szczyt: najbliższe w linii prostej z rangą 3 (przy początku albo końcu
/// szlaku, `narzedzia/punkty.mjs`), do [maksM]. Gdy takich nie ma, najbliższe jakiekolwiek.
List<ObiektNaMapie> parkingiDoSzczytu(
  Iterable<ObiektNaMapie> obiekty,
  double lat,
  double lon, {
  int ile = parkingowDoSzczytu,
  double maksM = maksOdlegloscParkingu,
}) {
  final blisko = [
    for (final o in obiekty)
      if (o.typ == 'parking' && odlegloscM(lat, lon, o.lat, o.lon) <= maksM) o,
  ]..sort((a, b) => odlegloscM(lat, lon, a.lat, a.lon).compareTo(odlegloscM(lat, lon, b.lat, b.lon)));
  // ten sam parking bywa w dwóch regionach (pas na styku): zostaje jeden
  final bezPowtorzen = <ObiektNaMapie>[];
  for (final o in blisko) {
    if (!bezPowtorzen.any((p) => odlegloscM(p.lat, p.lon, o.lat, o.lon) < 30)) bezPowtorzen.add(o);
  }
  final przySzlaku = [
    for (final o in bezPowtorzen)
      if ((o.ranga ?? 9) <= 3) o,
  ];
  return (przySzlaku.isNotEmpty ? przySzlaku : bezPowtorzen).take(ile).toList();
}

/// Wersje tras na szczyt.
enum WariantTrasy {
  najkrotsza('Najkrótsza'),
  najszybsza('Najszybsza'),
  najlagodniejsza('Najłagodniejsze podejścia');

  const WariantTrasy(this.etykieta);
  final String etykieta;
}

/// Rodzaj wycieczki z parkingu (od 20.12.2026).
enum RodzajWycieczki {
  wJednaStrone('W jedną stronę'),

  /// Na szczyt i z powrotem tą samą drogą do parkingu.
  tamIZPowrotem('Tam i z powrotem'),

  /// Na szczyt jedną drogą, z powrotem do tego samego parkingu inną ([policzPetle]).
  petla('Pętla');

  const RodzajWycieczki(this.etykieta);
  final String etykieta;
}

/// Jedna policzona wycieczka z parkingu: [wejscie] na szczyt, a [trasa] cała (w jedną stronę
/// to samo co wejście; tam i z powrotem: wejście i ten sam ślad odwrócony; pętla: wejście
/// i zejście inną drogą).
class TrasaZParkingu {
  TrasaZParkingu(
    this.parking,
    this.tryb,
    this.unikajStromych,
    this.wejscie, {
    this.rodzaj = RodzajWycieczki.wJednaStrone,
    Trasa? cala,
    this.punktZejscia,
  }) : trasa = cala ?? (rodzaj == RodzajWycieczki.tamIZPowrotem ? wejscie.zPowrotem() : wejscie);

  final ObiektNaMapie parking;
  final TrybTrasy tryb;
  final bool unikajStromych;
  final Trasa wejscie;
  final RodzajWycieczki rodzaj;
  final Trasa trasa;

  /// Pętla: punkt w połowie zejścia (lon, lat). W planie trasy punkt „przez”, żeby po zmianie
  /// planu trasa wracała tą samą inną drogą.
  final (double, double)? punktZejscia;

  /// Największe nachylenie podejścia na 100 m (%) na całej wycieczce, [maksNachylenie].
  late final double nachylenie = maksNachylenie(trasa);

  /// Ta sama droga na szczyt jako wycieczka tam i z powrotem.
  TrasaZParkingu tamIZPowrotem() =>
      TrasaZParkingu(parking, tryb, unikajStromych, wejscie, rodzaj: RodzajWycieczki.tamIZPowrotem);
}

/// Największe nachylenie podejścia (%) na odcinku ok. [oknoM] metrów (średnie na tym odcinku,
/// więc pojedynczy skok wysokości z modelu terenu go nie zawyża). Krótsza trasa: cała. 0 bez
/// wysokości albo bez podejść.
double maksNachylenie(Trasa t, {double oknoM = 100}) {
  final p = [
    for (final x in t.punkty)
      if (x.wysokosc != null) x,
  ];
  if (p.length < 2) return 0;
  final okno = math.min(oknoM, p.last.odStartu - p.first.odStartu);
  if (okno <= 0) return 0;
  var maks = 0.0;
  var j = 0;
  for (var i = 0; i < p.length; i++) {
    if (j < i) j = i;
    while (j < p.length - 1 && p[j].odStartu - p[i].odStartu < okno) {
      j++;
    }
    final d = p[j].odStartu - p[i].odStartu;
    if (d < okno * 0.999) break; // do końca trasy zostało mniej niż okno
    final spadek = (p[j].wysokosc! - p[i].wysokosc!) / d * 100;
    if (spadek > maks) maks = spadek;
  }
  return maks;
}

/// Ustawienia BRoutera liczone dla każdego parkingu: najkrótsza droga (bez premii za szlaki),
/// szlakami (zwykle najwygodniej i najszybciej) i z unikaniem stromych podejść.
const ustawieniaTrasNaSzczyt = [
  (TrybTrasy.najkrocej, false),
  (TrybTrasy.szlakami, false),
  (TrybTrasy.szlakiISkroty, true),
];

/// Liczy trasy z każdego parkingu na szczyt (po kolei, żeby nie zasypać brouter.de).
/// [postep]: (zrobione, wszystkie). Parking, z którego nie da się wyznaczyć trasy, jest pomijany.
Future<List<TrasaZParkingu>> policzTrasyNaSzczyt(
  Trasownik trasownik,
  ObiektNaMapie szczyt,
  List<ObiektNaMapie> parkingi, {
  void Function(int zrobione, int wszystkie)? postep,
  bool Function()? przerwij,
}) async {
  final wynik = <TrasaZParkingu>[];
  final wszystkie = parkingi.length * ustawieniaTrasNaSzczyt.length;
  var zrobione = 0;
  for (final p in parkingi) {
    for (final (tryb, strome) in ustawieniaTrasNaSzczyt) {
      if (przerwij?.call() ?? false) return wynik;
      try {
        final t = await trasownik.oblicz([(p.lon, p.lat), (szczyt.lon, szczyt.lat)], tryb: tryb, unikajStromych: strome);
        if (t.punkty.length >= 2) wynik.add(TrasaZParkingu(p, tryb, strome, t));
      } on BladTrasy {
        // np. parking poza danymi tras: zostają pozostałe
      }
      postep?.call(++zrobione, wszystkie);
    }
  }
  return wynik;
}

/// Najłagodniejsza trasa może być najwyżej tyle razy dłuższa od najkrótszej (decyzja 20.12.2026:
/// bez limitu na Turbacz wychodziło 14,5 km zakosami zamiast 6,3 km).
const maksWydluzenieLagodnej = 2.0;

/// Dla każdej wersji: najlepsze trasy według jej miary, najwyżej jedna z każdego parkingu,
/// najwyżej [ile]. Najłagodniejsze: najmniejsze nachylenie na 100 m (przy równym, w granicach
/// 1 punktu procentowego, mniej podejść), tylko trasy najwyżej [maksWydluzenieLagodnej] razy
/// dłuższe od najkrótszej ze wszystkich.
Map<WariantTrasy, List<TrasaZParkingu>> wybierzWarianty(List<TrasaZParkingu> trasy, {int ile = 3}) {
  final najkrotsza = trasy.isEmpty ? 0.0 : trasy.map((t) => t.trasa.dlugosc).reduce(math.min);
  int porownaj(WariantTrasy w, TrasaZParkingu a, TrasaZParkingu b) => switch (w) {
        WariantTrasy.najkrotsza => a.trasa.dlugosc.compareTo(b.trasa.dlugosc),
        WariantTrasy.najszybsza => a.trasa.czas.compareTo(b.trasa.czas) != 0
            ? a.trasa.czas.compareTo(b.trasa.czas)
            : a.trasa.dlugosc.compareTo(b.trasa.dlugosc),
        WariantTrasy.najlagodniejsza => (a.nachylenie - b.nachylenie).abs() >= 1
            ? a.nachylenie.compareTo(b.nachylenie)
            : a.trasa.podejscia.compareTo(b.trasa.podejscia),
      };
  return {
    for (final w in WariantTrasy.values)
      w: () {
        final posortowane = [
          for (final t in trasy)
            if (w != WariantTrasy.najlagodniejsza || t.trasa.dlugosc <= najkrotsza * maksWydluzenieLagodnej) t,
        ]..sort((a, b) => porownaj(w, a, b));
        final wybrane = <TrasaZParkingu>[];
        for (final t in posortowane) {
          if (wybrane.any((x) => identical(x.parking, t.parking))) continue;
          wybrane.add(t);
          if (wybrane.length == ile) break;
        }
        return wybrane;
      }(),
  };
}

/// Kierunek z punktu A do B po polsku w skrócie („pn.”, „pd.-zach.”…).
String kierunek(double latA, double lonA, double latB, double lonB) {
  final y = math.sin((lonB - lonA) * math.pi / 180) * math.cos(latB * math.pi / 180);
  final x = math.cos(latA * math.pi / 180) * math.sin(latB * math.pi / 180) -
      math.sin(latA * math.pi / 180) * math.cos(latB * math.pi / 180) * math.cos((lonB - lonA) * math.pi / 180);
  final az = (math.atan2(y, x) * 180 / math.pi + 360) % 360;
  const nazwy = ['pn.', 'pn.-wsch.', 'wsch.', 'pd.-wsch.', 'pd.', 'pd.-zach.', 'zach.', 'pn.-zach.'];
  return nazwy[((az + 22.5) ~/ 45) % 8];
}

/// Jaka część długości trasy [b] biegnie w odległości do [promienM] od trasy [a] (0–1).
double wspolnaCzesc(Trasa a, Trasa b, {double promienM = 40}) {
  final pa = a.punkty, pb = b.punkty;
  if (pa.length < 2 || pb.length < 2 || b.dlugosc <= 0) return 0;
  bool blisko(PunktTrasy p) {
    for (var i = 0; i < pa.length - 1; i++) {
      if (odlegloscOdOdcinkaM((p.lon, p.lat), (pa[i].lon, pa[i].lat), (pa[i + 1].lon, pa[i + 1].lat)) <= promienM) {
        return true;
      }
    }
    return false;
  }

  var wspolne = 0.0;
  var poprzedni = blisko(pb.first);
  for (var i = 1; i < pb.length; i++) {
    final teraz = blisko(pb[i]);
    if (teraz && poprzedni) wspolne += pb[i].odStartu - pb[i - 1].odStartu;
    poprzedni = teraz;
  }
  return wspolne / b.dlugosc;
}

/// Miejsca do omijania przy zejściu w pętli: co [krokM] na drodze wejścia, bez [marginesM]
/// przy parkingu i przy szczycie (tam drogi zwykle muszą się pokrywać), najwyżej [maks].
List<Omijanie> omijanieWejscia(
  Trasa wejscie, {
  double krokM = 250,
  double marginesM = 400,
  double promienM = 50,
  double kara = 3000,
  int maks = 40,
}) {
  final dl = wejscie.dlugosc;
  if (dl <= 2 * marginesM) return const [];
  final krok = math.max(krokM, (dl - 2 * marginesM) / maks);
  final wynik = <Omijanie>[];
  var nastepny = marginesM;
  for (final p in wejscie.punkty) {
    if (p.odStartu > dl - marginesM) break;
    if (p.odStartu >= nastepny) {
      wynik.add((lon: p.lon, lat: p.lat, promien: promienM, kara: kara));
      nastepny = p.odStartu + krok;
    }
  }
  return wynik;
}

/// Pętla odpada, gdy zejście pokrywa się z wejściem bardziej niż w tej części.
const maksWspolnejCzesciPetli = 0.5;

/// Pętle z parkingów: dla każdej (różnej) drogi wejścia z [wejscia] zejście ze szczytu do tego
/// samego parkingu tymi samymi ustawieniami BRoutera, ale z omijaniem drogi wejścia
/// ([omijanieWejscia]). Zejście prawie tą samą drogą ([maksWspolnejCzesciPetli]) to nie pętla.
Future<List<TrasaZParkingu>> policzPetle(
  Trasownik trasownik,
  ObiektNaMapie szczyt,
  List<TrasaZParkingu> wejscia, {
  void Function(int zrobione, int wszystkie)? postep,
  bool Function()? przerwij,
}) async {
  // drogi wejścia prawie takie same (np. Najkrócej i Szlakami) liczymy raz
  final rozne = <TrasaZParkingu>[];
  for (final w in wejscia) {
    final podobna = rozne.any(
      (x) => identical(x.parking, w.parking) && wspolnaCzesc(x.wejscie, w.wejscie) > 0.9 && wspolnaCzesc(w.wejscie, x.wejscie) > 0.9,
    );
    if (!podobna) rozne.add(w);
  }
  final wynik = <TrasaZParkingu>[];
  var zrobione = 0;
  for (final w in rozne) {
    if (przerwij?.call() ?? false) return wynik;
    try {
      final p = w.parking;
      final parametry = parametryTrasy(w.tryb, unikajStromych: w.unikajStromych);
      final zejscie = Trasa.zGeojsonBRoutera(
        await trasownik.geojson([(szczyt.lon, szczyt.lat), (p.lon, p.lat)], parametry, omijaj: omijanieWejscia(w.wejscie)),
      );
      if (zejscie.punkty.length >= 2 && wspolnaCzesc(w.wejscie, zejscie) <= maksWspolnejCzesciPetli) {
        final polowa = zejscie.dlugosc / 2;
        final srodek = zejscie.punkty.firstWhere((x) => x.odStartu >= polowa, orElse: () => zejscie.punkty.last);
        wynik.add(
          TrasaZParkingu(
            p,
            w.tryb,
            w.unikajStromych,
            w.wejscie,
            rodzaj: RodzajWycieczki.petla,
            cala: polaczTrasy([w.wejscie, zejscie]),
            punktZejscia: (srodek.lon, srodek.lat),
          ),
        );
      }
    } on BladTrasy {
      // bez pętli z tego wejścia
    } on FormatException {
      // BRouter bez trasy
    }
    postep?.call(++zrobione, rozne.length);
  }
  return wynik;
}

/// Czy to praktycznie ta sama trasa (różne ustawienia BRoutera często dają ten sam ślad).
bool tasamaTrasa(TrasaZParkingu a, TrasaZParkingu b) =>
    identical(a, b) ||
    identical(a.parking, b.parking) &&
        a.rodzaj == b.rodzaj &&
        (a.trasa.dlugosc - b.trasa.dlugosc).abs() < 10 &&
        (a.trasa.podejscia - b.trasa.podejscia).abs() < 1 &&
        (a.trasa.czas - b.trasa.czas).abs() < const Duration(minutes: 1);

/// Trasa z parkingu do wyboru w podglądzie i wersje, w których wypadła najlepiej z tego parkingu.
typedef OpcjaTrasy = ({TrasaZParkingu trasa, List<WariantTrasy> warianty});

/// Trasy z parkingu [p] do wyboru: te same co w wersjach [wybierzWarianty] (z limitem długości
/// najłagodniejszej), a wersje z tą samą trasą razem.
List<OpcjaTrasy> opcjeZParkingu(List<TrasaZParkingu> trasy, ObiektNaMapie p) {
  final wynik = <OpcjaTrasy>[];
  for (final MapEntry(key: wariant, value: lista) in wybierzWarianty(trasy, ile: trasy.length).entries) {
    for (final t in lista) {
      if (!identical(t.parking, p)) continue;
      final jest = wynik.where((o) => tasamaTrasa(o.trasa, t)).firstOrNull;
      jest == null ? wynik.add((trasa: t, warianty: [wariant])) : jest.warianty.add(wariant);
    }
  }
  return wynik;
}

/// Trasy z parkingów na jeden szczyt razem z liczeniem. Wspólne dla listy ([OknoTrasNaSzczyt])
/// i podglądu na mapie, więc przejście między nimi niczego nie liczy od nowa.
class TrasyZParkingow extends ChangeNotifier {
  TrasyZParkingow(this.szczyt, this.parkingi, this._trasownik);

  final ObiektNaMapie szczyt;

  /// Parkingi, z których liczymy.
  final List<ObiektNaMapie> parkingi;
  final Trasownik _trasownik;

  /// Postęp liczenia (zrobione, wszystkie); wszystkie = 0: jeszcze nie wiadomo.
  (int, int) postep = (0, 0);

  /// Z parkingu wraca się do auta, więc domyślnie tam i z powrotem.
  RodzajWycieczki get rodzaj => _rodzaj;
  RodzajWycieczki _rodzaj = RodzajWycieczki.tamIZPowrotem;

  List<TrasaZParkingu>? _wejscia;
  List<TrasaZParkingu>? _tamIZPowrotem;
  List<TrasaZParkingu>? _petle;
  bool _liczyPetle = false;
  bool _koniec = false;

  bool get liczyPetle => _liczyPetle;

  /// Czy z któregoś parkingu da się dojść na szczyt.
  bool get jestWejscie => _wejscia?.isNotEmpty ?? false;

  /// Wycieczki wybranego rodzaju; null = jeszcze liczone.
  List<TrasaZParkingu>? get trasy => switch (_rodzaj) {
        RodzajWycieczki.wJednaStrone => _wejscia,
        RodzajWycieczki.tamIZPowrotem => _tamIZPowrotem,
        RodzajWycieczki.petla => _petle,
      };

  /// Parkingi, z których wyszła trasa wybranego rodzaju.
  List<ObiektNaMapie> get zTrasami => [
        for (final p in parkingi)
          if (trasy?.any((t) => identical(t.parking, p)) ?? false) p,
      ];

  /// Trasy wybranego rodzaju z parkingu [p].
  List<OpcjaTrasy> opcje(ObiektNaMapie p) => opcjeZParkingu(trasy ?? const [], p);

  Future<void> licz() async {
    if (parkingi.isEmpty) return;
    final w = await policzTrasyNaSzczyt(_trasownik, szczyt, parkingi, postep: _postep, przerwij: () => _koniec);
    if (_koniec) return;
    _wejscia = w;
    _tamIZPowrotem = [for (final t in w) t.tamIZPowrotem()];
    notifyListeners();
    if (_rodzaj == RodzajWycieczki.petla) await _liczPetle();
  }

  /// Zmienia rodzaj wycieczki; pętle liczą się dopiero po pierwszym wybraniu.
  void wybierzRodzaj(RodzajWycieczki r) {
    _rodzaj = r;
    notifyListeners();
    if (r == RodzajWycieczki.petla) _liczPetle();
  }

  Future<void> _liczPetle() async {
    final wejscia = _wejscia;
    if (wejscia == null || _petle != null || _liczyPetle) return;
    _liczyPetle = true;
    _postep(0, 0);
    final petle = await policzPetle(_trasownik, szczyt, wejscia, postep: _postep, przerwij: () => _koniec);
    if (_koniec) return;
    _petle = petle;
    _liczyPetle = false;
    notifyListeners();
  }

  void _postep(int zrobione, int wszystkie) {
    if (_koniec) return;
    postep = (zrobione, wszystkie);
    notifyListeners();
  }

  @override
  void dispose() {
    _koniec = true;
    super.dispose();
  }
}
