import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../mapa/o_miejscu.dart';
import '../mapa/punkty_nazwane.dart';
import '../mapa/wyszukiwanie.dart' show nazwaRodzaju;

/// Karta miejsca po dotknięciu go na mapie (szczyt, schronisko, chatka, przełęcz, wieża widokowa):
/// nazwa, wysokość, opis z Wikipedii, zdjęcia, które ludzie zrobili w pobliżu (Wikimedia Commons),
/// linki do artykułu i zdjęć, a przy schronisku strona, telefon, noclegi i jedzenie z OSM.
/// Wszystko z sieci; bez niej sama nazwa. Parking: opłata, miejsca i nawierzchnia z OSM, dojazd
/// samochodem (Google Maps), bez Wikipedii i zdjęć.
class KartaMiejsca extends StatefulWidget {
  const KartaMiejsca({super.key, required this.obiekt, required this.zrodlo, this.naTrase, this.trasyZParkingow});

  final ObiektNaMapie obiekt;
  final OMiejscu zrodlo;

  /// „Dodaj do trasy”: zamyka kartę i otwiera zwykłe menu punktu w tym miejscu.
  final VoidCallback? naTrase;

  /// „Trasy z parkingów” (tylko szczyt): zamyka kartę i liczy trasy z najbliższych parkingów.
  final VoidCallback? trasyZParkingow;

  @override
  State<KartaMiejsca> createState() => _KartaMiejscaState();
}

/// Ikona rodzaju miejsca na karcie.
IconData ikonaMiejsca(String typ) => switch (typ) {
  'schronisko' => Icons.cabin,
  'chatka' => Icons.house_siding,
  'przelecz' => Icons.swap_horiz,
  'wieza' => Icons.cell_tower,
  'parking' => Icons.local_parking,
  _ => Icons.landscape,
};

/// Nawigacja samochodem do miejsca w Google Maps (w telefonie aplikacja, w przeglądarce strona).
Uri adresDojazdu(double lat, double lon) => Uri.https('www.google.com', '/maps/dir/', {
  'api': '1',
  'destination': '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}',
  'travelmode': 'driving',
});

