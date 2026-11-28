import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'slad.dart';

/// Nagrywanie wędrówki przez usługę w Androidzie (Nagrywanie.kt). W przeglądarce niedostępne.
class Rejestrator {
  Rejestrator._();

  static const _kanal = MethodChannel('pl.grekot.mapychodzone/urzadzenie');
  static const _pozycje = EventChannel('pl.grekot.mapychodzone/pozycje');

  static bool get dostepny => !kIsWeb;

  static Future<bool> trwa() async => dostepny && ((await _kanal.invokeMethod<bool>('nagrywanieTrwa')) ?? false);

  /// Zaczyna nagrywać (wymaga zgody na lokalizację). Zwraca, czy usługa ruszyła.
  static Future<bool> start() async => dostepny && ((await _kanal.invokeMethod<bool>('nagrywanieStart')) ?? false);

  static Future<void> stop() async {
    if (dostepny) await _kanal.invokeMethod<void>('nagrywanieStop');
  }

  /// Dotychczasowy ślad z pliku usługi.
  static Future<List<PunktSladu>> slad() async {
    if (!dostepny) return const [];
    final tekst = await _kanal.invokeMethod<String>('sladBiezacy') ?? '';
    return [for (final w in tekst.split('\n')) ?PunktSladu.zWiersza(w)];
  }

  /// Usuwa plik bieżącego śladu (po zapisaniu albo odrzuceniu wędrówki).
  static Future<void> wyczysc() async {
    if (dostepny) await _kanal.invokeMethod<void>('sladWyczysc');
  }

  /// Pozycje na żywo, gdy usługa nagrywa (także przy wygaszonym ekranie, póki aplikacja żyje).
  static Stream<PunktSladu> pozycje() => dostepny
      ? _pozycje.receiveBroadcastStream().map((w) => PunktSladu.zWiersza('$w')).where((p) => p != null).cast()
      : const Stream.empty();
}
