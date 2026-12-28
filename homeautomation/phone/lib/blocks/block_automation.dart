// Automatyka z jednym albo kilkoma stosami, każdy z własnym „Kiedy”. Czysty Dart, bez interfejsu.
//
// Hub nie zna stosów: każdy to osobna reguła, a `group` i `order` (hub przechowuje je bez zmian) mówią aplikacji, że
// to jedna automatyka. Dzięki temu stosy nie blokują się nawzajem. Automatyka z jednym stosem nie ma tych pól.

import '../models/hub.dart';
import '../models/json_utils.dart';
import 'block_model.dart';

/// Reguły z huba zebrane w automatyki: stosy po kolei, automatyki w kolejności pierwszego wystąpienia.
List<List<Automation>> groupRules(List<Automation> rules) {
  final out = <String, List<Automation>>{};
  for (final a in rules) {
    // Osobny przedrostek, żeby nazwa grupy nie zlała się z id zwykłej reguły.
    out.putIfAbsent(a.group == null ? 'r ${a.id}' : 'g ${a.group}', () => []).add(a);
  }
  for (final l in out.values) {
    l.sort((a, b) => a.order != b.order ? a.order.compareTo(b.order) : a.id.compareTo(b.id));
  }
  return out.values.toList();
}

/// Bloki odłożone na bok i ich miejsce na płótnie; bez miejsca układa je edytor.
class AsideGroup {
  AsideGroup(this.doc, {this.x, this.y});

  final RuleDoc doc;
  final double? x, y;

  AsideGroup clone() => AsideGroup(doc.clone(), x: x, y: y);

  Json toJson() => {
    if (x != null && y != null) ...{'x': x!.roundToDouble(), 'y': y!.roundToDouble()},
    ...switch (doc.piece) {
      final CondBlock c => {'if': CondBlock.toList(c)},
      final OvalBlock v => v.toJson(),
      _ => {
        'then': [for (final s in doc.then) s.toJson()],
      },
    },
  };

  /// null = zapis uszkodzony albo pusty.
  static AsideGroup? fromJson(Object? j, int hat) {
    if (j is! Map) return null;
    List<Json> list(Object? v) => [
      for (final x in (v is List ? v : const []))
        if (x is Map) x.cast<String, dynamic>(),
    ];
    final x = j['x'], y = j['y'], conds = list(j['if']);
    final doc = RuleDoc.aside(
      hat,
      steps: StepBlock.fromList(list(j['then'])),
      piece: conds.isNotEmpty
          ? CondBlock.fromList(conds)
          : OvalBlock.fromJson({
              for (final k in const ['device', 'point', 'var', 'calc', 'a', 'b'])
                if (j.containsKey(k)) k: j[k],
            }),
    );
    return doc.isEmpty ? null : AsideGroup(doc, x: x is num ? x.toDouble() : null, y: y is num ? y.toDouble() : null);
  }
}

class AutomationDoc {
  AutomationDoc._(this.stacks, this._loadedIds, [List<AsideGroup>? aside]) : aside = aside ?? [];

  /// Nowa automatyka; [when] - gotowe „Kiedy”, które nie liczy się jako zmiana.
  factory AutomationDoc.empty({String name = '', Json? when}) => AutomationDoc._(
    [
      RuleDoc.of(Automation(id: '', name: name, when: [?when])),
    ],
    const [''],
  );

  /// Scena: jeden stos bez „Kiedy”; [scene] - jej nazwa i kroki (`then`), null = nowa.
  factory AutomationDoc.scene(Automation? scene, {String name = ''}) =>
      AutomationDoc._([RuleDoc.of(scene ?? Automation(id: '', name: name), scene: true)], [scene?.id ?? '']);

  /// [rules] - co najmniej jedna reguła, w kolejności z [groupRules].
  factory AutomationDoc.of(List<Automation> rules) => AutomationDoc._(
    [for (final (i, a) in rules.indexed) RuleDoc.of(a, hat: hatId - i)],
    [for (final a in rules) a.id],
  );

