import 'punkty_nazwane.dart';

/// Litery z ogonkami i akcentami → litery bez nich: polskie, czeskie, słowackie, niemieckie,
/// węgierskie, a dla indeksu Europy też słoweńskie, chorwackie, francuskie, włoskie, hiszpańskie
/// i skandynawskie, rumuńskie („Brașov”) i islandzkie.
final Map<int, int> _bezZnakow = () {
  const z = 'ąćęłńóśźżáäčďéěíĺľňôŕřšťúůýžöüőűßđàâãåæèêëìîïñòõøùûÿçœăşșţțðþ';
  const na = 'acelnoszzaacdeeillnorrstuuyzouousdaaaaaeeeiiinooouuycoassttdt';
  assert(z.length == na.length);
  return {for (var i = 0; i < z.length; i++) z.codeUnitAt(i): na.codeUnitAt(i)};
}();

/// Tekst do porównań: małe litery, bez znaków diakrytycznych i interpunkcji („Ćwilin” → „cwilin”,
/// „Lysá hora” → „lysa hora”, „Kráľova hoľa” → „kralova hola”, „Slemenova špica” → „slemenova spica”).
String doSzukania(String s) {
  final b = StringBuffer();
  var spacja = true; // na początku i po spacji nie dokładamy następnej
  for (final c in s.toLowerCase().codeUnits) {
    final k = _bezZnakow[c] ?? c;
    final litera = (k >= 0x61 && k <= 0x7a) || (k >= 0x30 && k <= 0x39);
    if (litera) {
      b.writeCharCode(k);
      spacja = false;
    } else if (!spacja) {
      b.writeCharCode(0x20);
      spacja = true;
    }
  }
  final w = b.toString();
  return w.endsWith(' ') ? w.substring(0, w.length - 1) : w;
}

/// Klucz indeksu punktów Europy w mapie regionów dla [szukaj] (szukany na końcu i od 3 liter).
const regionEuropa = '_europa';

/// Kolejność rodzajów w wynikach: miasta, szczyty, schroniska i przełęcze, potem wsie
/// („Zakopane” to miasto, a nie „Zakopane Hostel”; „Rysy” to szczyt, nie wieś o tej nazwie).
const _kolejnoscRodzajow = [
  'miasto',
  'miasteczko',
  'szczyt',
  'schronisko',
  'przelecz',
  'wies',
  'chatka',
  'wieza',
  'przysiolek',
  'widok',
  'wiata',
  'zrodlo',
  'parking',
];

/// Powiększenie mapy po wybraniu wyniku: miasto widać w całości, szczyt z bliska.
double zoomWyniku(String typ) => switch (typ) {
  'miasto' => 12,
  'miasteczko' => 13,
  'wies' || 'przysiolek' => 14,
  _ => 14.5,
};

/// Znaleziony obiekt i region, z którego pochodzi (id z katalogu).
class Znaleziony {
  const Znaleziony(this.obiekt, this.region);
  final ObiektNaMapie obiekt;
  final String region;
}

/// Szuka nazw zawierających wszystkie słowa frazy (bez polskich znaków). Ranking: cała nazwa
/// > nazwa zaczyna się od frazy > jakieś słowo nazwy zaczyna się od frazy > fraza w środku; potem
/// rodzaj ([_kolejnoscRodzajow]: miasta, szczyty…), ranga (u miejscowości liczba mieszkańców) i wysokość. Ten sam obiekt z kilku regionów (na styku) raz.
List<Znaleziony> szukaj(String fraza, Map<String, PunktyNazwane> regiony, {int limit = 60}) {
  final f = doSzukania(fraza);
  if (f.isEmpty) return const [];
  final slowa = f.split(' ');
  final trafienia = <(int, Znaleziony)>[];
  final byly = <String>{};
  // Europa (setki tysięcy nazw) na końcu: obiekt z regionu ma pierwszeństwo przy powtórzeniach,
  // a przy jednej czy dwóch literach pasowałaby prawie cała
  final kolejnosc = [
    for (final e in regiony.entries)
      if (e.key != regionEuropa) e,
    if (regiony[regionEuropa] case final e? when f.length >= 3) MapEntry(regionEuropa, e),
  ];
  for (final MapEntry(key: region, value: punkty) in kolejnosc) {
    final nazwy = punkty.nazwyDoSzukania;
    for (final i in punkty.zawierajace(slowa.first)) {
      final o = punkty.obiekty[i];
      // nazwa polska albo oryginalna (czeska, słowacka…): pasuje ta, która zawiera wszystkie słowa
      final (pl, org) = nazwy[i];
      final n = slowa.every(pl.contains) ? pl : (org != null && slowa.every(org.contains) ? org : null);
      if (n == null) continue;
      // ten sam obiekt w dwóch regionach: nazwa i położenie z dokładnością ok. 100 m
      final klucz = '${o.nazwa}|${(o.lat * 1000).round()}|${(o.lon * 1000).round()}';
      if (!byly.add(klucz)) continue;
      final dopasowanie = n == f
          ? 0 // cała nazwa („Zakopane” przed „Zakopane Hostel”)
          : n.startsWith(f)
          ? 1
          : (' $n').contains(' ${slowa.first}')
          ? 2
          : 3;
      final rodzaj = _kolejnoscRodzajow.indexOf(o.typ);
      final wynik =
          dopasowanie * 1000000 +
          (rodzaj < 0 ? _kolejnoscRodzajow.length : rodzaj) * 10000 +
          (o.ranga ?? 9) * 1000 +
          (2999 - (o.wysokosc ?? 0)).clamp(0, 999);
      trafienia.add((wynik, Znaleziony(o, region)));
    }
  }
  trafienia.sort((a, b) {
    final r = a.$1.compareTo(b.$1);
    return r != 0 ? r : a.$2.obiekt.nazwa.compareTo(b.$2.obiekt.nazwa);
  });
  return [for (final t in trafienia.take(limit)) t.$2];
}

/// „Szczyt”, „Schronisko”, … do podpisu w wynikach.
String nazwaRodzaju(String typ) => switch (typ) {
  'szczyt' => 'Szczyt',
  'schronisko' => 'Schronisko',
  'przelecz' => 'Przełęcz',
  'chatka' => 'Chatka',
  'wieza' => 'Wieża widokowa',
  'widok' => 'Punkt widokowy',
  'wiata' => 'Wiata',
  'zrodlo' => 'Źródło',
  'parking' => 'Parking',
  'miasto' || 'miasteczko' => 'Miasto',
  'wies' => 'Wieś',
  'przysiolek' => 'Przysiółek',
  _ => 'Miejsce',
};
