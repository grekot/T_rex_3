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

  /// Wikimedia wymaga przedstawienia się programów (przeglądarka sama wysyła swój nagłówek
  /// i nie pozwala go zmienić, a dodatkowy nagłówek wymusiłby zapytanie wstępne CORS).
  Map<String, String> get _naglowki =>
      kIsWeb ? const {} : const {'User-Agent': 'MapyChodzone/1.0 (prywatna aplikacja turystyczna)'};

  /// Wynik zapamiętany do końca sesji; nieudany zapominany (np. po odzyskaniu sieci spróbuje znowu).
  static Future<T> _zapamietaj<T>(Map<String, Future<T>> pamiec, String klucz, Future<T> Function() pobierz) {
    if (pamiec[klucz] case final f?) return f;
    final f = pamiec[klucz] = pobierz();
    f.then<void>((_) {}, onError: (Object _) {
      if (identical(pamiec[klucz], f)) pamiec.remove(klucz);
    });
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
  Future<ArtykulWiki?> artykul(ObiektNaMapie o) =>
      _zapamietaj(_artykuly, '${o.lon},${o.lat}', () async {
        final nazwy = [o.nazwa, ?o.oryginalna];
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
            final j = await _pobierz(Uri.https('$jezyk.wikipedia.org', '/w/api.php', {
              ...wspolne,
              'titles': nazwy.join('|'),
              'redirects': '1',
            }));
            if (wybierzArtykul(j, nazwy, o.lat, o.lon, jezyk: jezyk, maksM: 3000, poPrzekierowaniu: true)
                case final a?) {
              return a;
            }
          } on Exception catch (e) {
            blad = e;
          }
          try {
            final j = await _pobierz(Uri.https('$jezyk.wikipedia.org', '/w/api.php', {
              ...wspolne,
              'generator': 'geosearch',
              'ggscoord': '${o.lat}|${o.lon}',
              'ggsradius': '1500',
              'ggslimit': '20',
            }));
            if (wybierzArtykul(j, nazwy, o.lat, o.lon, jezyk: jezyk) case final a?) return a;
          } on Exception catch (e) {
            blad = e;
          }
        }
        if (blad != null) throw blad;
        return null;
      });

  /// Zdjęcia z Wikimedia Commons: najpierw z kategorii szczytu (np. „Category:Turbacz”, przez
  /// artykuł w Wikipedii i Wikidata – to zdjęcia samego szczytu), potem zrobione do [promienM]
  /// od niego, najbliższe najpierw. Wyszukiwanie w pobliżu bywa przeciążone, więc ponawiane;
  /// błąd tylko wtedy, gdy nic się nie udało.
  Future<List<ZdjecieMiejsca>> zdjecia(ObiektNaMapie o, {int promienM = 800}) =>
      _zapamietaj(_zdjecia, '${o.lon},${o.lat}', () async {
        final wynik = <ZdjecieMiejsca>[];
        Object? blad;
        try {
          if ((await artykul(o))?.wikidata case final q?) {
            if (await _kategoriaCommons(q) case final k?) {
              wynik.addAll(zdjeciaZJson(await _pobierz(_commons({
                'generator': 'categorymembers',
                'gcmtitle': 'Category:$k',
                'gcmtype': 'file',
                'gcmlimit': '40',
              }))));
            }
          }
        } on Exception catch (e) {
          blad = e;
        }
        for (var proba = 0; proba < 2; proba++) {
          try {
            wynik.addAll(zdjeciaZJson(await _pobierz(_commons({
              'generator': 'geosearch',
              'ggsnamespace': '6',
              'ggscoord': '${o.lat}|${o.lon}',
              'ggsradius': '$promienM',
              'ggslimit': '40',
            }))));
            break;
          } on Exception catch (e) {
            blad = e;
            if (proba == 0) await Future<void>.delayed(const Duration(milliseconds: 1500));
          }
        }
        if (wynik.isEmpty && blad != null) throw blad;
        final widziane = <String>{};
        return [for (final z in wynik) if (widziane.add(z.tytul)) z];
      });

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
  Future<String?> _kategoriaCommons(String wikidata) async {
    final j = await _pobierz(Uri.https('www.wikidata.org', '/w/api.php', {
      'action': 'wbgetclaims',
      'format': 'json',
      'origin': '*',
      'entity': wikidata,
      'property': 'P373',
    }));
    final c = ((j['claims'] as Map?)?['P373'] as List?)?.cast<Map<String, dynamic>>().firstOrNull;
    final v = ((c?['mainsnak'] as Map?)?['datavalue'] as Map?)?['value'];
    return v is String && v.isNotEmpty ? v : null;
  }
}

/// Artykuł o [nazwy] z odpowiedzi Wikipedii (najbliższy z pasujących tytułów, do [maksM]).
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
    if (opis.isEmpty) continue;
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
