import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../trasa/trasa.dart';
import 'punkty_nazwane.dart';
import 'wyszukiwanie.dart' show doSzukania;

/// Artykuł z Wikipedii o miejscu (wstęp artykułu).
class ArtykulWiki {
  const ArtykulWiki({required this.jezyk, required this.tytul, required this.opis, this.wikidata});

  /// pl, sk albo cs
  final String jezyk;
  final String tytul;
  final String opis;

  /// Identyfikator w Wikidata („Q7853729”): stamtąd kategoria zdjęć na Commons.
  final String? wikidata;

  /// Artykuł w przeglądarce (w telefonie także w aplikacji Wikipedii, jeśli jest).
  Uri get adres => Uri.https('$jezyk.wikipedia.org', '/wiki/${tytul.replaceAll(' ', '_')}');
}

/// Zdjęcia miejsca na stronie Wikimedia Commons: kategoria (np. „Turbacz”), a bez niej
/// wyszukiwanie zdjęć (np. po tytule artykułu).
Uri adresCommons({String? kategoria, required String szukaj}) => kategoria != null
    ? Uri.https('commons.wikimedia.org', '/wiki/Category:${kategoria.replaceAll(' ', '_')}')
    : Uri.https('commons.wikimedia.org', '/w/index.php', {
        'title': 'Special:MediaSearch',
        'type': 'image',
        'search': szukaj,
      });

/// Rodzaje miejsc z kartą (opis z Wikipedii, zdjęcia): szczyt, schronisko, chatka, przełęcz,
/// wieża widokowa; parking ma kartę bez Wikipedii (opłata i miejsca z OSM, dojazd).
const typyKarty = {'szczyt', 'schronisko', 'chatka', 'przelecz', 'wieza', 'parking'};

/// Jak szukać artykułu i zdjęć dla danego rodzaju miejsca.
class UstawieniaTypu {
  const UstawieniaTypu({required this.artykulTytulM, required this.artykulWPoblizuM, required this.zdjeciaM});

  /// Artykuł znaleziony po nazwie musi mieć współrzędne najwyżej tyle od miejsca.
  final double artykulTytulM;

  /// Promień wyszukiwania artykułu w pobliżu (geosearch).
  final int artykulWPoblizuM;

  /// Promień wyszukiwania zdjęć na Commons.
  final int zdjeciaM;
}

/// Szczyt widać z daleka, a jego artykuł bywa o całym masywie, więc promienie największe.
/// Przełęcz, schronisko i wieża to punkt, a tuż obok stoją szczyty z własnymi artykułami i zdjęciami.
UstawieniaTypu ustawieniaTypu(String typ) => switch (typ) {
  'szczyt' => const UstawieniaTypu(artykulTytulM: 3000, artykulWPoblizuM: 1500, zdjeciaM: 800),
  'przelecz' => const UstawieniaTypu(artykulTytulM: 1000, artykulWPoblizuM: 500, zdjeciaM: 300),
  'schronisko' || 'chatka' => const UstawieniaTypu(artykulTytulM: 1000, artykulWPoblizuM: 400, zdjeciaM: 200),
  _ => const UstawieniaTypu(artykulTytulM: 1000, artykulWPoblizuM: 400, zdjeciaM: 250),
};

/// Słowa, po których na początku artykułu (pl, sk, cs, en) widać, o czym jest.
const _slowaRodzajow = {
  'szczyt': [
    'szczyt', 'wierzchołek', 'góra ', 'masyw', 'wzniesienie', 'vrch', 'štít', 'hora ', 'kopec', //
    'mountain', 'peak', 'summit', 'hill',
  ],
  'przelecz': ['przełęcz', 'siodło', 'sedlo', 'priesmyk', 'průsmyk', 'mountain pass', ' pass ', 'saddle'],
  'schronisko': [
    'schronisko',
    'chatka',
    'bacówka',
    'chata',
    'útulň',
    'chalupa',
    'bouda',
    'mountain hut',
    'refuge',
    ' hut ',
  ],
  'wieza': ['wieża', 'rozhľadň', 'rozhledn', 'veža', 'věž', 'tower'],
  'wies': ['wieś', 'osada', 'miejscowość', 'przysiółek', 'dzielnica', 'obec', 'village', 'hamlet'],
};

