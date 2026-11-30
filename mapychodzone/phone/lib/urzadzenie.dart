import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Kanał do Androida (MainActivity.kt): katalog plików, zgoda na lokalizację, ekran.
/// W przeglądarce o lokalizację pyta sama przeglądarka (przy pierwszym użyciu przez mapę).
class Urzadzenie {
  static const _kanal = MethodChannel('pl.grekot.mapychodzone/urzadzenie');

  /// Prywatny katalog aplikacji (filesDir).
  static Future<String> katalog() async => (await _kanal.invokeMethod<String>('katalog'))!;

  static Future<bool> maZgodeLokalizacji() async =>
      !kIsWeb && ((await _kanal.invokeMethod<bool>('maZgodeLokalizacji')) ?? false);

  /// Pokazuje systemowe pytanie o lokalizację (jeśli trzeba). Zwraca, czy jest zgoda.
  static Future<bool> poprosOLokalizacje() async =>
      kIsWeb || ((await _kanal.invokeMethod<bool>('poprosOLokalizacje')) ?? false);

  /// Czy Android pozwala aplikacji działać w tle bez ograniczeń baterii (bez usypiania).
  /// W przeglądarce i przy starszym kanale: true (nie ma o co pytać).
  static Future<bool> bateriaBezOgraniczen() async {
    if (kIsWeb) return true;
    try {
      return (await _kanal.invokeMethod<bool>('bateriaBezOgraniczen')) ?? true;
    } on Object {
      return true;
    }
  }

  /// Otwiera systemowe pytanie o pracę bez ograniczeń baterii. Zwraca, czy okno się otworzyło.
  static Future<bool> poprosOBaterie() async {
    if (kIsWeb) return false;
    try {
      return (await _kanal.invokeMethod<bool>('poprosOBaterie')) ?? false;
    } on Object {
      return false;
    }
  }

  static Future<void> ekranWlaczony(bool wlaczony) async {
    if (!kIsWeb) await _kanal.invokeMethod<void>('ekranWlaczony', wlaczony);
  }

  /// Wibracja według wzoru [przerwa, drganie, przerwa, drganie, …] (ms). W przeglądarce nic.
  static Future<void> wibruj(List<int> wzor) async {
    if (kIsWeb) return;
    try {
      await _kanal.invokeMethod<void>('wibruj', {'wzor': wzor});
    } on Object {
      // starsza wersja kanału albo brak wibracji: bez alarmu wibracją
    }
  }
}
