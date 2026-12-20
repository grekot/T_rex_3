import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../dane/magazyn.dart';
import 'plan.dart';
import 'trasa.dart';

class BladTrasy implements Exception {
  BladTrasy(this.komunikat);
  final String komunikat;
  @override
  String toString() => komunikat;
}

/// Miejsce, które trasa ma omijać (nogo BRoutera): środek, promień (m) i kara w jednostkach
/// kosztu BRoutera (≈ metry drogi). Z karą obszar nie jest zakazany: gdy obejścia nie ma,
/// trasa przez niego przejdzie.
typedef Omijanie = ({double lon, double lat, double promien, double kara});

/// Parametr `nogos` BRoutera: `lon,lat,promień,kara|…`.
String nogosBRoutera(List<Omijanie> omijaj) => [
      for (final o in omijaj)
        '${o.lon.toStringAsFixed(6)},${o.lat.toStringAsFixed(6)},${o.promien.round()},${o.kara.round()}',
    ].join('|');

/// Liczenie tras BRouterem: profilem pieszym górskim (`hiking-mountain`) albo rowerowym
/// (`trekking`, tryb Rowerem).
abstract class Trasownik {
  /// GeoJSON trasy z BRoutera dla punktów (lon, lat), profilu [profil] ([profilPieszy],
  /// [profilRowerowy]) i jego parametrów; [omijaj]: miejsca, które trasa ma obchodzić.
  /// Błędy zgłasza jako [BladTrasy].
  Future<String> geojson(
    List<(double, double)> punkty,
    Map<String, String> parametry, {
    List<Omijanie> omijaj = const [],
    String profil = profilPieszy,
  });

  /// [punkty]: (lon, lat) w kolejności start, punkty pośrednie, cel.
  ///
  /// Z unikaniem stromych liczy też tryby bardziej przywiązane do szlaków i zwraca
  /// najkrótszą trasę (patrz [trybyDoPorownania]). Błąd w dodatkowym trybie nie psuje wyniku.
  ///
  /// [szlakiRowerowe]: opcja „Szlaki rowerowe” (tylko dla trybu Rowerem, [parametryTrasy]).
  Future<Trasa> oblicz(
    List<(double, double)> punkty, {
    TrybTrasy tryb = TrybTrasy.szlakami,
    bool unikajStromych = false,
    bool szlakiRowerowe = true,
  }) async {
    final tryby = trybyDoPorownania(tryb, unikajStromych: unikajStromych);
    var najlepsza = await _jedna(punkty, tryby.first, unikajStromych, szlakiRowerowe);
    for (final t in tryby.skip(1)) {
      try {
        final inna = await _jedna(punkty, t, unikajStromych, szlakiRowerowe);
        if (inna.dlugosc < najlepsza.dlugosc) najlepsza = inna;
      } on BladTrasy {
        // zostaje wynik wybranego trybu
      }
    }
    return najlepsza;
  }

  /// Jedna trasa przez wszystkie punkty. Gdy zanim dojdzie do punktu „przez”, mija któryś
  /// z dalszych punktów (np. cel: tam i z powrotem do punktu za celem), odcinki liczy osobno
  /// i każe im omijać dalsze punkty – trasa idzie wtedy po kolei, choćby leśnymi drogami.
  Future<Trasa> _jedna(List<(double, double)> punkty, TrybTrasy tryb, bool unikajStromych, bool szlakiRowerowe) async {
    final parametry = parametryTrasy(tryb, unikajStromych: unikajStromych, szlakiRowerowe: szlakiRowerowe);
    final profil = tryb.profil, rowerem = tryb == TrybTrasy.rowerem;
    final trasa = Trasa.zGeojsonBRoutera(await geojson(punkty, parametry, profil: profil), rowerem: rowerem);
    final omijaj = omijanieNaOdcinkach(punkty, trasa);
    if (omijaj == null) return trasa;
    try {
      final czesci = <String>[];
      for (var k = 0; k < punkty.length - 1; k++) {
        final odcinek = [punkty[k], punkty[k + 1]];
        String? wynik;
        if (omijaj[k].isNotEmpty) {
          try {
            wynik = await geojson(odcinek, parametry, omijaj: omijaj[k], profil: profil);
          } on BladTrasy {
            // bez obejścia: ten odcinek jak dotąd
          }
        }
        czesci.add(wynik ?? await geojson(odcinek, parametry, profil: profil));
      }
      return Trasa.zGeojsonBRoutera(polaczGeojsonyBRoutera(czesci), rowerem: rowerem);
    } on BladTrasy {
      return trasa;
    }
  }
}

