import 'package:flutter/material.dart';

import '../controllers/device_controller.dart';
import '../data/backup_key_setup.dart';
import '../services.dart';
import 'backup_key_screen.dart';

/// Stan kopii ustawień huba w chmurze na jego ekranie: zaszyfrowana, jawna albo - z ostrzeżeniem - cudzym kluczem
/// i znów jawna. Widzi ją właściciel domu, bo tylko on czyta kopię.
class BackupKeyCard extends StatefulWidget {
  const BackupKeyCard({super.key, required this.controller, this.setup});

  final DeviceController<Object?, Object?> controller;

  /// Do testów.
  final BackupKeySetup? setup;

  @override
  State<BackupKeyCard> createState() => _BackupKeyCardState();
}

class _BackupKeyCardState extends State<BackupKeyCard> {
  BackupSafety? _safety;
  DateTime? _at;
  String? _asked;

  BackupKeySetup? _setup() {
    if (widget.setup != null) return widget.setup;
    final s = Services.of(context), c = widget.controller, home = s.cloud.homeId;
    if (!s.cloud.available || !s.cloud.isHomeOwner || home == null || !c.canConfig) return null;
    // Tylko połączenie w domu: przez internet hub nie przyjmie klucza
    return BackupKeySetup(store: s.cloud.store, homeId: home, hubId: c.device.id, keys: s.backupKeys, api: c.localApi);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = _setup();
    if (s == null || _asked == '${s.homeId}/${s.hubId}') return;
    _asked = '${s.homeId}/${s.hubId}';
    _load(s);
  }

  Future<void> _load(BackupKeySetup s) async {
    try {
      final r = await s.status();
      if (mounted) {
        setState(() {
          _safety = r.safety;
          _at = r.at;
        });
      }
    } on Object {
      // Bez chmury albo magazynu kluczy nic pewnego nie wiemy - karta zostaje przy ostatnim stanie
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _setup(), safety = _safety;
    if (s == null || safety == null || safety == BackupSafety.none) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final t = describeBackup(safety, atHome: s.api != null, keeps: s.keys.keeps, at: _at);
    final ink = t.alarm ? cs.onErrorContainer : null;
    return Card(
      color: t.alarm ? cs.errorContainer : null,
      child: ListTile(
        key: Key('backupKey-${safety.name}'),
        leading: Icon(t.icon, color: ink),
        title: Text(t.title, style: TextStyle(color: ink)),
        subtitle: Text(t.text, style: TextStyle(color: ink)),
        trailing: Icon(Icons.chevron_right, color: ink),
        onTap: () async {
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => BackupKeyScreen(setup: s)));
          if (mounted) await _load(s);
        },
      ),
    );
  }
}
