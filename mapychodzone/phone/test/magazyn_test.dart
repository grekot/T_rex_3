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
}
