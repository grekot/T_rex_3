import 'dart:convert';

import 'package:homeautomation/data/ewelink_cloud.dart';
import 'package:homeautomation/models/json_utils.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Udawana chmura eWeLink. Wszystkie dane zmyślone.
class FakeEwelink {
  static const appId = 'testowyAppId0000';
  static const secret = 'testowySekret000';
  static const key = '0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9';

  final requests = <http.Request>[];

  /// Domy konta: id → elementy listy (`thingList`).
  Map<String, List<Json>> homes = {'dom1': []};

  /// Urządzenia widoczne tylko przy pytaniu po id (lista je pomija).
  List<Json> hidden = [];
  String at = 'a1';
  String rt = 'b1';
  String code = 'kod1';
  int pageSize = 30;

  /// Odmowa zamiast odpowiedzi: ścieżka → (error, msg).
  final refuse = <String, (int, String)>{};
  bool offline = false;

  /// Odświeżanie tylko tokenem (`Bearer`), podpis odrzucony.
  bool refreshBearerOnly = false;

  static Json item(String id, {String? name, Object? key = FakeEwelink.key, int type = 1, Json extra = const {}}) => {
    'itemType': type,
    'itemData': {'deviceid': id, 'name': name ?? 'Lampa $id', 'devicekey': ?key, ...extra},
  };

  EwelinkClient client({DateTime Function()? now, Duration gap = Duration.zero}) =>
      EwelinkClient(client: MockClient(_handle), now: now, gap: gap);

  static http.Response _json(Object data, {int error = 0, String msg = ''}) => http.Response.bytes(
    utf8.encode(jsonEncode({'error': error, 'msg': msg, 'data': data})),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  Future<http.Response> _handle(http.Request r) async {
    requests.add(r);
    if (offline) throw http.ClientException('brak sieci', r.url);
    final path = r.url.path;
    final no = refuse[path];
    if (no != null) return _json({}, error: no.$1, msg: no.$2);
    final auth = r.headers['Authorization']!;
    final signed = auth == 'Sign ${EwelinkClient.sign(secret, r.body)}';
    final bearer = auth == 'Bearer $at';
    if (r.headers['X-CK-Appid'] != appId) return _json({}, error: 400, msg: 'invalid appid');
    if (path == '/v2/user/oauth/token') {
      if (!signed) return _json({}, error: 401, msg: 'sign verification failed');
      final b = jsonDecode(r.body) as Map;
      if (b['code'] != code || b['redirectUrl'] != ewelinkRedirectUrl) {
        return _json({}, error: 405, msg: 'invalid code');
      }
      return _json({
        'accessToken': at,
        'atExpiredTime': DateTime.utc(2027, 1, 22).millisecondsSinceEpoch,
        'refreshToken': rt,
        'rtExpiredTime': DateTime.utc(2027, 2, 21).millisecondsSinceEpoch,
      });
    }
    if (path == '/v2/user/refresh') {
      if (refreshBearerOnly ? !bearer : !signed) return _json({}, error: 401, msg: 'token error');
      if ((jsonDecode(r.body) as Map)['rt'] != rt) return _json({}, error: 402, msg: 'rt expired');
      at = '${at}f';
      rt = '${rt}f';
      return _json({'at': at, 'rt': rt});
    }
    if (!bearer) return _json({}, error: 401, msg: 'access token error');
    if (path == '/v2/family') {
      return _json({
        'familyList': [
          for (final h in homes.keys) {'id': h, 'name': h},
        ],
      });
    }
    if (r.method == 'POST') {
      final ask = ((jsonDecode(r.body) as Map)['thingList'] as List).cast<Map<dynamic, dynamic>>();
      return _json({
        'thingList': [
          for (final t in hidden)
            if (ask.any((a) => a['id'] == (t['itemData'] as Map)['deviceid'])) t,
        ],
      });
    }
    final all = homes[r.url.queryParameters['familyid']] ?? const [];
    final begin = int.parse(r.url.queryParameters['beginIndex'] ?? '-1') + 1;
    return _json({
      'total': all.length,
      'thingList': [
        for (var i = begin; i < all.length && i < begin + pageSize; i++) {...all[i], 'index': i},
      ],
    });
  }

  EwelinkSession session({DateTime? atExp, DateTime? rtExp, bool tokens = true}) {
    const s = EwelinkSession(appId: appId, appSecret: secret);
    return tokens
        ? s.withTokens(
            region: 'eu',
            accessToken: at,
            accessExpires: atExp ?? DateTime.now().add(const Duration(days: 20)),
            refreshToken: rt,
            refreshExpires: rtExp ?? DateTime.now().add(const Duration(days: 50)),
          )
        : s;
  }
}
