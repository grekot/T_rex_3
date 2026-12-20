import 'package:flutter/material.dart';

import '../mapa/punkty_nazwane.dart';
import '../trasa/brouter.dart';
import '../trasa/trasa.dart';
import '../trasa/trasy_na_szczyt.dart';

/// Okno „Trasy z parkingów”: liczy trasy z najbliższych parkingów na szczyt i pokazuje je
/// w trzech wersjach. Dotknięcie trasy zamyka okno z nią (mapa pokaże ją w panelu trasy).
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
  Map<WariantTrasy, List<TrasaZParkingu>>? _warianty;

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
    if (mounted) setState(() => _warianty = wybierzWarianty(trasy));
  }

  @override
  Widget build(BuildContext context) {
    final styl = Theme.of(context).textTheme;
    final s = widget.szczyt;
    final warianty = _warianty;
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
            Text('Liczę trasy z ${_liczbaParkingow(widget.parkingi.length)}…'),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: _wszystkie == 0 ? null : _zrobione / _wszystkie),
          ],
        ),
      );
    } else if (warianty.values.every((l) => l.isEmpty)) {
      tresc = const Padding(
        padding: EdgeInsets.all(16),
        child: Text('Nie udało się wyznaczyć trasy z żadnego parkingu.'),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
              child: Text(
                'Z najbliższych parkingów przy szlakach, w jedną stronę (z parkingu na szczyt).',
                style: styl.bodySmall,
              ),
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
          Text(t.unikajStromych ? 'bez stromych podejść' : t.tryb.etykieta),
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
