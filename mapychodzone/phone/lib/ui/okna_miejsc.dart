import 'package:flutter/material.dart';

import '../miejsca/magazyn_miejsc.dart';
import '../miejsca/miejsce.dart';
import '../miejsca/warstwa_miejsc.dart';

/// Wynik okna miejsca: nazwa, rodzaj, notatka.
typedef DaneMiejsca = ({String nazwa, RodzajMiejsca rodzaj, String notatka});

/// Okno „Zapisz miejsce” / „Edytuj miejsce”. Zwraca dane albo null (anulowano).
/// Pusta nazwa: nazwa rodzaju („Parking”).
Future<DaneMiejsca?> oknoMiejsca(
  BuildContext context, {
  String tytul = 'Zapisz miejsce',
  String nazwa = '',
  RodzajMiejsca rodzaj = RodzajMiejsca.ladne,
  String notatka = '',
  String przycisk = 'Zapisz',
}) => showDialog<DaneMiejsca>(
  context: context,
  builder: (_) => _OknoMiejsca(tytul: tytul, nazwa: nazwa, rodzaj: rodzaj, notatka: notatka, przycisk: przycisk),
);

class _OknoMiejsca extends StatefulWidget {
  const _OknoMiejsca({
    required this.tytul,
    required this.nazwa,
    required this.rodzaj,
    required this.notatka,
    required this.przycisk,
  });

  final String tytul, nazwa, notatka, przycisk;
  final RodzajMiejsca rodzaj;

  @override
  State<_OknoMiejsca> createState() => _OknoMiejscaState();
}

class _OknoMiejscaState extends State<_OknoMiejsca> {
  late final _nazwa = TextEditingController(text: widget.nazwa);
  late final _notatka = TextEditingController(text: widget.notatka);
  late RodzajMiejsca _rodzaj = widget.rodzaj;

  @override
  void dispose() {
    _nazwa.dispose();
    _notatka.dispose();
    super.dispose();
  }

  void _gotowe() {
    final n = _nazwa.text.trim();
    Navigator.pop<DaneMiejsca>(context, (
      nazwa: n.isEmpty ? _rodzaj.etykieta : n,
      rodzaj: _rodzaj,
      notatka: _notatka.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.tytul),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nazwa,
              autofocus: widget.nazwa.isEmpty,
              maxLength: Miejsce.maksNazwy,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: 'Nazwa', hintText: _rodzaj.etykieta),
              onSubmitted: (_) => _gotowe(),
            ),
            const SizedBox(height: 4),
            Text('Rodzaj', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final r in RodzajMiejsca.values)
                  ChoiceChip(
                    avatar: Icon(ikonaMiejsca(r), size: 18, color: kolorMiejsca(r)),
                    label: Text(r.etykieta),
                    selected: r == _rodzaj,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _rodzaj = r),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notatka,
              minLines: 2,
              maxLines: 5,
              maxLength: Miejsce.maksNotatki,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Notatka',
                hintText: 'np. płatny 20 zł, woda całe lato',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(onPressed: _gotowe, child: Text(widget.przycisk)),
      ],
    );
  }
}

/// Edycja nazwy, rodzaju i notatki. Zwraca zmienione miejsce albo null.
Future<Miejsce?> edytujMiejsce(BuildContext context, MagazynMiejsc magazyn, Miejsce m) async {
  final d = await oknoMiejsca(
    context,
    tytul: 'Edytuj miejsce',
    nazwa: m.nazwa,
    rodzaj: m.rodzaj,
    notatka: m.notatka,
  );
  if (d == null) return null;
  return magazyn.zmien(m, nazwa: d.nazwa, rodzaj: d.rodzaj, notatka: d.notatka);
}

/// Usuwa miejsce po potwierdzeniu. Zwraca true, gdy usunięto.
Future<bool> usunMiejsce(BuildContext context, MagazynMiejsc magazyn, Miejsce m) async {
  final tak = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Usunąć miejsce?'),
      content: Text(
        '„${m.nazwa}” zniknie z mapy i z listy'
        '${m.wlasciciel != null ? ' – także z konta, w telefonie i w przeglądarce' : ''}.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Usuń'),
        ),
      ],
    ),
  );
  if (tak != true) return false;
  await magazyn.usun(m.id);
  return true;
}

/// Karta miejsca (po dotknięciu znaczka na mapie): nazwa, rodzaj, notatka i przyciski.
/// Edycja i usuwanie dzieją się tu; zwraca true, gdy wybrano „Dodaj do trasy”.
Future<bool> kartaMiejsca(BuildContext context, MagazynMiejsc magazyn, Miejsce m, {bool naTrase = true}) async {
  var biezace = m;
  while (true) {
    if (!context.mounted) return false;
    final wybor = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (ctx) => _KartaMiejsca(miejsce: biezace, naTrase: naTrase),
    );
    if (!context.mounted) return false;
    switch (wybor) {
      case 'trasa':
        return true;
      case 'edytuj':
        // po zmianie karta wraca z nowymi danymi
        final nowe = await edytujMiejsce(context, magazyn, biezace);
        if (nowe == null) return false;
        biezace = nowe;
      case 'usun':
        await usunMiejsce(context, magazyn, biezace);
        return false;
      default:
        return false;
    }
  }
}

class _KartaMiejsca extends StatelessWidget {
  const _KartaMiejsca({required this.miejsce, required this.naTrase});
  final Miejsce miejsce;
  final bool naTrase;

  @override
  Widget build(BuildContext context) {
    final m = miejsce;
    final teksty = Theme.of(context).textTheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: kolorMiejsca(m.rodzaj),
                    foregroundColor: Colors.white,
                    child: Icon(ikonaMiejsca(m.rodzaj)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(m.nazwa, style: teksty.titleLarge),
                        Text(
                          '${m.rodzaj.etykieta} · ${m.lat.toStringAsFixed(5)}, ${m.lon.toStringAsFixed(5)}',
                          style: teksty.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (m.notatka.isNotEmpty) ...[
                const SizedBox(height: 14),
                SelectableText(m.notatka, style: teksty.bodyMedium),
              ],
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (naTrase)
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(context, 'trasa'),
                      icon: const Icon(Icons.add_location_alt_outlined),
                      label: const Text('Dodaj do trasy'),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(context, 'edytuj'),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edytuj'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(context, 'usun'),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Usuń'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
