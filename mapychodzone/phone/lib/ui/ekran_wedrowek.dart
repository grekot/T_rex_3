import 'package:flutter/material.dart';

import '../trasa/got.dart';
import '../trasa/trasa.dart';
import '../wedrowki/magazyn_wedrowek.dart';
import '../wedrowki/slad.dart';
import 'punkty_got.dart';

/// Nagrane wędrówki (tylko w telefonie). Dotknięcie wędrówki pokazuje ślad na mapie.
class EkranWedrowek extends StatefulWidget {
  const EkranWedrowek({super.key, required this.magazyn, required this.onGpx});

  final MagazynWedrowek magazyn;
  final Future<void> Function(Wedrowka) onGpx;

  @override
  State<EkranWedrowek> createState() => _EkranWedrowekState();
}

class _EkranWedrowekState extends State<EkranWedrowek> {
  late Future<List<Wedrowka>> _lista = widget.magazyn.wszystkie();

  void _odswiez() => setState(() => _lista = widget.magazyn.wszystkie());

  String _opis(Wedrowka w) {
    final s = w.statystyki;
    final d = w.poczatek;
    return [
      if (d != null) '${d.day}.${d.month.toString().padLeft(2, '0')}.${d.year}',
      opisDlugosci(s.dystans),
      opisCzasu(s.czasCalkowity),
      '↑${s.podejscia.round()} m',
      if (punktyGotWedrowki(w.punkty) case final got?) '${got.krotko} (szacunek)',
    ].join(' · ');
  }

  Future<void> _got(Wedrowka w) async {
    final got = punktyGotWedrowki(w.punkty);
    if (got != null) return pokazPunktyGot(context, got, tytul: w.nazwa);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Punkty GOT liczy się w polskich górach oraz w Sudetach i Karpatach w Czechach i na Słowacji.'),
      ),
    );
  }

  Future<void> _zmienNazwe(Wedrowka w) async {
    final pole = TextEditingController(text: w.nazwa);
    final nazwa = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nazwa wędrówki'),
        content: TextField(controller: pole, autofocus: true, maxLength: 100),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Anuluj')),
          FilledButton(onPressed: () => Navigator.pop(ctx, pole.text.trim()), child: const Text('Zmień')),
        ],
      ),
    );
    if (nazwa == null || nazwa.isEmpty || nazwa == w.nazwa) return;
    await widget.magazyn.zmienNazwe(w, nazwa);
    _odswiez();
  }

  Future<void> _usun(Wedrowka w) async {
    final tak = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Usunąć wędrówkę?'),
        content: Text('Ślad „${w.nazwa}” zniknie z telefonu. Tego nie da się cofnąć (chyba że masz plik GPX).'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Usuń')),
        ],
      ),
    );
    if (tak != true) return;
    await widget.magazyn.usun(w.id);
    _odswiez();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Moje wędrówki')),
      body: FutureBuilder<List<Wedrowka>>(
        future: _lista,
        builder: (context, s) {
          final lista = s.data;
          if (lista == null) return const Center(child: CircularProgressIndicator());
          if (lista.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Nie masz jeszcze nagranych wędrówek.\nW menu mapy wybierz „Nagraj wędrówkę” '
                  'albo zacznij nawigację po trasie – ślad nagra się sam.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView.separated(
            itemCount: lista.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final w = lista[i];
              return ListTile(
                leading: const Icon(Icons.hiking),
                title: Text(w.nazwa),
                subtitle: Text(_opis(w)),
                onTap: () => Navigator.of(context).pop(w),
                trailing: PopupMenuButton<String>(
                  onSelected: (wybor) => switch (wybor) {
                    'gpx' => widget.onGpx(w),
                    'got' => _got(w),
                    'nazwa' => _zmienNazwe(w),
                    _ => _usun(w),
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'gpx', child: Text('Plik GPX')),
                    PopupMenuItem(value: 'got', child: Text('Punkty GOT')),
                    PopupMenuItem(value: 'nazwa', child: Text('Zmień nazwę')),
                    PopupMenuItem(value: 'usun', child: Text('Usuń')),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
