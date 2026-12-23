// Strona WWW: logowanie, dom i działy (Sonoffy, automatyzacje). Rozmawia tylko z bazą w chmurze.

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_shell.dart';
import '../controllers/device_controller.dart';
import '../controllers/device_hub.dart';
import '../controllers/home_session.dart';
import '../data/cloud_access.dart';
import '../data/cloud_connection.dart';
import '../data/connection_manager.dart';
import '../data/dashboard_store.dart';
import '../data/device_store.dart';
import '../data/discovery.dart';
import '../data/home_repository.dart';
import '../data/rule_acks.dart';
import '../data/scene_store.dart';
import '../models/home.dart';
import '../models/hub.dart';
import '../ui/automations_screen.dart';
import '../ui/sync_card.dart';
import 'login_tab.dart';
import 'sonoff_hub.dart';
import 'web_automations.dart';
import 'web_home.dart';
import 'web_page.dart';
import 'web_sonoff_screen.dart';
import 'web_sonoffs.dart';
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

class HomeWebApp extends StatefulWidget {
  const HomeWebApp({super.key, required this.account, this.data, this.service, this.loginTab});

  /// null = strona zbudowana bez konfiguracji Firebase.
  final WebAccount? account;
  final BrowserData? data;

  /// Do testów: krótsze czasy.
  final WebAutomations Function(DeviceController<Object?, Object?> hub, CloudAccess cloud)? service;

  /// Do testów i podglądu: udawane logowanie eWeLink zamiast prawdziwej karty.
  final LoginTab Function()? loginTab;

  @override
  State<HomeWebApp> createState() => _HomeWebAppState();
}

class _HomeWebAppState extends State<HomeWebApp> {
  late final BrowserData _data = widget.data ?? BrowserData();
  late final Stream<String?>? _user = widget.account?.user;
  String? _uid;
  CloudAccess? _cloud;

  @override
  Widget build(BuildContext context) => AppShell(
    title: 'HomeAutomation',
    home: _user == null
        ? const _Notice(text: 'Ta strona została zbudowana bez konfiguracji Firebase, więc nie ma jak się zalogować.')
        : StreamBuilder<String?>(
            stream: _user,
            builder: (context, snap) {
              if (snap.connectionState == ConnectionState.waiting) return const _Busy();
              final uid = snap.data;
              if (uid == null) {
                _uid = null;
                return widget.account!.login();
              }
              if (uid != _uid) {
                _uid = uid;
                _cloud = widget.account!.access();
              }
              return _HomeGate(
                key: ValueKey(uid),
                cloud: _cloud!,
                data: _data,
                service: widget.service,
                loginTab: widget.loginTab,
                signOut: widget.account!.signOut,
              );
            },
          ),
  );
}

