import 'dart:async';

import 'package:http/http.dart' as http;

import 'prognoza.dart';
import 'punkty_pogody.dart';

/// Brak połączenia z open-meteo (bez internetu, przekroczony czas). Ekran pokazuje komunikat, nie błąd.
class BrakSieciPogody implements Exception {
  const BrakSieciPogody();
  @override
  String toString() => 'Brak połączenia z internetem';
}

/// open-meteo odpowiedziało błędem albo czymś, czego nie umiemy odczytać.
class BladPogody implements Exception {
  const BladPogody(this.opis);
  final String opis;
  @override
  String toString() => opis;
}

/// Ile dni naprzód sięga prognoza open-meteo (dziś + 15).
const dniPrognozy = 16;

/// Prognoza godzinowa z open-meteo.com dla punktów trasy, jak w Planie Podróży: darmowe API bez klucza,
/// działa też z przeglądarki (CORS). Jedno zapytanie na wszystkie punkty (współrzędne po przecinku).
///
/// Wynik zostaje w pamięci na [waznosc] (30 min): ponowne otwarcie pogody dla tej samej trasy
/// i dnia nie pyta sieci.
class OpenMeteo {
  OpenMeteo({http.Client? klient}) : _klient = klient;

  final http.Client? _klient;

  static const waznosc = Duration(minutes: 30);
  static final Map<String, ({DateTime kiedy, List<PrognozaMiejsca> wynik})> _pamiec = {};

  /// Na potrzeby testów.
  static void wyczyscPamiec() => _pamiec.clear();

  /// Zmienne godzinowe: temperatura, odczuwalna, opad i szansa opadu, kod WMO, zachmurzenie,
  /// wiatr i porywy, widzialność, dzień/noc.
  static const zmienneGodzinowe =
      'temperature_2m,apparent_temperature,precipitation,precipitation_probability,'
      'weather_code,cloud_cover,wind_speed_10m,wind_gusts_10m,visibility,is_day';

  /// Adres zapytania: punkty, ich wysokość (open-meteo przelicza temperaturę na wysokość punktu,
  /// a nie siatki modelu, co w górach daje kilka stopni różnicy) i dni od [dzien] do [doDnia].
  static Uri adres(List<PunktPogody> punkty, DateTime dzien, DateTime doDnia) {
    String wsp(double v) => v.toStringAsFixed(4);
    String data(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final wysokosci = uzupelnijWysokosci([for (final p in punkty) p.wysokosc]);
    return Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': punkty.map((p) => wsp(p.lat)).join(','),
      'longitude': punkty.map((p) => wsp(p.lon)).join(','),
      if (wysokosci != null) 'elevation': wysokosci.map((h) => h.round()).join(','),
      'hourly': zmienneGodzinowe,
      'daily': 'sunrise,sunset',
      'timezone': 'auto',
      'start_date': data(dzien),
      'end_date': data(doDnia),
    });
  }

  /// Prognoza dla [punkty] (w tej samej kolejności) w dniu [dzien] i następnym (dojście po północy).
  Future<List<PrognozaMiejsca>> prognoza(List<PunktPogody> punkty, DateTime dzien, {DateTime? teraz}) async {
    if (punkty.isEmpty) return const [];
    final dzis = _data(teraz ?? DateTime.now());
    final od = _data(dzien);
    final ostatni = dzis.add(const Duration(days: dniPrognozy - 1));
    final nastepny = DateTime(od.year, od.month, od.day + 1);
    final uri = adres(punkty, od, nastepny.isAfter(ostatni) ? od : nastepny);
    final klucz = uri.toString();
    final zapisany = _pamiec[klucz];
    final chwila = teraz ?? DateTime.now();
    if (zapisany != null && chwila.difference(zapisany.kiedy) < waznosc) return zapisany.wynik;

    final http.Response odp;
    try {
      final klient = _klient;
      odp = await (klient == null ? http.get(uri) : klient.get(uri)).timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const BrakSieciPogody();
    } on http.ClientException {
      throw const BrakSieciPogody();
    }
    if (odp.statusCode != 200) {
      throw BladPogody('Serwer prognozy odpowiedział błędem ${odp.statusCode}.');
    }
    final List<PrognozaMiejsca> wynik;
    try {
      wynik = prognozyZOpenMeteo(odp.body);
    } on FormatException catch (e) {
      throw BladPogody('Nie udało się odczytać prognozy (${e.message}).');
    }
    if (wynik.length != punkty.length) {
      throw const BladPogody('Prognoza przyszła dla innej liczby punktów niż trasa.');
    }
    _pamiec.removeWhere((_, w) => chwila.difference(w.kiedy) >= waznosc);
    _pamiec[klucz] = (kiedy: chwila, wynik: wynik);
    return wynik;
  }

  static DateTime _data(DateTime t) => DateTime(t.year, t.month, t.day);
}

/// Wysokości do zapytania: brakujące uzupełnione najbliższą znaną (w kolejności punktów);
/// null, gdy trasa nie ma żadnej wysokości (wtedy open-meteo bierze swój model terenu 90 m).
List<double>? uzupelnijWysokosci(List<double?> wysokosci) {
  if (wysokosci.every((h) => h == null)) return null;
  return [for (var i = 0; i < wysokosci.length; i++) wysokosci[i] ?? _najblizszaZnana(wysokosci, i)];
}

double _najblizszaZnana(List<double?> w, int i) {
  for (var d = 1; d < w.length; d++) {
    if (i - d >= 0 && w[i - d] != null) return w[i - d]!;
    if (i + d < w.length && w[i + d] != null) return w[i + d]!;
  }
  return 0;
}
