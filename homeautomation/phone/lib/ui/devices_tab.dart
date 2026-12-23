import 'dart:async';

import 'package:flutter/material.dart';

import '../controllers/device_controller.dart';
import '../controllers/device_hub.dart';
import '../controllers/home_session.dart';
import '../data/device_store.dart';
import '../data/errors.dart';
import '../data/hub_api.dart';
import '../data/updates.dart';
import '../models/room.dart';
import '../platform.dart';
import '../services.dart';
import 'account_menu.dart';
import 'add_device_screen.dart';
import '../data/device_icons.dart';
import 'app_icons.dart';
import 'device_tiles.dart';
import 'pc_token_screen.dart';
import 'updates_screen.dart';
import 'widgets.dart';

/// Zakładka „Urządzenia”: kafelki ze stanem pogrupowane w pokoje (pkt 8.3). Dotknięcie otwiera
/// szczegóły (termostat - jego ekran, inne typy - ekran z `describe`). Pokoje zmienia właściciel domu
/// (bez konta - każdy, bo są w telefonie).
class DevicesTab extends StatefulWidget {
  const DevicesTab({super.key, required this.hub, this.session});

  final DeviceHub hub;
  final HomeSession? session;

  @override
  State<DevicesTab> createState() => _DevicesTabState();
}

class _DevicesTabState extends State<DevicesTab> {
  DeviceHub get hub => widget.hub;
  List<Room> _rooms = const [];
  StreamSubscription<List<Room>>? _roomsSub;

