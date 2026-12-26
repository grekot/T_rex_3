import 'package:flutter/material.dart';

import '../mapa/punkty_nazwane.dart';
import '../trasa/trasa.dart';
import '../trasa/trasy_na_szczyt.dart';

/// Wybór z okna tras: podgląd na mapie z narysowaną trasą albo (null) same parkingi.
typedef PodgladTras = ({TrasaZParkingu? trasa});

/// „Parking Koninki · 1,00 km na pd.”: nazwa parkingu i gdzie leży względem szczytu.
String _opisParkingu(ObiektNaMapie s, ObiektNaMapie p) =>
    '${p.nazwa} · ${opisDlugosci(odlegloscM(s.lat, s.lon, p.lat, p.lon))} na ${kierunek(s.lat, s.lon, p.lat, p.lon)}';

/// Okno „Trasy z parkingów”: trasy z najbliższych parkingów na szczyt w trzech wersjach, w jedną
/// stronę, tam i z powrotem albo jako pętle (te liczone dopiero po wybraniu). Dotknięcie trasy
/// pokazuje ją na mapie w podglądzie, przycisk pokazuje na mapie same parkingi.
class OknoTrasNaSzczyt extends StatelessWidget {
  const OknoTrasNaSzczyt({super.key, required this.trasy});

  final TrasyZParkingow trasy;

  static const _opisRodzaju = {
    RodzajWycieczki.wJednaStrone: 'Z najbliższych parkingów przy szlakach na szczyt.',
    RodzajWycieczki.tamIZPowrotem: 'Z najbliższych parkingów przy szlakach na szczyt i tą samą drogą z powrotem.',
    RodzajWycieczki.petla: 'Na szczyt jedną drogą, z powrotem do tego samego parkingu inną.',
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: trasy, builder: (context, _) => _okno(context));

  Widget _okno(BuildContext context) {
    final styl = Theme.of(context).textTheme;
    final s = trasy.szczyt;
    final policzone = trasy.trasy;
    final warianty = policzone == null ? null : wybierzWarianty(policzone);
    final (zrobione, wszystkie) = trasy.postep;
    final Widget tresc;
    if (trasy.parkingi.isEmpty) {
      tresc = const Padding(
        padding: EdgeInsets.all(16),
        child: Text('W pobliżu szczytu (do 12 km) nie ma parkingów w danych pobranych regionów.'),
      );
    } else if (warianty == null) {
      tresc = Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              trasy.liczyPetle
                  ? 'Szukam zejścia inną drogą…'
                  : 'Liczę trasy z ${_liczbaParkingow(trasy.parkingi.length)}…',
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: wszystkie == 0 ? null : zrobione / wszystkie),
          ],
        ),
      );
    } else if (warianty.values.every((l) => l.isEmpty)) {
      tresc = Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          trasy.rodzaj == RodzajWycieczki.petla && trasy.jestWejscie
              ? 'Z żadnego parkingu nie wychodzi pętla: zejście inną drogą byłoby prawie tą samą trasą. '
                    'Wybierz „Tam i z powrotem”.'
              : 'Nie udało się wyznaczyć trasy z żadnego parkingu.',
        ),
      );
    } else {
      tresc = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final w in WariantTrasy.values)
            if (warianty[w]!.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(w.etykieta, style: styl.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
              ),
              for (final t in warianty[w]!) _wiersz(context, t, w),
            ],
        ],
      );
    }
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Text('Trasy na ${s.opis}', style: styl.titleLarge),
            ),
            if (trasy.parkingi.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: SegmentedButton<RodzajWycieczki>(
                  segments: [
                    for (final r in RodzajWycieczki.values) ButtonSegment(value: r, label: Text(r.etykieta)),
                  ],
                  selected: {trasy.rodzaj},
                  showSelectedIcon: false,
                  onSelectionChanged: (w) => trasy.wybierzRodzaj(w.single),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(_opisRodzaju[trasy.rodzaj]!, style: styl.bodySmall),
            ),
            if (policzone?.isNotEmpty ?? false)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: FilledButton.tonalIcon(
                  onPressed: () => Navigator.pop<PodgladTras>(context, (trasa: null)),
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Pokaż parkingi na mapie'),
                ),
              ),
            tresc,
          ],
        ),
      ),
    );
  }

  Widget _wiersz(BuildContext context, TrasaZParkingu t, WariantTrasy w) {
    final r = t.trasa;
    final liczby = [
      (opisDlugosci(r.dlugosc), w == WariantTrasy.najkrotsza),
      (opisCzasu(r.czas), w == WariantTrasy.najszybsza),
      ('↑ ${r.podejscia.round()} m', false),
      ('maks. ${t.nachylenie.round()} % na 100 m', w == WariantTrasy.najlagodniejsza),
    ];
    final styl = Theme.of(context).textTheme.bodyMedium;
    return ListTile(
      leading: const Icon(Icons.local_parking),
      title: Text(_opisParkingu(trasy.szczyt, t.parking)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                for (final (i, (tekst, wazne)) in liczby.indexed) ...[
                  if (i > 0) const TextSpan(text: ' · '),
                  TextSpan(text: tekst, style: wazne ? const TextStyle(fontWeight: FontWeight.bold) : null),
                ],
              ],
            ),
            style: styl,
          ),
          Text([
            if (t.rodzaj == RodzajWycieczki.petla) 'pętla',
            t.unikajStromych ? 'bez stromych podejść' : t.tryb.etykieta,
          ].join(' · ')),
        ],
      ),
      trailing: const Icon(Icons.map_outlined),
      onTap: () => Navigator.pop<PodgladTras>(context, (trasa: t)),
    );
  }

  static String _liczbaParkingow(int n) => switch (n) {
        1 => '1 parkingu',
        _ => '$n parkingów',
      };
}