  /// Szkic z [toDraft]; [rules] - wersja z huba (pusta lista: nowa automatyka).
  factory AutomationDoc.fromDraft(Json j, List<Automation> rules, {bool scene = false}) {
    final name = j['name'] is String ? j['name'] as String : '';
    final stacks = <RuleDoc>[];
    for (final s in (j['stacks'] is List ? j['stacks'] as List : const [])) {
      if (s is! Map) continue;
      final id = '${s['id'] ?? ''}';
      final source = rules.where((a) => a.id == id).firstOrNull ?? Automation(id: id, name: name);
      stacks.add(RuleDoc.fromDraft(s.cast<String, dynamic>(), source, hat: hatId - stacks.length, scene: scene));
    }
    if (stacks.isEmpty && scene) return AutomationDoc.scene(rules.firstOrNull, name: name);
    if (stacks.isEmpty) return rules.isEmpty ? AutomationDoc.empty(name: name) : AutomationDoc.of(rules);
    return AutomationDoc._(stacks, rules.isEmpty ? const [''] : [for (final a in rules) a.id]);
  }

  /// Zawsze co najmniej jeden.
  final List<RuleDoc> stacks;
  final List<String> _loadedIds;

  /// Bloki odłożone na bok. Nie należą do reguły: nie ma ich w [changed], [toDraft], [problems] ani w zapisie.
  final List<AsideGroup> aside;

  /// Id „Kiedy” grup na boku (bez bloku na ekranie), z dala od stosów.
  static const _asideHat = hatId - 1000000;

  Iterable<RuleDoc> get _docs => [...stacks, for (final g in aside) g.doc];

  List<Json> asideJson() => [for (final g in aside) g.toJson()];

  void loadAside(Object? saved) {
    aside.clear();
    for (final j in (saved is List ? saved : const [])) {
      final g = AsideGroup.fromJson(j, _nextAside);
      if (g != null) aside.add(g);
    }
  }

  int get _nextAside => aside.fold(_asideHat, (m, g) => g.doc.hat < m ? g.doc.hat : m) - 1;

  /// Grupa na boku, w której jest blok [id].
  AsideGroup? asideOf(int? id) =>
      id == null ? null : aside.where((g) => g.doc.hat == id || g.doc.find(id) != null).firstOrNull;

  AsideGroup putAside({List<StepBlock> steps = const [], Block? piece, double? x, double? y}) {
    final g = AsideGroup(
      RuleDoc.aside(_nextAside, steps: steps, piece: piece),
      x: x,
      y: y,
    );
    aside.add(g);
    return g;
  }

  /// Znikają grupy, z których wszystko zabrano.
  void tidy() => aside.removeWhere((g) => g.doc.isEmpty);

  bool get isScene => stacks.first.scene;

  String get name => stacks.first.name;
  set name(String v) {
    for (final s in stacks) {
      s.name = v;
    }
  }

  bool get enabled => stacks.any((s) => s.enabled);
  set enabled(bool v) {
    for (final s in stacks) {
      s.enabled = v;
    }
  }

  List<String> get _ids => [for (final s in stacks) s.source.id];

  /// Doszedł albo zniknął stos, albo zmieniła się kolejność.
  bool get _regrouped => _ids.join('\n') != _loadedIds.join('\n');

  bool get changed => _regrouped || stacks.any((s) => s.changed);

  /// Formularz pokazuje jedną regułę i nie zna wszystkich bloków.
  bool get fitsForm => stacks.length == 1 && _loadedIds.length == 1 && !stacks.single.beyondForm;

  AutomationDoc clone() =>
      AutomationDoc._([for (final s in stacks) s.clone()], _loadedIds, [for (final g in aside) g.clone()]);

  Json toDraft() => {
    'name': name,
    'stacks': [
      for (final s in stacks) {'id': s.source.id, ...s.toDraft()},
    ],
  };

  /// Reguły do huba, po jednej na stos; [newId] - id pierwszego stosu nowej automatyki, [taken] - grupy innych
  /// automatyk. Grupa raz nadana zostaje, także po usunięciu stosu, od którego ma nazwę.
  List<Automation> toAutomations({String newId = '', Set<String> taken = const {}}) {
    final list = [for (final s in stacks) s.toAutomation(id: s.source.id.isEmpty ? newId : null)];
    if (!_regrouped) return list;
    // Starsza aplikacja gubi `group`: reguła wypada z grupy, która dalej nazywa się od niej. Nowa grupa nie może się
    // z tamtą zlać.
    final group =
        stacks.map((s) => s.source.group).nonNulls.firstOrNull ??
        [for (final a in list) a.id].firstWhere((id) => !taken.contains(id), orElse: () => hubDocId(name));
    return [
      for (final (i, a) in list.indexed)
        a.copyWith(
          extra: {
            for (final e in a.extra.entries)
              if (e.key != 'group' && e.key != 'order') e.key: e.value,
            if (list.length > 1) ...{'group': group, 'order': i},
          },
        ),
    ];
  }