/// Czy artykuł (jego wstęp [opis]) pasuje do rodzaju miejsca [typ]. Liczy się rodzaj, którego
/// słowo pada na początku najwcześniej („Krowiarki – przełęcz…, oddziela masyw…” to przełęcz):
/// pasuje, gdy to rodzaj [typ]. Bez słów żadnego rodzaju pasuje, ze słowami tylko o wsi nie
/// (słowo o wsi nie przesądza: „Markowe Szczawiny – miejscowość typu schronisko” to schronisko).
/// Odrzuca np. przy przełęczy artykuł o szczycie obok („Mała Prehyba (1155 m) – szczyt…”).
bool pasujeDoTypu(String opis, String typ) {
  final poczatek = ' ${opis.length > 250 ? opis.substring(0, 250) : opis} '.toLowerCase();
  final rodzaj = typ == 'chatka' ? 'schronisko' : typ;
  int pozycja(String r) =>
      _slowaRodzajow[r]!.map(poczatek.indexOf).where((i) => i >= 0).fold(1 << 30, (a, b) => a < b ? a : b);
  final wlasny = _slowaRodzajow.containsKey(rodzaj) ? pozycja(rodzaj) : 1 << 30;
  final obcy = _slowaRodzajow.keys
      .where((r) => r != rodzaj && r != 'wies')
      .map(pozycja)
      .fold(1 << 30, (a, b) => a < b ? a : b);
  if (wlasny < obcy) return true;
  return wlasny == obcy && pozycja('wies') == 1 << 30; // żadnych słów
}

/// Miejsce z kartą najbliżej dotknięcia ([lat], [lon]), do [promienM]. Szczyt ma pierwszeństwo:
/// inne miejsce wygrywa z nim tylko, gdy jest wyraźnie bliżej palca (o więcej niż 1/3 promienia),
/// bo znaczki szczytu i schroniska obok siebie się nakładają. Przy [zoom] pomija rodzaje, których
/// znaczków jeszcze nie widać (`narzedzia/styl.mjs`: przełęcze od z13, wieże od z11…).
ObiektNaMapie? miejsceDoKarty(
  Iterable<ObiektNaMapie> obiekty,
  double lat,
  double lon, {
  required double promienM,
  double? zoom,
}) {
  ObiektNaMapie? wynik;
  var najlepiej = double.infinity;
  for (final o in obiekty) {
    if (!typyKarty.contains(o.typ)) continue;
    if (zoom != null && zoom < widacOd(o)) continue;
    final d = odlegloscM(lat, lon, o.lat, o.lon);
    if (d > promienM) continue;
    final ocena = d + (o.typ == 'szczyt' ? 0 : promienM / 3);
    if (ocena < najlepiej) (wynik, najlepiej) = (o, ocena);
  }
  return wynik;
}

/// Od którego zoomu widać znaczek (warstwy `punkty_*` w `narzedzia/styl.mjs`): parking przy
/// początku szlaku (ranga 3) od z12, inne od z14.
double widacOd(ObiektNaMapie o) => switch (o.typ) {
  'przelecz' => 13,
  'wieza' => 11,
  'chatka' => 10,
  'schronisko' => 9,
  'parking' => o.ranga == 3 ? 12 : 14,
  _ => 0,
};

/// Co OSM wie o parkingu: opłata, liczba miejsc, nawierzchnia, godziny, czas postoju.
class InfoParkingu {
  const InfoParkingu({
    this.platny,
    this.oplata,
    this.miejsca,
    this.nawierzchnia,
    this.godziny,
    this.postoj,
    this.zarzadca,
  });

