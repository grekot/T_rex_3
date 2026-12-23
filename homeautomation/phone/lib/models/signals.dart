// Sygnały huba (docs/API.md „Sygnały”, hub 0.3.64): nazwy, kto je wysyła i kto na nie czeka. Zbierane z reguł, scen
// i Config paneli, bo nigdzie nie ma ich osobnej listy.

import 'dart:convert';

import 'hub.dart';
import 'json_utils.dart';
import 'panel.dart';
import 'scene.dart';

/// Tyle bajtów UTF-8 mieści nazwa w hubie i w panelu.
const maxSignalBytes = 32;

String? signalNameError(String name) =>
    utf8.encode(name).length > maxSignalBytes ? 'Za długa nazwa, polskie litery liczą się podwójnie.' : null;

/// Nazwa z [names], która różni się od [name] tylko wielkością liter; hub porównuje je dokładnie.
String? signalLookalike(String name, Iterable<String> names) {
  final low = name.toLowerCase();
  return names.contains(name) ? null : names.where((n) => n.toLowerCase() == low).firstOrNull;
}

/// Sygnały użyte gdziekolwiek w kawałku JSON-a reguły albo sceny; [active] - bez pominiętych kroków.
Set<String> signalNames(Object? j, {bool active = false}) => switch (j) {
  final List<Object?> l => {for (final x in l) ...signalNames(x, active: active)},
  final Map<Object?, Object?> m => {
    if (m['event'] case final String e when e.isNotEmpty) e,
    for (final e in m.entries)
      if (e.key != 'set' && !(active && e.key == 'skip')) ...signalNames(e.value, active: active),
  },
  _ => {},
};

/// Panel z domu; [config] null = aplikacja go jeszcze nie zna.
typedef SignalPanel = ({String id, String name, Json? config});

enum SenderKind { key, rule, scene }

/// Kto wysyła sygnał: klawisz panelu, automatyka albo scena.
class SignalSender {
  const SignalSender.key(this.id, this.name, String this.page, String this.keyName, {required this.hold})
    : kind = SenderKind.key,
      enabled = true;
  const SignalSender.rule(this.id, this.name, {required this.enabled})
    : kind = SenderKind.rule,
      page = null,
      keyName = null,
      hold = false;
  const SignalSender.scene(this.id, this.name)
    : kind = SenderKind.scene,
      page = null,
      keyName = null,
      hold = false,
      enabled = true;

  final SenderKind kind;

  /// Panel, reguła (wspólne dla stosów jednej automatyki) albo scena.
  final String id;
  final String name;

  /// Id strony panelu i klawisz (`R2`).
  final String? page;
  final String? keyName;
  final bool hold;
  final bool enabled;

  String get text => switch (kind) {
    SenderKind.key => '$name, $keyName, ${hold ? 'przytrzymanie' : 'krótko'}',
    SenderKind.rule => '${enabled ? '' : 'wyłączona '}automatyka „$name”',
    SenderKind.scene => 'scena „$name”',
  };
}

/// „1 automatyka”, „2 automatyki”, „5 automatyk”.
String _count(int n, String one, String few, String many) =>
    '$n ${n == 1 ? one : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14) ? few : many)}';

extension SignalOrder on Iterable<String> {
  /// Do list wyboru, bez względu na wielkość liter.
  List<String> sorted() => toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}

/// Co dom wie o sygnałach.
class SignalBook {
  const SignalBook({this.rules, this.scenes = const [], this.panels = const []});

  /// Reguły huba; null = jeszcze nieznane.
  final List<Automation>? rules;
  final List<Scene> scenes;
  final List<SignalPanel> panels;

  static String _group(Automation a) => a.group ?? a.id;

  List<SignalSender> _keys([String? name]) => [
    for (final p in panels)
      for (final page in PanelConfig.fromJson(p.config).pages)
        for (final b in page.buttons)
          for (final (action, hold) in [(b.press, false), (b.hold, true)])
            if (action?.event != null && (name == null || action!.event == name))
              SignalSender.key(p.id, p.name, page.id, b.key, hold: hold),
  ];

  /// Wszystkie nazwy po kolei alfabetu.
  List<String> get names => {
    for (final a in rules ?? const <Automation>[]) ...signalNames([a.when, a.then]),
    for (final s in scenes) ...signalNames([for (final a in s.actions) a.toJson()]),
    for (final p in panels)
      for (final page in PanelConfig.fromJson(p.config).pages)
        for (final b in page.buttons) ...[?b.press?.event, ?b.hold?.event],
  }.sorted();

  /// Najpierw klawisze, potem automatyki (włączone na początku) i sceny. [exceptRule] - bez tej reguły: krok nie
  /// uruchamia reguły, w której jest.
  List<SignalSender> senders(String name, {String? exceptRule}) {
    final sending = <String, SignalSender>{};
    for (final a in rules ?? const <Automation>[]) {
      if (a.id == exceptRule || !signalNames(a.then, active: true).contains(name)) continue;
      if (sending[_group(a)]?.enabled ?? false) continue;
      sending[_group(a)] = SignalSender.rule(_group(a), a.name, enabled: a.enabled);
    }
    return [
      ..._keys(name),
      ...sending.values.where((s) => s.enabled),
      ...sending.values.where((s) => !s.enabled),
      for (final s in scenes)
        if (signalNames([for (final a in s.actions) a.toJson()], active: true).contains(name))
          SignalSender.scene(s.id, s.name),
    ];
  }

  /// Reguły, które czekają na sygnał.
  List<Automation> listeners(String name) => [
    for (final a in rules ?? const <Automation>[])
      if (a.when.any((w) => w['event'] == name)) a,
  ];

  /// Wiadomo o wszystkich, którzy mogliby wysłać sygnał.
  bool get complete => rules != null && panels.every((p) => p.config != null);

  /// Dopisek pod „kiedy przyjdzie sygnał”: „Panel salon, R2, krótko i 1 inny”; null = nic nie wiadomo na pewno.
  String? caption(String name, {String? exceptRule}) {
    if (name.isEmpty) return null;
    final all = senders(name, exceptRule: exceptRule);
    if (all.isEmpty) return complete ? 'żaden klawisz go nie wysyła' : null;
    final key = all.first.kind == SenderKind.key, more = all.length - 1;
    final first = '${key ? '' : 'wysyła '}${all.first.text}';
    if (more == 0) return first;
    return '$first i ${_count(more, key ? 'inny' : 'inna', 'inne', 'innych')}';
  }

  /// Ile automatyk ruszy: „słuchają 2 automatyki”; `none` = żadna. Null = reguły jeszcze nieznane.
  ({String text, bool none})? listening(String name) {
    if (rules == null) return null;
    final all = listeners(name),
        on = {
          for (final a in all)
            if (a.enabled) _group(a),
        }.length;
    if (on == 0) {
      return (text: all.isEmpty ? 'żadna automatyka nie słucha' : 'słucha tylko wyłączona automatyka', none: true);
    }
    final few = on > 1 && on % 10 >= 2 && on % 10 <= 4 && (on % 100 < 12 || on % 100 > 14);
    return (text: 'słucha${few ? 'ją' : ''} ${_count(on, 'automatyka', 'automatyki', 'automatyk')}', none: false);
  }
}
