// Układ strony: menu po lewej (na wąskim ekranie wysuwane), obok wybrany ekran aplikacji z własnym stosem.

import 'dart:async';

import 'package:flutter/material.dart';

import '../controllers/device_controller.dart';
import '../controllers/device_hub.dart';
import '../controllers/home_session.dart';
import '../data/calendar_store.dart';
import '../data/cloud_access.dart';
import '../data/notifications.dart';
import '../models/hub.dart';
import '../data/updates.dart';
import '../services.dart';
import '../ui/calendar_screen.dart';
import '../ui/dashboard_screen.dart';
import '../ui/devices_tab.dart';
import '../ui/hub_screen.dart';
import '../ui/members_screen.dart';
import '../ui/notifications_screen.dart';
import '../ui/site_scope.dart';
import '../ui/updates_screen.dart';
import '../ui/watch_screen.dart';
import '../ui/wide_layout.dart';
import '../ui/widget_editor.dart' show ScenePickerScreen;
import 'automations_section.dart';
import 'login_tab.dart';
import 'sonoffs_section.dart';
import 'web_automations.dart';

/// Pozycje menu; `hub` pokazuje się osobno dla każdego huba.
enum SiteSection {
  dashboard(Icons.dashboard_outlined, 'Pulpit'),
  devices(Icons.devices_other_outlined, 'Urządzenia'),
  sonoffs(Icons.electrical_services, 'Sonoffy'),
  automations(Icons.extension_outlined, 'Automatyki'),
  scenes(Icons.auto_awesome_outlined, 'Sceny'),
  calendar(Icons.event_note_outlined, 'Kalendarz'),
  notifications(Icons.notifications_outlined, 'Powiadomienia'),
  watch(Icons.watch_outlined, 'Zegarek'),
  members(Icons.group_outlined, 'Domownicy'),
  updates(Icons.system_update_alt, 'Aktualizacje'),
  hub(Icons.device_hub, 'Hub');

  const SiteSection(this.icon, this.label);

  final IconData icon;
  final String label;

  /// Tylko właściciel domu.
  bool get owner => const [sonoffs, automations, members, updates].contains(this);

  /// Ekran sam wykorzystuje całą szerokość.
  bool get wide => const [dashboard, devices, sonoffs, automations, scenes].contains(this);
}

/// Od tej szerokości menu jest stale widoczne.
const siteMenuMinWidth = 960.0;

class SiteShell extends StatefulWidget {
  const SiteShell({
    super.key,
    required this.session,
    required this.menu,
    this.initial = SiteSection.dashboard,
    this.loginTab = openLoginTab,
    this.service,
  });

  final HomeSession session;

  /// Dom i konto.
  final Widget menu;
  final SiteSection initial;
  final LoginTab Function() loginTab;

  /// Do testów: krótsze czasy.
  final WebAutomations Function(DeviceController<Object?, Object?> hub, CloudAccess cloud)? service;

  @override
  State<SiteShell> createState() => _SiteShellState();
}

class _SiteShellState extends State<SiteShell> {
  final _scaffold = GlobalKey<ScaffoldState>();
  final _depth = _Depth();
  var _nav = GlobalKey<NavigatorState>();
  DeviceHub? _hub;
  late var _at = (section: widget.initial, hub: null as String?);

  Stream<List<HubNotification>>? _notes;
  int _seen = 0;