  /// Z tagów OSM parkingu (fee, charge, capacity, surface, opening_hours, maxstay, operator).
  factory InfoParkingu.zTagow(Map<String, Object?> t) {
    String? tag(String k) {
      final v = t[k]?.toString().trim();
      return v == null || v.isEmpty ? null : v;
    }

    final fee = tag('fee');
    return InfoParkingu(
      platny: switch (fee) {
        'yes' => true,
        'no' => false,
        null => null,
        _ => true, // bywają godziny płatnego postoju („Mo-Fr 08:00-18:00”)
      },
      oplata: tag('charge') ?? (fee == 'yes' || fee == 'no' ? null : fee),
      miejsca: int.tryParse(tag('capacity') ?? ''),
      nawierzchnia: switch (tag('surface')) {
        null => null,
        'asphalt' || 'paved' || 'concrete' => 'utwardzona (asfalt, beton)',
        'paving_stones' || 'sett' || 'concrete:plates' => 'kostka, płyty',
        'gravel' || 'fine_gravel' || 'compacted' || 'pebblestone' => 'szuter',
        'grass' || 'grass_paver' => 'trawa',
        'dirt' || 'ground' || 'earth' || 'unpaved' || 'mud' => 'gruntowa',
        final s => s,
      },
      godziny: tag('opening_hours'),
      postoj: tag('maxstay'),
      zarzadca: tag('operator'),
    );
  }

  /// true płatny, false bezpłatny, null nie wiadomo.
  final bool? platny;

  /// Cena („10 PLN/day”) albo godziny płatnego postoju, jak w OSM.
  final String? oplata;
  final int? miejsca;
  final String? nawierzchnia;
  final String? godziny;

  /// Najdłuższy postój (maxstay), jak w OSM.
  final String? postoj;
  final String? zarzadca;

  /// „Płatny: 10 PLN/day”, „Bezpłatny”, „Opłata: brak informacji”
  String get opisOplaty => switch (platny) {
    true => oplata == null ? 'Płatny' : 'Płatny: $oplata',
    false => 'Bezpłatny',
    null => 'Opłata: brak informacji',
  };

  /// „30 miejsc”
  String? get opisMiejsc {
    final m = miejsca;
    if (m == null) return null;
    final slowo = m == 1
        ? 'miejsce'
        : (m % 10 >= 2 && m % 10 <= 4 && (m % 100 < 12 || m % 100 > 14))
        ? 'miejsca'
        : 'miejsc';
    return '$m $slowo';
  }
}

/// Tagi parkingu najbliższego miejscu [lat], [lon] z odpowiedzi Overpass.
Map<String, Object?>? tagiParkinguZOverpass(Map<String, dynamic> j, double lat, double lon) {
  Map<String, Object?>? wynik;
  var najblizej = double.infinity;
  for (final e in (j['elements'] as List? ?? const []).cast<Map<String, dynamic>>()) {
    final tagi = (e['tags'] as Map?)?.cast<String, Object?>();
    final wsp = e['center'] as Map? ?? e;
    final la = (wsp['lat'] as num?)?.toDouble(), lo = (wsp['lon'] as num?)?.toDouble();
    if (tagi == null || la == null || lo == null) continue;
    final d = odlegloscM(lat, lon, la, lo);
    if (d < najblizej) (wynik, najblizej) = (tagi, d);
  }
  return wynik;
}

/// Co OSM wie o schronisku: strona, telefony, noclegi, jedzenie, godziny otwarcia.
class InfoSchroniska {
  const InfoSchroniska({
    this.www,
    this.telefony = const [],
    this.miejsca,
    this.jedzenie,
    this.godziny,
    this.rezerwacja,
  });

  /// Z tagów OSM schroniska (website, phone, beds, food…), null, gdy nie ma żadnego z nich.
  static InfoSchroniska? zTagow(Map<String, Object?> t) {
    String? tag(List<String> klucze) {
      for (final k in klucze) {
        final v = t[k]?.toString().trim();
        if (v != null && v.isNotEmpty) return v;
      }
      return null;
    }

    var www = tag(['website', 'contact:website', 'url']);
    if (www != null && !www.contains('://')) www = 'https://$www';
    final telefony = <String>[
      for (final k in ['phone', 'contact:phone', 'mobile', 'contact:mobile'])
        for (final n in (t[k]?.toString() ?? '').split(RegExp('[;,]')))
          if (n.trim().isNotEmpty) n.trim(),
    ];
    final widziane = <String>{};
    telefony.retainWhere((n) => widziane.add(n.replaceAll(RegExp(r'[^\d+]'), '')));
    final info = InfoSchroniska(
      www: www == null ? null : Uri.tryParse(www),
      telefony: telefony,
      miejsca: int.tryParse(tag(['beds', 'capacity:beds', 'capacity']) ?? ''),
      jedzenie: switch (tag(['food', 'catering', 'restaurant'])) {
        null => null,
        'yes' => 'tak',
        'no' => 'nie',
        final v => v, // bywają godziny wydawania („Mo-Su 08:00-20:00”)
      },
      godziny: tag(['opening_hours']),
      rezerwacja: switch (tag(['reservation'])) {
        'required' => 'konieczna',
        'yes' || 'recommended' => 'zalecana',
        _ => null,
      },
    );
    return info.pusta ? null : info;
  }

