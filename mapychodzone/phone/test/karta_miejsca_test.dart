import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mapychodzone/mapa/o_miejscu.dart';
import 'package:mapychodzone/mapa/punkty_nazwane.dart';

/// Zapisane odpowiedzi API (pl.wikipedia.org, Overpass) z 3.12.2026, bez sieci.
Map<String, dynamic> _json(String plik) =>
    jsonDecode(File('test/dane/$plik').readAsStringSync()) as Map<String, dynamic>;

void main() {
  group('promienie według rodzaju miejsca', () {
    test('przełęcz, schronisko i wieża szukają bliżej niż szczyt', () {
      final szczyt = ustawieniaTypu('szczyt');
      expect((szczyt.artykulTytulM, szczyt.artykulWPoblizuM, szczyt.zdjeciaM), (3000, 1500, 800));
      for (final typ in ['przelecz', 'schronisko', 'chatka', 'wieza']) {
        final u = ustawieniaTypu(typ);
        expect(u.artykulTytulM, lessThan(szczyt.artykulTytulM), reason: typ);
        expect(u.artykulWPoblizuM, lessThan(szczyt.artykulWPoblizuM), reason: typ);
        expect(u.zdjeciaM, lessThan(szczyt.zdjeciaM), reason: typ);
      }
      expect(ustawieniaTypu('chatka').zdjeciaM, ustawieniaTypu('schronisko').zdjeciaM);
    });

    test('przełęcz z dala od artykułu: w promieniu szczytu jest, w promieniu przełęczy nie', () {
      // geosearch 1500 m wokół schroniska na Przehybie; Zwornik (przełęcz) ok. 1 km od palca
      final j = _json('wiki_pl_geo_przehyba.json');
      ArtykulWiki? zwornik(String typ) => wybierzArtykul(
        j,
        ['Zwornik'],
        49.4630,
        20.5640,
        jezyk: 'pl',
        typ: typ,
        maksM: ustawieniaTypu(typ).artykulWPoblizuM.toDouble(),
      );
      expect(zwornik('przelecz'), isNull);
      // ten sam artykuł przy przełęczy tuż obok niego
      expect(
        wybierzArtykul(j, ['Zwornik'], 49.46958, 20.57297, jezyk: 'pl', typ: 'przelecz', maksM: 500)?.tytul,
        'Zwornik (Pasmo Radziejowej)',
      );
    });
  });

  group('dobór artykułu według rodzaju', () {
    test('przy przełęczy pomija artykuły o szczytach obok', () {
      final j = _json('wiki_pl_geo_przehyba.json');
      // szczyt Mała Prehyba: artykuł o szczycie
      expect(wybierzArtykul(j, ['Mała Prehyba'], 49.4673, 20.5543, jezyk: 'pl', typ: 'szczyt')?.tytul, 'Mała Prehyba');
      // przełęcz o tej samej nazwie (np. siodło pod szczytem): artykuł o szczycie odpada
      expect(wybierzArtykul(j, ['Mała Prehyba'], 49.4673, 20.5543, jezyk: 'pl', typ: 'przelecz'), isNull);
      expect(wybierzArtykul(j, ['Mała Prehyba'], 49.4673, 20.5543, jezyk: 'pl', typ: 'schronisko'), isNull);
    });

    test('schronisko: artykuł o schronisku, także z nazwą polany („miejscowość typu schronisko”)', () {
      final przehyba = _json('wiki_pl_geo_przehyba.json');
      expect(
        wybierzArtykul(
          przehyba,
          ['Schronisko PTTK na Przehybie'],
          49.46641,
          20.55579,
          jezyk: 'pl',
          typ: 'schronisko',
        )?.tytul,
        'Schronisko PTTK na Przehybie',
      );
      final markowe = _json('wiki_pl_geo_markowe_szczawiny.json');
      expect(
        wybierzArtykul(
          markowe,
          ['Schronisko PTTK Markowe Szczawiny'],
          49.58779,
          19.51676,
          jezyk: 'pl',
          typ: 'schronisko',
        )?.tytul,
        'Schronisko PTTK Markowe Szczawiny',
      );
      expect(
        wybierzArtykul(markowe, ['Markowe Szczawiny'], 49.58779, 19.51676, jezyk: 'pl', typ: 'schronisko')?.tytul,
        'Markowe Szczawiny',
      );
      // przełęcz Brona z tej samej odpowiedzi, a Cyl (wierzchołek) jako przełęcz – nie
      expect(
        wybierzArtykul(markowe, ['Brona'], 49.58144, 19.51025, jezyk: 'pl', typ: 'przelecz')?.tytul,
        'Brona (przełęcz)',
      );
      expect(wybierzArtykul(markowe, ['Cyl'], 49.58122, 19.49969, jezyk: 'pl', typ: 'przelecz'), isNull);
    });

    test('zapytanie o tytuły: przekierowanie na artykuł o przełęczy tylko dla przełęczy', () {
      final j = _json('wiki_pl_tytuly_krowiarki.json');
      ArtykulWiki? krowiarki(String typ) => wybierzArtykul(
        j,
        ['Krowiarki', 'Przełęcz Krowiarki'],
        49.58818,
        19.58284,
        jezyk: 'pl',
        typ: typ,
        maksM: ustawieniaTypu(typ).artykulTytulM,
        poPrzekierowaniu: true,
      );
      final a = krowiarki('przelecz')!;
      expect(a.tytul, 'Krowiarki (przełęcz)');
      expect(a.adres.toString(), 'https://pl.wikipedia.org/wiki/Krowiarki_(prze%C5%82%C4%99cz)');
      // strona ujednoznaczniająca „Krowiarki” bez współrzędnych odpada zawsze, a artykuł
      // o przełęczy nie jest artykułem o szczycie
      expect(krowiarki('szczyt'), isNull);
    });

    test('pasujeDoTypu: słowa w kilku językach, własny rodzaj wygrywa z obcym', () {
      expect(pasujeDoTypu('Zbojnícka chata je vysokohorská chata vo Veľkej Studenej doline.', 'schronisko'), isTrue);
      expect(pasujeDoTypu('Zbojnícka chata je vysokohorská chata.', 'chatka'), isTrue);
      expect(pasujeDoTypu('Kriváň je vrch vo Vysokých Tatrách.', 'przelecz'), isFalse);
      expect(pasujeDoTypu('Sedlo pod Kriváňom je sedlo medzi vrchmi.', 'przelecz'), isTrue);
      expect(pasujeDoTypu('Gorc – szczyt w Gorcach, na nim wieża widokowa.', 'wieza'), isFalse);
      expect(pasujeDoTypu('Wieża widokowa na Gorcu – wieża na szczycie Gorca.', 'wieza'), isTrue);
      expect(pasujeDoTypu('Wieża widokowa na Gorcu – wieża na szczycie Gorca.', 'szczyt'), isFalse);
      expect(pasujeDoTypu('Ochotnica Dolna – wieś w Polsce.', 'schronisko'), isFalse);
      expect(pasujeDoTypu('Hala Długa – polana w Gorcach.', 'przelecz'), isTrue, reason: 'bez słów żadnego rodzaju');
      expect(pasujeDoTypu('Turbacz – najwyższy szczyt Gorców.', 'szczyt'), isTrue);
    });
  });

  test('adres Commons: kategoria albo wyszukiwanie zdjęć', () {
    expect(
      adresCommons(kategoria: 'Markowe Szczawiny', szukaj: 'x').toString(),
      'https://commons.wikimedia.org/wiki/Category:Markowe_Szczawiny',
    );
    final s = adresCommons(szukaj: 'Krowiarki');
    expect(s.host, 'commons.wikimedia.org');
    expect(s.queryParameters, {'title': 'Special:MediaSearch', 'type': 'image', 'search': 'Krowiarki'});
  });

  group('schronisko z OSM', () {
    final j = _json('overpass_schroniska.json');
    InfoSchroniska info(String nazwa, double lat, double lon) =>
        InfoSchroniska.zTagow(tagiSchroniskaZOverpass(j, ObiektNaMapie('schronisko', nazwa, lon, lat, null))!)!;

    test('strona, telefon, noclegi', () {
      final p = info('Schronisko PTTK na Przehybie', 49.46641, 20.55579);
      expect(p.www.toString(), 'https://przehyba.pl');
      expect(p.telefony, ['+48792 555 309']);
      expect(p.miejsca, 45);
      expect(p.noclegi, 'Noclegi: 45 miejsc');
      expect(p.jedzenie, isNull);
    });

    test('kilka telefonów (średnik, phone i mobile), jedzenie jako godziny, rezerwacja', () {
      final m = info('Schronisko PTTK Markowe Szczawiny', 49.58779, 19.51676);
      expect(m.telefony, ['+48 33 8775 105', '+48 604 527 417']);
      expect(m.jedzenie, startsWith('Mo-Su,PH 08:00-20:00'));
      final o = info('Schronisko PTTK na Hali Ornak', 49.22917, 19.85871);
      expect(o.telefony, ['+48 18 207 05 20', '+48695530813']);
      final s = info('Schronisko PTTK na Starych Wierchach', 49.56016, 20.0397);
      expect((s.rezerwacja, s.noclegi), ('zalecana', 'Noclegi: rezerwacja zalecana'));
      expect(info('Zbojnícka chata', 49.17661, 20.1674).godziny, '24/7');
    });

    test('ta sama nazwa wygrywa z bliższym obiektem, bez niej najbliższy', () {
      // obok Rainerovej chaty, ale nazwa Zamkovského chaty
      expect(info('Zamkovského chata', 49.16687, 20.21864).www.toString(), 'https://www.zamka.sk/');
      expect(info('Chata bez nazwy w OSM', 49.16687, 20.21864).godziny, 'Mo-Fr 09:00-15:30; Sa,Su 09:00-16:00');
      expect(tagiSchroniskaZOverpass({'elements': []}, const ObiektNaMapie('schronisko', 'x', 0, 0, null)), isNull);
    });

    test('tagi z danych regionu (pole k) i ich brak', () {
      final p = PunktyNazwane.zGeojson(
        jsonEncode({
          'features': [
            {
              'properties': {
                't': 'schronisko',
                'n': 'Schronisko PTTK na Turbaczu',
                'k': {'website': 'turbacz.net', 'contact:phone': '+48 666 726 893', 'food': 'yes', 'beds': '1'},
              },
              'geometry': {
                'coordinates': [20.1183, 49.54365],
              },
            },
            {
              'properties': {'t': 'szczyt', 'n': 'Turbacz', 'e': 1310},
              'geometry': {
                'coordinates': [20.1114, 49.5431],
              },
            },
          ],
        }),
      );
      final i = InfoSchroniska.zTagow(p.obiekty.first.tagi!)!;
      expect(i.www.toString(), 'https://turbacz.net');
      expect(i.telefony, ['+48 666 726 893']);
      expect((i.jedzenie, i.noclegi), ('tak', 'Noclegi: 1 miejsce'));
      expect(p.obiekty.last.tagi, isNull);
      expect(InfoSchroniska.zTagow({'name': 'x', 'tourism': 'alpine_hut'}), isNull);
    });
  });

  test('Wikidata: kategoria Commons, strona www, telefon', () {
    final w = wlasnosciWikidata(_json('wikidata_Q9334410.json'), 'Q9334410');
    expect(w, {
      'P373': ['Przehyba Hostel'],
      'P856': ['https://przehyba.pl/'],
      'P1329': <String>[],
    });
    expect(wlasnosciWikidata({}, 'Q1'), {'P373': <String>[], 'P856': <String>[], 'P1329': <String>[]});
  });

  test('schronisko: Overpass przeciążony → strona z Wikidata przez artykuł', () async {
    final adresy = <String>[];
    final klient = MockClient((r) async {
      adresy.add(r.url.host);
      return switch (r.url.host) {
        'overpass-api.de' || 'maps.mail.ru' => http.Response('# 502 at capacity', 502),
        'pl.wikipedia.org' => http.Response.bytes(File('test/dane/wiki_pl_geo_przehyba.json').readAsBytesSync(), 200),
        'www.wikidata.org' => http.Response.bytes(File('test/dane/wikidata_Q9334410.json').readAsBytesSync(), 200),
        _ => http.Response('', 404),
      };
    });
    const o = ObiektNaMapie('schronisko', 'Schronisko PTTK na Przehybie', 20.55579, 49.46641, 1175);
    final i = await OMiejscu(klient: klient).schronisko(o);
    expect(i?.www.toString(), 'https://przehyba.pl/');
    expect(i?.telefony, isEmpty);
    expect(adresy.where((h) => h == 'overpass-api.de'), hasLength(2));
    expect(adresy, contains('maps.mail.ru'));
    // szczyt nie ma informacji o schronisku i nie pyta Overpass
    expect(
      await OMiejscu(klient: klient).schronisko(const ObiektNaMapie('szczyt', 'Prehyba', 20.56, 49.4656, 1175)),
      isNull,
    );
  });

  group('kliknięcie w mapę', () {
    const turbacz = ObiektNaMapie('szczyt', 'Turbacz', 20.1114, 49.5431, 1310);
    const schronisko = ObiektNaMapie('schronisko', 'Schronisko PTTK na Turbaczu', 20.1183, 49.54365, 1283);
    const przelecz = ObiektNaMapie('przelecz', 'Przełęcz', 20.1150, 49.5431, 1200);
    const wiata = ObiektNaMapie('wiata', 'Wiata', 20.1114, 49.5431, null);
    final wszystkie = [wiata, turbacz, schronisko, przelecz];

    test('szczyt ma pierwszeństwo, gdy obiekty są blisko', () {
      // palec między szczytem a przełęczą (ok. 260 m), trochę bliżej przełęczy
      final o = miejsceDoKarty(wszystkie, 49.5431, 20.1134, promienM: 300, zoom: 14);
      expect(o?.nazwa, 'Turbacz');
    });

    test('schronisko i przełęcz, gdy palec jest wyraźnie bliżej nich', () {
      expect(miejsceDoKarty(wszystkie, 49.54365, 20.1182, promienM: 300, zoom: 14)?.nazwa, schronisko.nazwa);
      expect(miejsceDoKarty(wszystkie, 49.5431, 20.1149, promienM: 300, zoom: 14)?.nazwa, 'Przełęcz');
    });

    test('przełęczy przed z13 nie widać na mapie, wiata nie ma karty, za daleko nic', () {
      expect(miejsceDoKarty([przelecz, wiata], 49.5431, 20.1150, promienM: 300, zoom: 12), isNull);
      expect(miejsceDoKarty([przelecz], 49.5431, 20.1150, promienM: 300, zoom: 13)?.nazwa, 'Przełęcz');
      expect(miejsceDoKarty([wiata], 49.5431, 20.1114, promienM: 300), isNull);
      expect(miejsceDoKarty(wszystkie, 49.56, 20.2, promienM: 300), isNull);
    });
  });

  test('mapa bazowa: przełęcz i schronisko, gdyby warstwa je miała', () {
    Map<String, dynamic> cecha(String kind) => {
      'geometry': {
        'type': 'Point',
        'coordinates': [13.8, 46.4],
      },
      'properties': {'kind': kind, 'name': 'X'},
    };
    expect(szczytZMapyBazowej(cecha('saddle'))!.typ, 'przelecz');
    expect(szczytZMapyBazowej(cecha('alpine_hut'))!.typ, 'schronisko');
    expect(szczytZMapyBazowej(cecha('peak'))!.typ, 'szczyt');
  });
}