/// Promień miejsca wokół dalszego punktu, które wcześniejsze odcinki mają omijać (m).
const promienOmijania = 60.0;

/// Kara za wejście w to miejsce (≈ tyle metrów objazdu jest jeszcze lepsze niż przejście).
const karaOmijania = 10000.0;

/// Dla trasy przez ≥ 3 punkty: czy przed dojściem do któregoś punktu „przez” przechodzi obok
/// dalszego punktu (w promieniu [promienOmijania])? Jeśli tak, zwraca dla każdego odcinka
/// (k → k+1) miejsca do omijania: dalsze punkty (k+2…), na trasie tam, gdzie BRouter je
/// przyciągnął. Pomija punkty leżące przy wcześniejszych (pętla: cel = start). Inaczej null.
List<List<Omijanie>>? omijanieNaOdcinkach(List<(double, double)> punkty, Trasa trasa) {
  final n = punkty.length;
  final r = trasa.punkty;
  if (n < 3 || r.length < 2) return null;
  // indeks punktu trasy przy każdym punkcie planu (start i cel: końce trasy)
  final idx = List<int>.filled(n, 0);
  idx[n - 1] = r.length - 1;
  for (var k = 1; k < n - 1; k++) {
    var najblizej = double.infinity;
    for (var i = 0; i < r.length; i++) {
      final d = odlegloscM(punkty[k].$2, punkty[k].$1, r[i].lat, r[i].lon);
      if (d < najblizej) {
        najblizej = d;
        idx[k] = i;
      }
    }
  }
  final s = [for (final i in idx) (r[i].lon, r[i].lat)];
  double odl((double, double) a, (double, double) b) => odlegloscM(a.$2, a.$1, b.$2, b.$1);
  // dalszy punkt j leży przy którymś z punktów 0…k (wtedy mijanie go jest w porządku)
  bool przyWczesniejszym(int j, int k) {
    for (var m = 0; m <= k; m++) {
      if (odl(s[j], s[m]) < 2 * promienOmijania) return true;
    }
    return false;
  }

  var problem = false;
  for (var k = 1; k < n - 1 && !problem; k++) {
    for (var j = k + 1; j < n && !problem; j++) {
      if (przyWczesniejszym(j, k)) continue;
      for (var i = 0; i < idx[k]; i++) {
        final a = (r[i].lon, r[i].lat), b = (r[i + 1].lon, r[i + 1].lat);
        if (odlegloscOdOdcinkaM(s[j], a, b) < promienOmijania) {
          problem = true;
          break;
        }
      }
    }
  }
  if (!problem) return null;
  return [
    for (var k = 0; k < n - 1; k++)
      [
        for (var j = k + 2; j < n; j++)
          if (!przyWczesniejszym(j, k + 1))
            (lon: s[j].$1, lat: s[j].$2, promien: promienOmijania, kara: karaOmijania),
      ],
  ];
}

/// Odległość punktu (lon, lat) od odcinka a–b, w metrach (rzut lokalny, dość dokładny do kilku km).
double odlegloscOdOdcinkaM((double, double) p, (double, double) a, (double, double) b) {
  const mNaStopien = 111320.0;
  final kx = mNaStopien * math.cos(p.$2 * math.pi / 180);
  final ax = (a.$1 - p.$1) * kx, ay = (a.$2 - p.$2) * mNaStopien;
  final bx = (b.$1 - p.$1) * kx, by = (b.$2 - p.$2) * mNaStopien;
  final dx = bx - ax, dy = by - ay;
  final dl2 = dx * dx + dy * dy;
  final t = dl2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / dl2).clamp(0.0, 1.0);
  final x = ax + t * dx, y = ay + t * dy;
  return math.sqrt(x * x + y * y);
}