  final Uri? www;

  /// Numery jak w OSM („+48 18 207 05 20”), bez powtórzeń.
  final List<String> telefony;

  /// Miejsca noclegowe (beds).
  final int? miejsca;

  /// „tak”, „nie” albo godziny wydawania posiłków.
  final String? jedzenie;
  final String? godziny;

  /// „konieczna” albo „zalecana”.
  final String? rezerwacja;

  /// „Noclegi: 45 miejsc, rezerwacja zalecana”
  String get noclegi {
    final m = miejsca;
    final slowo = m == null
        ? null
        : m == 1
        ? 'miejsce'
        : (m % 10 >= 2 && m % 10 <= 4 && (m % 100 < 12 || m % 100 > 14))
        ? 'miejsca'
        : 'miejsc';
    return 'Noclegi: ${[if (m != null) '$m $slowo', if (rezerwacja case final r?) 'rezerwacja $r'].join(', ')}';
  }

  bool get pusta =>
      www == null && telefony.isEmpty && miejsca == null && jedzenie == null && godziny == null && rezerwacja == null;
}

/// Tagi schroniska [o] z odpowiedzi Overpass: o tej samej nazwie, a bez niej najbliższe.
Map<String, Object?>? tagiSchroniskaZOverpass(Map<String, dynamic> j, ObiektNaMapie o) {
  final szukane = {doSzukania(o.nazwa), if (o.oryginalna case final n?) doSzukania(n)};
  Map<String, Object?>? wynik;
  var najlepiej = double.infinity;
  for (final e in (j['elements'] as List? ?? const []).cast<Map<String, dynamic>>()) {
    final tagi = (e['tags'] as Map?)?.cast<String, Object?>();
    final wsp = e['center'] as Map? ?? e;
    final lat = (wsp['lat'] as num?)?.toDouble(), lon = (wsp['lon'] as num?)?.toDouble();
    if (tagi == null || lat == null || lon == null) continue;
    final nazwy = [tagi['name'], tagi['name:pl']].whereType<String>().map(doSzukania);
    // ta sama nazwa wygrywa z każdym obiektem bez niej
    final ocena = odlegloscM(o.lat, o.lon, lat, lon) + (nazwy.any(szukane.contains) ? 0 : 1e6);
    if (ocena < najlepiej) (wynik, najlepiej) = (tagi, ocena);
  }
  return wynik;
}

/// Zdjęcie z Wikimedia Commons zrobione w pobliżu miejsca (licencje CC: autor i licencja
/// muszą być widoczne przy zdjęciu).
class ZdjecieMiejsca {
  const ZdjecieMiejsca({
    required this.miniatura,
    required this.duze,
    required this.tytul,
    this.autor,
    this.licencja,
    this.data,
    this.opis,
  });

  /// Adres obrazka ok. 330 px (pasek zdjęć).
  final String miniatura;

  /// Adres obrazka ok. 1280 px (pełny ekran).
  final String duze;

  /// Nazwa pliku bez „File:” i rozszerzenia.
  final String tytul;
  final String? autor;
  final String? licencja;

  /// „2016-04-10”
  final String? data;
  final String? opis;

  /// „Jolanta Dyr · CC BY-SA 3.0 · 2016-04-10 · Wikimedia Commons”
  String get podpis => [autor, licencja, data, 'Wikimedia Commons'].whereType<String>().join(' · ');
}

/// Informacje o szczycie (albo innym miejscu) z sieci: Wikipedia i Wikimedia Commons.
/// Oba serwisy są darmowe, bez klucza i pozwalają na zapytania z przeglądarki (CORS).
class OMiejscu {
  OMiejscu({http.Client? klient}) : _klient = klient ?? http.Client();

