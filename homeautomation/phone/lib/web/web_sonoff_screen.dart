// Dział „Sonoffy”: dodane urządzenia, nazwy i pokoje, usuwanie.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/errors.dart';
import '../models/room.dart';
import 'web_page.dart';
import 'web_sonoff_add.dart';
import 'web_sonoffs.dart';

class SonoffScreen extends StatelessWidget {
  const SonoffScreen({super.key, required this.service, this.actions = const []});

  final WebSonoffs service;
  final List<Widget> actions;

  static Future<void> _openAdd(BuildContext context, WebSonoffs service, {String? refresh}) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => SonoffAddScreen(service: service, refreshId: refresh),
        ),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([service, service.hub]),
    builder: (context, _) {
      final items = service.items, blocked = service.api.unavailable;
      return WebPage(
        title: const Text('Sonoffy'),
        actions: actions,
        floating: blocked != null || !service.api.known
            ? null
            : FloatingActionButton.extended(
                key: const Key('sonoffAdd'),
                onPressed: () => _openAdd(context, service),
                icon: const Icon(Icons.add),
                label: const Text('Dodaj z konta eWeLink'),
              ),
        children: [
          if (blocked != null) WebNote(blocked, key: const Key('sonoffOldHub'), icon: Icons.system_update_alt),
          if (!service.hub.live)
            const WebNote(
              'Hub jest offline. Lista pokazuje ostatni znany stan, a zmian na razie nie da się wysłać.',
              key: Key('sonoffHubOffline'),
              icon: Icons.cloud_off_outlined,
            ),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Column(
                children: [
                  Icon(Icons.electrical_services, size: 56, color: Theme.of(context).colorScheme.outline),
                  const SizedBox(height: 16),
                  Text(
                    blocked == null
                        ? 'Nie ma jeszcze żadnego Sonoffa. Dodaj je ze swojego konta eWeLink.'
                        : 'Nie ma jeszcze żadnego Sonoffa.',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          for (final s in items)
            SonoffCard(
              key: Key('sonoff-${s.id}'),
              service: service,
              item: s,
              refreshKey: blocked == null && service.api.known ? () => _openAdd(context, service, refresh: s.id) : null,
            ),
        ],
      );
    },
  );
}

class SonoffCard extends StatelessWidget {
  const SonoffCard({super.key, required this.service, required this.item, this.refreshKey});

  final WebSonoffs service;
  final Sonoff item;

  /// null = hub tego nie umie.
  final VoidCallback? refreshKey;

  void _say(BuildContext context, String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _switch(BuildContext context, int channel, bool on) async {
    final error = await service.setChannel(item, channel, on);
    if (error != null && context.mounted) _say(context, error);
  }

  Future<void> _edit(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => SonoffNamesDialog(
      title: 'Nazwy i pokój',
      name: item.name,
      channelNames: item.channelNames,
      rooms: service.allRooms,
      room: item.room,
      save: (name, channels, room) => service.edit(item, name: name, channelNames: channels, room: room),
    ),
  );

  Future<void> _remove(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => _RemoveDialog(service: service, item: item),
  );

  (String, bool) get _status {
    if (item.waiting) return ('Hub jeszcze nie podał jego stanu', false);
    if (item.badKey) return ('Zły klucz. Pobierz nowy z konta eWeLink.', true);
    if (item.online) return ('Online', false);
    return (service.hub.live ? 'Offline: hub nie widzi go w sieci domowej' : 'Stan nieznany, hub jest offline', true);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), s = item;
    final (text, bad) = _status;
    Widget toggle(int channel) => Switch(
      key: Key('switch-${s.id}-$channel'),
      value: service.shown(s, channel),
      onChanged: s.online && service.hub.live && !service.sending(s, channel)
          ? (v) => unawaited(_switch(context, channel, v))
          : null,
    );
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          ListTile(
            contentPadding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
            leading: Icon(
              s.multi ? Icons.electrical_services : Icons.power_outlined,
              color: s.online ? t.colorScheme.primary : t.colorScheme.outline,
            ),
            title: Text(s.name),
            subtitle: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: text,
                    style: bad ? TextStyle(color: t.colorScheme.error) : null,
                  ),
                  TextSpan(text: ' · ${s.room?.name ?? 'Bez pokoju'}'),
                ],
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!s.multi) toggle(1),
                PopupMenuButton<VoidCallback>(
                  key: Key('sonoffMenu-${s.id}'),
                  tooltip: 'Więcej',
                  onSelected: (f) => f(),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      key: const Key('sonoffEdit'),
                      value: () => unawaited(_edit(context)),
                      child: const Text('Nazwy i pokój'),
                    ),
                    PopupMenuItem(
                      key: const Key('sonoffKey'),
                      enabled: refreshKey != null,
                      value: refreshKey,
                      child: const Text('Pobierz nowy klucz'),
                    ),
                    PopupMenuItem(
                      key: const Key('sonoffRemove'),
                      enabled: refreshKey != null && service.hub.live,
                      value: () => unawaited(_remove(context)),
                      child: const Text('Usuń z huba'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (s.multi) ...[
            const Divider(height: 1, indent: 16, endIndent: 16),
            for (final (i, name) in s.channelNames.indexed)
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.fromLTRB(56, 0, 56, 0),
                title: Text(name, style: t.textTheme.bodyLarge),
                trailing: toggle(i + 1),
              ),
            const SizedBox(height: 4),
          ],
          if (s.badKey && refreshKey != null)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: FilledButton.tonalIcon(
                  key: Key('sonoffFixKey-${s.id}'),
                  onPressed: refreshKey,
                  icon: const Icon(Icons.key),
                  label: const Text('Pobierz nowy klucz'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RemoveDialog extends StatefulWidget {
  const _RemoveDialog({required this.service, required this.item});

  final WebSonoffs service;
  final Sonoff item;

  @override
  State<_RemoveDialog> createState() => _RemoveDialogState();
}

class _RemoveDialogState extends State<_RemoveDialog> {
  List<String>? _used;
  bool _unknown = false, _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<String>? used;
    try {
      used = await widget.service.usedBy(widget.item.id).timeout(const Duration(seconds: 10));
    } on Object {
      _unknown = true;
    }
    if (mounted) setState(() => _used = used ?? const []);
  }

  Future<void> _remove() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.remove(widget.item);
      if (mounted) Navigator.pop(context);
    } on ThermostatException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final used = _used, cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text('Usunąć „${widget.item.name}”?'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Zniknie z huba i z aplikacji HomeAutomation. Na koncie eWeLink zostaje i światło dalej działa '
              'z przycisku na ścianie.',
            ),
            if (used == null) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
            if (used != null && used.isNotEmpty)
              Padding(
                key: const Key('sonoffUsed'),
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  'Używają go: ${used.map((n) => '„$n”').join(', ')}. Po usunięciu ta ich część przestanie działać.',
                ),
              ),
            if (_unknown)
              const Padding(
                padding: EdgeInsets.only(top: 16),
                child: Text('Nie udało się sprawdzić, które automatyzacje i sceny go używają.'),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  _error!,
                  key: const Key('sonoffRemoveError'),
                  style: TextStyle(color: cs.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(
          key: const Key('sonoffRemoveOk'),
          onPressed: _busy || used == null ? null : _remove,
          child: Text(_busy ? 'Usuwam…' : 'Usuń'),
        ),
      ],
    );
  }
}

