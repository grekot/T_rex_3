import 'package:flutter/material.dart';

import '../mapa/o_miejscu.dart';
import '../mapa/punkty_nazwane.dart';
import '../mapa/wyszukiwanie.dart' show nazwaRodzaju;

/// Karta szczytu po dotknięciu go na mapie: nazwa, wysokość, opis z Wikipedii i zdjęcia,
/// które ludzie zrobili w pobliżu (Wikimedia Commons). Wszystko z sieci; bez niej sama nazwa.
class KartaSzczytu extends StatefulWidget {
  const KartaSzczytu({super.key, required this.obiekt, required this.zrodlo, this.naTrase});

  final ObiektNaMapie obiekt;
  final OMiejscu zrodlo;

  /// „Dodaj do trasy”: zamyka kartę i otwiera zwykłe menu punktu w tym miejscu.
  final VoidCallback? naTrase;

  @override
  State<KartaSzczytu> createState() => _KartaSzczytuState();
}

class _KartaSzczytuState extends State<KartaSzczytu> {
  late final Future<ArtykulWiki?> _artykul = widget.zrodlo.artykul(widget.obiekt);
  late final Future<List<ZdjecieMiejsca>> _zdjecia = widget.zrodlo.zdjecia(widget.obiekt);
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
                Icon(Icons.landscape, color: motyw.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(child: Text(o.nazwa, style: motyw.textTheme.titleLarge)),
                if (o.wysokosc case final w?) Text('$w m n.p.m.', style: motyw.textTheme.titleMedium),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 32, top: 2),
              child: Text(
                [nazwaRodzaju(o.typ), ?o.oryginalna].join(' · '),
                style: motyw.textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 12),
            _galeria(context),
            const SizedBox(height: 8),
            _opis(context),
            if (widget.naTrase case final naTrase?)
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  onPressed: naTrase,
                  icon: const Icon(Icons.add_location_alt_outlined),
                  label: const Text('Dodaj do trasy'),
                ),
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
              MaterialPageRoute<void>(builder: (_) => _PelnyEkran(zdjecia: zdjecia, poczatek: i)),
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
}

class _Komunikat extends StatelessWidget {
  const _Komunikat(this.tekst);
  final String tekst;

  @override
  Widget build(BuildContext context) =>
      Center(child: Text(tekst, style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.center));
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
                      Text(opis, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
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