  final http.Client _klient;
  final _artykuly = <String, Future<ArtykulWiki?>>{};
  final _zdjecia = <String, Future<List<ZdjecieMiejsca>>>{};
  final _kategorie = <String, Future<String?>>{};
  final _schroniska = <String, Future<InfoSchroniska?>>{};
  final _parkingi = <String, Future<InfoParkingu>>{};
  final _wlasnosci = <String, Future<Map<String, List<String>>>>{};

  /// Wikimedia wymaga przedstawienia się programów (przeglądarka sama wysyła swój nagłówek
  /// i nie pozwala go zmienić, a dodatkowy nagłówek wymusiłby zapytanie wstępne CORS).
  Map<String, String> get _naglowki =>
      kIsWeb ? const {} : const {'User-Agent': 'MapyChodzone/1.0 (prywatna aplikacja turystyczna)'};

  /// Wynik zapamiętany do końca sesji; nieudany zapominany (np. po odzyskaniu sieci spróbuje znowu).
  static Future<T> _zapamietaj<T>(Map<String, Future<T>> pamiec, String klucz, Future<T> Function() pobierz) {
    if (pamiec[klucz] case final f?) return f;
    final f = pamiec[klucz] = pobierz();
    f.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(pamiec[klucz], f)) pamiec.remove(klucz);
      },
    );
    return f;
  }

  Future<Map<String, dynamic>> _pobierz(Uri adres) async {
    final o = await _klient.get(adres, headers: _naglowki).timeout(const Duration(seconds: 15));
    if (o.statusCode != 200) throw Exception('HTTP ${o.statusCode}');
    final j = jsonDecode(utf8.decode(o.bodyBytes)) as Map<String, dynamic>;
    if (j['error'] case final Map<String, dynamic> e) throw Exception('${e['code']}');
    return j;
  }

  /// Artykuł o obiekcie: najpierw polska Wikipedia, potem słowacka i czeska (nazwą oryginalną),
  /// na końcu angielska (szczyty poza naszymi regionami: Słowenia, Alpy).
  /// Tylko artykuł, którego tytuł to nazwa obiektu (np. „Turbacz”, „Jaworzyna (Obidowska)”) –
  /// najbliższy artykuł bywa o schronisku albo wsi.
  ///
  /// Najpierw artykuł o tytule równym nazwie (jeśli jego współrzędne są blisko): jedno szybkie
  /// zapytanie. Wyszukiwanie w pobliżu (bywa przeciążone: „cirrussearch-too-busy”) dopiero potem,
  /// np. dla „Jaworzyna (Obidowska)”, gdzie sama nazwa prowadzi do strony ujednoznaczniającej.
  Future<ArtykulWiki?> artykul(ObiektNaMapie o) => _zapamietaj(_artykuly, '${o.lon},${o.lat}', () async {
    final nazwy = [o.nazwa, ?o.oryginalna];
    final u = ustawieniaTypu(o.typ);
    Object? blad;
    for (final jezyk in const ['pl', 'sk', 'cs', 'en']) {
      final wspolne = {
        'action': 'query',
        'format': 'json',
        'formatversion': '2',
        'origin': '*',
        'prop': 'extracts|coordinates|pageprops',
        'ppprop': 'wikibase_item',
        'exintro': '1',
        'explaintext': '1',
        'exlimit': '20',
      };
      try {
        final j = await _pobierz(
          Uri.https('$jezyk.wikipedia.org', '/w/api.php', {...wspolne, 'titles': nazwy.join('|'), 'redirects': '1'}),
        );
        if (wybierzArtykul(
              j,
              nazwy,
              o.lat,
              o.lon,
              jezyk: jezyk,
              typ: o.typ,
              maksM: u.artykulTytulM,
              poPrzekierowaniu: true,
            )
            case final a?) {
          return a;
        }
      } on Exception catch (e) {
        blad = e;
      }
      try {
        final j = await _pobierz(
          Uri.https('$jezyk.wikipedia.org', '/w/api.php', {
            ...wspolne,
            'generator': 'geosearch',
            'ggscoord': '${o.lat}|${o.lon}',
            'ggsradius': '${u.artykulWPoblizuM}',
            'ggslimit': '20',
          }),
        );
        if (wybierzArtykul(j, nazwy, o.lat, o.lon, jezyk: jezyk, typ: o.typ, maksM: u.artykulWPoblizuM.toDouble())
            case final a?) {
          return a;
        }
      } on Exception catch (e) {
        blad = e;
      }
    }
    if (blad != null) throw blad;
    return null;
  });

  /// Kategoria zdjęć miejsca na Commons (np. „Turbacz”), przez artykuł w Wikipedii i Wikidata.
  Future<String?> kategoria(ObiektNaMapie o) => _zapamietaj(_kategorie, '${o.lon},${o.lat}', () async {
    final q = (await artykul(o))?.wikidata;
    return q == null ? null : _kategoriaCommons(q);
  });

  /// Zdjęcia z Wikimedia Commons: najpierw z kategorii miejsca (np. „Category:Turbacz”, przez
  /// artykuł w Wikipedii i Wikidata – to zdjęcia samego szczytu), potem zrobione w pobliżu
  /// (do [promienM], domyślnie według rodzaju miejsca: [ustawieniaTypu]), najbliższe najpierw.
  /// Wyszukiwanie w pobliżu bywa przeciążone, więc ponawiane; błąd tylko wtedy, gdy nic się nie udało.
  Future<List<ZdjecieMiejsca>> zdjecia(ObiektNaMapie o, {int? promienM}) =>
      _zapamietaj(_zdjecia, '${o.lon},${o.lat}', () async {
        final promien = promienM ?? ustawieniaTypu(o.typ).zdjeciaM;
        final wynik = <ZdjecieMiejsca>[];
        Object? blad;
        try {
          if (await kategoria(o) case final k?) {
            wynik.addAll(
              zdjeciaZJson(
                await _pobierz(
                  _commons({
                    'generator': 'categorymembers',
                    'gcmtitle': 'Category:$k',
                    'gcmtype': 'file',
                    'gcmlimit': '40',
                  }),
                ),
              ),
            );
          }
        } on Exception catch (e) {
          blad = e;
        }
        for (var proba = 0; proba < 2; proba++) {
          try {
            wynik.addAll(
              zdjeciaZJson(
                await _pobierz(
                  _commons({
                    'generator': 'geosearch',
                    'ggsnamespace': '6',
                    'ggscoord': '${o.lat}|${o.lon}',
                    'ggsradius': '$promien',
                    'ggslimit': '40',
                  }),
                ),
              ),
            );
            break;
          } on Exception catch (e) {
            blad = e;
            if (proba == 0) await Future<void>.delayed(const Duration(milliseconds: 1500));
          }
        }
        if (wynik.isEmpty && blad != null) throw blad;
        final widziane = <String>{};
        return [
          for (final z in wynik)
            if (widziane.add(z.tytul)) z,
        ];
      });

  /// Strona, telefon, noclegi i jedzenie schroniska (chatki): z danych regionu (pole `k` punktów,
  /// gdy dane je mają), inaczej z OpenStreetMap przez Overpass. Overpass bywa przeciążony
  /// (odpowiada od razu „at capacity”): wtedy jeszcze raz, drugi serwer, a na końcu sama strona
  /// i telefon z Wikidata (P856, P1329) przez artykuł o schronisku. Null, gdy nic nie wiadomo.
  Future<InfoSchroniska?> schronisko(ObiektNaMapie o) {
    if (o.typ != 'schronisko' && o.typ != 'chatka') return Future.value();
    if (o.tagi case final t?) return Future.value(InfoSchroniska.zTagow(t));
    return _zapamietaj(_schroniska, '${o.lon},${o.lat}', () async {
      final zapytanie =
          '[out:json][timeout:10];nwr(around:250,${o.lat},${o.lon})'
          '[tourism~"^(alpine_hut|wilderness_hut|hostel|guest_house|chalet)\$"];out tags center 10;';
      for (final (i, serwer) in _serweryOverpass.indexed) {
        if (i > 0) await Future<void>.delayed(const Duration(seconds: 2));
        try {
          final j = await _pobierz(serwer.replace(queryParameters: {'data': zapytanie}));
          if (tagiSchroniskaZOverpass(j, o) case final t?) return InfoSchroniska.zTagow(t);
          break; // Overpass odpowiedział, tylko nie zna tego schroniska
        } on Object {
          // następna próba
        }
      }
      try {
        if ((await artykul(o))?.wikidata case final q?) {
          final w = await _wikidata(q);
          return InfoSchroniska.zTagow({'website': w['P856']?.firstOrNull, 'phone': w['P1329']?.join(';')});
        }
      } on Object {
        // bez sieci
      }
      return null;
    });
  }

  /// Opłata, miejsca, nawierzchnia i godziny parkingu z OpenStreetMap (Overpass, jak przy
  /// schronisku). Bez sieci albo gdy Overpass nie odpowie: to, co wiedzą dane regionu (tylko
  /// „płatny”, pole `p`).
  Future<InfoParkingu> parking(ObiektNaMapie o) => _zapamietaj(_parkingi, '${o.lon},${o.lat}', () async {
    final zapytanie = '[out:json][timeout:10];nwr(around:60,${o.lat},${o.lon})[amenity=parking];out tags center 10;';
    for (final (i, serwer) in _serweryOverpass.indexed) {
      if (i > 0) await Future<void>.delayed(const Duration(seconds: 2));
      try {
        final j = await _pobierz(serwer.replace(queryParameters: {'data': zapytanie}));
        if (tagiParkinguZOverpass(j, o.lat, o.lon) case final t?) return InfoParkingu.zTagow(t);
        break;
      } on Object {
        // następna próba
      }
    }
    return InfoParkingu.zTagow(o.tagi ?? const {});
  });

  /// Publiczne serwery Overpass (pozwalają na zapytania z przeglądarki); pierwszy dwa razy.
  static final _serweryOverpass = [
    Uri.https('overpass-api.de', '/api/interpreter'),
    Uri.https('overpass-api.de', '/api/interpreter'),
    Uri.https('maps.mail.ru', '/osm/tools/overpass/api/interpreter'),
  ];

  /// Zapytanie do Commons o pliki z miniaturą 330 px, autorem i licencją.
  static Uri _commons(Map<String, String> zrodlo) => Uri.https('commons.wikimedia.org', '/w/api.php', {
    'action': 'query',
    'format': 'json',
    'formatversion': '2',
    'origin': '*',
    ...zrodlo,
    'prop': 'imageinfo',
    'iiprop': 'url|mime|extmetadata',
    'iiurlwidth': '330',
    'iiextmetadatafilter': 'Artist|LicenseShortName|DateTimeOriginal|ImageDescription',
  });

  /// Kategoria na Commons (właściwość P373 w Wikidata), np. „Turbacz”.
  Future<String?> _kategoriaCommons(String wikidata) async => (await _wikidata(wikidata))['P373']?.firstOrNull;

  /// Właściwości miejsca w Wikidata ([wlasnosciWikidata]), jedno zapytanie na miejsce.
  Future<Map<String, List<String>>> _wikidata(String q) => _zapamietaj(
    _wlasnosci,
    q,
    () async => wlasnosciWikidata(
      await _pobierz(
        Uri.https('www.wikidata.org', '/w/api.php', {
          'action': 'wbgetentities',
          'format': 'json',
          'origin': '*',
          'ids': q,
          'props': 'claims',
        }),
      ),
      q,
    ),
  );
}

