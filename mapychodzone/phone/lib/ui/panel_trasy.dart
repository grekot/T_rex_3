import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../trasa/plan.dart';
import '../trasa/trasa.dart';
import 'pogoda_trasy.dart';
import 'profil_wysokosci.dart';
import 'punkty_got.dart';

/// Gest dodawania punktu: w telefonie przytrzymanie, w przeglądarce podwójne kliknięcie
/// (maplibre_gl na webie zamienia „długie dotknięcie” na dblclick).
const gestDodawania = kIsWeb ? 'Kliknij prawym przyciskiem' : 'Przytrzymaj palec';

/// Nazwa punktu planu do wyświetlenia: nazwa z mapy albo „Start”, „Przystanek 2”, „Cel”.
String nazwaPunktu(PlanTrasy plan, int i, {bool powrot = false}) {
  final p = plan.punkty[i];
  final z = p.nazwa;
  final rodzaj = switch (p.rodzaj) {
    RodzajPunktu.start => 'Start',
    RodzajPunktu.cel => powrot ? 'Punkt zawrócenia' : 'Cel',
    RodzajPunktu.przystanek => 'Przystanek ${plan.numerPrzystanku(i)}',
    RodzajPunktu.przez => 'Punkt „przez”',
  };
  return z == null ? rodzaj : '$rodzaj: $z';
}

/// Dolny panel planowania trasy.
///
/// Zawsze widoczne: nagłówek (z przyciskiem zwijania), tryb, opcje, liczby, profil wysokości
/// i przyciski na dole. Przewija się tylko środek: ostrzeżenia, azymuty, odcinki i lista punktów,
/// więc przy długiej trasie przyciski i profil nie uciekają. Zwinięty panel to jeden pasek.
class PanelTrasy extends StatefulWidget {
  const PanelTrasy({
    super.key,
    required this.plan,
    required this.trasa,
    required this.odcinki,
    required this.tryb,
    required this.powrot,
    required this.unikajStromych,
    required this.liczy,
    required this.blad,
    required this.onTryb,
    required this.onPowrot,
    required this.onUnikajStromych,
    this.szlakiRowerowe = false,
    this.onSzlakiRowerowe,
    required this.przenoszony,
    required this.onPrzenies,
    required this.onUsun,
    required this.onAnulujPrzenoszenie,
    required this.onCofnij,
    required this.onWyczysc,
    this.nazwaZapisanej,
    this.onZapisz,
    this.zwiniety = false,
    this.onZwin,
    this.podswietlony,
    this.onPodswietl,
    this.onPokazPunkt,
    this.onNaPrzelaj,
    this.onKolejnosc,
    this.onProwadz,
    this.onGpx,
    this.onZdjeciaOffline,
    this.onMapaOffline,
    this.onProfil,
    this.boczny = false,
  });

  final PlanTrasy plan;
  final Trasa? trasa;
  final List<Odcinek> odcinki;
  final TrybTrasy tryb;

  /// Trasa wraca do startu tą samą drogą.
  final bool powrot;

  /// BRouter omija podejścia stromsze niż ok. 15 %.
  final bool unikajStromych;
  final bool liczy;
  final String? blad;
  final ValueChanged<TrybTrasy> onTryb;
  final ValueChanged<bool> onPowrot;
  final ValueChanged<bool> onUnikajStromych;

  /// Opcja „Szlaki rowerowe”: widać je na mapie, a tryb Rowerem je woli. Przycisk opcji tylko
  /// w trybie Rowerem (w pieszych trybach to tylko widok mapy: menu mapy).
  final bool szlakiRowerowe;
  final ValueChanged<bool>? onSzlakiRowerowe;

  /// Indeks punktu czekającego na nowe miejsce (null = żaden).
  final int? przenoszony;

  final ValueChanged<int> onPrzenies;
  final ValueChanged<int> onUsun;
  final VoidCallback onAnulujPrzenoszenie;
  final VoidCallback onCofnij;
  final VoidCallback onWyczysc;

  /// Nazwa trasy z konta, gdy pokazujemy zapisaną trasę.
  final String? nazwaZapisanej;

  /// Zapis trasy na koncie; null, gdy ta wersja aplikacji nie ma konta (bez Firebase).
  final VoidCallback? onZapisz;

  /// Panel zwinięty do jednego paska; [onZwin] zwija (true) i rozwija (false).
  final bool zwiniety;
  final ValueChanged<bool>? onZwin;

