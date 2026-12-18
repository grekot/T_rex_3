part of 'fake_thermostat_server.dart';

/// Zegar-termometr (type `clock`, kontrakt pkt 10.2, `nodes/deskclock`): pokój, pogoda, ekrany, noc, strony
/// z widżetami. Węzeł klasy B - bez własnej chmury (`cloudCapable = false`), parowanie kodem z ekranu.
class FakeClock extends FakeDevice {
  FakeClock({
    super.id = 'zegar-ab12cd',
    String name = 'Biurko',
    super.fw = '0.1.0-fake',
    super.token,
    super.statePeriod,
    super.clock,
    super.log,
    super.random,
    this.lux = false,
    this.warmup = false,
    bool withNews = true,
    bool withRadio = true,
    bool withThemePacks = true,
    bool withBubbles = true,
    bool withAlarms = true,
    bool withPhotos = true,
    bool withBalance = false,
    bool withNightColor = false,
  }) : _name = name,
       display = {'brightness': 80, 'auto': true, 'rotation': 0, if (withBalance) 'balance': 0},
       night = {
         'mode': 'schedule',
         'window': '23:00-06:30',
         'darkLux': 5,
         'brightness': 3,
         'screen': 'clock',
         if (withNightColor) 'color': 'amber',
       },
       photoCfg = withPhotos ? {'caption': true, 'showS': 0, 'changeMin': 15} : null,
       alarms = withAlarms
           ? [
               {
                 'on': false,
                 'time': '06:30',
                 'days': [1, 2, 3, 4, 5],
                 'source': 'tone',
                 'station': '',
                 'vol': 50,
                 'rampS': 30,
                 'snoozeMin': 9,
               },
               {
                 'on': false,
                 'time': '08:00',
                 'days': [6, 7],
                 'source': 'tone',
                 'station': '',
                 'vol': 60,
                 'rampS': 30,
                 'snoozeMin': 9,
               },
             ]
           : null,
       bubbles = withBubbles ? {'vol': 30, 'maxPerDay': 30} : null,
       fun = withBubbles
           ? {
               'enabled': true,
               'perDay': 3,
               'window': '09:00-20:00',
               'days': [1, 2, 3, 4, 5, 6, 7],
               'categories': <dynamic>[],
               'ttlS': 60,
               'sound': 'pop',
             }
           : null,
       contentPacks = withBubbles
           ? [
               {
                 'id': 'wbudowane',
                 'version': '1.0.0',
                 'name': 'Wbudowane',
                 'size': 0,
                 'categories': [
                   {'id': 'swieta', 'name': 'Święta dnia', 'count': 120},
                   {'id': 'zagadki', 'name': 'Zagadki', 'count': 40},
                   {'id': 'cytaty', 'name': 'Cytaty', 'count': 60},
                 ],
               },
             ]
           : null,
       news = withNews
           ? {
               'feeds': <dynamic>[],
               'keywords': ['pilne', 'alarm', 'ostrzeżenie', 'ewakuacja'],
               'refreshMin': 10,
               'jumpS': 60,
               'bannerMin': 10,
             }
           : null,
       radio = withRadio
           ? {
               'stations': <dynamic>[],
               'muteOffMin': 10,
               'maxW': 0.8,
               'resume': false,
               'showS': 10,
               'eq': 'music',
               'stereo': false,
               // fw 0.11.0: korektor, AAC i HLS
               'tone': {'preset': 'flat', 'hp': false, 'bass': 0, 'warm': 0, 'presence': 0, 'treble': 0},
             }
           : null,
       themePacks = withThemePacks ? [] : null {
    cloudCapable = false;
    wifiApSupported = true; // zegar fw 0.7.0: punkt sieci mesh (pkt 9.6)
  }

  /// Zdjęcia (Config `photos`, `GET/PUT/DELETE /api/photos`); null = zegar sprzed zdjęć (bez pola i ekranu `photo`).
  Map<String, dynamic>? photoCfg;

  /// Zapisane zdjęcia: id → `{id, size, taken, memory, caption, seen?}` (jak `GET /api/photos`), treść w [photoBytes].
  final photos = <String, Map<String, dynamic>>{};

  /// Polecenia Set `photo` (przeglądanie), po kolei.
  final photoCommands = <String>[];
  final photoBytes = <String, List<int>>{};
  int photoW = 320, photoH = 240, photoMax = 20, photoMaxBytes = 98304;

  /// Tyle następnych PUT / DELETE dostanie `503 busy` (zapis w tle jeszcze trwa).
  int photoBusy = 0;

  /// Naprawdę mieści tyle (mniej niż zgłoszone `max` - np. większe pliki): potem `507 full`.
  int? photoFullAt;

  /// Żądania zdjęć: `GET`, `PUT <id>`, `DELETE <id>`, `PUT <id> busy` … (testy).
  final photoLog = <String>[];

  /// Surowe zapytania PUT (sprawdzenie kodowania podpisu).
  final photoQueries = <String>[];

  /// Budziki (`alarms`, fw 0.8.0); null = zegar sprzed budzika. Stan: dzwoni [alarmRinging] (id), drzemka do
  /// [snoozeUntil] (unix), [snoozes], wyłącznik czasowy radia [sleepUntil] (unix, 0 = brak).
  List<Map<String, dynamic>>? alarms;
  int? alarmRinging;
  int snoozeUntil = 0, snoozes = 0, sleepUntil = 0;
  bool alarmNoTime = false;

  /// Budzik [id] zaczyna dzwonić (testy).
  void ring(int id) {
    alarmRinging = id;
    snoozeUntil = 0;
    _broadcastState();
  }

  int get _now => _clock().millisecondsSinceEpoch ~/ 1000;

