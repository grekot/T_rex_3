import 'dart:async';

import 'package:homeautomation/data/local_api.dart';

/// Wspólne dla wszystkich testów: atrapy urządzeń na zajętym komputerze odpowiadają później niż prawdziwe.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  LocalApi.patience = 20;
  await testMain();
}