/// Odcinki trasy z BRoutera (każdy osobny GeoJSON) sklejone w jeden, jak z jednego zapytania:
/// linia ze wszystkich współrzędnych (bez powtórzonego punktu na styku) i tabela `messages`
/// z jednym wierszem nagłówków.
String polaczGeojsonyBRoutera(List<String> czesci) {
  final wsp = <dynamic>[];
  final komunikaty = <dynamic>[];
  Map<String, dynamic>? pierwsza;
  for (final tekst in czesci) {
    final json = jsonDecode(tekst) as Map<String, dynamic>;
    final cechy = json['features'] as List;
    if (cechy.isEmpty) throw const FormatException('BRouter nie zwrócił trasy');
    final cecha = cechy.first as Map<String, dynamic>;
    pierwsza ??= cecha;
    final linia = (cecha['geometry'] as Map<String, dynamic>)['coordinates'] as List;
    wsp.addAll(wsp.isEmpty ? linia : linia.skip(1));
    final w = cecha['properties'];
    final k = w is Map ? w['messages'] : null;
    if (k is List && k.isNotEmpty) komunikaty.addAll(komunikaty.isEmpty ? k : k.skip(1));
  }
  final wlasciwosci = <String, dynamic>{
    ...?(pierwsza?['properties'] as Map<String, dynamic>?),
    if (komunikaty.isNotEmpty) 'messages': komunikaty,
  };
  return jsonEncode({
    'type': 'FeatureCollection',
    'features': [
      {
        'type': 'Feature',
        'properties': wlasciwosci,
        'geometry': {'type': 'LineString', 'coordinates': wsp},
      },
    ],
  });
}

/// Trasy offline w telefonie: BRouter jako biblioteka Java (Trasy.kt).
class BRouter extends Trasownik {
  BRouter(this.magazyn);

  static const _kanal = MethodChannel('pl.grekot.mapychodzone/trasy');
  final Magazyn magazyn;

  @override
  Future<String> geojson(
    List<(double, double)> punkty,
    Map<String, String> parametry, {
    List<Omijanie> omijaj = const [],
    String profil = profilPieszy,
  }) async {
    try {
      final wynik = await _kanal.invokeMethod<String>('oblicz', {
        'nogos': nogosBRoutera(omijaj),
        'segmenty': magazyn.segmenty,
        'profil': magazyn.plikProfilu(profil),
        'punkty': [
          for (final (lon, lat) in punkty) [lon, lat],
        ],
        'parametry': parametry,
        'czasMs': 60000,
      });
      return wynik!;
    } on PlatformException catch (e) {
      throw BladTrasy(opisBleduBRoutera(e.message ?? e.code));
    }
  }
}

/// Trasy w przeglądarce: publiczny serwer brouter.de z tymi samymi profilami
/// (`hiking-mountain`, `trekking`; kopie w assets/brouter) i tymi samymi parametrami.
/// Wymaga internetu; serwer zezwala na zapytania z innych stron (CORS).
class BRouterOnline extends Trasownik {
  BRouterOnline({http.Client? klient, this.przerwaPrzedPonowieniem = const Duration(seconds: 2)})
      : _klient = klient ?? http.Client();

  final http.Client _klient;

  /// Przerwa przed drugą próbą po chwilowym błędzie serwera ([bladTrwalyBRoutera]).
  final Duration przerwaPrzedPonowieniem;