/// Tekstowe wartości właściwości P373 (kategoria Commons), P856 (strona www) i P1329 (telefon)
/// elementu [q] z odpowiedzi `wbgetentities`.
Map<String, List<String>> wlasnosciWikidata(Map<String, dynamic> j, String q) {
  final claims = (((j['entities'] as Map?)?[q] as Map?)?['claims'] as Map?) ?? const {};
  return {
    for (final p in const ['P373', 'P856', 'P1329'])
      p: [
        for (final c in (claims[p] as List? ?? const []).cast<Map<String, dynamic>>())
          if (((c['mainsnak'] as Map?)?['datavalue'] as Map?)?['value'] case final String v when v.isNotEmpty) v,
      ],
  };
}

/// Artykuł o [nazwy] z odpowiedzi Wikipedii (najbliższy z pasujących tytułów, do [maksM]),
/// o miejscu rodzaju [typ] ([pasujeDoTypu]: przy przełęczy nie artykuł o szczycie obok).
///
/// [poPrzekierowaniu]: zapytanie o tytuły – Wikipedia mogła przekierować nazwę na artykuł
/// o innym tytule (np. „Babia Góra” → „Babia Góra (szczyt)”), więc tytułu nie porównujemy,
/// za to artykuł musi mieć współrzędne blisko obiektu.
ArtykulWiki? wybierzArtykul(
  Map<String, dynamic> j,
  List<String> nazwy,
  double lat,
  double lon, {
  required String jezyk,
  String typ = 'szczyt',
  double maksM = double.infinity,
  bool poPrzekierowaniu = false,
}) {
  final szukane = {for (final n in nazwy) doSzukania(n)};
  ArtykulWiki? wynik;
  var najblizej = double.infinity;
  for (final s in ((j['query'] as Map?)?['pages'] as List? ?? const []).cast<Map<String, dynamic>>()) {
    final tytul = s['title'] as String;
    // „Jaworzyna (Obidowska)” → „Jaworzyna”, „Lysá hora (Beskydy)” → „Lysá hora”
    final rdzen = tytul.replaceFirst(RegExp(r'\s*\(.*\)$'), '');
    if (!poPrzekierowaniu && !szukane.contains(doSzukania(rdzen))) continue;
    final opis = (s['extract'] as String? ?? '').trim();
    if (opis.isEmpty || !pasujeDoTypu(opis, typ)) continue;
    final wsp = (s['coordinates'] as List?)?.cast<Map<String, dynamic>>();
    final d = wsp == null || wsp.isEmpty
        ? (poPrzekierowaniu ? double.infinity : 1e6)
        : odlegloscM(lat, lon, (wsp.first['lat'] as num).toDouble(), (wsp.first['lon'] as num).toDouble());
    if (d > maksM) continue;
    if (d < najblizej) {
      najblizej = d;
      wynik = ArtykulWiki(
        jezyk: jezyk,
        tytul: tytul,
        opis: opis,
        wikidata: (s['pageprops'] as Map?)?['wikibase_item'] as String?,
      );
    }
  }
  return wynik;
}

