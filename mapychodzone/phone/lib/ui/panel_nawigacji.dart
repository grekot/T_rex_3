import 'package:flutter/material.dart';

import '../trasa/nawigacja.dart';
import '../trasa/trasa.dart';
import 'profil_wysokosci.dart';

/// Dolny panel podczas prowadzenia po trasie: następny przystanek (odległość, czas, podejścia),
/// do końca trasy, profil z pozycją, ostrzeżenie o zejściu z trasy.
class PanelNawigacji extends StatelessWidget {
  const PanelNawigacji({
    super.key,
    required this.trasa,
    required this.stan,
    required this.ekranWlaczony,
    required this.onEkranWlaczony,
    required this.onZakoncz,
    this.onDoTrasy,
    this.liczyDoTrasy = false,
    this.jestDoTrasy = false,
    this.symulacja = false,
    this.onProfil,
  });

  final Trasa trasa;

  /// Null, dopóki nie ma pierwszej pozycji GPS.
  final StanNawigacji? stan;
  final bool ekranWlaczony;
  final ValueChanged<bool> onEkranWlaczony;
  final VoidCallback onZakoncz;

  /// „Prowadź do trasy” po zejściu z niej (BRouter od pozycji z powrotem do trasy).
  final VoidCallback? onDoTrasy;
  final bool liczyDoTrasy;

  /// Dojście do trasy jest już na mapie (przycisk liczy je od nowa).
  final bool jestDoTrasy;

  /// Pozycja symulowana (test w przeglądarce, --dart-define=SYMULACJA=true).
  final bool symulacja;

  /// Miejsce wskazane na profilu wysokości (metry od startu; null = puszczone): kółko na trasie.
  final ValueChanged<double?>? onProfil;

  @override
  Widget build(BuildContext context) {
    final teksty = Theme.of(context).textTheme;
    final kolory = Theme.of(context).colorScheme;
    final s = stan;
    final cel = s?.cel;
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.navigation, size: 18, color: kolory.primary),
                const SizedBox(width: 6),
                Expanded(child: Text(symulacja ? 'Nawigacja (symulacja)' : 'Nawigacja', style: teksty.titleSmall)),
                IconButton(
                  isSelected: ekranWlaczony,
                  icon: const Icon(Icons.light_mode_outlined),
                  selectedIcon: const Icon(Icons.light_mode),
                  tooltip: ekranWlaczony ? 'Ekran nie gaśnie (dotknij, aby wyłączyć)' : 'Ekran gaśnie jak zwykle',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => onEkranWlaczony(!ekranWlaczony),
                ),
                TextButton.icon(onPressed: onZakoncz, icon: const Icon(Icons.close), label: const Text('Zakończ')),
              ],
            ),
            if (s != null && s.pozaTrasa)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: kolory.errorContainer, borderRadius: BorderRadius.circular(8)),
                child: Row(
                  children: [
                    Icon(Icons.wrong_location_outlined, color: kolory.onErrorContainer),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Zszedłeś z trasy: ${opisDlugosci(s.odTrasy)} od niej.',
                        style: teksty.bodyMedium?.copyWith(color: kolory.onErrorContainer, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (onDoTrasy != null)
                      liczyDoTrasy
                          ? const Padding(
                              padding: EdgeInsets.all(8),
                              child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                            )
                          : TextButton.icon(
                              onPressed: onDoTrasy,
                              style: TextButton.styleFrom(foregroundColor: kolory.onErrorContainer),
                              icon: Icon(jestDoTrasy ? Icons.refresh : Icons.alt_route),
                              label: Text(jestDoTrasy ? 'Przelicz' : 'Prowadź do trasy'),
                            ),
                  ],
                ),
              ),
            if (s == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    SizedBox(width: 10),
                    Expanded(child: Text('Czekam na pozycję GPS…')),
                  ],
                ),
              )
            else if (s.naMiejscu || cel == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    const Icon(Icons.flag, color: Color(0xFFC62828)),
                    const SizedBox(width: 8),
                    Text('Jesteś na miejscu', style: teksty.titleMedium),
                  ],
                ),
              )
            else ...[
              Text(cel.nazwa, style: teksty.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
              Wrap(
                spacing: 16,
                runSpacing: 2,
                children: [
                  _Liczba(Icons.straighten, opisDlugosci(s.doCelu), duza: true),
                  _Liczba(Icons.schedule, opisCzasu(s.czasDoCelu), duza: true),
                  _Liczba(Icons.north_east, '${s.podejsciaDoCelu.round()} m', duza: true),
                ],
              ),
              if (s.doKonca - s.doCelu > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    'Do końca trasy: ${opisDlugosci(s.doKonca)} · ${opisCzasu(s.czasDoKonca)}',
                    style: teksty.bodyMedium,
                  ),
                ),
            ],
            const SizedBox(height: 6),
            ProfilWysokosci(trasa: trasa, wysokosc: 56, pozycja: s?.odStartu, onWskazanie: onProfil),
          ],
        ),
      ),
    );
  }
}

class _Liczba extends StatelessWidget {
  const _Liczba(this.ikona, this.tekst, {this.duza = false});
  final IconData ikona;
  final String tekst;
  final bool duza;

  @override
  Widget build(BuildContext context) {
    final teksty = Theme.of(context).textTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(ikona, size: duza ? 22 : 18),
        const SizedBox(width: 4),
        Text(tekst, style: duza ? teksty.titleLarge : teksty.titleMedium),
      ],
    );
  }
}