  bool get _canEditRooms => widget.session == null || widget.session!.isOwner;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(DeviceIcons.instance.load());
    _roomsSub ??= Services.of(context).rooms.watch().listen((r) {
      if (mounted) setState(() => _rooms = r);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _roomsSub?.cancel();
    super.dispose();
  }

  Future<void> _add() async {
    final device = await Navigator.of(
      context,
    ).push<PairedDevice>(MaterialPageRoute(builder: (_) => const AddDeviceScreen()));
    if (device == null) return;
    await hub.reloadDevice(device.id);
    // Panel szczegółów trzymał stare połączenie (np. przez chmurę) - pokazujemy nowe, z właśnie dostanym tokenem.
    final fresh = hub.controller(device.id);
    if (mounted && fresh != null) _showDetails(fresh, hub);
  }

  Future<String?> _askName(String title, {String initial = ''}) =>
      showTextInputDialog(context, title: title, initial: initial, hint: 'np. Salon', fieldKey: const Key('roomName'));

  Future<Room?> _newRoom({List<String> devices = const []}) async {
    final name = await _askName('Nowy pokój');
    if (name == null || !mounted) return null;
    final order = _rooms.isEmpty ? 0 : sortRooms(_rooms).last.order + 1;
    final room = Room(id: newRoomId(), name: name, order: order, devices: devices);
    await Services.of(context).rooms.save(room);
    return room;
  }

  Future<void> _roomMenu(Room room, String action) async {
    final store = Services.of(context).rooms;
    switch (action) {
      case 'rename':
        final name = await _askName('Nazwa pokoju', initial: room.name);
        if (name != null) await store.save(room.copyWith(name: name));
      case 'up' || 'down':
        await store.saveAll(shiftRoom(_rooms, room.id, action == 'up' ? -1 : 1));
      case 'delete':
        await store.remove(room.id);
    }
  }

  Future<void> _deviceMenu(PairedDevice d, Room? room) async {
    final paired = hub.paired.any((x) => x.id == d.id);
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text(d.name), subtitle: Text('${d.typeLabel} · ${d.id} · ${hub.accessFor(d.id).label}')),
              const Divider(height: 1),
              if (DeviceIcons.instance.canEdit)
                ListTile(
                  key: const Key('deviceIcon'),
                  leading: Icon(deviceIcon(d)),
                  title: const Text('Ikona'),
                  onTap: () => Navigator.pop(ctx, 'icon'),
                ),
              if (_canEditRooms) ...[
                for (final r in sortRooms(_rooms))
                  if (r.id != room?.id)
                    ListTile(
                      leading: const Icon(Icons.meeting_room_outlined),
                      title: Text('Przenieś do: ${r.name}'),
                      onTap: () => Navigator.pop(ctx, 'move:${r.id}'),
                    ),
                ListTile(
                  leading: const Icon(Icons.add_home_outlined),
                  title: const Text('Przenieś do nowego pokoju…'),
                  onTap: () => Navigator.pop(ctx, 'new'),
                ),
                if (room != null) ...[
                  ListTile(
                    leading: const Icon(Icons.output),
                    title: const Text('Wyjmij z pokoju'),
                    onTap: () => Navigator.pop(ctx, 'move:'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.arrow_back),
                    title: const Text('Przesuń wcześniej'),
                    onTap: () => Navigator.pop(ctx, 'left'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.arrow_forward),
                    title: const Text('Przesuń dalej'),
                    onTap: () => Navigator.pop(ctx, 'right'),
                  ),
                ],
              ],
              if (paired)
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('Usuń z telefonu'),
                  onTap: () => Navigator.pop(ctx, 'remove'),
                ),
              // Właściciel: wpis z listy domu w chmurze (też martwy - np. po resecie urządzenia).
              if (hub.canRemoveFromHome(d.id))
                ListTile(
                  key: const Key('removeFromHome'),
                  leading: const Icon(Icons.delete_forever_outlined),
                  title: const Text('Usuń z domu'),
                  subtitle: const Text('Z listy domu dla wszystkich domowników'),
                  onTap: () => Navigator.pop(ctx, 'removeHome'),
                ),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'icon') {
      final key = await pickAppIcon(context, current: DeviceIcons.instance.of(d.id), defaultKey: deviceIconKey(d.type));
      if (key != null) await DeviceIcons.instance.set(d, key);
      return;
    }
    final store = Services.of(context).rooms;
    if (action.startsWith('move:')) {
      final target = action.substring(5);
      await store.saveAll(moveDevice(_rooms, d.id, target.isEmpty ? null : target));
    } else if (action == 'new') {
      await store.saveAll(moveDevice(_rooms, d.id, null));
      await _newRoom(devices: [d.id]);
    } else if (action == 'left' || action == 'right') {
      final shifted = shiftDevice(room!, d.id, action == 'left' ? -1 : 1);
      if (shifted != null) await store.save(shifted);
    } else if (action == 'remove') {
      await hub.removeLocal(d.id);
    } else if (action == 'removeHome') {
      await _removeFromHome(d);
    }
  }

  /// „Usuń z domu”: potwierdzenie, opcjonalnie najpierw z huba (`DELETE /api/devices`, tylko w sieci domowej),
  /// potem wpisy w chmurze, token w telefonie i miejsce w pokoju.
  Future<void> _removeFromHome(PairedDevice d) async {
    final paired = hub.paired.any((x) => x.id == d.id);
    final via = d.via;
    final hubApi = via == null ? null : hub.controller(via)?.localApi;
    final hubName = via == null ? null : hub.device(via)?.name ?? via;
    final alsoHub = await showDialog<bool>(
      context: context,
      builder: (_) =>
          _RemoveFromHomeDialog(name: d.name, paired: paired, hubName: hubName, hubReachable: hubApi != null),
    );
    if (alsoHub == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final rooms = Services.of(context).rooms;
    try {
      if (alsoHub && hubApi != null) await HubApi(hubApi).deleteDevice(d.id);
      await hub.removeFromHome(d.id);
      if (_rooms.any((r) => r.devices.contains(d.id))) await rooms.saveAll(moveDevice(_rooms, d.id, null));
      messenger.showSnackBar(SnackBar(content: Text('Usunięto „${d.name}” z domu.')));
    } on ThermostatException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Nie usunięto: ${e.message}')));
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Nie usunięto: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final devices = hub.devices;
        final byId = {for (final d in devices) d.id: d};
        final sections = layoutRooms(_rooms, [for (final d in devices) d.id]);
        return Scaffold(
          appBar: AppBar(
            title: Text(widget.session?.current?.name ?? 'Urządzenia'),
            actions: [
              if (_canEditRooms)
                IconButton(
                  key: const Key('addRoom'),
                  tooltip: 'Nowy pokój',
                  icon: const Icon(Icons.add_home_outlined),
                  onPressed: _newRoom,
                ),
              if (_canEditRooms)
                IconButton(
                  key: const Key('updates'),
                  tooltip: 'Aktualizacje firmware',
                  icon: const Icon(Icons.system_update_alt),
                  onPressed: () => Navigator.of(
                    context,
                  ).push(MaterialPageRoute<void>(builder: (_) => UpdatesScreen(backend: DeviceHubUpdates(hub)))),
                ),
              if (canSetUpDevices)
                IconButton(
                  key: const Key('pcToken'),
                  tooltip: 'Wyślij token do komputera',
                  icon: const Icon(Icons.computer_outlined),
                  onPressed: () => sendTokenToComputer(context),
                ),
              AccountMenu(session: widget.session),
            ],
          ),
          body: !hub.loaded
              ? const Center(child: CircularProgressIndicator())
              : _split(
                  RefreshIndicator(
                    onRefresh: hub.load,
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
                      children: [
                        if (hub.cloudLoading) const LinearProgressIndicator(),
                        if (devices.isEmpty && !hub.cloudLoading) _Empty(onAdd: _add),
                        for (final s in sections)
                          if (s.room != null || s.deviceIds.isNotEmpty) ...[
                            _RoomHeader(
                              room: s.room,
                              onAction: s.room == null || !_canEditRooms ? null : (a) => _roomMenu(s.room!, a),
                            ),
                            if (s.deviceIds.isEmpty && _canEditRooms)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                                child: Text(
                                  'Pusty pokój - przytrzymaj kafelek urządzenia, aby go tu przenieść.',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            TileGrid(
                              children: [
                                for (final id in s.deviceIds)
                                  DeviceTile(
                                    device: byId[id]!,
                                    controller: hub.controller(id),
                                    hub: hub,
                                    onLongPress: () => _deviceMenu(byId[id]!, s.room),
                                  ),
                              ],
                            ),
                          ],
                        if (hub.cloudError != null)
                          ListTile(
                            leading: Icon(Icons.cloud_off, color: Theme.of(context).colorScheme.error),
                            title: Text(hub.cloudError!),
                            subtitle: const Text('Pociągnij w dół, aby spróbować ponownie.'),
                          ),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }

  /// Szerokie okno: lista po lewej, szczegóły wybranego urządzenia po prawej (własny stos ekranów panelu).
  /// „Dodaj urządzenie” należy do listy - w szerokim oknie nie może zasłaniać przycisków panelu szczegółów
  /// (np. „Szukaj w sieci” w urządzeniach huba).
  Widget _split(Widget content) => LayoutBuilder(
    builder: (context, box) {
      final list = Scaffold(
        body: content,
        floatingActionButton: FloatingActionButton.extended(
          heroTag: null,
          key: const Key('addDevice'),
          onPressed: _add,
          icon: const Icon(Icons.add),
          label: const Text('Dodaj urządzenie'),
        ),
      );
      if (box.maxWidth < deviceSplitMinWidth) return list;
      return Row(
        key: const Key('devicesSplit'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: deviceListWidth,
            child: DeviceDetailsScope(show: _showDetails, child: list),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Navigator(
              key: _pane,
              onGenerateInitialRoutes: (_, _) => [MaterialPageRoute<void>(builder: (_) => const _NoSelection())],
            ),
          ),
        ],
      );
    },
  );

  final _pane = GlobalKey<NavigatorState>();

  void _showDetails(DeviceController<Object?, Object?> c, DeviceHub? hub) {
    unawaited(
      _pane.currentState?.pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => deviceScreen(c, hub: hub ?? this.hub)),
        (r) => r.isFirst,
      ),
    );
  }
}

/// Od tej szerokości „Urządzenia” mają panel szczegółów obok listy.
const deviceSplitMinWidth = 1000.0;
const deviceListWidth = 460.0;

class _NoSelection extends StatelessWidget {
  const _NoSelection();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.touch_app_outlined, size: 56, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 12),
          const Text('Wybierz urządzenie z listy.'),
        ],
      ),
    ),
  );
}

