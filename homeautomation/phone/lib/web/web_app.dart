// Strona WWW: cała aplikacja w przeglądarce. Rozmawia tylko z bazą w chmurze; hub wykonuje zaszyfrowane wywołania
// właściciela (API.md pkt 11a).

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_shell.dart';
import '../controllers/device_controller.dart';
import '../controllers/home_session.dart';
import '../data/cloud_access.dart';
import '../data/connection_manager.dart';
import '../data/dashboard_store.dart';
import '../data/device_store.dart';
import '../data/discovery.dart';
import '../data/home_repository.dart';
import '../data/pairing.dart';
import '../data/room_store.dart';
import '../data/scene_store.dart';
import '../provisioning/ble_transport.dart';
import '../services.dart';
import '../ui/account_menu.dart';
import '../ui/onboarding_screen.dart';
import '../ui/widgets.dart';
import 'notice.dart';
import 'login_tab.dart';
import 'site_shell.dart';
import 'web_automations.dart';
import 'web_store.dart';

/// Konto na stronie; w podglądzie na przykładowym domu podstawia się własne.
abstract class WebAccount {
  /// uid zalogowanego, null = nikt; pierwsza wartość przychodzi po odczytaniu zapisanej sesji.
  Stream<String?> get user;

  /// Nowy obiekt dla każdego zalogowania.
  CloudAccess access();

  Future<void> signOut();

  Widget login();
}

class HomeSite extends StatefulWidget {
  const HomeSite({
    super.key,
    required this.account,
    this.data,
    this.service,
    this.initial = SiteSection.dashboard,
    this.loginTab = openLoginTab,
  });

  /// null = strona zbudowana bez konfiguracji Firebase.
  final WebAccount? account;
  final BrowserData? data;
  final SiteSection initial;

  /// Karta z logowaniem eWeLink; w podglądzie i testach udawana.
  final LoginTab Function() loginTab;

  /// Do testów: krótsze czasy.
  final WebAutomations Function(DeviceController<Object?, Object?> hub, CloudAccess cloud)? service;

  @override
  State<HomeSite> createState() => _HomeSiteState();
}

class _HomeSiteState extends State<HomeSite> {
  late final BrowserData _data = widget.data ?? BrowserData();
  late final Stream<String?>? _user = widget.account?.user;
  String? _uid;
  CloudAccess? _cloud;

  /// Usługi stoją nad nawigatorem, żeby widziały je też okna dialogowe.
  Widget _signedIn(String uid) {
    final cloud = _cloud!, store = MemoryDeviceStore();
    final discovery = _NoDiscovery();
    return Services(
      key: ValueKey(uid),
      store: store,
      discovery: discovery,
      manager: ConnectionManager(store: store, discovery: discovery, cloud: cloud),
      pairing: PairingService(store: store, idToken: cloud.idToken),
      cloud: cloud,
      provisioning: BleProvisioningBackend(),
      rooms: AccountRoomStore(cloud),
      dashboards: AccountDashboardStore(cloud),
      scenes: AccountSceneStore(cloud),
      child: AppShell(
        home: _HomeGate(
          cloud: cloud,
          data: _data,
          initial: widget.initial,
          loginTab: widget.loginTab,
          service: widget.service,
          signOut: widget.account!.signOut,
        ),
      ),
    );
  }

  Widget? _site;

  @override
  Widget build(BuildContext context) => _user == null
      ? const AppShell(
          home: Notice(text: 'Ta strona została zbudowana bez konfiguracji Firebase, więc nie ma jak się zalogować.'),
        )
      : StreamBuilder<String?>(
          stream: _user,
          builder: (context, snap) {
            if (snap.connectionState == ConnectionState.waiting) return const AppShell(home: Busy());
            final uid = snap.data;
            if (uid == null) {
              _uid = null;
              _site = null;
              return AppShell(home: widget.account!.login());
            }
            if (uid != _uid) {
              _uid = uid;
              _cloud = widget.account!.access();
              _site = _signedIn(uid);
            }
            return _site!;
          },
        );
}