  /// Następny budzik (uproszczony: najbliższa godzina włączonego budzika, bez dni) jak State `alarm.next`.
  Map<String, dynamic>? get _alarmNext {
    if (alarmNoTime) return null;
    final now = _clock();
    if (alarmRinging != null) return {'id': alarmRinging, 'at': _now, 'local': ''};
    if (snoozeUntil > 0) return {'id': 0, 'at': snoozeUntil, 'local': ''};
    Map<String, dynamic>? best;
    for (final (i, a) in (alarms ?? const <Map<String, dynamic>>[]).indexed) {
      if (a['on'] != true) continue;
      final p = '${a['time']}'.split(':');
      var t = DateTime(now.year, now.month, now.day, int.parse(p[0]), int.parse(p[1]));
      if (!t.isAfter(now)) t = t.add(const Duration(days: 1));
      final at = t.millisecondsSinceEpoch ~/ 1000;
      if (best == null || at < (best['at'] as int)) best = {'id': i, 'at': at, 'local': '${a['time']}'};
    }
    return best;
  }

  /// Błędy `alarms` jak AlarmsConfig::apply (Alarm.cpp).
  Map<String, String> _alarmErrors(Object? v) {
    if (v is! List || v.length > 2) return {'alarms': 'value'};
    final e = <String, String>{};
    for (final (i, x) in v.indexed) {
      if (x == null) continue;
      final k = 'alarms.$i';
      if (x is! Map) {
        e[k] = 'value';
        continue;
      }
      if (x.containsKey('on') && x['on'] is! bool) e['$k.on'] = 'value';
      if (x.containsKey('time') && !RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch('${x['time']}')) {
        e['$k.time'] = 'value';
      }
      if (x.containsKey('days') &&
          (x['days'] is! List || (x['days'] as List).any((d) => d is! int || d < 1 || d > 7))) {
        e['$k.days'] = 'value';
      }
      if (x.containsKey('source') && !const ['tone', 'radio'].contains(x['source'])) e['$k.source'] = 'value';
      if (x.containsKey('station') && x['station'] is! String) e['$k.station'] = 'value';
      if (x.containsKey('vol') && !(x['vol'] is int && _num(x['vol'], 5, 100))) e['$k.vol'] = 'range';
      if (x.containsKey('rampS') && !(x['rampS'] is int && _num(x['rampS'], 0, 120))) e['$k.rampS'] = 'range';
      if (x.containsKey('snoozeMin') && !(x['snoozeMin'] is int && _num(x['snoozeMin'], 1, 30))) {
        e['$k.snoozeMin'] = 'range';
      }
    }
    return e;
  }

  /// Set budzika i wyłącznika czasowego (pkt 10.2 „Menu i budzik”).
  void _applyAlarms(Map<String, dynamic> v, Map<String, String> errors) {
    if (v.containsKey('alarms')) {
      if (alarms == null) {
        errors['alarms'] = 'unknown';
      } else {
        final e = _alarmErrors(v['alarms']);
        if (e.isNotEmpty) {
          errors.addAll(e);
        } else {
          for (final (i, x) in (v['alarms'] as List).indexed) {
            if (x is Map) alarms![i] = {...alarms![i], ...x.cast<String, dynamic>()};
          }
        }
      }
    }
    if (v['alarmSnooze'] == true) {
      if (alarmRinging == null) {
        errors['alarmSnooze'] = 'state';
      } else {
        final m = (alarms![alarmRinging!]['snoozeMin'] as num).toInt();
        alarmRinging = null;
        snoozes++;
        snoozeUntil = _now + m * 60;
      }
    }
    if (v['alarmStop'] == true) {
      if (alarmRinging == null && snoozeUntil == 0) {
        errors['alarmStop'] = 'state';
      } else {
        alarmRinging = null;
        snoozeUntil = 0;
        snoozes = 0;
      }
    }
    if (v.containsKey('sleepTimer')) {
      final m = v['sleepTimer'];
      if (!(m is int && _num(m, 0, 180))) {
        errors['sleepTimer'] = 'range';
      } else if (m > 0 && !radioOn) {
        errors['sleepTimer'] = 'state';
      } else {
        sleepUntil = m == 0 ? 0 : _now + m * 60;
      }
    }
    if (v['radioOn'] == false) sleepUntil = 0;
  }

  /// Radio (`radio`); null = zegar bez radia. Stan: [radioOn], [radioMute], [radioVol], [radioStation].
  Map<String, dynamic>? radio;
  bool radioOn = false, radioMute = false;
  int radioVol = 40;
  String? radioStation;

  /// Zainstalowane paczki motywów (State `themePacks`); null = zegar bez paczek.
  List<Map<String, dynamic>>? themePacks;
  int themeFree = 5800000;
  Map<String, dynamic>? themeInstall;

  /// Pliki paczek pod adresem (`themePack.install.url`) - opis paczki jak w State `themePacks`.
  final packFiles = <String, Map<String, dynamic>>{};

  List<dynamic> get _stations => radio?['stations'] as List? ?? const [];

  String _name;

  /// Czujnik światła BH1750 (pole `lux`, tryb nocny `lux|both`).
  final bool lux;
  bool warmup;
  bool sensorFault = false;
  double temp = 21.4, hum = 46, press = 1016;
  String screen = 'main';

  /// Przyciski lewy, środkowy, prawy (`in1`-`in3`).
  final buttons = [false, false, false];

  Map<String, dynamic> screens = {
    'list': ['main', 'hours', 'days', 'chart'],
    'intervalS': 15,
    'mainFactor': 2,
    'transition': 'cards',
    'holdS': 0,
    'manual': <String>[], // od 2026-12-03: ekrany tylko przyciskami, poza pokazem
  };

  /// `balance` (-30..30 %, >0 prawy ekran jaśniejszy) tylko w zegarze z dwoma ekranami (salonduo, `withBalance`).
  Map<String, dynamic> display;

  /// `color` (kolor ekranu nocnego, [clockNightColors]) tylko w zegarze, który go rysuje (Aura Solo i Duet,
  /// `withNightColor`).
  Map<String, dynamic> night;
  Map<String, dynamic> clockCfg = {'seconds': false, 'dateFormat': 'long'};

  /// Poranne podsumowanie (`morning`, hub 0.3.44+): `mode` off|alarm|time|both, `at` HH:MM, `min` 1-60.
  Map<String, dynamic> morning = {'mode': 'off', 'at': '07:00', 'min': 10};
  Map<String, dynamic> units = {'temp': 'C', 'press': 'hPa', 'wind': 'kmh'};