/// Otwiera adres poza aplikacją: w telefonie przeglądarka albo aplikacja (Wikipedia, telefon),
/// w przeglądarce nowa karta.
Future<void> otworzAdres(BuildContext context, Uri adres) async {
  var udalo = false;
  try {
    udalo = await launchUrl(adres, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!udalo && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Nie udało się otworzyć: $adres')));
  }
}

class _KartaMiejscaState extends State<KartaMiejsca> {
  late final Future<ArtykulWiki?> _artykul = widget.zrodlo.artykul(widget.obiekt);
  late final Future<List<ZdjecieMiejsca>> _zdjecia = widget.zrodlo.zdjecia(widget.obiekt);
  late final Future<InfoSchroniska?> _schronisko = widget.zrodlo.schronisko(widget.obiekt);
  bool _calyOpis = false;

  @override
  Widget build(BuildContext context) {
    final o = widget.obiekt;
    final motyw = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(ikonaMiejsca(o.typ), color: motyw.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(child: Text(o.nazwa, style: motyw.textTheme.titleLarge)),
                if (o.wysokosc case final w?) Text('$w m n.p.m.', style: motyw.textTheme.titleMedium),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 32, top: 2),
              child: Text(
                [
                  if (o.typ == 'parking')
                    o.ranga == 3 ? 'Przy początku szlaku' : 'Przy szlaku'
                  else
                    nazwaRodzaju(o.typ),
                  ?o.oryginalna,
                ].join(' · '),
                style: motyw.textTheme.bodySmall,
              ),
            ),
            if (o.typ == 'parking')
              _infoParkingu(context)
            else ...[
              _infoSchroniska(context),
              const SizedBox(height: 12),
              _galeria(context),
              const SizedBox(height: 8),
              _opis(context),
              _linki(context),
            ],
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                if (o.typ == 'parking')
                  TextButton.icon(
                    onPressed: () => otworzAdres(context, adresDojazdu(o.lat, o.lon)),
                    icon: const Icon(Icons.directions_car_outlined),
                    label: const Text('Dojazd (Google Maps)'),
                  ),
                if (o.typ == 'szczyt')
                  if (widget.trasyZParkingow case final trasy?)
                    TextButton.icon(
                      onPressed: trasy,
                      icon: const Icon(Icons.alt_route),
                      label: const Text('Trasy z parkingów'),
                    ),
                if (widget.naTrase case final naTrase?)
                  FilledButton.tonalIcon(
                    onPressed: naTrase,
                    icon: const Icon(Icons.add_location_alt_outlined),
                    label: const Text('Dodaj do trasy'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _galeria(BuildContext context) => SizedBox(
    height: 120,
    child: FutureBuilder<List<ZdjecieMiejsca>>(
      future: _zdjecia,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (s.hasError) return _Komunikat('Nie udało się pobrać zdjęć (potrzebna sieć).\n${s.error}');
        final zdjecia = s.data!;
        if (zdjecia.isEmpty) return const _Komunikat('Nikt jeszcze nie dodał zdjęć z tego miejsca.');
        return ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: zdjecia.length,
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (context, i) => GestureDetector(
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => _PelnyEkran(zdjecia: zdjecia, poczatek: i),
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.network(
                zdjecia[i].miniatura,
                height: 120,
                width: 160,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  width: 160,
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: const Icon(Icons.broken_image_outlined),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _opis(BuildContext context) => FutureBuilder<ArtykulWiki?>(
    future: _artykul,
    builder: (context, s) {
      if (s.connectionState != ConnectionState.done) return const SizedBox(height: 8);
      final a = s.data;
      if (a == null) {
        return s.hasError ? const SizedBox.shrink() : const _Komunikat('Brak artykułu w Wikipedii.');
      }
      final styl = Theme.of(context).textTheme;
      return InkWell(
        onTap: () => setState(() => _calyOpis = !_calyOpis),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              a.opis,
              maxLines: _calyOpis ? null : 5,
              overflow: _calyOpis ? null : TextOverflow.fade,
              style: styl.bodyMedium,
            ),
            const SizedBox(height: 4),
            Text(
              '${_calyOpis ? '' : 'Dotknij, by rozwinąć · '}Wikipedia (${a.jezyk}): ${a.tytul}, CC BY-SA',
              style: styl.bodySmall,
            ),
          ],
        ),
      );
    },
  );

  /// Kategoria zdjęć na Commons (ta sama, z której galeria bierze zdjęcia).
  late final Future<String?> _kategoria = widget.zrodlo.kategoria(widget.obiekt);

  /// „Otwórz w Wikipedii” i „Więcej zdjęć w Commons”; bez artykułu nie ma żadnego.
  Widget _linki(BuildContext context) => FutureBuilder<ArtykulWiki?>(
    future: _artykul,
    builder: (context, s) {
      final a = s.data;
      if (a == null) return const SizedBox.shrink();
      return FutureBuilder<String?>(
        future: _kategoria,
        builder: (context, k) => Wrap(
          spacing: 4,
          children: [
            TextButton.icon(
              onPressed: () => otworzAdres(context, a.adres),
              icon: const Icon(Icons.menu_book_outlined, size: 18),
              label: const Text('Otwórz w Wikipedii'),
            ),
            TextButton.icon(
              // zanim kategoria przyjdzie (albo gdy jej nie ma): wyszukiwanie zdjęć
              onPressed: () => otworzAdres(
                context,
                adresCommons(kategoria: k.data, szukaj: a.tytul.replaceFirst(RegExp(r'\s*\(.*\)$'), '')),
              ),
              icon: const Icon(Icons.photo_library_outlined, size: 18),
              label: const Text('Więcej zdjęć w Commons'),
            ),
          ],
        ),
      );
    },
  );

  late final Future<InfoParkingu> _parking = widget.zrodlo.parking(widget.obiekt);

  /// Opłata, miejsca, nawierzchnia, godziny i czas postoju parkingu (to, co OSM ma).
  Widget _infoParkingu(BuildContext context) => FutureBuilder<InfoParkingu>(
    future: _parking,
    builder: (context, s) {
      final styl = Theme.of(context).textTheme;
      Widget wiersz(IconData ikona, String tekst) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(ikona, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(tekst, style: styl.bodyMedium)),
          ],
        ),
      );
      // zanim OSM odpowie (Overpass bywa przeciążony): to, co wiedzą dane regionu
      final czeka = s.connectionState != ConnectionState.done;
      final i = s.data ?? InfoParkingu.zTagow(widget.obiekt.tagi ?? const {});
      return Padding(
        padding: const EdgeInsets.fromLTRB(32, 6, 0, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            wiersz(Icons.payments_outlined, i.opisOplaty),
            if (i.opisMiejsc case final m?) wiersz(Icons.directions_car_outlined, m),
            if (i.nawierzchnia case final n?) wiersz(Icons.layers_outlined, 'Nawierzchnia: $n'),
            if (i.godziny case final g?) wiersz(Icons.schedule, 'Otwarte: ${g == '24/7' ? 'całą dobę' : g}'),
            if (i.postoj case final p?) wiersz(Icons.timer_outlined, 'Najdłuższy postój: $p'),
            if (i.zarzadca case final z?) wiersz(Icons.business_outlined, z),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                czeka ? 'Pytam OpenStreetMap o szczegóły…' : 'Dane z OpenStreetMap; mogą być niepełne.',
                style: styl.bodySmall,
              ),
            ),
            if (czeka) const LinearProgressIndicator(),
          ],
        ),
      );
    },
  );

  /// Strona, telefony, noclegi, jedzenie i godziny schroniska (tylko to, co OSM ma).
  Widget _infoSchroniska(BuildContext context) => FutureBuilder<InfoSchroniska?>(
    future: _schronisko,
    builder: (context, s) {
      final i = s.data;
      if (i == null) return const SizedBox.shrink();
      final styl = Theme.of(context).textTheme;
      Widget wiersz(IconData ikona, String tekst) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(ikona, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(tekst, style: styl.bodyMedium)),
          ],
        ),
      );
      return Padding(
        padding: const EdgeInsets.only(left: 32, top: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (i.miejsca != null || i.rezerwacja != null) wiersz(Icons.bed_outlined, i.noclegi),
            if (i.jedzenie case final j?)
              wiersz(
                Icons.restaurant_outlined,
                j == 'nie'
                    ? 'Bez jedzenia'
                    : j == 'tak'
                    ? 'Jedzenie: jest'
                    : 'Jedzenie: $j',
              ),
            if (i.godziny case final g?) wiersz(Icons.schedule, 'Otwarte: ${g == '24/7' ? 'całą dobę' : g}'),
            Wrap(
              spacing: 4,
              children: [
                if (i.www case final www?)
                  TextButton.icon(
                    onPressed: () => otworzAdres(context, www),
                    icon: const Icon(Icons.language, size: 18),
                    label: Text(www.host.replaceFirst(RegExp('^www\\.'), '')),
                  ),
                for (final t in i.telefony)
                  TextButton.icon(
                    onPressed: () =>
                        otworzAdres(context, Uri(scheme: 'tel', path: t.replaceAll(RegExp(r'[^\d+]'), ''))),
                    icon: const Icon(Icons.phone_outlined, size: 18),
                    label: Text(t),
                  ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

class _Komunikat extends StatelessWidget {
  const _Komunikat(this.tekst);
  final String tekst;

  @override
  Widget build(BuildContext context) => Center(
    child: Text(tekst, style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.center),
  );
}

/// Zdjęcia na cały ekran: przesuwanie palcem, powiększanie dwoma palcami, podpis z autorem.
class _PelnyEkran extends StatefulWidget {
  const _PelnyEkran({required this.zdjecia, required this.poczatek});

  final List<ZdjecieMiejsca> zdjecia;
  final int poczatek;

  @override
  State<_PelnyEkran> createState() => _PelnyEkranState();
}

class _PelnyEkranState extends State<_PelnyEkran> {
  late final _strony = PageController(initialPage: widget.poczatek);
  late int _biezace = widget.poczatek;

  @override
  void dispose() {
    _strony.dispose();
    super.dispose();
  }

  void _idz(int krok) {
    final i = (_biezace + krok).clamp(0, widget.zdjecia.length - 1);
    _strony.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final z = widget.zdjecia[_biezace];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${_biezace + 1} / ${widget.zdjecia.length}'),
      ),
      body: Stack(
        children: [
          PageView.builder(
            controller: _strony,
            itemCount: widget.zdjecia.length,
            onPageChanged: (i) => setState(() => _biezace = i),
            itemBuilder: (context, i) => InteractiveViewer(
              maxScale: 5,
              child: Center(
                child: Image.network(
                  widget.zdjecia[i].duze,
                  fit: BoxFit.contain,
                  loadingBuilder: (context, dziecko, postep) => postep == null
                      ? dziecko
                      : Stack(
                          alignment: Alignment.center,
                          children: [
                            Image.network(widget.zdjecia[i].miniatura, fit: BoxFit.contain),
                            const CircularProgressIndicator(),
                          ],
                        ),
                  errorBuilder: (_, _, _) => Image.network(widget.zdjecia[i].miniatura, fit: BoxFit.contain),
                ),
              ),
            ),
          ),
          // strzałki dla myszy (w przeglądarce PageView nie przesuwa się przeciągnięciem)
          if (_biezace > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                color: Colors.white70,
                iconSize: 40,
                icon: const Icon(Icons.chevron_left),
                onPressed: () => _idz(-1),
              ),
            ),
          if (_biezace < widget.zdjecia.length - 1)
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                color: Colors.white70,
                iconSize: 40,
                icon: const Icon(Icons.chevron_right),
                onPressed: () => _idz(1),
              ),
            ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              width: double.infinity,
              color: Colors.black54,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (z.opis case final opis?)
                      Text(
                        opis,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white),
                      ),
                    Text(z.podpis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
