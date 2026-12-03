import 'prognoza.dart';
import 'punkty_pogody.dart';

enum RodzajOstrzezenia { burza, wiatr, zmrok }

class OstrzezeniePogody {
  const OstrzezeniePogody(this.rodzaj, this.tekst);
  final RodzajOstrzezenia rodzaj;
  final String tekst;

  @override
  String toString() => tekst;
}

/// Porywy wiatru, od których ostrzegamy (km/h): na grani i odsłoniętym szczycie trudno ustać.
const progPorywow = 60.0;

/// Ostrzeżenia dla wędrówki rozpoczętej o [start]:
/// - **burza** w którymkolwiek punkcie w czasie całej wędrówki (burze są lokalne i trudno trafić
///   w godzinę, więc patrzymy szerzej niż na chwilę przejścia),
/// - **silny wiatr**: porywy od [progPorywow] km/h w punkcie w godzinie przejścia (±1 h),
/// - **zmrok**: dojście do końca trasy po zachodzie słońca.
///
/// [prognozy] w tej samej kolejności co [punkty].
List<OstrzezeniePogody> ostrzezeniaPogody({
  required List<PunktPogody> punkty,
  required List<PrognozaMiejsca> prognozy,
  required DateTime start,
}) {
  if (punkty.isEmpty || prognozy.length != punkty.length) return const [];
  final wynik = <OstrzezeniePogody>[];
  final koniec = start.add(punkty.last.poCzasie);

  // burza
  DateTime? pierwsza, ostatnia;
  final gdzieBurza = <String>[];
  for (var i = 0; i < punkty.length; i++) {
    final burzowe = prognozy[i].wOknie(start, koniec).where((g) => g.burza).toList();
    if (burzowe.isEmpty) continue;
    if (!gdzieBurza.contains(punkty[i].nazwa)) gdzieBurza.add(punkty[i].nazwa);
    for (final g in burzowe) {
      if (pierwsza == null || g.czas.isBefore(pierwsza)) pierwsza = g.czas;
      if (ostatnia == null || g.czas.isAfter(ostatnia)) ostatnia = g.czas;
    }
  }
  if (pierwsza != null) {
    final kiedy = pierwsza == ostatnia ? 'ok. ${godzina(pierwsza)}' : 'ok. ${godzina(pierwsza)}–${godzina(ostatnia!)}';
    wynik.add(
      OstrzezeniePogody(
        RodzajOstrzezenia.burza,
        'Burza w czasie wędrówki, $kiedy (${gdzieBurza.join(', ')}). Na grani i szczycie to groźne: '
        'zejdź niżej przed burzą, wyjdź wcześniej albo wybierz inny dzień.',
      ),
    );
  }

  // wiatr
  ({double porywy, PunktPogody punkt, DateTime czas})? najsilniej;
  for (var i = 0; i < punkty.length; i++) {
    final t = start.add(punkty[i].poCzasie);
    for (final g in prognozy[i].wOknie(t.subtract(const Duration(hours: 1)), t.add(const Duration(hours: 1)))) {
      final p = g.porywy;
      if (p == null || p < progPorywow) continue;
      if (najsilniej == null || p > najsilniej.porywy) najsilniej = (porywy: p, punkt: punkty[i], czas: g.czas);
    }
  }
  if (najsilniej != null) {
    wynik.add(
      OstrzezeniePogody(
        RodzajOstrzezenia.wiatr,
        'Silny wiatr: porywy do ${najsilniej.porywy.round()} km/h (${najsilniej.punkt.nazwa}, ok. '
        '${godzina(najsilniej.czas)}). Na grani i odsłoniętym szczycie trudno ustać.',
      ),
    );
  }

  // zmrok na końcu trasy: zachód słońca w dniu wyjścia (dojście po północy też jest po nim)
  final slonce = prognozy.last.slonceW(start);
  if (slonce != null && koniec.isAfter(slonce.zachod)) {
    final poNocy = koniec.day != start.day ? ' następnego dnia' : '';
    wynik.add(
      OstrzezeniePogody(
        RodzajOstrzezenia.zmrok,
        'Dojdziesz do końca trasy ok. ${godzina(koniec)}$poNocy, po zachodzie słońca '
        '(${godzina(slonce.zachod)}). Wyjdź wcześniej albo weź czołówkę.',
      ),
    );
  }
  return wynik;
}

/// „8:05”.
String godzina(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
