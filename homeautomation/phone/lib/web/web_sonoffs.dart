// Sonoffy z eWeLink na stronie: lista z chmury, nazwy, pokoje, dodawanie i usuwanie przez hub.
// Strona nie rozmawia z eWeLink (jego API nie wpuszcza przeglądarek) - robi to hub, a dostaje dane zaszyfrowane.
// Nic tu nie przełącza świateł poza [WebSonoffs.setChannel], wołanym tylko z przełącznika na ekranie.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../controllers/device_controller.dart';
import '../controllers/device_hub.dart';
import '../controllers/field_errors.dart';
import '../controllers/light_controller.dart';
import '../data/cloud_access.dart';
import '../data/cloud_connection.dart';
import '../data/cloud_store.dart';
import '../data/device_store.dart';
import '../data/errors.dart';
import '../data/ewelink_cloud.dart';
import '../data/room_store.dart';
import '../models/device_type.dart';
import '../models/json_utils.dart';
import '../models/light.dart';
import '../models/room.dart';
import 'login_tab.dart';

/// Id Sonoffa z eWeLink w hubie: `ewelink-<deviceId>` (cały moduł) albo starsze `ewelink-<deviceId>-<kanał>`.
final sonoffIdPattern = RegExp(r'^ewelink-([0-9a-zA-Z]+)(-\d)?$');

String sonoffId(String deviceId) => 'ewelink-$deviceId';

/// Najdłuższe nazwy, jakie przyjmie hub (bajty UTF-8).
const sonoffNameBytes = 24;
const channelNameBytes = 32;

/// Przycina po znakach do [bytes] bajtów UTF-8 - tak liczy hub.
String fitBytes(String text, int bytes) {
  final out = StringBuffer();
  var used = 0;
  for (final r in text.trim().runes) {
    final c = String.fromCharCode(r);
    used += utf8.encode(c).length;
    if (used > bytes) break;
    out.write(c);
  }
  return out.toString().trim();
}

/// To, czego hub potrzebuje do pobrania listy z konta. APP SECRET zostaje w przeglądarce - hub dostaje tylko podpis
/// jednego zapytania, ważny z jednorazowym kodem.
class SonoffLogin {
  const SonoffLogin._({
    required this.appId,
    required this.sign,
    required this.code,
    required this.region,
    required this.redirectUrl,
  });

  /// [ThermostatException], gdy odpowiedź eWeLink wygląda inaczej, niż powinna.
  factory SonoffLogin.signed({
    required String appId,
    required String appSecret,
    required String code,
    required String region,
    required String redirectUrl,
  }) {
    if (!const {'eu', 'us', 'as', 'cn'}.contains(region)) {
      throw const ThermostatException('eWeLink odpowiedział nieznanym regionem konta.');
    }
    // Te znaki trafiają bez zmian do podpisywanej treści.
    final plain = RegExp(r'^[\x21\x23-\x5b\x5d-\x7e]{1,256}$');
    if (!plain.hasMatch(code) || !plain.hasMatch(redirectUrl)) {
      throw const ThermostatException('Adres z logowania jest uszkodzony. Skopiuj go jeszcze raz w całości.');
    }
    // Dokładnie te bajty hub wyśle do eWeLink (API.md pkt 11).
    final body = '{"code":"$code","redirectUrl":"$redirectUrl","grantType":"authorization_code"}';
    return SonoffLogin._(
      appId: appId,
      sign: EwelinkClient.sign(appSecret, body),
      code: code,
      region: region,
      redirectUrl: redirectUrl,
    );
  }

  final String appId;
  final String sign;
  final String code;
  final String region;
  final String redirectUrl;

  @override
  String toString() => 'SonoffLogin';
}

enum LoginStage {
  sending('Wysyłam do huba…'),
  login('Hub loguje się do eWeLink…'),
  list('Hub pobiera listę Sonoffów…');

  const LoginStage(this.text);

  final String text;
}

/// Sonoff z konta eWeLink, bez klucza - ten zostaje w hubie.
class AccountSonoff {
  const AccountSonoff({
    required this.deviceId,
    this.name = '',
    this.channels = 1,
    this.channelNames = const [],
    this.hasKey = true,
    this.added = false,
    this.lan = true,
  });

  final String deviceId;
  final String name;
  final int channels;

  /// Puste = bez nazwy.
  final List<String> channelNames;

  /// false = eWeLink nie podał klucza (np. urządzenie udostępnione przez kogoś).
  final bool hasKey;
  final bool added;

  /// Hub widzi go w sieci domowej - bez tego nie da się go dodać.
  final bool lan;

  String get label => name.isEmpty ? fitBytes('Sonoff $deviceId', sonoffNameBytes) : name;

