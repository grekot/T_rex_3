import 'dart:typed_data';

import 'punkty_nazwane.dart';

/// Litery z ogonkami i akcentami → litery bez nich: polskie, czeskie, słowackie, niemieckie,
/// węgierskie, a dla indeksu Europy też słoweńskie, chorwackie, francuskie, włoskie, hiszpańskie
/// i skandynawskie, rumuńskie („Brașov”) i islandzkie.
/// Tablica: znak (małe litery, do U+024F) → litera a–z albo cyfra, 0 dla pozostałych (odstęp).
/// Tablica, a nie mapa: [doSzukania] liczy się dla setek tysięcy nazw przy wczytaniu indeksu Europy.
final Uint8List _naLitere = () {
  const z = 'ąćęłńóśźżáäčďéěíĺľňôŕřšťúůýžöüőűßđàâãåæèêëìîïñòõøùûÿçœăşșţțðþ';
  const na = 'acelnoszzaacdeeillnorrstuuyzouousdaaaaaeeeiiinooouuycoassttdt';
  assert(z.length == na.length);
  final t = Uint8List(0x250);
  for (var c = 0x30; c <= 0x39; c++) {
    t[c] = c;
  }
  for (var c = 0x61; c <= 0x7a; c++) {
    t[c] = c;
  }
  for (var i = 0; i < z.length; i++) {
    t[z.codeUnitAt(i)] = na.codeUnitAt(i);
  }
  return t;
}();

/// Tekst do porównań: małe litery, bez znaków diakrytycznych i interpunkcji („Ćwilin” → „cwilin”,
/// „Lysá hora” → „lysa hora”, „Kráľova hoľa” → „kralova hola”, „Slemenova špica” → „slemenova spica”).
String doSzukania(String s) {
  final m = s.toLowerCase();
  final b = Uint8List(m.length); // każdy znak daje najwyżej jeden bajt
  var n = 0;
  var spacja = true; // na początku i po spacji nie dokładamy następnej
  for (var i = 0; i < m.length; i++) {
    final c = m.codeUnitAt(i);
    final k = c < 0x250 ? _naLitere[c] : 0;
    if (k != 0) {
      b[n++] = k;
      spacja = false;
    } else if (!spacja) {
      b[n++] = 0x20;
      spacja = true;
    }
  }
  if (n > 0 && b[n - 1] == 0x20) n--;
  return String.fromCharCodes(b, 0, n);
}

/// Klucz indeksu punktów Europy w mapie regionów dla [szukaj] (szukany na końcu i od 3 liter).
const regionEuropa = '_europa';

/// Klucz moich miejsc w mapie regionów dla [szukaj] (szukane pierwsze i wyżej w wynikach).
const regionMoje = '_moje';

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
    if (regiony[regionMoje] case final e?) MapEntry(regionMoje, e),
    for (final e in regiony.entries)
      if (e.key != regionEuropa && e.key != regionMoje) e,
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
      // moje miejsca (kilka czy kilkanaście) zawsze przed resztą: „Turbacz parking” przed szczytem „Turbacz”
      final wynik = region == regionMoje
          ? dopasowanie
          : dopasowanie * 1000000 +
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
  'moje' => 'Moje miejsce',
  _ => 'Miejsce',
};