  /// Motyw (`theme`); null = poza Config. Zegar salonowy od 2026-12-04: z `list` (tylko odczyt), bez `animations`.
  Map<String, dynamic>? theme;
  Map<String, dynamic> weather = {'lat': 49.894, 'lon': 20.609, 'place': 'Kraków'};
  Map<String, dynamic> sensor = {'tempOffset': 0.0, 'humOffset': 0, 'comp': true};
  List<dynamic> pages = [];

  /// Czujnik na zewnątrz (`outdoor`): null = temperatura z Open-Meteo.
  Map<String, dynamic>? outdoor;

  /// Wiadomości (`news`); null = zegar sprzed tej funkcji (bez pola i ekranu `news`).
  Map<String, dynamic>? news;
  int newsUnread = 0;
  int wantsVer = 1;
  int identifies = 0;

  /// Odczyty od huba (`ext`): para `device/point` → `v`.
  final ext = <String, Object?>{};

  @override
  String get typeWire => 'clock';

  @override
  String get deviceName => _name;

  @override
  Map<String, Object?> get extraInfo => {'fwId': 'deskclock-n16r8'};

  String get _comfort => hum < 35
      ? 'sucho'
      : hum > 60
      ? 'wilgotno'
      : temp < 19
      ? 'chłodno'
      : temp > 25
      ? 'ciepło'
      : 'komfort';

  /// Temperatura z czujnika na zewnątrz (odczyt `ext`), null = pogoda.
  num? get _outSensor {
    final o = outdoor;
    final v = o == null ? null : ext['${o['device']}/${o['temp']}'];
    return v is num ? v : null;
  }

  @override
  Map<String, dynamic> stateJson() => {
    'id': id,
    'ts': _clock().millisecondsSinceEpoch ~/ 1000,
    'temp': warmup || sensorFault ? null : temp,
    'hum': sensorFault ? null : hum,
    'press': press,
    if (lux) 'lux': 120.0,
    'sensorFault': sensorFault,
    'warmup': warmup,
    'outTemp': _outSensor ?? 9.1,
    'outdoor': _outSensor == null
        ? {'temp': 9.1, 'src': 'weather', 'icon': 2, 'day': true, 'age': 600}
        : {'temp': _outSensor, 'src': 'sensor', 'hum': ext['${outdoor!['device']}/${outdoor!['hum']}'], 'age': 0},
    'night': false,
    'brightness': display['brightness'],
    'screen': screen,
    'comfort': _comfort,
    for (final (i, b) in buttons.indexed) 'in${i + 1}': b,
    'tempRaw': temp + 1.8,
    'humRaw': hum - 4,
    'chipTemp': 41.0,
    'wantsVer': wantsVer,
    'uptime': 3600,
    if (news != null) 'newsUnread': newsUnread,
    if ((news?['feeds'] as List?)?.isNotEmpty ?? false)
      'news': {'items': 8 * (news!['feeds'] as List).length, 'age': 120, 'errors': <dynamic>[], 'alert': null},
    if (_stations.isNotEmpty) ...{
      'radioOn': radioOn,
      'radioMute': radioMute,
      'radioVol': radioVol,
      'radioStation': radioStation,
      'radio': {
        'state': radioOn ? 'playing' : 'off',
        'title': null,
        'codec': radioOn ? 'MP3' : null,
        'kbps': radioOn ? 128 : null,
        'error': null,
        'buffer': radioOn ? 80 : 0,
        'logo': _logoOf(radioStation) == null ? 'none' : 'ok',
      },
    },
    if (themePacks != null) ...{'themePacks': themePacks, 'themeFree': themeFree},
    if (alarms != null) ...{
      'alarmRinging': alarmRinging != null,
      'sleepUntil': sleepUntil,
      'alarm': {
        'next': _alarmNext,
        'ringing': alarmRinging,
        'snoozeUntil': snoozeUntil,
        'snoozes': snoozes,
        'source': alarmRinging != null || snoozeUntil > 0 ? 'tone' : null,
        'noTime': alarmNoTime,
        'missed': 0,
        'warn': null,
      },
    },
    if (themeInstall != null) 'themeInstall': themeInstall,
    if (photoCfg != null) 'photos': photos.length,
    if (bubbles != null) ...{
      'meeting': meetingUntil != null,
      'meetingUntil': meetingUntil == 0 ? null : meetingUntil,
      'bubbleReply': bubbleReply,
      'bubble': bubbleShown.isEmpty ? null : {'id': bubbleShown.last['id'] ?? 'msg', 'source': 'set', 'since': 0},
      'bubbleQueue': 0,
      'fun': {'today': 1, 'next': null},
      'contentPacks': contentPacks,
    },
  };

  @override
  Map<String, dynamic> configJson() => {
    'name': _name,
    'screens': screens,
    'display': display,
    'night': night,
    'clock': clockCfg,
    'morning': morning,
    'units': units,
    if (theme != null) 'theme': theme,
    'weather': weather,
    'sensor': sensor,
    'pages': pages,
    'outdoor': outdoor,
    if (news != null) 'news': news,
    if (radio != null) 'radio': radio,
    if (bubbles != null) ...{'bubbles': bubbles, 'fun': fun},
    if (alarms != null) 'alarms': alarms,
    if (photoCfg != null) 'photos': photoCfg,
  };

  /// Dymki (`bubbles`, `fun`); null = zegar sprzed dymków.
  Map<String, dynamic>? bubbles, fun;
  List<Map<String, dynamic>>? contentPacks;

  /// Przyjęte dymki (ostatni na wierzchu), odpowiedź z dymka (`bubbleReply`), koniec spotkania (0 = do wyłączenia).
  final bubbleShown = <Map<String, dynamic>>[];
  String? bubbleReply;
  int? meetingUntil;

