import 'dart:async';

import '../models/set_values.dart';
import '../models/thermostat_config.dart';
import '../models/thermostat_state.dart';
import 'device_controller.dart';

export 'device_controller.dart' show ConnectPhase, DeviceController;
export 'field_errors.dart';

/// Zakres i krok nastawy wg kontraktu (pkt 7): od 2026-12-14 co 0,1 °C jak gałka termostatu
/// (firmware do 2.1.0 zaokrągla do 0,5).
const targetMin = 15.0;
const targetMax = 30.0;
const targetStep = 0.1;

/// Wartość co 0,1 bez ogonów binarnych (21.3, nie 21.300000000000001).
double roundTenth(double v) => (v * 10).round() / 10;

/// Limity z firmware (src/Control.cpp).
const maxNameLength = 24;
const maxScreenTimeoutMin = 30;

/// Termostat: wspólna obsługa urządzenia + nastawa ±0,1 °C z łączeniem kliknięć.
class ThermostatController extends DeviceController<ThermostatState, ThermostatConfig> {
  ThermostatController({
    required super.device,
    required super.manager,
    this.targetDebounce = const Duration(milliseconds: 600),
    this.confirmTimeout = const Duration(seconds: 3),
  }) : super(codec: thermostatCodec);

  final Duration targetDebounce;

  /// Ile czekać po wysłaniu na State z tą samą nastawą; starszy firmware zaokrągla do 0,5
  /// i nigdy jej nie potwierdzi.
  final Duration confirmTimeout;

  double? _pendingTarget;
  Timer? _targetTimer;
  Timer? _confirmTimer;

  /// Nastawa do pokazania: ta zmieniana właśnie przyciskami albo ta z termostatu.
  double? get displayTarget => _pendingTarget ?? state?.target;
  bool get targetPending => _pendingTarget != null;

  @override
  void onState(ThermostatState state) {
    // Gdy termostat potwierdzi wysłaną nastawę, przestajemy pokazywać lokalną.
    if (_pendingTarget != null && _targetTimer == null && state.target == _pendingTarget) {
      _pendingTarget = null;
      _confirmTimer?.cancel();
      _confirmTimer = null;
    }
  }

  /// +/− 0,1 °C. Kolejne kliknięcia sumują się, wysyłamy po chwili bezczynności.
  void stepTarget(double delta) {
    final current = displayTarget;
    if (current == null) return;
    _pendingTarget = roundTenth(current + delta).clamp(targetMin, targetMax);
    _confirmTimer?.cancel();
    _confirmTimer = null;
    _targetTimer?.cancel();
    _targetTimer = Timer(targetDebounce, _flushTarget);
    notifyChanged();
  }

  Future<void> _flushTarget() async {
    _targetTimer = null;
    final t = _pendingTarget;
    if (t == null) return;
    final result = await send(SetValues(target: t));
    if (!result.ok || result.errors.isNotEmpty || state?.target == t) {
      _pendingTarget = null;
      notifyChanged();
    } else if (_targetTimer == null && _pendingTarget == t) {
      _confirmTimer = Timer(confirmTimeout, () {
        _confirmTimer = null;
        if (_targetTimer != null || _pendingTarget != t) return;
        _pendingTarget = null;
        notifyChanged();
      });
    }
  }

  Future<SetResult> setMode(ThermostatMode mode) => send(SetValues(mode: mode));

  Future<SetResult> setPower(bool on) => send(SetValues(power: on));

  /// Wysyła dowolną zmianę termostatu. Nie rzuca - błąd łącza wraca jako `ok:false` z `errors['_']`.
  Future<SetResult> send(SetValues values) => sendJson(values.toJson());

  @override
  void dispose() {
    _targetTimer?.cancel();
    _confirmTimer?.cancel();
    super.dispose();
  }
}
