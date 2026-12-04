import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../konto/konto.dart';
import '../trasa/brouter.dart';
import '../trasa/plan.dart' as trasa;
import 'adres_danych.dart';
import 'katalog.dart';
import 'mapa_trasy_offline.dart';
import 'zrodlo.dart';

/// Pliki aplikacji w prywatnym katalogu telefonu:
///
/// ```
/// <filesDir>/
///   mapy/katalog.json, styl.json, <region>.pmtiles, <region>-szlaki.pmtiles
///   brouter/segments4/*.rd5          dane tras z brouter.de
///   brouter/profile/*.brf, lookups.dat  (kopia z assets)
///   zasoby/glify/<font>/<zakres>.pbf, zasoby/sprite/light*.json|png  (kopia z assets)
/// ```
/// Brak połączenia z serwerem danych (telefon bez internetu).
class BrakSieci implements Exception {
  BrakSieci(this.opis);
  final String opis;
  @override
  String toString() => 'Brak internetu ($opis)';
}

/// Mapa online bez logowania: serwer danych (Worker przed R2) wpuszcza tylko zalogowanych.
/// Dla mapy działa jak brak internetu (zostają pobrane regiony i mapa tras offline).
class BrakLogowania extends BrakSieci {
  BrakLogowania() : super('mapa online wymaga logowania');
  @override
  String toString() => 'Zaloguj się, żeby oglądać mapę online (regiony niepobrane).';
}

/// Plik danych tras BRoutera (kwadrat 5×5°, np. `E15_N45`) z punktem (jak plikiRd5 w katalog.mjs).
String nazwaRd5(double lon, double lat) {
  final x = (lon / 5).floor() * 5, y = (lat / 5).floor() * 5;
  return '${x < 0 ? 'W' : 'E'}${x.abs()}_${y < 0 ? 'S' : 'N'}${y.abs()}';
}

class Magazyn implements ZrodloDanych {
  /// [klient] i [adres] podmieniają testy (sieć z błędami bez prawdziwego serwera).
  Magazyn(this.katalog, {Future<String?> Function()? token, http.Client? klient, Uri? adres})
    : _token = token ?? Konto.token,
      _klient = klient ?? http.Client(),
      _adres = adres ?? adresDanychOnline;

  /// Token logowania do danych online ([adresDanych]); null bez logowania.
  final Future<String?> Function() _token;

  /// Zmienić, gdy zmienią się pliki w assets/brouter albo assets/mapa (wymusza ponowną kopię).
  static const wersjaZasobow = 3; // 3: profil rowerowy trekking.brf (4.12.2026)

  final String katalog;

  String get mapy => '$katalog/mapy';
  String get segmenty => '$katalog/brouter/segments4';
  String get profile => '$katalog/brouter/profile';
  String get profilPieszy => plikProfilu(trasa.profilPieszy);

  /// Plik profilu BRoutera `<nazwa>.brf` (kopia z assets/brouter), np. [trasa.profilRowerowy].
  String plikProfilu(String nazwa) => '$profile/$nazwa.brf';
  String get glify => '$katalog/zasoby/glify';
  String get sprite => '$katalog/zasoby/sprite';

  String get plikKatalogu => '$mapy/katalog.json';

  /// Id regionu otwieranego na starcie (ostatnio oglądany).
  String get plikAktywnego => '$mapy/aktywny.txt';
  String get plikStylu => '$mapy/styl.json';
  String plikMapy(String nazwa) => '$mapy/$nazwa';
  String plikRd5(String nazwa) => '$segmenty/$nazwa.rd5';

  /// Paczki regionów na serwerze (te same pliki co w wydaniu danych; czyta je też strona).
  /// Region niepobrany mapa czyta stąd, kawałkami, gdy telefon ma internet.
  static final adresDanychOnline = Uri.parse(adresDanych);

  final http.Client _klient;
  final Uri _adres;

  /// Mapa pobrana tylko wzdłuż tras (kafelki i punkty), bez całych regionów.
  late final MapaTrasyOffline trasyOffline = MapaTrasyOffline(katalog);