  @override
  Future<String> geojson(
    List<(double, double)> punkty,
    Map<String, String> parametry, {
    List<Omijanie> omijaj = const [],
    String profil = profilPieszy,
  }) async {
    final adres = adresBRouteraOnline(punkty, parametry, omijaj: omijaj, profil: profil);
    // brouter.de przy wielu zapytaniach naraz (np. „Trasy z parkingów”) czasem odpowiada 400,
    // a to samo zapytanie chwilę później przechodzi: jedna powtórka
    for (var proba = 1;; proba++) {
      final http.Response odp;
      try {
        odp = await _klient.get(adres).timeout(const Duration(seconds: 60));
      } on Object {
        throw BladTrasy(bladBrakSerwera);
      }
      final tekst = utf8.decode(odp.bodyBytes, allowMalformed: true);
      if (odp.statusCode == 200) return tekst;
      if (proba >= 2 || bladTrwalyBRoutera(tekst)) throw BladTrasy(opisBleduBRoutera(tekst.trim()));
      await Future<void>.delayed(przerwaPrzedPonowieniem);
    }
  }
}

/// Błąd BRoutera, którego powtórka nie naprawi: punkt poza danymi albo brak przejścia.
bool bladTrwalyBRoutera(String komunikat) {
  final k = komunikat.toLowerCase();
  return k.contains('not mapped') ||
      k.contains('datafile') ||
      k.contains('segment') ||
      k.contains('no track found') ||
      k.contains('nie znaleziono');
}

/// Telefon: BRouter offline, gdy są pobrane dane tras dla punktów ([maDane]); inaczej, albo gdy
/// trasa wychodzi poza pobrane dane, publiczny serwer (wymaga internetu).
class TrasownikMieszany extends Trasownik {
  TrasownikMieszany(this.offline, this.online, this.maDane);

  final Trasownik offline;
  final Trasownik online;
  final bool Function(List<(double, double)> punkty) maDane;

  @override
  Future<String> geojson(
    List<(double, double)> punkty,
    Map<String, String> parametry, {
    List<Omijanie> omijaj = const [],
    String profil = profilPieszy,
  }) async {
    if (maDane(punkty)) {
      try {
        return await offline.geojson(punkty, parametry, omijaj: omijaj, profil: profil);
      } on BladTrasy catch (e) {
        if (e.komunikat != bladPozaDanymi) rethrow;
      }
    }
    try {
      return await online.geojson(punkty, parametry, omijaj: omijaj, profil: profil);
    } on BladTrasy catch (e) {
      if (e.komunikat != bladBrakSerwera) rethrow;
      throw BladTrasy('Tu nie ma pobranych danych tras, a bez internetu trasy nie policzę. '
          'Pobierz region w „Regionach map”.');
    }
  }
}

const bladPozaDanymi = 'Punkt leży poza pobranymi danymi tras.';
const bladBrakSerwera = 'Brak połączenia z serwerem tras (brouter.de).';

/// Zapytanie do brouter.de: parametry profilu jako `profile:nazwa=wartość`.
Uri adresBRouteraOnline(
  List<(double, double)> punkty,
  Map<String, String> parametry, {
  List<Omijanie> omijaj = const [],
  String profil = profilPieszy,
}) {
  final lonlaty = punkty.map((p) => '${p.$1},${p.$2}').join('|');
  final param = [
    'lonlats=$lonlaty',
    if (omijaj.isNotEmpty) 'nogos=${nogosBRoutera(omijaj)}',
    'profile=$profil',
    'alternativeidx=0',
    'format=geojson',
    for (final e in parametry.entries) 'profile:${e.key}=${e.value}',
  ].join('&');
  return Uri.parse('https://brouter.de/brouter?$param');
}

/// Komunikaty BRoutera po angielsku → zrozumiały opis.
String opisBleduBRoutera(String komunikat) {
  final k = komunikat.toLowerCase();
  if (k.contains('not mapped') || (k.contains('datafile') && k.contains('not found')) || k.contains('segment')) {
    return bladPozaDanymi;
  }
  if (k.contains('no track found') || k.contains('nie znaleziono')) {
    return 'Nie da się przejść ani przejechać między tymi punktami po drogach i ścieżkach z mapy.';
  }
  if (k.contains('timeout') || k.contains('operation killed')) {
    return 'Liczenie trasy trwało za długo. Spróbuj z punktem pośrednim.';
  }
  if (k.trim().isEmpty) return 'Serwer tras nie policzył trasy (błąd bez opisu). Spróbuj ponownie.';
  return 'Nie udało się wyznaczyć trasy: $komunikat';
}