  /// Set dymków, spotkania i ciekawostek (pkt 10.2 „Dymki i ciekawostki”).
  void _applyBubbles(Map<String, dynamic> v, Map<String, String> errors) {
    int bytes(Object? s) => s is String ? utf8.encode(s).length : -1;
    if (v['bubble'] case final Object b) {
      if (bubbles == null) {
        errors['bubble'] = 'unknown';
      } else if (b is! Map) {
        errors['bubble'] = 'value';
      } else {
        final e = {
          if (bytes(b['text']) < 1 || bytes(b['text']) > 200) 'bubble.text': 'length',
          if (b.containsKey('title') && bytes(b['title']) > 32) 'bubble.title': 'length',
          if (b.containsKey('reply') && (bytes(b['reply']) < 1 || bytes(b['reply']) > 24)) 'bubble.reply': 'length',
          if (b.containsKey('sound') && !const {'chime', 'pop', 'gong', 'alarm', 'none'}.contains(b['sound']))
            'bubble.sound': 'value',
          if (b.containsKey('ttlS') && !_num(b['ttlS'], 5, 3600)) 'bubble.ttlS': 'range',
          if (b.containsKey('waitMin') && !_num(b['waitMin'], 0, 720)) 'bubble.waitMin': 'range',
          if (b.containsKey('prio') && !const {'normal', 'high'}.contains(b['prio'])) 'bubble.prio': 'value',
          if (b.containsKey('id') && (!RegExp(r'^[a-z0-9-]{1,24}$').hasMatch('${b['id']}') || b['id'] == 'fun'))
            'bubble.id': 'value',
        };
        final normal = bubbleShown.where((x) => x['prio'] != 'high').length;
        if (e.isNotEmpty) {
          errors.addAll(e);
        } else if (b['prio'] != 'high' && normal >= ((bubbles!['maxPerDay'] as num?) ?? 30)) {
          errors['bubble'] = 'limit';
        } else {
          bubbleShown.add(b.cast<String, dynamic>());
        }
      }
    }
    if (v['bubbleCancel'] is String) {
      bubbleShown.removeWhere((x) => v['bubbleCancel'] == '*' || x['id'] == v['bubbleCancel']);
    }
    if (v.containsKey('meeting')) {
      final m = v['meeting'];
      if (bubbles == null) {
        errors['meeting'] = 'unknown';
      } else if (m == true) {
        meetingUntil = 0;
      } else if (m == false) {
        meetingUntil = null;
      } else if (_num(m, 1, 720)) {
        meetingUntil = _clock().millisecondsSinceEpoch ~/ 1000 + (m as num).toInt() * 60;
      } else {
        errors['meeting'] = 'range';
      }
    }
    if (v['bubbles'] case final Map b) {
      if (b.containsKey('vol') && !_num(b['vol'], 0, 100)) {
        errors['bubbles.vol'] = 'range';
      } else if (b.containsKey('maxPerDay') && !_num(b['maxPerDay'], 1, 200)) {
        errors['bubbles.maxPerDay'] = 'range';
      } else if (bubbles != null) {
        bubbles = {...bubbles!, ...b.cast<String, dynamic>()};
      }
    }
    if (v['fun'] case final Map f) {
      final w = RegExp(r'^(\d\d):(\d\d)-(\d\d):(\d\d)$').firstMatch('${f['window'] ?? '09:00-20:00'}');
      final e = {
        if (f.containsKey('perDay') && !_num(f['perDay'], 1, 12)) 'fun.perDay': 'range',
        if (w == null || '${w[1]}${w[2]}'.compareTo('${w[3]}${w[4]}') >= 0) 'fun.window': 'format',
        if (f.containsKey('days') && (f['days'] is! List || (f['days'] as List).any((d) => !_num(d, 1, 7))))
          'fun.days': 'value',
        if (f.containsKey('ttlS') && !_num(f['ttlS'], 10, 600)) 'fun.ttlS': 'range',
        if (f.containsKey('sound') && !const {'chime', 'pop', 'gong', 'alarm', 'none'}.contains(f['sound']))
          'fun.sound': 'value',
      };
      if (e.isNotEmpty) {
        errors.addAll(e);
      } else if (fun != null) {
        fun = {...fun!, ...f.cast<String, dynamic>()};
      }
    }
    if (v['contentPack'] case final Map p) {
      if (contentPacks == null) {
        errors['contentPack'] = 'unknown';
      } else if (p['remove'] is String && p['remove'] != 'wbudowane') {
        contentPacks!.removeWhere((x) => x['id'] == p['remove']);
      } else if (p['install'] case final Map i when packFiles.containsKey('${i['url']}')) {
        final f = packFiles['${i['url']}']!;
        contentPacks!
          ..removeWhere((x) => x['id'] == f['id'])
          ..add(f);
      } else {
        errors['contentPack'] = 'format';
      }
    }
  }

  /// Środkowy przycisk przy dymku z odpowiedzią: State `bubbleReply` = id (atrapa nie wraca sama do null).
  void replyToBubble() {
    final b = bubbleShown.lastWhere((x) => x['reply'] != null, orElse: () => const {});
    bubbleReply = b.isEmpty ? null : '${b['id'] ?? 'msg'}';
    _broadcastState();
  }

  /// Logo stacji (`stations[].logo`), null = bez logo.
  String? _logoOf(String? station) {
    for (final s in _stations) {
      if (s is Map && s['name'] == station && s['logo'] is String && (s['logo'] as String).isNotEmpty) {
        return s['logo'] as String;
      }
    }
    return null;
  }

  static const _tonePresets = ['flat', 'soft', 'warm', 'small', 'voice', 'custom'];