  /// Plik paczki leży w telefonie.
  @override
  bool lokalny(String plik) => File(plikMapy(plik)).existsSync();

  /// Treść pliku: z pobranego regionu, z mapy trasy offline, a gdy go nie ma – z serwera.
  @override
  Future<String> tekst(String plik) async {
    if (lokalny(plik)) return File(plikMapy(plik)).readAsString();
    final zTrasy = trasyOffline.plikDanych(plik);
    if (zTrasy.existsSync()) return zTrasy.readAsString();
    return utf8.decode(await _zSieci(plik));
  }

  /// Styl zapisany przy pobraniu regionu, a katalog [k] z serwera opisuje inny: styl zmienił się
  /// w tym samym wydaniu danych (np. szczyty poza regionami 2.12.2026), a telefon czytałby wciąż
  /// stary. Pobiera nowy z serwera danych i sprawdza sumę; bez sieci czy logowania zostaje stary.
  /// True, gdy plik stylu się zmienił.
  ///
  /// Zapisany katalog dostaje opis nowego stylu: bez tego [regionGotowy] porównywałby nowy plik
  /// ze starym rozmiarem i bez internetu (katalog z telefonu) żaden region nie byłby gotowy.
  Future<bool> odswiezStyl(Katalog k) async {
    final f = File(plikStylu);
    if (!f.existsSync()) return false;
    if (await _zgodny(f, k.styl)) {
      await _opiszWZapisanym(k.styl, (j) => j['styl']); // naprawa po odświeżeniu przed 0.0.30
      return false;
    }
    if (!await _podmien(f, k.styl)) return false;
    await _opiszWZapisanym(k.styl, (j) => j['styl']);
    return true;
  }

  /// Punkty i przeszkody pobranych regionów (małe pliki GeoJSON) zmienione na serwerze poprawką
  /// wydania (np. parkingi przy szlakach 2.12.2026): telefon czytałby stare, dopóki region nie
  /// zostanie zaktualizowany ręcznie, więc pobiera je sam, jak styl ([odswiezStyl]). Sprawdza sumę;
  /// bez sieci zostają stare. Zwraca liczbę podmienionych plików.
  Future<int> odswiezPunkty(Katalog k) async {
    var ile = 0;
    for (final r in k.regiony) {
      for (final (pole, p) in [('punkty', r.punkty), ('przeszkody', r.przeszkody)]) {
        if (p == null) continue;
        final f = File(plikMapy(p.plik));
        if (!f.existsSync()) continue; // region niepobrany
        Object? wpis(Map<String, dynamic> j) =>
            (j['regiony'] as List?)?.cast<Map<String, dynamic>>().where((x) => x['id'] == r.id).firstOrNull?[pole];
        if (await _zgodny(f, p)) {
          await _opiszWZapisanym(p, wpis);
          continue;
        }
        if (!await _podmien(f, p)) continue;
        await _opiszWZapisanym(p, wpis);
        ile++;
      }
    }
    return ile;
  }

  /// Czy plik [f] w telefonie to [p] (rozmiar i suma).
  static Future<bool> _zgodny(File f, PlikPaczki p) async =>
      f.lengthSync() == p.rozmiar && crypto.sha256.convert(await f.readAsBytes()).toString() == p.sha256;

  /// Pobiera [p] z serwera danych w miejsce [f]; false bez sieci albo przy złej sumie (zostaje stary).
  Future<bool> _podmien(File f, PlikPaczki p) async {
    try {
      final dane = await _zSieci(p.plik);
      if (crypto.sha256.convert(dane).toString() != p.sha256) return false;
      final tymczasowy = File('${f.path}.part');
      await tymczasowy.writeAsBytes(dane, flush: true);
      await tymczasowy.rename(f.path);
      return true;
    } on Object {
      return false;
    }
  }

