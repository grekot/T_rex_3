import '../models/firmware.dart';
import '../models/hub.dart';
import '../models/hub_timer.dart';
import '../models/json_utils.dart';
import '../models/remote.dart';
import '../models/scene.dart';
import '../models/weather_compare.dart';
import 'errors.dart';
import 'local_api.dart';

/// Hub odrzucił automatykę albo scenę (`400 invalid` + `problems`).
class HubInvalidException extends ThermostatException {
  HubInvalidException(this.problems) : super('Hub odrzucił regułę: ${problems.join('; ')}');

  final List<String> problems;
}

/// Hub nie przyjął zatwierdzenia aktualizacji: błąd per węzeł (`unknown`, `busy`, `not_ready`).
class HubApplyException extends ThermostatException {
  HubApplyException(this.errors)
    : super(errors.entries.map((e) => '${e.key}: ${describeApplyError(e.value)}').join('\n'));

  final Map<String, String> errors;
}

/// Hub nie przyjął albo nie anulował odliczania (`device|set|in|at|forbidden|limit|not_found`).
class HubTimerException extends ThermostatException {
  HubTimerException(this.code) : super(describeTimerError(code));

  final String code;
}

String describeApplyError(String code) => switch (code) {
  'unknown' => 'hub nie zna tego węzła',
  'busy' => 'węzeł już się aktualizuje',
  'not_ready' => 'hub nie pobrał jeszcze pliku',
  'forbidden' => 'zatwierdza tylko właściciel domu',
  final c => c,
};

/// Wynik polecenia do urządzenia podrzędnego: `pending` = urządzenie nie odpowiedziało w 3 s (hub dokończy).
typedef HubSetResult = ({bool ok, bool pending, Map<String, String> errors, Json? state});

/// Lokalne API huba (kontrakt pkt 11) - w sieci domowej, tokenem telefonu.
class HubApi {
  HubApi(this.api);

  final LocalApi api;

  static String _error(Object? code) => switch (code) {
    'unsupported' => 'Hub jeszcze tego nie obsługuje (Tuya - w kolejnej wersji).',
    'too_many_devices' => 'Hub ma już 30 urządzeń.',
    'host' => 'Zły adres urządzenia (potrzebny adres IPv4).',
    'token' => 'Zły token węzła.',
    'id' => 'Zły identyfikator urządzenia.',
    'adapter' => 'Nieznany rodzaj urządzenia.',
    'deviceId' => 'Brak identyfikatora urządzenia eWeLink.',
    'localKey' => 'Zły klucz urządzenia (eWeLink: devicekey - 36 znaków, Bluetooth: 32 znaki hex).',
    'paired' => 'Parowanie wygasło - podłącz czujnik ponownie.',
    'seconds' => 'Zły czas szukania.',
    'fields' => 'Brakuje wymaganych pól.',
    'type' => 'Nieznany typ urządzenia.',
    'not_found' => 'Hub nie zna tego wpisu.',
    'limit' => 'Hub ma już 50 wpisów.',
    'range' => 'Wartość poza zakresem.',
    _ => describeApiError(code as String?),
  };

  Json _ok(Object? v) {
    if (v is! Map) throw const ThermostatException('Hub zwrócił nieoczekiwaną odpowiedź.');
    final j = v.cast<String, dynamic>();
    if (j['ok'] == false) {
      if (j['error'] == 'invalid') {
        throw HubInvalidException([for (final p in (j['problems'] is List ? j['problems'] as List : const [])) '$p']);
      }
      throw ThermostatException(_error(j['error']));
    }
    return j;
  }

  // ---- urządzenia podrzędne

  Future<List<HubChild>> devices() async {
    final v = await api.request('GET', '/api/devices');
    if (v is Map) _ok(v);
    return [
      for (final e in (v is List ? v : const []))
        if (e is Map) HubChild.fromJson(e.cast<String, dynamic>()),
    ];
  }

  Future<HubDiscovery> discover() async => HubDiscovery.fromJson(_ok(await api.request('GET', '/api/discover')));

  /// Tryb „szukaj” czujników Bluetooth na [seconds] s - zwraca liczbę węzłów `btnode` online (0 = nie ma czym szukać).
  Future<int> bleScan({int seconds = 120}) async =>
      asInt(_ok(await api.request('POST', '/api/ble/scan', body: {'seconds': seconds}))['nodes'], 'nodes');