class _RoomHeader extends StatelessWidget {
  const _RoomHeader({required this.room, this.onAction});

  final Room? room;
  final ValueChanged<String>? onAction;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 0, 4),
      child: Row(
        children: [
          Expanded(child: Text(room?.name ?? 'Bez pokoju', style: t.titleMedium)),
          if (onAction != null)
            PopupMenuButton<String>(
              tooltip: 'Pokój',
              onSelected: onAction,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('Zmień nazwę')),
                PopupMenuItem(value: 'up', child: Text('Przesuń wyżej')),
                PopupMenuItem(value: 'down', child: Text('Przesuń niżej')),
                PopupMenuItem(value: 'delete', child: Text('Usuń pokój')),
              ],
            ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 64, 20, 20),
      child: Column(
        children: [
          Icon(Icons.home_outlined, size: 72, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 16),
          Text('Brak urządzeń', style: t.titleLarge),
          const SizedBox(height: 8),
          Text(
            'Dodaj termostat albo inne urządzenie: nowe przez Bluetooth, '
            'a już działające w sieci domowej kodem z jego ekranu.',
            style: t.bodyMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          FilledButton.icon(onPressed: onAdd, icon: const Icon(Icons.add), label: const Text('Dodaj urządzenie')),
        ],
      ),
    );
  }
}

