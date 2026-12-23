// Sonoffy na stronie: klucze z konta eWeLink pobiera hub (API.md pkt 11).

import 'package:flutter/material.dart';

import '../controllers/device_hub.dart';
import 'login_tab.dart';
import 'notice.dart';
import 'sonoff_hub.dart';
import 'web_sonoff_screen.dart';
import 'web_sonoffs.dart';

class SonoffsSection extends StatefulWidget {
  const SonoffsSection({super.key, required this.hub, required this.homeId, required this.loginTab});

  final DeviceHub hub;
  final String homeId;
  final LoginTab Function() loginTab;

  @override
  State<SonoffsSection> createState() => _SonoffsSectionState();
}

class _SonoffsSectionState extends State<SonoffsSection> {
  WebSonoffs? _service;

  @override
  void dispose() {
    _service?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.hub,
    builder: (context, _) {
      const title = Text('Sonoffy');
      final all = widget.hub, cloud = all.cloud, hub = all.hubs.firstOrNull;
      if (_service == null) {
        if (!all.loaded || all.cloudLoading) return const Busy();
        if (hub == null) {
          final failed = all.cloudError;
          return Notice(
            title: title,
            text:
                failed ?? 'W tym domu nie ma huba, a to on łączy się z Sonoffami. Dodaj go w aplikacji HomeAutomation.',
            retry: failed == null ? null : all.load,
          );
        }
        _service = WebSonoffs(
          devices: all,
          hub: hub,
          cloud: cloud,
          api: CloudSonoffHub(hub: hub, store: cloud.store, homeId: widget.homeId),
          loginTab: widget.loginTab,
        );
      }
      return SonoffScreen(service: _service!);
    },
  );
}