  /// Koniec szukania (hub i tak wyłącza je sam po czasie).
  Future<void> bleStop() async => _ok(await api.request('POST', '/api/ble/scan', body: {'stop': true}));

  /// Słyszane, niedodane czujniki Bluetooth i węzły `btnode`.
  Future<BleSeen> bleSeen() async => BleSeen.fromJson(_ok(await api.request('GET', '/api/ble/seen')));

  /// Dodanie albo zmiana (to samo `id`) - zwraca `id` nadane przez hub.
  Future<String> addDevice(Json device) async =>
      asString(_ok(await api.request('POST', '/api/devices', body: device))['id'], 'id');

  Future<void> deleteDevice(String id) async => _ok(await api.request('DELETE', '/api/devices', query: {'id': id}));

  // ---- zegarki i piloty Bluetooth (pkt 15.1)

  /// Rejestracja zegarka tokenem tej osoby (co najmniej `control`): hub nadaje `id`, `slot` i nowy klucz
  /// (ponowna rejestracja tego samego `watchId` unieważnia stary).
  Future<({String id, int slot, String key, int cfgVer})> registerRemote({
    required String watchId,
    required String name,
    String kind = 'watch',
  }) async {
    final j = _ok(await api.request('POST', '/api/remotes', body: {'kind': kind, 'watchId': watchId, 'name': name}));
    return (
      id: asString(j['id'], 'id'),
      slot: asInt(j['slot'], 'slot'),
      key: asString(j['key'], 'key'),
      cfgVer: asInt(j['cfgVer'], 'cfgVer', 1),
    );
  }

  /// Zarejestrowane zegarki i piloty (bez kluczy) - z `lastUsed` i węzłem `via`.
  Future<List<HubRemote>> remotes() async {
    final v = await api.request('GET', '/api/remotes');
    if (v is Map) _ok(v);
    return [
      for (final e in (v is List ? v : const []))
        if (e is Map) HubRemote.fromJson(e.cast<String, dynamic>()),
    ];
  }

  /// Nowa lista punktów pilota (ten sam dokument co `homes/{h}/remotes/{id}`).
  Future<void> putRemote(String id, Json doc) async => _ok(await api.request('PUT', '/api/remotes/$id', body: doc));

  /// Odłączenie pilota - hub unieważnia klucz.
  Future<void> deleteRemote(String id) async => _ok(await api.request('DELETE', '/api/remotes/$id'));

  Future<HubSetResult> setDevice(String id, Json values) async {
    final j = await api.request('POST', '/api/devices/$id/set', body: values, timeout: const Duration(seconds: 8));
    if (j is! Map) throw const ThermostatException('Hub zwrócił nieoczekiwaną odpowiedź.');
    if (j['ok'] == false && j['errors'] == null) throw ThermostatException(_error(j['error']));
    final errors = <String, String>{
      for (final e in ((j['errors'] is Map ? j['errors'] as Map : const {})).entries) '${e.key}': '${e.value}',
    };
    return (
      ok: j['ok'] == true,
      pending: j['pending'] == true,
      errors: errors,
      state: asObjectOrNull(j['state'], 'state'),
    );
  }

  // ---- automatyki i sceny

  Future<AutomationsInfo> automations() async =>
      AutomationsInfo.fromJson(_ok(await api.request('GET', '/api/automations')));

  /// Jedna reguła tak, jak trzyma ją hub; null = nie ma takiej.
  Future<Json?> automation(String id) async {
    final j = await api.request('GET', '/api/automations/$id');
    return j is Map && j['ok'] == false && j['error'] == 'not_found' ? null : _ok(j);
  }

  Future<int?> putAutomation(Automation a, {int? updatedAt}) async {
    final j = _ok(await api.request('PUT', '/api/automations/${a.id}', body: a.toJson(updatedAt: updatedAt)));
    return j['updatedAt'] is num ? (j['updatedAt'] as num).toInt() : null;
  }

  Future<void> deleteAutomation(String id) async => _ok(await api.request('DELETE', '/api/automations/$id'));

  Future<void> runAutomation(String id) async => _ok(await api.request('POST', '/api/automations/$id/run'));

