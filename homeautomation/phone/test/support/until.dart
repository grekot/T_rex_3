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
