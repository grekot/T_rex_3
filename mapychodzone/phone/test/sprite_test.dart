import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// Ikony, których używa styl z repozytorium danych (narzedzia/styl.mjs: pois_miejscowe,
/// cmentarze_wzor) od 4.12.2026; dokłada je tool/ikony_mapy.py.
const ikonyStylu = [
  'kosciol',
  'cmentarz',
  'kapliczka',
  'krzyz',
  'nocleg',
  'apteka',
  'bus_stop',
  'cmentarz_wzor',
  'peak',
];

void main() {
  for (final (plik, mnoznik) in [('light.json', 1), ('light@2x.json', 2)]) {
    test('sprite $plik ma ikony stylu i mieści je w obrazku', () {
      final opis = jsonDecode(File('assets/mapa/sprite/$plik').readAsStringSync()) as Map<String, dynamic>;
      final png = File('assets/mapa/sprite/${plik.replaceAll('.json', '.png')}').readAsBytesSync();
      // szerokość i wysokość z nagłówka PNG (IHDR)
      final szer = ByteData.sublistView(png, 16, 20).getUint32(0);
      final wys = ByteData.sublistView(png, 20, 24).getUint32(0);
      for (final nazwa in ikonyStylu) {
        final i = opis[nazwa] as Map<String, dynamic>?;
        expect(i, isNotNull, reason: nazwa);
        expect(i!['pixelRatio'], mnoznik, reason: nazwa);
        expect((i['x'] as int) + (i['width'] as int), lessThanOrEqualTo(szer), reason: nazwa);
        expect((i['y'] as int) + (i['height'] as int), lessThanOrEqualTo(wys), reason: nazwa);
      }
    });
  }
}