  /// Błędy `radio` jak w kontrakcie (stacja: nazwa 1-24 B, `url` i opcjonalne `logo` http(s) ≤ 256 B bez spacji,
  /// `showS` 0-120).
  Map<String, String> _radioErrors(Map r) {
    final st = r['stations'];
    bool urlOk(Object? u) => u is String && RegExp(r'^https?://\S+$').hasMatch(u) && utf8.encode(u).length <= 256;
    bool stationOk(Object? s) =>
        s is Map &&
        s['name'] is String &&
        (s['name'] as String).isNotEmpty &&
        utf8.encode(s['name'] as String).length <= 24 &&
        urlOk(s['url']) &&
        (s['logo'] == null || s['logo'] == '' || urlOk(s['logo'])) &&
        (s['tone'] == null || s['tone'] == '' || _tonePresets.contains(s['tone']));
    final tone = r['tone'];
    return {
      if (r.containsKey('stations'))
        if (st is! List || !st.every(stationOk))
          'radio.stations': 'value'
        else if (st.length > 12)
          'radio.stations': 'too_many',
      if (r.containsKey('muteOffMin') && !(r['muteOffMin'] == 0 || _num(r['muteOffMin'], 1, 120)))
        'radio.muteOffMin': 'range',
      if (r.containsKey('maxW') && !_num(r['maxW'], 0.1, 1.5)) 'radio.maxW': 'range',
      if (r.containsKey('resume') && r['resume'] is! bool) 'radio.resume': 'value',
      if (r.containsKey('showS') && !(r['showS'] is int && _num(r['showS'], 0, 120))) 'radio.showS': 'range',
      if (r.containsKey('eq') && !const ['off', 'voice', 'music'].contains(r['eq'])) 'radio.eq': 'value',
      if (r.containsKey('tone') && tone is! Map) 'radio.tone': 'value',
      if (tone is Map) ...{
        if (tone.containsKey('preset') && !_tonePresets.contains(tone['preset'])) 'radio.tone.preset': 'value',
        if (tone.containsKey('hp') && tone['hp'] is! bool) 'radio.tone.hp': 'value',
        for (final k in const ['bass', 'warm', 'presence', 'treble'])
          if (tone.containsKey(k) && !_num(tone[k], -12, 6)) 'radio.tone.$k': 'range',
      },
    };
  }

  /// Set radia i paczek motywów (pkt 10.2 „Radio”, „Paczki motywów”).
  void _applyRadioAndPacks(Map<String, dynamic> v, Map<String, String> errors) {
    if (v.containsKey('radio')) {
      final r = v['radio'];
      if (radio == null) {
        errors['radio'] = 'unknown';
      } else if (r is! Map) {
        errors['radio'] = 'value';
      } else {
        final e = _radioErrors(r);
        if (e.isEmpty) {
          radio = {...radio!, ...r.cast<String, dynamic>()};
          final names = [for (final s in _stations) (s as Map)['name']];
          if (radioStation != null && !names.contains(radioStation)) {
            radioOn = false;
            radioStation = null;
          }
        } else {
          errors.addAll(e);
        }
      }
    }
    final names = [for (final s in _stations) (s as Map)['name'] as String];
    if (v['radioOn'] case final bool on) {
      if (on && names.isEmpty) {
        errors['radioOn'] = 'no_stations';
      } else {
        radioOn = on;
        if (on) radioStation ??= names.first;
      }
    }
    if (v['radioStation'] case final Object s) {
      final i = names.indexOf('$radioStation');
      final next = switch (s) {
        'next' when names.isNotEmpty => names[(i + 1) % names.length],
        'prev' when names.isNotEmpty => names[(i - 1 + names.length) % names.length],
        final String n when names.contains(n) => n,
        _ => null,
      };
      if (next == null) {
        errors['radioStation'] = 'value';
      } else {
        radioStation = next;
        radioOn = true;
      }
    }
    if (v.containsKey('radioVol')) {
      if (_num(v['radioVol'], 0, 100)) {
        radioVol = (v['radioVol'] as num).round();
      } else {
        errors['radioVol'] = 'range';
      }
    }
    if (v['radioMute'] case final bool m) {
      if (radioOn) radioMute = m;
    }
    if (v['themePack'] case final Object p) {
      if (themePacks == null) {
        errors['themePack'] = 'unknown';
      } else if (p is Map && p['install'] is Map) {
        final url = '${(p['install'] as Map)['url']}';
        final file = packFiles[url];
        if (!url.startsWith('https://')) {
          errors['themePack'] = 'host';
        } else if (themeInstall?['state'] == 'download' || themeInstall?['state'] == 'verify') {
          errors['themePack'] = 'busy';
        } else if (file == null) {
          themeInstall = {'id': null, 'state': 'error', 'error': 'http'};
        } else if ((file['size'] as num? ?? 0) > themeFree) {
          errors['themePack'] = 'space';
        } else {
          themePacks!.removeWhere((x) => x['id'] == file['id']);
          themePacks!.add(file);
          themeInstall = {'id': file['id'], 'state': 'done', 'error': null};
        }
      } else if (p is Map && p['remove'] is String) {
        themePacks!.removeWhere((x) => x['id'] == p['remove']);
      } else {
        errors['themePack'] = 'format';
      }
    }
  }

  static const _builtInOld = {'main', 'hours', 'days', 'chart', 'calendar', 'air'};

  Set<String> get _builtIn => {..._builtInOld, if (news != null) 'news', if (photoCfg != null) 'photo'};

  /// `photos` jak Config zegara: `caption` true/false, `showS` 0 albo 5-300, `changeMin` 0-1440.
  void _applyPhotos(Map<String, dynamic> v, Map<String, String> errors) {
    final p = v['photos'];
    if (p == null || photoCfg == null) return;
    if (p is! Map) {
      errors['photos'] = 'value';
    } else if (p.containsKey('caption') && p['caption'] is! bool) {
      errors['photos.caption'] = 'value';
    } else if (p.containsKey('showS') && !(p['showS'] == 0 || _num(p['showS'], 5, 300))) {
      errors['photos.showS'] = 'range';
    } else if (p.containsKey('changeMin') && !(p['changeMin'] is int && _num(p['changeMin'], 0, 1440))) {
      errors['photos.changeMin'] = 'range';
    } else {
      photoCfg = {...photoCfg!, ...p.cast<String, dynamic>()};
    }
  }

  /// Wymiary z nagłówka SOF0 (JPEG baseline); null = nie JPEG albo inny SOF (np. progresywny FFC2).
  static (int, int)? _jpegSize(List<int> b) {
    if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
    var i = 2;
    while (i + 9 < b.length) {
      if (b[i] != 0xFF) return null;
      final m = b[i + 1], len = (b[i + 2] << 8) | b[i + 3];
      if (m == 0xC0) return ((b[i + 7] << 8) | b[i + 8], (b[i + 5] << 8) | b[i + 6]);
      if (m >= 0xC1 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) return null;
      i += 2 + len;
    }
    return null;
  }

