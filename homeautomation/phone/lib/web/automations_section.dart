// Automatyki na stronie: lista i puzle przez chmurę, z nagłówkiem o stanie huba.

import 'package:flutter/material.dart';

import '../controllers/device_controller.dart';
import '../controllers/device_hub.dart';
import '../data/cloud_access.dart';
import '../data/cloud_connection.dart';
import '../data/rule_acks.dart';
import '../models/home.dart';
import '../models/hub.dart';
import '../ui/automations_screen.dart';
import '../ui/sync_card.dart';
import 'notice.dart';
import 'web_automations.dart';

class AutomationsSection extends StatefulWidget {
  const AutomationsSection({super.key, required this.hub, required this.home, this.service});

  final DeviceHub hub;
  final Home home;

  /// Do testów: krótsze czasy.
  final WebAutomations Function(DeviceController<Object?, Object?> hub, CloudAccess cloud)? service;

  @override
  State<AutomationsSection> createState() => _AutomationsSectionState();
}

class _AutomationsSectionState extends State<AutomationsSection> {
  WebAutomations? _service;

  @override
  void dispose() {
    _service?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.hub,
    builder: (context, _) {
      const title = Text('Automatyki');
      final cloud = widget.hub.cloud, hub = widget.hub.hubs.firstOrNull;
      // Lista bloków huba przychodzi z jego stanem, więc czekamy na pierwszą odpowiedź.
      if (!widget.hub.loaded || widget.hub.cloudLoading || hub?.phase == ConnectPhase.connecting) return const Busy();
      if (hub == null) {
        final failed = widget.hub.cloudError;
        return Notice(
          title: title,
          text: failed ?? 'W tym domu nie ma huba, a automatyki wykonuje hub. Dodaj go w aplikacji HomeAutomation.',
          retry: failed == null ? null : widget.hub.load,
        );
      }
      final service = _service ??=
          widget.service?.call(hub, cloud) ?? WebAutomations(hub: hub, store: cloud.store, homeId: widget.home.id);
      return AutomationsScreen(
        hub: widget.hub,
        controller: hub,
        service: service,
        blocksOnly: true,
        title: title,
        banner: HubBanner(hub: hub, service: service),
        refresh: service.settled,
      );
    },
  );
}

/// Nad listą: co wiadomo o hubie i o ostatnim zapisie.
class HubBanner extends StatelessWidget {
  const HubBanner({super.key, required this.hub, required this.service});

  final DeviceController<Object?, Object?> hub;
  final WebAutomations service;

  static String _ago(DateTime? t) {
    if (t == null) return '';
    final m = DateTime.now().difference(t).inMinutes;
    if (m < 60) return ' Ostatnio widziany $m min temu.';
    return m < 48 * 60 ? ' Ostatnio widziany ${m ~/ 60} godz. temu.' : ' Ostatnio widziany ${m ~/ (24 * 60)} dni temu.';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([hub, service.note]),
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme;
      final failed = hub.phase == ConnectPhase.failed, live = hub.live;
      final conn = hub.connection;
      final note = service.note.value, missing = service.missing ?? 0;
      final bad = note?.kind == SyncKind.rejected;
      return Column(
        children: [
          ListTile(
            key: const Key('webHub'),
            leading: Icon(live ? Icons.cloud_done_outlined : Icons.cloud_off_outlined, color: live ? null : cs.error),
            title: Text(live ? 'Hub jest online' : 'Hub jest offline'),
            subtitle: Text(
              live
                  ? 'Zmiany zapisują się w chmurze, a hub je stamtąd pobiera.'
                  : failed
                  ? 'Hub nie wysłał jeszcze danych do chmury. Zmiany pobierze, gdy się połączy.'
                  : 'Zmiany poczekają w chmurze, aż wróci.${_ago(conn is CloudConnection ? conn.lastSeen : null)}',
            ),
          ),
          if (hubBlocks(hub.stateJson).isEmpty)
            const ListTile(
              key: Key('webOldHub'),
              leading: Icon(Icons.extension_off_outlined),
              title: Text('Tylko podstawowe bloki'),
              subtitle: Text(
                'Hub nie podał listy nowych bloków („lub”, „powtórz”, timer i inne). Pokażą się po aktualizacji huba.',
              ),
            ),
          if (note != null) SyncCard(note),
          if (missing > 0 && !bad)
            ListTile(
              key: const Key('webMissing'),
              leading: Icon(Icons.error_outline, color: cs.error),
              title: Text(
                missing == 1
                    ? 'Jednej z włączonych reguł hub nie wykonuje'
                    : 'Hub nie wykonuje $missing z włączonych reguł',
                style: TextStyle(color: cs.error),
              ),
              subtitle: const Text(
                'Pominął je z powodu błędu albo jeszcze ich nie pobrał. Powód bywa w dzienniku (ikona u góry). '
                'Każdy stos liczy się osobno.',
              ),
            ),
        ],
      );
    },
  );
}
