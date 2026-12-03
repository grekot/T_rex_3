import 'dart:convert';

/// Pogoda w jednej godzinie w jednym miejscu (z open-meteo, pola `hourly`).
/// Każde pole może być puste: model nie zawsze podaje wszystko (np. widzialność).
class GodzinaPogody {
  const GodzinaPogody({
    required this.czas,
    this.temperatura,
    this.odczuwalna,
    this.opad,
    this.szansaOpadu,
    this.kod,
    this.zachmurzenie,
    this.wiatr,
    this.porywy,
    this.widzialnosc,
    this.dzien,
  });

  /// Czas miejscowy (strefa miejsca, `timezone=auto`), pełna godzina.
  final DateTime czas;

  /// °C, przeliczona przez open-meteo na wysokość punktu (parametr `elevation`).
  final double? temperatura;
  final double? odczuwalna;

  /// Opad w tej godzinie, mm.
  final double? opad;

  /// Prawdopodobieństwo opadu, %.
  final int? szansaOpadu;

  /// Kod pogody WMO (`weather_code`).
  final int? kod;

  /// Zachmurzenie, %.
  final int? zachmurzenie;

  /// Wiatr na 10 m i porywy, km/h.
  final double? wiatr;
  final double? porywy;

  /// Widzialność, metry.
  final double? widzialnosc;

  /// Za dnia (między wschodem a zachodem słońca); null, gdy brak danych.
  final bool? dzien;

  String? get opis => kod == null ? null : opisKoduWmo(kod!, dzien: dzien ?? true);
  bool get burza => kod != null && jestBurza(kod!);
}

/// Prognoza godzinowa dla jednego punktu trasy, z godzinami wschodu i zachodu słońca.
class PrognozaMiejsca {
  PrognozaMiejsca({
    required this.lat,
    required this.lon,
    required this.wysokosc,
    required List<GodzinaPogody> godziny,
    required this.slonce,
  }) : godziny = List.unmodifiable(godziny),
       _wgCzasu = {for (final g in godziny) g.czas: g};

  /// Współrzędne i wysokość siatki modelu, do której open-meteo przypisało punkt.
  final double lat;
  final double lon;

  /// Wysokość, dla której liczono temperaturę (nasza z trasy albo model terenu open-meteo).
  final double? wysokosc;

  final List<GodzinaPogody> godziny;

  /// Wschód i zachód słońca dla kolejnych dni (klucz: północ danego dnia, czas miejscowy).
  final Map<DateTime, ({DateTime wschod, DateTime zachod})> slonce;

  final Map<DateTime, GodzinaPogody> _wgCzasu;

  /// Pogoda o najbliższej pełnej godzinie (8:29 → 8:00, 8:30 → 9:00); null poza prognozą.
  GodzinaPogody? oGodzinie(DateTime czas) => _wgCzasu[pelnaGodzina(czas)];

  /// Godziny prognozy od [od] do [do_] włącznie (zaokrąglone w dół i w górę do pełnych godzin).
  Iterable<GodzinaPogody> wOknie(DateTime od, DateTime do_) {
    final a = DateTime(od.year, od.month, od.day, od.hour);
    final b = do_.minute == 0 ? do_ : DateTime(do_.year, do_.month, do_.day, do_.hour + 1);
    return godziny.where((g) => !g.czas.isBefore(a) && !g.czas.isAfter(b));
  }

  /// Wschód i zachód słońca w dniu, w którym przypada [czas].
  ({DateTime wschod, DateTime zachod})? slonceW(DateTime czas) => slonce[DateTime(czas.year, czas.month, czas.day)];
}

/// Najbliższa pełna godzina.
DateTime pelnaGodzina(DateTime t) {
  final dol = DateTime(t.year, t.month, t.day, t.hour);
  return t.minute >= 30 ? DateTime(t.year, t.month, t.day, t.hour + 1) : dol;
}

/// Odpowiedź open-meteo `/v1/forecast`: dla jednego punktu obiekt, dla kilku tablica obiektów
/// (w kolejności podanych współrzędnych).
List<PrognozaMiejsca> prognozyZOpenMeteo(String tekst) {
  final json = jsonDecode(tekst);
  final lista = json is List ? json : [json];
  return [for (final m in lista) _prognozaMiejsca((m as Map).cast<String, dynamic>())];
}

