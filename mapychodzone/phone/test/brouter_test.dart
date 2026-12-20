import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mapychodzone/trasa/brouter.dart';
import 'package:mapychodzone/trasa/plan.dart';
import 'package:mapychodzone/trasa/trasa.dart';

/// Udawany BRouter: zwraca zadane linie dla zadanych punktów i zapisuje zapytania.
class _Udawany extends Trasownik {
  _Udawany(this.trasy);

  final List<(double, double)> Function(List<(double, double)> punkty, List<Omijanie> omijaj) trasy;
  final zapytania = <(List<(double, double)>, List<Omijanie>)>[];

  /// Profil i parametry każdego zapytania (tryb Rowerem: `trekking`).
  final profile = <(String, Map<String, String>)>[];

  @override
  Future<String> geojson(
    List<(double, double)> punkty,
    Map<String, String> parametry, {
    List<Omijanie> omijaj = const [],
    String profil = profilPieszy,
  }) async {
    zapytania.add((punkty, omijaj));
    profile.add((profil, parametry));
    return jsonEncode({
      'type': 'FeatureCollection',
      'features': [
        {
          'type': 'Feature',
          'properties': {
            'messages': [
              ['Distance', 'WayTags'],
              ['10', 'highway=path'],
            ],
          },
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              for (final (lon, lat) in trasy(punkty, omijaj)) [lon, lat, 500],
            ],
          },
        },
      ],
    });
  }
}

void main() {
  // start, cel na szczycie i punkt „przez” za celem (ok. 400 m dalej)
  const start = (20.000, 49.600), cel = (20.010, 49.600), przez = (20.015, 49.601);
  const zaCelem = (20.0125, 49.6005), lesna = (20.007, 49.604);

  test('punkt „przez” za celem: najpierw do niego (omijając cel), potem do celu', () async {
    final b = _Udawany((p, omijaj) {
      if (p.length == 3) return [start, (20.005, 49.600), cel, zaCelem, przez, zaCelem, cel];
      if (p.first == start) return omijaj.isEmpty ? [start, cel, zaCelem, przez] : [start, lesna, przez];
      return [przez, zaCelem, cel];
    });
    final t = await b.oblicz([start, przez, cel]);
    // pierwsze zapytanie: cała trasa; potem dwa odcinki, pierwszy z omijaniem celu
    expect(b.zapytania.length, 3);
    final (odc1, om1) = b.zapytania[1];
    expect(odc1, [start, przez]);
    expect(om1.single.lon, cel.$1);
    expect(om1.single.lat, cel.$2);
    expect(om1.single.promien, promienOmijania);
    expect(b.zapytania[2].$2, isEmpty);
    final linia = [for (final p in t.punkty) (p.lon, p.lat)];
    expect(linia, [start, lesna, przez, zaCelem, cel]);
    // tabela komunikatów sklejona z jednym nagłówkiem
    expect(t.punkty.last.odStartu, greaterThan(0));
  });

  test('trasa po kolei: bez dodatkowych zapytań', () async {
    const naPolnoc = (20.008, 49.605);
    final b = _Udawany((p, _) => [start, (20.005, 49.603), naPolnoc, cel]);
    await b.oblicz([start, naPolnoc, cel]);
    expect(b.zapytania.length, 1);
  });

  test('pętla (cel = start): mijanie startu nie jest problemem', () async {
    final b = _Udawany((p, _) => [start, przez, cel, start]);
    await b.oblicz([start, przez, cel, start]);
    expect(b.zapytania.length, 1);
  });

  test('odcinek z omijaniem bez wyniku: zostaje zwykły odcinek', () async {
    final b = _Udawany((p, omijaj) {
      if (omijaj.isNotEmpty) throw BladTrasy('brak');
      if (p.length == 3) return [start, cel, przez, cel];
      return p.first == start ? [start, cel, przez] : [przez, cel];
    });
    final t = await b.oblicz([start, przez, cel]);
    expect([for (final p in t.punkty) (p.lon, p.lat)], [start, cel, przez, cel]);
  });

  test('zapytanie do brouter.de z miejscami do omijania', () {
    final u = adresBRouteraOnline(
      [start, cel],
      const {},
      omijaj: const [(lon: 20.01, lat: 49.6, promien: 60, kara: 10000)],
    );
    expect(u.queryParameters['nogos'], '20.010000,49.600000,60,10000');
    expect(adresBRouteraOnline([start, cel], const {}).queryParameters.containsKey('nogos'), isFalse);
  });

  test('odległość od odcinka', () {
    // 0,001° szerokości ≈ 111 m
    expect(odlegloscOdOdcinkaM((20.0, 49.601), (19.99, 49.6), (20.01, 49.6)), closeTo(111, 1));
    expect(odlegloscOdOdcinkaM((20.02, 49.6), (19.99, 49.6), (20.01, 49.6)), closeTo(odlegloscM(49.6, 20.01, 49.6, 20.02), 1));
  });

  test('tryb Rowerem: profil trekking, szlaki rowerowe według opcji, trasa z czasem jazdy', () async {
    final b = _Udawany((p, omijaj) => p);
    final t = await b.oblicz([start, cel], tryb: TrybTrasy.rowerem, unikajStromych: true);
    expect(b.profile.single.$1, 'trekking');
    expect(b.profile.single.$2, {'ignore_cycleroutes': '0', 'uphillcost': '80', 'uphillcutoff': '5'});
    expect(t.rowerem, isTrue);
    await b.oblicz([start, cel], tryb: TrybTrasy.rowerem, szlakiRowerowe: false);
    expect(b.profile.last.$1, 'trekking');
    expect(b.profile.last.$2, {'ignore_cycleroutes': '1'});
    // piesze tryby jak dotąd: profil górski, bez parametrów rowerowych i bez porównania z rowerem
    final p = await b.oblicz([start, cel], unikajStromych: true);
    expect(p.rowerem, isFalse);
    expect(b.profile.last.$1, 'hiking-mountain');
    expect(b.profile.last.$2.containsKey('ignore_cycleroutes'), isFalse);
  });

  test('zapytanie do brouter.de z profilem rowerowym', () {
    final u = adresBRouteraOnline([start, cel], const {'ignore_cycleroutes': '1'}, profil: profilRowerowy);
    expect(u.queryParameters['profile'], 'trekking');
    expect(u.queryParameters['profile:ignore_cycleroutes'], '1');
    expect(adresBRouteraOnline([start, cel], const {}).queryParameters['profile'], 'hiking-mountain');
  });

  test('brouter.de: chwilowy błąd 400 – jedna powtórka; „poza danymi” bez powtórki', () async {
    var zapytan = 0;
    final chwilowy = BRouterOnline(
      przerwaPrzedPonowieniem: Duration.zero,
      klient: MockClient((r) async => ++zapytan == 1 ? http.Response('', 400) : http.Response('{"ok":1}', 200)),
    );
    expect(await chwilowy.geojson([start, cel], const {}), '{"ok":1}');
    expect(zapytan, 2);

    zapytan = 0;
    final poza = BRouterOnline(
      przerwaPrzedPonowieniem: Duration.zero,
      klient: MockClient((r) async {
        zapytan++;
        return http.Response('position not mapped in existing datafile', 400);
      }),
    );
    await expectLater(poza.geojson([start, cel], const {}), throwsA(isA<BladTrasy>()));
    expect(zapytan, 1);
  });
}
