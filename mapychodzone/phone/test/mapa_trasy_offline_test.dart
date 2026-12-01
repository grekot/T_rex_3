import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mapychodzone/dane/katalog.dart';
import 'package:mapychodzone/dane/magazyn.dart';
import 'package:mapychodzone/dane/mapa_trasy_offline.dart';
import 'package:mapychodzone/dane/mozaika.dart';
import 'package:mapychodzone/dane/serwer_kafli.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('trasy_offline'));
  tearDown(() => tmp.deleteSync(recursive: true));

  // ok. 2,5 km w Tatrach (Kuźnice → Kalatówki)
  const trasa = [(19.981, 49.270), (19.975, 49.262), (19.968, 49.257)];

  test('pas wokół trasy: wszystkie warstwy i zoomy, brakujące po pobraniu znikają', () async {
    final o = MapaTrasyOffline(tmp.path);
    final kafle = o.kafle(trasa);
    final warstwy = {for (final (w, _) in kafle) w};
    expect(warstwy, {Warstwa.mapa, Warstwa.szlaki, Warstwa.poziomice, Warstwa.teren, Warstwa.szlakiOnline});
    final zoomyMapy = {for (final (w, k) in kafle) if (w == Warstwa.mapa) k.$1};
    expect(zoomyMapy, {8, 9, 10, 11, 12, 13, 14, 15});
    // krótka trasa: kilkadziesiąt kafelków, nie tysiące
    expect(kafle.length, inInclusiveRange(30, 200));
    expect(MapaTrasyOffline.szacowanyRozmiar(kafle), greaterThan(0));

    final pobrane = await o
        .pobierz(
          kafle,
          // co drugi kafelek pusty (np. bez poziomic), jeden bez sieci
          zrodlo: (w, z, x, y) async {
            if (w == Warstwa.teren && z == 8) throw BrakSieci('test');
            return (x + y).isEven ? Uint8List.fromList([1, 2, 3]) : null;
          },
        )
        .last;
    expect(pobrane.gotowe, kafle.length);
    expect(pobrane.brak, 1);
    final brak = o.brakujace(kafle);
    expect(brak.length, 1, reason: 'tylko kafelek bez sieci zostaje do pobrania');
    expect(brak.single.$1, Warstwa.teren);
    final (pliki, bajty) = await o.zajete();
    expect(pliki, kafle.length - 1);
    expect(bajty, greaterThan(0));
    await o.usunWszystkie();
    expect((await o.zajete()).$1, 0);
  });

  test('serwer kafelków bierze kafelek z pasa trasy przed regionami', () async {
    final magazyn = Magazyn(tmp.path);
    final o = magazyn.trasyOffline;
    final f = o.plikKafla(Warstwa.mapa, 15, 18202, 11278)..createSync(recursive: true);
    f.writeAsBytesSync([7, 7, 7]);
    o.plikKafla(Warstwa.szlaki, 14, 9101, 5639)
      ..createSync(recursive: true)
      ..writeAsBytesSync(const []);
    final serwer = await SerwerKafli.uruchom(magazyn);
    final m = Mozaika(
      const Katalog(
        wersja: 1,
        wydanie: 't',
        daneOsm: '2026-11-27',
        styl: PlikPaczki(plik: 'styl.json', rozmiar: 1, sha256: ''),
        rd5Zrodlo: '',
        regiony: [],
      ),
      lokalny: magazyn.lokalny,
    );
    expect(await serwer.kafelek(m, Warstwa.mapa, 15, 18202, 11278), [7, 7, 7]);
    // pusty plik w pasie: w tym miejscu nic nie ma
    expect(await serwer.kafelek(m, Warstwa.szlaki, 14, 9101, 5639), isNull);
    // poza pasem i bez regionów: brak
    expect(await serwer.kafelek(m, Warstwa.mapa, 15, 1, 1), isNull);
    // punkty regionu zapisane z trasą czyta Magazyn bez internetu
    await o.zapiszDane('tatry-punkty.geojson', '{"type":"FeatureCollection","features":[]}');
    expect(await magazyn.tekst('tatry-punkty.geojson'), contains('FeatureCollection'));
  });
}
