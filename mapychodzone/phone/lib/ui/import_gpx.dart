import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../dane/mozaika.dart';
import '../dane/zrodlo.dart';
import '../teren/model_terenu.dart';
import '../teren/pmtiles.dart';
import '../teren/wysokosc_punktu.dart';
import '../trasa/gpx_import.dart';
import '../trasa/trasa.dart';
import '../wczytywanie/plik.dart';

export '../trasa/gpx_import.dart' show ImportGpx, PunktGpx;
export '../wczytywanie/plik.dart' show WybranyPlik, przestanSluchacOtwartychPlikow, sluchajOtwartychPlikow;

/// „Wczytaj GPX”: systemowe okno wyboru pliku (w przeglądarce `<input type=file>`).
/// Null, gdy nic nie wybrano; błąd otwarcia pokazuje w oknie.
Future<WybranyPlik?> wybierzPlikGpx(BuildContext context) async {
  try {
    return await wybierzPlik();
  } on PlatformException catch (e) {
    if (context.mounted) await _blad(context, 'Nie udało się otworzyć pliku: ${e.message ?? e.code}');
    return null;
  }
}

/// Odczyt pliku GPX i wysokości z modelu terenu, gdy plik ich nie ma. Błąd pokazuje w oknie
/// z wyjaśnieniem; null, gdy nic nie wczytano.
Future<ImportGpx?> wczytajTraseGpx(
  BuildContext context,
  WybranyPlik wybrany, {
  required Mozaika mozaika,
  required ZrodloDanych dane,
}) async {
  final postep = _pokazPostep(context);
  try {
    // okienko postępu ma się narysować, zanim duży plik zajmie wątek
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final odczytany = czytajGpxBajty(wybrany.bajty);
    final tam = await uzupelnijWysokosci(trasaZPliku(odczytany), _wysokosciZModelu(mozaika, dane));
    final start = tam.punkty.first;
    return importGpx(odczytany, tam, nazwaPliku: wybrany.nazwa, region: mozaika.regionW(start.lon, start.lat)?.id ?? '');
  } on BladGpx catch (e) {
    postep.zamknij();
    if (context.mounted) await _blad(context, e.komunikat, plik: wybrany.nazwa);
    return null;
  } on Object catch (e) {
    postep.zamknij();
    if (context.mounted) await _blad(context, 'Nie udało się wczytać pliku: $e', plik: wybrany.nazwa);
    return null;
  } finally {
    postep.zamknij();
  }
}

/// Komunikat po wczytaniu: długość, co dalej, uwagi o pliku.
String opisImportu(ImportGpx imp) {
  final t = imp.trasa.tam;
  final b = StringBuffer('Wczytano „${imp.trasa.nazwa}”: ${opisDlugosci(t.dlugosc)}');
  if (t.podejscia > 0) b.write(', ↑ ${t.podejscia.round()} m');
  b.write('. Zapisz ją, żeby była w „Moich trasach”.');
  for (final u in imp.uwagi) {
    b.write(' $u');
  }
  if (imp.punktyPoza.isNotEmpty) b.write(' Punkty z pliku z dala od trasy: ${imp.punktyPoza.length} (fioletowe znaczniki).');
  return b.toString();
}

/// Wysokość terenu z modelu regionu pod punktem (null poza regionami albo bez modelu).
Future<double?> Function(double, double) _wysokosciZModelu(Mozaika mozaika, ZrodloDanych dane) {
  final modele = <String, ModelTerenu?>{};
  return (lon, lat) async {
    final r = mozaika.regionW(lon, lat);
    final teren = r?.teren;
    if (r == null || teren == null) return null;
    final model = modele.putIfAbsent(r.id, () => ModelTerenu(PMTiles((od, dl) => dane.zakres(teren.plik, od, dl))));
    if (model == null) return null;
    try {
      return await wysokoscTerenu(model, lon, lat);
    } on Object {
      // np. brak pliku terenu na serwerze: dalej bez tego regionu
      modele[r.id] = null;
      return null;
    }
  };
}

Future<void> _blad(BuildContext context, String tekst, {String? plik}) => showDialog<void>(
  context: context,
  builder: (ctx) => AlertDialog(
    icon: const Icon(Icons.error_outline),
    title: Text(plik == null ? 'Nie wczytano trasy' : 'Nie wczytano „$plik”'),
    content: Text(tekst),
    actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
  ),
);

/// Okienko „Wczytuję…” (wysokości z modelu terenu w przeglądarce idą z sieci).
({void Function() zamknij}) _pokazPostep(BuildContext context) {
  var otwarte = true;
  final nawigator = Navigator.of(context);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [CircularProgressIndicator(), SizedBox(width: 20), Text('Wczytuję trasę…')]),
      ),
    ),
  );
  return (
    zamknij: () {
      if (!otwarte) return;
      otwarte = false;
      nawigator.pop();
    },
  );
}

// ---- znaczniki punktów `wpt` z dala od trasy ----

const _zrodlo = 'gpx-punkty';

/// Warstwa znaczników punktów z pliku GPX (fioletowe kółka z nazwą); raz, po wczytaniu stylu.
Future<void> dodajWarstwePunktowGpx(MapLibreMapController c) async {
  await c.addGeoJsonSource(_zrodlo, geojsonPunktowGpx(const []));
  await c.addCircleLayer(
    _zrodlo,
    'gpx-punkty-kolka',
    const CircleLayerProperties(
      circleRadius: 6,
      circleColor: '#8e24aa',
      circleStrokeColor: '#ffffff',
      circleStrokeWidth: 2,
    ),
    enableInteraction: false,
  );
  await c.addSymbolLayer(
    _zrodlo,
    'gpx-punkty-nazwy',
    const SymbolLayerProperties(
      textField: ['get', 'n'],
      textFont: ['NotoSans-Medium'],
      textSize: 12,
      textColor: '#6a1b9a',
      textHaloColor: '#ffffff',
      textHaloWidth: 1.5,
      textOffset: [0, 1.1],
      textAnchor: 'top',
      textOptional: true,
    ),
    enableInteraction: false,
  );
}

Future<void> ustawPunktyGpx(MapLibreMapController? c, List<PunktGpx> punkty) async {
  if (c == null) return;
  try {
    await c.setGeoJsonSource(_zrodlo, geojsonPunktowGpx(punkty));
  } on Object {
    // styl jeszcze bez warstwy (przed wczytaniem): punkty dojdą przy następnej zmianie
  }
}