  /// Wpisuje opis pliku [p] (leżącego już w telefonie) do zapisanego katalogu, w miejsce
  /// wskazane przez [wpis] (mapa z polami plik, rozmiar, sha256), jeśli tam jest i się różni.
  Future<void> _opiszWZapisanym(PlikPaczki p, Object? Function(Map<String, dynamic> j) wpis) async {
    final plik = File(plikKatalogu);
    if (!plik.existsSync()) return;
    try {
      final j = jsonDecode(await plik.readAsString()) as Map<String, dynamic>;
      final w = wpis(j);
      if (w is! Map<String, dynamic> || w['plik'] != p.plik) return;
      if (w['rozmiar'] == p.rozmiar && w['sha256'] == p.sha256) return;
      w['rozmiar'] = p.rozmiar;
      w['sha256'] = p.sha256;
      final tymczasowy = File('$plikKatalogu.part');
      await tymczasowy.writeAsString(jsonEncode(j), flush: true);
      await tymczasowy.rename(plikKatalogu);
    } on Object {
      // zapisany katalog nieczytelny: zostaje, jak był
    }
  }

  @override
  Future<Uint8List> plikDanych(PlikPaczki plik) async {
    final f = File(plikMapy(plik.plik));
    if (f.existsSync() && f.lengthSync() == plik.rozmiar) {
      final dane = await f.readAsBytes();
      if (crypto.sha256.convert(dane).toString() == plik.sha256) return dane;
    }
    // kilka MB: przy słabym zasięgu dłużej niż zwykłe 20 s
    final dane = await _zSieci(plik.plik, czas: const Duration(minutes: 3));
    if (crypto.sha256.convert(dane).toString() != plik.sha256) {
      throw Exception('Plik ${plik.plik} na serwerze ma inną sumę niż w katalogu');
    }
    final tymczasowy = File('${f.path}.part');
    await tymczasowy.parent.create(recursive: true);
    await tymczasowy.writeAsBytes(dane, flush: true);
    await tymczasowy.rename(f.path);
    return dane;
  }

  @override
  Future<Uint8List> zakres(String plik, int od, int dlugosc) =>
      lokalny(plik) ? zakresZTelefonu(plik, od, dlugosc) : zakresZSieci(plik, od, dlugosc);

  Future<Uint8List> zakresZTelefonu(String plik, int od, int dlugosc) async {
    final f = await File(plikMapy(plik)).open();
    try {
      await f.setPosition(od);
      return await f.read(dlugosc);
    } finally {
      await f.close();
    }
  }

  Future<Uint8List> zakresZSieci(String plik, int od, int dlugosc) =>
      _zSieci(plik, naglowki: {'Range': 'bytes=$od-${od + dlugosc - 1}'}, od: od, dlugosc: dlugosc);

  Future<Uint8List> _zSieci(
    String plik, {
    Map<String, String>? naglowki,
    int? od,
    int? dlugosc,
    Duration czas = const Duration(seconds: 20),
  }) async {
    final token = await _token();
    if (token == null) throw BrakLogowania();
    final http.Response odp;
    try {
      odp = await _klient
          .get(_adres.resolve(plik), headers: {...?naglowki, 'Authorization': 'Bearer $token'})
          .timeout(czas);
    } on Object catch (e) {
      throw BrakSieci('$e');
    }
    if (odp.statusCode == 401 || odp.statusCode == 403) throw BrakLogowania();
    if (odp.statusCode == 206) return odp.bodyBytes;
    if (odp.statusCode == 200) {
      return od == null ? odp.bodyBytes : Uint8List.sublistView(odp.bodyBytes, od, od + dlugosc!);
    }
    throw Exception('Brak pliku $plik na serwerze (HTTP ${odp.statusCode})');
  }