  AccountSonoff renamed(String name, List<String> channelNames) => AccountSonoff(
    deviceId: deviceId,
    name: name,
    channels: channels,
    channelNames: channelNames,
    hasKey: hasKey,
    added: added,
    lan: lan,
  );
}

/// Hub nie odpowiedział na czas - polecenie mogło się mimo to wykonać.
class HubSilentException extends ThermostatException {
  const HubSilentException(super.message);
}

/// Wynik dodania jednego urządzenia: czy jest w hubie i co jest nie tak (null = wszystko dobrze).
typedef SonoffResult = ({bool inHub, String? problem});

/// Polecenia dla huba związane z eWeLink. Błędy: [ThermostatException] z gotowym zdaniem.
abstract class SonoffHub {
  /// Zmienia się [known] albo [unavailable].
  Stream<void> get changes;

  /// Wiadomo już, co hub umie.
  bool get known;

  /// null = hub to umie (albo jeszcze nie wiadomo); inaczej zdanie, dlaczego nie.
  String? get unavailable;

  /// Hub wymienia kod, pobiera klucze i odsyła listę.
  Future<List<AccountSonoff>> login(SonoffLogin data, {void Function(LoginStage)? onStage});

  /// Szuka jeszcze raz w sieci domowej; lista i klucze z konta zostają.
  Future<List<AccountSonoff>> scan();

  /// Dodaje z ostatniej listy; już dodanym podmienia tylko klucz.
  Future<Map<String, SonoffResult>> add(List<AccountSonoff> picked);

  /// Usuwa z huba; na koncie eWeLink urządzenie zostaje.
  Future<void> remove(String id);

  /// Koniec: hub zapomina klucze pobrane z konta.
  Future<void> end();

  void dispose();
}

/// Dodany Sonoff tak, jak widać go przez chmurę.
class Sonoff {
  const Sonoff({
    required this.id,
    required this.name,
    this.channelNames = const [],
    this.on = const [],
    this.online = false,
    this.error,
    this.waiting = false,
    this.room,
  });

  final String id;
  final String name;

  /// Pusta lista = jeden kanał.
  final List<String> channelNames;

  /// Stan kanałów (jeden kanał: jedna pozycja); pusta = nieznany.
  final List<bool> on;
  final bool online;

  /// Z huba: `key` = zły klucz, `offline`…
  final String? error;

  /// Hub jeszcze nie wysłał jego stanu do chmury.
  final bool waiting;
  final Room? room;

  bool get badKey => error == 'key';
  bool get multi => channelNames.isNotEmpty;
  String? get deviceId => sonoffIdPattern.firstMatch(id)?.group(1);
}

/// APPID i APP SECRET: w pamięci karty, a w przeglądarce tylko na wyraźne życzenie.
class EwelinkAppData {
  EwelinkAppData({SharedPreferencesAsync? prefs}) : _prefs = prefs ?? SharedPreferencesAsync();

  static const keyPrefix = 'ewelink_app';
  static const _id = '${keyPrefix}_id', _secret = '${keyPrefix}_secret', _page = '${keyPrefix}_page';

  final SharedPreferencesAsync _prefs;

  String appId = '';
  String appSecret = '';

  /// Dane są zapisane w tej przeglądarce.
  bool remembered = false;

  /// Na dev.ewelink.cc jest wpisany adres tej strony, a nie 127.0.0.1.
  bool pageRedirect = false;

  bool get ready => appId.isNotEmpty && appSecret.isNotEmpty;

  Future<void> load() async {
    try {
      final id = await _prefs.getString(_id), secret = await _prefs.getString(_secret);
      pageRedirect = await _prefs.getBool(_page) ?? false;
      if (id == null || secret == null || ready) return;
      appId = id;
      appSecret = secret;
      remembered = true;
    } on Object {
      // pamięć przeglądarki niedostępna - dane wpisuje się od nowa
    }
  }

  /// false = przeglądarka nie zapisała danych (zostają w pamięci karty).
  Future<bool> set(String id, String secret, {required bool remember}) async {
    appId = id;
    appSecret = secret;
    try {
      if (remember) {
        await _prefs.setString(_id, id);
        await _prefs.setString(_secret, secret);
      } else {
        await _prefs.remove(_id);
        await _prefs.remove(_secret);
      }
      remembered = remember;
      return true;
    } on Object {
      return !remember;
    }
  }

  Future<void> setPageRedirect(bool on) async {
    pageRedirect = on;
    try {
      await _prefs.setBool(_page, on);
    } on Object {
      // tylko wygoda
    }
  }

  Future<void> forget() async {
    await set('', '', remember: false);
  }
}

