import 'errors.dart';

/// Regułę albo scenę zmieniono lub usunięto w innym miejscu, odkąd ją odczytano. Nic nie zapisano; ponowny zapis
/// świadomie zastępuje tamtą wersję.
class RuleChangedException extends ThermostatException {
  RuleChangedException(this.name, {this.gone = false})
    : super(
        gone
            ? '„$name” usunięto w międzyczasie w innym miejscu. Nic nie zapisano. '
                  'Zapisz jeszcze raz, żeby ją przywrócić.'
            : '„$name” zmieniono w międzyczasie w innym miejscu. Nic nie zapisano. '
                  'Zapisz jeszcze raz, żeby zastąpić tamtą wersję swoją.',
      );

  final String name;
  final bool gone;

  /// Zapis prosto z listy (przełącznik, harmonogram): lista czyta się wtedy od nowa.
  String get inList =>
      '„$name” ${gone ? 'usunięto' : 'zmieniono'} w międzyczasie w innym miejscu. Nic nie zapisano, '
      'lista jest już aktualna.';
}

/// Pilnuje, żeby zapis reguły albo sceny nie zastąpił po cichu cudzej zmiany.
class DocVersions {
  /// Moje zapisy: id → `updatedAt`, null = usunięta.
  final mine = <String, int?>{};

  /// O tej wersji cudzej zmiany już ostrzegliśmy: id → jej `updatedAt`.
  final _warned = <String, int?>{};

  /// `updatedAt` do zapisu dokumentu [id], edytowanego od wersji [base]; [current] - co leży tam teraz (null = nic).
  /// Pierwszy zapis na cudzej, nowszej wersji rzuca [RuleChangedException]. Odczyt i zapis to dwa kroki: zmiana
  /// dokładnie pomiędzy nimi przejdzie niezauważona.
  int stamp(String id, {required String name, required int? base, required Map? current, required DateTime now}) {
    final v = current?['updatedAt'], at = v is num ? v.toInt() : null;
    bool same(int? v) => at == v && (current != null || v == null);
    // Moja wersja liczy się także wtedy, gdy zapis nie zdążył się potwierdzić.
    if (!same(base) && !(mine.containsKey(id) && same(mine[id])) && !(_warned.containsKey(id) && _warned[id] == at)) {
      _warned[id] = at;
      throw RuleChangedException(name, gone: current == null);
    }
    // Zegar tego urządzenia może się spóźniać, a przy uzgadnianiu wygrywa nowszy zapis.
    final ms = now.millisecondsSinceEpoch;
    return at != null && at >= ms ? at + 1 : ms;
  }
}
