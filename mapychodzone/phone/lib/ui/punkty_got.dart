import 'package:flutter/material.dart';

import '../trasa/got.dart';
import '../trasa/plan.dart';
import '../trasa/trasa.dart';
import '../wedrowki/slad.dart';

/// Punkty GOT trasy z panelu: po odcinkach między przystankami (gdy są), inaczej cała trasa.
/// Null poza górami, w których GOT liczy wycieczki, i dla trasy rowerowej (GOT to odznaka piesza).
PunktyGot? punktyGotTrasy(Trasa trasa, List<Odcinek> odcinki, {String Function(Odcinek)? opis}) {
  if (trasa.rowerem) return null;
  if (!trasaWObszarzeGot([for (final p in trasa.punkty) (p.lat, p.lon)])) return null;
  if (odcinki.length < 2) return PunktyGot.calosc(trasa.dlugosc, trasa.podejscia);
  return PunktyGot([
    for (final (i, o) in odcinki.indexed)
      OdcinekGot(opis: opis?.call(o) ?? 'Odcinek ${i + 1}', dlugosc: o.dlugosc, podejscia: o.podejscia),
  ]);
}

/// „ok. 23 pkt GOT” z ikoną odznaki; dotknięcie otwiera wyjaśnienie z rozbiciem na odcinki.
class LiczbaGot extends StatelessWidget {
  const LiczbaGot(this.got, {super.key, this.tytul = 'Trasa'});

  final PunktyGot got;
  final String tytul;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Szacunek wg regulaminu GOT PTTK. Dotknij, aby zobaczyć szczegóły',
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => pokazPunktyGot(context, got, tytul: tytul),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.military_tech_outlined, size: 18),
            const SizedBox(width: 4),
            Text(got.krotko, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(width: 2),
            Icon(Icons.info_outline, size: 14, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// „12,4 km → 12 pkt · podejścia 650 m → 7 pkt”: jeden wiersz tabeli.
String opisOdcinkaGot(OdcinekGot o) =>
    '${opisDlugosci(o.dlugosc)} → ${o.zaKm} pkt · podejścia ${o.podejscia.round()} m → ${o.zaPodejscia} pkt';

/// Okno z wyjaśnieniem: rozbicie na odcinki (albo dni), zasada z regulaminu, limit dzienny,
/// góry za granicą i normy odznak.
Future<void> pokazPunktyGot(BuildContext context, PunktyGot got, {String tytul = 'Trasa'}) {
  final teksty = Theme.of(context).textTheme;
  final kolory = Theme.of(context).colorScheme;
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.military_tech_outlined),
      title: Text('${got.krotko}\n(szacunek wg regulaminu)', textAlign: TextAlign.center, style: teksty.titleLarge),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Text(tytul, style: teksty.labelLarge),
            for (final o in got.odcinki)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (got.odcinki.length > 1 || got.dniami) Text(o.opis, style: teksty.bodyMedium),
                        Text(opisOdcinkaGot(o), style: teksty.bodySmall),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    got.dniami && o.punkty > gotNaDzien ? '$gotNaDzien pkt*' : '${o.punkty} pkt',
                    style: teksty.titleSmall,
                  ),
                ],
              ),
            if (got.ponadLimit)
              Text(
                got.dniami
                    ? '* Za jeden dzień zalicza się najwyżej $gotNaDzien pkt (§ 6 pkt 3).'
                    : 'Za jeden dzień zalicza się najwyżej $gotNaDzien pkt (§ 6 pkt 3). '
                          'Przejście w jeden dzień da więc $gotNaDzien pkt, w kilka dni – więcej.',
                style: teksty.bodySmall?.copyWith(color: kolory.error),
              ),
            const Divider(),
            Text(
              'Liczone jak dla tras spoza oficjalnego wykazu (regulamin GOT PTTK od 1.01.2026, § 6 pkt 2): '
              '1 pkt za każdy km i 1 pkt za każde 100 m sumy podejść, w górę od 0,5 km i od 50 m. '
              'Każdy odcinek zaokrąglany osobno, jak przy wpisie do książeczki.',
              style: teksty.bodySmall,
            ),
            Text(
              'To szacunek: trasy z wykazu „Tras punktowanych do GOT PTTK” mają własną punktację '
              '(mapki w wydawnictwie COTG PTTK), a podejścia z modelu terenu i GPS różnią się od mapy. '
              'Wiążąca jest punktacja w książeczce, potwierdzona przez przodownika.',
              style: teksty.bodySmall,
            ),
            Text(
              'Za granicą regulamin uznaje Sudety i Karpaty w Czechach, na Słowacji, w Niemczech i na Ukrainie, '
              'punktowane tak samo z km i podejść (§ 7, § 18 pkt 4; punktacja części tras na cotg.pttk.pl). '
              'Takie punkty to najwyżej połowa normy popularnej i małych GOT. Aplikacja pokazuje punkty '
              'w górach Polski, Czech i Słowacji.',
              style: teksty.bodySmall,
            ),
            Text(
              'Normy: ${[for (final e in normyGot.entries) '${e.key} ${e.value}'].join(', ')} pkt.',
              style: teksty.bodySmall,
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Zamknij'))],
    ),
  );
}

/// Wiersz „ok. 23 pkt GOT (szacunek wg regulaminu)” na karcie wędrówki; null poza górami GOT.
Widget? wierszGotWedrowki(BuildContext context, Wedrowka wedrowka) {
  final got = punktyGotWedrowki(wedrowka.punkty);
  if (got == null) return null;
  return InkWell(
    onTap: () => pokazPunktyGot(context, got, tytul: wedrowka.nazwa),
    child: Text(
      '${got.krotko} (szacunek wg regulaminu)',
      style: Theme.of(context).textTheme.bodySmall?.copyWith(decoration: TextDecoration.underline),
    ),
  );
}
