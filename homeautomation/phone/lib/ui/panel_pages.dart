// Panel ścienny z przyciskami `panel` (SmartTermostatOLED docs/PANEL-PRZYCISKI-WF43.md pkt 5.4-5.6, makiety
// nodes/panel/makiety/aplikacja): sekcja na ekranie urządzenia (strony i ustawienia panelu), strona z przodem panelu
// i listą klawiszy, ustawienia klawisza, wybór akcji (urządzenie z punktem i trybem, scena albo sygnał dla automatyk)
// i wybór punktu.
// Akcje wykonuje hub (0.3.60): toggle / next / +N zamienia na wartości, więc zapisujemy je tak, jak w przykładzie
// docs/panel-config-przyklad.json.

import 'package:flutter/material.dart';

import '../controllers/device_controller.dart';
import '../controllers/device_hub.dart';
import '../controllers/field_errors.dart';
import '../data/device_store.dart';
import '../models/describe.dart';
import '../models/device_type.dart';
import '../models/home.dart';
import '../models/json_utils.dart';
import '../models/panel.dart';
import '../models/signals.dart';
import 'panel_signals.dart';
import 'panel_tile.dart';
import 'widget_editor.dart' show pointsOf;
import 'widgets.dart';

// ------------------------------------------------------------ pomocnicze

/// Jedna linijka na kafelek listy: „3 strony · główna Salon”.
String panelSummary(Object? config) {
  final cfg = PanelConfig.fromJson(config is Map ? config.cast<String, dynamic>() : null);
  if (cfg.pages.isEmpty) return 'Panel z przyciskami · bez stron';
  final n = cfg.pages.length;
  final word = n == 1 ? 'strona' : (n < 5 ? 'strony' : 'stron');
  return '$n $word · główna ${cfg.pages[cfg.homeIndex].title}';
}

PanelConfig panelConfigOf(DeviceController<Object?, Object?> c) =>
    PanelConfig.fromJson(c.config is Map ? (c.config! as Map).cast<String, dynamic>() : null);

/// Wygląd kafli, którego teraz używa panel: ze State, a bez niego z Config; null = panel ma jeden wygląd.
String? panelLookKey(DeviceController<Object?, Object?> c) => switch (c.stateJson?['look']) {
  final String s => s,
  _ => panelConfigOf(c).look,
};

/// Wygląd do rysowania; nieznany jak domyślny.
PanelLook panelLookOf(DeviceController<Object?, Object?> c) => PanelLook.of(panelLookKey(c)) ?? PanelLook.keys;

/// Zapis stron: sprawdzenie limitów, Set `pages`; true = zapisane.
Future<bool> savePanelPages(BuildContext context, DeviceController<Object?, Object?> c, List<PanelPage> pages) async {
  final problems = panelPagesProblems(pages);
  if (problems.isNotEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problems.join('\n'))));
    return false;
  }
  final r = await c.sendJson({
    'pages': [for (final p in pages) p.toJson()],
  });
  if (context.mounted && r.errors.isNotEmpty) showSaveResult(context, r.errors, (e) => describePanelErrors(e, pages));
  return r.errors.isEmpty;
}

/// Błędy Set panelu (firmware 0.2): `pages: too_many|length|type`, `pages.<id>: value`, `pages.<id>.<klawisz>: value`,
/// `night.from: value`, pola ustawień `range` / `type`.
String describePanelErrors(Map<String, String> errors, [List<PanelPage> pages = const []]) {
  String title(String id) => pages.where((p) => p.id == id).firstOrNull?.title ?? id;
  return errors.entries
      .map((e) {
        final parts = e.key.split('.');
        if (e.key == 'pages') {
          return switch (e.value) {
            'too_many' => 'Panel przyjmuje najwyżej $panelMaxPages stron.',
            'length' => 'Za dużo ustawień stron (najwyżej $panelMaxPagesBytes B).',
            _ => 'Strony: ${describeErrorCode(e.value)}',
          };
        }
        if (parts.first == 'pages' && parts.length == 2) {
          return 'Strona „${title(parts[1])}”: ${describeErrorCode(e.value)}';
        }
        if (parts.first == 'pages' && parts.length >= 3) {
          return 'Strona „${title(parts[1])}”, klawisz ${parts[2]}: ${describeErrorCode(e.value)}';
        }
        if (parts.first == 'night') return 'Noc (${parts.skip(1).join('.')}): ${describeErrorCode(e.value)}';
        return describeErrors({e.key: e.value});
      })
      .join('\n');
}

Future<void> _sendPanel(BuildContext context, DeviceController<Object?, Object?> c, Json values) async {
  final r = await c.sendJson(values);
  if (context.mounted && r.errors.isNotEmpty) showSaveResult(context, r.errors, describePanelErrors);
}

/// Urządzenia, którymi panel może sterować: dodane do tego samego huba (akcje wykonuje hub).
List<PairedDevice> panelTargets(DeviceHub hub, PairedDevice panel) {
  final via = panel.via;
  return [
    for (final d in hub.devices)
      if (d.id != panel.id && d.type != DeviceType.panel && d.type != DeviceType.hub && (via == null || d.via == via))
        d,
  ];
}

/// Punkt, którym hub może sterować z panelu (poziom control albo klucz sterowania dziecka huba).
bool panelControllable(DataPoint p) =>
    const {PointKind.switchKind, PointKind.setpoint, PointKind.select, PointKind.action}.contains(p.kind) &&
    (p.access == AccessLevel.control || RegExp(r'^(on\d*|toggle\d*|level)$').hasMatch(p.key));

bool _isBool(DataPoint p) => p.kind == PointKind.switchKind || RegExp(r'^(on|toggle)\d*$').hasMatch(p.key);

/// Tryby akcji dla punktu (pkt 1.1): wł./wył. - przełącz, włącz, wyłącz; lista - następna albo opcja;
/// liczba - zmniejsz, zwiększ albo ustaw; polecenie - wykonaj.
List<PanelMode> panelModesFor(DataPoint p) {
  if (_isBool(p)) return const [PanelMode.toggle, PanelMode.on, PanelMode.off];
  if (p.kind == PointKind.select) return const [PanelMode.next, PanelMode.set];
  if (p.kind == PointKind.setpoint) return const [PanelMode.down, PanelMode.up, PanelMode.set];
  return const [PanelMode.on];
}

String _pointKindText(DataPoint p) {
  if (_isBool(p)) return 'wł./wył.';
  if (p.kind == PointKind.select) return p.options.isEmpty ? 'lista' : 'lista ${p.options.length} opcji';
  if (p.kind == PointKind.setpoint) {
    final range = p.min != null && p.max != null ? ' ${panelNum(p.min!)}–${panelNum(p.max!)}' : '';
    return 'liczba$range${p.unit == null ? '' : ' ${p.unit}'}';
  }
  if (p.kind == PointKind.action) return 'polecenie';
  return 'tylko odczyt';
}

