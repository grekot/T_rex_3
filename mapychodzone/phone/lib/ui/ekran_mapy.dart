import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../dane/adres_danych.dart';
import '../dane/katalog.dart';
import '../dane/magazyn.dart';
import '../dane/mapa_trasy_offline.dart';
import '../dane/mozaika.dart';
import '../dane/serwer_kafli.dart';
import '../dane/zrodlo.dart';
import '../eksport/udostepnij.dart';
import '../konto/konto.dart';
import '../konto/trasy_w_chmurze.dart';
import '../konto/zapisana_trasa.dart';
import '../pamiec/pamiec.dart';
import '../mapa/mysz.dart';
import '../mapa/o_miejscu.dart';
import '../mapa/punkty_nazwane.dart';
import '../mapa/wyszukiwanie.dart';
import '../mapa/kafle_trasy.dart';
import '../mapa/zdjecia.dart';
import '../mapa/zdjecia_offline.dart';
import '../miejsca/magazyn_miejsc.dart';
import '../miejsca/miejsce.dart';
import '../miejsca/moje_miejsca.dart';
import '../miejsca/warstwa_miejsc.dart';
import '../teren/model_terenu.dart';
import '../teren/pmtiles.dart';
import '../trasa/brouter.dart';
import '../trasa/gpx.dart';
import '../trasa/na_przelaj.dart';
import '../trasa/nawigacja.dart';
import '../trasa/plan.dart';
import '../trasa/trasa.dart';
import '../trasa/trasy_na_szczyt.dart';
import '../urzadzenie.dart';
import '../wedrowki/magazyn_wedrowek.dart';
import '../wedrowki/rejestrator.dart';
import '../wedrowki/slad.dart';
import 'ekran_moich_tras.dart';
import 'ekran_startowy.dart';
import 'ekran_wedrowek.dart';
import 'ekran_wyszukiwania.dart';
import 'import_gpx.dart';
import 'ekran_regionow.dart';
import 'karta_miejsca.dart';
import 'o_aplikacji.dart';
import 'panel_nawigacji.dart';
import 'panel_trasy.dart';
import 'punkty_got.dart';
import 'trasy_na_szczyt.dart';
import 'ekran_miejsc.dart';
import 'okna_miejsc.dart';

part 'ekran_mapy_miejsca.dart';
part 'ekran_mapy_podglad.dart';

const _kolorTrasy = '#d81b60';
const _pustyGeojson = <String, dynamic>{'type': 'FeatureCollection', 'features': <dynamic>[]};

/// Mapa offline regionu z planowaniem trasy.
///
/// Przytrzymanie palca (w przeglądarce kliknięcie prawym przyciskiem): w tym miejscu pojawia się
/// kółko i menu z rodzajem punktu – start, cel, punkt „przez” (prowadź tędy), przystanek (cel
/// pośredni) albo nowy cel. W przeglądarce lewy przycisk przesuwa mapę (web/index.html).
/// Punkty trasy: lista w panelu albo dotknięcie punktu – zmiana rodzaju, usunięcie
/// albo „postaw w nowym miejscu” (następne dotknięcie mapy przenosi punkt).
/// BRouter liczy trasę (w telefonie offline, w przeglądarce przez brouter.de) w wybranym trybie (szlakami, ze skrótami, najkrócej),
/// opcjonalnie omijając strome podejścia.
/// Po zalogowaniu trasę można zapisać na koncie i otworzyć w telefonie albo w przeglądarce („Moje trasy”).
class EkranMapy extends StatefulWidget {
  const EkranMapy({
    super.key,
    required this.dane,
    required this.katalog,
    this.naStart,
    this.otworz,
    this.pokaz,
    this.doAktualizacji = const [],
  });

  final ZrodloDanych dane;
  final Katalog katalog;

  /// Pobrane regiony z nowszą wersją na serwerze: po otwarciu mapy komunikat z „Zaktualizuj”.
  final List<RegionPaczki> doAktualizacji;

  /// Region, na którym mapa ma się otworzyć (np. po pobraniu); bez niego – ostatni widok.
  /// Mapa nie jest przywiązana do regionu: pokazuje wszystkie, pobrane i z serwera.
  final RegionPaczki? naStart;

  /// Zapisana trasa do pokazania od razu (otwarta z „Moich tras” w innym regionie).
  final ZapisanaTrasa? otworz;

  /// Miejsce z wyszukiwania w innym regionie: mapa leci do niego po wczytaniu.
  final ObiektNaMapie? pokaz;

  @override
  State<EkranMapy> createState() => _EkranMapyState();
}

class _EkranMapyState extends State<EkranMapy> {
  MapLibreMapController? _mapa;
  String? _styl;
  String? _bladStylu;
  bool _stylGotowy = false;
  bool _lokalizacja = false;
  bool _sledzi = false;

  /// Wszystkie regiony jako jedna mapa (kafelki, punkty, model terenu).
  late final Mozaika _mozaika = Mozaika(widget.katalog, lokalny: widget.dane.lokalny, online: kafleOnline);
  late final CameraPosition _startKamery = _poczatkowaKamera();

  /// Środek mapy po ostatnim ruchu; region pod nim to „bieżący” (wyszukiwanie, menu).
  late LatLng _srodek = _startKamery.target;
  RegionPaczki? get _region => _mozaika.regionW(_srodek.longitude, _srodek.latitude);

  /// Cechy GeoJSON punktów (szczyty, schroniska…) wczytanych regionów; na mapie wszystkie razem.
  final Map<String, List<Object?>> _cechyPunktow = {};
  final Map<String, Future<void>> _wczytywaniePunktow = {};

  /// Indeks punktów całej Europy do wyszukiwania ([_punktyEuropy]).
  Future<PunktyNazwane?>? _europa;

  PlanTrasy _plan = const PlanTrasy();
  TrybTrasy _tryb = TrybTrasy.szlakami;
  bool _powrot = false;
  bool _unikajStromych = false;

  /// Opcja „Szlaki rowerowe” (zapamiętana: telefon w [Magazyn], przeglądarka w localStorage):
  /// szlaki rowerowe na mapie, a tryb Rowerem prowadzi po nich ([parametryTrasy]).
  late bool _szlakiRowerowe = switch (widget.dane) {
    final Magazyn m => m.szlakiRowerowe,
    _ => odczytajUstawienie('rowery') == '1',
  };

  /// Punkt planu czekający na nowe miejsce (następne dotknięcie albo przytrzymanie mapy).
  int? _przenoszony;
  bool _rysujePunkty = false;
  bool _punktyDoOdswiezenia = false;

  /// Trasa „tam” z BRoutera; pokazywana [_trasa] to ona albo ona z powrotem.
  Trasa? _trasaTam;
  Trasa? _trasa;
  List<Odcinek> _odcinki = const [];
  bool _liczy = false;
  String? _bladTrasy;
  int _numerObliczenia = 0;

  /// Trasa z konta, którą teraz pokazujemy i zmieniamy („Zapisz zmiany” ją nadpisze).
  /// Trasa wczytana z pliku GPX też tu jest, ale bez id (jeszcze nie zapisana).
  ZapisanaTrasa? _zapisana;

  /// Punkty z wczytanego pliku GPX z dala od trasy (znaczniki na mapie, bez zapisu).
  List<PunktGpx> _punktyGpx = const [];

  /// Kamera ma objąć całą trasę, gdy mapa będzie gotowa.
  bool _dopasujKamere = false;

  /// Panel trasy zwinięty do jednego paska (cała mapa widoczna).
  bool _panelZwiniety = false;

  /// Punkt planu wskazany kursorem na liście punktów (podświetlony na mapie).
  int? _podswietlony;

  final _kluczPanelu = GlobalKey();
  final _kluczProfilu = GlobalKey();

  /// Szerokie okno (komputer, tablet poziomo): panel trasy po prawej, profil wysokości na dole.
  static const _szerokoscPanelu = 380.0;
  bool get _szeroki => MediaQuery.sizeOf(context).width >= 900;
  bool get _panelBoczny => _szeroki && _podglad == null && !_plan.pusty && !(_nawiguje && _trasa != null);
  final _kluczMenu = GlobalKey();
  final _kluczPozycji = GlobalKey();
  final _kluczPodpowiedzi = GlobalKey();
  final _kluczSzukania = GlobalKey();
  final _kluczWarstw = GlobalKey();

  /// Zdjęcia lotnicze zamiast mapy (lasy, cieniowanie, poziomice pod zdjęciem; drogi, szlaki i napisy
  /// nad nim). W przeglądarce zapamiętane między wizytami.
  bool _zdjecia = odczytajUstawienie('zdjecia') == '1';
  bool _zdjeciaDodane = false;

  /// Zdjęcia zapisane w telefonie (pas wzdłuż tras), warstwa `file://` nad zdjęciami z sieci.
  ZdjeciaOffline? _zdjeciaOff;

  Future<ZdjeciaOffline> get _zdjeciaOffline async => _zdjeciaOff ??= ZdjeciaOffline(await Urzadzenie.katalog());

  static const _idZdjecOffline = 'zdjecia-offline';

  /// Punkty nazwane regionów: przyciąganie punktów trasy i wyszukiwanie.
  final Map<String, PunktyNazwane> _punktyRegionow = {};
  TrasyWChmurze? _repo;

  // ---- nawigacja ----

  /// Test w przeglądarce bez GPS: `--dart-define=SYMULACJA=true` (pozycja jedzie po trasie
  /// i w jednym miejscu schodzi z niej, żeby sprawdzić alarm).
  static const _symulacja = bool.fromEnvironment('SYMULACJA');
  Nawigator? _nawigator;
  StanNawigacji? _stanNawigacji;
  bool _ekranNieGasnie = true;
  Timer? _zegarSymulacji;
  double _metrySymulacji = 0;
  DateTime _ostatniAlarm = DateTime(2000);

  /// Ostatnia pozycja w nawigacji (lon, lat) i wyznaczone z niej dojście z powrotem do trasy.
  (double, double)? _pozycjaNawigacji;
  Map<String, dynamic>? _doTrasy;
  bool _liczyDoTrasy = false;

  bool get _nawiguje => _nawigator != null;

  // ---- nagrywanie wędrówki (usługa Nagrywanie.kt) ----
  bool _nagrywa = false;

  /// Nawigacja sama włączyła nagrywanie (pozycje przy wygaszonym ekranie); po jej końcu pytamy o zapis.
  bool _nagrywanieOdNawigacji = false;
  final List<PunktSladu> _slad = [];
  StatystykiSladu? _statystykiNagrania;
  DateTime? _poczatekNagrania;
  StreamSubscription<PunktSladu>? _subPozycji;
  int _ostatnieLiczenie = 0;

  /// Zapisana wędrówka pokazana na mapie (z „Moich wędrówek”).
  Wedrowka? _pokazywana;
  MagazynWedrowek? _wedrowki;

  Future<MagazynWedrowek> get _magazynWedrowek async => _wedrowki ??= MagazynWedrowek(await Urzadzenie.katalog());

  /// Podgląd tras z parkingów (ekran_mapy_podglad.dart): null = nie ma podglądu.
  TrasyZParkingow? _podglad;

  /// Trasa narysowana w podglądzie; null = same parkingi.
  TrasaZParkingu? _podgladana;

  void _odswiez(VoidCallback zmiana) {
    if (mounted) setState(zmiana);
  }

  /// Moje miejsca na mapie (ekran_mapy_miejsca.dart).
  final _warstwaMiejsc = WarstwaMiejsc();
  void _miejscaZmienione() => _rysujMiejsca();

