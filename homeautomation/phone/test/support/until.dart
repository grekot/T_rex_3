import 'package:flutter_test/flutter_test.dart';

/// Ile test czeka na zdarzenie z prawdziwego gniazda.
const patient = Duration(seconds: 20);

/// Czeka, aż [ok] da true, zamiast stałego czasu: na zajętym komputerze prawdziwe gniazda i liczniki się spóźniają.
Future<void> until(bool Function() ok, String what, {Duration limit = const Duration(seconds: 20)}) async {
  final watch = Stopwatch()..start();
  while (!ok()) {
    if (watch.elapsed > limit) fail('Nie doczekano się: $what');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Chwila dla zdarzeń z atrap w pamięci: [first], a potem kolejne obroty pętli zdarzeń. Sam czas nie wystarcza -
/// na zajętym komputerze mija, zanim aplikacja przetworzy choć jedno zdarzenie; obroty liczą się razem z nią.
Future<void> turns([Duration first = const Duration(milliseconds: 50)]) async {
  await Future<void>.delayed(first);
  for (var i = 0; i < 30; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