/// Karta na dole mapy w podglądzie tras z parkingów. Bez wybranej trasy: podpowiedź, powrót do
/// listy i koniec podglądu. Z trasą: opis, inne trasy z tego parkingu i „Wybierz trasę”;
/// krzyżyk chowa trasę, a podgląd trwa dalej.
class KartaPodgladuTras extends StatelessWidget {
  const KartaPodgladuTras({
    super.key,
    required this.trasy,
    required this.wybrana,
    required this.onPokaz,
    required this.onWybierz,
    required this.onLista,
    required this.onZakoncz,
  });

  final TrasyZParkingow trasy;
  final TrasaZParkingu? wybrana;

  /// Pokaż trasę na mapie; null = schowaj pokazaną.
  final ValueChanged<TrasaZParkingu?> onPokaz;
  final VoidCallback onWybierz;
  final VoidCallback onLista;
  final VoidCallback onZakoncz;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Card(
          margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
            child: switch (wybrana) {
              final t? => _trasa(context, t),
              null => _parkingi(context),
            },
          ),
        ),
      );

  Widget _parkingi(BuildContext context) {
    final teksty = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Trasy na ${trasy.szczyt.opis}', style: teksty.titleMedium),
        const SizedBox(height: 2),
        Text('${trasy.rodzaj.etykieta}. Dotknij parkingu P na mapie, żeby zobaczyć trasę.', style: teksty.bodyMedium),
        const SizedBox(height: 4),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: 8,
          children: [
            TextButton.icon(onPressed: onLista, icon: const Icon(Icons.list), label: const Text('Lista tras')),
            TextButton.icon(onPressed: onZakoncz, icon: const Icon(Icons.close), label: const Text('Zakończ podgląd')),
          ],
        ),
      ],
    );
  }

  Widget _trasa(BuildContext context, TrasaZParkingu t) {
    final teksty = Theme.of(context).textTheme;
    final opcje = trasy.opcje(t.parking);
    final r = t.trasa;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(_opisParkingu(trasy.szczyt, t.parking), style: teksty.titleMedium)),
            IconButton(icon: const Icon(Icons.close), tooltip: 'Schowaj trasę', onPressed: () => onPokaz(null)),
          ],
        ),
        if (opcje.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final o in opcje)
                  ChoiceChip(
                    label: Text(_nazwaOpcji(o)),
                    selected: tasamaTrasa(o.trasa, t),
                    showCheckmark: false,
                    onSelected: (_) => onPokaz(o.trasa),
                  ),
              ],
            ),
          ),
        Text(
          '${opisDlugosci(r.dlugosc)} · ${opisCzasu(r.czas)} · ↑ ${r.podejscia.round()} m · ↓ ${r.zejscia.round()} m',
          style: teksty.titleSmall,
        ),
        Text('${t.rodzaj.etykieta} · najstromiej ${t.nachylenie.round()} % na 100 m', style: teksty.bodySmall),
        const SizedBox(height: 4),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: 8,
          children: [
            TextButton.icon(onPressed: onLista, icon: const Icon(Icons.list), label: const Text('Lista tras')),
            FilledButton.icon(onPressed: onWybierz, icon: const Icon(Icons.check), label: const Text('Wybierz trasę')),
          ],
        ),
      ],
    );
  }

  /// „Najkrótsza i najszybsza”: wersje, w których ta trasa jest najlepsza z tego parkingu.
  static String _nazwaOpcji(OpcjaTrasy o) {
    final nazwy = [
      for (final w in o.warianty)
        switch (w) {
          WariantTrasy.najkrotsza => 'najkrótsza',
          WariantTrasy.najszybsza => 'najszybsza',
          WariantTrasy.najlagodniejsza => 'najłagodniejsza',
        },
    ];
    final tekst = nazwy.length < 2 ? nazwy.join() : '${nazwy.sublist(0, nazwy.length - 1).join(', ')} i ${nazwy.last}';
    return tekst[0].toUpperCase() + tekst.substring(1);
  }
}