  // ---- stosy

  /// Stos (albo grupa na boku), w którym jest blok albo „Kiedy” [id].
  RuleDoc? stackOf(int? id) => id == null ? null : _docs.where((s) => s.hat == id || s.find(id) != null).firstOrNull;

  /// Nowy stos na końcu.
  RuleDoc addStack([EventBlock? event]) {
    var id = hubDocId('$name ${stacks.length + 1}');
    while (_ids.contains(id) || _loadedIds.contains(id)) {
      id = '${id}x';
    }
    final hat = stacks.fold(hatId, (m, s) => s.hat < m ? s.hat : m) - 1;
    final s = RuleDoc.of(
      Automation(id: id, name: name, enabled: enabled),
      hat: hat,
    );
    if (event != null) s.when.add(event);
    stacks.add(s);
    return s;
  }

  void removeStack(int hat) {
    if (stacks.length > 1) stacks.removeWhere((s) => s.hat == hat);
  }

  void moveStack(int hat, {required bool up}) {
    final i = stacks.indexWhere((s) => s.hat == hat), to = i + (up ? -1 : 1);
    if (i < 0 || to < 0 || to >= stacks.length) return;
    stacks.insert(to, stacks.removeAt(i));
  }

  // ---- bloki: to samo co w [RuleDoc], we właściwym stosie

  Block? find(int? id) => stackOf(id)?.find(id);

  RuleDoc _of(int owner) => stackOf(owner)!;

  List<StepBlock> listOf(ListRef ref) => _of(ref.owner).listOf(ref);

  GapRef? place(int id) => stackOf(id)?.place(id);
  List<StepBlock> from(int id) => stackOf(id)?.from(id) ?? const [];

  Iterable<SlotRef> get slots => _docs.expand((s) => s.slots);

  Block? slotValue(SlotRef s) => stackOf(s.owner)?.slotValue(s);

  void setSlot(SlotRef s, Block? v) => _of(s.owner).setSlot(s, v);

  bool canTake(SlotRef s, OvalBlock v, Set<String> features, {bool wrap = false}) =>
      stackOf(s.owner)?.canTake(s, v, features, wrap: wrap) ?? false;

  void putOval(SlotRef s, OvalBlock v, {bool wrap = false}) => _of(s.owner).putOval(s, v, wrap: wrap);

  num? numberAt(SlotRef s) => stackOf(s.owner)?.numberAt(s);

  void setNumber(SlotRef s, num v) => _of(s.owner).setNumber(s, v);

  void settle(bool? Function(OvalBlock v) yesNo, {AutomationDoc? before}) {
    for (final s in _docs) {
      s.settle(yesNo, before: before?.find);
    }
  }

  bool isHole(SlotRef s) => stackOf(s.owner)?.isHole(s) ?? false;

  SlotRef? slotOf(int id) => stackOf(id)?.slotOf(id);

  bool canPut(SlotRef s, CondBlock node) => stackOf(s.owner)?.canPut(s, node) ?? false;

  bool putCond(SlotRef s, CondBlock node) => _of(s.owner).putCond(s, node);

  bool canInsert(GapRef gap, StepBlock s, {List<StepBlock> more = const []}) =>
      stackOf(gap.list.owner)?.canInsert(gap, s, more: more) ?? false;

  Block? remove(int id) => stackOf(id)?.remove(id);

  bool canMove(int id, {required bool up}) => _of(id).canMove(id, up: up);

  void move(int id, {required bool up}) => _of(id).move(id, up: up);

  List<BlockProblem> problems({Set<String> features = const {}, bool? Function(OvalBlock v)? yesNo}) => [
    for (final s in stacks)
      for (final p in s.problems(features: features, yesNo: yesNo))
        // Przy kilku stosach „Dodaj, co ma się stać” musi pokazać, którego dotyczy.
        (block: p.block ?? (p.slot == null && stacks.length > 1 ? s.hat : null), slot: p.slot, text: p.text),
  ];
}
