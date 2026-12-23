// Klawisz panelu, który wysyła sygnał dla automatyk (SmartTermostatOLED docs/PANEL-PRZYCISKI-WF43.md pkt 5.4 i 5.6):
// czy panel i hub to umieją, które automatyki słuchają i kto jeszcze wysyła ten sam sygnał.

import 'dart:async';

import 'package:flutter/material.dart';

import '../blocks/block_automation.dart' show groupRules;
import '../blocks/block_catalog.dart' show signalPanels;
import '../controllers/device_controller.dart';
import '../controllers/device_hub.dart';
import '../data/automation_store.dart';
import '../data/device_store.dart';
import '../models/describe.dart';
import '../models/hub.dart';
import '../models/panel.dart';
import '../models/signals.dart';
import '../services.dart';
import 'automations_screen.dart' show describeTrigger, openRuleEditor;
import 'signal_dialog.dart';

/// Hub, który wykonuje klawisze panelu [panel]; bez `via` pierwszy w domu.
DeviceController<Object?, Object?>? _hubOf(DeviceHub hub, PairedDevice panel) =>
    panel.via == null ? hub.hubs.firstOrNull : hub.controller(panel.via!);

/// Reguły huba, sceny i klawisze paneli potrzebne przy klawiszu „Automatyka”.
class PanelSignals extends ChangeNotifier {
  PanelSignals(BuildContext context, this.hub, this.panel) {
    final h = _hubOf(hub, panel.device);
    final cloud = context.dependOnInheritedWidgetOfExactType<Services>()?.cloud;
    final online = cloud != null && cloud.available;
    service = h == null ? null : HubAutomations(hub: h, store: online ? cloud.store : null, homeId: cloud?.homeId);
    unawaited(_load());
  }

  final DeviceHub hub;
  final DeviceController<Object?, Object?> panel;
  late final HubAutomations? service;
  DeviceDescription? _description;
  AutomationsInfo? _info;
  bool _disposed = false;

  /// Reguł nie dało się wczytać.
  bool failed = false;

  bool get _panelCan => _description?.keyActions.contains('event') ?? false;

  /// Panel umie wysłać sygnał, a hub go rozumie.
  bool get supported => _panelCan && {...?_info?.blocks, ...hubBlocks(service?.hub.stateJson)}.contains('event');

  /// Wolno układać automatyki.
  bool get canCompose => service?.hub.canConfig ?? false;

  SignalBook get book => SignalBook(rules: _info?.items, scenes: hub.scenes, panels: signalPanels(hub));

  Future<void> _load() async {
    _description = await panel.description();
    if (_disposed) return;
    notifyListeners();
    // Klawisz z sygnałem pokazuje, kto słucha, także gdy panel nie odpowiada.
    final used = PanelConfig.fromJson(
      panel.config is Map ? (panel.config! as Map).cast<String, dynamic>() : null,
    ).pages.any((p) => p.buttons.any((b) => (b.press?.isEvent ?? false) || (b.hold?.isEvent ?? false)));
    if (_panelCan || used) await reload();
  }

  Future<void> reload() async {
    final s = service;
    if (s == null) return;
    try {
      _info = await s.load().timeout(const Duration(seconds: 15));
      failed = false;
    } on Object {
      failed = _info == null;
    }
    if (!_disposed) notifyListeners();
  }

