import 'package:flutter/material.dart';

import '../controllers/device_controller.dart';
import '../controllers/field_errors.dart';
import '../data/hub_tunnel.dart';
import '../data/thermostat_connection.dart';
import '../services.dart';
import 'widgets.dart';

/// „Konfiguracja przez internet” na ekranie huba (API.md pkt 11a): wyłącznik, brak obsługi w starym hubie i pytanie
/// o nowy klucz szyfrowania. Widzi ją właściciel domu.
class HubCallsCard extends StatefulWidget {
  const HubCallsCard({super.key, required this.controller, required this.owner, this.keys});

  final DeviceController<Object?, Object?> controller;
  final bool owner;

  /// Do testów.
  final HubKeyStore? keys;

  @override
  State<HubCallsCard> createState() => _HubCallsCardState();
}

class _HubCallsCardState extends State<HubCallsCard> {
  DeviceController<Object?, Object?> get c => widget.controller;

  /// Klucz zapamiętany wcześniej w tej aplikacji / przeglądarce.
  String? _known;
  late HubKeyStore _keys;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keys = widget.keys ?? Services.of(context).cloud.tunnel(c.device.id)?.keys ?? HubKeyStore();
    _keys.read(c.device.id).then((k) {
      if (mounted) setState(() => _known = k);
    }, onError: (_) {});
  }

  Future<void> _trust(HubCallsInfo info) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Zaufać nowemu kluczowi huba?'),
        content: Text(
          'Klucz szyfrowania huba jest inny niż zapamiętany. To normalne po wymianie płytki albo wyczyszczeniu pamięci '
          'huba. Jeśli nic takiego się nie działo, nie potwierdzaj i zmień hasło do konta.\n\n'
          'Nowy klucz: ${info.fingerprint}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
          FilledButton(
            key: const Key('hubKeyTrust'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hub był wymieniony'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _keys.write(c.device.id, info.key);
    if (mounted) setState(() => _known = info.key);
  }

  Future<void> _setSensitive(bool on) async {
    final r = await c.sendJson({
      'calls': {'sensitive': on},
    });
    if (mounted) showSaveResult(context, r.errors, describeErrors);
  }

  Future<void> _set(bool on) async {
    if (!on && !c.isLocal) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Wyłączyć konfigurację przez internet?'),
          content: const Text(
            'Dodawanie urządzeń i ustawienia huba będą działać tylko w sieci domowej. Włączysz ją ponownie tylko '
            'w domu, w aplikacji.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Wyłącz')),
          ],
        ),
      );
      if (ok != true) return;
    }
    final r = await c.sendJson({
      'calls': {'enabled': on},
    });
    if (mounted) showSaveResult(context, r.errors, describeErrors);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.owner || !c.canConfig) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final info = HubCallsInfo.fromConfig(c.config);
    final cloud = c.kind == ConnectionKind.cloud;
    if (info == null) {
      // W domu wszystko działa wprost, więc o starym hubie mówimy tylko poza nim.
      if (!cloud || c.config == null) return const SizedBox.shrink();
      return Card(
        child: ListTile(
          key: const Key('hubCallsOld'),
          leading: const Icon(Icons.system_update_alt),
          title: const Text('Zaktualizuj hub'),
          subtitle: const Text(
            'Ten hub nie umie jeszcze dodawać urządzeń i zmieniać ustawień technicznych przez internet. '
            'Potrafi to od wersji 0.3.66.',
          ),
        ),
      );
    }
    if (_known != null && _known != info.key) {
      return Card(
        color: cs.errorContainer,
        child: ListTile(
          key: const Key('hubKeyChanged'),
          leading: Icon(Icons.key, color: cs.onErrorContainer),
          title: Text('Hub ma nowy klucz szyfrowania', style: TextStyle(color: cs.onErrorContainer)),
          subtitle: Text(
            'Konfiguracja przez internet czeka na potwierdzenie.',
            style: TextStyle(color: cs.onErrorContainer),
          ),
          trailing: TextButton(onPressed: () => _trust(info), child: const Text('Sprawdź')),
        ),
      );
    }
    final main = SwitchListTile(
      key: const Key('hubCalls'),
      secondary: const Icon(Icons.public),
      title: const Text('Konfiguracja przez internet'),
      subtitle: Text(
        info.enabled
            ? 'Tylko dla Ciebie, zaszyfrowana. Klucz huba: ${info.fingerprint}'
            : cloud
            ? 'Wyłączona. Włączysz ją w domu, w aplikacji.'
            : 'Wyłączona - spoza domu i ze strony WWW nie dodasz urządzeń.',
      ),
      value: info.enabled,
      onChanged: info.enabled || !cloud ? _set : null,
    );
    if (!info.enabled) return main;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        main,
        SwitchListTile(
          key: const Key('hubCallsSensitive'),
          secondary: const Icon(Icons.phonelink_lock),
          title: const Text('Także telefony, WiFi i odtwarzanie kopii'),
          subtitle: Text(
            info.sensitive
                ? 'Włączone. Możesz je wyłączyć z każdego miejsca.'
                : cloud
                ? 'Wyłączone dla bezpieczeństwa. Włączysz je w domu, w aplikacji.'
                : 'Wyłączone dla bezpieczeństwa: ktoś, kto przejmie Twoje konto, nie ruszy ich przez internet.',
          ),
          value: info.sensitive,
          onChanged: info.sensitive || !cloud ? _setSensitive : null,
        ),
      ],
    );
  }
}
