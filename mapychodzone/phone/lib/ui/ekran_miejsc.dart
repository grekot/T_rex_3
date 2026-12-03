import 'package:flutter/material.dart';

import '../miejsca/magazyn_miejsc.dart';
import '../miejsca/warstwa_miejsc.dart';
import '../trasa/trasa.dart';
import 'okna_miejsc.dart';

/// Lista moich miejsc, od najbliższego środkowi mapy ([lat], [lon]). Dotknięcie zwraca miejsce
/// (mapa leci do niego); edycja i usuwanie w menu ⋮ przy miejscu.
class EkranMiejsc extends StatelessWidget {
  const EkranMiejsc({super.key, required this.magazyn, required this.lat, required this.lon, this.zalogowany = false});

  final MagazynMiejsc magazyn;

  /// Środek bieżącego widoku mapy.
  final double lat, lon;
  final bool zalogowany;

  @override
  Widget build(BuildContext context) {
    final teksty = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Moje miejsca')),
      body: ListenableBuilder(
        listenable: magazyn,
        builder: (context, _) {
          final lista = [for (final m in magazyn.miejsca) (m, odlegloscM(lat, lon, m.lat, m.lon))]
            ..sort((a, b) => a.$2.compareTo(b.$2));
          if (lista.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  magazyn.wczytane
                      ? 'Nie masz jeszcze zapisanych miejsc.\n\n'
                            'Przytrzymaj palec na mapie (w przeglądarce: prawy przycisk myszy) '
                            'i wybierz „Zapisz miejsce”.'
                      : 'Wczytuję…',
                  textAlign: TextAlign.center,
                  style: teksty.bodyMedium,
                ),
              ),
            );
          }
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  zalogowany
                      ? 'Odległość od środka mapy. Miejsca są w telefonie i na koncie (także w przeglądarce).'
                      : 'Odległość od środka mapy. Miejsca są w tym urządzeniu; po zalogowaniu trafią na konto.',
                  style: teksty.bodySmall,
                ),
              ),
              for (final (m, d) in lista)
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: kolorMiejsca(m.rodzaj),
                    foregroundColor: Colors.white,
                    child: Icon(ikonaMiejsca(m.rodzaj), size: 20),
                  ),
                  title: Text(m.nazwa),
                  subtitle: Text(
                    [
                      '${m.rodzaj.etykieta} · ${opisDlugosci(d)}',
                      if (m.notatka.isNotEmpty) m.notatka,
                    ].join('\n'),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  isThreeLine: m.notatka.isNotEmpty,
                  onTap: () => Navigator.of(context).pop(m),
                  trailing: PopupMenuButton<String>(
                    tooltip: 'Więcej',
                    onSelected: (w) async {
                      if (w == 'edytuj') await edytujMiejsce(context, magazyn, m);
                      if (w == 'usun' && context.mounted) await usunMiejsce(context, magazyn, m);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'edytuj',
                        child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Edytuj')),
                      ),
                      PopupMenuItem(
                        value: 'usun',
                        child: ListTile(leading: Icon(Icons.delete_outline), title: Text('Usuń')),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

