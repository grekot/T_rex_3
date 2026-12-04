import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mapychodzone/dane/katalog.dart';
import 'package:mapychodzone/dane/magazyn.dart';

/// Dwa sąsiednie regiony ze wspólnym plikiem tras E20_N45 (jak Gorce i Tatry).
Katalog _katalog() => Katalog.zJson(_katalogJson());

Map<String, dynamic> _katalogJson() {
  Map<String, dynamic> plik(String nazwa, int rozmiar) => {'plik': nazwa, 'rozmiar': rozmiar, 'sha256': 'x'};
  Map<String, dynamic> region(String id, List<String> rd5) => {
        'id': id,
        'nazwa': id,
        'bbox': [19.5, 49.0, 20.7, 49.9],
        'mapa': plik('$id.pmtiles', 3),
        'szlaki': plik('$id-szlaki.geojson', 2),
        'punkty': plik('$id-punkty.geojson', 1),
        'rd5': rd5,
      };
  return {
    'wersja': 1,
    'format': 2,
    'wydanie': 'dane-test',
    'daneOsm': '2026-11-27',
    'styl': plik('styl.json', 4),
    'rd5Zrodlo': 'https://brouter.de/brouter/segments4/',
    'regiony': [
      region('gorce', ['E15_N45', 'E20_N45']),
      region('tatry', ['E20_N45']),
    ],
  };
}