  /// Punkt wybrany na liście (kliknięciem): podświetlony na liście i na mapie, mapa się nie przesuwa.
  /// [onPodswietl] dostaje indeks albo null (drugie kliknięcie w ten sam punkt zdejmuje wybór).
  final int? podswietlony;
  final ValueChanged<int?>? onPodswietl;

  /// Przycisk „pokaż na mapie” w wierszu punktu: podświetla punkt i przesuwa do niego mapę.
  final ValueChanged<int>? onPokazPunkt;

  /// Przełącza dojście do punktu (od poprzedniego) między szlakami a przełajem; null w trybie
  /// azymutu (tam cała trasa jest na przełaj).
  final ValueChanged<int>? onNaPrzelaj;

  /// Przeciągnięcie punktu na liście za uchwyt: z miejsca na miejsce (indeks po przeniesieniu).
  final void Function(int z, int na)? onKolejnosc;

  /// Start nawigacji po policzonej trasie.
  final VoidCallback? onProwadz;

  /// Plik GPX trasy (zegarek przez Zepp, inne aplikacje z mapą).
  final VoidCallback? onGpx;

  /// Pobranie zdjęć lotniczych wzdłuż trasy do telefonu (tylko telefon).
  final VoidCallback? onZdjeciaOffline;

  /// Pobranie mapy (kafelki, szlaki, cieniowanie, punkty) w pasie wzdłuż trasy (tylko telefon).
  final VoidCallback? onMapaOffline;

  /// Miejsce wskazane na profilu wysokości (metry od startu; null = puszczone): mapa pokazuje je na trasie.
  final ValueChanged<double?>? onProfil;

  /// Szerokie okno: panel jako kolumna po prawej, na całą wysokość, bez liczb i profilu
  /// (te są w [PasekProfilu] na dole mapy) – więcej miejsca na odcinki i listę punktów.
  final bool boczny;

  @override
  State<PanelTrasy> createState() => _PanelTrasyState();
}

class _PanelTrasyState extends State<PanelTrasy> {
  final _przewijanie = ScrollController();

  @override
  void dispose() {
    _przewijanie.dispose();
    super.dispose();
  }

  String get _tytul => widget.nazwaZapisanej ?? 'Trasa';

  String? get _skrot {
    final t = widget.trasa;
    if (t == null) return null;
    return '${opisDlugosci(t.dlugosc)} · ↑${t.podejscia.round()} m · ${opisCzasu(t.czas)}';
  }

