import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import '../firebase_options.dart';

/// Konto Firebase (to samo co w Zakupach, Powrocie i Wadze) do zapisywania tras.
///
/// Konto jest potrzebne do mapy online (strona i niepobrane regiony w telefonie: dane czyta się
/// z tokenem logowania) i do „Moich tras”. Pobrane regiony i trasy działają bez konta i internetu.
///
/// Testy na komputerze bez prawdziwego projektu: `--dart-define=EMULATOR=localhost`
/// łączy z emulatorami Firebase (Auth 9099, Firestore 8080) projektu demo-mapychodzone.
class Konto {
  Konto._();

  static bool _dostepne = false;

  /// Czy w tej wersji da się zalogować (jest konfiguracja Firebase i się wczytała).
  static bool get dostepne => _dostepne;

  /// Koniec [inicjuj] (udany albo nie): mapa startuje bez czekania na Firebase, a przycisk
  /// „Zapisz” i logowanie pojawiają się, gdy konto jest gotowe.
  static final ValueNotifier<bool> gotowe = ValueNotifier(false);

  static const _emulator = String.fromEnvironment('EMULATOR');

  static Future<void> inicjuj() async {
    try {
      await _inicjuj();
    } finally {
      gotowe.value = true;
    }
  }

  static Future<void> _inicjuj() async {
    try {
      if (_emulator.isNotEmpty) {
        await Firebase.initializeApp(
          options: const FirebaseOptions(
            apiKey: 'demo',
            appId: '1:1:web:1',
            messagingSenderId: '1',
            projectId: 'demo-mapychodzone',
          ),
        );
        await FirebaseAuth.instance.useAuthEmulator(_emulator, 9099);
        FirebaseFirestore.instance.useFirestoreEmulator(_emulator, 8080);
        _dostepne = true;
        return;
      }
      if (!firebaseConfigured) return;
      // w przeglądarce Firebase ładuje biblioteki z sieci: bez internetu mapa rusza bez konta
      await Firebase.initializeApp(options: firebaseOptions).timeout(const Duration(seconds: 15));
      _dostepne = true;
    } on Object catch (e) {
      debugPrint('Firebase niedostępny: $e');
    }
  }

  static User? get uzytkownik => _dostepne ? FirebaseAuth.instance.currentUser : null;

  static Stream<User?> get zmiany =>
      _dostepne ? FirebaseAuth.instance.authStateChanges() : Stream<User?>.value(null);

  /// Zmiany użytkownika i odświeżenia jego tokenu (co ok. godzinę).
  static Stream<User?> get zmianyTokenu =>
      _dostepne ? FirebaseAuth.instance.idTokenChanges() : Stream<User?>.value(null);

  /// Czeka na koniec [inicjuj] (najwyżej tyle, ile on trwa: do ok. 15 s bez internetu).
  static Future<void> czekajNaGotowe() async {
    if (gotowe.value) return;
    final c = Completer<void>();
    void sluchacz() {
      if (gotowe.value && !c.isCompleted) c.complete();
    }

    gotowe.addListener(sluchacz);
    await c.future;
    gotowe.removeListener(sluchacz);
  }

  /// Token logowania Firebase (JWT) do danych map online (Worker przed R2); null bez logowania.
  /// Firebase trzyma go w pamięci i sam odświeża, gdy zbliża się koniec ważności.
  static Future<String?> token() async {
    final u = uzytkownik;
    if (u == null) return null;
    try {
      return await u.getIdToken();
    } on Object {
      return null;
    }
  }

  static Future<void> wyloguj() => FirebaseAuth.instance.signOut();
}
