// Serwer kafelków telefonu (lib/dane/serwer_kafli.dart) przez prawdziwe zapytania HTTP, jak robi to
// MapLibre Native, z siecią podmienioną na atrapę: zerwane połączenia, błędy Workera, brak logowania.
//
// Najważniejsza zasada: pustego kafelka (204) MapLibre nie pobiera ponownie, dopóki nie wyrzuci go
// z pamięci, więc 204 wolno oddać tylko wtedy, gdy kafelka naprawdę nie ma. Gdy zawiodła sieć,
// serwer ma odpowiedzieć 503 (MapLibre ponawia po 1, 2, 4… s). W wersji 0.0.21 jeden błąd sieci
// dawał 204 na 20 s i z daleka znikały całe kawałki mapy.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mapychodzone/dane/katalog.dart';
import 'package:mapychodzone/dane/magazyn.dart';
import 'package:mapychodzone/dane/mapa_trasy_offline.dart';
import 'package:mapychodzone/dane/mozaika.dart';
import 'package:mapychodzone/dane/serwer_kafli.dart';
import 'package:mapychodzone/teren/pmtiles.dart';

List<int> _varint(int v) {
  final b = <int>[];
  while (v >= 0x80) {
    b.add((v & 0x7f) | 0x80);
    v >>= 7;
  }
  return b..add(v);
}