  @override
  void _extraRoutes(Router r) {
    if (photoCfg == null) return;
    r
      ..get(
        '/api/photos',
        _auth((req) {
          photoLog.add('GET');
          return _json({
            'ok': true,
            'w': photoW,
            'h': photoH,
            'max': photoMax,
            'maxBytes': photoMaxBytes,
            'busy': photoBusy > 0,
            'photos': photos.values.toList(),
          });
        }, 'control'),
      )
      ..put(
        '/api/photos/<id>',
        _auth((Request req) async {
          final id = req.params['id']!;
          final body = await req.read().expand((x) => x).toList();
          if (photoBusy > 0) {
            photoBusy--;
            photoLog.add('PUT $id busy');
            return _json({'ok': false, 'error': 'busy'}, status: 503);
          }
          photoLog.add('PUT $id');
          photoQueries.add(req.url.query);
          final size = _jpegSize(body);
          if (!RegExp(r'^[A-Za-z0-9_-]{1,40}$').hasMatch(id) ||
              req.headers['content-type'] != 'image/jpeg' ||
              size == null ||
              size != (photoW, photoH)) {
            return _json({'ok': false, 'error': 'invalid'}, status: 400);
          }
          if (body.length > photoMaxBytes) return _json({'ok': false, 'error': 'too_large'}, status: 413);
          if (!photos.containsKey(id) && photos.length >= (photoFullAt ?? photoMax)) {
            return _json({'ok': false, 'error': 'full'}, status: 507);
          }
          final q = req.url.queryParameters;
          photos[id] = {
            'id': id,
            'size': body.length,
            'taken': int.tryParse(q['taken'] ?? '') ?? 0,
            'memory': q['memory'] == '1',
            'caption': q['caption'] ?? '',
          };
          photoBytes[id] = body;
          _broadcastState();
          return _json({'ok': true});
        }, 'control'),
      )
      ..delete(
        '/api/photos/<id>',
        _auth((Request req) {
          final id = req.params['id']!;
          if (photoBusy > 0) {
            photoBusy--;
            photoLog.add('DELETE $id busy');
            return _json({'ok': false, 'error': 'busy'}, status: 503);
          }
          photoLog.add('DELETE $id');
          photos.remove(id);
          photoBytes.remove(id);
          _broadcastState();
          return _json({'ok': true});
        }, 'control'),
      );
  }

  /// Błędy `news` jak `applyNews` w DeskConfig.cpp (kanał: nazwa 1-24 B, `url` http(s) albo `imgw` 4 cyfry).
  Map<String, String> _newsErrors(Map n) {
    int bytes(Object? s) => s is String ? utf8.encode(s).length : -1;
    bool feedOk(Object? f) {
      if (f is! Map || bytes(f['name']) < 1 || bytes(f['name']) > 24) return false;
      final url = f['url'], imgw = f['imgw'];
      if ((url == null) == (imgw == null)) return false;
      if (imgw != null) return imgw is String && RegExp(r'^\d{4}$').hasMatch(imgw);
      return url is String &&
          RegExp(r'^https?://\S+$').hasMatch(url) &&
          url.length > 10 &&
          utf8.encode(url).length <= 256;
    }

    final feeds = n['feeds'], words = n['keywords'];
    return {
      if (n.containsKey('feeds'))
        if (feeds is! List || !feeds.every(feedOk))
          'news.feeds': 'value'
        else if (feeds.length > 6)
          'news.feeds': 'too_many',
      if (n.containsKey('keywords'))
        if (words is! List || !words.every((w) => bytes(w) >= 2 && bytes(w) <= 32))
          'news.keywords': 'value'
        else if (words.length > 16)
          'news.keywords': 'too_many',
      if (n.containsKey('refreshMin') && !_num(n['refreshMin'], 5, 120)) 'news.refreshMin': 'range',
      if (n.containsKey('jumpS') && !(n['jumpS'] == 0 || _num(n['jumpS'], 10, 600))) 'news.jumpS': 'range',
      if (n.containsKey('bannerMin') && !_num(n['bannerMin'], 1, 60)) 'news.bannerMin': 'range',
    };
  }

  static const _views = {'value', 'status', 'values', 'level', 'gauge', 'chart', 'thermostat', 'group', 'room', 'hub'};
  static const _commands = {'next', 'prev', 'home', 'wake', 'info'};

  bool _num(Object? v, num min, num max) => v is num && v >= min && v <= max;

  /// Pary z `pages` jak `Wants.cpp` (bez powtórzeń).
  static Set<String> pairsOf(List<dynamic> pages) => {
    for (final p in pages)
      if (p is Map)
        for (final w in (p['widgets'] as List? ?? const []))
          if (w is Map) ...[
            if (w['device'] is String && w['point'] is String) '${w['device']}/${w['point']}',
            if (w['device'] is String)
              for (final k in (w['points'] as List? ?? const [])) '${w['device']}/$k',
            for (final key in ['items', 'series', 'members'])
              for (final i in (w[key] as List? ?? const []))
                if (i is Map) '${i['device']}/${i['point']}',
          ],
  };

  Map<String, String> _pagesErrors(Object? v) {
    if (v is! List) return {'pages': 'type'};
    if (utf8.encode(jsonEncode(v)).length > 6144) return {'pages': 'length'};
    if (v.length > 4 || pairsOf(v).length > 24) return {'pages': 'too_many'};
    final errors = <String, String>{};
    for (final p in v) {
      if (p is! Map || p['id'] is! String) return {'pages': 'value'};
      final widgets = p['widgets'] as List? ?? const [];
      if (widgets.length > 10) return {'pages': 'too_many'};
      for (final w in widgets) {
        final key = 'pages.${p['id']}.${w is Map ? w['id'] : '?'}';
        if (w is! Map || !_views.contains(w['view'])) {
          errors[key] = 'view';
          continue;
        }
        final x = (w['x'] as num?) ?? 0, y = (w['y'] as num?) ?? 0;
        final ww = (w['w'] as num?) ?? 1, hh = (w['h'] as num?) ?? 1;
        if (x < 0 || y < 0 || ww < 1 || hh < 1 || x + ww > 4 || y + hh > 3) errors[key] = 'value';
      }
    }
    return errors;
  }

