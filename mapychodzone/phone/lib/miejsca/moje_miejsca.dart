import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../konto/konto.dart';
import '../pamiec/pamiec.dart';
import '../urzadzenie.dart';
import 'magazyn_miejsc.dart';
import 'miejsca_w_chmurze.dart';

/// Wspólny dla całej aplikacji magazyn moich miejsc: wczytuje się przy pierwszym użyciu
/// i sam łączy z kontem, gdy użytkownik się zaloguje (i rozłącza po wylogowaniu).
class MojeMiejsca {
  MojeMiejsca._();

  static MagazynMiejsc? _magazyn;

  static MagazynMiejsc get magazyn => _magazyn ??= _uruchom();

  static MagazynMiejsc _uruchom() {
    final m = MagazynMiejsc(kIsWeb ? _PlikWPrzegladarce() : _PlikWTelefonie());
    unawaited(() async {
      await m.wczytaj();
      await Konto.czekajNaGotowe();
      Konto.zmiany.listen((u) {
        m.polacz(u == null ? null : MiejscaWChmurze(u.uid, u.email ?? ''), u?.uid);
      });
    }());
    return m;
  }
}

/// Telefon: `miejsca.json` w prywatnym katalogu aplikacji (zapis przez plik tymczasowy).
class _PlikWTelefonie implements PlikMiejsc {
  Future<File> get _plik async => File('${await Urzadzenie.katalog()}/miejsca.json');

  @override
  Future<String?> czytaj() async {
    final f = await _plik;
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<void> zapisz(String tekst) async {
    final f = await _plik;
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(tekst, flush: true);
    await tmp.rename(f.path);
  }
}

/// Przeglądarka: localStorage (`mapychodzone.miejsca`).
class _PlikWPrzegladarce implements PlikMiejsc {
  @override
  Future<String?> czytaj() async => odczytajUstawienie('miejsca');

  @override
  Future<void> zapisz(String tekst) async => zapiszUstawienie('miejsca', tekst);
}
