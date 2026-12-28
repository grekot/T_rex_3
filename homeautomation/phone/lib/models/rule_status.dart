// Potwierdzenia reguł z huba (API.md „Potwierdzenie reguł w chmurze”, od hub 0.3.63): `devices/{hub}/rules` mówi, którą
// wersję każdej automatyki i sceny hub ma i czy ją wykonuje. Czysty Dart.

enum RuleAck {
  /// Przyjęta i wykonywana, ewentualnie z uwagami.
  runs,

  /// Przyjęta, ale nie jest wykonywana.
  problem,

  /// Nieprzyjęta.
  rejected,

  /// Hub jeszcze nie widział tej wersji.
  waiting,

  /// Hub ma nowszą wersję i zaraz wyśle ją do chmury.
  hubNewer,

  /// Usunięcie potwierdzone.
  removed,

  /// Hub nie potwierdza reguł (starszy albo zapis jest po innej wersji).
  unsupported,
}

/// Co hub mówi o jednej regule albo scenie.
class RuleStatus {
  const RuleStatus(this.ack, {this.previousRuns = false, this.error, this.remarks = const [], this.more = false});

  final RuleAck ack;

  /// Nieprzyjęta, ale działa poprzednia wersja.
  final bool previousRuns;

  /// `json`, `too_large`, `limit`, `id`.
  final String? error;

  /// `problems` i `warnings`, np. `then[1] unknown`.
  final List<String> remarks;

  /// Hub pominął część uwag albo wszystkie.
  final bool more;

  bool get failed => ack == RuleAck.problem || ack == RuleAck.rejected;

  bool get hasRemarks => remarks.isNotEmpty || more;

  /// Zdanie dla użytkownika.
  String text({bool scene = false}) {
    final why = remarks.map((r) => hubRemarkText(r, scene: scene)).join('; ');
    final rest = more ? (remarks.isEmpty ? '' : '; są też inne uwagi') : '';
    switch (ack) {
      case RuleAck.runs:
        if (!hasRemarks) return 'Hub przyjął.';
        return why.isEmpty ? 'Hub przyjął, ale są uwagi.' : 'Hub przyjął, ale: $why$rest.';
      case RuleAck.problem:
        final what = 'Hub nie wykonuje tej ${scene ? 'sceny' : 'reguły'}';
        return why.isEmpty ? '$what.' : '$what: $why$rest.';
      case RuleAck.rejected:
        final reason = switch (error) {
          'json' => 'nie umie jej odczytać',
          'too_large' => 'jest za duża',
          'limit' => 'nie ma już miejsca, mieści 50 ${scene ? 'scen' : 'reguł'}',
          'id' => 'ma niedozwolone id',
          _ => 'powód: $error',
        };
        return 'Hub nie przyjął tej wersji: $reason. '
            '${previousRuns ? 'Działa poprzednia.' : 'Tej ${scene ? 'sceny' : 'reguły'} nie wykonuje.'}';
      case RuleAck.waiting:
        return 'Hub jeszcze nie potwierdził tej wersji.';
      case RuleAck.hubNewer:
        return 'Hub ma już nowszą wersję, zapisaną w innym miejscu.';
      case RuleAck.removed:
        return 'Hub usunął.';
      case RuleAck.unsupported:
        return '';
    }
  }
}

/// Cała gałąź `rules` jednego huba.
class HubRuleStatus {
  /// [rules] - `devices/{hub}/rules`, [infoFw] - `devices/{hub}/info/fw`. Zapis po innej wersji firmware jest nieważny.
  HubRuleStatus(Object? rules, Object? infoFw)
    : _rules = rules is Map && rules['fw'] is String && rules['fw'] == infoFw ? rules : null;

  final Map<Object?, Object?>? _rules;

  bool get supported => _rules != null;

