import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'miejsce.dart';

/// Gdzie leżą moje miejsca w urządzeniu: plik w telefonie, localStorage w przeglądarce
/// (`plik_miejsc.dart`), w testach pamięć.
abstract interface class PlikMiejsc {
  Future<String?> czytaj();
  Future<void> zapisz(String tekst);
}

class PlikMiejscWPamieci implements PlikMiejsc {
  PlikMiejscWPamieci([this.tekst]);
  String? tekst;

  @override
  Future<String?> czytaj() async => tekst;

  @override
  Future<void> zapisz(String t) async => tekst = t;
}

/// Miejsca na koncie (Firestore `miejsca/{id}`, `miejsca_w_chmurze.dart`); w testach atrapa.
abstract interface class ChmuraMiejsc {
  /// Moje miejsca z konta i czy lista jest potwierdzona przez serwer (a nie tylko z pamięci
  /// podręcznej Firestore): tylko wtedy brak miejsca znaczy, że usunięto je na innym urządzeniu.
  Stream<(List<Miejsce>, bool)> obserwuj();

  /// Nowe miejsce na koncie (z właścicielem i osobami).
  Future<void> utworz(Miejsce m);

  /// Zmiana miejsca, które już jest na koncie (bez ruszania właściciela i osób).
  Future<void> zmien(Miejsce m);

  Future<void> usun(String id);
}

/// Moje miejsca: zawsze w urządzeniu (działają bez konta i bez internetu), a po zalogowaniu
/// także na koncie, wspólne dla telefonu i przeglądarki.
///
/// Scalanie z kontem ([polacz], [scal]):
///  - miejsca dodane bez konta trafiają na konto przy logowaniu,
///  - przy tym samym miejscu w obu wersjach wygrywa nowsza ([Miejsce.zmienione]),
///  - miejsce usunięte w urządzeniu bez sieci czeka na liście [usuniete], aż zniknie z konta,
///  - miejsce z konta, którego serwer już nie ma (usunięte na innym urządzeniu), znika też tu,
///  - po wylogowaniu znikają miejsca tego konta (wrócą po zalogowaniu); te bez konta zostają.
class MagazynMiejsc extends ChangeNotifier {
  MagazynMiejsc(this._plik, {int Function()? zegar}) : _zegar = zegar ?? (() => DateTime.now().millisecondsSinceEpoch);

  final PlikMiejsc _plik;
  final int Function() _zegar;

  final Map<String, Miejsce> _miejsca = {};
  final Set<String> _usuniete = {};

  ChmuraMiejsc? _chmura;
  String? _uid;
  StreamSubscription<(List<Miejsce>, bool)>? _sub;

  bool _wczytane = false;
  bool get wczytane => _wczytane;

  /// Miejsca od ostatnio zmienionego.
  List<Miejsce> get miejsca => _miejsca.values.toList()..sort((a, b) => b.zmienione.compareTo(a.zmienione));

  Miejsce? miejsce(String id) => _miejsca[id];

  /// Id miejsc z konta usuniętych w urządzeniu, czekających na usunięcie z konta.
  Set<String> get usuniete => Set.unmodifiable(_usuniete);

  /// Konto, z którym miejsca są teraz scalane (null: tylko urządzenie).
  String? get uid => _uid;

  Future<void> wczytaj() async {
    try {
      final tekst = await _plik.czytaj();
      if (tekst != null && tekst.isNotEmpty) {
        final m = jsonDecode(tekst) as Map<String, dynamic>;
        for (final j in (m['miejsca'] as List? ?? const []).cast<Map<String, dynamic>>()) {
          try {
            final x = Miejsce.zJson(j);
            _miejsca[x.id] = x;
          } on Object {
            // uszkodzony wpis pomijamy
          }
        }
        _usuniete.addAll([for (final id in m['usuniete'] as List? ?? const []) '$id']);
      }
    } on Object catch (e) {
      debugPrint('Moje miejsca: nie udało się wczytać ($e)');
    }
    _wczytane = true;
    notifyListeners();
  }

  String _doJson() => jsonEncode({
    'v': 1,
    'miejsca': [for (final m in _miejsca.values) m.doJson()],
    'usuniete': _usuniete.toList(),
  });

  /// Zapisy po kolei (każdy zapisuje całą listę: ostatni ma najnowszy stan).
  Future<void> _ostatniZapis = Future.value();

  Future<void> _zapisz() {
    final tekst = _doJson();
    return _ostatniZapis = _ostatniZapis.then((_) => _plik.zapisz(tekst)).catchError((Object e) {
      debugPrint('Moje miejsca: nie udało się zapisać ($e)');
    });
  }

  Future<void> _poZmianie() {
    notifyListeners();
    return _zapisz();
  }