void main() {
  late Directory katalog;
  late Magazyn m;
  final k = _katalog();
  final gorce = k.region('gorce')!;
  final tatry = k.region('tatry')!;

  void zapisz(String sciezka, int rozmiar) {
    File(sciezka)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(List.filled(rozmiar, 0));
  }

  void pobierz(RegionPaczki r) {
    zapisz(m.plikStylu, k.styl.rozmiar);
    for (final p in r.pliki) {
      zapisz(m.plikMapy(p.plik), p.rozmiar);
    }
    for (final n in r.rd5) {
      zapisz(m.plikRd5(n), 10);
    }
  }

  setUp(() {
    katalog = Directory.systemTemp.createTempSync('mapychodzone_');
    m = Magazyn(katalog.path.replaceAll(r'\', '/'));
  });
  tearDown(() => katalog.deleteSync(recursive: true));

  test('kilka regionów na telefonie, aktywny otwiera się na starcie', () async {
    expect(m.gotoweRegiony(k), isEmpty);
    pobierz(gorce);
    pobierz(tatry);
    expect(m.gotoweRegiony(k).map((r) => r.id), ['gorce', 'tatry']);
    await File(m.plikKatalogu).writeAsString('''
{"wersja":1,"format":$wymaganyFormatPaczek,"wydanie":"dane-test","daneOsm":"2026-11-27",
 "styl":{"plik":"styl.json","rozmiar":4,"sha256":"x"},"rd5Zrodlo":"https://brouter.de/brouter/segments4/",
 "regiony":[${['gorce', 'tatry'].map((id) => '''
  {"id":"$id","nazwa":"$id","bbox":[19.5,49.0,20.7,49.9],"rd5":["E20_N45"],
   "mapa":{"plik":"$id.pmtiles","rozmiar":3,"sha256":"x"},
   "szlaki":{"plik":"$id-szlaki.geojson","rozmiar":2,"sha256":"x"},
   "punkty":{"plik":"$id-punkty.geojson","rozmiar":1,"sha256":"x"}}''').join(',')}]}''');
    expect(m.gotowyRegion()?.id, 'gorce');
    await m.ustawAktywny('tatry');
    expect(m.gotowyRegion()?.id, 'tatry');
    expect(m.zajeteMiejsce(tatry), 6);
  });

  test('usunięcie regionu zostawia wspólne dane tras', () async {
    pobierz(gorce);
    pobierz(tatry);
    await m.usunRegion(k, gorce);
    expect(m.regionCzesciowo(gorce), isFalse);
    expect(m.gotoweRegiony(k).map((r) => r.id), ['tatry']);
    // E20_N45 potrzebny Tatrom zostaje, E15_N45 był tylko dla Gorców
    expect(File(m.plikRd5('E20_N45')).existsSync(), isTrue);
    expect(File(m.plikRd5('E15_N45')).existsSync(), isFalse);
    await m.usunRegion(k, tatry);
    expect(File(m.plikRd5('E20_N45')).existsSync(), isFalse);
  });

  test('region bez kompletu plików (np. stara wersja) jest „częściowo”, nie gotowy', () {
    pobierz(gorce);
    File(m.plikMapy(gorce.mapa.plik)).writeAsBytesSync([1]);
    expect(m.regionGotowy(k, gorce), isFalse);
    expect(m.regionCzesciowo(gorce), isTrue);
  });

  test('do aktualizacji po starcie: tylko pobrane regiony z nowszymi plikami (niepobrane nie)', () {
    expect(m.regionyDoAktualizacji(k), isEmpty);
    pobierz(gorce);
    expect(m.regionyDoAktualizacji(k), isEmpty);
    // na serwerze nowsza mapa Gorców (inny rozmiar); Tatr nie ma na telefonie
    final nowy = _katalogJson();
    ((nowy['regiony'] as List)[0] as Map)['mapa'] = {'plik': 'gorce.pmtiles', 'rozmiar': 5, 'sha256': 'y'};
    expect(m.regionyDoAktualizacji(Katalog.zJson(nowy)).map((r) => r.id), ['gorce']);
  });

  test('mapa online bez logowania: BrakLogowania (jak brak sieci) i brak katalogu z serwera', () async {
    final bez = Magazyn(Directory.systemTemp.path, token: () async => null);
    await expectLater(bez.zakresZSieci('tlo.pmtiles', 0, 127), throwsA(isA<BrakLogowania>()));
    expect(BrakLogowania(), isA<BrakSieci>());
    expect(await bez.katalogOnline(), isNull);
  });

  test('styl zmieniony na serwerze w tym samym wydaniu: telefon pobiera nowy, z błędną sumą zostaje stary', () async {
    const nowy = '{"layers":[{"id":"szczyty_baza"}]}';
    final katalogNowy = Katalog.zJson({
      ...jsonDecode(jsonEncode(_katalogJson())) as Map<String, dynamic>,
      'styl': {'plik': 'styl.json', 'rozmiar': nowy.length, 'sha256': sha256.convert(utf8.encode(nowy)).toString()},
    });
    var odpowiedz = nowy;
    final zapytania = <String>[];
    final zSiecia = Magazyn(
      katalog.path.replaceAll(r'\', '/'),
      token: () async => 'token',
      adres: Uri.parse('https://dane.test/'),
      klient: MockClient((r) async {
        zapytania.add('${r.url} ${r.headers['Authorization']}');
        return http.Response(odpowiedz, 200);
      }),
    );
    expect(await zSiecia.odswiezStyl(katalogNowy), isFalse, reason: 'bez stylu w telefonie nic do odświeżenia');
    File(zSiecia.plikStylu)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"layers":[]}');
    odpowiedz = '{"zepsuty":1}';
    expect(await zSiecia.odswiezStyl(katalogNowy), isFalse);
    expect(File(zSiecia.plikStylu).readAsStringSync(), '{"layers":[]}');
    odpowiedz = nowy;
    expect(await zSiecia.odswiezStyl(katalogNowy), isTrue);
    expect(File(zSiecia.plikStylu).readAsStringSync(), nowy);
    expect(zapytania.last, 'https://dane.test/styl.json Bearer token');
    expect(await zSiecia.odswiezStyl(katalogNowy), isFalse, reason: 'aktualny styl: bez sieci');
    expect(zapytania, hasLength(2));
  });

  group('poprawka wydania (ten sam katalog, nowe pliki)', () {
    String suma(String t) => sha256.convert(utf8.encode(t)).toString();
    Map<String, dynamic> opis(String plik, String tresc) => {
      'plik': plik,
      'rozmiar': utf8.encode(tresc).length,
      'sha256': suma(tresc),
    };

    /// Katalog jak przy pobraniu Gorców: styl i punkty „stare”.
    Map<String, dynamic> zapisany() {
      final j = jsonDecode(jsonEncode(_katalogJson())) as Map<String, dynamic>;
      j['format'] = wymaganyFormatPaczek;
      j['styl'] = opis('styl.json', '{"layers":[]}');
      (j['regiony'] as List)[0]['punkty'] = opis('gorce-punkty.geojson', '{"features":[]}');
      return j;
    }

    late Map<String, String> serwer;
    late List<String> zapytania;
    late Magazyn zSiecia;

    setUp(() {
      serwer = {};
      zapytania = [];
      zSiecia = Magazyn(
        katalog.path.replaceAll(r'\', '/'),
        token: () async => 'token',
        adres: Uri.parse('https://dane.test/'),
        klient: MockClient((r) async {
          zapytania.add(r.url.pathSegments.last);
          final t = serwer[r.url.pathSegments.last];
          return t == null ? http.Response('', 404) : http.Response.bytes(utf8.encode(t), 200);
        }),
      );
      // Gorce pobrane ze starym stylem i punktami
      final z = zapisany();
      File(zSiecia.plikKatalogu)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(z));
      final k = Katalog.zJson(z);
      final g = k.region('gorce')!;
      zapisz(zSiecia.plikStylu, 0);
      File(zSiecia.plikStylu).writeAsStringSync('{"layers":[]}');
      for (final p in g.pliki) {
        zapisz(zSiecia.plikMapy(p.plik), p.rozmiar);
      }
      File(zSiecia.plikMapy('gorce-punkty.geojson')).writeAsStringSync('{"features":[]}');
      for (final n in g.rd5) {
        zapisz(zSiecia.plikRd5(n), 10);
      }
      expect(zSiecia.regionGotowy(zSiecia.wczytajKatalog()!, zSiecia.wczytajKatalog()!.region('gorce')!), isTrue);
    });

    test('nowe punkty (parkingi): telefon pobiera je sam, region bez internetu nadal gotowy', () async {
      const nowe = '{"features":[{"properties":{"t":"parking","r":3}}]}';
      serwer['gorce-punkty.geojson'] = nowe;
      final online = zapisany();
      (online['regiony'] as List)[0]['punkty'] = opis('gorce-punkty.geojson', nowe);
      (online['regiony'] as List)[1]['punkty'] = opis('tatry-punkty.geojson', '{"nowe":1}');
      final k = Katalog.zJson(online);
      expect(await zSiecia.odswiezPunkty(k), 1);
      expect(File(zSiecia.plikMapy('gorce-punkty.geojson')).readAsStringSync(), nowe);
      expect(zapytania, ['gorce-punkty.geojson'], reason: 'Tatr nie ma w telefonie');
      // bez internetu aplikacja startuje z zapisanego katalogu
      final lokalny = zSiecia.wczytajKatalog()!;
      expect(lokalny.region('gorce')!.punkty!.sha256, suma(nowe));
      expect(zSiecia.regionGotowy(lokalny, lokalny.region('gorce')!), isTrue);
      expect(await zSiecia.odswiezPunkty(k), 0);
      expect(zapytania, hasLength(1), reason: 'aktualne punkty: bez sieci');
    });

    test('zła suma albo brak sieci: zostają stare punkty', () async {
      serwer['gorce-punkty.geojson'] = '{"zepsuty":1}';
      final online = zapisany();
      (online['regiony'] as List)[0]['punkty'] = opis('gorce-punkty.geojson', '{"features":[1]}');
      expect(await zSiecia.odswiezPunkty(Katalog.zJson(online)), 0);
      expect(File(zSiecia.plikMapy('gorce-punkty.geojson')).readAsStringSync(), '{"features":[]}');
      final lokalny = zSiecia.wczytajKatalog()!;
      expect(zSiecia.regionGotowy(lokalny, lokalny.region('gorce')!), isTrue);
    });

    test('nowy styl: zapisany katalog z nowym rozmiarem, więc region bez internetu nadal gotowy', () async {
      const nowy = '{"layers":[{"id":"pois_miejscowe"}]}';
      serwer['styl.json'] = nowy;
      final online = zapisany()..['styl'] = opis('styl.json', nowy);
      expect(await zSiecia.odswiezStyl(Katalog.zJson(online)), isTrue);
      final lokalny = zSiecia.wczytajKatalog()!;
      expect(lokalny.styl.sha256, suma(nowy));
      expect(zSiecia.regionGotowy(lokalny, lokalny.region('gorce')!), isTrue);
    });

    test('styl odświeżony przez starszą wersję (katalog nie poprawiony): naprawa przy starcie', () async {
      const nowy = '{"layers":[{"id":"szczyty_baza"}]}';
      File(zSiecia.plikStylu).writeAsStringSync(nowy); // plik już nowy, katalog jeszcze stary
      final lokalnyPrzed = zSiecia.wczytajKatalog()!;
      expect(zSiecia.regionGotowy(lokalnyPrzed, lokalnyPrzed.region('gorce')!), isFalse);
      final online = zapisany()..['styl'] = opis('styl.json', nowy);
      expect(await zSiecia.odswiezStyl(Katalog.zJson(online)), isFalse);
      expect(zapytania, isEmpty);
      final lokalny = zSiecia.wczytajKatalog()!;
      expect(zSiecia.regionGotowy(lokalny, lokalny.region('gorce')!), isTrue);
    });
  });
}
