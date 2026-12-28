// Ekran „Zmienne”: bieżące wartości, zmiana ręczna, nazwa, gdzie używana, usuwanie.

import 'package:flutter/material.dart';

import '../blocks/block_sheets.dart';
import '../controllers/device_hub.dart';
import '../data/automation_store.dart';
import '../data/errors.dart';
import '../data/hub_vars.dart';
import '../models/hub.dart';
import '../models/hub_var.dart';
import 'variable_dialog.dart';

class VariablesScreen extends StatefulWidget {
  const VariablesScreen({super.key, required this.hub, required this.service, required this.vars});

  final DeviceHub hub;
  final HubAutomations service;
  final HubVars vars;

  @override
  State<VariablesScreen> createState() => _VariablesScreenState();
}

class _VariablesScreenState extends State<VariablesScreen> {
  /// null = jeszcze nie wiadomo, gdzie zmienne są używane.
  List<Automation>? _rules;
  bool _failed = false;

  /// Wartości w drodze do huba.
  final _sending = <String, Object>{};

  HubVars get vars => widget.vars;

  @override
  void initState() {
    super.initState();
    _loadRules();
  }

  Future<void> _loadRules() async {
    try {
      final info = await widget.service.load();
      if (mounted) setState(() => _rules = info.items);
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _set(HubVar v, Object value) async {
    setState(() => _sending[v.id] = value);
    try {
      await vars.set(v.id, value);
    } on ThermostatException catch (e) {
      if (mounted) _snack(e.message);
    } finally {
      if (mounted) setState(() => _sending.remove(v.id));
    }
  }

  Future<void> _setNumber(HubVar v, Object? now) async {
    final n = await pickNumber(
      context,
      v.name,
      now is num ? now : 0,
      format: v.text,
      min: -maxVarNumber.toDouble(),
      max: maxVarNumber.toDouble(),
      step: v.control.step ?? 1,
    );
    if (n != null && mounted) await _set(v, n);
  }

  ({List<String> rules, List<String> scenes})? _users(HubVar v) =>
      _rules == null ? null : varUsers(v.id, _rules!, widget.hub.scenes);

  String _usage(HubVar v) {
    final u = _users(v);
    if (u == null) return _failed ? 'Nie wiadomo, gdzie jest używana.' : 'Sprawdzam, gdzie jest używana…';
    final all = [...u.rules, for (final s in u.scenes) 'scena $s'];
    return all.isEmpty ? 'Nieużywana' : 'Używana w: ${all.join(', ')}';
  }

  Future<void> _remove(HubVar v) async {
    // Lista mogła się zmienić od otwarcia ekranu, a tu decyduje o usunięciu.
    _failed = false;
    await _loadRules();
    if (!mounted) return;
    final u = _failed ? null : _users(v), used = u != null && (u.rules.isNotEmpty || u.scenes.isNotEmpty);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        Widget list(String title, List<String> names) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(ctx).textTheme.titleSmall),
            for (final n in names) Text('• $n'),
          ],
        );
        return AlertDialog(
          title: Text('Usunąć „${v.name}”?'),
          scrollable: true,
          content: Column(
            key: const Key('varUsers'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              if (u == null)
                const Text('Nie udało się sprawdzić, czy korzystają z niej automatyki i sceny.')
              else if (!used)
                const Text('Nie korzysta z niej żadna automatyka ani scena.')
              else ...[
                if (u.rules.isNotEmpty) list('Automatyki, które z niej korzystają:', u.rules),
                if (u.scenes.isNotEmpty) list('Sceny, które z niej korzystają:', u.scenes),
                const Text('Zostaną zapisane, ale warunki z tą zmienną nie będą spełnione, a kroki nic nie zrobią.'),
              ],
              const Text('Jej wartości nie da się przywrócić.'),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
            FilledButton(
              key: const Key('varRemove'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(used ? 'Usuń mimo to' : 'Usuń'),
            ),
          ],
        );
      },
    );
    if (ok != true || !mounted) return;
    try {
      await vars.remove(v.id);
    } on ThermostatException catch (e) {
      if (mounted) _snack(e.message);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([vars.changes, widget.hub]),
    builder: (context, _) {
      final all = vars.all, config = vars.hub.canConfig;
      final wide = MediaQuery.sizeOf(context).width - 880, side = wide > 0 ? wide / 2 : 0.0;
      return Scaffold(
        appBar: AppBar(title: const Text('Zmienne')),
        floatingActionButton: config && all.length < maxHubVars
            ? FloatingActionButton.extended(
                key: const Key('newVariable'),
                heroTag: null,
                onPressed: () => showVariableDialog(context, vars),
                icon: const Icon(Icons.add),
                label: const Text('Zmienna'),
              )
            : null,
        body: ListView(
          padding: EdgeInsets.fromLTRB(side, 0, side, 96),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Text(
                all.isEmpty
                    ? 'Nie ma jeszcze zmiennych. Zmienna pamięta jedną wartość dla wszystkich automatyk i scen, '
                          'np. „Goście” (tak / nie) albo „Ile razy otwarto drzwi” (liczba).'
                    : 'Zmianę wartości hub traktuje jak każdą inną: może uruchomić automatyki.',
              ),
            ),
            if (all.length >= maxHubVars)
              const ListTile(leading: Icon(Icons.info_outline), title: Text('Hub mieści $maxHubVars zmiennych.')),
            for (final v in all) _tile(v, config: config),
          ],
        ),
      );
    },
  );

  Widget _tile(HubVar v, {required bool config}) {
    final now = _sending[v.id] ?? vars.value(v);
    final enabled = vars.hub.canControl && !_sending.containsKey(v.id);
    return Padding(
      key: Key('variable-${v.id}'),
      padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(v.name, style: Theme.of(context).textTheme.titleMedium),
                Text(_usage(v), maxLines: 3, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (v.number)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.38),
              child: OutlinedButton(
                key: Key('variableSet-${v.id}'),
                onPressed: enabled ? () => _setNumber(v, now) : null,
                child: Text(v.text(now), textAlign: TextAlign.center),
              ),
            )
          else ...[
            Text(v.text(now)),
            const SizedBox(width: 8),
            Switch(key: Key('variableSet-${v.id}'), value: now == true, onChanged: enabled ? (x) => _set(v, x) : null),
          ],
          if (config)
            PopupMenuButton<String>(
              key: Key('variableMenu-${v.id}'),
              onSelected: (x) => x == 'edit' ? showVariableDialog(context, vars, edit: v) : _remove(v),
              itemBuilder: (_) => [
                PopupMenuItem(value: 'edit', child: Text(v.number ? 'Zmień nazwę i jednostkę' : 'Zmień nazwę')),
                const PopupMenuItem(value: 'delete', child: Text('Usuń')),
              ],
            ),
        ],
      ),
    );
  }
}