  @override
  Map<String, String> applySet(Map<String, dynamic> v) {
    final errors = <String, String>{};
    _applyAlarms(v, errors);
    if (v['name'] case final String n) _name = n;
    if (v.containsKey('pages')) {
      final e = _pagesErrors(v['pages']);
      if (e.isEmpty) {
        final before = pairsOf(pages);
        pages = v['pages'] as List;
        if (!before.containsAll(pairsOf(pages)) || !pairsOf(pages).containsAll(before)) wantsVer++;
      } else {
        errors.addAll(e);
      }
    }
    if (v['screens'] case final Map s) {
      final ids = {
        for (final p in pages)
          if (p is Map) 'page:${p['id']}',
      };
      final list = s['list'];
      if (list != null &&
          (list is! List ||
              list.isEmpty ||
              list.length > 6 ||
              list.any((k) => !_builtIn.contains(k) && !ids.contains(k)))) {
        errors['screens.list'] = 'value';
      } else if (s.containsKey('intervalS') && !(s['intervalS'] == 0 || _num(s['intervalS'], 5, 300))) {
        errors['screens.intervalS'] = 'range';
      } else if (s.containsKey('mainFactor') && !_num(s['mainFactor'], 1, 4)) {
        errors['screens.mainFactor'] = 'range';
      } else if (s.containsKey('holdS') && !(s['holdS'] == 0 || _num(s['holdS'], 60, 3600))) {
        errors['screens.holdS'] = 'range';
      } else if (s.containsKey('transition') &&
          !const {'cards', 'slide', 'cover', 'fade', 'none'}.contains(s['transition'])) {
        errors['screens.transition'] = 'value';
      } else if (s.containsKey('manual') && s['manual'] is! List) {
        errors['screens.manual'] = 'value';
      } else {
        screens = {...screens, ...s.cast<String, dynamic>()};
      }
      // Jak firmware: manual tylko z ekranów listy (spoza listy i powtórki pomijane bez błędu)
      if (screens['manual'] case final List m) {
        final on = screens['list'] as List;
        screens['manual'] = [
          for (final (i, k) in m.indexed)
            if (on.contains(k) && m.indexOf(k) == i) '$k',
        ];
      }
    }
    if (v['display'] case final Map d) {
      if (d.containsKey('brightness') && !_num(d['brightness'], 5, 100)) {
        errors['display.brightness'] = 'range';
      } else if (d.containsKey('rotation') && d['rotation'] != 0 && d['rotation'] != 180) {
        errors['display.rotation'] = 'value';
      } else if (d.containsKey('balance') && display.containsKey('balance') && d['balance'] is! int) {
        errors['display.balance'] = 'type';
      } else if (d.containsKey('balance') && display.containsKey('balance') && !_num(d['balance'], -30, 30)) {
        errors['display.balance'] = 'range';
      } else {
        display = {...display, ...d.cast<String, dynamic>()};
      }
    }
    if (v['night'] case final Map n) {
      final mode = n['mode'];
      if (mode != null && !const {'off', 'schedule', 'lux', 'both'}.contains(mode) ||
          (!lux && (mode == 'lux' || mode == 'both'))) {
        errors['night.mode'] = 'value';
      } else if (n.containsKey('window') && !RegExp(r'^\d{2}:\d{2}-\d{2}:\d{2}$').hasMatch('${n['window']}')) {
        errors['night.window'] = 'format';
      } else if (n.containsKey('brightness') && !_num(n['brightness'], 0, 30)) {
        errors['night.brightness'] = 'range';
      } else if (n.containsKey('color') &&
          !const {'amber', 'red', 'copper', 'warmWhite', 'green', 'teal'}.contains(n['color'])) {
        errors['night.color'] = 'value';
      } else {
        night = {...night, ...n.cast<String, dynamic>()};
      }
    }
    if (v['clock'] case final Map c) clockCfg = {...clockCfg, ...c.cast<String, dynamic>()};
    if (v['morning'] case final Map m) {
      final at = m['at'];
      if (m.containsKey('mode') && !const ['off', 'alarm', 'time', 'both'].contains(m['mode'])) {
        errors['morning.mode'] = 'value';
      } else if (m.containsKey('at') && !(at is String && RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(at))) {
        errors['morning.at'] = 'value';
      } else if (m.containsKey('min') && !(m['min'] is int && (m['min'] as int) >= 1 && (m['min'] as int) <= 60)) {
        errors['morning.min'] = 'range';
      } else {
        morning = {...morning, ...m.cast<String, dynamic>()};
      }
    }
    if (v['units'] case final Map u) units = {...units, ...u.cast<String, dynamic>()};
    if (v['theme'] case final Map t when theme != null) {
      theme = {...theme!, ...t.cast<String, dynamic>(), if (theme!['list'] != null) 'list': theme!['list']};
    }
    if (v['weather'] case final Map w) {
      if (w.containsKey('lat') && !_num(w['lat'], -90, 90) || w.containsKey('lon') && !_num(w['lon'], -180, 180)) {
        errors['weather'] = 'range';
      } else if (w['place'] is String && utf8.encode(w['place'] as String).length > 32) {
        errors['weather.place'] = 'length';
      } else {
        weather = {...weather, ...w.cast<String, dynamic>()};
      }
    }
    if (v['sensor'] case final Map s) {
      if (s.containsKey('tempOffset') && !_num(s['tempOffset'], -5, 5)) {
        errors['sensor.tempOffset'] = 'range';
      } else if (s.containsKey('humOffset') && !_num(s['humOffset'], -10, 10)) {
        errors['sensor.humOffset'] = 'range';
      } else {
        sensor = {...sensor, ...s.cast<String, dynamic>()};
      }
    }
    if (v.containsKey('outdoor')) {
      final o = v['outdoor'];
      bool id(Object? x, int max) => x is String && RegExp('^[A-Za-z0-9._-]{1,$max}\$').hasMatch(x);
      if (o == null) {
        if (outdoor != null) wantsVer++;
        outdoor = null;
      } else if (o is! Map) {
        errors['outdoor'] = 'value';
      } else {
        final next = {'device': o['device'] ?? '', 'temp': o['temp'] ?? 'temp', 'hum': o['hum'] ?? ''};
        final e = {
          if (!id(next['device'], 32)) 'outdoor.device': 'value',
          if (!id(next['temp'], 24)) 'outdoor.temp': 'value',
          if (next['hum'] != '' && !id(next['hum'], 24)) 'outdoor.hum': 'value',
        };
        if (e.isEmpty) {
          wantsVer++;
          outdoor = next;
        } else {
          errors.addAll(e);
        }
      }
    }
    if (v['showScreen'] case final String s) {
      final ids = {
        for (final p in pages)
          if (p is Map) 'page:${p['id']}',
      };
      if (_commands.contains(s)) {
        if (s == 'home') screen = 'main';
      } else if (_builtIn.contains(s) || ids.contains(s)) {
        screen = s;
      } else {
        errors['showScreen'] = 'value';
      }
    }
    // Przeglądanie zdjęć (fw 0.9.1): next / prev / id - ekran zdjęć; brak zdjęć albo nieznane id = value
    if (v.containsKey('photo')) {
      final s = v['photo'];
      if (photoCfg == null) {
        errors['photo'] = 'unknown';
      } else if (s is! String || photos.isEmpty || (s != 'next' && s != 'prev' && !photos.containsKey(s))) {
        errors['photo'] = 'value';
      } else {
        screen = 'photo';
        photoCommands.add(s);
      }
    }
    if (v.containsKey('news')) {
      final n = v['news'];
      if (news == null) {
        errors['news'] = 'unknown';
      } else if (n is! Map) {
        errors['news'] = 'value';
      } else {
        final e = _newsErrors(n);
        if (e.isEmpty) {
          news = {...news!, ...n.cast<String, dynamic>()};
        } else {
          errors.addAll(e);
        }
      }
    }
    if (v.containsKey('newsRead')) {
      if (news == null) {
        errors['newsRead'] = 'unknown';
      } else if (v['newsRead'] != true) {
        errors['newsRead'] = 'value';
      } else {
        newsUnread = 0;
      }
    }
    _applyRadioAndPacks(v, errors);
    _applyBubbles(v, errors);
    _applyPhotos(v, errors);
    if (v['identify'] == true) identifies++;
    if (v['ext'] case final List list) {
      for (final e in list) {
        if (e is Map) ext['${e['device']}/${e['point']}'] = e['v'];
      }
    }
    _broadcastState();
    return errors;
  }

