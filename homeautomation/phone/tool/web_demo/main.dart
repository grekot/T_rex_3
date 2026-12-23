// Podgląd strony WWW na wymyślonym domu: bez konta, bez internetu i bez prawdziwego huba.
// Osobne wejście, więc zwykła budowa (lib/main_web.dart) go nie zawiera. Uruchomienie: node tools/www.mjs --demo
// Adres przyjmuje ?hub=offline|old|picky|mute|confirms|late oraz ?sonoffs=old (hub sprzed 0.3.65).
// Logowanie eWeLink udaje demo-ewelink.html - podgląd nie łączy się z eWeLink.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/web/login_tab.dart';
import 'package:homeautomation/web/web_app.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'demo_home.dart';

final _prefs = SharedPreferencesAsync();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // „Baza” przetrwa odświeżenie strony.
  final saved = await _prefs.getString('demo_rules');
  final home = DemoHome(
    sonoffs: Uri.base.queryParameters['sonoffs'] != 'old',
    hub: DemoHub.values.asNameMap()[Uri.base.queryParameters['hub']] ?? DemoHub.ok,
    rules: saved == null
        ? null
        : {for (final e in (jsonDecode(saved) as Map).entries) '${e.key}': (e.value as Map).cast<String, dynamic>()},
  )..keepAlive();
  home.store.watch('homes/dom/automations').listen((v) => _prefs.setString('demo_rules', jsonEncode(v ?? const {})));
  runApp(HomeWebApp(account: _DemoAccount(home, await _prefs.getBool('demo_user') ?? false), loginTab: _DemoTab.new));
}

class _DemoAccount implements WebAccount {
  _DemoAccount(this.home, this._signedIn);

  final DemoHome home;
  final _users = StreamController<String?>.broadcast();
  bool _signedIn;

  @override
  Stream<String?> get user async* {
    yield _signedIn ? DemoHome.owner : null;
    yield* _users.stream;
  }

  Future<void> _set(bool on) async {
    _signedIn = on;
    await _prefs.setBool('demo_user', on);
    _users.add(on ? DemoHome.owner : null);
  }

  @override
  CloudAccess access() => DemoAccess(home);

  @override
  Future<void> signOut() => _set(false);

  @override
  Widget login() => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.home_outlined, size: 64),
          const SizedBox(height: 12),
          const Text('Podgląd na wymyślonym domu'),
          const SizedBox(height: 16),
          FilledButton(key: const Key('demoLogin'), onPressed: () => _set(true), child: const Text('Wejdź')),
        ],
      ),
    ),
  );
}

/// Prawdziwa karta i prawdziwy powrót, tylko zamiast strony eWeLink otwiera się udawana.
class _DemoTab implements LoginTab {
  final _real = openLoginTab();

  @override
  String? get expected => _real.expected;
  @override
  set expected(String? v) => _real.expected = v;
  @override
  String? get pageAddress => _real.pageAddress;
  @override
  bool open(Uri page) => _real.open(
    Uri.base
        .resolve('demo-ewelink.html')
        .replace(
          queryParameters: {
            for (final k in const ['state', 'redirectUrl']) k: page.queryParameters[k]!,
          },
        ),
  );
  @override
  Stream<EwelinkReply> get replies => _real.replies;
  @override
  void dispose() => _real.dispose();
}
