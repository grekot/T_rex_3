import 'dart:typed_data';

/// Łączenie kafelków wektorowych (MVT, https://github.com/mapbox/vector-tile-spec) z kilku regionów.
///
/// Szlaki każdego regionu są pocięte na kafelki tylko z jego danych, więc kafelek na granicy dwóch
/// regionów (zwłaszcza na małych zoomach, gdy kafelek ma kilkadziesiąt km) ma w jednym pliku tylko
/// część szlaków. Warstwy o tej samej nazwie łączymy w jedną: cechy z kolejnych kafelków dostają
/// przesunięte indeksy kluczy i wartości (pole `tags`), reszta bajtów przechodzi bez zmian.
Uint8List polaczKafleMvt(List<Uint8List> kafle) {
  if (kafle.length == 1) return kafle.first;
  final warstwy = <String, _Warstwa>{};
  for (final kafel in kafle) {
    for (final pole in _pola(kafel)) {
      if (pole.numer != 3) continue; // Tile.layers
      final w = _Warstwa.czytaj(pole.bajty!);
      final jest = warstwy[w.nazwa];
      if (jest == null) {
        warstwy[w.nazwa] = w;
      } else {
        jest.dolacz(w);
      }
    }
  }
  final wyjscie = _Pisarz();
  for (final w in warstwy.values) {
    wyjscie.bajty(3, w.zapisz());
  }
  return wyjscie.wynik();
}

class _Warstwa {
  _Warstwa(this.nazwa);

  final String nazwa;
  int wersja = 2;
  int extent = 4096;
  final List<Uint8List> cechy = [];
  final List<Uint8List> klucze = [];
  final List<Uint8List> wartosci = [];

  static _Warstwa czytaj(Uint8List b) {
    String? nazwa;
    final cechy = <Uint8List>[], klucze = <Uint8List>[], wartosci = <Uint8List>[];
    int? wersja, extent;
    for (final p in _pola(b)) {
      switch (p.numer) {
        case 1:
          nazwa = String.fromCharCodes(p.bajty!);
        case 2:
          cechy.add(p.bajty!);
        case 3:
          klucze.add(p.bajty!);
        case 4:
          wartosci.add(p.bajty!);
        case 5:
          extent = p.liczba;
        case 15:
          wersja = p.liczba;
      }
    }
    final w = _Warstwa(nazwa ?? '');
    if (wersja != null) w.wersja = wersja;
    if (extent != null) w.extent = extent;
    w.cechy.addAll(cechy);
    w.klucze.addAll(klucze);
    w.wartosci.addAll(wartosci);
    return w;
  }

  /// Dokłada cechy innej warstwy o tej samej nazwie (wszystkie nasze pliki mają extent 4096).
  void dolacz(_Warstwa inna) {
    final dk = klucze.length, dw = wartosci.length;
    klucze.addAll(inna.klucze);
    wartosci.addAll(inna.wartosci);
    for (final c in inna.cechy) {
      cechy.add(_przesunTagi(c, dk, dw));
    }
  }

  Uint8List zapisz() {
    final p = _Pisarz()
      ..liczba(15, wersja)
      ..bajty(1, Uint8List.fromList(nazwa.codeUnits));
    for (final c in cechy) {
      p.bajty(2, c);
    }
    for (final k in klucze) {
      p.bajty(3, k);
    }
    for (final v in wartosci) {
      p.bajty(4, v);
    }
    p.liczba(5, extent);
    return p.wynik();
  }
}

/// Cecha z indeksami tagów przesuniętymi o [dk] (klucze, parzyste pozycje) i [dw] (wartości).
Uint8List _przesunTagi(Uint8List cecha, int dk, int dw) {
  final p = _Pisarz();
  for (final pole in _pola(cecha)) {
    if (pole.numer == 2 && pole.bajty != null) {
      final tagi = _varinty(pole.bajty!);
      final nowe = _Pisarz();
      for (var i = 0; i < tagi.length; i++) {
        nowe.varint(tagi[i] + (i.isEven ? dk : dw));
      }
      p.bajty(2, nowe.wynik());
    } else {
      p.surowe(pole);
    }
  }
  return p.wynik();
}

class _Pole {
  _Pole(this.numer, this.typ, this.liczba, this.bajty, this.surowe);
  final int numer, typ, liczba;
  final Uint8List? bajty;

  /// Całe pole (klucz + wartość) do przepisania bez zmian.
  final Uint8List surowe;
}

Iterable<_Pole> _pola(Uint8List b) sync* {
  var i = 0;
  int varint() {
    var wynik = 0, mnoznik = 1;
    while (true) {
      final bajt = b[i++];
      wynik += (bajt & 0x7f) * mnoznik;
      if (bajt < 0x80) return wynik;
      mnoznik *= 128;
    }
  }

  while (i < b.length) {
    final start = i;
    final klucz = varint();
    final numer = klucz >> 3, typ = klucz & 7;
    switch (typ) {
      case 0:
        final v = varint();
        yield _Pole(numer, typ, v, null, Uint8List.sublistView(b, start, i));
      case 2:
        final dl = varint();
        final dane = Uint8List.sublistView(b, i, i + dl);
        i += dl;
        yield _Pole(numer, typ, 0, dane, Uint8List.sublistView(b, start, i));
      case 1:
        i += 8;
        yield _Pole(numer, typ, 0, null, Uint8List.sublistView(b, start, i));
      case 5:
        i += 4;
        yield _Pole(numer, typ, 0, null, Uint8List.sublistView(b, start, i));
      default:
        throw FormatException('Nieznany typ pola protobuf: $typ');
    }
  }
}

List<int> _varinty(Uint8List b) {
  final wynik = <int>[];
  var i = 0;
  while (i < b.length) {
    var v = 0, mnoznik = 1;
    while (true) {
      final bajt = b[i++];
      v += (bajt & 0x7f) * mnoznik;
      if (bajt < 0x80) break;
      mnoznik *= 128;
    }
    wynik.add(v);
  }
  return wynik;
}

class _Pisarz {
  final BytesBuilder _b = BytesBuilder(copy: false);

  void varint(int v) {
    while (v >= 0x80) {
      _b.addByte((v & 0x7f) | 0x80);
      v = v ~/ 128;
    }
    _b.addByte(v);
  }

  void liczba(int numer, int v) {
    varint(numer << 3);
    varint(v);
  }

  void bajty(int numer, Uint8List dane) {
    varint((numer << 3) | 2);
    varint(dane.length);
    _b.add(dane);
  }

  void surowe(_Pole p) => _b.add(p.surowe);

  Uint8List wynik() => _b.takeBytes();
}
