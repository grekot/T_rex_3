// Okno zmiennej huba: nowa (z ekranu „Zmienne”, z półki i z pola w bloku) albo zmiana nazwy i wyglądu liczby.

import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/errors.dart';
import '../data/hub_vars.dart';
import '../models/hub_var.dart';

/// Zapisuje w hubie i zwraca zmienną; null = anulowano. [edit] - istniejąca zmienna; [number] - typ narzucony przez
/// blok, z którego otwarto okno.
Future<HubVar?> showVariableDialog(BuildContext context, HubVars vars, {HubVar? edit, bool? number}) =>
    showDialog<HubVar>(
      context: context,
      builder: (_) => _VariableDialog(vars: vars, edit: edit, number: number),
    );

class _VariableDialog extends StatefulWidget {
  const _VariableDialog({required this.vars, this.edit, this.number});

  final HubVars vars;
  final HubVar? edit;
  final bool? number;

  @override
  State<_VariableDialog> createState() => _VariableDialogState();
}

class _VariableDialogState extends State<_VariableDialog> {
  late final _name = TextEditingController(text: widget.edit?.name);
  late final _unit = TextEditingController(text: widget.edit?.unit);
  final _start = TextEditingController(text: '0');
  late bool _number = widget.edit?.number ?? widget.number ?? false;
  late int? _decimals = widget.edit?.decimals;
  bool _yes = false, _saving = false;
  String? _error;

  bool get _isNew => widget.edit == null;

  @override
  void dispose() {
    _name.dispose();
    _unit.dispose();
    _start.dispose();
    super.dispose();
  }

  List<HubVar> get _others => [
    for (final v in widget.vars.all)
      if (v.id != widget.edit?.id) v,
  ];

  static num? _parse(String s) {
    final v = num.tryParse(s.trim().replaceAll(',', '.').replaceAll('−', '-'));
    return v != null && v.isFinite && v.abs() <= maxVarNumber ? varNumber(v) : null;
  }

  String? get _unitError => utf8.encode(_unit.text.trim()).length > maxVarUnitBytes ? 'Za długa jednostka.' : null;

  bool get _ready =>
      !_saving &&
      _name.text.trim().isNotEmpty &&
      varNameError(_name.text.trim(), _others) == null &&
      (!_number || (_unitError == null && (!_isNew || _parse(_start.text) != null)));

  Future<void> _save() async {
    if (!_ready) return;
    final name = _name.text.trim(), unit = _unit.text.trim(), was = widget.edit;
    final v = HubVar(
      id: was?.id ?? newVarId(name, [for (final v in _others) v.id]),
      name: name,
      number: _number,
      start: was?.start ?? (_number ? _parse(_start.text) : _yes),
      unit: _number && unit.isNotEmpty ? unit : null,
      decimals: _number ? _decimals : null,
      extra: was?.extra ?? const {},
    );
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.vars.define(v);
      if (mounted) Navigator.pop(context, v);
    } on ThermostatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), fixed = widget.number;
    void refresh(Object? _) => setState(() {});
    return AlertDialog(
      title: Text(_isNew ? 'Nowa zmienna' : 'Zmienna „${widget.edit!.name}”'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          TextField(
            key: const Key('varName'),
            controller: _name,
            autofocus: _isNew,
            decoration: InputDecoration(
              labelText: 'Nazwa',
              hintText: _number ? 'np. Ile razy otwarto drzwi' : 'np. Goście',
              errorText: varNameError(_name.text.trim(), _others),
              errorMaxLines: 3,
            ),
            onChanged: refresh,
            onSubmitted: (_) => _save(),
          ),
          if (_isNew && fixed == null)
            RadioGroup<bool>(
              groupValue: _number,
              onChanged: (v) => setState(() => _number = v!),
              child: const Column(
                children: [
                  RadioListTile(
                    key: Key('varBool'),
                    value: false,
                    contentPadding: EdgeInsets.zero,
                    title: Text('Tak / nie'),
                  ),
                  RadioListTile(
                    key: Key('varNumber'),
                    value: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('Liczba'),
                  ),
                ],
              ),
            ),
          if (_isNew && fixed != null)
            Text(fixed ? 'Ten blok potrzebuje liczby.' : 'Ten blok potrzebuje zmiennej tak / nie.'),
          if (_number) ...[
            if (_isNew)
              TextField(
                key: const Key('varStart'),
                controller: _start,
                keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
                decoration: InputDecoration(
                  labelText: 'Wartość na początek',
                  errorText: _parse(_start.text) == null ? 'Wpisz liczbę od −1000000 do 1000000.' : null,
                  errorMaxLines: 3,
                ),
                onChanged: refresh,
              ),
            TextField(
              key: const Key('varUnit'),
              controller: _unit,
              decoration: InputDecoration(
                labelText: 'Jednostka (można pominąć)',
                hintText: 'np. °C',
                errorText: _unitError,
              ),
              onChanged: refresh,
            ),
            DropdownButtonFormField<int?>(
              key: const Key('varDecimals'),
              initialValue: _decimals,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Miejsca po przecinku'),
              items: [
                const DropdownMenuItem(value: null, child: Text('tyle, ile trzeba')),
                for (var i = 0; i <= maxVarDecimals; i++) DropdownMenuItem(value: i, child: Text('$i')),
              ],
              onChanged: (v) => setState(() => _decimals = v),
            ),
          ] else if (_isNew)
            SwitchListTile(
              key: const Key('varStartYes'),
              contentPadding: EdgeInsets.zero,
              title: Text('Na początek: ${_yes ? 'tak' : 'nie'}'),
              value: _yes,
              onChanged: (v) => setState(() => _yes = v),
            ),
          Text(
            _isNew
                ? 'Zmienna od razu zapisze się w hubie. Typu nie da się potem zmienić.'
                : 'Bieżąca wartość i bloki z tą zmienną zostają bez zmian.',
            style: theme.textTheme.bodySmall,
          ),
          if (_error != null)
            Text(
              _error!,
              key: const Key('varError'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Anuluj')),
        FilledButton(
          key: const Key('varSave'),
          onPressed: _ready ? _save : null,
          child: Text(_saving ? 'Zapisuję…' : (_isNew ? 'Utwórz' : 'Zapisz')),
        ),
      ],
    );
  }
}