/// Zdjęcia z odpowiedzi geosearch Wikimedia Commons, w kolejności odległości.
/// Pomija pliki inne niż JPEG (mapy, schematy, herby – zwykle SVG albo PNG).
List<ZdjecieMiejsca> zdjeciaZJson(Map<String, dynamic> j) {
  final strony = ((j['query'] as Map?)?['pages'] as List? ?? const []).cast<Map<String, dynamic>>().toList()
    ..sort((a, b) => ((a['index'] as num?) ?? 0).compareTo((b['index'] as num?) ?? 0));
  return [
    for (final s in strony)
      if ((s['imageinfo'] as List?)?.cast<Map<String, dynamic>>().firstOrNull case final ii?)
        if (ii['mime'] == 'image/jpeg' && ii['thumburl'] is String)
          ZdjecieMiejsca(
            miniatura: ii['thumburl'] as String,
            duze: wiekszaMiniatura(ii['thumburl'] as String, 1280),
            tytul: (s['title'] as String).replaceFirst('File:', '').replaceFirst(RegExp(r'\.[A-Za-z]+$'), ''),
            autor: _meta(ii, 'Artist'),
            licencja: _meta(ii, 'LicenseShortName'),
            data: _meta(ii, 'DateTimeOriginal')?.split(' ').first,
            opis: _meta(ii, 'ImageDescription'),
          ),
  ];
}

/// Ten sam obrazek z Commons w innej szerokości („…/960px-Plik.jpg” → „…/1280px-Plik.jpg”).
/// Wikimedia trzyma gotowe miniatury w typowych szerokościach (330, 500, 960, 1280, 1920).
String wiekszaMiniatura(String adres, int szerokosc) =>
    adres.replaceFirstMapped(RegExp(r'/(\d+)px-([^/]+)$'), (m) => '/${szerokosc}px-${m[2]}').split('?').first;

/// Pole extmetadata bez znaczników HTML (autor bywa linkiem do strony użytkownika).
String? _meta(Map<String, dynamic> ii, String klucz) {
  final v = ((ii['extmetadata'] as Map?)?[klucz] as Map?)?['value'];
  if (v is! String) return null;
  final tekst = v
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return tekst.isEmpty ? null : tekst;
}