  /// Edytor automatyki [stacks] albo nowej, z gotowym „Kiedy” na sygnał [signal].
  Future<void> openRule(BuildContext context, {List<Automation> stacks = const [], String? signal}) async {
    await openRuleEditor(
      context,
      hub: hub,
      service: service!,
      stacks: stacks,
      start: signal == null ? null : {'event': signal},
      info: _info,
    );
    if (!_disposed) await reload();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Wybór sygnału na ekranie „Akcja naciśnięcia”: lista nazw, automatyki, które słuchają, i pozostali nadawcy.
class PanelSignalPicker extends StatelessWidget {
  const PanelSignalPicker({
    super.key,
    required this.signals,
    required this.selected,
    required this.added,
    required this.isSelf,
    required this.onPick,
    required this.onAdd,
    required this.onCompose,
  });

  final PanelSignals signals;
  final String? selected;

  /// Nazwy wpisane przed chwilą, jeszcze nigdzie niezapisane.
  final Set<String> added;

  /// Właśnie ustawiany klawisz.
  final bool Function(SignalSender s) isSelf;
  final ValueChanged<String> onPick;
  final ValueChanged<String> onAdd;

  /// Zapisz klawisz i ułóż automatykę dla wybranego sygnału.
  final VoidCallback onCompose;

  /// „włączona · rusza też o 20:00”.
  String _ruleText(List<Automation> stacks) {
    final others = [
      for (final a in stacks)
        for (final w in a.when)
          if (w['event'] != selected) describeTrigger(signals.hub, w),
    ];
    return [
      stacks.any((a) => a.enabled) ? 'włączona' : 'wyłączona',
      if (others.isNotEmpty)
        'rusza też${RegExp(r'^(o|po|gdy) ').hasMatch(others.first) ? '' : ':'} ${others.join(', ')}',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: signals,
    builder: (context, _) {
      final theme = Theme.of(context), t = theme.textTheme, cs = theme.colorScheme;
      final amber = theme.brightness == Brightness.dark ? const Color(0xFFFFB74D) : const Color(0xFF8A5000);
      final book = signals.book, name = selected;
      final names = {...book.names, ...added, ?name}.sorted();
      final rules = name == null ? const <List<Automation>>[] : groupRules(book.listeners(name));
      final others = [
        for (final s in name == null ? const <SignalSender>[] : book.senders(name))
          if (!isSelf(s)) s,
      ];
      Widget head(String s) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
        child: Text(s, style: t.titleSmall?.copyWith(color: cs.primary)),
      );
      Widget? sub(String n) {
        final l = book.listening(n);
        final fresh = added.contains(n) && !book.names.contains(n);
        if (l == null && !fresh) return null;
        return Text(
          [if (fresh) 'nowy', ?l?.text].join(' · '),
          style: l?.none ?? false ? TextStyle(color: amber) : null,
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 12, 4, 0),
            child: Text('Klawisz wysyła sygnał. Rusza każda automatyka, która na niego czeka.'),
          ),
          head('Sygnał'),
          Card(
            child: RadioGroup<String>(
              groupValue: name,
              onChanged: (v) => v == null ? null : onPick(v),
              child: Column(
                children: [
                  for (final n in names)
                    RadioListTile<String>(key: Key('panelSignal-$n'), value: n, title: Text(n), subtitle: sub(n)),
                  ListTile(
                    key: const Key('panelSignalNew'),
                    leading: Icon(Icons.add, color: cs.primary),
                    title: Text('Nowy sygnał', style: TextStyle(color: cs.primary)),
                    onTap: () async {
                      final v = await askNewSignal(
                        context,
                        names,
                        hint: 'Tę samą nazwę wybierzesz potem w bloku „Kiedy przyjdzie sygnał”.',
                      );
                      if (v != null) names.contains(v) ? onPick(v) : onAdd(v);
                    },
                  ),
                ],
              ),
            ),
          ),
          if (signals.failed)
            const Padding(
              padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Text('Nie udało się wczytać automatyk, więc nie widać, które czekają na sygnał.'),
            ),
          if (name != null && rules.isNotEmpty) ...[
            head('Automatyki, które słuchają „$name”'),
            Card(
              child: Column(
                children: [
                  for (final stacks in rules)
                    ListTile(
                      key: Key('panelRule-${stacks.first.id}'),
                      title: Text(stacks.first.name),
                      subtitle: Text(_ruleText(stacks)),
                      trailing: signals.canCompose ? const Icon(Icons.chevron_right) : null,
                      onTap: signals.canCompose
                          ? () => signals.openRule(
                              context,
                              // Cała automatyka, nie tylko stosy z tym sygnałem.
                              stacks: groupRules(book.rules!).firstWhere((l) => l.any((a) => a.id == stacks.first.id)),
                            )
                          : null,
                    ),
                  if (signals.canCompose)
                    ListTile(
                      key: const Key('panelCompose'),
                      leading: Icon(Icons.add, color: cs.primary),
                      title: Text('Ułóż automatykę dla „$name”', style: TextStyle(color: cs.primary)),
                      onTap: onCompose,
                    ),
                ],
              ),
            ),
          ],
          if (name != null && rules.isEmpty && book.rules != null) ...[
            const SizedBox(height: 12),
            Card(
              key: const Key('panelNoRule'),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('„$name” jeszcze nic nie uruchamia', style: t.titleMedium),
                    const SizedBox(height: 4),
                    const Text('Do tego czasu na panelu będzie „brak automatyki”.'),
                    if (signals.canCompose) ...[
                      const SizedBox(height: 12),
                      FilledButton.tonalIcon(
                        key: const Key('panelCompose'),
                        onPressed: onCompose,
                        icon: const Icon(Icons.extension_outlined),
                        label: const Text('Ułóż automatykę'),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Otworzy się edytor z gotowym blokiem „Kiedy”. Klawisz zapisze się przed przejściem.',
                        style: t.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
          if (others.isNotEmpty) ...[
            head('Ten sygnał wysyłają też'),
            Card(
              child: Column(
                children: [
                  for (final s in others)
                    ListTile(
                      dense: true,
                      title: Text(s.name),
                      subtitle: Text(switch (s.kind) {
                        SenderKind.key => '${s.keyName} · ${s.hold ? 'przytrzymanie' : 'krótkie naciśnięcie'}',
                        SenderKind.rule => s.enabled ? 'automatyka' : 'wyłączona automatyka',
                        SenderKind.scene => 'scena',
                      }),
                    ),
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}