  @override
  Map<String, dynamic> describeJson() => {
    'type': 'clock',
    'points': [
      {'key': 'temp', 'name': 'Temperatura', 'kind': 'sensor', 'unit': '°C', 'decimals': 1, 'history': 't'},
      {'key': 'hum', 'name': 'Wilgotność', 'kind': 'sensor', 'unit': '%', 'history': 'hum'},
      {'key': 'press', 'name': 'Ciśnienie', 'kind': 'sensor', 'unit': 'hPa', 'min': 960, 'max': 1050},
      {'key': 'outTemp', 'name': 'Na zewnątrz', 'kind': 'sensor', 'unit': '°C', 'decimals': 1},
      {'key': 'night', 'name': 'Tryb nocny', 'kind': 'status'},
      {
        'key': 'showScreen',
        'name': 'Pokaż ekran',
        'kind': 'select',
        'options': [..._commands, ...(screens['list'] as List)],
        'access': 'control',
      },
      if (photoCfg != null)
        {
          'key': 'photo',
          'name': 'Zdjęcie',
          'kind': 'select',
          'options': ['next', 'prev'],
          'access': 'control',
        },
      {'key': 'identify', 'name': 'Pokaż, który to', 'kind': 'action', 'access': 'control'},
      for (final (i, n) in const ['lewy', 'środkowy', 'prawy'].indexed)
        {'key': 'in${i + 1}', 'name': 'Przycisk $n', 'kind': 'status', 'inputKind': 'button'},
      if (lux) {'key': 'lux', 'name': 'Światło', 'kind': 'sensor', 'unit': 'lx'},
      if (news != null) ...[
        {'key': 'newsUnread', 'name': 'Ważne wiadomości', 'kind': 'sensor'},
        {'key': 'newsRead', 'name': 'Wiadomości przeczytane', 'kind': 'action', 'access': 'control'},
      ],
      if (_stations.isNotEmpty) ...[
        {'key': 'radioOn', 'name': 'Radio', 'kind': 'switch', 'access': 'control'},
        {
          'key': 'radioVol',
          'name': 'Głośność radia',
          'kind': 'setpoint',
          'unit': '%',
          'min': 0,
          'max': 100,
          'step': 5,
          'access': 'control',
        },
        {'key': 'radioMute', 'name': 'Radio wyciszone', 'kind': 'switch', 'access': 'control'},
        {
          'key': 'radioStation',
          'name': 'Stacja radia',
          'kind': 'select',
          'options': ['next', 'prev', for (final s in _stations) (s as Map)['name']],
          'access': 'control',
        },
      ],
      if (bubbles != null) ...[
        {'key': 'meeting', 'name': 'Spotkanie', 'kind': 'switch', 'access': 'control'},
        {'key': 'bubbleReply', 'name': 'Odpowiedź z dymka', 'kind': 'status'},
      ],
      if (alarms != null) ...[
        {'key': 'alarmRinging', 'name': 'Budzik dzwoni', 'kind': 'status'},
        {'key': 'alarmSnooze', 'name': 'Drzemka', 'kind': 'action', 'access': 'control'},
        {'key': 'alarmStop', 'name': 'Wyłącz budzik', 'kind': 'action', 'access': 'control'},
      ],
    ],
  };

  /// Klawisz `w`: rozgrzewanie wł./wył.; `b`: lewy przycisk wciśnięty / puszczony.
  void toggleWarmup() {
    warmup = !warmup;
    _broadcastState();
  }

  void toggleButton([int i = 0]) {
    buttons[i] = !buttons[i];
    _broadcastState();
  }
}