class _Busy extends StatelessWidget {
  const _Busy();

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: CircularProgressIndicator()));
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.title, this.actions = const [], this.retry});

  final String text;
  final Widget? title;
  final List<Widget> actions;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: title ?? const Text('HomeAutomation'), actions: actions),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(text, textAlign: TextAlign.center),
              if (retry != null) ...[
                const SizedBox(height: 16),
                FilledButton(onPressed: retry, child: const Text('Ponów')),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

/// Domy konta; jest dom → jego działy.
class _HomeGate extends StatefulWidget {
  const _HomeGate({
    super.key,
    required this.cloud,
    required this.data,
    required this.signOut,
    this.service,
    this.loginTab,
  });

  final CloudAccess cloud;
  final BrowserData data;
  final Future<void> Function() signOut;
  final WebAutomations Function(DeviceController<Object?, Object?> hub, CloudAccess cloud)? service;
  final LoginTab Function()? loginTab;

  @override
  State<_HomeGate> createState() => _HomeGateState();
}

class _HomeGateState extends State<_HomeGate> {
  late final HomeSession _session = HomeSession(
    repo: HomeRepository(store: widget.cloud.store, uid: widget.cloud.uid!, email: widget.cloud.email ?? ''),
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
      PopupMenuItem(key: const Key('webSignOut'), value: () => unawaited(_signOut()), child: const Text('Wyloguj')),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _session,
    builder: (context, _) {
      final s = _session, home = s.current;
      if (s.loading) return const _Busy();
      if (s.error != null && s.homes.isEmpty) return _Notice(text: s.error!, actions: [_menu()], retry: s.load);
      if (home == null) {
        return _Notice(
          text: 'To konto nie ma jeszcze domu. Załóż go albo dołącz kodem w aplikacji HomeAutomation.',
          actions: [_menu()],
          retry: s.load,
        );
      }
      final title = Text('HomeAutomation · ${home.name}');
      if (!s.isOwner) {
        return _Notice(
          title: title,
          text: 'Ustawienia domu „${home.name}” przez internet zmienia tylko jego właściciel.',
          actions: [_menu()],
        );
      }
      return _HomeSections(
        key: ValueKey(home.id),
        cloud: widget.cloud,
        home: home,
        title: title,
        menu: _menu(),
        service: widget.service,
        loginTab: widget.loginTab,
      );
    },
  );
}

/// W przeglądarce nie ma sieci domowej: bez wykrywania urządzeń i bez zapisanych tokenów zostaje sama chmura.
class _NoDiscovery extends ThermostatDiscovery {
  @override
  Stream<List<DiscoveredThermostat>> watch() => const Stream.empty();
}

class _HomeSections extends StatefulWidget {
  const _HomeSections({
    super.key,
    required this.cloud,
    required this.home,
    required this.title,
    required this.menu,
    this.service,
    this.loginTab,
  });

  final CloudAccess cloud;
  final Home home;
  final Widget title;
  final Widget menu;
  final WebAutomations Function(DeviceController<Object?, Object?> hub, CloudAccess cloud)? service;
  final LoginTab Function()? loginTab;

  @override
  State<_HomeSections> createState() => _HomeSectionsState();
}

class _HomeSectionsState extends State<_HomeSections> {
  late final DeviceHub _hub;
  final _nav = GlobalKey<NavigatorState>();
  WebAutomations? _service;
  WebSonoffs? _sonoffs;
  WebSection? _open;

  @override
  void initState() {
    super.initState();
    final store = MemoryDeviceStore();
    _hub = DeviceHub(
      store: store,
      manager: ConnectionManager(store: store, discovery: _NoDiscovery(), cloud: widget.cloud),
      cloud: widget.cloud,
      home: widget.home,
      sceneStore: CloudSceneStore(widget.cloud.store, cache: MemoryTextCache()),
    )..start();
  }

  @override
  void dispose() {
    _service?.dispose();
    _sonoffs?.dispose();
    _hub.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _hub,
    builder: (context, _) {
      final hub = _hub.hubs.firstOrNull;
      // Lista bloków huba przychodzi z jego stanem, więc czekamy na pierwszą odpowiedź. Później już nie: ponowne
      // wczytanie listy albo zerwane połączenie zamknęłoby otwarty ekran w połowie pracy.
      final started = hub != null && _service != null;
      if (started) return _sections(hub);
      if (!_hub.loaded || _hub.cloudLoading || hub?.phase == ConnectPhase.connecting) return const _Busy();
      if (hub == null) {
        final failed = _hub.cloudError;
        return _Notice(
          title: widget.title,
          text:
              failed ??
              'W tym domu nie ma huba, a to on obsługuje Sonoffy i automatyzacje. Dodaj go w aplikacji HomeAutomation.',
          actions: [widget.menu],
          retry: failed == null ? null : _hub.load,
        );
      }
      return _sections(hub);
    },
  );

  Widget _sections(DeviceController<Object?, Object?> hub) {
    final service = _service ??=
        widget.service?.call(hub, widget.cloud) ??
        WebAutomations(hub: hub, store: widget.cloud.store, homeId: widget.home.id);
    final sonoffs = _sonoffs ??= WebSonoffs(
      devices: _hub,
      hub: hub,
      cloud: widget.cloud,
      api: CloudSonoffHub(hub: hub, store: widget.cloud.store, homeId: widget.home.id),
      loginTab: widget.loginTab ?? openLoginTab,
    );
    final sections = [
      WebSection(
        id: 'sonoffs',
        title: 'Sonoffy',
        description: 'Dodawanie z konta eWeLink, nazwy, pokoje i przełączniki.',
        icon: Icons.electrical_services,
        listen: sonoffs,
        status: () => _sonoffStatus(sonoffs.items),
        build: (_) => SonoffScreen(service: sonoffs, actions: [widget.menu]),
      ),
      WebSection(
        id: 'automations',
        title: 'Automatyzacje',
        description: 'Co dzieje się samo: światła, godziny i czujniki, układane z puzli.',
        icon: Icons.extension_outlined,
        build: (_) => AutomationsScreen(
          hub: _hub,
          controller: hub,
          service: service,
          blocksOnly: true,
          title: const Text('Automatyzacje'),
          banner: HubBanner(hub: hub, service: service),
          actions: [widget.menu],
          refresh: service.settled,
        ),
      ),
    ];
    final open = sections.where((s) => s.id == _open?.id).firstOrNull;
    // Osobny nawigator: zmiana domu i wylogowanie zamykają wszystkie jego ekrany naraz.
    return NavigatorPopHandler(
      onPopWithResult: (_) => unawaited(_nav.currentState!.maybePop()),
      child: Navigator(
        key: _nav,
        pages: [
          MaterialPage(
            key: const ValueKey('start'),
            child: WebHomePage(
              title: widget.title,
              actions: [widget.menu],
              banner: _HubLine(hub: hub),
              sections: sections,
              open: (s) => setState(() => _open = s),
            ),
          ),
          if (open != null)
            MaterialPage(
              key: ValueKey(open.id),
              child: Builder(builder: open.build),
            ),
        ],
        onDidRemovePage: (page) {
          if (page.key == ValueKey(_open?.id)) setState(() => _open = null);
        },
      ),
    );
  }

  static String _sonoffStatus(List<Sonoff> items) {
    if (items.isEmpty) return 'Żaden nie jest jeszcze dodany';
    final bad = items.where((s) => s.badKey).length;
    final off = items.where((s) => !s.online && !s.badKey && !s.waiting).length;
    return ['Dodane: ${items.length}', if (off > 0) 'offline: $off', if (bad > 0) 'zły klucz: $bad'].join(', ');
  }
}

/// Na stronie startowej: czy hub jest w internecie.
class _HubLine extends StatelessWidget {
  const _HubLine({required this.hub});

  final DeviceController<Object?, Object?> hub;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: hub,
    builder: (context, _) => hub.live
        ? const WebNote('Hub jest online.', key: Key('webHubLine'), icon: Icons.cloud_done_outlined)
        : WebNote(
            'Hub jest offline.${HubBanner.lastSeen(hub)} Zmiany w automatyzacjach poczekają, a Sonoffów na razie nie '
            'da się dodać ani przełączyć.',
            key: const Key('webHubLine'),
            icon: Icons.cloud_off_outlined,
          ),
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

  static String lastSeen(DeviceController<Object?, Object?> hub) {
    final c = hub.connection;
    return _ago(c is CloudConnection ? c.lastSeen : null);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([hub, service.note]),
    builder: (context, _) {
      final cs = Theme.of(context).colorScheme;
      final failed = hub.phase == ConnectPhase.failed, live = hub.live;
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
                  : 'Zmiany poczekają w chmurze, aż wróci.${lastSeen(hub)}',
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
                'Pominął je z powodu błędu albo jeszcze ich nie pobrał. Które i dlaczego, pokaże aplikacja w domu. '
                'Każdy stos liczy się osobno.',
              ),
            ),
        ],
      );
    },
  );
}
