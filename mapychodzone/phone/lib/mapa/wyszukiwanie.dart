import 'punkty_nazwane.dart';

/// Tekst do porównań: małe litery, bez znaków diakrytycznych i interpunkcji („Ćwilin” → „cwilin”,
/// „Lysá hora” → „lysa hora”, „Kráľova hoľa” → „kralova hola”).
String doSzukania(String s) {
  // polskie, czeskie, słowackie, niemieckie i węgierskie litery
  const z = 'ąćęłńóśźżáäčďéěíĺľňôŕřšťúůýžöüőűß';
  const na = 'acelnoszzaacdeeillnorrstuuyzouous';
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final i = z.indexOf(ch);
    b.write(i >= 0 ? na[i] : ch);
  }
  return b.toString().replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ').replaceAll(RegExp(r' +'), ' ').trim();
}

/// Kolejność rodzajów w wynikach: najpierw szczyty, potem schroniska i przełęcze.
const _kolejnoscRodzajow = ['szczyt', 'schronisko', 'przelecz', 'chatka', 'wieza', 'widok', 'wiata', 'zrodlo', 'parking'];

/// Znaleziony obiekt i region, z którego pochodzi (id z katalogu).
class Znaleziony {
  const Znaleziony(this.obiekt, this.region);
  final ObiektNaMapie obiekt;
  final String region;
}

/// Szuka nazw zawierających wszystkie słowa frazy (bez polskich znaków). Ranking: nazwa zaczyna się
/// od frazy > jakieś słowo nazwy zaczyna się od frazy > fraza w środku; potem rodzaj (szczyty
/// pierwsze), ranga obiektu na mapie i wysokość. Ten sam obiekt z kilku regionów (na styku) raz.
List<Znaleziony> szukaj(String fraza, Map<String, PunktyNazwane> regiony, {int limit = 60}) {
  final f = doSzukania(fraza);
  if (f.isEmpty) return const [];
  final slowa = f.split(' ');
  final trafienia = <(int, Znaleziony)>[];
  final byly = <String>{};
  for (final MapEntry(key: region, value: punkty) in regiony.entries) {
    for (final o in punkty.obiekty) {
      // nazwa polska albo oryginalna (czeska, słowacka…): pasuje ta, która zawiera wszystkie słowa
      final nazwy = [doSzukania(o.nazwa), if (o.oryginalna case final org?) doSzukania(org)];
      final n = nazwy.where((n) => slowa.every(n.contains)).firstOrNull;
      if (n == null) continue;
      // ten sam obiekt w dwóch regionach: nazwa i położenie z dokładnością ok. 100 m
      final klucz = '${o.nazwa}|${(o.lat * 1000).round()}|${(o.lon * 1000).round()}';
      if (!byly.add(klucz)) continue;
      final dopasowanie = n.startsWith(f)
          ? 0
          : (' $n').contains(' ${slowa.first}')
          ? 1
          : 2;
      final rodzaj = _kolejnoscRodzajow.indexOf(o.typ);
      final wynik =
          dopasowanie * 100000 +
          (rodzaj < 0 ? 9 : rodzaj) * 10000 +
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
  _ => 'Miejsce',
};