  String get _homeId => widget.session.current!.id;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hub != null) return;
    final s = Services.of(context);
    _hub = DeviceHub(
      store: s.store,
      manager: s.manager,
      cloud: s.cloud,
      home: widget.session.current,
      repo: widget.session.repo,
      sceneStore: s.scenes,
    )..start();
    _notes = watchNotifications(s.cloud.store, _homeId).asBroadcastStream();
    notificationsSeen(_homeId).then((v) {
      if (mounted) setState(() => _seen = v);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _hub?.dispose();
    super.dispose();
  }

  /// Zamyka otwarte ekrany po kolei, żeby każdy mógł zapytać o niezapisane zmiany; false = użytkownik zostaje.
  Future<bool> _leave() async {
    while (_depth.value > 1) {
      final before = _depth.value;
      await _nav.currentState?.maybePop();
      if (_depth.value >= before) return false;
    }
    return true;
  }

  Future<void> _open(SiteSection section, [String? hub]) async {
    _scaffold.currentState?.closeDrawer();
    if (!await _leave() || !mounted) return;
    if (_at == (section: section, hub: hub)) return;
    setState(() {
      _at = (section: section, hub: hub);
      _nav = GlobalKey();
      _depth.value = 0;
    });
  }

  Widget _screen(DeviceHub hub) {
    final cloud = hub.cloud, session = widget.session;
    return switch (_at.section) {
      SiteSection.dashboard => DashboardScreen(hub: hub, session: session),
      SiteSection.devices => DevicesTab(hub: hub, session: session),
      SiteSection.sonoffs => SonoffsSection(hub: hub, homeId: _homeId, loginTab: widget.loginTab),
      SiteSection.automations => AutomationsSection(hub: hub, home: session.current!, service: widget.service),
      SiteSection.scenes => ScenePickerScreen(hub: hub, pick: false),
      SiteSection.calendar => CalendarScreen(store: CalendarStore(cloud.store, _homeId)),
      SiteSection.notifications => StreamBuilder<List<HubNotification>>(
        stream: watchNotifications(cloud.store, _homeId),
        builder: (context, snap) {
          final items = snap.data ?? const <HubNotification>[];
          final latest = items.isEmpty ? 0 : items.first.ts;
          if (latest > _seen) {
            _seen = latest;
            unawaited(markNotificationsSeen(_homeId, latest).catchError((_) {}));
          }
          return NotificationsScreen(items: items);
        },
      ),
      SiteSection.watch => WatchScreen(hub: hub),
      SiteSection.members => MembersScreen(hub: hub, session: session),
      SiteSection.updates => UpdatesScreen(backend: DeviceHubUpdates(hub)),
      SiteSection.hub => ListenableBuilder(
        listenable: hub,
        builder: (context, _) {
          final c = _at.hub == null ? hub.hubs.firstOrNull : hub.controller(_at.hub!);
          return c == null
              ? const Scaffold(body: Center(child: CircularProgressIndicator()))
              : HubScreen(controller: c, hub: hub);
        },
      ),
    };
  }

  Widget _tile(SiteSection s, {String? hub, String? label, int badge = 0}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
    child: ListTile(
      key: Key(hub == null ? 'site-${s.name}' : 'site-hub-$hub'),
      dense: true,
      shape: const StadiumBorder(),
      selected: _at == (section: s, hub: hub),
      selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
      selectedColor: Theme.of(context).colorScheme.onSecondaryContainer,
      leading: Icon(s.icon),
      title: Text(label ?? s.label, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: badge > 0 ? Badge(label: Text('$badge')) : null,
      onTap: () => unawaited(_open(s, hub)),
    ),
  );

  Widget _menu(DeviceHub hub) {
    final cs = Theme.of(context).colorScheme, owner = widget.session.isOwner;
    return Material(
      color: cs.surfaceContainerLow,
      child: SafeArea(
        child: ListenableBuilder(
          listenable: hub,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
                child: Row(
                  children: [
                    Icon(Icons.home_outlined, color: cs.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.session.current!.name,
                        key: const Key('siteHome'),
                        style: Theme.of(context).textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    widget.menu,
                  ],
                ),
              ),
              for (final s in SiteSection.values)
                if (s == SiteSection.hub) ...[
                  for (final c in hub.hubs)
                    if (c.canConfig) _tile(s, hub: c.device.id, label: hub.hubs.length > 1 ? c.device.name : null),
                ] else if (!s.owner || owner)
                  if (s == SiteSection.notifications)
                    StreamBuilder<List<HubNotification>>(
                      stream: _notes,
                      builder: (_, snap) => _tile(s, badge: snap.data?.where((n) => n.ts > _seen).length ?? 0),
                    )
                  else
                    _tile(s),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hub = _hub!;
    final wide = MediaQuery.sizeOf(context).width >= siteMenuMinWidth;
    final content = NavigatorPopHandler(
      onPopWithResult: (_) => _nav.currentState?.maybePop(),
      child: ClipRect(
        child: Navigator(
          key: _nav,
          observers: [_depth],
          onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => _screen(hub)),
        ),
      ),
    );
    return SiteScope(
      child: Scaffold(
        key: _scaffold,
        drawer: wide ? null : Drawer(child: _menu(hub)),
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide) ...[SizedBox(width: 248, child: _menu(hub)), const VerticalDivider(width: 1)],
            Expanded(
              child: Column(
                children: [
                  if (!wide)
                    Material(
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
                      child: SafeArea(
                        bottom: false,
                        child: Row(
                          children: [
                            IconButton(
                              key: const Key('siteMenu'),
                              tooltip: 'Menu',
                              icon: const Icon(Icons.menu),
                              onPressed: () => _scaffold.currentState?.openDrawer(),
                            ),
                            Expanded(child: Text(widget.session.current!.name, overflow: TextOverflow.ellipsis)),
                          ],
                        ),
                      ),
                    ),
                  Expanded(child: _at.section.wide ? content : WideLimit(maxWidth: 960, child: content)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ile ekranów jest otwartych w treści.
class _Depth extends NavigatorObserver {
  int value = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => value++;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => value--;

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => value--;
}
