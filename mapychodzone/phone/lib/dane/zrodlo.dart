import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;

import '../konto/konto.dart';
import '../trasa/brouter.dart';
import 'adres_danych.dart';
import 'katalog.dart';

/// Skąd ekran mapy bierze dane regionu i jak liczy trasy.
///
/// - Telefon: [Magazyn] – pobrane pliki w katalogu aplikacji, BRouter offline.
/// - Przeglądarka: [ZrodloWww] – pliki z serwera danych (Worker przed R2, z tokenem logowania),
///   trasy z publicznego serwera brouter.de.
abstract class ZrodloDanych {
  /// Treść pliku z paczki (styl.json, GeoJSON punktów).
  Future<String> tekst(String plik);

  /// Fragment pliku z paczki (bajty od [od], [dlugosc] sztuk), np. kafelek modelu terenu.
  Future<Uint8List> zakres(String plik, int od, int dlugosc);

  /// Cały plik danych sprawdzony sumą SHA-256 (np. indeks punktów Europy). Telefon zapisuje go
  /// po pierwszym pobraniu i dalej czyta bez internetu, dopóki katalog nie poda nowej sumy.
  Future<Uint8List> plikDanych(PlikPaczki plik);

  /// Czy plik paczki leży w urządzeniu (pobrany region); w przeglądarce nigdy.
  bool lokalny(String plik);

  /// Adres pliku z paczki do wstawienia w styl mapy (`file:///…` albo `https://…`).
  String adres(String plik);

  /// Adres katalogu z glifami (fontami) mapy.
  String get adresGlifow;

  /// Adres sprite'ów mapy bez rozszerzenia katalogu (`…/sprite`).
  String get adresSprite;

  /// Czy można pobierać i aktualizować regiony (tylko w telefonie).
  bool get pobieranieRegionow;

  Trasownik get trasownik;
}

/// Wersja przeglądarkowa: dane map z serwera danych ([adresDanych], z tokenem logowania),
/// glify i sprite z assets strony.
///
/// ```
/// <adresDanych>katalog.json, styl.json, <region>.pmtiles, <region>-szlaki.pmtiles, …
/// <strona>/assets/assets/mapa/glify, …/sprite   (assets Fluttera)
/// ```
class ZrodloWww implements ZrodloDanych {
  ZrodloWww({Uri? strona, Uri? dane, http.Client? klient, Future<String?> Function()? token})
      : strona = strona ?? Uri.base,
        _dane = dane ?? Uri.parse(adresDanych),
        _token = token ?? Konto.token,
        _klient = klient ?? http.Client();

  final Uri strona;
  final Uri _dane;
  final Future<String?> Function() _token;
  final http.Client _klient;

  Future<Map<String, String>> _naglowki([Map<String, String> inne = const {}]) async {
    final t = await _token();
    return {...inne, if (t != null) 'Authorization': 'Bearer $t'};
  }

  static Never _blad(String plik, int status) {
    if (status == 401 || status == 403) throw Exception('Zaloguj się, żeby oglądać mapę');
    throw Exception('Brak pliku $plik na serwerze (HTTP $status)');
  }

  @override
  Future<String> tekst(String plik) async {
    final odp = await _klient.get(_dane.resolve(plik), headers: await _naglowki());
    if (odp.statusCode != 200) _blad(plik, odp.statusCode);
    // dane są w UTF-8; bez „charset” w nagłówku pakiet http czytałby je jako latin1 (krzaki w nazwach)
    return utf8.decode(odp.bodyBytes);
  }

  @override
  Future<Uint8List> zakres(String plik, int od, int dlugosc) async {
    final odp = await _klient.get(
      _dane.resolve(plik),
      headers: await _naglowki({'Range': 'bytes=$od-${od + dlugosc - 1}'}),
    );
    if (odp.statusCode == 206) return odp.bodyBytes;
    if (odp.statusCode == 200) return Uint8List.sublistView(odp.bodyBytes, od, od + dlugosc);
    _blad(plik, odp.statusCode);
  }

  @override
  Future<Uint8List> plikDanych(PlikPaczki plik) async {
    final odp = await _klient.get(_dane.resolve(plik.plik), headers: await _naglowki());
    if (odp.statusCode != 200) _blad(plik.plik, odp.statusCode);
    if (crypto.sha256.convert(odp.bodyBytes).toString() != plik.sha256) {
      throw Exception('Plik ${plik.plik} na serwerze ma inną sumę niż w katalogu');
    }
    return odp.bodyBytes;
  }

  @override
  bool lokalny(String plik) => false;

  @override
  String adres(String plik) => _dane.resolve(plik).toString();

  @override
  String get adresGlifow => strona.resolve('assets/assets/mapa/glify').toString();

  @override
  String get adresSprite => strona.resolve('assets/assets/mapa/sprite').toString();

  @override
  bool get pobieranieRegionow => false;

  @override
  late final Trasownik trasownik = BRouterOnline(klient: _klient);
}