class WebSonoffs extends ChangeNotifier {
  WebSonoffs({
    required this.devices,
    required this.hub,
    required this.cloud,
    required this.api,
    this.loginTab = openLoginTab,
    EwelinkAppData? app,
  }) : app = app ?? EwelinkAppData(),
       rooms = CloudRoomStore(cloud.store, cloud.homeId!) {
    unawaited(this.app.load().then((_) => _notify()));
    devices.addListener(_sync);
    _roomSub = rooms.watch().listen((r) {
      _rooms = sortRooms(r);
      _notify();
    }, onError: (_) {});
    _apiSub = api.changes.listen((_) => _notify());
    _sync();
  }

  final DeviceHub devices;
  final DeviceController<Object?, Object?> hub;
  final CloudAccess cloud;
  final SonoffHub api;

  /// Karta z logowaniem eWeLink (w podglądzie i testach - udawana).
  final LoginTab Function() loginTab;
  final EwelinkAppData app;
  final RoomStore rooms;

  List<Room> _rooms = const [];
  StreamSubscription<List<Room>>? _roomSub;
  StreamSubscription<void>? _apiSub;

  /// `state` z chmury wprost: kontroler światła gubi `online` i `error`.
  final _states = <String, Json>{};
  final _stateSubs = <String, StreamSubscription<Object?>>{};
  bool _disposed = false;

  /// Kanały, których polecenie jest w drodze: „id/numer” → chciany stan.
  final _sending = <String, bool>{};

  List<Room> get allRooms => _rooms;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool _mine(PairedDevice d) => sonoffIdPattern.hasMatch(d.id) && (d.via == null || d.via == hub.device.id);

  void _sync() {
    final ids = {for (final d in devices.devices.where(_mine)) d.id};
    for (final id in _stateSubs.keys.where((id) => !ids.contains(id)).toList()) {
      unawaited(_stateSubs.remove(id)!.cancel());
      _states.remove(id);
    }
    for (final id in ids) {
      _stateSubs[id] ??= cloud.store.watch('${cloudDevicePath(cloud.homeId!, id)}/state').listen((v) {
        final j = toJsonObject(v);
        j == null ? _states.remove(id) : _states[id] = j;
        _notify();
      }, onError: (_) {});
    }
    _notify();
  }

  List<Sonoff> get items =>
      [for (final d in devices.devices.where(_mine)) _item(d)]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  Sonoff _item(PairedDevice d) {
    final c = devices.controller(d.id), s = _states[d.id];
    final light = c is LightController ? c : null;
    final names = [for (final ch in light?.config?.channels ?? const <ChannelConfig>[]) ch.name];
    return Sonoff(
      id: d.id,
      name: light?.config?.name ?? d.name,
      channelNames: names,
      on: s == null
          ? const []
          : names.isEmpty
          ? [s['on'] == true]
          : [for (var i = 1; i <= names.length; i++) s['on$i'] == true],
      online: (light?.live ?? false) && s != null && s['online'] != false,
      error: asStringOrNull(s?['error'], 'error'),
      waiting: s == null,
      room: _rooms.where((r) => r.devices.contains(d.id)).firstOrNull,
    );
  }

  /// Co pokazuje przełącznik; w trakcie wysyłania - to, co kliknięto.
  bool shown(Sonoff s, int channel) => _sending['${s.id}/$channel'] ?? (channel <= s.on.length && s.on[channel - 1]);

  bool sending(Sonoff s, int channel) => _sending.containsKey('${s.id}/$channel');

  /// Przełącznik na ekranie - jedyne miejsce, z którego strona steruje światłem. Zwraca zdanie o błędzie albo null.
  Future<String?> setChannel(Sonoff s, int channel, bool on) async {
    final c = devices.controller(s.id), key = '${s.id}/$channel';
    if (c is! LightController || _sending.containsKey(key)) return null;
    // Polecenie czeka w chmurze 10 minut, więc do niedostępnego nie wysyłamy: zapaliłoby się samo później.
    if (!s.online || !hub.live) return '„${s.name}” jest niedostępny, nic nie wysłano.';
    _sending[key] = on;
    _notify();
    final r = await (s.multi ? c.setChannel(channel, on) : c.setOn(on));
    // Potwierdzenie przychodzi przed nowym stanem - bez chwili zwłoki przełącznik mignąłby starą pozycją.
    if (r.ok && !_stateIs(s, channel, on)) await Future<void>.delayed(const Duration(seconds: 2));
    _sending.remove(key);
    _notify();
    return r.errors.isEmpty ? null : '„${s.name}”: ${describeErrors(r.errors)}';
  }