/// Archiwum PMTiles v3 bez kompresji z podanymi kafelkami (z, x, y) → treść.
Uint8List _pmtiles(Map<(int, int, int), String> kafle) {
  final wpisy = [
    for (final MapEntry(key: (z, x, y), :value) in kafle.entries) (idKafelka(z, x, y), utf8.encode(value)),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final dane = <int>[], przesuniecia = <int>[];
  for (final (_, t) in wpisy) {
    przesuniecia.add(dane.length);
    dane.addAll(t);
  }
  var poprzedni = 0;
  final katalog = <int>[
    ..._varint(wpisy.length),
    for (final (id, _) in wpisy) ...() {
      final d = id - poprzedni;
      poprzedni = id;
      return _varint(d);
    }(),
    for (final _ in wpisy) ..._varint(1),
    for (final (_, t) in wpisy) ..._varint(t.length),
    for (final p in przesuniecia) ..._varint(p + 1),
  ];
  final n = ByteData(127);
  for (var i = 0; i < 7; i++) {
    n.setUint8(i, 'PMTiles'.codeUnitAt(i));
  }
  n.setUint8(7, 3);
  void u64(int od, int v) => n.setUint32(od, v, Endian.little);
  u64(8, 127); // katalog główny
  u64(16, katalog.length);
  u64(40, 127 + katalog.length); // liście (brak)
  u64(56, 127 + katalog.length); // dane kafelków
  n
    ..setUint8(97, 1) // katalogi bez kompresji
    ..setUint8(98, 1) // kafelki bez kompresji
    ..setUint8(100, 0)
    ..setUint8(101, 15);
  return Uint8List.fromList([...n.buffer.asUint8List(), ...katalog, ...dane]);
}

RegionPaczki _region(String id, List<double> bbox) => RegionPaczki(
  id: id,
  nazwa: id,
  opis: '',
  bbox: bbox,
  mapa: PlikPaczki(plik: '$id.pmtiles', rozmiar: 1, sha256: ''),
  // szlaków w plikach tego testu nie ma (każdy kafelek szlaków: 204)
  szlaki: PlikPaczki(plik: '$id-szlaki.pmtiles', rozmiar: 1, sha256: ''),
  rd5: const [],
);

/// Atrapa sieci: Worker z plikami regionów (Range) i API mapy online.
class _Siec {
  _Siec(this.pliki);

  final Map<String, Uint8List> pliki;

  /// Zwraca true dla zapytań, które mają się zerwać (jak utracone połączenie w komórce).
  bool Function(http.Request z) zerwij = (_) => false;

  /// Kod odpowiedzi Workera zamiast pliku (np. 502), null = normalnie.
  int? bladWorkera;
  bool zalogowany = true;
  final zapytania = <String>[];

  late final klient = MockClient((z) async {
    zapytania.add(z.url.path);
    if (zerwij(z)) throw http.ClientException('Connection reset by peer', z.url);
    if (bladWorkera case final kod?) return http.Response('', kod);
    if (z.headers['Authorization'] != 'Bearer t') return http.Response('', 401);
    final sciezka = z.url.path.substring(1);
    if (sciezka.startsWith('protomaps/')) return http.Response('', 404); // tu API nie ma kafelków
    final plik = pliki[sciezka];
    if (plik == null) return http.Response('', 404);
    final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(z.headers['Range'] ?? '');
    if (m == null) return http.Response.bytes(plik, 200);
    final od = int.parse(m[1]!), doBajtu = int.parse(m[2]!).clamp(0, plik.length - 1);
    return http.Response.bytes(plik.sublist(od, doBajtu + 1), 206);
  });
}

void main() {
  late Directory tmp;
  late _Siec siec;
  late Magazyn magazyn;
  late Mozaika mozaika;
  late HttpClient http_;

  // „zdalny”: region niepobrany (z serwera), „lok”: region pobrany do telefonu
  final zdalny = _region('zdalny', [17.0, 48.0, 24.0, 52.0]);
  final lok = _region('lok', [16.0, 49.0, 18.0, 50.0]);
  final katalog = Katalog(
    wersja: 1,
    wydanie: 't',
    format: 3,
    daneOsm: '2026-12-01',
    styl: const PlikPaczki(plik: 'styl.json', rozmiar: 1, sha256: ''),
    rd5Zrodlo: '',
    regiony: [zdalny, lok],
  );
  // widok „z daleka” jak na zrzutach: z7 od Krakowa po Tarnów i kawałek z8
  final kafleZdalne = {
    for (var x = 70; x <= 72; x++)
      for (var y = 42; y <= 44; y++) (7, x, y): 'zdalny 7/$x/$y',
    (8, 142, 86): 'zdalny 8/142/86',
  };

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('serwer_kafli');
    final katalogTel = tmp.path.replaceAll(r'\', '/');
    Directory('$katalogTel/mapy').createSync(recursive: true);
    File('$katalogTel/mapy/lok.pmtiles').writeAsBytesSync(_pmtiles({(7, 69, 43): 'lok 7/69/43'}));
    File('$katalogTel/zasoby/glify/NotoSans-Regular/0-255.pbf')
      ..createSync(recursive: true)
      ..writeAsStringSync('glify 0-255');
    File('$katalogTel/tajne.pbf').writeAsStringSync('nie dla mapy');
    siec = _Siec({'zdalny.pmtiles': _pmtiles(kafleZdalne)});
    magazyn = Magazyn(
      katalogTel,
      token: () async => siec.zalogowany ? 't' : null,
      klient: siec.klient,
      adres: Uri.parse('https://dane.test/'),
    );
    mozaika = Mozaika(
      katalog,
      lokalny: magazyn.lokalny,
      online: const KafleOnline(protomaps: 'https://dane.test/protomaps'),
    );
    http_ = HttpClient();
  });

  tearDown(() {
    http_.close(force: true);
    tmp.deleteSync(recursive: true);
  });

  Future<SerwerKafli> serwer({Duration przerwa = const Duration(hours: 1)}) async {
    final s = await SerwerKafli.osobny(magazyn, przerwaPoBledzie: przerwa);
    addTearDown(s.zamknij);
    return s..mozaika = mozaika;
  }

  /// Zapytanie jak z MapLibre: (kod HTTP, treść).
  Future<(int, String)> pobierz(SerwerKafli s, Warstwa w, int z, int x, int y) async {
    final adres = s.szablon(w).replaceFirst('{z}', '$z').replaceFirst('{x}', '$x').replaceFirst('{y}', '$y');
    final odp = await (await http_.getUrl(Uri.parse(adres))).close();
    return (odp.statusCode, await utf8.decodeStream(odp));
  }

  test('kafelek regionu z serwera i z telefonu: 200 z treścią', () async {
    final s = await serwer();
    expect(await pobierz(s, Warstwa.mapa, 7, 71, 43), (200, 'zdalny 7/71/43'));
    expect(await pobierz(s, Warstwa.mapa, 7, 69, 43), (200, 'lok 7/69/43'));
  });

  test('kafelka naprawdę nie ma (ani w plikach, ani online): 204', () async {
    final s = await serwer();
    expect((await pobierz(s, Warstwa.mapa, 7, 60, 40)).$1, HttpStatus.noContent);
    // w obrębie regionu, ale plik go nie ma i API też nie
    expect((await pobierz(s, Warstwa.mapa, 9, 284, 172)).$1, HttpStatus.noContent);
  });

  test('zerwane połączenie: 503 (MapLibre ponowi), nie pusty 204; po powrocie sieci 200', () async {
    final s = await serwer(przerwa: const Duration(milliseconds: 50));
    siec.zerwij = (_) => true;
    expect((await pobierz(s, Warstwa.mapa, 7, 71, 43)).$1, HttpStatus.serviceUnavailable);
    siec.zerwij = (_) => false;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(await pobierz(s, Warstwa.mapa, 7, 71, 43), (200, 'zdalny 7/71/43'));
  });

  test('w przerwie po błędzie sieci: kafelki z serwera 503 bez pytania sieci, z telefonu 200', () async {
    final s = await serwer();
    siec.zerwij = (_) => true;
    expect((await pobierz(s, Warstwa.mapa, 7, 71, 43)).$1, HttpStatus.serviceUnavailable);
    siec.zerwij = (_) => false;
    final ile = siec.zapytania.length;
    // to dawniej było 204, czyli pusta plama na mapie aż do wyrzucenia kafelka z pamięci
    expect((await pobierz(s, Warstwa.mapa, 7, 72, 42)).$1, HttpStatus.serviceUnavailable);
    expect((await pobierz(s, Warstwa.mapa, 8, 142, 86)).$1, HttpStatus.serviceUnavailable);
    expect(siec.zapytania.length, ile, reason: 'w przerwie serwer nie czeka na sieć');
    expect(await pobierz(s, Warstwa.mapa, 7, 69, 43), (200, 'lok 7/69/43'));
  });

  test('błąd Workera (502): 503, nie pusty kafelek', () async {
    final s = await serwer();
    siec.bladWorkera = 502;
    expect((await pobierz(s, Warstwa.mapa, 7, 71, 43)).$1, HttpStatus.serviceUnavailable);
    siec.bladWorkera = null;
    expect(await pobierz(s, Warstwa.mapa, 7, 71, 43), (200, 'zdalny 7/71/43'));
  });

  test('bez logowania: 204 bez zapytań do sieci (nie ponawiamy bez końca), pobrany region działa', () async {
    final s = await serwer();
    siec.zalogowany = false;
    expect((await pobierz(s, Warstwa.mapa, 7, 71, 43)).$1, HttpStatus.noContent);
    expect(siec.zapytania, isEmpty);
    expect(await pobierz(s, Warstwa.mapa, 7, 69, 43), (200, 'lok 7/69/43'));
  });

  test('widok z daleka jak w MapLibre: co piąte połączenie zerwane, po ponowieniach cała mapa', () async {
    final s = await serwer(przerwa: const Duration(milliseconds: 20));
    var n = 0;
    siec.zerwij = (_) => ++n % 5 == 0;
    // MapLibre Native: 204 to pusty kafelek na stałe, 5xx – ponowienie po chwili
    Future<(int, String)> jakMapLibre(int z, int x, int y) async {
      for (var proba = 0; ; proba++) {
        final w = await pobierz(s, Warstwa.mapa, z, x, y);
        if (w.$1 != HttpStatus.serviceUnavailable || proba >= 20) return w;
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
    }

    final wyniki = await Future.wait([
      for (final (z, x, y) in kafleZdalne.keys) jakMapLibre(z, x, y).then((w) => ((z, x, y), w)),
    ]);
    for (final ((z, x, y), (kod, tresc)) in wyniki) {
      expect((kod, tresc), (200, 'zdalny $z/$x/$y'), reason: 'kafelek $z/$x/$y');
    }
    expect(n, greaterThan(kafleZdalne.length), reason: 'część połączeń naprawdę się zerwała');
  });

  test('mapa wzdłuż trasy: po błędzie Workera kafelek zostaje do pobrania, a nie zapisany pusty', () async {
    final s = await serwer();
    final pas = MapaTrasyOffline(tmp.path.replaceAll(r'\', '/'));
    siec.bladWorkera = 502;
    final postep = await pas
        .pobierz([(Warstwa.mapa, (7, 71, 43))], zrodlo: (w, z, x, y) => s.kafelek(mozaika, w, z, x, y, bladSieci: true))
        .last;
    expect(postep.brak, 1);
    expect(pas.kafelek(Warstwa.mapa, 7, 71, 43), isNull, reason: 'pusty plik znaczyłby „tu nic nie ma” na zawsze');
    siec.bladWorkera = null;
    await pas
        .pobierz([(Warstwa.mapa, (7, 71, 43))], zrodlo: (w, z, x, y) => s.kafelek(mozaika, w, z, x, y, bladSieci: true))
        .last;
    expect(utf8.decode(pas.kafelek(Warstwa.mapa, 7, 71, 43)!), 'zdalny 7/71/43');
  });

  // Wersja 0.0.23 i starsze: glify przez file://, a MapLibre Native brak pliku zakresu (np. cyrylicy)
  // traktuje jako błąd i nie rysuje kafelków z takimi nazwami – z daleka biała mapa, w Beskidzie
  // Niskim mapa bez podkładu. Przez serwer brak zakresu to pusta odpowiedź, a nie błąd.
  group('glify', () {
    Future<(int, String)> glif(SerwerKafli s, String fonty, String zakres) async {
      final adres = '${s.adresGlifow}/${Uri.encodeComponent(fonty)}/$zakres';
      final odp = await (await http_.getUrl(Uri.parse(adres))).close();
      return (odp.statusCode, await utf8.decodeStream(odp));
    }

    test('jest zakres: 200 z plikiem; brak zakresu albo fontu: 204 (pusty), nie błąd', () async {
      final s = await serwer();
      expect(await glif(s, 'NotoSans-Regular', '0-255.pbf'), (200, 'glify 0-255'));
      expect((await glif(s, 'NotoSans-Regular', '1536-1791.pbf')).$1, HttpStatus.noContent);
      expect((await glif(s, 'Noto Sans Devanagari Regular v1', '0-255.pbf')).$1, HttpStatus.noContent);
      // kilka fontów naraz: pierwszy, który ma zakres
      expect(await glif(s, 'Brak,NotoSans-Regular', '0-255.pbf'), (200, 'glify 0-255'));
    });

    test('tylko pliki glifów: nic spoza katalogu glifów', () async {
      final s = await serwer();
      expect((await glif(s, '..', 'tajne.pbf')).$1, isNot(HttpStatus.ok));
      expect((await glif(s, '../..', 'tajne.pbf')).$1, isNot(HttpStatus.ok));
      expect((await glif(s, 'NotoSans-Regular', '..%2F..%2Ftajne.pbf')).$1, isNot(HttpStatus.ok));
    });

    test('w aplikacji są glify łacinki, greki i cyrylicy (nazwy przy granicach i łemkowskie)', () {
      final fonty = Directory('assets/mapa/glify').listSync().whereType<Directory>().toList();
      expect(fonty, isNotEmpty);
      for (final f in fonty) {
        for (final zakres in ['0-255', '256-511', '768-1023', '1024-1279']) {
          expect(File('${f.path}/$zakres.pbf').existsSync(), isTrue, reason: '${f.path}/$zakres.pbf');
        }
      }
    });
  });
}