  /// Konto wczytuje się w tle (main.dart): po nim pokazujemy „Zapisz” i logowanie.
  void _kontoGotowe() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    Konto.gotowe.removeListener(_kontoGotowe);
    przestanSluchacOtwartychPlikow();
    MojeMiejsca.magazyn.removeListener(_miejscaZmienione);
    _podglad?.dispose();
    _subPozycji?.cancel();
    _zegarSymulacji?.cancel();
    if (_nawiguje) Urzadzenie.ekranWlaczony(false);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.otworz case final t?) {
      _wczytajZapisana(t);
      _dopasujKamere = true;
    }
    _wczytajStyl();
    Konto.gotowe.addListener(_kontoGotowe);
    MojeMiejsca.magazyn.addListener(_miejscaZmienione);
    // w przeglądarce pytanie o lokalizację dopiero po dotknięciu „moja pozycja”
    if (!kIsWeb) _zapytajOLokalizacje();
    // usługa mogła nagrywać, gdy aplikacja była zamknięta: wracamy do nagrania
    if (Rejestrator.dostepny) _wznowNagrywanie();
    // plik GPX otwarty z innej aplikacji („Otwórz za pomocą”, „Udostępnij”)
    sluchajOtwartychPlikow(_wczytajGpx, (e) => _komunikat('Nie udało się otworzyć pliku: $e'));
    if (widget.doAktualizacji.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _pokazAktualizacje());
  }

  /// Komunikat po starcie: pobrany region ma nowszą wersję na serwerze (np. poprawione punkty).
  void _pokazAktualizacje() {
    if (!mounted) return;
    final nazwy = widget.doAktualizacji.map((r) => r.nazwa).join(', ');
    final tekst = widget.doAktualizacji.length == 1
        ? 'Jest nowsza wersja regionu $nazwy.'
        : 'Są nowsze wersje regionów: $nazwy.';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tekst),
        duration: const Duration(seconds: 12),
        action: SnackBarAction(label: 'Zaktualizuj', onPressed: _otworzRegiony),
      ),
    );
  }

  void _otworzRegiony() {
    if (widget.dane case final Magazyn magazyn) {
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => EkranRegionow(magazyn: magazyn)));
    }
  }

  Future<void> _wczytajStyl() async {
    try {
      final d = widget.dane;
      final szablon = await d.tekst(widget.katalog.styl.plik);
      final String Function(Warstwa) kafle;
      var glify = d.adresGlifow;
      if (d case final Magazyn m) {
        final serwer = await SerwerKafli.uruchom(m);
        serwer
          ..mozaika = _mozaika
          ..zapomnijArchiwa();
        kafle = serwer.szablon;
        // przez serwer, nie file://: brak zakresu glifów to wtedy pusty zakres, a nie pusta mapa
        glify = serwer.adresGlifow;
      } else {
        ustawRegionyWww(_mozaika.jsonDlaStrony(d.adres));
        kafle = (w) => 'mozaika://${w.name}/{z}/{x}/{y}';
      }
      setState(() {
        _styl = stylMozaiki(
          szablon,
          kafle: kafle,
          granice: _mozaika.granice,
          tlo: widget.katalog.tlo,
          szlakiEuropa: widget.katalog.szlakiEuropa,
          online: _mozaika.online != null,
          rowery: _szlakiRowerowe,
          glify: glify,
          sprite: d.adresSprite,
        );
      });
    } on Object catch (e) {
      setState(() => _bladStylu = 'Nie udało się wczytać stylu mapy: $e');
    }
  }

  /// Widok na starcie: wskazany region, ostatni widok, pobrany region albo Tatry.
  CameraPosition _poczatkowaKamera() {
    if (widget.naStart case final r?) return CameraPosition(target: LatLng(r.srodekLat, r.srodekLon), zoom: 11);
    final zapis = switch (widget.dane) {
      final Magazyn m => m.kamera,
      _ => odczytajUstawienie('kamera'),
    };
    final l = zapis?.split(',').map(double.tryParse).toList();
    // ostatni widok: w trybie online gdziekolwiek, bez niego tylko w regionie (poza nim pusta mapa)
    if (l != null && l.length == 3 && !l.contains(null) && (_mozaika.online != null || _mozaika.regionW(l[1]!, l[0]!) != null)) {
      return CameraPosition(target: LatLng(l[0]!, l[1]!), zoom: l[2]!);
    }
    final k = widget.katalog;
    final r = k.regiony.where(_mozaika.regionLokalny).firstOrNull ?? k.region('tatry-pieniny') ?? k.regiony.first;
    return CameraPosition(target: LatLng(r.srodekLat, r.srodekLon), zoom: 11);
  }

  /// Po ruchu mapy: zapamiętuje widok i dokłada punkty regionów, które weszły w kadr.
  void _poRuchuMapy() {
    final p = _mapa?.cameraPosition;
    if (p == null) return;
    _srodek = p.target;
    final zapis =
        '${p.target.latitude.toStringAsFixed(5)},${p.target.longitude.toStringAsFixed(5)},'
        '${p.zoom.toStringAsFixed(2)}';
    if (widget.dane case final Magazyn m) {
      m.zapiszKamere(zapis);
    } else {
      zapiszUstawienie('kamera', zapis);
    }
    // punkty styl pokazuje od z9; przy oddaleniu nie wczytujemy ich dla całego kraju
    if (p.zoom >= 9) _punktyWidoku();
  }

  Future<void> _punktyWidoku() async {
    final c = _mapa;
    if (c == null || !_stylGotowy) return;
    final b = await c.getVisibleRegion();
    final widok = [b.southwest.longitude, b.southwest.latitude, b.northeast.longitude, b.northeast.latitude];
    final nowe = [
      for (final r in _mozaika.regionyW(widok))
        if (r.punkty != null && !_cechyPunktow.containsKey(r.id)) r,
    ];
    if (nowe.isEmpty) return;
    await Future.wait(nowe.map(_punktyRegionu));
    await _pokazPunktyRegionow();
  }

  /// Wczytuje punkty regionu (z telefonu albo z serwera), raz; po błędzie (np. brak sieci) spróbujemy później.
  Future<void> _punktyRegionu(RegionPaczki r) {
    final p = r.punkty;
    if (p == null || _cechyPunktow.containsKey(r.id)) return Future.value();
    return _wczytywaniePunktow[r.id] ??= () async {
      try {
        final tekst = await widget.dane.tekst(p.plik);
        _punktyRegionow[r.id] = PunktyNazwane.zGeojson(tekst);
        _cechyPunktow[r.id] = (jsonDecode(tekst) as Map<String, dynamic>)['features'] as List<Object?>;
      } on Object {
        // bez punktów tego regionu
      } finally {
        _wczytywaniePunktow.remove(r.id);
      }
    }();
  }

  Future<void> _pokazPunktyRegionow() async {
    final c = _mapa;
    if (c == null || !_stylGotowy || !mounted) return;
    await c.setGeoJsonSource('punkty', {
      'type': 'FeatureCollection',
      'features': [for (final l in _cechyPunktow.values) ...l],
    });
  }

  Future<void> _zapytajOLokalizacje() async {
    final zgoda = await Urzadzenie.poprosOLokalizacje();
    if (mounted) setState(() => _lokalizacja = zgoda);
  }

  Future<void> _poZaladowaniuStylu() async {
    final c = _mapa;
    if (c == null) return;
    await c.addGeoJsonSource('trasa', _pustyGeojson);
    await c.addLineLayer(
      'trasa',
      'trasa-obrys',
      const LineLayerProperties(
        lineColor: '#ffffff',
        lineWidth: 8,
        lineOpacity: 0.9,
        lineJoin: 'round',
        lineCap: 'round',
      ),
      enableInteraction: false,
    );
    await c.addLineLayer(
      'trasa',
      'trasa-linia',
      const LineLayerProperties(lineColor: _kolorTrasy, lineWidth: 5, lineJoin: 'round', lineCap: 'round'),
      enableInteraction: false,
    );
    // kawałki na przełaj: białe kreski na linii trasy
    await c.addGeoJsonSource('trasa-przelaj', _pustyGeojson);
    await c.addLineLayer(
      'trasa-przelaj',
      'trasa-przelaj-linia',
      const LineLayerProperties(lineColor: '#ffffff', lineWidth: 2, lineDasharray: [2, 2.5], lineJoin: 'round'),
      enableInteraction: false,
    );
    // pod punktami: obwódka punktu wskazanego na liście
    // nagrywany albo zapisany ślad wędrówki
    await c.addGeoJsonSource('slad', _pustyGeojson);
    await c.addLineLayer(
      'slad',
      'slad-linia',
      const LineLayerProperties(
        lineColor: '#1565c0',
        lineWidth: 4,
        lineOpacity: 0.85,
        lineJoin: 'round',
        lineCap: 'round',
      ),
      enableInteraction: false,
    );
    // dojście z powrotem do trasy po zejściu z niej (nawigacja)
    await c.addGeoJsonSource('do-trasy', _pustyGeojson);
    await c.addLineLayer(
      'do-trasy',
      'do-trasy-linia',
      const LineLayerProperties(lineColor: '#ff6f00', lineWidth: 4, lineDasharray: [1.5, 1.2], lineJoin: 'round'),
      enableInteraction: false,
    );
    await _warstwaMiejsc.dodaj(c, () => _miejsca.miejsca);
    await c.addGeoJsonSource('punkt-podswietlony', _pustyGeojson);
    await c.addCircleLayer(
      'punkt-podswietlony',
      'punkt-podswietlony-kolo',
      const CircleLayerProperties(
        circleRadius: 17,
        circleColor: '#ffd600',
        circleOpacity: 0.55,
        circleStrokeColor: '#ff6f00',
        circleStrokeWidth: 3,
      ),
      enableInteraction: false,
    );
    await c.addGeoJsonSource('punkty-trasy', _pustyGeojson);
    await c.addCircleLayer(
      'punkty-trasy',
      'punkty-trasy-kolka',
      const CircleLayerProperties(
        circleRadius: [
          'match',
          ['get', 'r'],
          'przez',
          5.5,
          8.5,
        ],
        circleColor: [
          'match',
          ['get', 'r'],
          'start',
          '#2e7d32',
          'cel',
          '#c62828',
          '#ffffff',
        ],
        circleStrokeColor: [
          'match',
          ['get', 'r'],
          'przystanek',
          _kolorTrasy,
          'przez',
          '#555555',
          '#ffffff',
        ],
        circleStrokeWidth: 3,
      ),
      enableInteraction: false,
    );
    await c.addSymbolLayer(
      'punkty-trasy',
      'punkty-trasy-numery',
      const SymbolLayerProperties(
        textField: ['get', 'nr'],
        textFont: ['NotoSans-Medium'],
        textSize: 11,
        textColor: _kolorTrasy,
        textAllowOverlap: true,
        textIgnorePlacement: true,
      ),
      enableInteraction: false,
    );
    // miejsce wskazane na profilu wysokości
    await c.addGeoJsonSource('punkt-profilu', _pustyGeojson);
    await c.addCircleLayer(
      'punkt-profilu',
      'punkt-profilu-kolo',
      const CircleLayerProperties(
        circleRadius: 7,
        circleColor: '#ff6f00',
        circleStrokeColor: '#ffffff',
        circleStrokeWidth: 3,
      ),
      enableInteraction: false,
    );
    await _dodajWarstwyPodgladu(c);
    // na wierzchu: kółko w miejscu przytrzymania palca (kliknięcia), zanim wybierze się rodzaj punktu
    await c.addGeoJsonSource('punkt-kandydat', _pustyGeojson);
    await c.addCircleLayer(
      'punkt-kandydat',
      'punkt-kandydat-kolo',
      const CircleLayerProperties(
        circleRadius: 9,
        circleColor: '#ffffff',
        circleOpacity: 0.85,
        circleStrokeColor: _kolorTrasy,
        circleStrokeWidth: 3,
      ),
      enableInteraction: false,
    );
    // pozycja w symulacji nawigacji (prawdziwą pozycję rysuje sama mapa)
    await c.addGeoJsonSource('pozycja-symulacja', _pustyGeojson);
    await c.addCircleLayer(
      'pozycja-symulacja',
      'pozycja-symulacja-kolo',
      const CircleLayerProperties(
        circleRadius: 8,
        circleColor: '#1e88e5',
        circleStrokeColor: '#ffffff',
        circleStrokeWidth: 3,
      ),
      enableInteraction: false,
    );
    await dodajWarstwePunktowGpx(c);
    await ustawPunktyGpx(c, _punktyGpx);
    setState(() => _stylGotowy = true);
    await _odswiezWarstwy();
    unawaited(_punktyWidoku());
    if (_dopasujKamere) await _pokazCalaTrase();
    if (widget.pokaz case final o?) await _pokazMiejsce(o);
    if (_zdjecia) await _ustawZdjecia(true);
  }

  Map<String, dynamic> get _punktyGeojson {
    return {
      'type': 'FeatureCollection',
      'features': [
        // w podglądzie tras z parkingów plan jest schowany
        for (final (i, p) in (_podglad == null ? _plan.punkty : const <PunktPlanu>[]).indexed)
          {
            'type': 'Feature',
            'id': 'p$i',
            'properties': <String, dynamic>{'r': p.rodzaj.name, 'nr': _plan.numerPrzystanku(i)?.toString() ?? ''},
            'geometry': {
              'type': 'Point',
              'coordinates': [p.lon, p.lat],
            },
          },
      ],
    };
  }

  /// Rysuje punkty planu. Gdy rysowanie jeszcze trwa, zapamiętujemy tylko, że trzeba
  /// narysować jeszcze raz (zmiany mogą przychodzić szybciej, niż mapa nadąża).
  Future<void> _odswiezPunkty() async {
    final c = _mapa;
    if (c == null || !_stylGotowy) return;
    if (_rysujePunkty) {
      _punktyDoOdswiezenia = true;
      return;
    }
    _rysujePunkty = true;
    try {
      do {
        _punktyDoOdswiezenia = false;
        await c.setGeoJsonSource('punkty-trasy', _punktyGeojson);
      } while (_punktyDoOdswiezenia);
    } finally {
      _rysujePunkty = false;
    }
  }

  Future<void> _odswiezWarstwy() async {
    final c = _mapa;
    if (c == null || !_stylGotowy) return;
    await _odswiezPunkty();
    final t = _podglad == null ? _trasa : null;
    await c.setGeoJsonSource('trasa', t?.geojson ?? _pustyGeojson);
    await c.setGeoJsonSource('trasa-przelaj', t?.geojsonPrzelaj ?? _pustyGeojson);
  }

  /// Stawia przenoszony punkt [i] w miejscu [p] (przyciąga się do nazwanego obiektu w pobliżu).
  void _postawPunkt(int i, LatLng p) {
    setState(() => _przenoszony = null);
    if (i >= _plan.dlugosc) return;
    final (x, y, nazwa) = _przyciagnij(p, przenoszony: i);
    _ustawPlan(_plan.przesun(i, x, y, nazwa: nazwa));
  }

  void _przenies(int i) => setState(() => _przenoszony = i);

  /// Przy nazwanym obiekcie (np. schronisku) punkt trafia dokładnie w niego i dostaje jego nazwę.
  /// Promień zależy od powiększenia (ok. 36 px na ekranie, najwyżej 150 m): z bliska punkt staje
  /// tam, gdzie kliknięto, choćby szczyt był 100 m obok (Zawadzka, 30.11).
  ///
  /// Obiekt, na którym stoi już punkt trasy, nie przyciąga (poza punktem [przenoszony], który
  /// właśnie zmienia miejsce i może wrócić tam, gdzie był).
  (double, double, String?) _przyciagnij(LatLng p, {int? przenoszony}) {
    ObiektNaMapie? obiekt;
    var najblizej = double.infinity;
    final zoom = _mapa?.cameraPosition?.zoom;
    final promien = zoom == null ? 150.0 : PunktyNazwane.promienPrzyciagania(p.latitude, zoom);
    final zajete = [
      for (final (i, q) in _plan.punkty.indexed)
        if (i != przenoszony) (q.lon, q.lat),
    ];
    for (final punkty in _punktyRegionow.values) {
      final o = punkty.najblizszy(p.longitude, p.latitude, promienM: promien, zajete: zajete);
      if (o == null) continue;
      final d = odlegloscM(p.latitude, p.longitude, o.lat, o.lon);
      if (d < najblizej) (obiekt, najblizej) = (o, d);
    }
    return obiekt == null ? (p.longitude, p.latitude, null) : (obiekt.lon, obiekt.lat, obiekt.opis);
  }

  void _ustawPlan(PlanTrasy plan) {
    // podświetlenie zostaje tylko przy tym samym punkcie na tym samym miejscu listy
    // (np. po dodaniu punktu na końcu); usunięty, przeniesiony albo przesunięty w kolejności znika
    final i = _podswietlony;
    if (i != null &&
        !(i < plan.dlugosc && i < _plan.dlugosc && identical(plan.punkty[i], _plan.punkty[i]))) {
      _podswietl(null);
    }
    setState(() {
      _plan = plan;
      _przenoszony = null;
      _bladTrasy = null;
      if (plan.dlugosc < 2) {
        _trasaTam = null;
        _trasa = null;
        _odcinki = const [];
      }
    });
    _przelicz();
  }

  /// W przeglądarce mapa (element HTML pod Flutterem) dostaje też kliknięcia w panel, przyciski
  /// i menu. Dlatego każde dotknięcie nakładki zapisuje czas, a mapa ignoruje kliknięcia
  /// tuż po nim (zdarzenie „click” przychodzi po puszczeniu przycisku, „dblclick” po drugim).
  DateTime _dotykNakladki = DateTime(2000);

  /// Ile okien (arkuszy, dialogów, ekranów) leży teraz nad mapą. Licznik, nie flaga: pozycja menu
  /// zamyka arkusz i od razu otwiera następne okno, a arkusz kończy się dopiero po chwili.
  int _otwarteOkna = 0;

  bool get _klikDlaNakladki =>
      _otwarteOkna > 0 || DateTime.now().difference(_dotykNakladki) < const Duration(milliseconds: 500);

  Widget _nakladka(GlobalKey klucz, Widget child) =>
      Listener(key: klucz, onPointerDown: (_) => _dotykNakladki = DateTime.now(), child: child);

  /// Ostatnio wysłane stronie położenie nakładek (przeglądarka), żeby nie wysyłać tego samego.
  String _wyslaneNakladki = '';

  Rect? _prostokat(GlobalKey klucz) {
    final box = klucz.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Mówi stronie (web/index.html), gdzie są panel i przyciski oraz czy okno zakrywa mapę:
  /// tam kółko i prawy przycisk nie działają na mapę.
  void _odswiezNakladki() {
    if (!kIsWeb || !mounted) return;
    final prostokaty = [
      for (final k in [
        _kluczPanelu,
        _kluczProfilu,
        _kluczMenu,
        _kluczSzukania,
        _kluczPozycji,
        _kluczWarstw,
        _kluczPodpowiedzi,
      ])
        ?_prostokat(k),
    ];
    final okno = _otwarteOkna > 0;
    final opis = '$okno $prostokaty';
    if (opis == _wyslaneNakladki) return;
    _wyslaneNakladki = opis;
    ustawNakladki(prostokaty, okno: okno);
  }

  Future<T> _okno<T>(Future<T> Function() otworz) async {
    _otwarteOkna++;
    _odswiezNakladki();
    try {
      return await otworz();
    } finally {
      // kliknięcie, które zamknęło okno, dociera do mapy chwilę później
      _otwarteOkna--;
      _dotykNakladki = DateTime.now();
      _odswiezNakladki();
    }
  }

  Future<T?> _arkusz<T>(WidgetBuilder builder) =>
      _okno(() => showModalBottomSheet<T>(context: context, builder: builder));

  /// Przytrzymanie palca (telefon) albo prawy przycisk myszy (przeglądarka: web/index.html zamienia
  /// „contextmenu” na „dblclick”, który wtyczka podaje jako długie dotknięcie): kółko w tym miejscu
  /// i menu z rodzajem punktu.
  Future<void> _przytrzymanie(Point<double> ekran, LatLng p) async {
    // podczas nawigacji trasy nie zmieniamy (przypadkowe dotknięcie w kieszeni)
    // w podglądzie tras z parkingów też nie (plan jest schowany)
    if (_klikDlaNakladki || _nawiguje || _podglad != null) return;
    if (_przenoszony case final i?) return _postawPunkt(i, p);
    if (!kIsWeb) HapticFeedback.mediumImpact();
    await _menuMapy(ekran, p);
  }

  /// Dodaje punkt wybranego rodzaju: start, cel (przedłuża trasę), przez, przystanek
  /// albo „nowyStart” (start przeniesiony w to miejsce).
  void _dodajPunkt(String? wybor, double x, double y, String? nazwa) {
    if (wybor == null) return;
    _ustawPlan(switch (wybor) {
      'przez' => _plan.wstaw(x, y, RodzajPunktu.przez, nazwa: nazwa),
      'przystanek' => _plan.wstaw(x, y, RodzajPunktu.przystanek, nazwa: nazwa),
      'nowyStart' || 'nowyCel' => _plan.przesun(0, x, y, nazwa: nazwa),
      'start' => _plan.dodajStart(x, y, nazwa: nazwa),
      'celPierwszy' => PlanTrasy.odCelu(x, y, nazwa: nazwa),
      _ => _plan.dodajNaKoncu(x, y, nazwa: nazwa),
    });
  }

  /// Punkt planu pod miejscem kliknięcia (do ok. 28 px), jeśli jest.
  Future<int?> _punktPod(Point<double> ekran) async {
    return _najblizszyNaEkranie(ekran, [for (final q in _plan.punkty) LatLng(q.lat, q.lon)]);
  }

  /// Numer punktu z [punkty] najbliższego miejscu kliknięcia (do ok. 28 px), jeśli jest.
  Future<int?> _najblizszyNaEkranie(Point<double> ekran, List<LatLng> punkty) async {
    final c = _mapa;
    if (c == null || punkty.isEmpty) return null;
    final naEkranie = await c.toScreenLocationBatch(punkty);
    if (!mounted) return null;
    final prog = 28 * MediaQuery.devicePixelRatioOf(context);
    int? trafiony;
    var najblizej = double.infinity;
    for (final (i, q) in naEkranie.indexed) {
      final d = sqrt(pow(q.x - ekran.x, 2) + pow(q.y - ekran.y, 2));
      if (d < prog && d < najblizej) {
        najblizej = d;
        trafiony = i;
      }
    }
    return trafiony;
  }

  /// Dotknięcie mapy: stawia przenoszony punkt, a jeśli blisko punktu trasy – menu tego punktu.
  Future<void> _klikniecie(Point<double> ekran, LatLng p) async {
    if (_klikDlaNakladki || _nawiguje) return;
    if (_podglad != null) return _klikniecieWPodgladzie(ekran);
    if (_przenoszony case final i?) return _postawPunkt(i, p);
    // znacznik miejsca z wyszukiwania i jego pasek znikają przy następnym dotknięciu mapy
    _pokazKandydata(null);
    if (_pasekMiejsca case final p?) p.close();
    final trafiony = await _punktPod(ekran);
    if (!mounted) return;
    if (trafiony != null) return _menuPunktu(trafiony);
    if (await _miejscePod(ekran) case final m?) return _kartaMiejsca(m);
    if (_szczytPod(p) ?? await _szczytBazyPod(ekran, p) case final s?) {
      if (mounted) return _kartaSzczytu(ekran, s);
    }
  }

  /// Szczyt z mapy bazowej pod palcem (poza regionami: Słowenia, Alpy…), z narysowanych na
  /// ekranie (ok. 30 px wokół dotknięcia), najbliższy miejscu dotknięcia.
  Future<ObiektNaMapie?> _szczytBazyPod(Point<double> ekran, LatLng p) async {
    final c = _mapa, styl = _styl;
    if (c == null || styl == null || !_stylGotowy || !styl.contains('"$warstwaSzczytowBazy"')) return null;
    // w telefonie punkt kliknięcia jest w pikselach ekranu, w przeglądarce w pikselach CSS
    final r = 30 * (kIsWeb ? 1.0 : MediaQuery.devicePixelRatioOf(context));
    final List cechy;
    try {
      cechy = await c.queryRenderedFeaturesInRect(
        Rect.fromCenter(center: Offset(ekran.x, ekran.y), width: 2 * r, height: 2 * r),
        [warstwaSzczytowBazy, if (styl.contains('"tlo-$warstwaSzczytowBazy"')) 'tlo-$warstwaSzczytowBazy'],
        null,
      );
    } on Object {
      return null;
    }
    ObiektNaMapie? wynik;
    var najblizej = double.infinity;
    for (final cecha in cechy.whereType<Map<dynamic, dynamic>>()) {
      final s = szczytZMapyBazowej(cecha);
      if (s == null) continue;
      final d = odlegloscM(p.latitude, p.longitude, s.lat, s.lon);
      if (d < najblizej) (wynik, najblizej) = (s, d);
    }
    return wynik;
  }

  /// Opisy i zdjęcia szczytów, schronisk i przełęczy z sieci (Wikipedia, Wikimedia Commons),
  /// zapamiętane do końca sesji.
  final _oMiejscu = OMiejscu();

  /// Szczyt, schronisko, chatka, przełęcz albo wieża w miejscu dotknięcia (ok. 30 px na ekranie,
  /// najwyżej 300 m; szczyt ma pierwszeństwo: [miejsceDoKarty]), jeśli jest.
  ObiektNaMapie? _szczytPod(LatLng p) {
    final zoom = _mapa?.cameraPosition?.zoom;
    final promien = zoom == null ? 150.0 : PunktyNazwane.promienPrzyciagania(p.latitude, zoom, piksele: 30, maks: 300);
    final obiekty = [for (final punkty in _punktyRegionow.values) ...punkty.obiekty];
    return miejsceDoKarty(obiekty, p.latitude, p.longitude, promienM: promien, zoom: zoom);
  }

  /// Karta szczytu (schroniska, przełęczy…): opis i zdjęcia; „Dodaj do trasy” otwiera zwykłe menu
  /// punktu w tym miejscu.
  Future<void> _kartaSzczytu(Point<double> ekran, ObiektNaMapie s) async {
    final wybor = await _okno(
      () => showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        constraints: const BoxConstraints(maxWidth: 640),
        builder: (ctx) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.75),
          child: KartaMiejsca(
            obiekt: s,
            zrodlo: _oMiejscu,
            naTrase: () => Navigator.pop(ctx, 'trasa'),
            trasyZParkingow: _nawiguje ? null : () => Navigator.pop(ctx, 'parkingi'),
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (wybor == 'trasa') await _menuMapy(ekran, LatLng(s.lat, s.lon));
    if (wybor == 'parkingi') await _trasyZParkingow(s);
  }

  /// Pasek „Szczyt: … / Dodaj do trasy” po wyszukaniu miejsca (null = nie ma go na ekranie).
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _pasekMiejsca;

  /// Kółko w miejscu, gdzie stanie nowy punkt (null = schowaj).
  Future<void> _pokazKandydata((double, double)? miejsce) async {
    final c = _mapa;
    if (c == null || !_stylGotowy) return;
    await c.setGeoJsonSource(
      'punkt-kandydat',
      miejsce == null
          ? _pustyGeojson
          : {
              'type': 'FeatureCollection',
              'features': [
                {
                  'type': 'Feature',
                  'properties': <String, dynamic>{},
                  'geometry': {
                    'type': 'Point',
                    'coordinates': [miejsce.$1, miejsce.$2],
                  },
                },
              ],
            },
    );
  }

  /// Menu podręczne w miejscu kliknięcia (przeglądarka) albo przytrzymania palca (telefon):
  /// najpierw kółko w tym miejscu (przyciągnięte do nazwanego obiektu), potem rodzaj punktu.
  Future<void> _menuMapy(Point<double> ekran, LatLng p, {(double, double, String?)? miejsce}) async {
    final (x, y, nazwa) = miejsce ?? _przyciagnij(p);
    await _pokazKandydata((x, y));
    if (!mounted) return;
    final opcje = <(String, IconData, String)>[
      // pierwszy punkt: start albo cel (np. cel wybrany na mapie, start dopiero potem)
      if (_plan.pusty) ...[
        ('start', Icons.trip_origin, 'Start trasy'),
        ('celPierwszy', Icons.place_outlined, 'Cel trasy'),
      ],
      if (_plan.tylkoCel) ...[
        ('start', Icons.trip_origin, 'Start trasy'),
        ('nowyCel', Icons.place_outlined, 'Przenieś cel tutaj'),
      ] else if (_plan.dlugosc == 1) ...[
        ('cel', Icons.place_outlined, 'Cel trasy'),
        ('nowyStart', Icons.trip_origin, 'Przenieś start tutaj'),
      ],
      if (_plan.dlugosc >= 2) ...[
        ('przez', Icons.alt_route, 'Prowadź tędy'),
        ('przystanek', Icons.flag_outlined, 'Przystanek po drodze'),
        ('cel', Icons.add_location_alt_outlined, 'Nowy cel – przedłuż trasę'),
      ],
    ];
    final rozmiar = MediaQuery.sizeOf(context);
    // w telefonie mapa podaje piksele fizyczne, w przeglądarce logiczne
    final skala = kIsWeb ? 1.0 : MediaQuery.devicePixelRatioOf(context);
    final ex = ekran.x / skala, ey = ekran.y / skala;
    final wybor = await _okno(
      () => showMenu<String>(
        context: context,
        position: RelativeRect.fromLTRB(ex, ey, rozmiar.width - ex, rozmiar.height - ey),
        items: [
          if (nazwa != null)
            PopupMenuItem<String>(enabled: false, child: Text(nazwa, style: Theme.of(context).textTheme.titleSmall)),
          for (final (wartosc, ikona, tekst) in opcje)
            PopupMenuItem<String>(
              value: wartosc,
              child: Row(children: [Icon(ikona, size: 20), const SizedBox(width: 12), Text(tekst)]),
            ),
          const PopupMenuDivider(),
          const PopupMenuItem<String>(
            value: 'google',
            child: Row(children: [Icon(Icons.map_outlined, size: 20), SizedBox(width: 12), Text('Pokaż w Google Maps')]),
          ),
          if (miejsce == null)
            const PopupMenuItem<String>(
              value: 'miejsce',
              child: Row(children: [Icon(Icons.bookmark_add_outlined, size: 20), SizedBox(width: 12), Text('Zapisz miejsce')]),
            ),
        ],
      ),
    );
    if (!mounted) return;
    await _pokazKandydata(null);
    // dokładnie miejsce kliknięcia (bez przyciągania do obiektu)
    if (wybor == 'google') return _pokazWGoogle(p.latitude, p.longitude);
    if (wybor == 'miejsce') return _zapiszMiejsce(x, y, nazwa);
    _dodajPunkt(wybor, x, y, nazwa);
  }

  /// Google Maps z pinezką w podanym miejscu: w telefonie aplikacja Map Google (jeśli jest),
  /// w przeglądarce nowa karta.
  Future<void> _pokazWGoogle(double lat, double lon) async {
    final adres = Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}',
    });
    var udalo = false;
    try {
      udalo = await launchUrl(adres, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!udalo && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Nie udało się otworzyć Google Maps.')));
    }
  }

  /// Wybór punktu na liście: podświetla go na liście i na mapie. Z [przesun] (przycisk „pokaż
  /// na mapie”), gdy punkt jest poza widokiem albo pod panelem, mapa przesuwa się tak, żeby był widać.
  Future<void> _podswietl(int? i, {bool przesun = false}) async {
    if (_podswietlony == i && !przesun) return;
    if (mounted) setState(() => _podswietlony = i);
    final c = _mapa;
    if (c == null || !_stylGotowy) return;
    final punkt = (i == null || i >= _plan.dlugosc) ? null : _plan.punkty[i];
    await c.setGeoJsonSource(
      'punkt-podswietlony',
      punkt == null
          ? _pustyGeojson
          : {
              'type': 'FeatureCollection',
              'features': [
                {
                  'type': 'Feature',
                  'properties': <String, dynamic>{},
                  'geometry': {
                    'type': 'Point',
                    'coordinates': [punkt.lon, punkt.lat],
                  },
                },
              ],
            },
    );
    if (punkt == null || !przesun || !mounted || _podswietlony != i) return;
    // w telefonie współrzędne ekranu są w pikselach fizycznych, w przeglądarce w logicznych
    final skala = kIsWeb ? 1.0 : MediaQuery.devicePixelRatioOf(context);
    final naEkranie = await c.toScreenLocation(LatLng(punkt.lat, punkt.lon));
    if (!mounted || _podswietlony != i) return;
    final rozmiar = MediaQuery.sizeOf(context);
    // widoczna część mapy: nad panelem (wąskie okno) albo na lewo od panelu i nad profilem (szerokie)
    final boczny = _panelBoczny;
    final panel = (boczny ? _kluczProfilu : _kluczPanelu).currentContext?.findRenderObject();
    final gora = 72.0;
    final dol = rozmiar.height - (panel is RenderBox && panel.hasSize ? panel.size.height : 0) - 8;
    final prawo = rozmiar.width - (boczny ? _szerokoscPanelu : 0);
    const margines = 40.0;
    final x = naEkranie.x / skala, y = naEkranie.y / skala;
    if (x >= margines && x <= prawo - margines && y >= gora && y <= dol - margines) return;
    // przesunięcie: punkt na środek widocznej części mapy
    final dx = x - prawo / 2, dy = y - (gora + dol) / 2;
    final srodek = await c.toLatLng(Point((rozmiar.width / 2 + dx) * skala, (rozmiar.height / 2 + dy) * skala));
    if (!mounted || _podswietlony != i) return;
    await c.animateCamera(CameraUpdate.newLatLng(srodek), duration: const Duration(milliseconds: 300));
  }

  Future<void> _menuPunktu(int i) async {
    final p = _plan.punkty[i];
    final posredni = i > 0 && i < _plan.dlugosc - 1;
    final wybor = await _arkusz<String>(
      (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(nazwaPunktu(_plan, i, powrot: _powrot), style: Theme.of(ctx).textTheme.titleMedium),
            ),
            ListTile(
              leading: const Icon(Icons.edit_location_alt_outlined),
              title: const Text('Postaw w nowym miejscu'),
              subtitle: const Text('Potem dotknij mapy tam, gdzie ma być punkt.'),
              onTap: () => Navigator.pop(ctx, 'przenies'),
            ),
            if (posredni && p.rodzaj == RodzajPunktu.przez)
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Zmień na przystanek'),
                onTap: () => Navigator.pop(ctx, 'przystanek'),
              ),
            if (posredni && p.rodzaj == RodzajPunktu.przystanek)
              ListTile(
                leading: const Icon(Icons.alt_route),
                title: const Text('Zmień na „prowadź tędy”'),
                subtitle: const Text('Bez przystanku i odliczania'),
                onTap: () => Navigator.pop(ctx, 'przez'),
              ),
            if (i > 0 && _tryb.poDrogach)
              ListTile(
                leading: Icon(p.naPrzelaj ? Icons.route : Icons.explore_outlined),
                title: Text(p.naPrzelaj ? 'Dojście tutaj szlakami i drogami' : 'Dojście tutaj na przełaj'),
                subtitle: Text(
                  p.naPrzelaj
                      ? 'Od poprzedniego punktu znowu po ścieżkach z mapy.'
                      : 'Od poprzedniego punktu na azymut, z omijaniem urwisk, wody i stromizn.',
                ),
                onTap: () => Navigator.pop(ctx, 'przelaj'),
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Usuń punkt'),
              onTap: () => Navigator.pop(ctx, 'usun'),
            ),
          ],
        ),
      ),
    );
    switch (wybor) {
      case 'przystanek':
        _ustawPlan(_plan.zmienRodzaj(i, RodzajPunktu.przystanek));
      case 'przez':
        _ustawPlan(_plan.zmienRodzaj(i, RodzajPunktu.przez));
      case 'przenies':
        _przenies(i);
      case 'usun':
        _ustawPlan(_plan.usun(i));
      case 'przelaj':
        _ustawPlan(_plan.ustawPrzelaj(i, !p.naPrzelaj));
    }
  }

  Future<void> _rozpocznijNawigacje() async {
    final t = _trasa, tam = _trasaTam;
    if (t == null || tam == null || _liczy || _bladTrasy != null) {
      _komunikat('Najpierw trasa musi się policzyć.');
      return;
    }
    if (!_symulacja && !_lokalizacja) {
      await _zapytajOLokalizacje();
      if (!_lokalizacja) {
        _komunikat('Nawigacja potrzebuje zgody na lokalizację.');
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _nawigator = Nawigator.dlaPlanu(t, tam, _plan, powrot: _powrot);
      _stanNawigacji = null;
      _przenoszony = null;
    });
    _podswietl(null);
    if (_ekranNieGasnie) Urzadzenie.ekranWlaczony(true);
    if (_symulacja) {
      _metrySymulacji = 0;
      _zegarSymulacji = Timer.periodic(const Duration(seconds: 1), (_) => _krokSymulacji());
    } else {
      setState(() => _sledzi = true);
      await _mapa?.updateMyLocationTrackingMode(MyLocationTrackingMode.trackingCompass);
      // pozycje z usługi nagrywania działają też przy wygaszonym ekranie
      if (Rejestrator.dostepny && !_nagrywa) {
        if (await _zacznijNagrywanie(odNawigacji: true) && mounted) {
          _komunikat(
            'Nawigacja działa też przy wygaszonym ekranie. Ślad wędrówki się nagrywa – zapiszesz go na końcu.',
          );
        }
      }
    }
  }

  void _zakonczNawigacje() {
    if (_nagrywanieOdNawigacji && _nagrywa) _zakonczNagrywanie();
    _zegarSymulacji?.cancel();
    _zegarSymulacji = null;
    Urzadzenie.ekranWlaczony(false);
    setState(() {
      _nawigator = null;
      _stanNawigacji = null;
      _pozycjaNawigacji = null;
    });
    _ustawDoTrasy(null);
    if (_stylGotowy) _mapa?.setGeoJsonSource('pozycja-symulacja', _pustyGeojson);
  }

  /// Plik GPX pokazywanej trasy: w telefonie „Udostępnij” (Zepp → Wyślij do zegarka), w przeglądarce pobranie.
  Future<void> _eksportGpx() async {
    final t = _trasa;
    if (t == null || _liczy || _bladTrasy != null) {
      _komunikat('Najpierw trasa musi się policzyć.');
      return;
    }
    final nazwa = _zapisana?.nazwa ?? proponowanaNazwa(_plan, DateTime.now());
    try {
      await _okno(
        () => udostepnijPlik(
          nazwaPliku: nazwaPlikuGpx(nazwa),
          tresc: gpxTrasy(nazwa: nazwa, trasa: t, plan: _plan),
          typ: 'application/gpx+xml',
          tekst: nazwa,
        ),
      );
      if (mounted && kIsWeb) _komunikat('Pobrano plik ${nazwaPlikuGpx(nazwa)}.');
    } on Object catch (e) {
      if (mounted) _komunikat('Nie udało się przygotować pliku GPX: $e');
    }
  }

  void _zmienEkranNieGasnie(bool nie) {
    setState(() => _ekranNieGasnie = nie);
    Urzadzenie.ekranWlaczony(nie);
  }

  /// Nowa pozycja (GPS albo symulacja): stan nawigacji i wibracje.
  void _nowaPozycja(double lat, double lon, {double? dokladnosc}) {
    final n = _nawigator;
    if (n == null || !mounted) return;
    final poprzedni = _stanNawigacji;
    final s = n.aktualizuj(lat, lon, dokladnosc: dokladnosc);
    setState(() {
      _stanNawigacji = s;
      _pozycjaNawigacji = (lon, lat);
    });
    if (!s.pozaTrasa && _doTrasy != null) _ustawDoTrasy(null);
    final teraz = DateTime.now();
    if (s.pozaTrasa) {
      // zejście z trasy: trzy długie drgania, powtarzane co minutę, dopóki nie wróci
      if (poprzedni?.pozaTrasa != true || teraz.difference(_ostatniAlarm) > const Duration(minutes: 1)) {
        _ostatniAlarm = teraz;
        Urzadzenie.wibruj(const [0, 500, 200, 500, 200, 500]);
      }
    } else if (poprzedni?.pozaTrasa == true) {
      Urzadzenie.wibruj(const [0, 150]);
    } else if (poprzedni?.cel != null && s.cel?.odStartu != poprzedni!.cel!.odStartu) {
      // doszedł do przystanku albo na koniec trasy
      Urzadzenie.wibruj(const [0, 200, 120, 200]);
    }
  }

  void _ustawDoTrasy(Map<String, dynamic>? geojson) {
    setState(() => _doTrasy = geojson);
    if (_stylGotowy) _mapa?.setGeoJsonSource('do-trasy', geojson ?? _pustyGeojson);
  }

  /// „Prowadź do trasy”: BRouter od bieżącej pozycji do miejsca na trasie ok. 100 m przed rzutem
  /// pozycji (żeby nie kazał wracać do tyłu). Linia przerywana znika po powrocie na trasę.
  Future<void> _prowadzDoTrasy() async {
    final t = _trasa, s = _stanNawigacji, poz = _pozycjaNawigacji;
    if (t == null || s == null || poz == null || _liczyDoTrasy) return;
    setState(() => _liczyDoTrasy = true);
    try {
      final cel = punktNaTrasie(t, min(s.odStartu + 100, t.dlugosc));
      final droga = await widget.dane.trasownik.oblicz(
        [poz, cel],
        tryb: _tryb.poDrogach ? _tryb : TrybTrasy.szlakami,
        unikajStromych: _unikajStromych,
      );
      if (!mounted || !_nawiguje) return;
      // BRouter zaczyna od najbliższej drogi lub ścieżki; z lasu dochodzi do niej odcinek na wprost
      final (lon0, lat0) = poz;
      final p0 = droga.punkty.isEmpty ? null : droga.punkty.first;
      final naWprost = p0 == null ? 0.0 : odlegloscM(lat0, lon0, p0.lat, p0.lon);
      // (wtyczka mapy w przeglądarce przyjmuje tylko FeatureCollection)
      _ustawDoTrasy({
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'properties': <String, dynamic>{},
            'geometry': {
              'type': 'LineString',
              'coordinates': [
                [lon0, lat0],
                for (final p in droga.punkty) [p.lon, p.lat],
              ],
            },
          },
        ],
      });
      _komunikat(
        'Do trasy: ${opisDlugosci(droga.dlugosc + naWprost)}'
        '${naWprost > 30 ? ', w tym ${opisDlugosci(naWprost)} na wprost do ścieżki' : ''}'
        ' (pomarańczowa linia przerywana).',
      );
    } on Object catch (e) {
      if (mounted) _komunikat('Nie udało się wyznaczyć dojścia do trasy: $e');
    } finally {
      if (mounted) setState(() => _liczyDoTrasy = false);
    }
  }

  void _krokSymulacji() {
    final t = _trasa;
    if (t == null || !_nawiguje) return;
    _metrySymulacji += 40;
    var (lon, lat) = punktNaTrasie(t, _metrySymulacji);
    // między 30% a 55% trasy idziemy 120 m obok niej, w bok od kierunku trasy (test alarmu)
    final ulamek = _metrySymulacji / t.dlugosc;
    if (ulamek > 0.3 && ulamek < 0.55) {
      final (lon2, lat2) = punktNaTrasie(t, _metrySymulacji + 20);
      final kx = 111320 * cos(lat * pi / 180);
      final dx = (lon2 - lon) * kx, dy = (lat2 - lat) * 111000;
      final d = sqrt(dx * dx + dy * dy);
      if (d > 0) {
        lon += -dy / d * 120 / kx;
        lat += dx / d * 120 / 111000;
      }
    }
    final c = _mapa;
    if (c != null && _stylGotowy) {
      c.setGeoJsonSource('pozycja-symulacja', {
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'properties': <String, dynamic>{},
            'geometry': {
              'type': 'Point',
              'coordinates': [lon, lat],
            },
          },
        ],
      });
      c.animateCamera(CameraUpdate.newLatLng(LatLng(lat, lon)), duration: const Duration(milliseconds: 800));
    }
    _nowaPozycja(lat, lon, dokladnosc: 10);
    if (_metrySymulacji > t.dlugosc + 80) _zegarSymulacji?.cancel();
  }

  // ---- nagrywanie i wędrówki ----

  Future<void> _wznowNagrywanie() async {
    try {
      if (!await Rejestrator.trwa()) return;
      final dotad = await Rejestrator.slad();
      if (!mounted) return;
      setState(() {
        _nagrywa = true;
        _slad
          ..clear()
          ..addAll(dotad);
        _poczatekNagrania = dotad.isEmpty ? DateTime.now() : dotad.first.czas;
        _statystykiNagrania = statystykiSladu(_slad);
      });
      _podlaczPozycje();
      _rysujSlad();
    } on Object {
      // stara wersja bez usługi: nic do wznowienia
    }
  }

  /// Pytanie raz na uruchomienie aplikacji (po „Nie teraz” nie wraca przy każdym nagrywaniu).
  static bool _pytanoOBaterie = false;

  /// Przed nagrywaniem (także tym od nawigacji): jeśli Android może usypiać aplikację, prosi
  /// o pracę bez ograniczeń baterii – inaczej na długiej wędrówce ślad i nawigacja potrafią stanąć.
  Future<void> _sprawdzBaterie() async {
    if (_pytanoOBaterie || await Urzadzenie.bateriaBezOgraniczen() || !mounted) return;
    _pytanoOBaterie = true;
    final zgoda = await _okno(
      () => showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Praca w tle bez ograniczeń'),
          content: const Text(
            'Android może usypiać MapyChodzone przy wygaszonym ekranie, a wtedy nagrywanie śladu '
            'i nawigacja stają na dłuższej wędrówce. Zezwól aplikacji działać w tle bez ograniczeń '
            'baterii (zużycie baterii zależy od GPS, nie od tego ustawienia).\n\n'
            'Samsung: sprawdź też Ustawienia → Bateria → Limity użycia w tle, żeby MapyChodzone nie było '
            'na liście aplikacji uśpionych.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Nie teraz')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Zezwól')),
          ],
        ),
      ),
    );
    if (zgoda == true) await Urzadzenie.poprosOBaterie();
  }

  /// Zaczyna nagrywanie śladu. Zwraca, czy usługa ruszyła.
  Future<bool> _zacznijNagrywanie({bool odNawigacji = false}) async {
    if (_nagrywa) return true;
    if (!_lokalizacja) {
      await _zapytajOLokalizacje();
      if (!_lokalizacja) {
        _komunikat('Nagrywanie potrzebuje zgody na lokalizację.');
        return false;
      }
    }
    await _sprawdzBaterie();
    if (!mounted) return false;
    await Rejestrator.wyczysc();
    final ruszylo = await Rejestrator.start();
    if (!mounted) return false;
    if (!ruszylo) {
      _komunikat('Nie udało się włączyć nagrywania (brak zgody na lokalizację?).');
      return false;
    }
    setState(() {
      _nagrywa = true;
      _nagrywanieOdNawigacji = odNawigacji;
      _pokazywana = null;
      _slad.clear();
      _poczatekNagrania = DateTime.now();
      _statystykiNagrania = null;
    });
    _podlaczPozycje();
    _rysujSlad();
    return true;
  }

  void _podlaczPozycje() {
    _subPozycji?.cancel();
    _subPozycji = Rejestrator.pozycje().listen((p) {
      _slad.add(p);
      // liczby co 5 pozycji (ślad z kilku godzin to dziesiątki tysięcy punktów)
      if (_slad.length - _ostatnieLiczenie >= 5 || _statystykiNagrania == null) {
        _ostatnieLiczenie = _slad.length;
        _statystykiNagrania = statystykiSladu(_slad);
      }
      _rysujSlad();
      if (_nawiguje && !_symulacja) {
        _nowaPozycja(p.lat, p.lon, dokladnosc: p.dokladnosc);
      } else if (mounted) {
        setState(() {}); // liczby na pasku nagrywania
      }
    });
  }

  Map<String, dynamic> _liniaSladu(List<PunktSladu> punkty) => {
    'type': 'FeatureCollection',
    'features': [
      if (punkty.length >= 2)
        {
          'type': 'Feature',
          'properties': <String, dynamic>{},
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              for (final p in oczyscSlad(punkty)) [p.lon, p.lat],
            ],
          },
        },
    ],
  };

  void _rysujSlad() {
    final c = _mapa;
    if (c == null || !_stylGotowy) return;
    final punkty = _nagrywa ? _slad : (_pokazywana?.punkty ?? const <PunktSladu>[]);
    c.setGeoJsonSource('slad', _liniaSladu(punkty));
  }

  Future<void> _zakonczNagrywanie() async {
    if (!_nagrywa) return;
    await Rejestrator.stop();
    _subPozycji?.cancel();
    // pełny ślad z pliku (także pozycje z czasu, gdy aplikacja była w tle albo zamknięta)
    final punkty = await Rejestrator.slad();
    if (!mounted) return;
    setState(() {
      _nagrywa = false;
      _nagrywanieOdNawigacji = false;
    });
    final teraz = DateTime.now();
    final domyslna =
        _zapisana?.nazwa ?? 'Wędrówka ${teraz.day}.${teraz.month.toString().padLeft(2, '0')}.${teraz.year}';
    final s = statystykiSladu(punkty);
    final nazwa = punkty.length < 2
        ? null
        : await _okno(
            () => showDialog<String>(
              context: context,
              builder: (ctx) {
                final pole = TextEditingController(text: domyslna);
                return AlertDialog(
                  title: const Text('Zapisać wędrówkę?'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${opisDlugosci(s.dystans)} · ${opisCzasu(s.czasCalkowity)} · ↑${s.podejscia.round()} m'),
                      TextField(
                        controller: pole,
                        decoration: const InputDecoration(labelText: 'Nazwa'),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Odrzuć')),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, pole.text.trim().isEmpty ? domyslna : pole.text.trim()),
                      child: const Text('Zapisz'),
                    ),
                  ],
                );
              },
            ),
          );
    if (nazwa != null && nazwa.isNotEmpty) {
      final w = Wedrowka(
        id: '${punkty.first.czas.millisecondsSinceEpoch}',
        nazwa: nazwa,
        region: _mozaika.regionW(punkty.first.lon, punkty.first.lat)?.id ?? '',
        punkty: punkty,
      );
      await (await _magazynWedrowek).zapisz(w);
      if (mounted) _komunikat('Zapisano „$nazwa”. Znajdziesz ją w menu → Moje wędrówki.');
    } else if (punkty.length < 2 && mounted) {
      _komunikat('Nagrywanie zakończone – za mało pozycji, żeby zapisać wędrówkę.');
    }
    await Rejestrator.wyczysc();
    _slad.clear();
    _statystykiNagrania = null;
    _rysujSlad();
  }

  Future<void> _mojeWedrowki() async {
    final magazyn = await _magazynWedrowek;
    if (!mounted) return;
    final w = await _okno(
      () => Navigator.of(context).push<Wedrowka>(
        MaterialPageRoute(
          builder: (_) => EkranWedrowek(magazyn: magazyn, onGpx: _gpxWedrowki),
        ),
      ),
    );
    if (w == null || !mounted) return;
    if (_nagrywa) {
      _komunikat('Najpierw zakończ nagrywanie, żeby pokazać inną wędrówkę.');
      return;
    }
    setState(() => _pokazywana = w);
    _rysujSlad();
    final p = oczyscSlad(w.punkty);
    final c = _mapa;
    if (c == null || p.isEmpty) return;
    var s = p.first.lat, n = s, z = p.first.lon, e = z;
    for (final q in p) {
      s = min(s, q.lat);
      n = max(n, q.lat);
      z = min(z, q.lon);
      e = max(e, q.lon);
    }
    await c.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(southwest: LatLng(s, z), northeast: LatLng(n, e)),
        left: 40,
        top: 80,
        right: 40,
        bottom: 160,
      ),
    );
  }

  void _schowajWedrowke() {
    setState(() => _pokazywana = null);
    _rysujSlad();
  }

  Future<void> _gpxWedrowki(Wedrowka w) async {
    try {
      await _okno(
        () => udostepnijPlik(
          nazwaPliku: nazwaPlikuGpx(w.nazwa),
          tresc: gpxSladu(w),
          typ: 'application/gpx+xml',
          tekst: w.nazwa,
        ),
      );
    } on Object catch (e) {
      if (mounted) _komunikat('Nie udało się przygotować pliku GPX: $e');
    }
  }

  // ---- wyszukiwanie ----

  /// Punkty pozostałych regionów (pobranych i z serwera; bez internetu tylko pobranych).
  Future<Map<String, PunktyNazwane>> _punktyPozostalych() async {
    await Future.wait(widget.katalog.regiony.map(_punktyRegionu));
    unawaited(_pokazPunktyRegionow());
    return {
      for (final e in _punktyRegionow.entries)
        if (e.key != _region?.id) e.key: e.value,
    };
  }

  /// Szczyty, przełęcze i schroniska całej Europy ([Katalog.punktyEuropa]): w telefonie z pliku
  /// zapisanego po pierwszym pobraniu. Raz na uruchomienie; po błędzie (np. bez internetu przed
  /// pierwszym pobraniem) spróbujemy przy następnym wyszukiwaniu. Null, gdy katalog go nie ma.
  Future<PunktyNazwane?>? _punktyEuropy() {
    final plik = widget.katalog.punktyEuropa;
    if (plik == null) return null;
    return _europa ??= () async {
      try {
        return await compute(punktyEuropyZGzip, await widget.dane.plikDanych(plik));
      } on Object {
        _europa = null;
        return null;
      }
    }();
  }

  Future<void> _szukaj() async {
    final z = await _okno(
      () => Navigator.of(context).push<Znaleziony>(
        MaterialPageRoute(
          builder: (_) => EkranWyszukiwania(
            biezacy: _region?.id ?? '',
            punktyBiezace: _punktyRegionow[_region?.id],
            nazwyRegionow: {for (final r in widget.katalog.regiony) r.id: r.nazwa},
            pozostale: _punktyPozostalych(),
            europa: _punktyEuropy(),
            mojeMiejsca: punktyMiejsc(_miejsca.miejsca),
          ),
        ),
      ),
    );
    if (z == null || !mounted) return;
    // po zamknięciu ekranu wyszukiwania trwa jeszcze animacja przejścia: w przeglądarce element mapy
    // ma wtedy chwilowo inny rozmiar i lot kamery kończył się obok celu
    await Future<void>.delayed(const Duration(milliseconds: 450));
    if (z.obiekt case ObiektMiejsca(:final miejsce) when mounted) return _doMiejsca(miejsce, karta: true);
    if (mounted) await _pokazMiejsce(z.obiekt);
  }

  /// Leci do miejsca z wyszukiwania i zaznacza je kółkiem; „Dodaj do trasy” otwiera menu punktu.
  Future<void> _pokazMiejsce(ObiektNaMapie o) async {
    final c = _mapa;
    if (c == null || !_stylGotowy) return;
    await c.animateCamera(CameraUpdate.newLatLngZoom(LatLng(o.lat, o.lon), zoomWyniku(o.typ)));
    await _pokazKandydata((o.lon, o.lat));
    if (!mounted) return;
    final paski = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    final pasek = paski.showSnackBar(
      SnackBar(
        content: Text('${nazwaRodzaju(o.typ)}: ${o.opis}'),
        duration: const Duration(seconds: 8),
        // pasek z przyciskiem sam by nie znikał (persist): znika po 8 s, krzyżykiem albo dotknięciem mapy
        persist: false,
        showCloseIcon: true,
        action: _nawiguje
            ? null
            : SnackBarAction(
                label: 'Dodaj do trasy',
                onPressed: () async {
                  final naEkranie = await c.toScreenLocation(LatLng(o.lat, o.lon));
                  if (!mounted) return;
                  await _menuMapy(Point(naEkranie.x.toDouble(), naEkranie.y.toDouble()), LatLng(o.lat, o.lon));
                },
              ),
      ),
    );
    _pasekMiejsca = pasek;
    // zamknięty krzyżykiem: nie chcę tego miejsca, więc znika też kółko
    final powod = await pasek.closed;
    if (identical(_pasekMiejsca, pasek)) _pasekMiejsca = null;
    if (powod == SnackBarClosedReason.dismiss && mounted) await _pokazKandydata(null);
  }

  /// Włącza albo wyłącza szlaki rowerowe: warstwy na mapie i (w trybie Rowerem) trasę po nich.
  Future<void> _ustawSzlakiRowerowe(bool wlaczone) async {
    setState(() => _szlakiRowerowe = wlaczone);
    if (widget.dane case final Magazyn m) {
      m.zapiszSzlakiRowerowe(wlaczone);
    } else {
      zapiszUstawienie('rowery', wlaczone ? '1' : '0');
    }
    if (wlaczone && !widget.katalog.regiony.any((r) => r.rowery)) {
      _komunikat('Szlaki rowerowe pojawią się na mapie po aktualizacji danych map (regionów).');
    }
    if (_tryb == TrybTrasy.rowerem && _plan.dlugosc >= 2) _przelicz();
    final c = _mapa;
    if (c == null || !_stylGotowy) return;
    for (final id in warstwyRowerow) {
      try {
        await c.setLayerVisibility(id, wlaczone);
      } on Object {
        // styl bez warstw rowerowych (np. region ze szlakami w GeoJSON)
      }
    }
  }

  /// Włącza albo wyłącza zdjęcia lotnicze (źródła dodawane przy pierwszym włączeniu).
  Future<void> _ustawZdjecia(bool wlaczone) async {
    setState(() => _zdjecia = wlaczone);
    zapiszUstawienie('zdjecia', wlaczone ? '1' : '0');
    final c = _mapa;
    if (c == null || !_stylGotowy) return;
    try {
      if (wlaczone && !_zdjeciaDodane) {
        _zdjeciaDodane = true;
        for (final z in zrodlaZdjec) {
          await c.addSource(
            z.id,
            RasterSourceProperties(
              tiles: [z.adres],
              tileSize: 256,
              bounds: z.granice,
              maxzoom: z.maxZoom,
              attribution: z.podpis,
            ),
          );
          await c.addRasterLayer(z.id, z.id, const RasterLayerProperties(), belowLayerId: warstwaNadZdjeciami);
        }
        if (!kIsWeb) await _dodajZdjeciaOffline();
      }
      if (!_zdjeciaDodane) return;
      for (final id in [for (final z in zrodlaZdjec) z.id, if (!kIsWeb) _idZdjecOffline]) {
        await c.setLayerVisibility(id, wlaczone);
      }
      for (final w in warstwyBezZdjec) {
        await c.setLayerVisibility(w, !wlaczone);
      }
      if (wlaczone && !kIsWeb && mounted) {
        _komunikat(
          'Zdjęcia z internetu (Geoportal, ČÚZK). Bez sieci widać tylko zdjęcia pobrane dla tras (menu ⋮ w panelu trasy).',
        );
      }
    } on Object catch (e) {
      if (mounted) _komunikat('Nie udało się włączyć zdjęć: $e');
    }
  }

  /// Warstwa zdjęć z telefonu: nad zdjęciami z sieci, do z17 (wyżej powiększana).
  Future<void> _dodajZdjeciaOffline() async {
    final c = _mapa;
    if (c == null) return;
    final z = await _zdjeciaOffline;
    await c.addSource(
      _idZdjecOffline,
      RasterSourceProperties(tiles: [z.szablon], tileSize: 256, minzoom: 12, maxzoom: 17),
    );
    await c.addRasterLayer(
      _idZdjecOffline,
      _idZdjecOffline,
      const RasterLayerProperties(),
      belowLayerId: warstwaNadZdjeciami,
    );
  }

  /// Po pobraniu albo usunięciu zdjęć: warstwa od nowa (mapa pamięta kafelki, których wcześniej nie było).
  Future<void> _odswiezZdjeciaOffline() async {
    final c = _mapa;
    if (c == null || !_zdjeciaDodane || kIsWeb) return;
    try {
      await c.removeLayer(_idZdjecOffline);
      await c.removeSource(_idZdjecOffline);
      await _dodajZdjeciaOffline();
      await c.setLayerVisibility(_idZdjecOffline, _zdjecia);
    } on Object {
      // warstwa wróci przy następnym uruchomieniu mapy
    }
  }

  Future<void> _pobierzZdjeciaTrasy() async {
    final t = _trasa;
    if (t == null) return;
    final zdjecia = await _zdjeciaOffline;
    final kafle = kafleTrasy([for (final p in t.punkty) (p.lon, p.lat)]);
    final brak = await zdjecia.brakujace(kafle);
    if (!mounted) return;
    if (brak.isEmpty) {
      _komunikat('Zdjęcia tej trasy są już w telefonie (${kafle.length} kafelków).');
      return;
    }
    final mb = (szacowanyRozmiar(brak.length) / 1e6).toStringAsFixed(1).replaceAll('.', ',');
    final tak = await _okno(
      () => showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Zdjęcia lotnicze offline'),
          content: Text(
            'Pobrać zdjęcia wzdłuż trasy (pas ok. 300 m z każdej strony, do zbliżenia ok. 1 m)?\n\n'
            '${brak.length} kafelków, ok. $mb MB'
            '${brak.length < kafle.length ? ' (${kafle.length - brak.length} już jest w telefonie)' : ''}.\n\n'
            'Najlepiej przez Wi-Fi. Po słowackiej stronie granicy zdjęć nie ma.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Pobierz')),
          ],
        ),
      ),
    );
    if (tak != true || !mounted) return;
    var anuluj = false;
    PostepZdjec? ostatni;
    Object? blad;
    final postep = ValueNotifier<PostepZdjec?>(null);
    final strumien = zdjecia.pobierz(brak, anulowano: () => anuluj);
    final koniec = Completer<void>();
    final sub = strumien.listen(
      (p) => postep.value = ostatni = p,
      onError: (Object e) => blad = e,
      onDone: koniec.complete,
    );
    final okno = _okno(
      () => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Pobieram zdjęcia trasy'),
          content: ValueListenableBuilder<PostepZdjec?>(
            valueListenable: postep,
            builder: (_, p, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(value: p == null ? null : p.gotowe / p.wszystkie),
                const SizedBox(height: 8),
                Text(
                  p == null
                      ? 'Łączę z Geoportalem…'
                      : '${p.gotowe} z ${p.wszystkie} kafelków · ${(p.bajty / 1e6).toStringAsFixed(1).replaceAll('.', ',')} MB',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                anuluj = true;
                Navigator.pop(ctx);
              },
              child: const Text('Przerwij'),
            ),
          ],
        ),
      ),
    );
    await koniec.future;
    await sub.cancel();
    if (!anuluj && mounted) Navigator.of(context).pop();
    await okno;
    postep.dispose();
    if (!mounted) return;
    await _odswiezZdjeciaOffline();
    if (!mounted) return;
    final p = ostatni;
    if (blad != null) {
      _komunikat('Pobieranie przerwane: $blad. Pobrane kafelki zostają, można dokończyć później.');
    } else if (p != null) {
      final mbPobrane = (p.bajty / 1e6).toStringAsFixed(1).replaceAll('.', ',');
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '${anuluj ? 'Przerwano' : 'Gotowe'}: ${p.gotowe - p.brak} kafelków, $mbPobrane MB.'
              '${p.brak > 0 ? ' Bez zdjęć: ${p.brak} (poza Polską i Czechami albo błąd sieci).' : ''}',
            ),
            duration: const Duration(seconds: 8),
            persist: false,
            showCloseIcon: true,
            action: _zdjecia ? null : SnackBarAction(label: 'Pokaż zdjęcia', onPressed: () => _ustawZdjecia(true)),
          ),
        );
    }
  }

  /// Mapa offline w pasie wzdłuż trasy: kafelki wszystkich warstw (z pobranego regionu albo z sieci)
  /// i punkty regionów, przez które trasa biegnie. Potem mapa w tym pasie działa bez internetu.
  Future<void> _pobierzMapeTrasy() async {
    final t = _trasa, m = widget.dane;
    if (t == null || m is! Magazyn) return;
    final offline = m.trasyOffline;
    final punkty = [for (final p in t.punkty) (p.lon, p.lat)];
    final kafle = offline.kafle(punkty);
    final brak = offline.brakujace(kafle);
    if (!mounted) return;
    final mb = (MapaTrasyOffline.szacowanyRozmiar(brak) / 1e6).toStringAsFixed(1).replaceAll('.', ',');
    if (brak.isNotEmpty) {
      final tak = await _okno(
        () => showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Mapa offline wzdłuż trasy'),
            content: Text(
              'Pobrać mapę, szlaki, poziomice i cieniowanie w pasie ok. 500 m z każdej strony trasy? '
              'Na trasie mapa będzie działać bez internetu, także poza pobranymi regionami.\n\n'
              '${brak.length} kafelków, ok. $mb MB'
              '${brak.length < kafle.length ? ' (${kafle.length - brak.length} już jest w telefonie)' : ''}.\n\n'
              'Bez internetu trasę da się prowadzić, ale nie przeliczyć (to wymaga pobranego regionu).',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Pobierz')),
            ],
          ),
        ),
      );
      if (tak != true || !mounted) return;
    }
    // punkty (nazwy szczytów i schronisk) regionów wzdłuż trasy
    var s = t.punkty.first.lat, n = s, w = t.punkty.first.lon, e = w;
    for (final p in t.punkty) {
      s = min(s, p.lat);
      n = max(n, p.lat);
      w = min(w, p.lon);
      e = max(e, p.lon);
    }
    for (final r in _mozaika.regionyW([w, s, e, n])) {
      final p = r.punkty;
      if (p == null || m.lokalny(p.plik) || offline.plikDanych(p.plik).existsSync()) continue;
      try {
        await offline.zapiszDane(p.plik, await m.tekst(p.plik));
      } on Object {
        // bez punktów tego regionu offline – mapa i tak działa
      }
    }
    if (brak.isEmpty) {
      if (mounted) _komunikat('Mapa tej trasy jest już w telefonie (${kafle.length} kafelków).');
      return;
    }
    final serwer = await SerwerKafli.uruchom(m);
    var anuluj = false;
    PostepZdjec? ostatni;
    Object? blad;
    final postep = ValueNotifier<PostepZdjec?>(null);
    final koniec = Completer<void>();
    final sub = offline
        .pobierz(
          brak,
          zrodlo: (w, z, x, y) => serwer.kafelek(_mozaika, w, z, x, y, bladSieci: true),
          anulowano: () => anuluj,
        )
        .listen((p) => postep.value = ostatni = p, onError: (Object e) => blad = e, onDone: koniec.complete);
    if (!mounted) return;
    final okno = _okno(
      () => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Pobieram mapę trasy'),
          content: ValueListenableBuilder<PostepZdjec?>(
            valueListenable: postep,
            builder: (_, p, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(value: p == null ? null : p.gotowe / p.wszystkie),
                const SizedBox(height: 8),
                Text(
                  p == null
                      ? 'Zaczynam…'
                      : '${p.gotowe} z ${p.wszystkie} kafelków · ${(p.bajty / 1e6).toStringAsFixed(1).replaceAll('.', ',')} MB',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                anuluj = true;
                Navigator.pop(ctx);
              },
              child: const Text('Przerwij'),
            ),
          ],
        ),
      ),
    );
    await koniec.future;
    await sub.cancel();
    if (!anuluj && mounted) Navigator.of(context).pop();
    await okno;
    postep.dispose();
    if (!mounted) return;
    final p = ostatni;
    if (blad != null) {
      _komunikat('Pobieranie przerwane: $blad. Pobrane kafelki zostają, można dokończyć później.');
    } else if (p != null) {
      final mbPobrane = (p.bajty / 1e6).toStringAsFixed(1).replaceAll('.', ',');
      _komunikat(
        '${anuluj ? 'Przerwano' : 'Gotowe'}: mapa trasy w telefonie ($mbPobrane MB).'
        '${p.brak > 0 ? ' Bez internetu nie pobrało się ${p.brak} kafelków – spróbuj ponownie.' : ''}',
      );
    }
  }

  Future<void> _usunMapyTras() async {
    final m = widget.dane;
    if (m is! Magazyn) return;
    final (pliki, bajty) = await m.trasyOffline.zajete();
    if (!mounted) return;
    if (pliki == 0) {
      _komunikat('W telefonie nie ma map tras offline.');
      return;
    }
    final mb = (bajty / 1e6).toStringAsFixed(1).replaceAll('.', ',');
    final tak = await _okno(
      () => showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Usunąć mapy tras offline?'),
          content: Text('$pliki plików, $mb MB. Pobrane regiony zostają, mapa z internetu dalej działa.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Usuń')),
          ],
        ),
      ),
    );
    if (tak != true) return;
    await m.trasyOffline.usunWszystkie();
    if (mounted) _komunikat('Usunięto mapy tras offline ($mb MB).');
  }

  Future<void> _usunZdjeciaOffline() async {
    final z = await _zdjeciaOffline;
    final (pliki, bajty) = await z.zajete();
    if (!mounted) return;
    if (pliki == 0) {
      _komunikat('W telefonie nie ma zapisanych zdjęć lotniczych.');
      return;
    }
    final mb = (bajty / 1e6).toStringAsFixed(1).replaceAll('.', ',');
    final tak = await _okno(
      () => showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Usunąć zdjęcia offline?'),
          content: Text('$pliki kafelków, $mb MB. Zdjęcia z internetu dalej będą działać.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Usuń')),
          ],
        ),
      ),
    );
    if (tak != true) return;
    await z.usunWszystkie();
    await _odswiezZdjeciaOffline();
    if (mounted) _komunikat('Usunięto zdjęcia offline ($mb MB).');
  }

  void _wyczysc() {
    _podswietl(null);
    _numerObliczenia++;
    setState(() {
      _plan = const PlanTrasy();
      _przenoszony = null;
      _trasaTam = null;
      _trasa = null;
      _odcinki = const [];
      _bladTrasy = null;
      _liczy = false;
      _zapisana = null;
      _punktyGpx = const [];
    });
    ustawPunktyGpx(_mapa, _punktyGpx);
    _odswiezWarstwy();
  }

  /// Powrót nie wymaga ponownego liczenia: to ten sam ślad w odwrotnej kolejności.
  void _zmienPowrot(bool powrot) {
    setState(() {
      _powrot = powrot;
      _ustawTrase(_trasaTam);
    });
    _odswiezWarstwy();
  }

  void _ustawTrase(Trasa? tam) {
    _trasaTam = tam;
    _trasa = tam == null ? null : (_powrot ? tam.zPowrotem() : tam);
    _odcinki = tam == null ? const [] : odcinki(tam, _plan, powrot: _powrot);
  }

  void _zmienTryb(TrybTrasy tryb) {
    setState(() => _tryb = tryb);
    _przelicz();
  }

  void _zmienUnikanieStromych(bool unikaj) {
    setState(() => _unikajStromych = unikaj);
    _przelicz();
  }

  /// Model terenu i przeszkody regionu do trasy na przełaj (wczytywane przy pierwszym użyciu).
  ModelTerenu? _model;
  Przeszkody? _przeszkody;
  String? _regionModelu;

  Future<Trasa> _trasaNaPrzelaj(List<(double, double)> punkty) async {
    final r = _mozaika.regionW(punkty.first.$1, punkty.first.$2);
    if (r == null) throw BladPrzelaju(_pozaMapa);
    if (r.id != _regionModelu) {
      _model = null;
      _przeszkody = null;
      _regionModelu = r.id;
    }
    final teren = r.teren;
    if (teren == null) {
      throw BladPrzelaju('Ten region nie ma jeszcze modelu terenu. Zaktualizuj go w „Regionach map”.');
    }
    final d = widget.dane;
    _model ??= ModelTerenu(PMTiles((od, dl) => d.zakres(teren.plik, od, dl)));
    if (_przeszkody == null) {
      final p = r.przeszkody;
      _przeszkody = p == null ? Przeszkody.pusty : Przeszkody.zGeojson(await d.tekst(p.plik));
    }
    return trasaNaPrzelaj(
      punkty,
      model: _model!,
      przeszkody: _przeszkody!,
      ustawienia: _unikajStromych ? const UstawieniaPrzelaju.lagodnie() : const UstawieniaPrzelaju(),
    );
  }

  /// Trasa szlakami i drogami z kawałkami na przełaj (punkty z [PunktPlanu.naPrzelaj]):
  /// każdy kawałek liczony swoim sposobem, potem sklejone.
  Future<Trasa> _trasaMieszana(PlanTrasy plan) async {
    final wsp = plan.wspolrzedne;
    final czesci = <Trasa>[];
    for (final c in plan.czesci) {
      final punkty = wsp.sublist(c.od, c.do_ + 1);
      czesci.add(
        c.przelaj
            ? await _trasaNaPrzelaj(punkty)
            : await widget.dane.trasownik.oblicz(
                punkty,
                tryb: _tryb,
                unikajStromych: _unikajStromych,
                szlakiRowerowe: _szlakiRowerowe,
              ),
      );
    }
    return polaczTrasy(czesci);
  }

  Future<void> _przelicz() async {
    final numer = ++_numerObliczenia;
    await _odswiezWarstwy();
    if (_plan.dlugosc < 2) return;
    setState(() => _liczy = true);
    final plan = _plan;
    try {
      final trasa = !_tryb.poDrogach
          ? await _trasaNaPrzelaj(plan.wspolrzedne)
          : plan.maPrzelaj
          ? await _trasaMieszana(plan)
          : await widget.dane.trasownik.oblicz(
              plan.wspolrzedne,
              tryb: _tryb,
              unikajStromych: _unikajStromych,
              szlakiRowerowe: _szlakiRowerowe,
            );
      if (numer != _numerObliczenia || !mounted) return;
      setState(() {
        _ustawTrase(trasa);
        _liczy = false;
      });
    } on BladPrzelaju catch (e) {
      if (numer != _numerObliczenia || !mounted) return;
      setState(() {
        _bladTrasy = e.komunikat;
        _liczy = false;
      });
    } on BladTrasy catch (e) {
      if (numer != _numerObliczenia || !mounted) return;
      setState(() {
        _bladTrasy = e.komunikat;
        _liczy = false;
      });
    } on Object catch (e) {
      // np. brak pliku terenu na serwerze: komunikat zamiast kręcącego się paska
      if (numer != _numerObliczenia || !mounted) return;
      setState(() {
        _bladTrasy = 'Nie udało się wyznaczyć trasy: $e';
        _liczy = false;
      });
    }
    await _odswiezWarstwy();
  }

  Future<void> _mojaPozycja() async {
    if (!_lokalizacja) {
      await _zapytajOLokalizacje();
      if (!_lokalizacja) {
        _komunikat('Bez zgody na lokalizację mapa nie pokaże Twojej pozycji.');
        return;
      }
    }
    setState(() => _sledzi = true);
    await _mapa?.updateMyLocationTrackingMode(MyLocationTrackingMode.trackingCompass);
  }

  void _komunikat(String tekst) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tekst)));
  }

  /// Trasa na przełaj potrzebuje modelu terenu i przeszkód, a te są tylko w regionach map.
  /// (Po drogach trasę policzy BRouter wszędzie: offline z pobranych danych albo brouter.de.)
  /// Miejsce z profilu wysokości na trasie (kółko); przy wielu ruchach rysujemy tylko ostatni.
  (double, double)? _punktProfilu;
  bool _rysujeProfil = false;

  Future<void> _wskazNaTrasie(double? metry) async {
    final t = _trasa;
    _punktProfilu = metry == null || t == null ? null : punktNaTrasie(t, metry);
    final c = _mapa;
    if (c == null || !_stylGotowy || _rysujeProfil) return;
    _rysujeProfil = true;
    try {
      (double, double)? narysowany;
      do {
        narysowany = _punktProfilu;
        await c.setGeoJsonSource('punkt-profilu', switch (narysowany) {
          null => _pustyGeojson,
          (final lon, final lat) => {
            'type': 'FeatureCollection',
            'features': [
              {
                'type': 'Feature',
                'properties': <String, dynamic>{},
                'geometry': {
                  'type': 'Point',
                  'coordinates': [lon, lat],
                },
              },
            ],
          },
        });
      } while (narysowany != _punktProfilu);
    } finally {
      _rysujeProfil = false;
    }
  }

  static const _pozaMapa =
      'Trasa na przełaj działa tylko w regionach map (góry Polski, Słowacji i Czech), '
      'bo tam jest model terenu. Wybierz inny sposób wyznaczania trasy.';

  // ---- konto i zapisane trasy ----

  TrasyWChmurze? get _chmura {
    final u = Konto.uzytkownik;
    if (u == null) return null;
    if (_repo?.uid != u.uid) {
      _repo = TrasyWChmurze(u.uid, u.email ?? '')
        ..onBladZapisu = (e) {
          if (mounted) _komunikat('Serwer nie przyjął zapisu trasy: $e');
        };
    }
    return _repo;
  }

  /// Repozytorium tras zalogowanego użytkownika; gdy nikt nie jest zalogowany – najpierw logowanie.
  Future<TrasyWChmurze?> _kontoTras() async {
    if (!Konto.dostepne) return null;
    if (Konto.uzytkownik == null) {
      final zalogowany = await _okno(() => zaloguj(context));
      if (!zalogowany || !mounted) return null;
    }
    return _chmura;
  }

  Future<void> _zaloguj() async {
    if (await _kontoTras() != null && mounted) {
      _komunikat('Zalogowano: ${Konto.uzytkownik?.email ?? ''}. Trasę zapiszesz przyciskiem „Zapisz” w panelu trasy.');
    }
  }

  Future<void> _wyloguj() async {
    await Konto.wyloguj();
    if (!mounted) return;
    // w przeglądarce mapa wymaga logowania: z powrotem do ekranu startowego (logowanie)
    if (kIsWeb) {
      await Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const EkranStartowy()),
        (_) => false,
      );
      return;
    }
    _komunikat('Wylogowano. Pobrane regiony działają dalej, mapa online wymaga logowania.');
  }

  Future<void> _zapisz() async {
    final tam = _trasaTam;
    if (tam == null || _liczy || _bladTrasy != null) {
      _komunikat('Najpierw trasa musi się policzyć.');
      return;
    }
    final chmura = await _kontoTras();
    if (chmura == null || !mounted) return;
    final z = _zapisana;
    final wynik = await _okno(
      () => oknoZapisu(context, nazwa: z?.nazwa ?? proponowanaNazwa(_plan, DateTime.now()), zapisana: z?.id != null),
    );
    if (wynik == null || !mounted) return;
    final (nazwa, jakoNowa) = wynik;
    final t = ZapisanaTrasa(
      id: jakoNowa ? null : z?.id,
      nazwa: nazwa,
      region: _mozaika.regionW(_plan.punkty.first.lon, _plan.punkty.first.lat)?.id ?? '',
      plan: _plan,
      tryb: _tryb,
      powrot: _powrot,
      unikajStromych: _unikajStromych,
      tam: tam,
    );
    try {
      final id = await chmura.zapisz(t);
      if (!mounted) return;
      setState(() => _zapisana = t.zmien(id: id));
      _komunikat('Zapisano „$nazwa”. Znajdziesz ją w „Moich trasach” w telefonie i w przeglądarce.');
    } on Object catch (e) {
      if (mounted) _komunikat('Nie udało się zapisać trasy: $e');
    }
  }

  Future<void> _mojeTrasy() async {
    final chmura = await _kontoTras();
    if (chmura == null || !mounted) return;
    final id = await _okno(
      () => Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => EkranMoichTras(chmura: chmura, katalog: widget.katalog),
        ),
      ),
    );
    if (id == null || !mounted) return;
    final ZapisanaTrasa? t;
    try {
      t = await chmura.wczytaj(id);
    } on Object catch (e) {
      if (mounted) _komunikat('Nie udało się wczytać trasy: $e');
      return;
    }
    if (t == null || !mounted) return;
    _otworz(t);
  }

  void _wczytajZapisana(ZapisanaTrasa t) {
    _numerObliczenia++;
    _plan = t.plan;
    _tryb = t.tryb;
    _powrot = t.powrot;
    _unikajStromych = t.unikajStromych;
    _przenoszony = null;
    _bladTrasy = null;
    _liczy = false;
    _zapisana = t;
    _ustawTrase(t.tam);
    _punktyGpx = const [];
    ustawPunktyGpx(_mapa, _punktyGpx);
  }

  /// Pokazuje zapisaną trasę bez ponownego liczenia (ślad jest w zapisie).
  Future<void> _otworz(ZapisanaTrasa t) async {
    _podswietl(null);
    // także plik GPX otwarty z innej aplikacji w czasie podglądu tras
    await _zakonczPodglad();
    if (!mounted) return;
    setState(() => _wczytajZapisana(t));
    await _odswiezWarstwy();
    await _pokazCalaTrase();
  }

  /// „Wczytaj GPX” z menu albo plik otwarty z innej aplikacji ([plik]): ślad z pliku bez
  /// przeliczania, jak otwarta zapisana trasa (bez id: „Zapisz” doda ją do „Moich tras”).
  Future<void> _wczytajGpx([WybranyPlik? plik]) async {
    // plik otwarty przy starcie aplikacji: ekran musi się najpierw narysować
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    if (_nawiguje) {
      _komunikat('Zakończ prowadzenie po trasie, żeby wczytać inną.');
      return;
    }
    final wybrany = plik ?? await wybierzPlikGpx(context);
    if (wybrany == null || !mounted) return;
    final imp = await _okno(() => wczytajTraseGpx(context, wybrany, mozaika: _mozaika, dane: widget.dane));
    if (imp == null || !mounted) return;
    await _otworz(imp.trasa);
    _punktyGpx = imp.punktyPoza;
    await ustawPunktyGpx(_mapa, _punktyGpx);
    if (mounted) _komunikat(opisImportu(imp));
  }

  Future<void> _pokazCalaTrase() async {
    final c = _mapa, t = _trasa;
    if (c == null || !_stylGotowy || t == null || t.punkty.isEmpty) {
      _dopasujKamere = true;
      return;
    }
    _dopasujKamere = false;
    // panel trasy zajmuje do połowy ekranu od dołu; w szerokim oknie prawą kolumnę i pasek profilu na dole
    final boczny = _panelBoczny;
    await _kadr(
      [for (final p in t.punkty) (p.lat, p.lon)],
      prawo: boczny ? _szerokoscPanelu + 40 : 40,
      dol: boczny ? 170.0 : MediaQuery.sizeOf(context).height * 0.5 + 16,
    );
  }

  /// Przesuwa mapę tak, żeby było widać wszystkie [punkty] (lat, lon); [prawo] i [dol] to część
  /// ekranu zasłonięta panelami.
  Future<void> _kadr(List<(double, double)> punkty, {double prawo = 40, required double dol}) async {
    final c = _mapa;
    if (c == null || !_stylGotowy || punkty.isEmpty) return;
    var (s, w) = punkty.first;
    var (n, e) = (s, w);
    for (final (lat, lon) in punkty) {
      s = min(s, lat);
      n = max(n, lat);
      w = min(w, lon);
      e = max(e, lon);
    }
    await c.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e)),
        left: 40,
        top: 72,
        right: prawo,
        bottom: dol,
      ),
    );
  }

  void _menu() {
    _arkusz<void>(
      // przy kilku regionach lista jest dłuższa niż arkusz: przewijana
      (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.map_outlined),
                title: Text(_region?.nazwa ?? 'Poza obszarem map'),
                subtitle: Text('${widget.katalog.regiony.length} regionów map · dane OSM z ${widget.katalog.daneOsm}'),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.directions_bike),
                title: const Text('Szlaki rowerowe'),
                subtitle: const Text('Na mapie (różowe), a trasa „Rowerem” prowadzi po nich'),
                value: _szlakiRowerowe,
                onChanged: (v) {
                  Navigator.pop(ctx);
                  _ustawSzlakiRowerowe(v);
                },
              ),
              ListTile(
                leading: const Icon(Icons.bookmark_outline),
                title: const Text('Moje miejsca'),
                subtitle: const Text('Parkingi, noclegi, źródła… zapisane na mapie'),
                onTap: () {
                  Navigator.pop(ctx);
                  _mojeMiejsca();
                },
              ),
              if (Konto.dostepne) ...[
                if (Konto.uzytkownik case final u?) ...[
                  ListTile(
                    leading: const Icon(Icons.bookmarks_outlined),
                    title: const Text('Moje trasy'),
                    subtitle: const Text('Zapisane na koncie: w telefonie i w przeglądarce'),
                    onTap: () {
                      Navigator.pop(ctx);
                      _mojeTrasy();
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.logout),
                    title: const Text('Wyloguj'),
                    subtitle: Text(u.email ?? ''),
                    onTap: () {
                      Navigator.pop(ctx);
                      _wyloguj();
                    },
                  ),
                ] else
                  ListTile(
                    leading: const Icon(Icons.login),
                    title: const Text('Zaloguj się'),
                    subtitle: const Text('Zapisywanie tras: wspólne dla telefonu i przeglądarki'),
                    onTap: () {
                      Navigator.pop(ctx);
                      _zaloguj();
                    },
                  ),
              ],
              ListTile(
                leading: const Icon(Icons.file_open_outlined),
                title: const Text('Wczytaj GPX'),
                subtitle: const Text('Trasa z pliku: z bloga, od znajomych, z innej aplikacji'),
                onTap: () {
                  Navigator.pop(ctx);
                  _wczytajGpx();
                },
              ),
              if (widget.dane is Magazyn)
                ListTile(
                  leading: const Icon(Icons.download),
                  title: const Text('Regiony map'),
                  subtitle: Text(
                    widget.doAktualizacji.isEmpty
                        ? 'Pobieranie, aktualizacja i usuwanie'
                        : 'Do aktualizacji: ${widget.doAktualizacji.map((r) => r.nazwa).join(', ')}',
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _otworzRegiony();
                  },
                ),
              if (Rejestrator.dostepny) ...[
                ListTile(
                  leading: Icon(_nagrywa ? Icons.stop_circle_outlined : Icons.fiber_manual_record, color: Colors.red),
                  title: Text(_nagrywa ? 'Zakończ nagrywanie' : 'Nagraj wędrówkę'),
                  subtitle: Text(_nagrywa ? 'Zapisz albo odrzuć ślad' : 'Ślad z GPS, także przy wygaszonym ekranie'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _nagrywa ? _zakonczNagrywanie() : _zacznijNagrywanie();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.hiking),
                  title: const Text('Moje wędrówki'),
                  subtitle: const Text('Nagrane ślady: liczby, mapa, GPX'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _mojeWedrowki();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.download_for_offline_outlined),
                  title: const Text('Mapy tras offline'),
                  subtitle: const Text('Rozmiar i usuwanie (pobiera się je w menu ⋮ trasy)'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _usunMapyTras();
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.satellite_alt),
                  title: const Text('Zdjęcia lotnicze offline'),
                  subtitle: const Text('Rozmiar i usuwanie (pobiera się je w menu ⋮ trasy)'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _usunZdjeciaOffline();
                  },
                ),
              ],
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('O aplikacji i licencje'),
                onTap: () {
                  Navigator.pop(ctx);
                  pokazOAplikacji(context);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final styl = _styl;
    final podglad = _podglad;
    return Scaffold(
      body: Builder(
        builder: (context) {
          // przeglądarka: po każdym rysowaniu strona dostaje położenie paneli i przycisków
          // (także po zmianie rozmiaru okna: zależność od MediaQuery przebudowuje ten fragment)
          MediaQuery.sizeOf(context);
          if (kIsWeb) WidgetsBinding.instance.addPostFrameCallback((_) => _odswiezNakladki());
          return Stack(
            children: [
              if (styl != null)
                MapLibreMap(
                  styleString: styl,
                  initialCameraPosition: _startKamery,
                  trackCameraPosition: true,
                  onCameraIdle: _poRuchuMapy,
                  minMaxZoomPreference: const MinMaxZoomPreference(7, 18),
                  // w przeglądarce kompas MapLibre wchodził pod przycisk pozycji (bez marginesów na webie)
                  compassEnabled: !kIsWeb,
                  compassViewPosition: CompassViewPosition.topRight,
                  compassViewMargins: const Point(16, 140),
                  attributionButtonPosition: AttributionButtonPosition.bottomLeft,
                  myLocationEnabled: _lokalizacja,
                  myLocationTrackingMode: MyLocationTrackingMode.none,
                  myLocationRenderMode: _lokalizacja ? MyLocationRenderMode.compass : MyLocationRenderMode.normal,
                  onMapCreated: (c) {
                    _mapa = c;
                    // Kafelki idą z serwera w telefonie (127.0.0.1), a MapLibre Native bez sieci
                    // (tryb samolotowy, chwilowy brak zasięgu) w ogóle o nie nie pyta: pobrane regiony
                    // byłyby białą plamą. Serwer sam wie, czego bez sieci nie ma (SerwerKafli).
                    if (!kIsWeb) c.forceOnlineMode();
                  },
                  onStyleLoadedCallback: _poZaladowaniuStylu,
                  // w przeglądarce punkt stawia menu po kliknięciu (_menuMapy)
                  onMapLongClick: _przytrzymanie,
                  onMapClick: _klikniecie,
                  onUserLocationUpdated: (l) {
                    // przy nagrywaniu pozycje dla nawigacji idą z usługi (_podlaczPozycje)
                    if (_nawiguje && !_symulacja && !_nagrywa) {
                      _nowaPozycja(l.position.latitude, l.position.longitude, dokladnosc: l.horizontalAccuracy);
                    }
                  },
                  featureTapsTriggersMapClick: true,
                  onCameraTrackingDismissed: () => setState(() => _sledzi = false),
                )
              else
                Center(child: _bladStylu == null ? const CircularProgressIndicator() : Text(_bladStylu!)),
              // w podglądzie tras bez menu i szukania (zmieniałyby schowany plan)
              if (podglad == null)
                SafeArea(
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _nakladka(
                            _kluczMenu,
                            FloatingActionButton.small(heroTag: 'menu', onPressed: _menu, child: const Icon(Icons.menu)),
                          ),
                          const SizedBox(width: 8),
                          _nakladka(
                            _kluczSzukania,
                            FloatingActionButton.small(
                              heroTag: 'szukaj',
                              tooltip: 'Szukaj szczytu, schroniska, przełęczy',
                              onPressed: _szukaj,
                              child: const Icon(Icons.search),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              SafeArea(
                child: Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    // w szerokim oknie przyciski na lewo od panelu trasy
                    padding: EdgeInsets.fromLTRB(12, 12, _panelBoczny ? _szerokoscPanelu + 12 : 12, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _nakladka(
                          _kluczPozycji,
                          FloatingActionButton.small(
                            heroTag: 'pozycja',
                            onPressed: _mojaPozycja,
                            child: Icon(_sledzi ? Icons.my_location : Icons.location_searching),
                          ),
                        ),
                        const SizedBox(height: 8),
                        _nakladka(
                          _kluczWarstw,
                          FloatingActionButton.small(
                            heroTag: 'warstwy',
                            tooltip: _zdjecia ? 'Mapa' : 'Zdjęcia lotnicze',
                            onPressed: () => _ustawZdjecia(!_zdjecia),
                            child: Icon(_zdjecia ? Icons.map_outlined : Icons.satellite_alt),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_nagrywa)
                SafeArea(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: _PasekNagrywania(
                        poczatek: _poczatekNagrania,
                        statystyki: _statystykiNagrania,
                        onStop: _zakonczNagrywanie,
                      ),
                    ),
                  ),
                ),
              if (podglad != null)
                SafeArea(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: _nakladka(
                      _kluczPodpowiedzi,
                      // wstecz w telefonie: chowa trasę, potem kończy podgląd (nie aplikację)
                      PopScope(
                        canPop: false,
                        onPopInvokedWithResult: (wyszlo, _) {
                          if (!wyszlo) _wsteczWPodgladzie();
                        },
                        child: KartaPodgladuTras(
                          trasy: podglad,
                          wybrana: _podgladana,
                          onPokaz: _podejrzyj,
                          onWybierz: _wybierzPodgladana,
                          onLista: _listaZPodgladu,
                          onZakoncz: _zakonczPodglad,
                        ),
                      ),
                    ),
                  ),
                )
              else if (_plan.pusty && _stylGotowy && _pokazywana != null)
                SafeArea(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: _nakladka(
                      _kluczPodpowiedzi,
                      _KartaWedrowki(
                        wedrowka: _pokazywana!,
                        onGpx: () => _gpxWedrowki(_pokazywana!),
                        onZamknij: _schowajWedrowke,
                      ),
                    ),
                  ),
                )
              else if (_plan.pusty && _stylGotowy)
                SafeArea(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 36),
                      child: _nakladka(
                        _kluczPodpowiedzi,
                        Chip(
                          avatar: Icon(kIsWeb ? Icons.mouse_outlined : Icons.touch_app, size: 18),
                          label: Text(
                            !kIsWeb
                                ? '$gestDodawania na mapie, aby zacząć trasę'
                                // wąski ekran (telefon w przeglądarce): bez myszy, krótko
                                : MediaQuery.sizeOf(context).width < 600
                                ? 'Przytrzymaj palec na mapie, aby zacząć trasę'
                                : 'Kliknij mapę prawym przyciskiem, aby zacząć trasę. Lewy przesuwa mapę.',
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_nawiguje && _trasa != null)
                Align(
                  alignment: Alignment.bottomCenter,
                  child: SafeArea(
                    child: _nakladka(
                      _kluczPanelu,
                      PanelNawigacji(
                        trasa: _trasa!,
                        stan: _stanNawigacji,
                        ekranWlaczony: _ekranNieGasnie,
                        onEkranWlaczony: _zmienEkranNieGasnie,
                        onZakoncz: _zakonczNawigacje,
                        onDoTrasy: _prowadzDoTrasy,
                        liczyDoTrasy: _liczyDoTrasy,
                        jestDoTrasy: _doTrasy != null,
                        symulacja: _symulacja,
                        onProfil: _wskazNaTrasie,
                      ),
                    ),
                  ),
                )
              else if (!_plan.pusty && podglad == null) ...[
                if (_panelBoczny && !_panelZwiniety && _trasa != null)
                  Positioned(
                    left: 0,
                    right: _szerokoscPanelu,
                    bottom: 0,
                    child: SafeArea(
                      child: _nakladka(_kluczProfilu, PasekProfilu(trasa: _trasa!, odcinki: _odcinki, onWskazanie: _wskazNaTrasie)),
                    ),
                  ),
                Positioned(
                  top: 0,
                  right: 0,
                  bottom: 0,
                  left: _panelBoczny ? null : 0,
                  width: _panelBoczny ? _szerokoscPanelu : null,
                  child: Align(
                    alignment: _panelBoczny ? Alignment.topCenter : Alignment.bottomCenter,
                    child: SafeArea(
                      // przeglądarka: kliknięcia w panel nie mogą trafiać do mapy pod nim
                      child: _nakladka(
                        _kluczPanelu,
                        PanelTrasy(
                          boczny: _panelBoczny,
                          plan: _plan,
                          trasa: _trasa,
                          odcinki: _odcinki,
                          tryb: _tryb,
                          powrot: _powrot,
                          unikajStromych: _unikajStromych,
                          liczy: _liczy,
                          blad: _bladTrasy,
                          onTryb: _zmienTryb,
                          onPowrot: _zmienPowrot,
                          onUnikajStromych: _zmienUnikanieStromych,
                          szlakiRowerowe: _szlakiRowerowe,
                          onSzlakiRowerowe: _ustawSzlakiRowerowe,
                          przenoszony: _przenoszony,
                          onPrzenies: _przenies,
                          onUsun: (i) => _ustawPlan(_plan.usun(i)),
                          onAnulujPrzenoszenie: () => setState(() => _przenoszony = null),
                          onKolejnosc: (z, na) {
                            _podswietl(null);
                            _ustawPlan(_plan.zmienKolejnosc(z, na));
                          },
                          onCofnij: () => _ustawPlan(_plan.cofnij()),
                          onWyczysc: _wyczysc,
                          nazwaZapisanej: _zapisana?.nazwa,
                          onZapisz: Konto.dostepne ? _zapisz : null,
                          zwiniety: _panelZwiniety,
                          onZwin: (z) {
                            setState(() => _panelZwiniety = z);
                            _podswietl(null);
                          },
                          podswietlony: _podswietlony,
                          onPodswietl: _podswietl,
                          onPokazPunkt: (i) => _podswietl(i, przesun: true),
                          onNaPrzelaj: _tryb.poDrogach
                              ? (i) => _ustawPlan(_plan.ustawPrzelaj(i, !_plan.punkty[i].naPrzelaj))
                              : null,
                          onProwadz: _rozpocznijNawigacje,
                          onGpx: _eksportGpx,
                          onZdjeciaOffline: kIsWeb ? null : _pobierzZdjeciaTrasy,
                          onMapaOffline: kIsWeb ? null : _pobierzMapeTrasy,
                          onProfil: _wskazNaTrasie,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Pasek u góry podczas nagrywania: czerwona kropka, czas, dystans, podejścia, stop.
class _PasekNagrywania extends StatefulWidget {
  const _PasekNagrywania({required this.poczatek, required this.statystyki, required this.onStop});

  final DateTime? poczatek;
  final StatystykiSladu? statystyki;
  final VoidCallback onStop;

  @override
  State<_PasekNagrywania> createState() => _PasekNagrywaniaState();
}

class _PasekNagrywaniaState extends State<_PasekNagrywania> {
  // zegar tylko dla paska (cała mapa nie musi się przebudowywać co sekundę)
  late final Timer _zegar = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _zegar;
  }

  @override
  void dispose() {
    _zegar.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final poczatek = widget.poczatek;
    final czas = poczatek == null ? Duration.zero : DateTime.now().difference(poczatek);
    final g = czas.inHours, m = czas.inMinutes % 60, s = czas.inSeconds % 60;
    final s2 = widget.statystyki;
    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(20),
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.fiber_manual_record, color: Colors.red, size: 14),
            const SizedBox(width: 6),
            Text(
              '$g:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
              '${s2 == null ? '' : ' · ${opisDlugosci(s2.dystans)} · ↑${s2.podejscia.round()} m'}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            IconButton(
              icon: const Icon(Icons.stop),
              tooltip: 'Zakończ nagrywanie',
              visualDensity: VisualDensity.compact,
              onPressed: widget.onStop,
            ),
          ],
        ),
      ),
    );
  }
}

/// Karta zapisanej wędrówki pokazanej na mapie.
class _KartaWedrowki extends StatelessWidget {
  const _KartaWedrowki({required this.wedrowka, required this.onGpx, required this.onZamknij});

  final Wedrowka wedrowka;
  final VoidCallback onGpx;
  final VoidCallback onZamknij;

  @override
  Widget build(BuildContext context) {
    final s = wedrowka.statystyki;
    final teksty = Theme.of(context).textTheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Row(
          children: [
            const Icon(Icons.hiking, color: Color(0xFF1565C0)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(wedrowka.nazwa, style: teksty.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                  Text(
                    '${opisDlugosci(s.dystans)} · ${opisCzasu(s.czasCalkowity)} (w ruchu ${opisCzasu(s.czasRuchu)})'
                    ' · ↑${s.podejscia.round()} m',
                    style: teksty.bodySmall,
                  ),
                  ?wierszGotWedrowki(context, wedrowka),
                ],
              ),
            ),
            IconButton(icon: const Icon(Icons.ios_share), tooltip: 'Plik GPX śladu', onPressed: onGpx),
            IconButton(icon: const Icon(Icons.close), tooltip: 'Schowaj', onPressed: onZamknij),
          ],
        ),
      ),
    );
  }
}
