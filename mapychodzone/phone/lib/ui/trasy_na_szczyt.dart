import 'package:flutter/material.dart';

import '../mapa/punkty_nazwane.dart';
import '../trasa/brouter.dart';
import '../trasa/trasa.dart';
import '../trasa/trasy_na_szczyt.dart';

/// Okno „Trasy z parkingów”: liczy trasy z najbliższych parkingów na szczyt i pokazuje je
/// w trzech wersjach, w jedną stronę, tam i z powrotem albo jako pętle (te liczone dopiero po
/// wybraniu). Dotknięcie trasy zamyka okno z nią (mapa pokaże ją w panelu trasy).
class OknoTrasNaSzczyt extends StatefulWidget {
  const OknoTrasNaSzczyt({super.key, required this.szczyt, required this.parkingi, required this.trasownik});

  final ObiektNaMapie szczyt;
  final List<ObiektNaMapie> parkingi;
  final Trasownik trasownik;

  @override
  State<OknoTrasNaSzczyt> createState() => _OknoTrasNaSzczytState();
}

class _OknoTrasNaSzczytState extends State<OknoTrasNaSzczyt> {
  int _zrobione = 0;
  int _wszystkie = 0;

  /// Z parkingu wraca się do auta, więc domyślnie tam i z powrotem.
  RodzajWycieczki _rodzaj = RodzajWycieczki.tamIZPowrotem;

  /// Drogi na szczyt (w jedną stronę); null = jeszcze liczone.
  List<TrasaZParkingu>? _wejscia;

  /// Pętle; null = jeszcze nie liczone.
  List<TrasaZParkingu>? _petle;
  bool _liczyPetle = false;

  @override
  void initState() {
    super.initState();
    if (widget.parkingi.isNotEmpty) _licz();
  }

  Future<void> _licz() async {
    final trasy = await policzTrasyNaSzczyt(
      widget.trasownik,
      widget.szczyt,
      widget.parkingi,
      postep: (z, w) {
        if (mounted) {
          setState(() {
            _zrobione = z;
            _wszystkie = w;
          });
        }
      },
      przerwij: () => !mounted,
    );
    if (!mounted) return;
    setState(() => _wejscia = trasy);
    if (_rodzaj == RodzajWycieczki.petla) await _liczPetle();
  }

  Future<void> _liczPetle() async {
    final wejscia = _wejscia;
    if (wejscia == null || _petle != null || _liczyPetle) return;
    setState(() {
      _liczyPetle = true;
      _zrobione = 0;
      _wszystkie = 0;
    });
    final petle = await policzPetle(
      widget.trasownik,
      widget.szczyt,
      wejscia,
      postep: (z, w) {
        if (mounted) {
          setState(() {
            _zrobione = z;
            _wszystkie = w;
          });
        }
      },
      przerwij: () => !mounted,
    );
    if (mounted) {
      setState(() {
        _petle = petle;
        _liczyPetle = false;
      });
    }
  }

  void _wybierz(RodzajWycieczki r) {
    setState(() => _rodzaj = r);
    if (r == RodzajWycieczki.petla) _liczPetle();
  }

  /// Wycieczki wybranego rodzaju; null = jeszcze liczone.
  List<TrasaZParkingu>? get _trasy => switch (_rodzaj) {
        RodzajWycieczki.wJednaStrone => _wejscia,
        RodzajWycieczki.tamIZPowrotem => _wejscia?.map((t) => t.tamIZPowrotem()).toList(),
        RodzajWycieczki.petla => _petle,
      };

  static const _opisRodzaju = {
    RodzajWycieczki.wJednaStrone: 'Z najbliższych parkingów przy szlakach na szczyt.',
    RodzajWycieczki.tamIZPowrotem: 'Z najbliższych parkingów przy szlakach na szczyt i tą samą drogą z powrotem.',
    RodzajWycieczki.petla: 'Na szczyt jedną drogą, z powrotem do tego samego parkingu inną.',
  };

  @override
  Widget build(BuildContext context) {
    final styl = Theme.of(context).textTheme;
    final s = widget.szczyt;
    final trasy = _trasy;
    final warianty = trasy == null ? null : wybierzWarianty(trasy);
    final Widget tresc;
    if (widget.parkingi.isEmpty) {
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
              _liczyPetle
                  ? 'Szukam zejścia inną drogą…'
                  : 'Liczę trasy z ${_liczbaParkingow(widget.parkingi.length)}…',
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: _wszystkie == 0 ? null : _zrobione / _wszystkie),
          ],
        ),
      );
    } else if (warianty.values.every((l) => l.isEmpty)) {
      tresc = Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          _rodzaj == RodzajWycieczki.petla && (_wejscia?.isNotEmpty ?? false)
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
              for (final t in warianty[w]!) _wiersz(t, w),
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
            if (widget.parkingi.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: SegmentedButton<RodzajWycieczki>(
                  segments: [
                    for (final r in RodzajWycieczki.values) ButtonSegment(value: r, label: Text(r.etykieta)),
                  ],
                  selected: {_rodzaj},
                  showSelectedIcon: false,
                  onSelectionChanged: (w) => _wybierz(w.single),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(_opisRodzaju[_rodzaj]!, style: styl.bodySmall),
            ),
            tresc,
          ],
        ),
      ),
    );
  }

  Widget _wiersz(TrasaZParkingu t, WariantTrasy w) {
    final p = t.parking, s = widget.szczyt;
    final odl = opisDlugosci(odlegloscM(s.lat, s.lon, p.lat, p.lon));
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
      title: Text('${p.nazwa} · $odl na ${kierunek(s.lat, s.lon, p.lat, p.lon)}'),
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
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.pop(context, t),
    );
  }

  static String _liczbaParkingow(int n) => switch (n) {
        1 => '1 parkingu',
        _ => '$n parkingów',
      };
}
