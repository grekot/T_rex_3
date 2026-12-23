// Podgląd strony na wymyślonym domu: bez konta, bez internetu i bez prawdziwego huba.
// Osobne wejście, więc zwykła budowa (lib/main_web.dart) go nie zawiera. Uruchomienie: node tools/www.mjs --demo
// Adres przyjmuje ?ekran=<pozycja menu>, a ?hub=ok|offline|old|picky|mute|confirms|late włącza mały dom, który pokazuje
// same stany huba przy automatykach (?sonoffs=old: hub sprzed 0.3.65). Logowanie eWeLink udaje demo-ewelink.html.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:homeautomation/data/cloud_access.dart';
import 'package:homeautomation/web/login_tab.dart';
import 'package:homeautomation/web/site_shell.dart';
import 'package:homeautomation/web/web_app.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'demo_home.dart';
import 'demo_house.dart';

final _prefs = SharedPreferencesAsync();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Zmyślony hub dostaje przy każdym starcie nowy klucz, więc poprzedni trzeba zapomnieć.
  await _prefs.remove('hubKey_${DemoHouse.hubId}');
  // „Baza” przetrwa odświeżenie strony.
  final saved = await _prefs.getString('demo_rules');
  final rules = saved == null
      ? null
      : {for (final e in (jsonDecode(saved) as Map).entries) '${e.key}': (e.value as Map).cast<String, dynamic>()};
  final q = Uri.base.queryParameters, small = DemoHub.values.asNameMap()[q['hub']];
  final home = small == null
      ? await DemoHouse.start(rules: rules)
      : DemoHome(hub: small, rules: rules, sonoffs: q['sonoffs'] != 'old');
  home.keepAlive();
  home.store.watch('homes/dom/automations').listen((v) => _prefs.setString('demo_rules', jsonEncode(v ?? const {})));
  runApp(
    HomeSite(
      account: _DemoAccount(home, await _prefs.getBool('demo_user') ?? false),
      initial: SiteSection.values.asNameMap()[q['ekran']] ?? SiteSection.dashboard,
      loginTab: _DemoTab.new,
    ),
  );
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
  @override
  bool open(Uri page) => openLoginTab().open(
    Uri.base
        .resolve('demo-ewelink.html')
        .replace(
          queryParameters: {
            for (final k in const ['state', 'redirectUrl']) k: page.queryParameters[k]!,
          },
        ),
  );
}