/// Opis trybu akcji: „przełącz”, „włącz”, „+5”, „następna”, „ustaw 21”.
String panelModeText(PanelAction a) => switch (a.mode) {
  PanelMode.toggle => 'przełącz',
  PanelMode.on => a.value == true ? 'włącz' : 'wykonaj',
  PanelMode.off => 'wyłącz',
  PanelMode.next => 'następna',
  PanelMode.up => '+${panelNum(a.step ?? 1)}',
  PanelMode.down => '−${panelNum(a.step ?? 1)}',
  PanelMode.set => 'ustaw ${a.value}',
  null => '',
};

/// Akcja jednym wierszem: „Scena: Wyłącz parter”, „Sonoff salon · on1 · przełącz”.
String panelActionText(PanelAction a, DeviceHub? hub) {
  if (a.device == null) return _actionTitle(a, hub);
  final dev = hub?.device(a.device!)?.name ?? a.device;
  return '$dev · ${a.key} · ${panelModeText(a)}';
}

/// Klawisz na liście strony: „przełącz · przytrzymanie: scena Wyłącz parter · drugi wiersz: moc”.
String panelButtonSummary(PanelButton b, DeviceHub? hub) {
  String short(PanelAction a) => a.isUnknown
      ? 'akcja z nowszej wersji'
      : a.isEvent
      ? 'automatyka: ${a.event}'
      : (a.isScene ? 'scena ${hub?.scene(a.scene!)?.name ?? a.scene}' : panelModeText(a));
  return [
    if (b.press != null) short(b.press!),
    if (b.hold != null) 'przytrzymanie: ${short(b.hold!)}${b.holdRepeat && !b.hold!.isEvent ? ' (powtarza)' : ''}',
    if (b.value != null) 'drugi wiersz: ${b.value!.point}',
  ].join(' · ');
}

/// Wiersz akcji na ekranie klawisza (makieta 3): urządzenie albo „Scena: …”, pod spodem punkt i tryb.
String _actionTitle(PanelAction a, DeviceHub? hub) => a.isUnknown
    ? 'Akcja z nowszej wersji'
    : a.isEvent
    ? 'Automatyka: ${a.event}'
    : (a.isScene ? 'Scena: ${hub?.scene(a.scene!)?.name ?? a.scene}' : (hub?.device(a.device!)?.name ?? a.device!));

String _actionSub(PanelAction a, PanelSignals? signals) => a.isUnknown
    ? 'zostanie bez zmian, dopóki nie wybierzesz innej'
    : a.isEvent
    ? signals?.book.listening(a.event!)?.text ?? 'sygnał dla automatyk'
    : '${a.key} · ${panelModeText(a)}';

IconData _actionIcon(PanelAction? a, IconData device) => a == null
    ? Icons.add
    : a.isUnknown
    ? Icons.extension_outlined
    : a.isEvent
    ? Icons.campaign_outlined
    : (a.isScene ? Icons.auto_awesome : device);

String _pointName(DeviceHub? hub, PanelPoint p) => '${hub?.device(p.device)?.name ?? p.device} · ${p.point}';

// ------------------------------------------------------------ sekcja na ekranie urządzenia (makieta 1)

/// Strony i ustawienia panelu na ekranie urządzenia.
class PanelSection extends StatelessWidget {
  const PanelSection({super.key, required this.controller, this.hub});

  final DeviceController<Object?, Object?> controller;
  final DeviceHub? hub;

  DeviceController<Object?, Object?> get c => controller;