  Future<Miejsce> dodaj({
    required String nazwa,
    required RodzajMiejsca rodzaj,
    String notatka = '',
    required double lat,
    required double lon,
  }) async {
    final m = Miejsce(
      id: noweIdMiejsca(),
      nazwa: nazwa,
      rodzaj: rodzaj,
      notatka: notatka,
      lat: lat,
      lon: lon,
      zmienione: _zegar(),
      wlasciciel: _uid,
    );
    _miejsca[m.id] = m;
    if (_chmura case final c? when _uid != null) _wyslij(c.utworz(m));
    await _poZmianie();
    return m;
  }

  /// Zmienia nazwę, rodzaj albo notatkę miejsca o id [m.id].
  Future<Miejsce?> zmien(Miejsce m, {String? nazwa, RodzajMiejsca? rodzaj, String? notatka}) async {
    final stare = _miejsca[m.id];
    if (stare == null) return null;
    final nowe = stare.zmien(nazwa: nazwa, rodzaj: rodzaj, notatka: notatka, zmienione: _zegar());
    _miejsca[m.id] = nowe;
    if (_chmura case final c? when _uid != null && nowe.wlasciciel == _uid) _wyslij(c.zmien(nowe));
    await _poZmianie();
    return nowe;
  }

  Future<void> usun(String id) async {
    final m = _miejsca.remove(id);
    if (m == null) return;
    if (m.wlasciciel != null) {
      _usuniete.add(id);
      if (_chmura case final c? when m.wlasciciel == _uid) _usunZKonta(c, id);
    }
    await _poZmianie();
  }

  void _wyslij(Future<void> zapis) {
    zapis.catchError((Object e) => debugPrint('Moje miejsca: zapis na koncie nie wyszedł ($e)'));
  }

  /// Usuwa z konta; po odpowiedzi serwera (także odmowie, np. dokumentu już nie ma) zapominamy o nim.
  void _usunZKonta(ChmuraMiejsc c, String id) {
    void koniec() {
      if (_usuniete.remove(id)) _zapisz();
    }

    c.usun(id).then((_) => koniec(), onError: (Object e) {
      debugPrint('Moje miejsca: usuwanie z konta nie wyszło ($e)');
      koniec();
    });
  }

  /// Zalogowanie ([uid] i [chmura]), wylogowanie (null) albo zmiana konta.
  Future<void> polacz(ChmuraMiejsc? chmura, String? uid) async {
    // to samo konto (np. odświeżenie tokenu): nic się nie zmienia
    if (uid == _uid) return;
    await _sub?.cancel();
    _sub = null;
    final poprzedni = _uid;
    _chmura = uid == null ? null : chmura;
    _uid = uid;
    // miejsca poprzedniego konta są na koncie: wrócą po zalogowaniu
    if (poprzedni != null) _miejsca.removeWhere((_, m) => m.wlasciciel == poprzedni);
    final c = _chmura;
    if (c != null && uid != null) {
      // dodane bez konta (albo przed pierwszym logowaniem) idą na konto
      for (final m in _miejsca.values.toList()) {
        if (m.wlasciciel != null) continue;
        final na = m.zmien(wlasciciel: uid);
        _miejsca[m.id] = na;
        _wyslij(c.utworz(na));
      }
      for (final id in _usuniete.toList()) {
        _usunZKonta(c, id);
      }
      _sub = c.obserwuj().listen(
        (s) => scal(s.$1, zSerwera: s.$2),
        onError: (Object e) => debugPrint('Moje miejsca: konto niedostępne ($e)'),
      );
    }
    await _poZmianie();
  }

  /// Scala miejsca z konta z tymi w urządzeniu (zob. opis klasy).
  @visibleForTesting
  void scal(List<Miejsce> zKonta, {required bool zSerwera}) {
    final c = _chmura, uid = _uid;
    if (c == null || uid == null) return;
    var zmiana = false;
    final ids = <String>{};
    for (final d in zKonta) {
      ids.add(d.id);
      if (_usuniete.contains(d.id)) continue;
      final l = _miejsca[d.id];
      if (l == null || d.zmienione > l.zmienione) {
        final nowe = d.zmien(wlasciciel: d.wlasciciel ?? uid);
        if (nowe != l) {
          _miejsca[d.id] = nowe;
          zmiana = true;
        }
      } else if (l.zmienione > d.zmienione && l.wlasciciel == uid) {
        // zmienione w urządzeniu bez konta albo bez sieci
        _wyslij(c.zmien(l));
      }
    }
    if (zSerwera) {
      final przed = _miejsca.length;
      _miejsca.removeWhere((id, m) => m.wlasciciel == uid && !ids.contains(id));
      if (_miejsca.length != przed) zmiana = true;
    }
    if (zmiana) _poZmianie();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