  /// Kafelek z serwisu online ([KafleOnline]): dane albo null, gdy serwis go nie ma.
  /// Z [zTokenem] (nasz Worker przed API Protomaps) wymaga logowania.
  Future<Uint8List?> kafelekOnline(String adres, {required bool zTokenem}) async {
    final naglowki = {'User-Agent': 'MapyChodzone/1.0'};
    if (zTokenem) {
      final token = await _token();
      if (token == null) throw BrakLogowania();
      naglowki['Authorization'] = 'Bearer $token';
    }
    final http.Response odp;
    try {
      odp = await _klient.get(Uri.parse(adres), headers: naglowki).timeout(const Duration(seconds: 20));
    } on Object catch (e) {
      throw BrakSieci('$e');
    }
    if (zTokenem && (odp.statusCode == 401 || odp.statusCode == 403)) throw BrakLogowania();
    return odp.statusCode == 200 && odp.bodyBytes.isNotEmpty ? odp.bodyBytes : null;
  }

  /// Katalog regionów z serwera (nowszy niż zapisany przy pobieraniu); null bez internetu
  /// albo bez logowania.
  Future<Katalog?> katalogOnline() async {
    try {
      final token = await _token();
      if (token == null) return null;
      final odp = await _klient
          .get(_adres.resolve('katalog.json'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 6));
      if (odp.statusCode != 200) return null;
      return Katalog.zJson(jsonDecode(utf8.decode(odp.bodyBytes)) as Map<String, dynamic>);
    } on Object {
      return null;
    }
  }

  /// Czy w telefonie są dane tras BRoutera dla wszystkich punktów.
  bool maDaneTras(List<(double, double)> punkty) => punkty.every((p) => File(plikRd5(nazwaRd5(p.$1, p.$2))).existsSync());

  // MapLibre Native czyta pliki przez file:///… (ścieżki bezwzględne)
  @override
  String adres(String plik) => 'file://${plikMapy(plik)}';

  @override
  String get adresGlifow => 'file://$glify';

  @override
  String get adresSprite => 'file://$sprite';

  @override
  bool get pobieranieRegionow => true;

  /// Offline, gdy w telefonie są dane tras dla punktów; inaczej (i gdy punkt jest poza nimi) brouter.de.
  @override
  late final Trasownik trasownik = TrasownikMieszany(BRouter(this), BRouterOnline(klient: _klient), maDaneTras);

  /// Kopiuje fonty, sprite'y i profil BRoutera z assets do katalogu aplikacji,
  /// bo MapLibre i BRouter czytają zwykłe pliki (file://), nie assets APK.
  Future<void> przygotujZasoby() async {
    final znacznik = File('$katalog/zasoby/wersja');
    if (znacznik.existsSync() && znacznik.readAsStringSync().trim() == '$wersjaZasobow') return;

    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    for (final asset in manifest.listAssets()) {
      final String cel;
      if (asset.startsWith('assets/mapa/glify/')) {
        cel = '$glify/${asset.substring('assets/mapa/glify/'.length)}';
      } else if (asset.startsWith('assets/mapa/sprite/')) {
        cel = '$sprite/${asset.substring('assets/mapa/sprite/'.length)}';
      } else if (asset.startsWith('assets/brouter/')) {
        cel = '$profile/${asset.substring('assets/brouter/'.length)}';
      } else {
        continue;
      }
      final dane = await rootBundle.load(asset);
      final plik = File(Uri.decodeFull(cel));
      await plik.parent.create(recursive: true);
      await plik.writeAsBytes(dane.buffer.asUint8List(dane.offsetInBytes, dane.lengthInBytes), flush: true);
    }
    await znacznik.parent.create(recursive: true);
    await znacznik.writeAsString('$wersjaZasobow', flush: true);
  }

  /// Katalog paczek zapisany przy ostatnim pobraniu (null = jeszcze nic nie pobrano).
  Katalog? wczytajKatalog() {
    final plik = File(plikKatalogu);
    if (!plik.existsSync()) return null;
    try {
      return Katalog.zJson(jsonDecode(plik.readAsStringSync()) as Map<String, dynamic>);
    } on Object {
      return null;
    }
  }

  /// Czy region ma na telefonie wszystko: mapę, szlaki, punkty, styl i dane tras.
  bool regionGotowy(Katalog k, RegionPaczki r) {
    bool jest(String sciezka, [int? rozmiar]) {
      final f = File(sciezka);
      return f.existsSync() && (rozmiar == null || f.lengthSync() == rozmiar);
    }

    return jest(plikStylu, k.styl.rozmiar) &&
        r.pliki.every((p) => jest(plikMapy(p.plik), p.rozmiar)) &&
        r.rd5.every((n) => jest(plikRd5(n)));
  }