/// Nazwa urządzenia, nazwy kanałów i (przy dodanym) pokój.
class SonoffNamesDialog extends StatefulWidget {
  const SonoffNamesDialog({
    super.key,
    required this.title,
    required this.name,
    required this.channelNames,
    required this.save,
    this.rooms,
    this.room,
  });

  final String title;
  final String name;
  final List<String> channelNames;

  /// null = bez wyboru pokoju.
  final List<Room>? rooms;
  final Room? room;
  final Future<void> Function(String name, List<String> channelNames, Room? room) save;

  @override
  State<SonoffNamesDialog> createState() => _SonoffNamesDialogState();
}

class _SonoffNamesDialogState extends State<SonoffNamesDialog> {
  late final _name = TextEditingController(text: widget.name);
  late final _channels = [for (final n in widget.channelNames) TextEditingController(text: n)];
  late String? _room = widget.room?.id;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, ..._channels]) {
      c.dispose();
    }
    super.dispose();
  }

  static String? _problem(String text, int bytes) {
    final t = text.trim();
    if (t.isEmpty) return 'Wpisz nazwę';
    // Hub liczy bajty, a polska litera zajmuje dwa.
    return utf8.encode(t).length > bytes ? 'Za długa nazwa' : null;
  }

  bool get _ok =>
      _problem(_name.text, sonoffNameBytes) == null &&
      _channels.every((c) => _problem(c.text, channelNameBytes) == null);

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.save(_name.text.trim(), [
        for (final c in _channels) c.text.trim(),
      ], widget.rooms?.where((r) => r.id == _room).firstOrNull);
      if (mounted) Navigator.pop(context);
    } on ThermostatException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget field(Key key, TextEditingController c, String label, int bytes) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextField(
        key: key,
        controller: c,
        enabled: !_busy,
        decoration: InputDecoration(labelText: label, errorText: _problem(c.text, bytes)),
        onChanged: (_) => setState(() {}),
      ),
    );
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              field(const Key('sonoffName'), _name, 'Nazwa', sonoffNameBytes),
              for (final (i, c) in _channels.indexed)
                field(Key('sonoffChannel-${i + 1}'), c, 'Kanał ${i + 1}', channelNameBytes),
              if (widget.rooms != null)
                Padding(
                  padding: const EdgeInsets.only(top: 20),
                  child: DropdownButtonFormField<String?>(
                    key: const Key('sonoffRoom'),
                    initialValue: _room,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Pokój'),
                    items: [
                      const DropdownMenuItem(child: Text('Bez pokoju')),
                      for (final r in widget.rooms!) DropdownMenuItem(value: r.id, child: Text(r.name)),
                    ],
                    onChanged: _busy ? null : (v) => setState(() => _room = v),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(
                    _error!,
                    key: const Key('sonoffNamesError'),
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(
          key: const Key('sonoffNamesSave'),
          onPressed: _busy || !_ok ? null : _save,
          child: Text(_busy ? 'Zapisuję…' : 'Zapisz'),
        ),
      ],
    );
  }
}