  /// Próba reguły: hub niczym nie steruje. Regułę z błędami też opisuje w odpowiedzi (`problems`), a nie wyjątkiem.
  Future<RuleTest> testAutomation(Json rule) async {
    final j = await api.request('POST', '/api/automations/test', body: rule);
    if (j is! Map) throw const ThermostatException('Hub zwrócił nieoczekiwaną odpowiedź.');
    return RuleTest.fromJson(j['conditions'] is List ? j.cast<String, dynamic>() : _ok(j));
  }

  Future<List<HubLogEntry>> automationLog() => _log('/api/automations/log');

  Future<List<HubLogEntry>> sceneLog() => _log('/api/scenes/log');

  Future<List<HubLogEntry>> _log(String path) async {
    final v = await api.request('GET', path);
    final list = v is List ? v : (v is Map && v['items'] is List ? v['items'] as List : const []);
    return [
      for (final e in list)
        if (e is Map) HubLogEntry.fromJson(e.cast<String, dynamic>()),
    ];
  }

  Future<void> putScene(Scene s, {int? updatedAt}) async =>
      _ok(await api.request('PUT', '/api/scenes/${s.id}', body: {...s.toJson(), 'updatedAt': ?updatedAt}));

  Future<void> deleteScene(String id) async => _ok(await api.request('DELETE', '/api/scenes/$id'));

  Future<void> runScene(String id) async => _ok(await api.request('POST', '/api/scenes/$id/run'));

  // ---- odliczanie (timery, pkt 11)

  /// `POST /api/timers` - Set [values] urządzenia [device] za [inSeconds] s; zwraca `id` i chwilę wykonania
  /// (null, gdy hub nie zna czasu).
  /// Błąd pola (`device|set|in|at|limit`) - [HubTimerException].
  Future<({String id, DateTime? at})> addTimer(String device, Json values, int inSeconds) async {
    final j = await api.request('POST', '/api/timers', body: {'device': device, 'set': values, 'in': inSeconds});
    if (j is Map && j['ok'] == false && j['error'] is String) throw HubTimerException(j['error'] as String);
    final r = _ok(j);
    final at = r['at'];
    return (id: asString(r['id'], 'id'), at: at is num ? DateTime.fromMillisecondsSinceEpoch(at.toInt() * 1000) : null);
  }

  Future<void> cancelTimer(String id) async {
    final j = await api.request('DELETE', '/api/timers/$id');
    if (j is Map && j['ok'] == false && j['error'] is String) throw HubTimerException(j['error'] as String);
    _ok(j);
  }

  // ---- pogoda (pkt 11)

  /// `GET /api/weather/compare` (hub 0.3.43+): Open-Meteo i MET Norway obok siebie. Pogoda wyłączona →
  /// [WeatherOffException]; starszy hub → [ThermostatException] „nie zna”.
  Future<WeatherCompare> weatherCompare() async {
    final c = WeatherCompare.fromJson(await api.request('GET', '/api/weather/compare'));
    if (c == null) throw const ThermostatException('Hub zwrócił nieczytelne porównanie pogody.');
    return c;
  }

  // ---- aktualizacje węzłów (pkt 3e)

  Future<HubUpdates> updates() async => HubUpdates.fromJson(_ok(await api.request('GET', '/api/updates')));

  /// Zatwierdzenie: hub aktualizuje po kolei (pierwszy węzeł, 10 min obserwacji, reszta). `409` z błędami po id
  /// (`unknown|busy|not_ready`) - nic nie trafia do kolejki.
  Future<void> applyUpdates(List<String> ids) async {
    final j = await api.request('POST', '/api/updates/apply', body: {'devices': ids});
    if (j is Map && j['ok'] == false && j['errors'] is Map) {
      throw HubApplyException({for (final e in (j['errors'] as Map).entries) '${e.key}': '${e.value}'});
    }
    _ok(j);
  }

  /// Hub pobiera manifest od razu (zamiast co 6 h).
  Future<void> checkUpdates() async => _ok(await api.request('POST', '/api/updates/check'));

  /// `POST /api/time` - czas z telefonu, gdy hub go nie zna (bez internetu i RTC).
  Future<void> setTime(DateTime now) async =>
      _ok(await api.request('POST', '/api/time', body: {'ts': now.millisecondsSinceEpoch ~/ 1000}));
}