  Future<void> _openPage(BuildContext context, String id) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PanelPageScreen(controller: c, hub: hub, pageId: id),
    ),
  );

  Future<void> _addPage(BuildContext context, PanelConfig cfg) async {
    final title = await _askText(context, 'Nowa strona', 'Nazwa strony', '');
    if (title == null || title.isEmpty || !context.mounted) return;
    final id = panelPageId(title, cfg.pages.map((p) => p.id));
    final pages = [...cfg.pages, PanelPage(id: id, title: title)];
    if (await savePanelPages(context, c, pages) && context.mounted) await _openPage(context, id);
  }

  Future<void> _reorder(BuildContext context, PanelConfig cfg, int from, int to) async {
    final pages = [...cfg.pages];
    final p = pages.removeAt(from);
    pages.insert(to > from ? to - 1 : to, p);
    await savePanelPages(context, c, pages);
  }

  Future<void> _home(BuildContext context, PanelConfig cfg) async {
    final id = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Strona główna')),
            for (final p in cfg.pages)
              ListTile(
                key: Key('panelHome-${p.id}'),
                leading: Icon(p.id == cfg.pages[cfg.homeIndex].id ? Icons.home : Icons.web_asset_outlined),
                title: Text(p.title),
                onTap: () => Navigator.pop(ctx, p.id),
              ),
          ],
        ),
      ),
    );
    if (id != null && context.mounted) await _sendPanel(context, c, {'home': id});
  }

  Future<void> _homeAfter(BuildContext context, PanelConfig cfg) async {
    const options = {30: 'po 30 s', 60: 'po 60 s', 120: 'po 2 min', 300: 'po 5 min', 0: 'nie wraca'};
    final v = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Powrót na stronę główną')),
            for (final MapEntry(:key, :value) in options.entries)
              ListTile(
                key: Key('panelHomeAfter-$key'),
                leading: Icon(key == cfg.homeAfterS ? Icons.radio_button_checked : Icons.radio_button_off),
                title: Text(value),
                onTap: () => Navigator.pop(ctx, key),
              ),
          ],
        ),
      ),
    );
    if (v != null && context.mounted) await _sendPanel(context, c, {'homeAfterS': v});
  }

  Future<void> _night(BuildContext context, PanelConfig cfg) async {
    final n = await Navigator.of(context).push<Json>(MaterialPageRoute(builder: (_) => PanelNightScreen(config: cfg)));
    if (n != null && context.mounted) await _sendPanel(context, c, {'night': n});
  }

  Future<void> _header(BuildContext context, PanelConfig cfg) async {
    final h = hub;
    if (h == null) return;
    final p = await Navigator.of(context).push<_PointChoice>(
      MaterialPageRoute(
        builder: (_) => PanelPointScreen(
          hub: h,
          panel: c.device,
          title: 'Temperatura w nagłówku',
          noneLabel: 'Bez temperatury',
          filter: (p) => p.kind == PointKind.sensor && (p.unit == '°C' || p.key == 'temp'),
          current: cfg.header,
        ),
      ),
    );
    if (p == null || !context.mounted) return;
    await _sendPanel(context, c, {
      'header': p.point == null ? null : {'device': p.point!.device, 'point': p.point!.point},
    });
  }

  Future<void> _brightness(BuildContext context, PanelConfig cfg) async {
    var v = cfg.brightness.toDouble();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Jasność w dzień'),
          content: Slider(
            key: const Key('panelBrightness'),
            value: v,
            min: 5,
            max: 100,
            divisions: 19,
            label: '${v.round()} %',
            onChanged: (x) => set(() => v = x),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Zapisz')),
          ],
        ),
      ),
    );
    if (ok == true && context.mounted) await _sendPanel(context, c, {'brightness': v.round()});
  }

  Future<void> _look(BuildContext context, List<String> options, String now) async {
    const sample = PanelButton(key: 'L1', icon: 'ceiling', label: 'Sufit');
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Wygląd kafli')),
            for (final o in options)
              ListTile(
                key: Key('panelLook-$o'),
                leading: Icon(o == now ? Icons.radio_button_checked : Icons.radio_button_off),
                title: Text(PanelLook.of(o)?.label ?? o),
                subtitle: switch (PanelLook.of(o)) {
                  null => null,
                  final look => Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        color: panelScreenColor,
                        padding: const EdgeInsets.all(6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final (i, s) in const [
                              (look: PanelTileLook.on, sub: 'wł.'),
                              (look: PanelTileLook.off, sub: 'wył.'),
                            ].indexed) ...[
                              if (i > 0) const SizedBox(width: 6),
                              PanelTile(button: sample, sample: s, style: look, width: 100),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                },
                onTap: () => Navigator.pop(ctx, o),
              ),
          ],
        ),
      ),
    );
    if (v != null && v != now && context.mounted) await _sendPanel(context, c, {'look': v});
  }

  @override
  Widget build(BuildContext context) {
    final cfg = panelConfigOf(c);
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final edit = c.canConfig;
    final homeId = cfg.pages.isEmpty ? null : cfg.pages[cfg.homeIndex].id;
    String night() => cfg.nightOn
        ? '${cfg.nightFrom}–${cfg.nightTo} · jasność ${cfg.nightDim}%'
              '${cfg.offAfterMin > 0 ? ' · gaśnie po ${cfg.offAfterMin} min' : ''}'
        : 'wyłączona';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Text('Strony', style: t.titleSmall?.copyWith(color: cs.primary)),
        ),
        if (cfg.pages.isEmpty)
          const Card(
            child: ListTile(
              leading: Icon(Icons.web_asset_off_outlined),
              title: Text('Panel nie ma jeszcze stron'),
              subtitle: Text('Na ekranie panelu widać „Ustaw w aplikacji”. Dodaj pierwszą stronę.'),
            ),
          )
        else
          Card(
            clipBehavior: Clip.antiAlias,
            child: ReorderableListView(
              key: const Key('panelPages'),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              onReorder: edit ? (a, b) => _reorder(context, cfg, a, b) : (_, _) {},
              children: [
                for (final (i, p) in cfg.pages.indexed)
                  ListTile(
                    key: Key('panelPage-${p.id}'),
                    leading: edit
                        ? ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_indicator))
                        : const Icon(Icons.web_asset_outlined),
                    title: Text(p.title),
                    subtitle: Text(
                      p.usedCount == panelKeys.length
                          ? '${panelKeys.length} klawiszy ustawionych'
                          : '${p.usedCount} z ${panelKeys.length}'
                                '${p.usedCount < panelKeys.length ? ' · ${panelKeys.length - p.usedCount} puste' : ''}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (p.id == homeId)
                          Chip(
                            avatar: const Icon(Icons.home_outlined, size: 18),
                            label: const Text('główna'),
                            visualDensity: VisualDensity.compact,
                            backgroundColor: cs.primaryContainer,
                          ),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                    onTap: () => _openPage(context, p.id),
                  ),
              ],
            ),
          ),
        if (edit && cfg.pages.length < panelMaxPages)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('panelAddPage'),
              icon: const Icon(Icons.add),
              label: const Text('Dodaj stronę'),
              onPressed: () => _addPage(context, cfg),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'Przytrzymaj uchwyt z lewej i przeciągnij, żeby zmienić kolejność. Najwyżej $panelMaxPages stron.',
            style: t.bodySmall,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 4),
          child: Text('Ustawienia panelu', style: t.titleSmall?.copyWith(color: cs.primary)),
        ),
        Card(
          child: Column(
            children: [
              ListTile(
                key: const Key('panelHome'),
                enabled: edit && cfg.pages.isNotEmpty,
                leading: const Icon(Icons.home_outlined),
                title: const Text('Strona główna'),
                subtitle: Text(cfg.pages.isEmpty ? '—' : cfg.pages[cfg.homeIndex].title),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _home(context, cfg),
              ),
              ListTile(
                key: const Key('panelHomeAfter'),
                enabled: edit,
                leading: const Icon(Icons.history),
                title: const Text('Powrót na stronę główną'),
                subtitle: Text(cfg.homeAfterS == 0 ? 'nie wraca' : 'po ${_secText(cfg.homeAfterS)} bez użycia'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _homeAfter(context, cfg),
              ),
              ListTile(
                key: const Key('panelBrightnessTile'),
                enabled: edit,
                leading: const Icon(Icons.brightness_6_outlined),
                title: const Text('Jasność w dzień'),
                subtitle: Text('${cfg.brightness}%'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _brightness(context, cfg),
              ),
              _Described(
                controller: c,
                builder: (context, d) {
                  final p = d?.point('look');
                  if (p == null) return const SizedBox.shrink();
                  final now = panelLookKey(c) ?? PanelLook.keys.name;
                  return ListTile(
                    key: const Key('panelLook'),
                    enabled: c.access.atLeast(p.access),
                    leading: const Icon(Icons.palette_outlined),
                    title: const Text('Wygląd kafli'),
                    subtitle: Text(PanelLook.of(now)?.label ?? now),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        _look(context, p.options.isEmpty ? [for (final l in PanelLook.values) l.name] : p.options, now),
                  );
                },
              ),
              ListTile(
                key: const Key('panelNight'),
                enabled: edit,
                leading: const Icon(Icons.dark_mode_outlined),
                title: const Text('Noc'),
                subtitle: Text(night()),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _night(context, cfg),
              ),
              SwitchListTile(
                key: const Key('panelWakeOnly'),
                secondary: const Icon(Icons.touch_app_outlined),
                title: const Text('Pierwsze naciśnięcie tylko budzi'),
                subtitle: const Text('przy wygaszonym ekranie'),
                value: cfg.wakeOnly,
                onChanged: edit ? (v) => _sendPanel(context, c, {'wakeOnly': v}) : null,
              ),
              ListTile(
                key: const Key('panelHeader'),
                enabled: edit && hub != null,
                leading: const Icon(Icons.device_thermostat),
                title: const Text('Temperatura w nagłówku'),
                subtitle: Text(cfg.header == null ? 'bez temperatury' : _pointName(hub, cfg.header!)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _header(context, cfg),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Text(
            'Klawisze stron pod ekranem: ‹ › zmieniają stronę, przytrzymany ‹ albo › wraca na stronę główną.',
            style: t.bodySmall,
          ),
        ),
      ],
    );
  }
}

/// Opis urządzenia z `describe`; po zmianie Config pobierany od nowa, a do tego czasu zostaje poprzedni.
class _Described extends StatefulWidget {
  const _Described({required this.controller, required this.builder});

  final DeviceController<Object?, Object?> controller;
  final Widget Function(BuildContext context, DeviceDescription? d) builder;

  @override
  State<_Described> createState() => _DescribedState();
}

class _DescribedState extends State<_Described> {
  late DeviceDescription? _known = widget.controller.cachedDescription;
  (Object?, int)? _asked;

  void _ask() {
    final c = widget.controller, now = (c.connection, c.descriptionVersion);
    if (_asked == now) return;
    _asked = now;
    c.description().then((d) {
      if (mounted && d != null) setState(() => _known = d);
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      _ask();
      return widget.builder(context, _known);
    },
  );
}

String _secText(int s) => s % 60 == 0 && s >= 60 ? '${s ~/ 60} min' : '$s s';

Future<String?> _askText(BuildContext context, String title, String label, String initial) {
  final ctl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        key: const Key('panelText'),
        controller: ctl,
        autofocus: true,
        maxLength: 24,
        decoration: InputDecoration(labelText: label),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Anuluj')),
        TextButton(
          key: const Key('panelTextOk'),
          onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

// ------------------------------------------------------------ noc

/// Noc: od–do, jasność i wygaszanie; wynik - obiekt `night` do Set.
class PanelNightScreen extends StatefulWidget {
  const PanelNightScreen({super.key, required this.config});

  final PanelConfig config;

  @override
  State<PanelNightScreen> createState() => _PanelNightScreenState();
}

class _PanelNightScreenState extends State<PanelNightScreen> {
  late bool _on = widget.config.nightOn;
  late String _from = widget.config.nightFrom, _to = widget.config.nightTo;
  late double _dim = widget.config.nightDim.toDouble();
  late int _off = widget.config.offAfterMin;

  Future<String?> _time(String v) async {
    final p = v.split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: int.tryParse(p.first) ?? 23, minute: int.tryParse(p.last) ?? 0),
    );
    return t == null ? null : '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Noc'),
        actions: [
          TextButton(
            key: const Key('panelNightSave'),
            onPressed: () =>
                Navigator.pop(context, {'on': _on, 'from': _from, 'to': _to, 'dim': _dim.round(), 'offAfterMin': _off}),
            child: const Text('Zapisz'),
          ),
        ],
      ),
      body: ListView(
        children: [
          SwitchListTile(
            key: const Key('panelNightOn'),
            title: const Text('Tryb nocny'),
            subtitle: const Text('przyciemnienie i wygaszanie w podanych godzinach'),
            value: _on,
            onChanged: (v) => setState(() => _on = v),
          ),
          ListTile(
            enabled: _on,
            leading: const Icon(Icons.bedtime_outlined),
            title: const Text('Od'),
            trailing: Text(_from),
            onTap: () async {
              final v = await _time(_from);
              if (v != null) setState(() => _from = v);
            },
          ),
          ListTile(
            enabled: _on,
            leading: const Icon(Icons.wb_twilight),
            title: const Text('Do'),
            trailing: Text(_to),
            onTap: () async {
              final v = await _time(_to);
              if (v != null) setState(() => _to = v);
            },
          ),
          ListTile(enabled: _on, title: Text('Jasność w nocy: ${_dim.round()}%')),
          Slider(value: _dim, min: 1, max: 100, divisions: 99, onChanged: _on ? (v) => setState(() => _dim = v) : null),
          ListTile(
            enabled: _on,
            title: const Text('Wygaszenie bez naciśnięcia'),
            trailing: DropdownButton<int>(
              value: const [0, 1, 2, 5, 10, 30].contains(_off) ? _off : 2,
              items: [
                for (final m in const [0, 1, 2, 5, 10, 30])
                  DropdownMenuItem(value: m, child: Text(m == 0 ? 'nie gaśnie' : 'po $m min')),
              ],
              onChanged: _on ? (v) => setState(() => _off = v ?? 2) : null,
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------ strona (makieta 2)

class PanelPageScreen extends StatelessWidget {
  const PanelPageScreen({super.key, required this.controller, this.hub, required this.pageId});

  final DeviceController<Object?, Object?> controller;
  final DeviceHub? hub;
  final String pageId;

  DeviceController<Object?, Object?> get c => controller;

  Future<void> _rename(BuildContext context, PanelConfig cfg, PanelPage p) async {
    final t = await _askText(context, 'Nazwa strony', 'Nazwa', p.title);
    if (t == null || t.isEmpty || !context.mounted) return;
    await savePanelPages(context, c, [for (final x in cfg.pages) x.id == p.id ? x.copyWith(title: t) : x]);
  }

  Future<void> _delete(BuildContext context, PanelConfig cfg, PanelPage p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Usunąć stronę „${p.title}”?'),
        content: const Text('Klawisze tej strony przestaną działać.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
          TextButton(
            key: const Key('panelDeleteOk'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Usuń'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    if (await savePanelPages(context, c, [
          for (final x in cfg.pages)
            if (x.id != p.id) x,
        ]) &&
        context.mounted) {
      Navigator.pop(context);
    }
  }

  Future<void> _openKey(BuildContext context, PanelPage p, String key) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PanelKeyScreen(controller: c, hub: hub, pageId: p.id, keyName: key),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final cfg = panelConfigOf(c);
        final i = cfg.pages.indexWhere((p) => p.id == pageId);
        if (i < 0) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('Strony już nie ma.')),
          );
        }
        final p = cfg.pages[i];
        final edit = c.canConfig;
        return Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.title),
                Text(
                  'strona ${i + 1} z ${cfg.pages.length}${i == cfg.homeIndex ? ' · główna' : ''}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            actions: [
              if (edit)
                IconButton(
                  key: const Key('panelRename'),
                  tooltip: 'Zmień nazwę',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _rename(context, cfg, p),
                ),
              if (edit)
                IconButton(
                  key: const Key('panelDelete'),
                  tooltip: 'Usuń stronę',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _delete(context, cfg, p),
                ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Text('Dotknij klawisza albo kafla, żeby go ustawić.', style: Theme.of(context).textTheme.bodyMedium),
              const SizedBox(height: 12),
              Center(
                child: PanelFront(
                  page: p,
                  pageIndex: i,
                  pageCount: cfg.pages.length,
                  hub: hub,
                  style: panelLookOf(c),
                  onKey: edit ? (k) => _openKey(context, p, k) : null,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Column(
                  children: [
                    for (final k in panelKeys)
                      ListTile(
                        key: Key('panelKeyRow-$k'),
                        enabled: edit,
                        leading: _KeyChip(k),
                        title: Text(p.button(k)?.label ?? (p.button(k) == null ? 'pusty' : k)),
                        subtitle: Text(
                          p.button(k) == null ? 'blady obrys, nic nie robi' : panelButtonSummary(p.button(k)!, hub),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _openKey(context, p, k),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _KeyChip extends StatelessWidget {
  const _KeyChip(this.k);

  final String k;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: 40,
      padding: const EdgeInsets.symmetric(vertical: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(8)),
      child: Text(
        k,
        style: TextStyle(color: cs.onSecondaryContainer, fontWeight: FontWeight.w500),
      ),
    );
  }
}

// ------------------------------------------------------------ klawisz (makieta 3)

class PanelKeyScreen extends StatefulWidget {
  const PanelKeyScreen({super.key, required this.controller, this.hub, required this.pageId, required this.keyName});

  final DeviceController<Object?, Object?> controller;
  final DeviceHub? hub;
  final String pageId;
  final String keyName;

  @override
  State<PanelKeyScreen> createState() => _PanelKeyScreenState();
}

class _PanelKeyScreenState extends State<PanelKeyScreen> {
  late PanelButton _b;
  bool _saving = false;
  PanelSignals? _signals;

  DeviceController<Object?, Object?> get c => widget.controller;

  PanelPage? get _page => panelConfigOf(c).pages.where((p) => p.id == widget.pageId).firstOrNull;

  @override
  void initState() {
    super.initState();
    _b = _page?.button(widget.keyName) ?? PanelButton(key: widget.keyName);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final hub = widget.hub;
    if (hub != null) _signals ??= PanelSignals(context, hub, c)..addListener(_heard);
  }

  void _heard() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _signals?.dispose();
    super.dispose();
  }

  Future<void> _pickAction(bool hold) async {
    final hub = widget.hub;
    if (hub == null) return;
    final r = await Navigator.of(context).push<PanelActionChoice>(
      MaterialPageRoute(
        builder: (_) => PanelActionScreen(
          hub: hub,
          panel: c.device,
          hold: hold,
          current: hold ? _b.hold : _b.press,
          subtitle: 'klawisz ${widget.keyName} · strona ${_page?.title ?? ''}',
          signals: _signals,
          isSelf: (s) =>
              s.id == c.device.id && s.page == widget.pageId && s.keyName == widget.keyName && s.hold == hold,
        ),
      ),
    );
    if (r == null || !mounted) return;
    setState(() {
      if (r.action == null) {
        _b = hold
            ? _b.copyWith(clearHold: true, holdRepeat: false, clearHoldIcon: true)
            : _b.copyWith(clearPress: true);
        return;
      }
      _b = hold
          ? _b.copyWith(
              hold: r.action,
              // Sygnał idzie raz, bez powtarzania.
              holdRepeat: !r.action!.isEvent && (r.repeat ?? _b.holdRepeat),
              holdIcon: _b.holdIcon ?? r.icon,
            )
          : _b.copyWith(press: r.action, icon: _b.icon ?? r.icon, label: _b.label ?? r.label);
    });
    if (r.compose && await _store() && mounted) await _signals?.openRule(context, signal: r.action!.event);
  }

  Future<void> _pickIcon(bool hold) async {
    final key = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.6,
          child: GridView.count(
            crossAxisCount: 6,
            padding: const EdgeInsets.all(12),
            children: [
              for (final i in panelIcons)
                InkWell(
                  key: Key('panelIcon-${i.key}'),
                  onTap: () => Navigator.pop(ctx, i.key),
                  child: Tooltip(message: i.label, child: Icon(i.icon)),
                ),
            ],
          ),
        ),
      ),
    );
    if (key != null) setState(() => _b = hold ? _b.copyWith(holdIcon: key) : _b.copyWith(icon: key));
  }

  Future<void> _rename() async {
    final t = await _askText(context, 'Nazwa na kaflu', 'Nazwa', _b.label ?? '');
    if (t != null) setState(() => _b = _b.copyWith(label: t));
  }

  Future<void> _pickPoint({required bool value}) async {
    final hub = widget.hub;
    if (hub == null) return;
    final r = await Navigator.of(context).push<_PointChoice>(
      MaterialPageRoute(
        builder: (_) => PanelPointScreen(
          hub: hub,
          panel: c.device,
          title: value ? 'Drugi wiersz' : 'Kolor kafla według',
          noneLabel: value ? 'Sam stan („wł.”, „wył.”)' : 'Jak akcja',
          filter: value
              ? (p) => p.kind == PointKind.sensor || p.kind == PointKind.setpoint || p.kind == PointKind.select
              : (p) => _isBool(p) || p.kind == PointKind.status || p.kind == PointKind.setpoint,
          current: value ? _b.value : _b.show,
          withUnit: value,
        ),
      ),
    );
    if (r == null || !mounted) return;
    setState(() {
      _b = value
          ? (r.point == null ? _b.copyWith(clearValue: true) : _b.copyWith(value: r.point))
          : (r.point == null ? _b.copyWith(clearShow: true) : _b.copyWith(show: r.point));
    });
  }

  Future<void> _save({bool clear = false}) async {
    if (await _store(clear: clear) && mounted) Navigator.pop(context);
  }

  /// Zapisuje klawisz w panelu; true = przyjęty.
  Future<bool> _store({bool clear = false}) async {
    final page = _page;
    if (page == null) return false;
    setState(() => _saving = true);
    final pages = [
      for (final p in panelConfigOf(c).pages) p.id == page.id ? p.withButton(widget.keyName, clear ? null : _b) : p,
    ];
    final ok = await savePanelPages(context, c, pages);
    if (mounted) setState(() => _saving = false);
    return ok;
  }

  /// Przełącz / Włącz / Wyłącz pod akcją wł./wył. (makieta 3) - bez wchodzenia w wybór akcji.
  Widget? _boolModes(PanelAction? a, bool hold) {
    final m = a?.mode;
    if (a?.device == null || !(m == PanelMode.toggle || m == PanelMode.on || m == PanelMode.off)) return null;
    final key = a!.key!.startsWith('toggle') ? 'on${a.key!.substring(6)}' : a.key!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: SegmentedButton<PanelMode>(
        key: Key(hold ? 'panelHoldModes' : 'panelPressModes'),
        segments: [
          for (final x in const [PanelMode.toggle, PanelMode.on, PanelMode.off])
            ButtonSegment(value: x, label: Text(x.label)),
        ],
        selected: {m!},
        onSelectionChanged: (s) => setState(() {
          final x = s.first;
          if (x == m) return;
          final n = PanelAction.device(a.device!, {key: PanelAction.valueFor(x)});
          _b = hold ? _b.copyWith(hold: n) : _b.copyWith(press: n);
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final hub = widget.hub;
    Widget head(String s) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 4),
      child: Text(s, style: t.titleSmall?.copyWith(color: cs.primary)),
    );
    final press = _b.press, hold = _b.hold;
    final pressModes = _boolModes(press, false), holdModes = _boolModes(hold, true);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Klawisz ${widget.keyName}'),
            Text('strona ${_page?.title ?? ''} · ${panelKeyPlace(widget.keyName)}', style: t.bodySmall),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Center(
            child: Container(
              padding: const EdgeInsets.all(16),
              color: panelScreenColor,
              child: PanelTile(
                button: _b.isEmpty ? null : _b,
                hub: hub,
                style: panelLookOf(c),
                width: 200,
                left: widget.keyName.startsWith('L'),
              ),
            ),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('podgląd kafla', style: t.bodySmall),
            ),
          ),
          head('Krótkie naciśnięcie'),
          Card(
            child: Column(
              children: [
                ListTile(
                  key: const Key('panelPress'),
                  leading: Icon(_actionIcon(press, Icons.lightbulb_outline)),
                  title: Text(press == null ? 'Wybierz akcję' : _actionTitle(press, hub)),
                  subtitle: press == null || press.isScene ? null : Text(_actionSub(press, _signals)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _pickAction(false),
                ),
                ?pressModes,
              ],
            ),
          ),
          head('Przytrzymanie (0,6 s)'),
          Card(
            child: Column(
              children: [
                ListTile(
                  key: const Key('panelHold'),
                  leading: Icon(_actionIcon(hold, Icons.touch_app_outlined)),
                  title: Text(hold == null ? 'Bez przytrzymania' : _actionTitle(hold, hub)),
                  subtitle: hold == null
                      ? const Text('akcja od razu przy naciśnięciu')
                      : (hold.isScene ? null : Text(_actionSub(hold, _signals))),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _pickAction(true),
                ),
                ?holdModes,
                if (hold != null) ...[
                  if (hold.isEvent)
                    const ListTile(
                      key: Key('panelHoldOnce'),
                      leading: Icon(Icons.info_outline),
                      title: Text('Przy automatyce przytrzymanie działa raz, bez powtarzania.'),
                    )
                  else
                    SwitchListTile(
                      key: const Key('panelHoldRepeat'),
                      secondary: const Icon(Icons.repeat),
                      title: const Text('Powtarzaj, dopóki trzymam'),
                      subtitle: const Text('co 0,3 s, np. głośność'),
                      value: _b.holdRepeat,
                      onChanged: (v) => setState(() => _b = _b.copyWith(holdRepeat: v)),
                    ),
                  ListTile(
                    key: const Key('panelHoldIcon'),
                    leading: Icon(panelIcon(_b.holdIcon)?.icon ?? Icons.more_horiz),
                    title: const Text('Znaczek w rogu kafla'),
                    subtitle: Text(panelIcon(_b.holdIcon)?.label ?? 'kropki'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _pickIcon(true),
                  ),
                ],
              ],
            ),
          ),
          head('Wygląd'),
          Card(
            child: Column(
              children: [
                ListTile(
                  key: const Key('panelIcon'),
                  leading: Icon(panelIcon(_b.icon)?.icon ?? Icons.crop_square),
                  title: const Text('Ikona'),
                  subtitle: Text(panelIcon(_b.icon)?.label ?? 'bez ikony'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _pickIcon(false),
                ),
                ListTile(
                  key: const Key('panelLabel'),
                  leading: const Icon(Icons.short_text),
                  title: const Text('Nazwa'),
                  subtitle: Text(_b.label ?? '—'),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: _rename,
                ),
                ListTile(
                  key: const Key('panelShow'),
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('Kolor kafla według'),
                  subtitle: Text(
                    _b.show != null
                        ? _pointName(hub, _b.show!)
                        : (_b.statePoint == null
                              ? switch (press ?? hold) {
                                  PanelAction(isEvent: true) => 'automatyka - bez stanu',
                                  PanelAction(isUnknown: true) => 'bez stanu',
                                  _ => 'scena - bez stanu',
                                }
                              : 'jak akcja: ${_pointName(hub, _b.statePoint!)}'),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _pickPoint(value: false),
                ),
                ListTile(
                  key: const Key('panelValue'),
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Drugi wiersz'),
                  subtitle: Text(
                    _b.value != null
                        ? _pointName(hub, _b.value!)
                        : ((press ?? hold)?.isEvent ?? false) && _b.show == null
                        ? '„automatyka”'
                        : 'sam stan („wł.”, „wył.”)',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _pickPoint(value: true),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextButton(
                  key: const Key('panelKeyClear'),
                  style: TextButton.styleFrom(foregroundColor: cs.error),
                  onPressed: _saving ? null : () => _save(clear: true),
                  child: const Text('Wyczyść klawisz'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  key: const Key('panelKeySave'),
                  onPressed: _saving || _b.isEmpty ? null : _save,
                  child: const Text('Zapisz'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ wybór akcji (makieta 4)

/// Wynik wyboru akcji: akcja (null = bez akcji), propozycja ikony / nazwy kafla i powtarzania (przytrzymanie);
/// [compose] - zapisz klawisz i ułóż automatykę dla jego sygnału.
typedef PanelActionChoice = ({PanelAction? action, String? icon, String? label, bool? repeat, bool compose});

enum _ActionKind { device, scene, signal }

class PanelActionScreen extends StatefulWidget {
  const PanelActionScreen({
    super.key,
    required this.hub,
    required this.panel,
    required this.hold,
    this.current,
    this.subtitle = '',
    this.signals,
    this.isSelf,
  });

  final DeviceHub hub;
  final PairedDevice panel;
  final bool hold;
  final PanelAction? current;
  final String subtitle;

  /// Sygnały domu; null = bez wyboru „Automatyka”.
  final PanelSignals? signals;

  /// Czy nadawca sygnału to właśnie ustawiany klawisz.
  final bool Function(SignalSender s)? isSelf;

  @override
  State<PanelActionScreen> createState() => _PanelActionScreenState();
}

class _PanelActionScreenState extends State<PanelActionScreen> {
  late _ActionKind _kind = widget.current?.isEvent ?? false
      ? _ActionKind.signal
      : (widget.current?.isScene ?? false ? _ActionKind.scene : _ActionKind.device);
  bool get _scene => _kind == _ActionKind.scene;
  String? _sceneId;
  late String? _signal = widget.current?.event;
  final _newSignals = <String>{};
  PairedDevice? _device;
  List<DataPoint> _points = const [];
  DataPoint? _point;
  PanelMode? _mode;
  num _step = 1;
  Object? _fixed;
  bool _repeat = false;
  String _search = '';

  /// Po wyborze urządzenia lista zwija się do niego (makieta 4); dotknięcie albo szukanie rozwija ją.
  bool _allDevices = true;

  @override
  void initState() {
    super.initState();
    final a = widget.current;
    if (a == null || a.isUnknown || a.isEvent) return;
    if (a.isScene) {
      _sceneId = a.scene;
    } else {
      final d = widget.hub.device(a.device!);
      if (d != null) _pickDevice(d, keep: a);
    }
  }

  Future<void> _pickDevice(PairedDevice d, {PanelAction? keep}) async {
    setState(() {
      _device = d;
      _allDevices = false;
      _points = const [];
      _point = null;
      _mode = null;
    });
    final pts = await pointsOf(widget.hub, d);
    if (!mounted || _device != d) return;
    setState(() {
      _points = pts;
      final k = keep?.key;
      final want = k == null ? null : (k.startsWith('toggle') ? 'on${k.substring(6)}' : k);
      _point =
          pts.where((p) => p.key == want && panelControllable(p)).firstOrNull ??
          pts.where(panelControllable).firstOrNull;
      _setPointDefaults(keep);
    });
  }

  void _setPointDefaults([PanelAction? keep]) {
    final p = _point;
    if (p == null) return;
    final modes = panelModesFor(p);
    final m = keep?.mode;
    _mode = m != null && modes.contains(m) ? m : modes.first;
    _step = keep?.step ?? p.step ?? 1;
    _fixed = keep != null && keep.mode == PanelMode.set ? keep.value : (p.options.firstOrNull ?? p.min);
  }

  PanelAction? get _result {
    if (_scene) return _sceneId == null ? null : PanelAction.scene(_sceneId!);
    if (_kind == _ActionKind.signal) return _signal == null ? null : PanelAction.event(_signal!);
    final d = _device, p = _point, m = _mode;
    if (d == null || p == null || m == null) return null;
    final v = PanelAction.valueFor(m, step: _step, fixed: _fixed);
    if (v == null) return null;
    return PanelAction.device(d.id, {p.key: v});
  }

  /// Propozycja ikony kafla z punktu i typu urządzenia.
  String? get _iconHint {
    if (_scene) return 'scene';
    if (_kind == _ActionKind.signal) return 'signal';
    final k = _point?.key ?? '';
    if (k == 'radioOn' || k == 'radioStation') return 'radio';
    if (k == 'radioVol') return 'vol';
    if (_device?.type == DeviceType.thermostat) return 'thermostat';
    if (_device?.type == DeviceType.dimmer || k == 'level') return 'dimmer';
    if (RegExp(r'^on\d*$').hasMatch(k)) return 'light';
    return null;
  }

  String? get _labelHint => switch (_kind) {
    _ActionKind.scene => widget.hub.scene(_sceneId ?? '')?.name,
    _ActionKind.signal => _signal == null ? null : _signal![0].toUpperCase() + _signal!.substring(1),
    _ActionKind.device => _device?.name,
  };

  void _done({bool compose = false}) => Navigator.pop<PanelActionChoice>(context, (
    action: _result,
    icon: _iconHint,
    label: _labelHint,
    repeat: _repeat ? true : null,
    compose: compose,
  ));

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final hub = widget.hub;
    final devices = [
      for (final d in panelTargets(hub, widget.panel))
        if (_search.isNotEmpty
            ? d.name.toLowerCase().contains(_search.toLowerCase())
            : (_allDevices || _device == null || d.id == _device!.id))
          d,
    ];
    Widget head(String s) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
      child: Text(s, style: t.titleSmall?.copyWith(color: cs.primary)),
    );
    final p = _point;
    final stepRepeat = widget.hold && (_mode == PanelMode.up || _mode == PanelMode.down) && !_repeat;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.hold ? 'Akcja przytrzymania' : 'Akcja naciśnięcia'),
            if (widget.subtitle.isNotEmpty) Text(widget.subtitle, style: t.bodySmall),
          ],
        ),
        actions: [
          if (widget.current != null)
            IconButton(
              key: const Key('panelActionNone'),
              tooltip: widget.hold ? 'Bez przytrzymania' : 'Bez akcji',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => Navigator.pop<PanelActionChoice>(context, (
                action: null,
                icon: null,
                label: null,
                repeat: null,
                compose: false,
              )),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          ListenableBuilder(
            listenable: widget.signals ?? const AlwaysStoppedAnimation(0),
            builder: (_, _) => SegmentedButton<_ActionKind>(
              key: const Key('panelActionKind'),
              // Bez ptaszka „Automatyka” mieści się na telefonie w jednym wierszu.
              showSelectedIcon: false,
              segments: [
                const ButtonSegment(value: _ActionKind.device, label: Text('Urządzenie')),
                const ButtonSegment(value: _ActionKind.scene, label: Text('Scena')),
                // Ustawiony sygnał widać także wtedy, gdy panel albo hub nie odpowiada.
                if ((widget.current?.isEvent ?? false) || (widget.signals?.supported ?? false))
                  const ButtonSegment(value: _ActionKind.signal, label: Text('Automatyka')),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
          ),
          if (_kind == _ActionKind.signal)
            PanelSignalPicker(
              signals: widget.signals!,
              selected: _signal,
              added: _newSignals,
              isSelf: widget.isSelf ?? (_) => false,
              onPick: (s) => setState(() => _signal = s),
              onAdd: (s) => setState(() {
                _newSignals.add(s);
                _signal = s;
              }),
              onCompose: () => _done(compose: true),
            )
          else if (_scene) ...[
            head('Scena'),
            if (hub.scenes.isEmpty) const Text('W domu nie ma jeszcze scen. Dodaj je w zakładce scen.'),
            Card(
              child: RadioGroup<String>(
                groupValue: _sceneId,
                onChanged: (v) => setState(() => _sceneId = v),
                child: Column(
                  children: [
                    for (final s in hub.scenes)
                      RadioListTile<String>(key: Key('panelScene-${s.id}'), value: s.id, title: Text(s.name)),
                  ],
                ),
              ),
            ),
          ] else ...[
            const SizedBox(height: 12),
            SearchBar(
              key: const Key('panelSearch'),
              hintText: 'Szukaj urządzenia',
              leading: const Icon(Icons.search),
              onChanged: (v) => setState(() => _search = v),
            ),
            head('Urządzenie'),
            Card(
              child: Column(
                children: [
                  for (final d in devices)
                    ListTile(
                      key: Key('panelDevice-${d.id}'),
                      title: Text(d.name),
                      subtitle: Text('${d.id} · ${d.typeLabel}'),
                      trailing: _device?.id == d.id ? Icon(Icons.check_circle, color: cs.primary) : null,
                      onTap: () {
                        if (!_allDevices && _search.isEmpty && _device?.id == d.id) {
                          setState(() => _allDevices = true);
                          return;
                        }
                        _allDevices = false;
                        _pickDevice(d);
                      },
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                widget.panel.via == null
                    ? 'Panel nie jest jeszcze dodany do huba - akcje wykona hub, do którego go dodasz.'
                    : 'Lista pokazuje tylko urządzenia dodane do tego huba.',
                style: t.bodySmall,
              ),
            ),
            if (_device != null) ...[
              head('Punkt (tylko te, którymi można sterować)'),
              if (_points.isEmpty) const LinearProgressIndicator(),
              Card(
                child: RadioGroup<String>(
                  groupValue: p?.key,
                  onChanged: (k) => setState(() {
                    _point = _points.firstWhere((x) => x.key == k);
                    _setPointDefaults();
                  }),
                  child: Column(
                    children: [
                      for (final x in _points)
                        RadioListTile<String>(
                          key: Key('panelPoint-${x.key}'),
                          value: x.key,
                          enabled: panelControllable(x),
                          title: Text(x.name),
                          subtitle: Text('${x.key} · ${panelControllable(x) ? _pointKindText(x) : 'tylko odczyt'}'),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            if (p != null && _mode != null) ...[
              head('Co robi z punktem „${p.name.toLowerCase()}”'),
              SegmentedButton<PanelMode>(
                key: const Key('panelModes'),
                segments: [
                  for (final m in panelModesFor(p))
                    ButtonSegment(
                      value: m,
                      label: Text(p.kind == PointKind.action && m == PanelMode.on ? 'Wykonaj' : m.label),
                    ),
                ],
                selected: {_mode!},
                onSelectionChanged: (s) => setState(() => _mode = s.first),
              ),
              if (_mode == PanelMode.up || _mode == PanelMode.down)
                Card(
                  child: ListTile(
                    key: const Key('panelStep'),
                    leading: Icon(_mode == PanelMode.up ? Icons.add : Icons.remove),
                    title: const Text('Krok'),
                    subtitle: Text('${panelNum(_step)}${p.unit == null ? '' : ' ${p.unit}'}'),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () async {
                      final s = await _askText(context, 'Krok', 'Krok', panelNum(_step));
                      final v = num.tryParse((s ?? '').replaceAll(',', '.'));
                      if (v != null && v > 0) setState(() => _step = v);
                    },
                  ),
                ),
              if (_mode == PanelMode.set && p.kind == PointKind.select)
                Card(
                  child: RadioGroup<String>(
                    groupValue: '$_fixed',
                    onChanged: (v) => setState(() => _fixed = v),
                    child: Column(
                      children: [for (final o in p.options) RadioListTile<String>(value: o, title: Text(o))],
                    ),
                  ),
                ),
              if (_mode == PanelMode.set && p.kind == PointKind.setpoint)
                Card(
                  child: ListTile(
                    key: const Key('panelFixed'),
                    title: const Text('Wartość'),
                    subtitle: Text('${_fixed ?? '—'}${p.unit == null ? '' : ' ${p.unit}'}'),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () async {
                      final s = await _askText(context, 'Wartość', p.name, '${_fixed ?? ''}');
                      final v = num.tryParse((s ?? '').replaceAll(',', '.'));
                      if (v != null) setState(() => _fixed = v);
                    },
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(4),
                child: Text(
                  'wł./wył.: przełącz, włącz, wyłącz · lista: następna albo konkretna opcja · '
                  'liczba: zmniejsz, zwiększ albo ustaw.',
                  style: t.bodySmall,
                ),
              ),
              if (stepRepeat)
                Card(
                  color: cs.primaryContainer,
                  child: ListTile(
                    key: const Key('panelRepeatHint'),
                    leading: const Icon(Icons.repeat),
                    title: const Text('Włączyć powtarzanie, dopóki trzymam?'),
                    subtitle: const Text('przy głośności i jasności zwykle tak'),
                    trailing: TextButton(
                      key: const Key('panelRepeatYes'),
                      onPressed: () => setState(() => _repeat = true),
                      child: const Text('Tak'),
                    ),
                  ),
                ),
            ],
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TextButton(
                  key: const Key('panelActionCancel'),
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Anuluj'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  key: const Key('panelActionPick'),
                  onPressed: _result == null ? null : _done,
                  child: const Text('Wybierz'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ wybór punktu (stan, drugi wiersz, nagłówek)

/// Wynik wyboru punktu; point null = „bez” (pierwsza pozycja).
class _PointChoice {
  const _PointChoice(this.point);

  final PanelPoint? point;
}

class PanelPointScreen extends StatefulWidget {
  const PanelPointScreen({
    super.key,
    required this.hub,
    required this.panel,
    required this.title,
    required this.noneLabel,
    required this.filter,
    this.current,
    this.withUnit = false,
  });

  final DeviceHub hub;
  final PairedDevice panel;
  final String title;
  final String noneLabel;
  final bool Function(DataPoint p) filter;
  final PanelPoint? current;

  /// Drugi wiersz: jednostka i miejsca po przecinku z `describe`.
  final bool withUnit;

  @override
  State<PanelPointScreen> createState() => _PanelPointScreenState();
}

class _PanelPointScreenState extends State<PanelPointScreen> {
  late PairedDevice? _device = widget.current == null ? null : widget.hub.device(widget.current!.device);
  List<DataPoint>? _points;

  @override
  void initState() {
    super.initState();
    if (_device != null) _load(_device!);
  }

  Future<void> _load(PairedDevice d) async {
    setState(() {
      _device = d;
      _points = null;
    });
    final pts = await pointsOf(widget.hub, d);
    if (mounted && _device == d) setState(() => _points = pts.where(widget.filter).toList());
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final d = _device;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Card(
            child: ListTile(
              key: const Key('panelPointNone'),
              leading: const Icon(Icons.block),
              title: Text(widget.noneLabel),
              onTap: () => Navigator.pop(context, const _PointChoice(null)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
            child: Text('Urządzenie', style: t.titleSmall?.copyWith(color: cs.primary)),
          ),
          Card(
            child: Column(
              children: [
                for (final x in panelTargets(widget.hub, widget.panel))
                  ListTile(
                    key: Key('panelPointDevice-${x.id}'),
                    title: Text(x.name),
                    subtitle: Text(x.typeLabel),
                    trailing: d?.id == x.id ? Icon(Icons.check_circle, color: cs.primary) : null,
                    onTap: () => _load(x),
                  ),
              ],
            ),
          ),
          if (d != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
              child: Text('Punkt', style: t.titleSmall?.copyWith(color: cs.primary)),
            ),
            if (_points == null) const LinearProgressIndicator(),
            if (_points != null && _points!.isEmpty) const Text('To urządzenie nie ma pasujących punktów.'),
            Card(
              child: Column(
                children: [
                  for (final p in _points ?? const <DataPoint>[])
                    ListTile(
                      key: Key('panelPointPick-${p.key}'),
                      title: Text(p.name),
                      subtitle: Text('${p.key}${p.unit == null ? '' : ' · ${p.unit}'}'),
                      selected: widget.current?.device == d.id && widget.current?.point == p.key,
                      onTap: () => Navigator.pop(
                        context,
                        _PointChoice(
                          PanelPoint(
                            d.id,
                            p.key,
                            unit: widget.withUnit ? p.unit : null,
                            decimals: widget.withUnit && p.unit != null ? p.decimals : null,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