  /// Stan dokumentu [id] z `updatedAt` = [updatedAt] (null = bez tego pola); [deleted] - dokumentu już nie ma.
  RuleStatus of(String id, {int? updatedAt, bool deleted = false, bool scene = false}) {
    final rules = _rules;
    if (rules == null) return const RuleStatus(RuleAck.unsupported);
    final all = rules[scene ? 'scenes' : 'automations'], e = all is Map ? all[id] : null;
    if (deleted) return RuleStatus(e == null ? RuleAck.removed : RuleAck.waiting);
    int? time(Object? v) => v is num ? v.toInt() : null;
    final m = e is Map ? e : const <Object?, Object?>{};
    final at = time(e) ?? time(m['at']), runs = time(e) ?? time(m['runs']), want = updatedAt ?? 0;
    if (at == null || at < want) return const RuleStatus(RuleAck.waiting);
    if (at > want) return const RuleStatus(RuleAck.hubNewer);
    List<String> list(Object? v) => [
      for (final x in (v is List ? v : const <Object?>[]))
        if (x is String) x,
    ];
    final error = m['error'];
    return RuleStatus(
      error is String ? RuleAck.rejected : (runs == at ? RuleAck.runs : RuleAck.problem),
      previousRuns: error is String && runs != null,
      error: error is String ? error : null,
      remarks: [...list(m['problems']), ...list(m['warnings'])],
      more: m['more'] == true,
    );
  }
}

const _codes = {
  'unknown': 'hub nie zna tego bloku i go pomija',
  'time': 'zła godzina',
  'days': 'złe dni tygodnia',
  'sun': 'zła pora słońca',
  'point': 'brakuje urządzenia albo pomiaru',
  'op': 'złe porównanie',
  'for': 'zły czas „przez …”',
  'set': 'brakuje polecenia dla urządzenia',
  'delay': 'zły czas czekania',
  'scene': 'brakuje sceny',
  'log': 'brakuje treści wpisu',
  'notify': 'brakuje treści wiadomości',
  'timer': 'zła nazwa timera',
  'timer: start': 'zły czas timera',
  'stop': 'źle zapisany blok „zakończ”',
  'var': 'zła nazwa zmiennej',
  'var: set': 'zła wartość zmiennej',
  'var: add': 'zła liczba w „zmień o”',
  'calc': 'źle zapisane działanie',
  'if: brak warunkow': 'brakuje warunku',
  'var: toggle': 'źle zapisany blok „przełącz zmienną”',
  'skip': 'źle zapisany pominięty blok',
  'mode': 'zły sposób działania, gdy reguła już trwa',
  'brak wyzwalaczy': 'brakuje „Kiedy”',
  'brak akcji': 'brakuje kroków',
  'actions': 'brakuje listy kroków',
};

/// Uwaga huba `<miejsce> <kod>` słowami: „krok 2: hub nie zna tego bloku i go pomija”. Nieznany kod zostaje, jak jest.
String hubRemarkText(String remark, {bool scene = false}) {
  final m = RegExp(r'^((?:when|if|then|actions)\[\d+\]\S*) (.+)$').firstMatch(remark.trim());
  final code = m?.group(2) ?? remark.trim();
  // Działanie w kroku ma przed kodem miejsce: `var: set calc`.
  if (code.startsWith('json: za gleboko')) return 'za dużo bloków jeden w drugim';
  final said = _codes[code] ?? (RegExp(r'\bcalc$').hasMatch(code) ? _codes['calc']! : code);
  if (m == null) return said;
  final places = <String>[];
  for (final (i, part) in m.group(1)!.split('.').indexed) {
    final p = RegExp(r'^(\w+)(?:\[(\d+)\])?$').firstMatch(part);
    if (p == null) continue;
    final n = (int.tryParse(p.group(2) ?? '') ?? 0) + 1;
    final place = switch (p.group(1)) {
      'when' => '„Kiedy” nr $n',
      'if' || 'wait' || 'any' || 'all' => 'warunek $n',
      'then' when i > 0 => 'w środku krok $n',
      'then' || 'actions' => 'krok $n',
      'else' => 'w przeciwnym razie krok $n',
      'do' => 'w środku krok $n',
      _ => null,
    };
    if (place != null) places.add(place);
  }
  return '${places.join(', ')}: $said';
}
