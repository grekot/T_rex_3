part of 'ekran_mapy.dart';

/// Podgląd „Tras z parkingów” na mapie (od 26.12.2026): znaczki P na parkingach, z których
/// wyszły trasy; dotknięcie parkingu rysuje jego trasę, a karta na dole pokazuje jej opis
/// i „Wybierz trasę”. Plan trasy (jeśli jakiś był) jest w tym czasie schowany, nie usunięty.
extension _PodgladTrasNaMapie on _EkranMapyState {
  /// „Trasy z parkingów” z karty szczytu [s]: lista tras, z niej podgląd na mapie.
  Future<void> _trasyZParkingow(ObiektNaMapie s) async {
    final obiekty = [for (final punkty in _punktyRegionow.values) ...punkty.obiekty];
    final trasy = TrasyZParkingow(s, parkingiDoSzczytu(obiekty, s.lat, s.lon), widget.dane.trasownik)..licz();
    if (!await _listaTras(trasy)) trasy.dispose();
  }

  /// Okno z listą tras; po wybraniu trasy (albo „Pokaż parkingi na mapie”) podgląd na mapie.
  /// false = okno zamknięte bez wyboru.
  Future<bool> _listaTras(TrasyZParkingow trasy) async {
    final wybor = await _okno(
      () => showModalBottomSheet<PodgladTras>(
        context: context,
        isScrollControlled: true,
        constraints: const BoxConstraints(maxWidth: 640),
        builder: (ctx) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: OknoTrasNaSzczyt(trasy: trasy),
        ),
      ),
    );
    if (wybor == null || !mounted) return false;
    await _zacznijPodglad(trasy, wybor.trasa);
    return true;
  }

  Future<void> _zacznijPodglad(TrasyZParkingow trasy, TrasaZParkingu? wybrana) async {
    _podswietl(null);
    _pokazKandydata(null);
    _pasekMiejsca?.close();
    _odswiez(() {
      _przenoszony = null;
      _podglad = trasy;
      _podgladana = wybrana;
    });
    await _odswiezWarstwy();
    await _rysujPodglad();
    await _dopasujPodglad();
  }

  /// Z podglądu z powrotem do listy (ten sam wynik, bez liczenia). Zamknięta bez wyboru: podgląd
  /// zostaje, ale z rodzajem wycieczki ustawionym w oknie.
  Future<void> _listaZPodgladu() async {
    final trasy = _podglad;
    if (trasy == null) return;
    final rodzaj = trasy.rodzaj;
    if (await _listaTras(trasy) || !mounted || !identical(_podglad, trasy)) return;
    if (trasy.rodzaj == rodzaj) return;
    // bez gotowych tras (np. pętle jeszcze się liczą) wraca poprzedni rodzaj
    if (trasy.trasy?.isEmpty ?? true) return trasy.wybierzRodzaj(rodzaj);
    await _podejrzyj(null);
  }

  /// Rysuje trasę [t] w podglądzie; null (krzyżyk na karcie) ją chowa, parkingi zostają.
  Future<void> _podejrzyj(TrasaZParkingu? t) async {
    _odswiez(() => _podgladana = t);
    await _rysujPodglad();
    if (t != null && !await _podgladWKadrze(t)) await _dopasujPodglad();
  }

  /// Koniec podglądu: znikają parkingi i trasa, wraca plan sprzed podglądu.
  Future<void> _zakonczPodglad() async {
    final trasy = _podglad;
    if (trasy == null) return;
    _odswiez(() {
      _podglad = null;
      _podgladana = null;
    });
    trasy.dispose();
    await _rysujPodglad();
    await _odswiezWarstwy();
  }

  /// Wstecz w telefonie: najpierw chowa trasę, potem kończy podgląd.
  void _wsteczWPodgladzie() => _podgladana != null ? _podejrzyj(null) : _zakonczPodglad();

  /// „Wybierz trasę”: trafia do panelu trasy jak otwarta zapisana trasa (bez liczenia;
  /// „Zapisz” doda ją do „Moich tras”).
  Future<void> _wybierzPodgladana() async {
    final t = _podgladana, s = _podglad?.szczyt;
    if (t == null || s == null) return;
    final p = t.parking;
    final petla = t.rodzaj == RodzajWycieczki.petla;
    await _otworz(
      ZapisanaTrasa(
        nazwa: '${p.nazwa} → ${s.nazwa}${petla ? ' (pętla)' : ''}',
        region: _mozaika.regionW(p.lon, p.lat)?.id ?? '',
        // pętla: szczyt jako przystanek (odcinki „na szczyt” i „z powrotem”), punkt „przez” na
        // zejściu, żeby po zmianie planu trasa nadal wracała inną drogą, i cel na parkingu
        plan: PlanTrasy([
          PunktPlanu(p.lon, p.lat, RodzajPunktu.start, nazwa: p.nazwa),
          PunktPlanu(s.lon, s.lat, petla ? RodzajPunktu.przystanek : RodzajPunktu.cel, nazwa: s.nazwa),
          if (petla) ...[
            if (t.punktZejscia case (final lon, final lat)) PunktPlanu(lon, lat, RodzajPunktu.przez),
            PunktPlanu(p.lon, p.lat, RodzajPunktu.cel, nazwa: p.nazwa),
          ],
        ]),
        tryb: t.tryb,
        powrot: t.rodzaj == RodzajWycieczki.tamIZPowrotem,
        unikajStromych: t.unikajStromych,
        tam: petla ? t.trasa : t.wejscie,
      ),
    );
  }

  /// Dotknięcie mapy w podglądzie: parking pod palcem pokazuje swoją trasę.
  Future<void> _klikniecieWPodgladzie(Point<double> ekran) async {
    final trasy = _podglad;
    if (trasy == null) return;
    final parkingi = trasy.zTrasami;
    final i = await _najblizszyNaEkranie(ekran, [for (final p in parkingi) LatLng(p.lat, p.lon)]);
    if (i == null || !mounted || !identical(_podglad, trasy)) return;
    final p = parkingi[i];
    if (identical(p, _podgladana?.parking)) return;
    final opcje = trasy.opcje(p);
    if (opcje.isNotEmpty) await _podejrzyj(opcje.first.trasa);
  }

  Future<void> _dodajWarstwyPodgladu(MapLibreMapController c) async {
    await c.addGeoJsonSource('podglad-trasa', _pustyGeojson);
    await c.addLineLayer(
      'podglad-trasa',
      'podglad-trasa-obrys',
      const LineLayerProperties(lineColor: '#ffffff', lineWidth: 8, lineOpacity: 0.9, lineJoin: 'round', lineCap: 'round'),
      enableInteraction: false,
    );
    await c.addLineLayer(
      'podglad-trasa',
      'podglad-trasa-linia',
      const LineLayerProperties(lineColor: _kolorTrasy, lineWidth: 5, lineJoin: 'round', lineCap: 'round'),
      enableInteraction: false,
    );
    await c.addGeoJsonSource('podglad-punkty', _pustyGeojson);
    await c.addCircleLayer(
      'podglad-punkty',
      'podglad-punkty-kola',
      const CircleLayerProperties(
        circleRadius: [
          'match',
          ['get', 'r'],
          'parking',
          13,
          'wybrany',
          17,
          8.5,
        ],
        circleColor: [
          'match',
          ['get', 'r'],
          'parking',
          '#1565c0',
          'wybrany',
          _kolorTrasy,
          '#c62828',
        ],
        circleStrokeColor: '#ffffff',
        circleStrokeWidth: 3,
      ),
      enableInteraction: false,
    );
    await c.addSymbolLayer(
      'podglad-punkty',
      'podglad-punkty-litery',
      const SymbolLayerProperties(
        textField: ['get', 'litera'],
        textFont: ['NotoSans-Medium'],
        textSize: 16,
        textColor: '#ffffff',
        textAllowOverlap: true,
        textIgnorePlacement: true,
      ),
      enableInteraction: false,
    );
  }

  Future<void> _rysujPodglad() async {
    final c = _mapa;
    if (c == null || !_stylGotowy) return;
    final trasy = _podglad, wybrana = _podgladana;
    Map<String, dynamic> punkt(ObiektNaMapie o, String r, String litera) => {
          'type': 'Feature',
          'properties': <String, dynamic>{'r': r, 'litera': litera},
          'geometry': {
            'type': 'Point',
            'coordinates': [o.lon, o.lat],
          },
        };
    await c.setGeoJsonSource('podglad-trasa', wybrana?.trasa.geojson ?? _pustyGeojson);
    await c.setGeoJsonSource(
      'podglad-punkty',
      trasy == null
          ? _pustyGeojson
          : {
              'type': 'FeatureCollection',
              'features': [
                punkt(trasy.szczyt, 'szczyt', ''),
                for (final p in trasy.zTrasami)
                  punkt(p, identical(p, wybrana?.parking) ? 'wybrany' : 'parking', 'P'),
              ],
            },
    );
  }

  /// Wysokość karty podglądu z marginesem (logiczne piksele).
  double get _wysokoscKartyPodgladu => (_prostokat(_kluczPodpowiedzi)?.height ?? 200) + 24;

  /// Czy cała trasa [t] jest w widocznej części mapy (nad kartą).
  Future<bool> _podgladWKadrze(TrasaZParkingu t) async {
    final c = _mapa;
    if (c == null) return true;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return true;
    final kadr = await c.getVisibleRegion();
    if (!mounted) return true;
    final (sw, ne) = (kadr.southwest, kadr.northeast);
    final dol =
        sw.latitude + (ne.latitude - sw.latitude) * _wysokoscKartyPodgladu / MediaQuery.sizeOf(context).height;
    return t.trasa.punkty.every(
      (p) => p.lat >= dol && p.lat <= ne.latitude && p.lon >= sw.longitude && p.lon <= ne.longitude,
    );
  }

  /// Kadr na szczyt, wszystkie parkingi podglądu i pokazaną trasę, żeby dało się od razu
  /// dotknąć następnego parkingu.
  Future<void> _dopasujPodglad() async {
    final trasy = _podglad;
    if (trasy == null) return;
    // karta musi się najpierw narysować, żeby było wiadomo, ile mapy zasłania
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !identical(_podglad, trasy)) return;
    await _kadr(
      [
        (trasy.szczyt.lat, trasy.szczyt.lon),
        for (final p in trasy.zTrasami) (p.lat, p.lon),
        for (final p in _podgladana?.trasa.punkty ?? const <PunktTrasy>[]) (p.lat, p.lon),
      ],
      // miejsce od razu na wyższą kartę z opisem trasy: po dotknięciu parkingu mapa nie skacze
      dol: max(_wysokoscKartyPodgladu, 220) + 16,
    );
  }
}