  /// Czy na telefonie leży cokolwiek z regionu (np. starsza wersja do aktualizacji).
  bool regionCzesciowo(RegionPaczki r) => r.pliki.any((p) => File(plikMapy(p.plik)).existsSync());

  /// Regiony z katalogu, które są kompletne na telefonie.
  List<RegionPaczki> gotoweRegiony(Katalog k) => [
        for (final r in k.regiony)
          if (regionGotowy(k, r)) r,
      ];

  /// Regiony pobrane na telefon, dla których katalog [k] (z serwera) ma nowsze pliki.
  List<RegionPaczki> regionyDoAktualizacji(Katalog k) => [
        for (final r in k.regiony)
          if (regionCzesciowo(r) && !regionGotowy(k, r)) r,
      ];

  String? get aktywnyRegion {
    final f = File(plikAktywnego);
    return f.existsSync() ? f.readAsStringSync().trim() : null;
  }

  /// Ostatni widok mapy („lat,lon,zoom”), żeby po uruchomieniu wrócić w to samo miejsce.
  String get plikKamery => '$mapy/kamera.txt';

  String? get kamera {
    final f = File(plikKamery);
    return f.existsSync() ? f.readAsStringSync().trim() : null;
  }

  /// Opcja „Szlaki rowerowe” (plik `rowery.txt`: 1 albo 0); domyślnie wyłączona.
  String get plikRowerow => '$mapy/rowery.txt';

  bool get szlakiRowerowe {
    final f = File(plikRowerow);
    return f.existsSync() && f.readAsStringSync().trim() == '1';
  }

  void zapiszSzlakiRowerowe(bool wlaczone) {
    try {
      File(plikRowerow)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(wlaczone ? '1' : '0');
    } on Object {
      // nie zapamiętamy – po uruchomieniu opcja wróci do wyłączonej
    }
  }

  void zapiszKamere(String zapis) {
    try {
      File(plikKamery)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(zapis);
    } on Object {
      // nie zapamiętamy widoku – nic złego
    }
  }

  Future<void> ustawAktywny(String id) async {
    await File(plikAktywnego).parent.create(recursive: true);
    await File(plikAktywnego).writeAsString(id, flush: true);
  }

  /// Region do otwarcia na starcie: aktywny, jeśli jest kompletny, inaczej pierwszy kompletny.
  /// Null także wtedy, gdy katalog ma starszy format niż wymaga aplikacja (trzeba dociągnąć dane).
  RegionPaczki? gotowyRegion() {
    final k = wczytajKatalog();
    if (k == null || !k.aktualny) return null;
    final gotowe = gotoweRegiony(k);
    for (final r in gotowe) {
      if (r.id == aktywnyRegion) return r;
    }
    return gotowe.firstOrNull;
  }

  /// Miejsce zajmowane przez pliki regionu (bez wspólnych danych tras).
  int zajeteMiejsce(RegionPaczki r) => r.pliki.fold(0, (s, p) {
        final f = File(plikMapy(p.plik));
        return s + (f.existsSync() ? f.lengthSync() : 0);
      });

  /// Usuwa pliki regionu. Dane tras (*.rd5) zostają, jeśli potrzebuje ich inny region,
  /// który jest na telefonie (choćby częściowo).
  Future<void> usunRegion(Katalog k, RegionPaczki r) async {
    for (final p in r.pliki) {
      final f = File(plikMapy(p.plik));
      if (f.existsSync()) await f.delete();
    }
    final potrzebne = {
      for (final inny in k.regiony)
        if (inny.id != r.id && regionCzesciowo(inny)) ...inny.rd5,
    };
    for (final n in r.rd5) {
      final f = File(plikRd5(n));
      if (!potrzebne.contains(n) && f.existsSync()) await f.delete();
    }
  }
}