PrognozaMiejsca _prognozaMiejsca(Map<String, dynamic> m) {
  if (m['error'] == true) throw FormatException('open-meteo: ${m['reason']}');
  final h = (m['hourly'] as Map? ?? const {}).cast<String, dynamic>();
  final czasy = (h['time'] as List? ?? const []).cast<String>();
  List? kol(String nazwa) => h[nazwa] as List?;
  double? liczba(List? l, int i) => l == null || i >= l.length ? null : (l[i] as num?)?.toDouble();
  int? calkowita(List? l, int i) => liczba(l, i)?.round();

  final temp = kol('temperature_2m'), odcz = kol('apparent_temperature'), opad = kol('precipitation');
  final szansa = kol('precipitation_probability'), kod = kol('weather_code'), chmury = kol('cloud_cover');
  final wiatr = kol('wind_speed_10m'), porywy = kol('wind_gusts_10m'), widz = kol('visibility');
  final dzien = kol('is_day');

  final godziny = <GodzinaPogody>[
    for (var i = 0; i < czasy.length; i++)
      GodzinaPogody(
        czas: DateTime.parse(czasy[i]),
        temperatura: liczba(temp, i),
        odczuwalna: liczba(odcz, i),
        opad: liczba(opad, i),
        szansaOpadu: calkowita(szansa, i),
        kod: calkowita(kod, i),
        zachmurzenie: calkowita(chmury, i),
        wiatr: liczba(wiatr, i),
        porywy: liczba(porywy, i),
        widzialnosc: liczba(widz, i),
        dzien: switch (calkowita(dzien, i)) {
          null => null,
          final d => d == 1,
        },
      ),
  ];

  final d = (m['daily'] as Map? ?? const {}).cast<String, dynamic>();
  final dni = (d['time'] as List? ?? const []).cast<String>();
  final wschody = d['sunrise'] as List? ?? const [], zachody = d['sunset'] as List? ?? const [];
  final slonce = <DateTime, ({DateTime wschod, DateTime zachod})>{
    for (var i = 0; i < dni.length && i < wschody.length && i < zachody.length; i++)
      if (wschody[i] is String && zachody[i] is String)
        DateTime.parse(dni[i]): (
          wschod: DateTime.parse(wschody[i] as String),
          zachod: DateTime.parse(zachody[i] as String),
        ),
  };

  return PrognozaMiejsca(
    lat: (m['latitude'] as num?)?.toDouble() ?? 0,
    lon: (m['longitude'] as num?)?.toDouble() ?? 0,
    wysokosc: (m['elevation'] as num?)?.toDouble(),
    godziny: godziny,
    slonce: slonce,
  );
}

/// Burza (WMO 95, 96, 99: burza, burza z gradem).
bool jestBurza(int kod) => kod >= 95;

/// Polski opis kodu pogody WMO, jak w Planie Podróży, ale dokładniej (natężenie, grad, marznące opady).
/// [dzien] false zmienia „słonecznie” na „bezchmurnie”.
String opisKoduWmo(int kod, {bool dzien = true}) => switch (kod) {
  0 => dzien ? 'słonecznie' : 'bezchmurnie',
  1 => dzien ? 'przeważnie słonecznie' : 'przeważnie bezchmurnie',
  2 => 'częściowe zachmurzenie',
  3 => 'pochmurno',
  45 => 'mgła',
  48 => 'mgła, szadź',
  51 || 53 => 'mżawka',
  55 => 'gęsta mżawka',
  56 || 57 => 'marznąca mżawka',
  61 => 'słaby deszcz',
  63 => 'deszcz',
  65 => 'ulewny deszcz',
  66 || 67 => 'marznący deszcz',
  71 => 'słaby śnieg',
  73 => 'śnieg',
  75 => 'intensywny śnieg',
  77 => 'ziarna śniegu',
  80 => 'przelotny deszcz',
  81 => 'przelotne opady deszczu',
  82 => 'gwałtowne ulewy',
  85 => 'przelotny śnieg',
  86 => 'intensywny przelotny śnieg',
  95 => 'burza',
  96 || 99 => 'burza z gradem',
  // inne kody z tabeli WMO, których open-meteo nie używa: przedziały jak w Planie Podróży
  < 45 => 'pochmurno',
  < 50 => 'mgła',
  < 60 => 'mżawka',
  < 70 => 'deszcz',
  < 80 => 'śnieg',
  < 85 => 'przelotne opady',
  < 95 => 'przelotny śnieg',
  _ => 'burza',
};