  Widget _zwiniety(BuildContext context) {
    final teksty = Theme.of(context).textTheme;
    final skrot = _skrot;
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => widget.onZwin?.call(false),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
          child: Row(
            children: [
              Icon(
                widget.nazwaZapisanej == null ? Icons.route : Icons.bookmark,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  skrot == null ? _tytul : '$_tytul · $skrot',
                  style: teksty.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (widget.liczy) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              IconButton(
                icon: const Icon(Icons.expand_less),
                tooltip: 'Rozwiń panel trasy',
                visualDensity: VisualDensity.compact,
                onPressed: () => widget.onZwin?.call(false),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.zwiniety) return _zwiniety(context);
    final teksty = Theme.of(context).textTheme;
    final kolory = Theme.of(context).colorScheme;
    final w = widget;
    final t = w.trasa;
    final plan = w.plan;
    final got = t == null ? null : punktyGotTrasy(t, w.odcinki, opis: (o) => _opisOdcinka(plan, o, w.powrot));

    // część przewijana: ostrzeżenia, azymuty, odcinki, punkty
    final srodek = <Widget>[
      if (t != null) ...[
        for (final ostrzezenie in [?ostrzezenieTrudnosci(t.trudnyTeren), ...t.uwagi])
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, size: 20, color: kolory.error),
                const SizedBox(width: 6),
                Expanded(child: Text(ostrzezenie, style: teksty.bodySmall)),
              ],
            ),
          ),
        if (t.azymuty.isNotEmpty) _Azymuty(t.azymuty),
        if (w.odcinki.length > 1) ...[
          // przy powrocie: tam + z powrotem, nawet bez przystanków
          const SizedBox(height: 6),
          Text(w.powrot ? 'Odcinki (tam i z powrotem)' : 'Odcinki między przystankami', style: teksty.labelLarge),
          for (final (i, o) in w.odcinki.indexed)
            _WierszOdcinka(
              numer: i + 1,
              plan: plan,
              odcinek: o,
              powrot: w.powrot,
              punktyGot: got?.odcinki.elementAtOrNull(i)?.punkty,
            ),
        ],
      ],
      if (plan.dlugosc > 1) ...[
        const SizedBox(height: 6),
        Text('Punkty trasy', style: teksty.labelLarge),
        // kolejność zmienia się przeciągnięciem za uchwyt po prawej (mysz i palec)
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: plan.dlugosc,
          onReorder: (z, na) {
            // ReorderableListView podaje miejsce przed usunięciem przenoszonego punktu
            if (na > z) na--;
            w.onKolejnosc?.call(z, na);
          },
          itemBuilder: (context, i) => _WierszPunktu(
            key: ObjectKey(plan.punkty[i]),
            plan: plan,
            indeks: i,
            powrot: w.powrot,
            przenoszony: w.przenoszony == i,
            podswietlony: w.podswietlony == i,
            onTap: () => w.onPodswietl?.call(w.podswietlony == i ? null : i),
            onPokaz: w.onPokazPunkt == null ? null : () => w.onPokazPunkt!(i),
            onNaPrzelaj: w.onNaPrzelaj == null || i == 0 ? null : () => w.onNaPrzelaj!(i),
            onPrzenies: () => w.onPrzenies(i),
            onUsun: () => w.onUsun(i),
            przeciaganie: w.onKolejnosc != null,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          kIsWeb
              ? 'Kliknij mapę prawym przyciskiem: prowadź tędy, przystanek albo nowy cel. Punkt przeniesiesz '
                    'albo usuniesz z listy powyżej lub klikając go na mapie. Lewy przycisk przesuwa mapę.'
              : '$gestDodawania na mapie: prowadź tędy, przystanek albo nowy cel. '
                    'Punkt przeniesiesz albo usuniesz z listy powyżej lub dotykając go na mapie.',
          style: teksty.bodySmall,
        ),
        const SizedBox(height: 4),
      ],
    ];

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: w.boczny ? double.infinity : MediaQuery.sizeOf(context).height * 0.55),
      child: Card(
        margin: w.boczny ? const EdgeInsets.fromLTRB(0, 8, 8, 8) : const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
          child: Column(
            mainAxisSize: w.boczny ? MainAxisSize.max : MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // nagłówek: nazwa i zwijanie
              Row(
                children: [
                  Icon(w.nazwaZapisanej == null ? Icons.route : Icons.bookmark, size: 18, color: kolory.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(_tytul, style: teksty.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  // pogoda dla trasy z open-meteo (lib/ui/pogoda_trasy.dart)
                  IconButton(
                    icon: const Icon(Icons.wb_sunny_outlined),
                    tooltip: 'Pogoda na trasie',
                    visualDensity: VisualDensity.compact,
                    onPressed: t != null && !w.liczy && w.blad == null
                        ? () => pokazPogodeTrasy(context, trasa: t, plan: plan, powrot: w.powrot)
                        : null,
                  ),
                  if (w.onGpx != null || w.onZdjeciaOffline != null || w.onMapaOffline != null)
                    PopupMenuButton<String>(
                      tooltip: 'Więcej: plik GPX, mapa i zdjęcia offline',
                      enabled: t != null && !w.liczy && w.blad == null,
                      icon: const Icon(Icons.more_vert),
                      onSelected: (wybor) => switch (wybor) {
                        'gpx' => w.onGpx?.call(),
                        'mapa' => w.onMapaOffline?.call(),
                        _ => w.onZdjeciaOffline?.call(),
                      },
                      itemBuilder: (_) => [
                        if (w.onGpx != null)
                          PopupMenuItem(
                            value: 'gpx',
                            child: ListTile(
                              leading: const Icon(Icons.ios_share),
                              title: const Text('Plik GPX'),
                              subtitle: Text(kIsWeb ? 'Pobierz plik trasy' : 'Np. na zegarek przez Zepp'),
                            ),
                          ),
                        if (w.onMapaOffline != null)
                          const PopupMenuItem(
                            value: 'mapa',
                            child: ListTile(
                              leading: Icon(Icons.download_for_offline_outlined),
                              title: Text('Mapa offline wzdłuż trasy'),
                              subtitle: Text('Pas ok. 500 m: mapa, szlaki, cieniowanie, bez pobierania regionu'),
                            ),
                          ),
                        if (w.onZdjeciaOffline != null)
                          const PopupMenuItem(
                            value: 'zdjecia',
                            child: ListTile(
                              leading: Icon(Icons.satellite_alt),
                              title: Text('Zdjęcia lotnicze offline'),
                              subtitle: Text('Pas ok. 300 m wzdłuż trasy, do telefonu'),
                            ),
                          ),
                      ],
                    ),
                  if (w.onProwadz != null)
                    FilledButton.icon(
                      onPressed: t != null && !w.liczy && w.blad == null ? w.onProwadz : null,
                      icon: const Icon(Icons.navigation, size: 18),
                      label: const Text('Prowadź'),
                      style: const ButtonStyle(visualDensity: VisualDensity.compact),
                    ),
                  if (w.onZwin != null)
                    IconButton(
                      icon: const Icon(Icons.expand_more),
                      tooltip: 'Zwiń panel (cała mapa widoczna)',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => w.onZwin!(true),
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // jeden niski wiersz: tryb z rozwijanej listy i dwie opcje jako ikony
                    // (wcześniej cztery przyciski trybu i dwa chipy zajmowały dwa wiersze)
                    Row(
                      spacing: 4,
                      children: [
                        _WyborTrybu(tryb: w.tryb, onTryb: w.onTryb),
                        const Spacer(),
                        _Opcja(
                          ikona: Icons.u_turn_left,
                          wlaczona: w.powrot,
                          opis: 'Powrót tą samą drogą',
                          onZmiana: w.onPowrot,
                        ),
                        if (w.tryb == TrybTrasy.rowerem && w.onSzlakiRowerowe != null)
                          _Opcja(
                            ikona: Icons.directions_bike,
                            wlaczona: w.szlakiRowerowe,
                            opis: 'Po szlakach rowerowych (i widać je na mapie)',
                            onZmiana: w.onSzlakiRowerowe!,
                          ),
                        _Opcja(
                          ikona: Icons.trending_up,
                          wlaczona: w.unikajStromych,
                          opis: w.tryb == TrybTrasy.rowerem
                              ? 'Unikaj stromych (podjazdy ponad ok. 5 %)'
                              : 'Unikaj stromych (podejścia ponad ok. 15 %)',
                          onZmiana: w.onUnikajStromych,
                        ),
                      ],
                    ),
                    if (w.liczy) const LinearProgressIndicator(),
                    if (w.blad != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(w.blad!, style: TextStyle(color: kolory.error)),
                      ),
                    if (w.przenoszony case final i? when i < plan.dlugosc)
                      _Przenoszenie(
                        opis: nazwaPunktu(plan, i, powrot: w.powrot),
                        onAnuluj: w.onAnulujPrzenoszenie,
                      )
                    else if (plan.dlugosc == 1 && !w.liczy)
                      Text(
                        plan.tylkoCel
                            ? (kIsWeb
                                  ? 'Cel ustawiony. Kliknij prawym przyciskiem w miejscu startu.'
                                  : 'Cel ustawiony. $gestDodawania na mapie w miejscu startu.')
                            : kIsWeb
                            ? 'Start ustawiony. Kliknij prawym przyciskiem w miejscu celu.'
                            : 'Start ustawiony. $gestDodawania na mapie w miejscu celu.',
                        style: teksty.bodyMedium,
                      ),
                    if (t != null && !w.boczny) ...[
                      Wrap(
                        spacing: 16,
                        runSpacing: 4,
                        children: [
                          _Liczba(Icons.straighten, opisDlugosci(t.dlugosc)),
                          _Liczba(Icons.north_east, '${t.podejscia.round()} m'),
                          _Liczba(Icons.south_east, '${t.zejscia.round()} m'),
                          _Liczba(Icons.schedule, opisCzasu(t.czas)),
                          if (got != null) LiczbaGot(got, tytul: _tytul),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ProfilWysokosci(trasa: t, onWskazanie: w.onProfil),
                    ],
                  ],
                ),
              ),
              if (srodek.isEmpty && w.boczny)
                const Spacer()
              else if (srodek.isNotEmpty)
                Flexible(
                  fit: w.boczny ? FlexFit.tight : FlexFit.loose,
                  child: Scrollbar(
                    controller: _przewijanie,
                    thumbVisibility: kIsWeb,
                    child: SingleChildScrollView(
                      controller: _przewijanie,
                      padding: const EdgeInsets.only(right: 12),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: srodek),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (w.onZapisz != null)
                      TextButton.icon(
                        onPressed: t != null && !w.liczy && w.blad == null ? w.onZapisz : null,
                        icon: Icon(w.nazwaZapisanej == null ? Icons.bookmark_add_outlined : Icons.bookmark_outlined),
                        label: const Text('Zapisz'),
                      ),
                    TextButton.icon(onPressed: w.onCofnij, icon: const Icon(Icons.undo), label: const Text('Cofnij')),
                    TextButton.icon(
                      onPressed: w.onWyczysc,
                      icon: const Icon(Icons.close),
                      label: const Text('Wyczyść'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pasek na dole mapy w szerokim oknie (panel trasy po prawej): liczby trasy i profil wysokości,
/// na którym przesunięcie kursora pokazuje miejsce na trasie.
class PasekProfilu extends StatelessWidget {
  const PasekProfilu({super.key, required this.trasa, this.onWskazanie, this.odcinki = const []});

  final Trasa trasa;

  /// Odcinki między przystankami, do punktów GOT liczonych tak samo jak w panelu.
  final List<Odcinek> odcinki;
  final ValueChanged<double?>? onWskazanie;

  @override
  Widget build(BuildContext context) {
    final t = trasa;
    final got = punktyGotTrasy(t, odcinki);
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                _Liczba(Icons.straighten, opisDlugosci(t.dlugosc)),
                _Liczba(Icons.schedule, opisCzasu(t.czas)),
                _Liczba(Icons.north_east, '${t.podejscia.round()} m'),
                _Liczba(Icons.south_east, '${t.zejscia.round()} m'),
                if (got != null) LiczbaGot(got),
              ],
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ProfilWysokosci(trasa: t, wysokosc: 110, onWskazanie: onWskazanie),
            ),
          ],
        ),
      ),
    );
  }
}

/// Komunikat „dotknij mapy w nowym miejscu” z przyciskiem Anuluj.
class _Przenoszenie extends StatelessWidget {
  const _Przenoszenie({required this.opis, required this.onAnuluj});

  final String opis;
  final VoidCallback onAnuluj;

  @override
  Widget build(BuildContext context) {
    final kolory = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
      decoration: BoxDecoration(color: kolory.primaryContainer, borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: [
          Icon(Icons.edit_location_alt_outlined, size: 20, color: kolory.onPrimaryContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${kIsWeb ? 'Kliknij mapę' : 'Dotknij mapy'} w nowym miejscu: $opis',
              style: TextStyle(color: kolory.onPrimaryContainer),
            ),
          ),
          TextButton(onPressed: onAnuluj, child: const Text('Anuluj')),
        ],
      ),
    );
  }
}

/// Punkt trasy na liście: ikona rodzaju, nazwa, przenieś, usuń, uchwyt do zmiany kolejności.
class _WierszPunktu extends StatelessWidget {
  const _WierszPunktu({
    super.key,
    required this.plan,
    required this.indeks,
    required this.powrot,
    required this.przenoszony,
    required this.podswietlony,
    required this.onTap,
    required this.onPrzenies,
    required this.onUsun,
    this.onPokaz,
    this.onNaPrzelaj,
    this.przeciaganie = false,
  });

  final PlanTrasy plan;
  final int indeks;
  final bool powrot;
  final bool przenoszony;

  /// Punkt wybrany kliknięciem: podświetlony też na mapie.
  final bool podswietlony;

  /// Kliknięcie wiersza: wybór punktu (albo zdjęcie wyboru).
  final VoidCallback onTap;
  final VoidCallback onPrzenies;
  final VoidCallback onUsun;

  /// Pokaż punkt na mapie (przesunięcie mapy do niego).
  final VoidCallback? onPokaz;

  /// Przełącza dojście do punktu na przełaj i z powrotem (null: start albo tryb azymutu).
  final VoidCallback? onNaPrzelaj;

  /// Uchwyt ☰ do przeciągania (wiersz w ReorderableListView).
  final bool przeciaganie;

  @override
  Widget build(BuildContext context) {
    final kolory = Theme.of(context).colorScheme;
    final przelaj = indeks > 0 && plan.punkty[indeks].naPrzelaj;
    final (ikona, kolor) = switch (plan.punkty[indeks].rodzaj) {
      RodzajPunktu.start => (Icons.trip_origin, const Color(0xFF2E7D32)),
      RodzajPunktu.cel => (Icons.place, const Color(0xFFC62828)),
      RodzajPunktu.przystanek => (Icons.flag_outlined, const Color(0xFFD81B60)),
      RodzajPunktu.przez => (Icons.alt_route, kolory.onSurfaceVariant),
    };
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: Container(
          color: przenoszony
              ? kolory.primaryContainer
              : podswietlony
              ? const Color(0x55FFD600)
              : null,
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Icon(ikona, size: 20, color: kolor),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  nazwaPunktu(plan, indeks, powrot: powrot),
                  style: Theme.of(context).textTheme.bodyMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (onNaPrzelaj != null)
                IconButton(
                  icon: Icon(
                    przelaj ? Icons.explore : Icons.explore_outlined,
                    color: przelaj ? const Color(0xFFE65100) : null,
                  ),
                  tooltip: przelaj
                      ? 'Dojście tutaj na przełaj (kliknij: szlakami i drogami)'
                      : 'Dojście tutaj na przełaj, od poprzedniego punktu',
                  isSelected: przelaj,
                  visualDensity: VisualDensity.compact,
                  onPressed: onNaPrzelaj,
                ),
              if (onPokaz != null)
                IconButton(
                  icon: const Icon(Icons.center_focus_strong_outlined),
                  tooltip: 'Pokaż na mapie',
                  visualDensity: VisualDensity.compact,
                  onPressed: onPokaz,
                ),
              IconButton(
                icon: const Icon(Icons.edit_location_alt_outlined),
                tooltip: 'Postaw w nowym miejscu',
                visualDensity: VisualDensity.compact,
                onPressed: onPrzenies,
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Usuń punkt',
                visualDensity: VisualDensity.compact,
                onPressed: onUsun,
              ),
              if (przeciaganie)
                ReorderableDragStartListener(
                  index: indeks,
                  child: const Tooltip(
                    message: 'Przeciągnij, aby zmienić kolejność',
                    child: MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// „1 odcinek”, „3 odcinki”, „5 odcinków”, „22 odcinki”.
String odmianaOdcinkow(int n) {
  if (n == 1) return 'odcinek';
  final j = n % 10, d = n % 100;
  return j >= 2 && j <= 4 && (d < 12 || d > 14) ? 'odcinki' : 'odcinków';
}

/// Odcinki proste trasy na przełaj: azymut i długość, do marszu z kompasem.
class _Azymuty extends StatelessWidget {
  const _Azymuty(this.odcinki);
  final List<OdcinekAzymutu> odcinki;

  @override
  Widget build(BuildContext context) {
    final teksty = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        Text('Na azymut (${odcinki.length} ${odmianaOdcinkow(odcinki.length)})', style: teksty.labelLarge),
        Text(
          'Azymuty geograficzne. Na kompasie ok. ${deklinacjaMagnetyczna.round()}° mniej (deklinacja). '
          'Trasa z modelu terenu (siatka ok. 25 m) omija urwiska, wodę i strome stoki, ale drobnych progów '
          'skalnych i zarośli może nie wykryć.',
          style: teksty.bodySmall,
        ),
        const SizedBox(height: 2),
        Wrap(
          spacing: 12,
          runSpacing: 2,
          children: [
            for (final (i, o) in odcinki.indexed)
              Text('${i + 1}. ${opisAzymutu(o.azymut)} · ${opisDlugosci(o.dlugosc)}', style: teksty.bodyMedium),
          ],
        ),
      ],
    );
  }
}

/// „do: Turbacz” albo „Powrót do startu”.
String _opisOdcinka(PlanTrasy plan, Odcinek o, bool powrot) =>
    o.powrot ? 'Powrót do startu' : 'do: ${nazwaPunktu(plan, o.doIndeksu, powrot: powrot)}';

class _WierszOdcinka extends StatelessWidget {
  const _WierszOdcinka({
    required this.numer,
    required this.plan,
    required this.odcinek,
    required this.powrot,
    this.punktyGot,
  });

  final int numer;
  final PlanTrasy plan;
  final Odcinek odcinek;
  final bool powrot;

  /// Punkty GOT odcinka (szacunek); null poza górami GOT.
  final int? punktyGot;

  @override
  Widget build(BuildContext context) {
    final teksty = Theme.of(context).textTheme;
    final o = odcinek;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 20, child: Text('$numer.', style: teksty.bodySmall)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _opisOdcinka(plan, o, powrot),
                  style: teksty.bodyMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  '${opisDlugosci(o.dlugosc)} · ↑${o.podejscia.round()} m · ↓${o.zejscia.round()} m · ${opisCzasu(o.czas)}'
                  '${punktyGot == null ? '' : ' · ok. $punktyGot pkt GOT'}',
                  style: teksty.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Liczba extends StatelessWidget {
  const _Liczba(this.ikona, this.tekst);
  final IconData ikona;
  final String tekst;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(ikona, size: 18),
        const SizedBox(width: 4),
        Text(tekst, style: Theme.of(context).textTheme.titleMedium),
      ],
    );
  }
}

/// Tryb trasy jako rozwijana lista: jeden przycisk zamiast czterech w wierszu.
class _WyborTrybu extends StatelessWidget {
  const _WyborTrybu({required this.tryb, required this.onTryb});

  final TrybTrasy tryb;
  final ValueChanged<TrybTrasy> onTryb;

  static IconData ikona(TrybTrasy t) => switch (t) {
    TrybTrasy.szlakami => Icons.hiking,
    TrybTrasy.szlakiISkroty => Icons.alt_route,
    TrybTrasy.najkrocej => Icons.straighten,
    TrybTrasy.rowerem => Icons.directions_bike,
    TrybTrasy.azymut => Icons.explore,
  };

  static String opis(TrybTrasy t) => switch (t) {
    TrybTrasy.szlakami => 'Trzyma się znakowanych szlaków',
    TrybTrasy.szlakiISkroty => 'Szlaki, ale skraca ścieżkami i drogami leśnymi',
    TrybTrasy.najkrocej => 'Najkrótsza droga po ścieżkach z mapy',
    TrybTrasy.rowerem => 'Jazda rowerem: drogi dla rowerów, szlaki rowerowe, gdy są włączone',
    TrybTrasy.azymut => 'Na przełaj, z omijaniem urwisk, wody i stromizn',
  };

  @override
  Widget build(BuildContext context) {
    final kolory = Theme.of(context).colorScheme;
    return PopupMenuButton<TrybTrasy>(
      tooltip: 'Sposób wyznaczania trasy',
      initialValue: tryb,
      onSelected: onTryb,
      itemBuilder: (_) => [
        for (final t in TrybTrasy.values)
          PopupMenuItem(
            value: t,
            child: ListTile(
              leading: Icon(ikona(t)),
              title: Text(t.etykieta),
              subtitle: Text(opis(t)),
              selected: t == tryb,
              contentPadding: EdgeInsets.zero,
            ),
          ),
      ],
      child: Container(
        height: 34,
        padding: const EdgeInsets.only(left: 10, right: 4),
        decoration: BoxDecoration(color: kolory.secondaryContainer, borderRadius: BorderRadius.circular(17)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(ikona(tryb), size: 18, color: kolory.onSecondaryContainer),
            const SizedBox(width: 6),
            Text(
              tryb.etykieta,
              style: TextStyle(color: kolory.onSecondaryContainer, fontWeight: FontWeight.w500),
            ),
            Icon(Icons.arrow_drop_down, color: kolory.onSecondaryContainer),
          ],
        ),
      ),
    );
  }
}

/// Opcja trasy jako ikona-przełącznik; po dotknięciu krótki napis, co się zmieniło.
class _Opcja extends StatelessWidget {
  const _Opcja({required this.ikona, required this.wlaczona, required this.opis, required this.onZmiana});

  final IconData ikona;
  final bool wlaczona;
  final String opis;
  final ValueChanged<bool> onZmiana;

  @override
  Widget build(BuildContext context) {
    return IconButton.outlined(
      isSelected: wlaczona,
      icon: Icon(ikona, size: 20),
      tooltip: '$opis: ${wlaczona ? 'włączone' : 'wyłączone'}',
      visualDensity: VisualDensity.compact,
      onPressed: () {
        onZmiana(!wlaczona);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('$opis: ${wlaczona ? 'wyłączone' : 'włączone'}'),
              duration: const Duration(seconds: 2),
            ),
          );
      },
    );
  }
}