  bool _stateIs(Sonoff s, int channel, bool on) => _states[s.id]?[s.multi ? 'on$channel' : 'on'] == on;

  /// Nazwa, nazwy kanałów i pokój. Do urządzenia nie idzie żadne polecenie - nazwy trzyma hub.
  Future<void> edit(Sonoff s, {required String name, required List<String> channelNames, required Room? room}) async {
    final values = <String, dynamic>{
      if (name != s.name) 'name': name,
      for (var i = 0; i < channelNames.length; i++)
        if (channelNames[i] != s.channelNames[i]) 'ch${i + 1}': {'name': channelNames[i]},
    };
    if (values.isNotEmpty) {
      final c = devices.controller(s.id);
      if (c == null || !hub.live) throw const ThermostatException('Hub jest offline, nazw nie zmieniono.');
      final r = await c.sendJson(values);
      if (r.errors.isNotEmpty) throw ThermostatException('Nazw nie zmieniono: ${describeErrors(r.errors)}');
      if (name != s.name) await _io(_index(s.id, name));
    }
    if (room?.id != s.room?.id) await _setRoom(s.id, room);
  }

  Future<void> _index(String id, String name) =>
      writeDeviceIndex(cloud.store, cloud.homeId!, id, DeviceType.onOff, name, via: hub.device.id);

  Future<void> _setRoom(String id, Room? room) async {
    for (final r in _rooms.where((r) => r.devices.contains(id) && r.id != room?.id).toList()) {
      await _io(
        rooms.save(
          r.copyWith(
            devices: [
              for (final d in r.devices)
                if (d != id) d,
            ],
          ),
        ),
      );
    }
    if (room != null && !room.devices.contains(id)) {
      await _io(rooms.save(room.copyWith(devices: [...room.devices, id])));
    }
  }

  static Future<void> _io(Future<void> write) async {
    try {
      await write.timeout(const Duration(seconds: 15));
    } on Object {
      throw const ThermostatException('Baza nie potwierdziła zapisu. Sprawdź internet i spróbuj jeszcze raz.');
    }
  }

  /// Dodanie do huba (już dodanym podmienia tylko klucz).
  Future<Map<String, SonoffResult>> add(List<AccountSonoff> picked) async {
    final known = {for (final d in devices.devices) d.id};
    final fresh = [
      for (final p in picked)
        if (!p.added && !known.contains(sonoffId(p.deviceId))) p,
    ];
    // Najpierw wpis w bazie: bez niego hub nie może pisać stanu i ponawia dopiero po 5 minutach.
    for (final p in fresh) {
      await _io(_index(sonoffId(p.deviceId), p.label));
    }
    Map<String, SonoffResult> result;
    try {
      result = await api.add(picked);
    } on HubSilentException {
      await devices.load(); // Hub mógł je dodać - wpisy zostają, żeby urządzenie pokazało się samo
      rethrow;
    } on Object {
      await _dropIndex(fresh);
      rethrow;
    }
    await _dropIndex([
      for (final p in fresh)
        if (result[p.deviceId]?.inHub != true) p,
    ]);
    await devices.load();
    return result;
  }

  Future<void> _dropIndex(Iterable<AccountSonoff> list) async {
    for (final p in list) {
      try {
        await cloud.store.write('homes/${cloud.homeId}/deviceIndex/${sonoffId(p.deviceId)}', null);
      } on Object {
        // zostaje pusta pozycja na liście - da się ją usunąć
      }
    }
  }

  /// Automatyki i sceny, w których jest to urządzenie.
  Future<List<String>> usedBy(String id) async {
    final names = <String>{};
    for (final kind in const ['automations', 'scenes']) {
      final all = toJsonObject(await cloud.store.read('homes/${cloud.homeId}/$kind')) ?? const {};
      for (final e in all.entries) {
        if (e.value is Map && jsonEncode(e.value).contains('"$id"')) names.add('${(e.value as Map)['name'] ?? e.key}');
      }
    }
    return names.toList()..sort();
  }

  Future<void> remove(Sonoff s) async {
    await api.remove(s.id);
    final home = 'homes/${cloud.homeId}';
    await _setRoom(s.id, null);
    await _io(cloud.store.write('$home/deviceIndex/${s.id}', null));
    await _io(cloud.store.write('$home/devices/${s.id}', null));
    await devices.load();
  }

  @override
  void dispose() {
    _disposed = true;
    devices.removeListener(_sync);
    unawaited(_roomSub?.cancel());
    unawaited(_apiSub?.cancel());
    for (final s in _stateSubs.values) {
      unawaited(s.cancel());
    }
    api.dispose();
    super.dispose();
  }
}
