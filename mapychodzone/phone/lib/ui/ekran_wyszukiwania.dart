import 'dart:async';

import 'package:flutter/material.dart';

import '../mapa/punkty_nazwane.dart';
import '../mapa/wyszukiwanie.dart';
import '../miejsca/miejsce.dart';
import '../miejsca/warstwa_miejsc.dart';

/// Wyszukiwanie szczytów, schronisk, przełęczy, miejscowości… po nazwie. Najpierw w bieżącym regionie,
/// pozostałe dostępne regiony i indeks całej Europy dochodzą, gdy się wczytają. Wybór zwraca [Znaleziony].
class EkranWyszukiwania extends StatefulWidget {
  const EkranWyszukiwania({
    super.key,
    required this.biezacy,
    required this.punktyBiezace,
    required this.nazwyRegionow,
    required this.pozostale,
    this.europa,
    this.mojeMiejsca,
  });

  final String biezacy;
  final PunktyNazwane? punktyBiezace;

  /// id regionu → nazwa (do podpisu wyników z innych regionów).
  final Map<String, String> nazwyRegionow;

  /// Punkty pozostałych regionów (wczytywane w tle).
  final Future<Map<String, PunktyNazwane>> pozostale;

  /// Szczyty, przełęcze i schroniska całej Europy (poza regionami); null, gdy katalog ich nie ma.
  final Future<PunktyNazwane?>? europa;

  /// Moje miejsca ([punktyMiejsc]); w wynikach pierwsze, wybór zwraca [ObiektMiejsca].
  final PunktyNazwane? mojeMiejsca;

  @override
  State<EkranWyszukiwania> createState() => _EkranWyszukiwaniaState();
}

class _EkranWyszukiwaniaState extends State<EkranWyszukiwania> {
  final _pole = TextEditingController();
  late final Map<String, PunktyNazwane> _regiony = {
    widget.biezacy: ?widget.punktyBiezace,
    regionMoje: ?widget.mojeMiejsca,
  };
  late bool _wczytujeRegiony = true, _wczytujeEurope = widget.europa != null;
  bool get _wczytujeReszte => _wczytujeRegiony || _wczytujeEurope;
  List<Znaleziony> _wyniki = const [];

  /// Szukanie w Europie (setki tysięcy nazw, w telefonie do kilkuset ms) po chwili bez pisania;
  /// regiony od razu, przy każdej literze.
  Timer? _zwloka;

  void _odswiez(String tekst) {
    _zwloka?.cancel();
    final europa = _regiony.containsKey(regionEuropa);
    _wyniki = szukaj(tekst, europa ? ({..._regiony}..remove(regionEuropa)) : _regiony);
    if (europa && doSzukania(tekst).length >= 3) {
      _zwloka = Timer(const Duration(milliseconds: 250), () {
        if (mounted) setState(() => _wyniki = szukaj(tekst, _regiony));
      });
    }
  }

  @override
  void initState() {
    super.initState();
    widget.pozostale.then((r) {
      if (!mounted) return;
      setState(() {
        _regiony.addAll(r);
        _wczytujeRegiony = false;
        _odswiez(_pole.text);
      });
    }, onError: (_) => mounted ? setState(() => _wczytujeRegiony = false) : null);
    widget.europa?.then((e) {
      if (!mounted) return;
      setState(() {
        if (e != null) _regiony[regionEuropa] = e;
        _wczytujeEurope = false;
        _odswiez(_pole.text);
      });
    }, onError: (_) => mounted ? setState(() => _wczytujeEurope = false) : null);
  }

  String get _gdzie {
    if (_wczytujeReszte) return 'bieżącym regionie, a za chwilę we wszystkich i w całej Europie';
    final ile = _regiony.keys.where((k) => k != regionEuropa && k != regionMoje).length;
    return _regiony.containsKey(regionEuropa) ? 'regionach ($ile) i w całej Europie' : 'regionach: $ile';
  }

  @override
  void dispose() {
    _zwloka?.cancel();
    _pole.dispose();
    super.dispose();
  }

  IconData _ikona(String typ) => switch (typ) {
    'szczyt' => Icons.landscape,
    'schronisko' => Icons.cottage_outlined,
    'przelecz' => Icons.swap_horiz,
    'chatka' => Icons.house_siding_outlined,
    'wieza' => Icons.cell_tower,
    'widok' => Icons.visibility_outlined,
    'wiata' => Icons.roofing,
    'zrodlo' => Icons.water_drop_outlined,
    'parking' => Icons.local_parking,
    'miasto' || 'miasteczko' => Icons.location_city,
    'wies' => Icons.holiday_village_outlined,
    'przysiolek' => Icons.house_outlined,
    _ => Icons.place_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final teksty = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _pole,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(hintText: 'Szczyt, schronisko, miejscowość…', border: InputBorder.none),
          onChanged: (t) => setState(() => _odswiez(t)),
          onSubmitted: (t) {
            // Enter przed końcem zwłoki: wyniki z Europą od razu
            if (_zwloka?.isActive ?? false) {
              _zwloka!.cancel();
              _wyniki = szukaj(t, _regiony);
            }
            if (_wyniki.isNotEmpty) Navigator.of(context).pop(_wyniki.first);
          },
        ),
        actions: [
          if (_pole.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear),
              tooltip: 'Wyczyść',
              onPressed: () => setState(() {
                _pole.clear();
                _zwloka?.cancel();
                _wyniki = const [];
              }),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_wczytujeReszte) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _pole.text.trim().isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'Wpisz nazwę, np. „Turbacz”, „cwilin” albo „Zakopane” (polskie znaki nie są potrzebne). '
                        'Szukam w $_gdzie.',
                        textAlign: TextAlign.center,
                        style: teksty.bodyMedium,
                      ),
                    ),
                  )
                : _wyniki.isEmpty
                ? Center(child: Text(_wczytujeReszte || (_zwloka?.isActive ?? false) ? 'Szukam…' : 'Nic nie znaleziono'))
                : ListView.builder(
                    itemCount: _wyniki.length,
                    itemBuilder: (context, i) {
                      final z = _wyniki[i];
                      final o = z.obiekt;
                      if (o is ObiektMiejsca) {
                        final m = o.miejsce;
                        return ListTile(
                          leading: Icon(ikonaMiejsca(m.rodzaj), color: kolorMiejsca(m.rodzaj)),
                          title: Text(m.nazwa),
                          subtitle: Text(
                            [nazwaRodzaju(o.typ), m.rodzaj.etykieta, if (m.notatka.isNotEmpty) m.notatka].join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => Navigator.of(context).pop(z),
                        );
                      }
                      return ListTile(
                        leading: Icon(_ikona(o.typ)),
                        title: Text(o.oryginalna == null ? o.nazwa : '${o.nazwa} (${o.oryginalna})'),
                        subtitle: Text(
                          [
                            nazwaRodzaju(o.typ),
                            if (o.wysokosc != null) '${o.wysokosc} m',
                            if (z.region == regionEuropa)
                              'poza regionami'
                            else if (z.region != widget.biezacy)
                              widget.nazwyRegionow[z.region] ?? z.region,
                          ].join(' · '),
                        ),
                        onTap: () => Navigator.of(context).pop(z),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
