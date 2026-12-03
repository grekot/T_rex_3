part of 'ekran_mapy.dart';

/// Moje miejsca na ekranie mapy: zapisywanie z menu mapy, karta po dotknięciu znaczka, lista.
/// Osobny plik, żeby w `ekran_mapy.dart` były tylko wpięcia.
extension _MojeMiejscaNaMapie on _EkranMapyState {
  MagazynMiejsc get _miejsca => MojeMiejsca.magazyn;

  /// Słuchacz magazynu: miejsca na mapie po każdej zmianie (także z konta).
  void _rysujMiejsca() {
    final c = _mapa;
    if (c != null && _stylGotowy) _warstwaMiejsc.odswiez(c, _miejsca.miejsca);
  }

  /// Okno „Zapisz miejsce” w punkcie z menu mapy (z nazwą obiektu spod palca, jeśli jest).
  Future<void> _zapiszMiejsce(double lon, double lat, String? nazwa) async {
    final d = await _okno(() => oknoMiejsca(context, nazwa: nazwaBezWysokosci(nazwa)));
    if (d == null || !mounted) return;
    final m = await _miejsca.dodaj(nazwa: d.nazwa, rodzaj: d.rodzaj, notatka: d.notatka, lat: lat, lon: lon);
    _komunikat('Zapisano „${m.nazwa}”. Znajdziesz je w menu → Moje miejsca.');
  }

  /// Moje miejsce pod palcem (dotknięcie mapy), jeśli jest.
  Future<Miejsce?> _miejscePod(Point<double> ekran) async {
    final c = _mapa;
    if (c == null || !_stylGotowy) return null;
    return _warstwaMiejsc.pod(
      c,
      ekran,
      _miejsca.miejsca,
      skalaEkranu: kIsWeb ? 1.0 : MediaQuery.devicePixelRatioOf(context),
    );
  }

  /// Karta miejsca; „Dodaj do trasy” otwiera zwykłe menu punktu w tym miejscu, z nazwą miejsca.
  Future<void> _kartaMiejsca(Miejsce m) async {
    final naTrase = await _okno(() => kartaMiejsca(context, _miejsca, m, naTrase: !_nawiguje));
    final c = _mapa;
    if (!naTrase || !mounted || c == null) return;
    final aktualne = _miejsca.miejsce(m.id) ?? m;
    final naEkranie = await c.toScreenLocation(LatLng(aktualne.lat, aktualne.lon));
    if (!mounted) return;
    await _menuMapy(
      Point(naEkranie.x.toDouble(), naEkranie.y.toDouble()),
      LatLng(aktualne.lat, aktualne.lon),
      miejsce: (aktualne.lon, aktualne.lat, aktualne.nazwa),
    );
  }

  /// Lista moich miejsc; wybrane miejsce: mapa leci do niego.
  Future<void> _mojeMiejsca() async {
    final m = await _okno(
      () => Navigator.of(context).push<Miejsce>(
        MaterialPageRoute(
          builder: (_) => EkranMiejsc(
            magazyn: _miejsca,
            lat: _srodek.latitude,
            lon: _srodek.longitude,
            zalogowany: Konto.uzytkownik != null,
          ),
        ),
      ),
    );
    if (m == null || !mounted) return;
    // jak po wyszukiwaniu: poczekać na koniec animacji zamykania ekranu
    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (mounted) await _doMiejsca(m);
  }

  /// Mapa leci do miejsca (co najmniej zoom 15), a po chwili pokazuje jego kartę.
  Future<void> _doMiejsca(Miejsce m, {bool karta = false}) async {
    final c = _mapa;
    if (c == null || !_stylGotowy) return;
    final zoom = max(c.cameraPosition?.zoom ?? 15, 15.0);
    await c.animateCamera(CameraUpdate.newLatLngZoom(LatLng(m.lat, m.lon), zoom));
    if (karta && mounted) await _kartaMiejsca(m);
  }
}