/// Potwierdzenie „Usuń z domu”; wynik: true = także z huba, false = tylko z domu, null = anuluj.
class _RemoveFromHomeDialog extends StatefulWidget {
  const _RemoveFromHomeDialog({required this.name, required this.paired, this.hubName, this.hubReachable = false});

  final String name;
  final bool paired;

  /// Hub, w którym jest urządzenie (`via`); null = poza hubem.
  final String? hubName;

  /// Hub w sieci domowej - można od razu usunąć urządzenie także z niego.
  final bool hubReachable;

  @override
  State<_RemoveFromHomeDialog> createState() => _RemoveFromHomeDialogState();
}

class _RemoveFromHomeDialogState extends State<_RemoveFromHomeDialog> {
  late bool _alsoHub = widget.hubReachable;

  @override
  Widget build(BuildContext context) {
    final hubName = widget.hubName;
    return AlertDialog(
      key: const Key('removeFromHomeDialog'),
      title: Text('Usunąć „${widget.name}” z domu?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Zniknie z listy urządzeń wszystkich domowników, razem z jego danymi w chmurze i powiązaniem konta '
            'urządzenia z domem. Kafelki na pulpitach pokażą brak urządzenia.',
          ),
          if (widget.paired)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Usunę je też z tego telefonu (token).'),
            ),
          if (hubName != null && widget.hubReachable)
            CheckboxListTile(
              key: const Key('removeFromHub'),
              contentPadding: EdgeInsets.zero,
              value: _alsoHub,
              onChanged: (v) => setState(() => _alsoHub = v ?? false),
              title: Text('Usuń też z huba „$hubName”'),
              subtitle: const Text('Hub przestanie nim sterować; automatyki z nim przestaną działać.'),
            ),
          if (hubName != null && !widget.hubReachable)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                key: const Key('removeHubNote'),
                'Zostaje w hubie „$hubName” - usuniesz je stamtąd na ekranie huba w sieci domowej.',
              ),
            ),
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Urządzenie, które dalej działa, dodasz potem od nowa.'),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(
          key: const Key('removeFromHomeOk'),
          style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
          onPressed: () => Navigator.pop(context, _alsoHub && widget.hubReachable),
          child: const Text('Usuń z domu'),
        ),
      ],
    );
  }
}