/// W przeglądarce nie ma sieci domowej: bez wykrywania urządzeń i bez zapisanych tokenów zostaje sama chmura.
class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredThermostat>> watch() => const Stream.empty();
}

/// Domy konta; jest dom → menu i ekrany.
class _HomeGate extends StatefulWidget {
  const _HomeGate({
    required this.cloud,
    required this.data,
    required this.signOut,
    required this.initial,
    required this.loginTab,
    this.service,
  });

  final CloudAccess cloud;
  final BrowserData data;
  final SiteSection initial;
  final LoginTab Function() loginTab;
  final Future<void> Function() signOut;
  final WebAutomations Function(DeviceController<Object?, Object?> hub, CloudAccess cloud)? service;

  @override
  State<_HomeGate> createState() => _HomeGateState();
}

class _HomeGateState extends State<_HomeGate> {
  late final HomeSession _session = HomeSession(
    repo: HomeRepository(
      store: widget.cloud.store,
      uid: widget.cloud.uid!,
      email: widget.cloud.email ?? '',
      name: widget.cloud.displayName ?? '',
    ),
    cloud: widget.cloud,
  )..load();

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  Future<void> _signOut() async {
    final data = widget.data, signOut = widget.signOut;
    final n = await data.drafts();
    if (!mounted) return;
    if (n > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Wylogować i usunąć szkice?'),
          content: Text(
            'W tej przeglądarce są niezapisane szkice albo bloki odłożone na bok (automatyki: $n). Wylogowanie je usunie. '
            'Automatyki zapisane w chmurze zostają.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Anuluj')),
            FilledButton(
              key: const Key('webSignOutAnyway'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Wyloguj i usuń szkice'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    // Najpierw koniec sesji: ekran domu znika i nic już nie dopisze do pamięci przeglądarki.
    await signOut();
    await data.clear();
  }

  Future<void> _rename() async {
    final name = await showTextInputDialog(context, title: 'Nazwa domu', initial: _session.current?.name ?? '');
    if (name != null) await _session.rename(name);
  }

  Future<void> _leaveHome() async {
    if (await confirmLeaveHome(context, _session.current?.name ?? '')) await _session.leave();
  }

  Widget _menu() => PopupMenuButton<VoidCallback>(
    key: const Key('webAccount'),
    tooltip: 'Dom i konto',
    icon: const Icon(Icons.account_circle_outlined),
    onSelected: (f) => f(),
    itemBuilder: (_) => [
      PopupMenuItem(enabled: false, child: Text(widget.cloud.email ?? 'Konto')),
      const PopupMenuDivider(),
      if (_session.homes.length > 1) ...[
        for (final h in _session.homes)
          CheckedPopupMenuItem(
            key: Key('webHome-${h.id}'),
            value: () => unawaited(_session.switchTo(h)),
            checked: h.id == _session.current?.id,
            child: Text(h.name),
          ),
        const PopupMenuDivider(),
      ],
      if (_session.isOwner) PopupMenuItem(value: () => unawaited(_rename()), child: const Text('Zmień nazwę domu')),
      if (_session.current != null && !_session.isOwner)
        PopupMenuItem(value: () => unawaited(_leaveHome()), child: const Text('Opuść ten dom')),
      PopupMenuItem(
        value: () => unawaited(
          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => OnboardingScreen(session: _session))),
        ),
        child: const Text('Nowy dom / dołącz kodem'),
      ),
      const PopupMenuDivider(),
      PopupMenuItem(key: const Key('webSignOut'), value: () => unawaited(_signOut()), child: const Text('Wyloguj')),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final s = _session, home = s.current;
      if (s.loading) return const Busy();
      if (s.error != null && s.homes.isEmpty) return Notice(text: s.error!, actions: [_menu()], retry: s.load);
      if (home == null) return OnboardingScreen(session: s);
      return SiteShell(
        key: ValueKey(home.id),
        session: s,
        menu: _menu(),
        initial: widget.initial,
        loginTab: widget.loginTab,
        service: widget.service,
      );
    },
  );
}
