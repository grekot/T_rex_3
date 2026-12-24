// Nagłówki strony z firebase.json: skąd strona ładuje skrypty i dokąd może wysyłać dane.
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, String> _headers() {
  final hosting = (jsonDecode(File('firebase.json').readAsStringSync()) as Map)['hosting'] as Map;
  final all = (hosting['headers'] as List).cast<Map<dynamic, dynamic>>().singleWhere((h) => h['source'] == '**');
  return {
    for (final h in (all['headers'] as List).cast<Map<dynamic, dynamic>>()) h['key'] as String: h['value'] as String,
  };
}

Map<String, List<String>> _csp() => {
  for (final d in _headers()['Content-Security-Policy']!.split('; ')) d.split(' ').first: d.split(' ').sublist(1),
};

Directory _package(String name) {
  final config = File('.dart_tool/package_config.json');
  final packages = ((jsonDecode(config.readAsStringSync()) as Map)['packages'] as List).cast<Map<dynamic, dynamic>>();
  final root = packages.singleWhere((p) => p['name'] == name)['rootUri'] as String;
  return Directory.fromUri(config.absolute.uri.resolve('$root/'));
}

Future<String> _sha(String text) async => "'sha256-${base64Encode((await Sha256().hash(utf8.encode(text))).bytes)}'";

void main() {
  test('strona nie da się osadzić, a skrypty i połączenia mają zamkniętą listę', () {
    final h = _headers(), csp = _csp();
    expect(h['X-Frame-Options'], 'DENY');
    expect(h['X-Content-Type-Options'], 'nosniff');
    expect(csp['default-src'], ["'none'"]);
    expect(csp['object-src'], ["'none'"]);
    expect(csp['base-uri'], ["'self'"]);
    expect(h['Referrer-Policy'], 'no-referrer');
    expect(csp['frame-ancestors'], ["'none'"]);
    expect(csp['script-src'], isNot(contains("'unsafe-inline'")));
    expect(csp['script-src'], isNot(contains("'unsafe-eval'")));
    for (final MapEntry(:key, :value) in csp.entries) {
      expect(value, everyElement(isNot(anyOf('*', 'https:', 'http:', 'wss:', 'ws:'))), reason: key);
    }
  });

  // FlutterFire wstawia do strony małe skrypty z wersją SDK. Bez ich skrótów przeglądarka je zablokuje i nikt się nie
  // zaloguje, więc po aktualizacji Firebase trzeba tu wpisać nowe skróty (test podaje brakujący).
  test('skróty skryptów Firebase pasują do wersji z pubspec.lock', () async {
    final lib = _package('firebase_core_web').path;
    final sdk = RegExp(
      r"supportedFirebaseJsSdkVersion = '([^']+)'",
    ).firstMatch(File('$lib/lib/src/firebase_sdk_version.dart').readAsStringSync())!.group(1)!;
    final templates = RegExp(r"'''\r?\n(\s+window\.ff_trigger_.*?)'''", dotAll: true)
        .allMatches(File('$lib/lib/src/firebase_core_web.dart').readAsStringSync())
        .map((m) => m.group(1)!.replaceAll('\r\n', '\n'))
        .toList();
    expect(templates, hasLength(2), reason: 'zmienił się sposób wstawiania skryptów');
    final allowed = _csp()['script-src']!;
    for (final (file, name) in [
      ('app', 'core'),
      ('firestore-pipelines', 'firestore'),
      ('auth', 'auth'),
      ('database', 'database'),
    ]) {
      for (final t in templates) {
        final text = t
            .replaceAll(r'$windowVar', 'firebase_$name')
            .replaceAll(r'$stringUrl', 'https://www.gstatic.com/firebasejs/$sdk/firebase-$file.js');
        expect(allowed, contains(await _sha(text)), reason: 'firebase-$file $sdk');
      }
    }
  });
}
