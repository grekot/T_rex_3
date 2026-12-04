import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../dane/katalog.dart';
import '../dane/magazyn.dart';
import '../dane/zrodlo.dart';
import '../konto/konto.dart';
import '../mapa/mysz.dart';
import '../urzadzenie.dart';
import 'ekran_mapy.dart';
import 'ekran_moich_tras.dart';
import 'ekran_regionow.dart';

/// Strona: aktualny token logowania dla PMTiles w web/index.html (po zalogowaniu, wylogowaniu
/// i odświeżeniu tokenu; dodatkowo co 10 minut, gdyby odświeżenie nie dało znać).
StreamSubscription<Object?>? _tokenStrony;

void _wysylajTokenStronie() {
  if (_tokenStrony != null) return;
  Future<void> wyslij() async => ustawTokenWww(await Konto.token());
  _tokenStrony = Konto.zmianyTokenu.listen((_) => wyslij());
  Timer.periodic(const Duration(minutes: 10), (_) => wyslij());
}

/// Przygotowuje pliki aplikacji i otwiera mapę wszystkich regionów (pobranych i z serwera).
/// Ekran pobierania regionów tylko wtedy, gdy telefon nie ma ani internetu, ani pobranego regionu.
class EkranStartowy extends StatefulWidget {
  const EkranStartowy({super.key});

  @override
  State<EkranStartowy> createState() => _EkranStartowyState();
}

class _EkranStartowyState extends State<EkranStartowy> {
  String? _blad;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      if (kIsWeb) return await _startWww();
      final magazyn = Magazyn(await Urzadzenie.katalog());
      await magazyn.przygotujZasoby();
      // mapa online (regiony niepobrane) wymaga logowania; bez niego zostają pobrane regiony
      await Konto.czekajNaGotowe();
      if (!mounted) return;
      if (Konto.dostepne && Konto.uzytkownik == null) await zaloguj(context);
      if (!mounted) return;
      final lokalny = magazyn.wczytajKatalog();
      // katalog z serwera jest nowszy (regiony, których jeszcze nie ma w telefonie); bez internetu – zapisany
      final online = await magazyn.katalogOnline();
      final katalog = online ?? lokalny;
      // styl i punkty z pobrania regionu, a na serwerze nowsze (poprawka wydania danych)
      if (online != null) {
        await magazyn.odswiezStyl(online);
        await magazyn.odswiezPunkty(online);
      }
      if (!mounted) return;
      final mapaDziala = katalog != null &&
          katalog.aktualny &&
          (online != null || magazyn.gotoweRegiony(katalog).isNotEmpty);
      final Widget cel = mapaDziala
          ? EkranMapy(
              dane: magazyn,
              katalog: katalog,
              // bez internetu nie wiemy, czy na serwerze jest coś nowszego
              doAktualizacji: online == null ? const [] : magazyn.regionyDoAktualizacji(online),
            )
          : EkranRegionow(magazyn: magazyn, aktualizacja: lokalny != null && !lokalny.aktualny);
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => cel));
    } on Object catch (e) {
      setState(() => _blad = '$e');
    }
  }

  /// Test na komputerze bez konta: dane z lokalnego serwera (`node tool/web.mjs serwer`), np.
  /// `flutter build web --dart-define=TEST_BEZ_KONTA=true --dart-define=DANE=http://localhost:8090/dane/
  /// --dart-define=BEZ_ONLINE=true`. W wydaniu zawsze false.
  static const _testBezKonta = bool.fromEnvironment('TEST_BEZ_KONTA');

  Future<void> _startWww() async {
    // dane map w przeglądarce czyta tylko zalogowany użytkownik (Worker przed R2)
    if (!_testBezKonta) {
      await Konto.czekajNaGotowe();
      if (!mounted) return;
      if (!Konto.dostepne) throw Exception('Nie udało się połączyć z kontem (Firebase). Sprawdź internet i odśwież stronę.');
      await zaloguj(context, opis: 'Zaloguj się, żeby zobaczyć mapę. $opisKonta', powrot: false);
      if (!mounted) return;
      _wysylajTokenStronie();
      ustawTokenWww(await Konto.token());
    }
    final dane = ZrodloWww();
    final katalog = Katalog.zJson(jsonDecode(await dane.tekst('katalog.json')) as Map<String, dynamic>);
    if (katalog.regiony.isEmpty) throw Exception('Katalog na serwerze nie ma regionów');
    if (!mounted) return;
    // widok: ostatni oglądany (EkranMapy), przy pierwszej wizycie Tatry
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
      builder: (_) => EkranMapy(dane: dane, katalog: katalog),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: _blad == null
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Text('Nie udało się uruchomić aplikacji:\n$_blad', textAlign: TextAlign.center),
              ),
      ),
    );
  }
}
