// Podgląd okien konta eWeLink (nie jest częścią `flutter test`). Dane zmyślone. Uruchomienie:
//   flutter test tool/preview/ewelink_preview_test.dart --update-goldens
// Obrazki: tool/preview/ewelink_1_konto.png … ewelink_4_klucz.png.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeautomation/data/ewelink_account.dart';
import 'package:homeautomation/data/ewelink_cloud.dart';
import 'package:homeautomation/models/hub.dart';
import 'package:homeautomation/ui/ewelink_account_screen.dart';
import 'package:homeautomation/ui/ewelink_dialogs.dart';

import '../../test/support/fake_ewelink.dart';

Future<void> _font(String family, List<String> files) async {
  final sdk = Platform.environment['FLUTTER_ROOT']!;
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(
      Future.value(ByteData.sublistView(File('$sdk/bin/cache/artifacts/material_fonts/$f').readAsBytesSync())),
    );
  }
  await loader.load();
}

void main() {
  const found = HubFound(adapter: HubAdapter.ewelink, host: '192.168.1.52', deviceId: '1000a1b2c3', model: 'strip');

  Future<void> shot(
    WidgetTester tester,
    String file,
    Widget Function(EwelinkAccount) child, {
    bool linked = true,
  }) async {
    await tester.runAsync(() async {
      await _font('Roboto', ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']);
      await _font('monospace', ['roboto-regular.ttf']);
      await _font('MaterialIcons', ['materialicons-regular.otf']);
    });
    tester.view.physicalSize = const Size(390 * 2.0, 844 * 2.0);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final cloud = FakeEwelink()
      ..hidden = [
        FakeEwelink.item(
          '1000a1b2c3',
          name: 'Sonoff 4CH',
          extra: {
            'extra': {'uiid': 4},
          },
        ),
      ];
    final account = EwelinkAccount(store: MemoryEwelinkStore(linked ? cloud.session() : null), client: cloud.client());
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.dark),
          fontFamily: 'Roboto',
        ),
        home: child(account),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile(file));
  }

  testWidgets('konto', (t) => shot(t, 'ewelink_1_konto.png', (a) => EwelinkAccountScreen(account: a), linked: false));
  testWidgets(
    'pierwszy raz',
    (t) => shot(t, 'ewelink_2_pierwszy_raz.png', (a) => EwelinkAddDialog(found: found, account: a), linked: false),
  );
  testWidgets('dodaj', (t) => shot(t, 'ewelink_3_dodaj.png', (a) => EwelinkAddDialog(found: found, account: a)));
  testWidgets(
    'klucz',
    (t) => shot(
      t,
      'ewelink_4_klucz.png',
      (a) => EwelinkKeyDialog(
        account: a,
        device: const HubChild(
          id: 'ewelink-1000a1b2c3',
          adapter: HubAdapter.ewelink,
          host: '192.168.1.52',
          name: 'Sonoff 4CH',
          error: 'key',
          deviceId: '1000a1b2c3',
        ),
      ),
    ),
  );
}
