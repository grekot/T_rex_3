import 'dart:math' as math;

import '../mapa/punkty_nazwane.dart';

/// Rodzaj zapisanego miejsca: od niego zależy znaczek na mapie i na liście.
enum RodzajMiejsca {
  parking('Parking'),
  nocleg('Nocleg'),
  ladne('Ładne miejsce'),
  zrodlo('Źródło wody'),
  inne('Inne');

  const RodzajMiejsca(this.etykieta);
  final String etykieta;

  static RodzajMiejsca zNazwy(Object? nazwa) => values.asNameMap()[nazwa] ?? inne;
}

/// „Moje miejsce”: punkt zapisany przez użytkownika (parking, nocleg, źródło…) z nazwą i notatką.
///
/// Zawsze leży w urządzeniu ([MagazynMiejsc]); po zalogowaniu także na koncie (Firestore
/// `miejsca/{id}`). [wlasciciel] to uid konta, na którym miejsce już jest (null: tylko w urządzeniu).
class Miejsce {
  const Miejsce({
    required this.id,
    required this.nazwa,
    required this.rodzaj,
    this.notatka = '',
    required this.lat,
    required this.lon,
    required this.zmienione,
    this.wlasciciel,
  });

  /// Id dokumentu w Firestore (nadawane w urządzeniu, ten sam format co Firestore).
  final String id;
  final String nazwa;
  final RodzajMiejsca rodzaj;
  final String notatka;
  final double lat;
  final double lon;

  /// Czas ostatniej zmiany (ms od 1970, zegar urządzenia): przy scalaniu wygrywa nowsza wersja.
  final int zmienione;
  final String? wlasciciel;

  /// Wersja formatu dokumentu.
  static const format = 1;

  static const maksNazwy = 100;
  static const maksNotatki = 2000;

  Miejsce zmien({
    String? nazwa,
    RodzajMiejsca? rodzaj,
    String? notatka,
    int? zmienione,
    String? wlasciciel,
  }) => Miejsce(
    id: id,
    nazwa: nazwa ?? this.nazwa,
    rodzaj: rodzaj ?? this.rodzaj,
    notatka: notatka ?? this.notatka,
    lat: lat,
    lon: lon,
    zmienione: zmienione ?? this.zmienione,
    wlasciciel: wlasciciel ?? this.wlasciciel,
  );

  /// Pola dokumentu Firestore bez właściciela i znaczników czasu serwera (dokłada je repozytorium).
  Map<String, dynamic> doMapy() => {
    'v': format,
    'nazwa': nazwa,
    'rodzaj': rodzaj.name,
    'notatka': notatka,
    'lat': lat,
    'lon': lon,
    't': zmienione,
  };

  factory Miejsce.zMapy(String id, Map<String, dynamic> m, {String? wlasciciel}) => Miejsce(
    id: id,
    nazwa: _tekst(m['nazwa'], 'Miejsce', maksNazwy),
    rodzaj: RodzajMiejsca.zNazwy(m['rodzaj']),
    notatka: _tekst(m['notatka'], '', maksNotatki),
    lat: (m['lat'] as num? ?? 0).toDouble(),
    lon: (m['lon'] as num? ?? 0).toDouble(),
    zmienione: (m['t'] as num? ?? 0).toInt(),
    wlasciciel: wlasciciel ?? m['ownerId'] as String?,
  );

  /// Zapis w urządzeniu (plik albo localStorage): pola dokumentu, id i właściciel.
  Map<String, dynamic> doJson() => {'id': id, ...doMapy(), 'w': ?wlasciciel};

  factory Miejsce.zJson(Map<String, dynamic> m) =>
      Miejsce.zMapy(m['id'] as String, m, wlasciciel: m['w'] as String?);

  static String _tekst(Object? v, String domyslny, int maks) {
    final s = v is String ? v : domyslny;
    return s.length > maks ? s.substring(0, maks) : s;
  }

  @override
  bool operator ==(Object other) =>
      other is Miejsce &&
      other.id == id &&
      other.nazwa == nazwa &&
      other.rodzaj == rodzaj &&
      other.notatka == notatka &&
      other.lat == lat &&
      other.lon == lon &&
      other.zmienione == zmienione &&
      other.wlasciciel == wlasciciel;

  @override
  int get hashCode => Object.hash(id, nazwa, rodzaj, notatka, lat, lon, zmienione, wlasciciel);

  @override
  String toString() => 'Miejsce($id, $nazwa, ${rodzaj.name})';
}

final _los = math.Random.secure();
const _znaki = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';

/// Nowe id: 20 losowych liter i cyfr, jak id nadawane przez Firestore.
String noweIdMiejsca() => String.fromCharCodes([for (var i = 0; i < 20; i++) _znaki.codeUnitAt(_los.nextInt(_znaki.length))]);

/// Nazwa obiektu spod palca bez wysokości w nawiasie: „Turbacz (1310 m)” → „Turbacz”.
String nazwaBezWysokosci(String? nazwa) => (nazwa ?? '').replaceAll(RegExp(r'\s*\([^)]*\)\s*$'), '').trim();

/// Typ moich miejsc w wynikach wyszukiwania ([ObiektNaMapie.typ]).
const typMiejsca = 'moje';

/// Moje miejsce jako obiekt wyszukiwarki (ma pod ręką całe miejsce: rodzaj, notatkę).
class ObiektMiejsca extends ObiektNaMapie {
  ObiektMiejsca(this.miejsce) : super(typMiejsca, miejsce.nazwa, miejsce.lon, miejsce.lat, null);
  final Miejsce miejsce;
}

/// Moje miejsca do wyszukiwarki (klucz [regionMoje] w mapie regionów).
PunktyNazwane punktyMiejsc(Iterable<Miejsce> miejsca) => PunktyNazwane([for (final m in miejsca) ObiektMiejsca(m)]);
