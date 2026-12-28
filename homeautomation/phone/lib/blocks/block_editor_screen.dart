// Edytor automatyki z puzli (plan AUTOMATYZACJE-PUZLE.md pkt 3): płótno z regułą, półka z klockami, próba, zapis.
// Ten sam edytor układa sceny ([BlockEditorScreen.scene]): bez „Kiedy”, stosów i włącznika.
// Telefon: półka na dole, klocek podnosi się po przytrzymaniu. Szerokie okno: półka z lewej, mysz przeciąga od razu.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb, listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../controllers/device_controller.dart';
import '../controllers/device_hub.dart';
import '../data/automation_store.dart';
import '../data/errors.dart';
import '../data/hub_api.dart';
import '../data/hub_vars.dart';
import '../data/room_store.dart';
import '../models/calc.dart';
import '../models/clock.dart';
import '../models/dashboard.dart' show newLocalId;
import '../models/describe.dart';
import '../models/device_type.dart';
import '../models/hub.dart';
import '../models/hub_var.dart';
import '../models/json_utils.dart';
import '../models/output_schedule.dart';
import '../models/scene.dart';
import '../models/signals.dart';
import '../ui/clock_bubble.dart' show showBubbleDialog;
import '../ui/signal_dialog.dart';
import '../ui/variable_dialog.dart';
import '../ui/widgets.dart' show showTextInputDialog;
import 'block_automation.dart';
import 'block_catalog.dart';
import '../platform.dart';
import 'block_drafts.dart';
import 'block_layout.dart';
import 'block_model.dart';
import 'block_places.dart';
import 'block_sheets.dart';
import 'block_shelf.dart';
import 'block_text.dart';
import 'block_trial.dart';

/// Tyle trzyma się klocek palcem, zanim się podniesie (krócej = przewijanie).
const blockLiftDelay = Duration(milliseconds: 260);

/// Tyle reguł mieści hub; każdy stos to jedna.
const _maxRules = 50;

const _newRuleName = 'Nowa reguła';

/// Tyle liter mieści nazwa sceny na kafelku (jak w formularzu).
const _sceneNameLength = 24;

/// Margines reguły na płótnie i miejsce pod nią.
const _padX = 12.0, _padTop = 14.0, _padBottom = 80.0;

enum _DragKind { step, cond, value, event }

class _DragState {
  _DragState({
    required this.block,
    required this.kind,
    required this.grab,
    required this.at,
    this.more = const [],
    this.before,
  });

  final Block block;

  /// Kroki pod [block], które idą razem z nim.
  final List<StepBlock> more;
  final _DragKind kind;

  /// Punkt chwycenia względem rogu klocka (piksele ekranu).
  final Offset grab;

  /// Palec (współrzędne globalne).
  Offset at;

  /// Reguła sprzed podniesienia; null = klocek z półki.
  final AutomationDoc? before;

  /// Miejsca liczone raz, na regule bez podniesionego klocka.
  List<PlacedGap> gaps = const [];
  List<PlacedSlot> slots = const [];

  /// Stosy i grupy na boku; krok wchodzi do nich tylko z bliska.
  List<Rect> areas = const [];
  GapRef? gap;
  SlotRef? slot;

  /// „Kiedy”, do którego dojdzie podniesione zdarzenie.
  int? overHat;

  /// Zdarzenie zacznie osobny stos.
  bool overNew = false;
  bool overBin = false;

  /// Zostanie na boku, poza regułą.
  bool aside = false;

  bool get fresh => before == null;
}

/// Czynność na zaznaczonym bloku: pasek pod płótnem, boczna kolumna i menu. [run] null = teraz niedostępna.
typedef _Action = ({String id, String label, VoidCallback? run, IconData icon, bool delete});

class BlockEditorScreen extends StatefulWidget {
  const BlockEditorScreen({
    super.key,
    required this.hub,
    required HubAutomations this.service,
    this.initial,
    this.more = const [],
    this.draftId,
    this.start,
    this.info = const AutomationsInfo(),
    this.catalog,
    this.vars,
    this.drafts,
    this.openForm,
    this.trialStep = const Duration(milliseconds: 1100),
    this.now,
  }) : scene = null,
       saveScene = null,
       openSceneForm = null,
       loadInfo = null;

  /// Scena: te same bloki bez „Kiedy”. Ekran zwraca zapisaną [Scene]. [service] - hub, który ją wykona (próba);
  /// null = bez huba, scenę wykona telefon.
  const BlockEditorScreen.scene({
    super.key,
    required this.hub,
    required Future<void> Function(Scene scene) this.saveScene,
    this.scene,
    this.service,
    this.draftId,
    this.info = const AutomationsInfo(),
    this.loadInfo,
    this.catalog,
    this.vars,
    this.drafts,
    this.openSceneForm,
    this.trialStep = const Duration(milliseconds: 1100),
    this.now,
  }) : initial = null,
       start = null,
       more = const [],
       openForm = null;

  final DeviceHub hub;
  final HubAutomations? service;

  /// Scena do zmiany; null = nowa.
  final Scene? scene;
  final Future<void> Function(Scene scene)? saveScene;

  /// „Edytuj w formularzu” dla sceny; zwraca zapisaną scenę.
  final Future<Scene?> Function(BuildContext context, Scene scene)? openSceneForm;

  /// Dane z huba, których ekran scen jeszcze nie ma (bloki, słońce, nazwy timerów).
  final Future<AutomationsInfo> Function()? loadInfo;

  bool get isScene => saveScene != null;

  /// Reguła z huba; null = nowa.
  final Automation? initial;

  /// Pozostałe stosy tej automatyki (reguły z tej samej grupy, po kolei).
  final List<Automation> more;

  /// Szkic nowej reguły do otwarcia.
  final String? draftId;

  /// Gotowe „Kiedy” nowej reguły.
  final Json? start;

  /// Lista z huba: `blocks`, wschód i zachód, pozostałe reguły (podpowiedzi id dymków).
  final AutomationsInfo info;

  /// Do testów i podglądu; normalnie z [hub].
  final BlockCatalog? catalog;
  final HubVars? vars;
  final RuleDrafts? drafts;

  /// „Edytuj w formularzu”; zwraca id zapisanej reguły, null = nie zapisano.
  final Future<String?> Function(BuildContext context, Automation rule)? openForm;

  final Duration trialStep;
  final DateTime? now;

  @override
  State<BlockEditorScreen> createState() => BlockEditorScreenState();
}

@visibleForTesting
class BlockEditorScreenState extends State<BlockEditorScreen> {
  /// Edytujemy scenę, nie automatykę.
  bool get _isScene => widget.isScene;

  /// Wersja z huba: stosy automatyki albo jedna scena (nazwa i kroki).
  late final List<Automation> _sources = [
    if (widget.scene case final s?)
      Automation(id: s.id, name: s.name, then: [for (final a in s.actions) a.toJson()], updatedAt: s.updatedAt)
    else ...[
      ?widget.initial,
      ...widget.more,
    ],
  ];
  late AutomationDoc doc = _fromHub();

  AutomationDoc _fromHub() => _isScene
      ? AutomationDoc.scene(_sources.firstOrNull)
      : _sources.isEmpty
      ? AutomationDoc.empty(name: _newRuleName, when: widget.start)
      : AutomationDoc.of(_sources);

  late AutomationsInfo _info = widget.info;
  final _undo = <AutomationDoc>[];
  final _redo = <AutomationDoc>[];

  /// Co hub ma teraz: id reguły → treść. Kilka stosów zapisuje się po kolei, więc po błędzie część może już tam być.
  late final Map<String, String> _onHub = {for (final a in _sources) a.id: _body(a)};
  bool _wrote = false;

  /// Id pierwszego stosu nowej automatyki, to samo przy ponowionym zapisie.
  String? _newId;

  static String _body(Automation a) => jsonEncode(a.toJson()..remove('updatedAt'));

  /// Zmienne huba; null = bez huba.
  late final HubVars? _vars =
      widget.vars ??
      switch (widget.service?.hub ?? widget.hub.hubs.firstOrNull) {
        null => null,
        final h => HubVars.of(h),
      };

  BlockCatalog _withVars(BlockCatalog c) => switch (_vars) {
    final v? when v.known => c.withVars(v.all, v.value),
    _ => c,
  };

  /// Zmienne, dla których powstała półka.
  late String _varsSeen = _varsNow();
  String _varsNow() =>
      '${_features.contains(varFeature)} $_calc ${[for (final v in _withVars(_catalog).vars ?? const <HubVar>[]) '${v.id} ${v.toJson()}']}';

  /// Config z definicjami może przyjść po otwarciu edytora, a zmienną można też dodać gdzie indziej.
  void _varsChanged() {
    if (!mounted || _varsNow() == _varsSeen) return;
    setState(() => _useCatalog(_catalog));
  }

  /// Świeżo utworzona zmienna: klocki na półce są na początek z nią.
  String? _newVar;

  late BlockCatalog _catalog = _withVars(widget.catalog ?? BlockCatalog.now(widget.hub));
  late BlockText _text = _newText();
  BlockText _newText() => BlockText(
    _catalog,
    scene: _isScene,
    calc: _calc,
    senders: (name, block) => _signals.caption(name, exceptRule: doc.stackOf(block)?.source.id),
  );

  @visibleForTesting
  BlockText get textForTest => _text;

  /// Sygnały domu razem z tym, co jest teraz na płótnie; liczone raz na odświeżenie ekranu.
  SignalBook get _signals => _signalBook ??= _catalog.signals(
    _infoKnown
        ? [
            if (!_isScene)
              for (final s in doc.stacks)
                Automation(
                  id: s.source.id,
                  name: doc.name,
                  enabled: s.enabled,
                  when: [for (final w in s.when) w.json],
                  then: [for (final x in s.then) x.toJson()],
                  extra: const {'group': ' '},
                ),
            for (final a in _info.items)
              if (_sources.every((s) => s.id != a.id) || _isScene) a,
          ]
        : null,
    exceptScene: widget.scene?.id,
  );
  SignalBook? _signalBook;

  /// Reguły huba są już znane: scena wczytuje je po otwarciu, a lista automatyk mogła się jeszcze nie wczytać.
  late bool _infoKnown = widget.loadInfo == null && !identical(widget.info, const AutomationsInfo());

  final _panels = <DeviceController<Object?, Object?>>{};
  List<Object?> _panelConfigs = const [];

  /// Config panelu może przyjść dopiero po otwarciu edytora, a mówi, który klawisz wysyła sygnał.
  void _watchPanels() {
    for (final d in widget.hub.devices) {
      final c = d.type == DeviceType.panel ? widget.hub.controller(d.id) : null;
      if (c != null && _panels.add(c)) c.addListener(_panelChanged);
    }
    _panelConfigs = [for (final c in _panels) c.config];
  }

  void _panelChanged() {
    final now = [for (final c in _panels) c.config];
    if (mounted && !listEquals(now, _panelConfigs)) setState(() => _panelConfigs = now);
  }

  List<ShelfGroup>? _groups;
  String _groupsTimer = '';

  /// Pusta reguła zaczyna od „Kiedy”, inna od urządzeń.
  late int _group = widget.initial == null && widget.start == null || _isScene ? 0 : 1;

  int? _sel;
  SlotRef? _slot;

  /// Bloki wskazane przez sprawdzanie albo przez hub.
  Set<int> _marked = const {};
  List<String> _hubProblems = const [];

  late final RuleDrafts _drafts = widget.drafts ?? RuleDrafts(widget.hub.homeId, scenes: _isScene);
  late final String _draftId = _sources.firstOrNull?.id ?? widget.draftId ?? RuleDrafts.newKey();
  bool _fromDraft = false;
  bool _saving = false;

  String? _message;
  Timer? _messageTimer;

  // próba
  List<TrialStep> _trial = const [];
  int _trialAt = -1;
  Timer? _trialTimer;

  /// Czeka na odpowiedź huba.
  bool _testing = false;

  // przeciąganie
  _DragState? _drag;
  OverlayEntry? _fly;
  Timer? _scrollTimer;

  final _focus = FocusNode(debugLabel: 'puzle');
  final _canvas = GlobalKey();
  final _viewport = GlobalKey();
  final _bin = GlobalKey();
  final _scroll = ScrollController();

  /// Ostatni układ i szerokość, dla której powstał.
  @visibleForTesting
  BlockScene scene = BlockScene();
  double _width = 360;

  /// Szerokość płótna w jednostkach układu i prawa krawędź stosów.
  double _view = 360, _stacksRight = 0;

  /// „Upuść tutaj” w czasie przeciągania na wąskim ekranie; bliskość bloków nad nim się nie liczy.
  Rect? _asideDrop;
  double _scale = 1;
  TextStyle _font = const TextStyle();

  Set<String> get _features {
    for (final h in widget.hub.hubs) {
      final fromState = hubBlocks(h.stateJson);
      if (fromState.isNotEmpty) return {..._info.blocks, ...fromState};
    }
    return _info.blocks;
  }

  /// Hub umie liczyć.
  bool get _calc => _features.contains(calcFeature);

  @override
  void initState() {
    super.initState();
    unawaited(_openDraft());
    if (widget.catalog == null) unawaited(_loadCatalog());
    if (widget.loadInfo != null) unawaited(_loadInfo());
    _watchPanels();
    _varsSeen = _varsNow();
    _vars?.changes.addListener(_varsChanged);
    _watchRooms();
  }

  /// Id urządzenia → nazwa pokoju, do podpisów na liście urządzeń.
  Map<String, String> _rooms = const {};
  StreamSubscription<Object?>? _roomsSub;

  void _watchRooms() {
    try {
      // Magazyn wg konta huba, bo strona nie ma [Services].
      _roomsSub = AccountRoomStore(widget.hub.cloud).watch().listen(
        (rooms) => _rooms = {
          for (final r in rooms)
            for (final d in r.devices) d: r.name,
        },
        onError: (Object _) {},
      );
    } on Object {
      // Bez pokoi podpis ma sam model.
    }
  }

  Future<void> _loadInfo() async {
    try {
      final i = await widget.loadInfo!().timeout(const Duration(seconds: 10));
      if (!mounted) return;
      setState(() {
        _info = i;
        _infoKnown = true;
        _groups = null;
      });
    } on Object {
      // Hub nie odpowiada: zostają bloki z jego stanu, a próba liczy w telefonie.
    }
  }

  Future<void> _loadCatalog() async {
    final c = await BlockCatalog.load(widget.hub);
    if (!mounted) return;
    setState(() => _useCatalog(c));
  }

  void _useCatalog(BlockCatalog c) {
    _catalog = _withVars(c);
    _varsSeen = _varsNow();
    _text = _newText();
    _groups = null;
    _watchPanels();
  }

  Future<void> _openDraft() async {
    final j = (await _drafts.load())[_draftId], aside = (await _drafts.aside())[_draftId];
    if (!mounted) return;
    // Ktoś zdążył już coś zmienić: szkic przepada jak dotąd, ale bloki na boku dochodzą.
    if (_undo.isNotEmpty) {
      if (aside == null || doc.aside.isNotEmpty) return;
      setState(() => doc.loadAside(aside));
      return unawaited(_drafts.putAside(_draftId, doc.asideJson()));
    }
    final d = j == null ? null : AutomationDoc.fromDraft(j, _sources, scene: _isScene);
    setState(() {
      if (d != null && d.changed) {
        doc = d;
        _fromDraft = true;
      }
      doc.loadAside(aside);
      _asideBefore = doc.asideJson();
    });
  }

  /// Bloki na boku z chwili otwarcia: wracają po „Odrzuć zmiany”.
  List<Json> _asideBefore = const [];

  /// Jest coś do zapisania. Nowa automatyka ma szkic także wtedy, gdy wszystko leży na boku.
  bool get _unsaved => doc.changed || (_isNew && doc.aside.isNotEmpty);

  /// Zapisane jako [id]: szkic znika, bloki na boku zostają.
  Future<void> _saved(String id) async {
    await _drafts.put(_draftId, null);
    if (id == _draftId) return;
    await _drafts.putAside(_draftId, const []);
    await _drafts.putAside(id, doc.asideJson());
  }

  @override
  void dispose() {
    _browserMenu(over: false, open: false);
    _messageTimer?.cancel();
    _trialTimer?.cancel();
    _scrollTimer?.cancel();
    _fly?.remove();
    unawaited(_roomsSub?.cancel());
    _vars?.changes.removeListener(_varsChanged);
    for (final c in _panels) {
      c.removeListener(_panelChanged);
    }
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------------------------- zmiany i historia

  void _mutate(VoidCallback change) {
    doc.settle(_yesNo);
    final before = doc.clone();
    setState(() {
      _stopTrial();
      change();
      _commit(before);
    });
  }

  /// Po zmianie: historia, szkic; oznaczone kłopoty już nieaktualne.
  void _commit(AutomationDoc before) {
    doc.tidy();
    doc.settle(_yesNo, before: before);
    if (_same(before, doc)) return;
    _undo.add(before);
    if (_undo.length > 100) _undo.removeAt(0);
    _redo.clear();
    _changed();
  }

  static bool _same(AutomationDoc a, AutomationDoc b) =>
      '${a.toDraft()} ${a.asideJson()}' == '${b.toDraft()} ${b.asideJson()}';

  void _changed() {
    _marked = const {};
    _hubProblems = const [];
    if (doc.stackOf(_sel) == null) _sel = null;
    if (_slot != null && (doc.find(_slot!.owner) == null || !doc.isHole(_slot!))) _slot = null;
    unawaited(_drafts.put(_draftId, _unsaved ? doc.toDraft() : null));
    unawaited(_drafts.putAside(_draftId, doc.asideJson()));
  }

  /// Zmiana układu, po której reguła mogłaby wejść głębiej, niż pozwala hub: wtedy zostaje po staremu.
  void _guarded(int id, VoidCallback change) {
    (int, int) depth() => switch (doc.stackOf(id)) {
      null => (0, 0),
      final s => (s.ifDepth, s.condDepth),
    };
    doc.settle(_yesNo);
    final before = doc.clone();
    final (steps, conds) = depth();
    String? stop;
    setState(() {
      _stopTrial();
      change();
      final (s, c) = depth();
      if (s > maxIfDepth && s > steps) stop = _tooDeep;
      if (c > maxCondDepth && c > conds) stop = _tooDeepCond;
      stop == null ? _commit(before) : doc = before;
    });
    if (stop != null) _say(stop!);
  }

  static const _tooDeep = 'Za głęboko: „jeżeli” i „powtórz” mogą być razem na $maxIfDepth poziomach.';
  static const _tooDeepCond = 'Za głęboko: „i”, „lub” i „nie” mogą być razem na $maxCondDepth poziomach.';

  static const _tooDeepCalc = 'Za głęboko: działania mogą być jedno w drugim na $maxCalcDepth poziomach.';

  void _step(List<AutomationDoc> from, List<AutomationDoc> to) {
    if (from.isEmpty || _drag != null) return;
    setState(() {
      _stopTrial();
      to.add(doc);
      doc = from.removeLast();
      _changed();
    });
  }

  void _select(int? id, {SlotRef? slot}) => setState(() {
    _stopTrial();
    _sel = id;
    _slot = slot;
    final conds = _groupList.indexWhere((g) => g.color == BlockColor.cond);
    final stay = const {BlockColor.op, BlockColor.variable}.contains(_groupList[_group].color);
    if (slot != null && conds >= 0 && !stay) _group = conds;
  });

  void _say(String text, [Duration time = const Duration(milliseconds: 3200)]) {
    _messageTimer?.cancel();
    setState(() => _message = text);
    _messageTimer = Timer(time, () => setState(() => _message = null));
  }

  List<ShelfGroup> get _groupList {
    final timer = _timers().firstOrNull ?? 'Timer 1';
    if (timer != _groupsTimer) _groups = null;
    _groupsTimer = timer;
    if (_groups case final known?) return known;
    final groups = _groups = shelfGroups(
      _catalog,
      features: _features,
      timer: timer,
      scene: _isScene,
      sceneId: widget.scene?.id,
      hub: !_isScene || _hasHub,
      newVar: _newVar,
    );
    // Grupa zmiennych znika, gdy hub przestaje podawać, co umie.
    if (_group >= groups.length) _group = 0;
    return groups;
  }

  /// Jest hub, więc to on wykona scenę, a nie telefon.
  bool get _hasHub => widget.service != null;

  /// Nazwy timerów: najpierw z tej automatyki, potem z pozostałych.
  Set<String> _timers() => {
    for (final s in doc.stacks) ...timerNames(s.toDraft()),
    ...timerNames(doc.asideJson()),
    for (final a in _info.items) ...timerNames([a.when, a.then]),
  };

  /// Stos, na którym teraz pracuje użytkownik: z zaznaczeniem, a bez niego ostatni.
  RuleDoc get _stack =>
      [doc.stackOf(_sel), doc.stackOf(_slot?.owner)].where(doc.stacks.contains).firstOrNull ?? doc.stacks.last;

  String _sentence(Block b) => _text.sentence(doc.stackOf(b.id) ?? doc.stacks.first, b);

  String _hatText(RuleDoc s) => s.scene
      ? s.name
      : s.when.isEmpty
      ? 'puste'
      : s.when.map((w) => _text.sentence(s, w)).join(', albo ');

  /// Wybór stosu, gdy jest ich kilka; null = anulowano.
  Future<RuleDoc?> _pickStack(String title) async {
    if (doc.stacks.length == 1) return doc.stacks.single;
    final hat = await pickOption<int>(context, title, [
      for (final s in doc.stacks) (value: s.hat, label: 'Kiedy ${_hatText(s)}', note: null),
    ]);
    return mounted ? doc.stackOf(hat) : null;
  }

  void _addStack([EventBlock? event]) {
    late RuleDoc s;
    _mutate(() {
      s = doc.addStack(event);
      _sel = event?.id ?? s.hat;
      _slot = null;
      _group = 0;
    });
    _reveal(s.hat);
  }

  void _removeStack(RuleDoc s) {
    _mutate(() {
      doc.removeStack(s.hat);
      _sel = null;
    });
    _say('Stos usunięty. „Cofnij” go przywróci.');
  }

  // ---------------------------------------------------------------------------------------------- dotykanie półki

  @visibleForTesting
  void selectForTest(int id) => _select(id);

  @visibleForTesting
  void addFromShelf(ShelfItem item) => _add(_create(item));

  /// Bloki z półki, w których urządzenie jest tylko podpowiedzią: jego wybór zaczyna się od listy urządzeń.
  final _suggested = <int>{};

  Block _create(ShelfItem item) {
    final b = item.create();
    _suggested.addAll([
      b.id,
      if (b case CmpCond(:final left, :final other)) ...[?left?.id, ?other?.id],
      if (b case WaitStep(:final cond?)) cond.id,
    ]);
    return b;
  }

  /// Wstawia klocek bez przeciągania: przy zaznaczonym bloku albo w pierwsze pasujące miejsce.
  void _add(Block b) {
    switch (b) {
      case EventBlock():
        final s = _sel == null ? doc.stacks.where((s) => s.when.isEmpty).firstOrNull ?? _stack : _stack;
        _mutate(() {
          s.when.add(b);
          _sel = b.id;
          _slot = null;
        });
        _reveal(s.hat);
      case StepBlock():
        final gap = _gapFor(b);
        if (gap == null) return _say(_tooDeep);
        _mutate(() {
          doc.listOf(gap.list).insert(gap.index, b);
          _sel = b.id;
          _slot = null;
        });
        _reveal(b.id);
      case CondBlock():
        final slot = _slotFor();
        if (slot == null) {
          return _say(
            'Najpierw dodaj albo dotknij blok „jeżeli”${_features.contains('wait') ? ' albo „czekaj, aż”' : ''}.',
          );
        }
        _putCond(slot, b);
      case OvalBlock():
        final slot = _slotFor(b);
        if (slot == null) {
          return _say(
            b is CalcBlock
                ? 'Najpierw dotknij miejsca na działanie: liczby w „ustaw … na”, „zmień … o” albo w porównaniu.'
                : 'Pomiar pasuje do porównania, np. „… > 20”. Dodaj je z grupy Operatory.',
          );
        }
        if (!_open(slot, b, wrap: true)) return _say(_whyNot(slot, b));
        var pushed = false;
        _mutate(() {
          pushed = _put(slot, b, wrap: true);
          _sel = b.id;
          _slot = null;
        });
        if (pushed) _say(_pushedText);
    }
  }

  /// Wkłada owal; działanie, które przez to wypadło, zostaje na boku. True = coś wypadło.
  bool _put(SlotRef slot, OvalBlock b, {bool wrap = false}) {
    final old = wrap && b is CalcBlock ? null : doc.slotValue(slot);
    final at = _asideBelow ? null : scene.slots.where((s) => s.ref == slot).firstOrNull?.rect.topLeft;
    doc.putOval(slot, b, wrap: wrap);
    if (old is! CalcBlock) return false;
    doc.putAside(
      steps: const [],
      piece: old,
      x: at == null ? null : _stacksRight + 24,
      y: at == null ? null : math.max(_padTop, at.dy - asideLabel),
    );
    return true;
  }

  static const _pushedText = 'Poprzednie działanie leży teraz na boku i się nie liczy.';

  void _putCond(SlotRef slot, CondBlock b) {
    if (!doc.canPut(slot, b)) return _say(_tooDeepCond);
    var joined = false;
    _mutate(() {
      joined = doc.putCond(slot, b);
      final hole = b.hole;
      _sel = hole == null ? b.id : null;
      _slot = hole == null ? null : (owner: b.id, key: hole);
    });
    if (joined) _say(_joinedText);
  }

  String get _joinedText => _features.contains('any')
      ? 'Połączone słowem „i”. Dotknij go, żeby zmienić na „lub”.'
      : 'Połączone słowem „i”: muszą być spełnione oba warunki.';

  /// Za zaznaczonym blokiem; puste „jeżeli” i „powtórz” przyjmuje do środka. Bez zaznaczenia - na końcu.
  GapRef? _gapFor(StepBlock b) {
    final sel = doc.find(_sel), stack = _stack;
    final place = sel is StepBlock ? doc.place(sel.id) : null;
    final tries = <GapRef>[
      if (sel is StepBlock)
        for (final l in sel.lists)
          if (l.steps.isEmpty) (list: (owner: sel.id, key: l.key), index: 0),
      if (place != null) (list: place.list, index: place.index + 1),
      (list: stack.mainRef, index: stack.then.length),
    ];
    return tries.where((g) => doc.canInsert(g, b)).firstOrNull;
  }

  /// Miejsce na owal [v], a bez niego na warunek. Zaznaczone miejsce wygrywa także wtedy, gdy [v] do niego nie pasuje:
  /// lepiej powiedzieć dlaczego, niż wstawić gdzie indziej.
  SlotRef? _slotFor([OvalBlock? v]) {
    final value = v != null, sel = doc.find(_sel);
    final slots = [
      for (final s in doc.slots)
        if (RuleDoc.isValueSlot(s) == value && (value || _open(s, null))) s,
    ];
    if (_slot != null && slots.contains(_slot)) return _slot;
    SlotRef of(String key) => (owner: sel!.id, key: key);
    if (value) {
      switch (sel) {
        case VarStep() when slots.contains(of('right')):
          return of('right');
        case CmpCond(:final left):
          return left != null && _open(of('right'), v, wrap: true) ? of('right') : of('left');
        // Pomiar wchodzi w zaznaczone działanie, a nowe działanie je obejmuje.
        case CalcBlock(:final a, :final unary) when v is ValueBlock:
          return of(a == null || unary ? 'x' : 'y');
        default:
      }
    } else if (sel is CondStep) {
      return of('if');
    } else if (sel is VarStep && slots.contains(of('set'))) {
      return of('set');
    }
    if (sel is OvalBlock == value && sel is! StepBlock && sel != null) {
      final own = doc.slotOf(sel.id);
      if (own != null && slots.contains(own)) return own;
    }
    // Puste miejsca na boku tylko, gdy użytkownik właśnie tam pracuje.
    return slots
        .where(
          (s) =>
              doc.isHole(s) &&
              (doc.asideOf(s.owner) == null || doc.asideOf(_sel) != null) &&
              (v == null || _open(s, v, wrap: true)),
        )
        .firstOrNull;
  }

  /// true = tak / nie, false = liczba, null = nie wiadomo.
  bool? _yesNo(OvalBlock v) => switch (v) {
    CalcBlock() => false,
    ValueBlock(:final device, :final point) => _catalog.isYesNo(device, point),
  };

  /// Jakiego typu owal pasuje do gniazda; null = każdy.
  bool? _want(SlotRef? s) {
    if (s == null) return null;
    bool? of(OvalBlock? v) => v == null ? null : _yesNo(v);
    return switch (doc.find(s.owner)) {
      CalcBlock() => false,
      VarStep(:final op, :final variable) => op == VarOp.add ? false : of(ValueBlock.variable(variable)),
      final CmpCond c => of(s.key == 'left' ? c.other : c.left),
      _ => null,
    };
  }

  /// Owal [v] jest tego typu, co trzeba; dwa razy „tak / nie” hub porównuje razem z działaniami.
  bool _fits(SlotRef s, OvalBlock v) {
    final want = _want(s), got = _yesNo(v);
    if (want != null && got != null && want != got) return false;
    return !(want == true && doc.find(s.owner) is CmpCond) || _calc;
  }

  /// Gniazdo przyjmuje blok: owal [v], a bez niego warunek. [wrap] jak w [RuleDoc.putOval].
  bool _open(SlotRef s, OvalBlock? v, {bool wrap = false}) => v == null
      ? s.key != 'set' || _calc || ((doc.find(s.owner) as VarStep?)?.asks ?? false)
      : _fits(s, v) && doc.canTake(s, v, _features, wrap: wrap);

  String _whyNot(SlotRef s, OvalBlock v) => !_fits(s, v)
      ? (_want(s) ?? false ? 'Tu pasuje tylko coś, co jest „tak” albo „nie”.' : 'Tu pasuje tylko liczba.')
      : v is CalcBlock || doc.find(s.owner) is CalcBlock
      ? _tooDeepCalc
      : 'Hub nie zna jeszcze takiego porównania. Zaktualizuj go.';

  /// Zmienne i pomiary, które można włożyć w gniazdo [s]; null = blok leży sam na boku.
  List<CatalogPoint> _places(SlotRef? s) {
    if (s == null) return _measures;
    final want = _want(s);
    bool can(CatalogPoint? p) => p != null && _open(s, ValueBlock(p.device.id, p.point.key));
    return [
      for (final group in [
        if (want != true) _catalog.varNumbers,
        if (want ?? _calc) _catalog.varYesNo,
        want ?? false ? _catalog.yesNoStates : _catalog.numbers,
      ])
        if (can(group.firstOrNull)) ...group,
    ];
  }

  bool _canPick(SlotRef s) => _places(s).isNotEmpty || (_calc && _want(s) != true);

  void _setOval(SlotRef s, OvalBlock? v, {bool wrap = false}) => _mutate(() {
    if (doc.find(s.owner) == null) return;
    v == null ? doc.setSlot(s, null) : doc.putOval(s, v, wrap: wrap);
    if (v is CalcBlock) _sel = v.id;
  });

  /// Zamiast liczby w gnieździe [s]: zmienna, pomiar albo działanie.
  Future<void> _pickOval(SlotRef s, String title) async {
    final places = _places(s);
    var op = '';
    if (_calc && _want(s) != true) {
      final v = await pickOption<String>(context, title, [
        if (places.isNotEmpty) (value: '', label: 'Zmienna albo pomiar…', note: null),
        ..._ops,
      ]);
      if (v == null || !mounted) return;
      op = v;
    }
    if (op.isNotEmpty) return _wrap(s, op);
    final p = await pickPlace(context, title, _catalog, places, rooms: _rooms);
    if (p != null && mounted) _setOval(s, ValueBlock(p.device.id, p.point.key));
  }

  static const List<SheetOption<String>> _ops = [
    (value: 'add', label: '+  dodaj', note: null),
    (value: 'sub', label: '−  odejmij', note: null),
    (value: 'mul', label: '×  pomnóż', note: null),
    (value: 'div', label: '÷  podziel', note: null),
    (value: 'mod', label: 'reszta z dzielenia', note: 'Np. co trzecie otwarcie drzwi.'),
    (value: 'min', label: 'mniejsza z dwóch', note: null),
    (value: 'max', label: 'większa z dwóch', note: null),
    (value: 'round', label: 'zaokrąglij do całości', note: null),
    (value: 'abs', label: 'bez znaku minus', note: null),
  ];

  /// Nowe działanie obejmuje to, co siedzi w gnieździe [s].
  void _wrap(SlotRef s, String op) {
    final c = CalcBlock.fresh(op);
    if (!_open(s, c, wrap: true)) return _say(_whyNot(s, c));
    _setOval(s, c, wrap: true);
  }

  Future<void> _pickWrap(SlotRef s) async {
    final op = await pickOption<String>(context, 'Działanie', _ops);
    if (op != null && mounted) _wrap(s, op);
  }

  // ---------------------------------------------------------------------------------------------- pasek czynności

  static _Action _action(String id, String label, IconData icon, VoidCallback? run, {bool delete = false}) =>
      (id: id, label: label, run: run, icon: icon, delete: delete);

  List<_Action> _actions() {
    if (_trialAt >= 0) return const [];
    const a = _action;
    final stack = _stack;
    final mode = a(
      'mode',
      'Gdy już trwa: ${stack.restart ? restartText : singleText}',
      Icons.sync,
      () => unawaited(_pickMode(stack.hat)),
    );
    if (isHat(_sel) && _isScene) {
      return [a('name', 'Zmień nazwę', Icons.edit_outlined, () => unawaited(_rename()))];
    }
    if (isHat(_sel)) {
      void shift(bool up) {
        _mutate(() => doc.moveStack(stack.hat, up: up));
        _reveal(stack.hat);
      }

      return [
        mode,
        if (stack != doc.stacks.first) a('up', 'Stos wyżej', Icons.arrow_upward, () => shift(true)),
        if (stack != doc.stacks.last) a('down', 'Stos niżej', Icons.arrow_downward, () => shift(false)),
        if (stack.when.isNotEmpty)
          a(
            'clear',
            stack.when.length == 1 ? 'Usuń zdarzenie' : 'Usuń wszystkie zdarzenia',
            Icons.delete_outline,
            () => _mutate(() => stack.when.clear()),
            delete: true,
          ),
        if (doc.stacks.length > 1)
          a('stack', 'Usuń cały stos', Icons.delete_sweep_outlined, () => _removeStack(stack), delete: true),
      ];
    }
    final b = doc.find(_sel);
    SlotRef right(Block b) => (owner: b.id, key: 'right');
    void remove() => _mutate(() {
      doc.remove(b!.id);
      _sel = b is EventBlock ? stack.hat : null;
    });
    final delete = a('delete', 'Usuń', Icons.delete_outline, remove, delete: true);
    final side = doc.asideOf(b?.id)?.doc, below = b is StepBlock ? doc.from(b.id).length : 0;
    final aside = [
      // Leży już sam na boku: nie ma czego odkładać.
      if (b != null && b.id != side?.piece?.id && !(side?.then.length == 1 && side!.then.single.id == b.id))
        a('aside', 'Odłóż na bok', Icons.move_down, () => _putAside(b)),
      if (b != null && below > 1 && side?.then.first.id != b.id)
        a('asideAll', 'Odłóż na bok z blokami poniżej', Icons.low_priority, () => _putAside(b, below: true)),
    ];
    switch (b) {
      case null:
        return const [];
      case EventBlock():
        return [
          if (b.kind == EventKind.state || b.kind == EventKind.number) ?_heldAction(b, b.json['for']),
          mode,
          a('delete', 'Usuń zdarzenie', Icons.delete_outline, remove, delete: true),
        ];
      case StepBlock():
        return [
          if (b is WaitStep) ?_heldAction(b, b.held),
          if (b is VarStep && (b.other != null || b.asks))
            a(
              'number',
              b.op == VarOp.add
                  ? 'Zmień o liczbę'
                  : (b.yesNo || _want(right(b)) == true)
                  ? 'Ustaw na tak / nie'
                  : 'Ustaw na liczbę',
              Icons.pin_outlined,
              () => _setOval(right(b), null),
            )
          else if (b is VarStep && b.op != VarOp.toggle && !b.yesNo && _canPick(right(b)))
            a(
              'other',
              _calc ? 'Zmienna, pomiar albo działanie' : 'Zapisz pomiar',
              _calc ? Icons.calculate_outlined : Icons.save_alt,
              () => unawaited(_pickSaved(b)),
            ),
          if (b is IfStep)
            b.otherwise == null
                ? a('else', 'Dodaj „w przeciwnym razie”', Icons.alt_route, () => _toggleElse(b))
                : a('else', 'Bez „w przeciwnym razie”', Icons.alt_route, () => _toggleElse(b)),
          if (doc.canMove(b.id, up: true))
            a('up', 'Wyżej', Icons.arrow_upward, () {
              _mutate(() => doc.move(b.id, up: true));
              _reveal(b.id);
            }),
          if (doc.canMove(b.id, up: false))
            a('down', 'Niżej', Icons.arrow_downward, () {
              _mutate(() => doc.move(b.id, up: false));
              _reveal(b.id);
            }),
          a('copy', 'Powiel', Icons.copy, () => _duplicate(b)),
          if (b.skipped || (_features.contains('skip') && !(b is LeafStep && b.kind == StepKind.unknown)))
            a(
              'skip',
              b.skipped ? 'Włącz blok' : 'Pomiń blok',
              b.skipped ? Icons.visibility_outlined : Icons.visibility_off_outlined,
              () => _guarded(b.id, () => (doc.find(b.id)! as StepBlock).skipped = !b.skipped),
            ),
          ...aside,
          delete,
        ];
      case OvalBlock():
        final slot = doc.slotOf(b.id);
        return [
          if (_calc && slot != null && _yesNo(b) != true)
            a('calc', 'Policz z tym…', Icons.calculate_outlined, () => unawaited(_pickWrap(slot))),
          if (b case CalcBlock(a: final first?) when slot != null)
            a('first', 'Zostaw pierwsze', Icons.filter_1, () {
              _setOval(slot, first);
              _select(first.id);
            }),
          ...aside,
          delete,
        ];
      case CondBlock():
        void wrap(CondBlock op) => _putCond(doc.slotOf(b.id)!, op);
        void replace(CondBlock? c) => _guarded(b.id, () {
          doc.setSlot(doc.slotOf(b.id)!, c);
          _sel = c?.id;
        });
        return [
          a('and', '… i …', Icons.add_link, () => wrap(JoinCond(null, null))),
          if (_features.contains('any'))
            a('or', '… lub …', Icons.call_split, () => wrap(JoinCond(null, null, any: true))),
          if (b is NotCond)
            a('not', 'Bez „nie”', Icons.block, () => replace(b.a))
          else if (_features.contains('not'))
            a('not', 'nie …', Icons.block, () => wrap(NotCond(null))),
          if (b is JoinCond) a('first', 'Zostaw pierwszy', Icons.filter_1, () => replace(b.a ?? b.b)),
          if (b is CmpCond && b.other != null)
            a(
              'number',
              b.right is bool ? 'Porównaj z tak / nie' : 'Porównaj z liczbą',
              Icons.pin_outlined,
              () => _setOval(right(b), null),
            )
          else if (b is CmpCond && _canPick(right(b)))
            a(
              'other',
              _calc ? 'Porównaj z czymś innym' : 'Porównaj z pomiarem',
              Icons.compare_arrows,
              () => unawaited(_pickOther(b)),
            ),
          if (b is CmpCond || (b is LeafCond && b.kind == LeafKind.state)) ?_heldAction(b, condFor(b)),
          ...aside,
          delete,
        ];
    }
  }

  static const _asideText = 'Na boku: te bloki się nie wykonują, dopóki ich nie wstawisz do stosu.';

  /// Zabiera blok z reguły ([below] - razem z krokami pod nim) i kładzie obok stosów, a na telefonie pod nimi.
  void _putAside(Block b, {bool below = false}) {
    final top = scene.bodies.where((x) => x.id == b.id).firstOrNull?.rect.top, free = !_asideBelow && top != null;
    _mutate(() {
      final steps = [
        if (b is StepBlock) ...below ? doc.from(b.id) : [b],
      ];
      doc.remove(b.id);
      for (final s in steps) {
        doc.remove(s.id);
      }
      doc.putAside(
        steps: steps,
        piece: b is StepBlock ? null : b,
        x: free ? _stacksRight + 24 : null,
        y: free ? math.max(_padTop, top - asideLabel) : null,
      );
      _sel = b.id;
      _slot = null;
    });
    _reveal(b.id);
    _say(_asideText);
  }

  /// Drugi pomiar, zmienna albo działanie zamiast wartości.
  Future<void> _pickOther(CmpCond b) => _pickOval((owner: b.id, key: 'right'), 'Z czym porównać');

  /// Pomiary i zmienne do porównań.
  List<CatalogPoint> get _measures => [if (_features.contains(varFeature)) ..._catalog.varNumbers, ..._catalog.numbers];

  /// „ustaw zmienną na” i „zmień o” coś innego niż wpisana wartość.
  Future<void> _pickSaved(VarStep b) =>
      _pickOval((owner: b.id, key: 'right'), b.op == VarOp.add ? 'O ile zmienić' : 'Co zapisać');

  /// Zmienna z listy albo nowa; [number] - tylko tego typu. null = anulowano.
  Future<HubVar?> _pickVariable(String now, {bool? number}) async {
    final list = [
      for (final v in _catalog.vars ?? const <HubVar>[])
        if (number == null || v.number == number) v,
    ];
    final vars = _vars, create = vars != null && vars.hub.canConfig;
    if (list.isEmpty && !create) {
      _say('Nie ma jeszcze takiej zmiennej. Utworzy ją osoba, która może zmieniać ustawienia huba.');
      return null;
    }
    final id = list.isEmpty
        ? ''
        : await pickOption<String>(context, 'Zmienna', [
            for (final v in list)
              (
                value: v.id,
                label: v.name,
                note: '${v.number ? 'liczba' : 'tak / nie'}, teraz ${v.text(_catalog.varValue(v))}',
              ),
            if (create) (value: '', label: 'Nowa zmienna…', note: null),
          ], selected: now.isEmpty ? null : now);
    if (id == null || !mounted) return null;
    return id.isEmpty ? _createVariable(number: number) : list.firstWhere((v) => v.id == id);
  }

  Future<HubVar?> _createVariable({bool? number}) async {
    final v = await showVariableDialog(context, _vars!, number: number);
    if (v == null || !mounted) return null;
    setState(() {
      _newVar = v.id;
      _useCatalog(_catalog);
    });
    return v;
  }

  /// Pole ze zmienną na bloku [b].
  Future<void Function(Block)?> _editVariable(Block b) async {
    // Zdarzenie i „ustaw” przyjmą każdy typ, reszta tylko swój.
    final (now, number) = switch (b) {
      EventBlock(:final json) => ('${json['var']}', null),
      LeafCond(:final json) => ('${json['var']}', false),
      VarStep(:final variable, :final op) => (
        variable,
        switch (op) {
          VarOp.set => null,
          VarOp.add => true,
          VarOp.toggle => false,
        },
      ),
      ValueBlock(:final id, :final point) => (
        varIdOf(point) ?? '',
        switch (_want(doc.slotOf(id))) {
          final want? => !want,
          null => _calc ? null : true,
        },
      ),
      _ => ('', null),
    };
    final v = await _pickVariable(now, number: number);
    if (v == null) return null;
    return (x) {
      switch (x) {
        case EventBlock(:final json) || LeafCond(:final json):
          json['var'] = v.id;
          final op = opOf(json)!;
          if (!v.accepts(json[op])) replaceOp(json, v.number ? 'gte' : 'eq', v.number ? 1 : true);
        case final VarStep s:
          s.json['var'] = v.id;
          if (s.op == VarOp.set && v.number == s.value is bool) {
            s
              ..clear()
              ..value = v.number ? 0 : true;
          }
        case final ValueBlock o:
          o.point = varPoint(v.id);
        default:
      }
    };
  }

  Future<bool?> _pickYesNo(Object? now) => pickOption<bool>(context, 'Wartość', const [
    (value: true, label: 'tak', note: null),
    (value: false, label: 'nie', note: null),
  ], selected: now == true);

  /// Wartość w bloku „ustaw” i „zmień o”.
  Future<Object?> _pickVarValue(VarStep b, FieldKind kind) async {
    if (kind == FieldKind.value) {
      if (!_calc) return _pickYesNo(b.value);
      final right = (owner: b.id, key: 'right');
      final v = await pickOption<String>(context, 'Wartość', [
        (value: 'true', label: 'tak', note: null),
        (value: 'false', label: 'nie', note: null),
        (value: 'if', label: 'zależnie od warunku…', note: '„tak”, gdy warunek jest spełniony, inaczej „nie”.'),
        if (_places(right).isNotEmpty) (value: 'other', label: 'jak inna zmienna albo czujnik…', note: null),
      ], selected: '${b.value}');
      if (!mounted) return null;
      if (v == 'other') unawaited(_pickSaved(b));
      if (v == 'if') {
        _mutate(() => (doc.find(b.id) as VarStep?)?.asks = true);
        _select(null, slot: (owner: b.id, key: 'set'));
      }
      return v == 'true' || v == 'false' ? v == 'true' : null;
    }
    final add = kind == FieldKind.change;
    final v = await _pickValueNumber(
      varDevice,
      varPoint(b.variable),
      b.value as num,
      onOther: _canPick((owner: b.id, key: 'right')) ? () => unawaited(_pickSaved(b)) : null,
      otherText: _calc ? _otherText : 'Zapisz pomiar zamiast liczby…',
    );
    if (add && v == 0) {
      _say('„Zmień o 0” nic by nie zmieniło.');
      return null;
    }
    return v == null ? null : varNumber(v);
  }

  static const _otherText = 'Zmienna, pomiar albo działanie…';

  /// Znak i liczby w działaniu.
  Future<void> _editCalc(CalcBlock b, FieldKind kind) async {
    if (kind == FieldKind.op) {
      final v = await pickOption<String>(context, 'Działanie', _ops, selected: b.op);
      if (v == null || !mounted) return;
      _mutate(() => (doc.find(b.id) as CalcBlock?)?.op = v);
    } else {
      final slot = (owner: b.id, key: kind == FieldKind.first ? 'x' : 'y');
      final v = await _pickValueNumber(
        null,
        null,
        doc.numberAt(slot)!,
        onOther: _canPick(slot) ? () => unawaited(_pickOval(slot, 'Co policzyć')) : null,
        otherText: _otherText,
      );
      if (v == null || !mounted) return;
      _mutate(() => doc.setNumber(slot, varNumber(v)));
    }
    if (doc.find(b.id) case CalcBlock(byZero: true)) _say('Nie da się dzielić przez 0. Wpisz inną liczbę.');
  }

  _Action? _heldAction(Block b, Object? now) {
    if (now is num && now > 0) return null;
    if (b is CondBlock) {
      // „przez …” w warunku działa tylko w warunku całej reguły (albo gdy hub zna `condFor`).
      final trial = doc.clone();
      _setHeld(trial.find(b.id)!, 60);
      if (trial.problems(features: _features, yesNo: _yesNo).any((p) => p.block == b.id && p.slot == null)) return null;
    }
    return _action(
      'held',
      'Dodaj „przez …”',
      Icons.hourglass_empty,
      () => _mutate(() => _setHeld(doc.find(b.id)!, 60)),
    );
  }

  static void _setHeld(Block b, num seconds) {
    if (b is WaitStep) return b.setTimes(held: seconds.round());
    final j = switch (b) {
      EventBlock(:final json) || LeafCond(:final json) => json,
      final CmpCond c => c.rest = {...c.rest},
      _ => null,
    };
    if (seconds > 0) {
      j?['for'] = seconds;
    } else {
      j?.remove('for');
    }
  }

  Future<void> _toggleElse(IfStep b) async {
    if (b.otherwise?.isNotEmpty ?? false) {
      final ok = await _confirm(
        'Usunąć „w przeciwnym razie”?',
        'Bloki w tej części też znikną. Możesz to cofnąć.',
        'Usuń',
      );
      if (!ok) return;
    }
    _guarded(b.id, () {
      final now = doc.find(b.id)! as IfStep;
      now.otherwise = now.otherwise == null ? [] : null;
    });
  }

  void _duplicate(StepBlock b) {
    final copy = b.clone(fresh: true), at = doc.place(b.id)!;
    final gap = (list: at.list, index: at.index + 1);
    if (!doc.canInsert(gap, copy)) return _say('Drugi taki blok już się tu nie zmieści.');
    _mutate(() {
      doc.listOf(gap.list).insert(gap.index, copy);
      _sel = copy.id;
    });
    _reveal(copy.id);
  }

  void _deleteSelected() {
    if (_drag != null) return;
    if (isHat(_sel)) {
      if (doc.stacks.length > 1) return _removeStack(_stack);
      return _mutate(() => _stack.when.clear());
    }
    final b = doc.find(_sel);
    if (b == null) return;
    _mutate(() {
      doc.remove(b.id);
      _sel = null;
    });
  }

  // ---------------------------------------------------------------------------------------------- menu podręczne

  /// Prawy przycisk myszy: na bloku jego czynności, na pustym tle cofanie i nowy stos.
  Future<void> _contextMenu(Offset global) async {
    if (_drag != null) return;
    _focus.requestFocus();
    final p = _toCanvas(global), id = scene.fieldAt(p)?.ref.block ?? scene.bodyAt(p);
    _select(id);
    await _showActions(global & Size.zero, id == null ? _canvasActions : _actions);
  }

  List<_Action> _canvasActions() => [
    _action('undo', 'Cofnij', Icons.undo, _undo.isEmpty ? null : () => _step(_undo, _redo)),
    _action('redo', 'Ponów', Icons.redo, _redo.isEmpty ? null : () => _step(_redo, _undo)),
    if (!_isScene && doc.stacks.every((s) => s.when.isNotEmpty))
      _action('add', 'Dodaj kolejne „Kiedy”', Icons.add, _addStack),
  ];

  /// Menu przy [at] (współrzędne globalne).
  Future<void> _showActions(Rect at, List<_Action> Function() actions) async {
    final now = actions();
    if (now.isEmpty) return;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox, cs = Theme.of(context).colorScheme;
    _browserMenu(open: true);
    final id = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(overlay.globalToLocal(at.topLeft) & at.size, Offset.zero & overlay.size),
      items: [
        for (final a in now)
          PopupMenuItem(
            key: Key('blockDo-${a.id}'),
            value: a.id,
            enabled: a.run != null,
            child: Row(
              children: [
                Icon(a.icon, size: 20, color: a.delete ? cs.error : null),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(a.label, style: a.delete ? TextStyle(color: cs.error) : null),
                ),
              ],
            ),
          ),
      ],
    );
    if (!mounted) return;
    _browserMenu(open: false);
    // Reguła mogła się zmienić pod otwartym menu (np. wczytał się szkic), więc czynność bierzemy na nowo.
    actions().where((a) => a.id == id).firstOrNull?.run?.call();
  }

  bool _overBlocks = false, _menuOpen = false, _browserOff = false;

  /// Na stronie nad blokami i przy otwartym menu nie ma menu przeglądarki; w oknach z polami tekstowymi zostaje.
  void _browserMenu({bool? over, bool? open}) {
    _overBlocks = over ?? _overBlocks;
    _menuOpen = open ?? _menuOpen;
    final off = _overBlocks || _menuOpen;
    if (!kIsWeb || off == _browserOff) return;
    _browserOff = off;
    unawaited(off ? BrowserContextMenu.disableContextMenu() : BrowserContextMenu.enableContextMenu());
  }

  Future<void> _pickMode(int hat) async {
    final now = doc.stackOf(hat)!.mode;
    final v = await pickOption<String>(context, 'Gdy reguła już trwa', const [
      (value: 'single', label: singleText, note: 'Kolejne zdarzenie nic nie zmienia, reguła kończy swoje.'),
      (value: 'restart', label: restartText, note: 'Np. każdy ruch liczy czas świecenia od początku.'),
    ], selected: now);
    if (v != null && v != now && mounted) _mutate(() => doc.stackOf(hat)?.mode = v);
  }

  Future<bool> _confirm(String title, String body, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
            FilledButton(key: const Key('blockConfirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(yes)),
          ],
        ),
      ) ??
      false;

  // ---------------------------------------------------------------------------------------------- pola na blokach

  void _tap(Offset global) {
    _focus.requestFocus();
    final p = _toCanvas(global);
    final field = scene.fieldAt(p);
    if (field != null) return unawaited(editField(field.ref));
    final hole = scene.slots.reversed.where((s) => s.rect.contains(p) && doc.isHole(s.ref)).firstOrNull;
    if (hole != null) return _select(null, slot: hole.ref);
    final body = scene.bodyAt(p);
    if (body == null && (scene.addStack?.contains(p) ?? false)) return _addStack();
    _select(body);
  }

  /// Zmiana pola dotkniętego na bloku.
  @visibleForTesting
  Future<void> editField(FieldRef f) async {
    if (f.kind == FieldKind.mode) {
      _select(f.block);
      return _pickMode(f.block);
    }
    if (f.kind == FieldKind.name) {
      _select(f.block);
      return _rename();
    }
    final b = doc.find(f.block);
    if (b == null) return;
    _select(b.id);
    void set(void Function(Block b) change) {
      if (!mounted) return;
      _mutate(() {
        final now = doc.find(f.block);
        if (now != null) change(now);
      });
    }

    switch (f.kind) {
      case FieldKind.mode || FieldKind.name:
        return;
      case FieldKind.join:
        final any = (b as JoinCond).any;
        if (!any && !_features.contains('any')) return _say('„i” znaczy: muszą być spełnione oba warunki.');
        _guarded(b.id, () => (doc.find(b.id)! as JoinCond).any = !any);
      case FieldKind.count:
        final v = await pickNumber(
          context,
          'Ile razy powtórzyć',
          (b as RepeatStep).count,
          min: minRepeat.toDouble(),
          max: maxRepeat.toDouble(),
          whole: true,
        );
        if (v != null) set((x) => (x as RepeatStep).count = v.round());
      case FieldKind.timeout:
        final v = await pickDuration(context, 'Najdłużej czekaj', (b as WaitStep).timeout, whole: true);
        if (v != null) set((x) => (x as WaitStep).setTimes(timeout: v.round()));
      case FieldKind.variable:
        final change = await _editVariable(b);
        if (change != null) set(change);
      case FieldKind.place:
        final change = await _pickPlace(b);
        if (change != null) set(change);
      case FieldKind.held:
        final now = switch (b) {
          final EventBlock e => e.json['for'],
          final CondBlock c => condFor(c),
          final WaitStep w => w.held,
          _ => null,
        };
        final v = await pickDuration(
          context,
          'Jak długo ma trwać',
          now is num ? now : 60,
          none: 'od razu, bez czekania',
          whole: true,
        );
        if (v != null) set((x) => _setHeld(x, v));
      default:
        final json = switch (b) {
          final EventBlock e => e.json,
          final LeafCond c => c.json,
          final LeafStep s => s.json,
          _ => null,
        };
        if (b is VarStep) {
          final v = await _pickVarValue(b, f.kind);
          if (v != null) set((x) => (x as VarStep).value = v);
          return;
        }
        if (b is CalcBlock) return _editCalc(b, f.kind);
        if (b is CmpCond) {
          if (f.kind == FieldKind.op) {
            final v = await _pickOp(b.op, b.right, signs: true);
            if (v != null) set((x) => (x as CmpCond).op = v);
          } else if (f.kind == FieldKind.value) {
            final v = await _pickYesNo(b.right);
            if (v != null) set((x) => (x as CmpCond).right = v);
          } else if (f.kind == FieldKind.number) {
            final left = b.left is ValueBlock ? b.left! as ValueBlock : null;
            final v = await _pickValueNumber(
              left?.device,
              left?.point,
              b.right as num,
              onOther: _canPick((owner: b.id, key: 'right')) ? () => unawaited(_pickOther(b)) : null,
              otherText: _calc ? _otherText : null,
            );
            if (v != null) set((x) => (x as CmpCond).right = v);
          }
          return;
        }
        if (json == null) return;
        final change = await _editJson(f.kind, b, json);
        if (change != null) {
          set(
            (x) => change(switch (x) {
              EventBlock(:final json) || LeafCond(:final json) || LeafStep(:final json) => json,
              _ => <String, dynamic>{},
            }),
          );
        }
    }
  }

  Future<String?> _pickOp(String now, Object? value, {bool signs = false}) =>
      pickOption<String>(context, 'Porównanie', [
        for (final o in opsFor(value))
          (
            value: o,
            label: signs || value is num ? '${opSigns[o]}  ${opNames[o]}' : (o == 'eq' ? 'jest' : 'nie jest'),
            note: null,
          ),
      ], selected: now);

  Future<num?> _pickValueNumber(
    String? device,
    String? point,
    num now, {
    bool limits = false,
    VoidCallback? onOther,
    String? otherText,
  }) {
    final p = device == null || point == null || point.isEmpty ? null : _catalog.point(device, point);
    return pickNumber(
      context,
      p?.name ?? 'Wartość',
      now,
      format: (v) => p == null ? numberText(v) : _catalog.number(device, point!, v),
      min: limits ? p?.min : null,
      max: limits ? p?.max : null,
      step: p?.step ?? (p?.decimals == 1 ? 0.5 : 1),
      onOther: onOther,
      otherText: otherText ?? 'Porównaj z innym pomiarem…',
    );
  }

  Future<void Function(Block)?> _pickPlace(Block b) async {
    final (title, list) = switch (b) {
      EventBlock(kind: EventKind.input) => ('Czujka albo przycisk', _catalog.inputs),
      EventBlock(kind: EventKind.number) => ('Co mierzyć', _catalog.numbers),
      ValueBlock() => (
        switch (doc.find(doc.slotOf(b.id)?.owner)) {
          VarStep(:final op) => op == VarOp.add ? 'O ile zmienić' : 'Co zapisać',
          CalcBlock() => 'Co policzyć',
          _ => 'Co mierzyć',
        },
        _places(doc.slotOf(b.id)),
      ),
      EventBlock() || LeafCond() => ('Co sprawdzić', _catalog.states),
      LeafStep(kind: StepKind.bubble) => ('Zegar', const <CatalogPoint>[]),
      _ => ('Urządzenie', _catalog.outputs),
    };
    if (b is LeafStep && b.kind == StepKind.bubble) {
      final notes = deviceCaptions(_catalog.devices, _rooms);
      final v = await pickOption<String>(context, title, [
        for (final c in _catalog.bubbleClocks)
          (value: c.id, label: c.name, note: (notes[c.id] ?? '').isEmpty ? null : notes[c.id]),
      ], selected: b.json['device'] as String);
      return v == null ? null : (x) => (x as LeafStep).json['device'] = v;
    }
    final json = switch (b) {
      final EventBlock e => e.json,
      final LeafCond c => c.json,
      final LeafStep s => s.json,
      _ => const <String, dynamic>{},
    };
    final target = b is LeafStep ? setTarget(json['set']) : null;
    final p = await pickPlace(
      context,
      title,
      _catalog,
      list,
      device: b is ValueBlock ? b.device : json['device'] as String?,
      point: switch (b) {
        final ValueBlock v => v.point,
        final EventBlock e when e.inputKey != null => json[e.inputKey] as String?,
        LeafStep() => target?.key,
        _ => json['point'] as String?,
      },
      browse: _suggested.contains(b.id),
      rooms: _rooms,
    );
    if (p == null) return null;
    _suggested.remove(b.id);
    final device = p.device.id, key = p.point.key;
    return (x) {
      switch (x) {
        case final ValueBlock v:
          v
            ..device = device
            ..point = key;
        case final EventBlock e when e.inputKey != null:
          e.json['device'] = device;
          e.json[e.inputKey!] = key;
          final presses = _catalog.presses(device, key);
          if (!presses.contains(e.json['press'])) e.json['press'] = presses.first;
        case EventBlock(kind: EventKind.number, :final json):
          json
            ..['device'] = device
            ..['point'] = key;
        case EventBlock(:final json) || LeafCond(:final json):
          final op = opOf(json) ?? 'eq', old = json[op], fresh = defaultStateValue(p.point);
          json
            ..['device'] = device
            ..['point'] = key;
          if (old.runtimeType != fresh.runtimeType || (old is String && !p.point.options.contains(old))) {
            replaceOp(json, op, fresh);
          }
        case LeafStep(:final json):
          final t = target;
          final on = p.point.kind == PointKind.switchKind;
          final keep = on && t != null && isSwitchTarget(_catalog.point(json['device'], t.key), t);
          json['device'] = device;
          json['set'] = setJson(
            keep
                ? (key: key, value: t.toggle ? true : t.value, toggle: t.toggle && canToggle(key))
                : (key: key, value: defaultSetValue(p.point), toggle: false),
          );
        default:
      }
    };
  }

  /// Zmiana prostego pola [kind] w JSON-ie bloku; null = anulowano.
  Future<void Function(Json)?> _editJson(FieldKind kind, Block b, Json j) async {
    Future<void Function(Json)?> put(String key, Future<Object?> value) async {
      final v = await value;
      return v == null ? null : (x) => x[key] = v;
    }

    switch (kind) {
      case FieldKind.press:
        final input = '${j[(b as EventBlock).inputKey]}';
        return put(
          'press',
          pickOption<String>(context, 'Zdarzenie', [
            for (final p in _catalog.presses(j['device'], input))
              (value: p, label: _catalog.pressName(j['device'], input, p), note: null),
          ], selected: '${j['press'] ?? 'short'}'),
        );
      case FieldKind.time:
        return put('time', pickTime(context, 'Godzina', '${j['time']}'));
      case FieldKind.timeFrom || FieldKind.timeTo:
        final t = '${j['time']}'.split('-'), from = kind == FieldKind.timeFrom;
        final v = await pickTime(context, from ? 'Od' : 'Do', from ? t.first : t.last);
        if (v == null) return null;
        if (v == (from ? t.last : t.first)) {
          _say('Początek i koniec muszą się różnić.');
          return null;
        }
        return (x) => x['time'] = from ? '$v-${t.last}' : '${t.first}-$v';
      case FieldKind.days:
        final v = await pickDays(context, j['days']);
        // W „Kiedy” i przy godzinach brak `days` znaczy codziennie; warunek „dzień to” potrzebuje listy.
        final own = b is LeafCond && b.kind == LeafKind.days;
        return v == null ? null : (x) => v.length == 7 && !own ? x.remove('days') : x['days'] = v;
      case FieldKind.sun:
        return put(
          'sun',
          b is EventBlock
              ? pickOption<String>(context, 'Słońce', const [
                  (value: 'sunset', label: 'zachód słońca', note: null),
                  (value: 'sunrise', label: 'wschód słońca', note: null),
                ], selected: '${j['sun']}')
              : pickOption<String>(context, 'Pora dnia', const [
                  (value: 'night', label: 'po zmroku', note: 'od zachodu do wschodu słońca'),
                  (value: 'day', label: 'dzień', note: 'od wschodu do zachodu słońca'),
                ], selected: '${j['sun']}'),
        );
      case FieldKind.offset:
        final v = await pickSunOffset(context, j['offset'] as int? ?? 0);
        return v == null ? null : (x) => v == 0 ? x.remove('offset') : x['offset'] = v;
      case FieldKind.op:
        final now = opOf(j)!;
        final v = await _pickOp(now, j[now]);
        return v == null ? null : (x) => replaceOp(x, v, x[now]);
      case FieldKind.number:
        final op = opOf(j)!;
        final p = placeOf(j);
        final v = await _pickValueNumber('${p.device}', '${p.point}', j[op] as num);
        return v == null ? null : (x) => x[op] = v;
      case FieldKind.scene:
        // Scena nie uruchamia sama siebie.
        final scenes = _catalog.scenes.where((s) => s.id != widget.scene?.id);
        return put(
          'scene',
          scenes.isEmpty
              ? Future(() {
                  _say(
                    _isScene
                        ? 'Nie ma jeszcze innych scen do uruchomienia.'
                        : 'Nie ma jeszcze scen. Dodasz je na ekranie Sceny.',
                  );
                  return null;
                })
              : pickOption<String>(context, 'Scena', [
                  for (final s in scenes) (value: s.id, label: s.name, note: null),
                ], selected: '${j['scene']}'),
        );
      case FieldKind.verb:
        final t = setTarget(j['set'])!;
        final v = await pickOption<String>(context, 'Co zrobić', [
          (value: 'on', label: 'włącz', note: null),
          (value: 'off', label: 'wyłącz', note: null),
          if (canToggle(t.key)) (value: 'toggle', label: 'przełącz', note: 'włączone wyłączy, wyłączone włączy'),
        ], selected: t.toggle ? 'toggle' : (t.value == true ? 'on' : 'off'));
        return v == null ? null : (x) => x['set'] = setJson((key: t.key, value: v != 'off', toggle: v == 'toggle'));
      case FieldKind.value when b is LeafStep:
        final t = setTarget(j['set'])!, p = _catalog.point(j['device'], t.key);
        final v = await _pickSetValue('${j['device']}', p, t.value);
        return v == null ? null : (x) => x['set'] = setJson((key: t.key, value: v, toggle: false));
      case FieldKind.value when j.containsKey('var'):
        return put(opOf(j)!, _pickYesNo(j[opOf(j)]));
      case FieldKind.value:
        final op = opOf(j)!;
        final v = await _pickStateValue(
          '${j['device']}',
          '${j['point']}',
          j[op],
          event: b is EventBlock && j['for'] == null,
        );
        return v == null ? null : (x) => x[op] = v;
      case FieldKind.delay:
        return j.containsKey('start')
            ? put('start', pickDuration(context, 'Ile ma odliczać', j['start'] as num, whole: true))
            : put('delay', pickDuration(context, 'Ile czekać', j['delay'] as num));
      case FieldKind.timer:
        return put(
          'timer',
          pickText(
            context,
            'Nazwa timera',
            '${j['timer']}',
            maxLength: 32,
            hints: _timers(),
            error: (t) => utf8.encode(t).length > 32 ? 'Za długa nazwa, polskie litery liczą się podwójnie' : null,
          ),
        );
      case FieldKind.signal:
        return put('event', _pickSignal('${j['event']}', waits: b is EventBlock));
      case FieldKind.level:
        return put(
          'level',
          pickOption<String>(context, 'Co wysłać', [
            for (final e in levelNames.entries) (value: e.key, label: e.value, note: null),
          ], selected: '${j['level'] ?? 'info'}'),
        );
      case FieldKind.text:
        final log = j.containsKey('log') && j['log'] is String;
        return put(
          log ? 'log' : 'notify',
          pickText(
            context,
            log ? 'Wpis w dzienniku' : 'Treść wiadomości',
            '${j[log ? 'log' : 'notify']}',
            maxLength: log ? 60 : 80,
          ),
        );
      case FieldKind.bubble:
        final device = '${j['device']}';
        final v = await showBubbleDialog(
          context,
          initial: ((j['set'] as Map)['bubble'] as Map).cast<String, dynamic>(),
          automation: true,
          ids: _bubbleIds(device),
        );
        return v == null ? null : (x) => x['set'] = {...x['set'] as Map, 'bubble': v};
      case FieldKind.place ||
          FieldKind.variable ||
          FieldKind.change ||
          FieldKind.first ||
          FieldKind.second ||
          FieldKind.held ||
          FieldKind.mode ||
          FieldKind.name ||
          FieldKind.join ||
          FieldKind.count ||
          FieldKind.timeout:
        return null;
    }
  }

  /// Sygnał z listy albo nowy; [waits] - blok na niego czeka, więc przy nazwie widać, kto wysyła, a nie kto słucha.
  Future<String?> _pickSignal(String now, {required bool waits}) async {
    final book = _signals;
    final names = {
      for (final s in doc.stacks) ...signalNames(s.toDraft()),
      ...signalNames(doc.asideJson()),
      ...book.names,
    }.sorted();
    String? note(String n) {
      if (!waits) return book.listening(n)?.text;
      final by = book.senders(n, exceptRule: doc.stackOf(_sel)?.source.id);
      return by.isEmpty ? book.caption(n) : by.map((s) => s.text).join(' · ');
    }

    // Bez żadnej nazwy lista miałaby samo „Nowy sygnał…”.
    final v = names.isEmpty
        ? ''
        : await pickOption<String>(context, 'Sygnał', [
            for (final n in names) (value: n, label: n, note: note(n)),
            (value: '', label: 'Nowy sygnał…', note: null),
          ], selected: now.isEmpty ? null : now);
    if (v != '' || !mounted) return v;
    return askNewSignal(
      context,
      names,
      hint: waits
          ? 'Tę samą nazwę wybierzesz przy klawiszu panelu albo w bloku „wyślij sygnał”.'
          : 'Tę samą nazwę wybierzesz w bloku „kiedy przyjdzie sygnał”.',
    );
  }

  /// Wartość do ustawienia: opcja, liczba w zakresie albo tekst.
  Future<Object?> _pickSetValue(String device, DataPoint p, Object? now) {
    if (p.kind == PointKind.select) {
      return pickOption<String>(context, p.name, [
        for (final o in p.options) (value: o, label: _catalog.stateValue(null, p.key, o), note: null),
      ], selected: '$now');
    }
    if (now is num) return _pickValueNumber(device, p.key, now, limits: true);
    return pickText(context, p.name, '${now ?? ''}');
  }

  /// Wartość, do której reguła porównuje stan.
  Future<Object?> _pickStateValue(String device, String key, Object? now, {required bool event}) {
    final p = _catalog.point(device, key);
    if (now is bool) {
      return pickOption<bool>(context, 'Stan', [
        for (final x in const [true, false])
          (value: x, label: _catalog.stateValue(device, key, x, event: event), note: null),
      ], selected: now);
    }
    if (p.options.isNotEmpty) {
      return pickOption<String>(context, p.name, [
        for (final o in p.options) (value: o, label: _catalog.stateValue(null, key, o), note: null),
      ], selected: '$now');
    }
    final reply = key == 'bubbleReply';
    return pickText(
      context,
      reply ? 'Id dymku, na który ktoś odpowie' : p.name,
      '$now',
      maxLength: 24,
      hints: reply ? _bubbleIds(device) : const [],
      error: reply ? (t) => t == 'msg' ? null : clockBubbleIdError(t) : null,
    );
  }

  Set<String> _bubbleIds(String device) => clockBubbleIds([
    for (final stack in doc.stacks)
      for (final s in stack.then) s.toJson(),
    for (final a in _info.items)
      if (_sources.every((s) => s.id != a.id)) ...a.then,
  ], device);

  // ---------------------------------------------------------------------------------------------- przeciąganie

  Offset _toCanvas(Offset global) {
    final box = _canvas.currentContext!.findRenderObject()! as RenderBox;
    return box.globalToLocal(global) / _scale;
  }

  Rect? _rectOf(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    return box == null || !box.hasSize ? null : box.localToGlobal(Offset.zero) & box.size;
  }

  Drag? _liftFromCanvas(Offset global) {
    if (_drag != null) return null;
    final p = _toCanvas(global), id = scene.bodyAt(p), b = isHat(id) ? _eventAt(p, id!) : doc.find(id);
    if (b == null) return null;
    doc.settle(_yesNo);
    final before = doc.clone();
    final rect = scene.bodies.lastWhere((x) => x.id == id).rect;
    // Z Shiftem idzie też wszystko poniżej; pierwszy klocek grupy na boku niesie całą grupę.
    final group =
        b is StepBlock &&
        (HardwareKeyboard.instance.isShiftPressed || doc.asideOf(b.id)?.doc.then.firstOrNull?.id == b.id);
    final more = group ? doc.from(b.id).skip(1).toList() : const <StepBlock>[];
    for (final x in [b, ...more]) {
      doc.remove(x.id);
    }
    doc.tidy();
    return _lift(b, (p - rect.topLeft) * _scale, global, before, more: more);
  }

  /// Zdarzenie pod palcem: gdy „Kiedy” ma ich kilka, to, którego pole się chwyta.
  EventBlock? _eventAt(Offset p, int hat) {
    final events = doc.stackOf(hat)!.when, field = scene.fieldAt(p)?.ref.block;
    return events.length == 1 ? events.single : events.where((e) => e.id == field).firstOrNull;
  }

  Drag? _liftFromShelf(ShelfItem item, Offset global, Offset local) =>
      _drag != null ? null : _lift(_create(item), local, global, null);

  Drag _lift(Block b, Offset grab, Offset global, AutomationDoc? before, {List<StepBlock> more = const []}) {
    final d = _DragState(
      block: b,
      kind: switch (b) {
        StepBlock() => _DragKind.step,
        CondBlock() => _DragKind.cond,
        OvalBlock() => _DragKind.value,
        EventBlock() => _DragKind.event,
      },
      grab: Offset(grab.dx.clamp(0, 60 * _scale), grab.dy.clamp(0, 34 * _scale)),
      at: global,
      more: more,
      before: before,
    );
    // Miejsca liczone na regule bez podniesionego klocka i bez podglądu.
    final (still, _, areas) = _layout(const [], null);
    d
      ..areas = areas
      ..gaps = [
        if (b is StepBlock)
          for (final g in still.gaps)
            if (doc.canInsert(g.ref, b, more: more)) g,
      ]
      ..slots = [
        for (final s in still.slots)
          if (switch (b) {
            CondBlock() => !RuleDoc.isValueSlot(s.ref) && _open(s.ref, null) && doc.canPut(s.ref, b),
            OvalBlock() => RuleDoc.isValueSlot(s.ref) && _open(s.ref, b, wrap: before == null),
            _ => false,
          })
            s,
      ];
    HapticFeedback.mediumImpact();
    setState(() {
      _stopTrial();
      _message = null;
      _sel = null;
      _slot = null;
      _drag = d;
    });
    _fly = OverlayEntry(builder: _flying);
    Overlay.of(context).insert(_fly!);
    _scrollTimer = Timer.periodic(const Duration(milliseconds: 16), (_) => _autoScroll());
    _aim();
    return _BlockDrag(this);
  }

  Widget _flying(BuildContext context) {
    final d = _drag;
    if (d == null) return const SizedBox.shrink();
    final overlay = Overlay.of(this.context).context.findRenderObject()! as RenderBox;
    final at = overlay.globalToLocal(d.at - d.grab);
    final painter = BlockPiecePainter(
      layoutPiece(d.block, _text, _font, _pieceWidth, more: d.more),
      colors: BlockPalette.of(this.context),
      scale: _scale,
      lifted: true,
    );
    return Positioned(
      left: at.dx - 2 * _scale,
      top: at.dy - 2 * _scale,
      child: IgnorePointer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Transform.rotate(
              angle: -0.026,
              alignment: Alignment.topLeft,
              child: CustomPaint(size: painter.size, painter: painter),
            ),
            if (d.aside)
              Material(
                key: const Key('blockAsideHint'),
                color: Theme.of(this.context).colorScheme.inverseSurface,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  child: Text(
                    'zostanie na boku',
                    style: TextStyle(color: Theme.of(this.context).colorScheme.onInverseSurface),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Największa szerokość klocka pod palcem i na boku.
  static const _pieceWidth = 340.0;

  void _autoScroll() {
    final d = _drag, view = _rectOf(_viewport);
    if (d == null || view == null || !_scroll.hasClients || !view.inflate(20).contains(d.at)) return;
    final by = d.at.dy > view.bottom - 40 ? 8.0 : (d.at.dy < view.top + 40 ? -8.0 : 0.0);
    final to = (_scroll.offset + by).clamp(0.0, _scroll.position.maxScrollExtent);
    if (by == 0 || to == _scroll.offset) return;
    _scroll.jumpTo(to);
    _aim();
  }

  /// Gdzie klocek trafi, gdy puścić go teraz.
  void _aim() {
    final d = _drag!;
    final view = _rectOf(_viewport)!;
    final inside = Rect.fromLTRB(view.left - 40, view.top - 30, view.right + 40, view.bottom).contains(d.at);
    final bin = !inside && !d.fresh && (_rectOf(_bin)?.contains(d.at) ?? false);
    GapRef? gap;
    SlotRef? slot;
    final onDrop = _asideDrop != null && _toCanvas(d.at).dy >= _asideDrop!.top - 6;
    if (inside && !onDrop) {
      switch (d.kind) {
        case _DragKind.event:
          break;
        case _DragKind.step:
          final p = _toCanvas(d.at - d.grab);
          var best = double.infinity;
          final near = d.areas.any((r) => Rect.fromLTRB(r.left - 24, r.top - 30, r.right, r.bottom + 60).contains(p));
          for (final g in near ? d.gaps : const <PlacedGap>[]) {
            final dist = (g.at.dy - p.dy).abs() + (g.at.dx - p.dx).abs() * 0.8;
            if (dist < best) {
              best = dist;
              gap = g.ref;
            }
          }
        case _DragKind.cond || _DragKind.value:
          final p = _toCanvas(d.at);
          var best = double.infinity;
          for (final s in d.slots) {
            final r = s.rect;
            final near = Offset(p.dx.clamp(r.left, r.right), p.dy.clamp(r.top, r.bottom));
            final away = (near - p).distance;
            // Z bliska wygrywa puste i mniejsze (głębsze) gniazdo.
            // Brzeg działania nie wygrywa z miejscem w środku, bo upuszczony owal zastąpiłby całe działanie.
            final whole = !d.fresh && d.kind == _DragKind.value && doc.slotValue(s.ref) is CalcBlock;
            final dist = away + (doc.isHole(s.ref) ? 0 : (whole ? 27 : 7)) + r.width * r.height / 1e5;
            if (away < 34 && dist < best) {
              best = dist;
              slot = s.ref;
            }
          }
      }
    }
    final hat = inside && d.kind == _DragKind.event ? _hatFor(d) : null;
    final fresh = inside && d.kind == _DragKind.event && hat == null;
    final aside = view.contains(d.at) && d.kind != _DragKind.event && gap == null && slot == null;
    if (gap != d.gap ||
        slot != d.slot ||
        bin != d.overBin ||
        hat != d.overHat ||
        fresh != d.overNew ||
        aside != d.aside) {
      if (gap != null || slot != null || hat != null || fresh) HapticFeedback.selectionClick();
      setState(() {
        d
          ..gap = gap
          ..slot = slot
          ..overBin = bin
          ..overHat = hat
          ..overNew = fresh
          ..aside = aside;
      });
    }
    _fly?.markNeedsBuild();
  }

  /// „Kiedy”, nad którym jest zdarzenie; puste czeka na nie gdziekolwiek. null = osobny stos.
  int? _hatFor(_DragState d) {
    final finger = _toCanvas(d.at);
    for (final b in scene.bodies) {
      if (isHat(b.id) && b.rect.inflate(14).contains(finger)) return b.id;
    }
    return doc.stacks.where((s) => s.when.isEmpty).firstOrNull?.hat;
  }

  void _dragTo(Offset global) {
    if (_drag == null) return;
    _drag!.at = global;
    _aim();
  }

  void _drop({bool cancel = false}) {
    final d = _drag;
    if (d == null || !mounted) return;
    _scrollTimer?.cancel();
    _fly?.remove();
    _fly = null;
    var joined = false, pushed = false;
    setState(() {
      _drag = null;
      final before = d.before ?? doc.clone(), b = d.block;
      var placed = !cancel;
      if (!cancel) {
        switch (b) {
          case StepBlock() when d.gap != null:
            doc.listOf(d.gap!.list).insertAll(d.gap!.index, [b, ...d.more]);
            _sel = b.id;
          case CondBlock() when d.slot != null:
            joined = doc.putCond(d.slot!, b);
            _sel = b.hole == null ? b.id : null;
            _slot = b.hole == null ? null : (owner: b.id, key: b.hole!);
          case OvalBlock() when d.slot != null:
            // Nowe działanie obejmuje liczbę albo owal, na który spadło; przeniesione zajmuje jego miejsce.
            pushed = _put(d.slot!, b, wrap: d.fresh);
            _sel = b.id;
          case EventBlock() when d.overHat != null && d.overHat == d.before?.stackOf(b.id)?.hat:
            // Wraca do swojego „Kiedy”, na to samo miejsce.
            placed = false;
          case EventBlock() when d.overHat != null:
            doc.stackOf(d.overHat)!.when.add(b);
            _sel = b.id;
          case EventBlock() when d.overNew:
            doc.addStack(b);
            _sel = b.id;
          case _ when d.aside:
            final p = _toCanvas(d.at - d.grab);
            doc.putAside(
              steps: b is StepBlock ? [b, ...d.more] : const [],
              piece: b is StepBlock ? null : b,
              x: _asideBelow ? null : math.max(_padX, p.dx),
              y: _asideBelow ? null : math.max(_padTop, p.dy - asideLabel),
            );
            _sel = b.id;
          default:
            placed = d.overBin;
        }
      }
      if (placed) {
        _commit(before);
      } else if (!d.fresh) {
        // Puszczony poza miejscami: wraca tam, skąd był.
        doc = d.before!;
      }
    });
    if (joined) _say(_joinedText);
    if (pushed) _say(_pushedText);
    if (d.aside && !cancel) {
      _say(_asideText);
      if (_asideBelow) _reveal(d.block.id);
    }
  }

  // ---------------------------------------------------------------------------------------------- próba

  void _stopTrial() {
    _trialTimer?.cancel();
    if (_trialAt >= 0) _message = null;
    _trialAt = -1;
  }

  Future<void> _toggleTrial() async {
    if (_trialAt >= 0) return setState(_stopTrial);
    if (_testing) return;
    final stack = await _pickStack('Który stos sprawdzić?');
    if (stack == null) return;
    // Hub liczy warunki dokładnie, ze śledzeniem „przez …”; gdy nie odpowie, zostaje liczenie w telefonie.
    RuleTest? test;
    final asked = stack.toTest();
    final service = widget.service;
    if (_features.isNotEmpty && service != null && service.canAsk) {
      setState(() => _testing = true);
      try {
        test = await service.test(asked).timeout(Duration(seconds: service.isLocal ? 5 : 15));
      } on Object {
        // starszy hub albo brak odpowiedzi
      }
      if (!mounted) return;
      setState(() => _testing = false);
      // W międzyczasie reguła się zmieniła: odpowiedź jest o czym innym.
      final now = doc.stackOf(stack.hat);
      if (!identical(now, stack) || _drag != null || jsonEncode(stack.toTest()) != jsonEncode(asked)) {
        return _say('${_isScene ? 'Scena' : 'Reguła'} się zmieniła. Uruchom próbę jeszcze raz.');
      }
    }
    final answers = test == null ? null : hubAnswers(stack, test);
    // Brakujące miejsca wskazuje zapis, po ludzku; tu tylko to, czego sama aplikacja nie zauważyła.
    final problems = stack.problems(features: _features, yesNo: _yesNo).isEmpty
        ? test?.problems ?? const <String>[]
        : const <String>[];
    _messageTimer?.cancel();
    final env = TrialEnv.live(_catalog, sunrise: _info.sunrise, sunset: _info.sunset, now: widget.now);
    setState(() {
      _sel = null;
      _slot = null;
      _trial = runTrial(stack, _text, env, hub: answers);
      if (problems.isNotEmpty) {
        _hubProblems = [for (final p in problems) 'Hub nie przyjąłby tej ${_isScene ? 'sceny' : 'reguły'}: $p'];
        _marked = {for (final p in problems) ?stack.blockOfHubProblem(p, test: true)};
      }
    });
    _trialNext();
  }

  void _trialNext() {
    if (_trialAt + 1 >= _trial.length) {
      setState(_stopTrial);
      return _say('Koniec próby. Żadne urządzenie nie zostało ruszone.');
    }
    setState(() {
      _trialAt++;
      _message = _trial[_trialAt].text;
    });
    _reveal(_trial[_trialAt].block);
    _trialTimer = Timer(widget.trialStep, _trialNext);
  }

  /// Przewija płótno tak, żeby blok było widać.
  void _reveal(int id) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_scroll.hasClients) return;
    final r = scene.bodies.where((b) => b.id == id).firstOrNull?.rect;
    if (r == null) return;
    final top = r.top * _scale - 12, bottom = (r.top + 60) * _scale + 24, view = _scroll.position.viewportDimension;
    final now = _scroll.offset;
    final to = top < now ? top : (bottom > now + view ? bottom - view : now);
    if (to == now) return;
    final max = _scroll.position.maxScrollExtent;
    MediaQuery.disableAnimationsOf(context)
        ? _scroll.jumpTo(to.clamp(0, max))
        : unawaited(
            _scroll.animateTo(to.clamp(0, max), duration: const Duration(milliseconds: 200), curve: Curves.easeOut),
          );
  });

  // ---------------------------------------------------------------------------------------------- zapis i wyjście

  Future<void> _rename() async {
    final t = await showTextInputDialog(
      context,
      title: 'Nazwa',
      initial: doc.name == _newRuleName ? '' : doc.name,
      hint: _isScene ? 'np. Wychodzę z domu' : 'np. Taras o zmroku',
      maxLength: _isScene ? _sceneNameLength : 40,
      fieldKey: const Key('blockName'),
    );
    if (t != null && mounted) _mutate(() => doc.name = t);
  }

  bool get _isNew => _sources.isEmpty;

  /// Pokazuje pierwszy kłopot; true = reguła kompletna.
  bool _complete() {
    final problems = doc.problems(features: _features, yesNo: _yesNo);
    if (problems.isEmpty) return true;
    final p = problems.first;
    _select(p.slot == null ? p.block : null, slot: p.slot);
    setState(() {
      _marked = {for (final x in problems) ?x.block};
      if (isHat(p.block)) _group = 0;
    });
    if (p.block != null) _reveal(p.block!);
    _say(p.text, const Duration(seconds: 5));
    return false;
  }

  Future<void> _save() async {
    if (!_complete()) return;
    if (doc.name.trim().isEmpty || doc.name == _newRuleName) {
      await _rename();
      if (!mounted || doc.name.trim().isEmpty || doc.name == _newRuleName) return;
    }
    if (_isScene) return _saveScene();
    final saving = doc;
    final others = _info.items.where((a) => !_onHub.containsKey(a.id));
    final rules = doc.toAutomations(newId: _newId ??= hubDocId(doc.name), taken: {for (final a in others) ?a.group});
    final fresh = rules.where((a) => !_onHub.containsKey(a.id)).length;
    if (fresh > 0 && others.length + _onHub.length + fresh > _maxRules) {
      setState(
        () => _hubProblems = [
          'Hub mieści $_maxRules reguł, a każdy stos to jedna. Na nowe stosy brakuje miejsca, nic nie zapisano.',
        ],
      );
      return;
    }
    final navigator = Navigator.of(context);
    setState(() {
      _saving = true;
      _stopTrial();
      _hubProblems = const [];
    });
    final gone = [
      for (final id in _onHub.keys)
        if (rules.every((a) => a.id != id)) id,
    ];
    final dirty = [
      for (final a in rules)
        if (_onHub[a.id] != _body(a)) a.id,
    ];
    RuleDoc? at;
    // Co już się udało, zostaje w hubie; ponowny zapis wyśle tylko resztę.
    List<String> partly(List<String> p) => [
      ...p,
      if (rules.length + gone.length > 1)
        'Zapisane stosy: ${rules.where((a) => _onHub[a.id] == _body(a)).length} z ${rules.length}. '
            'Zapisz jeszcze raz, żeby wysłać resztę.',
    ];
    try {
      for (final (i, a) in rules.indexed) {
        // Bez zmian zapisuje się jak dotąd całość.
        if (!dirty.contains(a.id) && (dirty.isNotEmpty || gone.isNotEmpty)) continue;
        at = saving.stacks[i];
        await widget.service!.save(a);
        _onHub[a.id] = _body(a);
        _wrote = true;
      }
      at = null;
      for (final id in gone) {
        await widget.service!.remove(id);
        _onHub.remove(id);
        _wrote = true;
      }
      await _saved(rules.first.id);
      navigator.pop(true);
    } on HubInvalidException catch (e) {
      if (!mounted) return;
      setState(() {
        _hubProblems = partly(e.problems);
        _marked = {for (final p in e.problems) ?at?.blockOfHubProblem(p)};
      });
      final show = _marked.firstOrNull ?? at?.hat;
      if (show != null) _reveal(show);
    } on ThermostatException catch (e) {
      if (mounted) setState(() => _hubProblems = partly([e.message]));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Scena z bloków. Nietknięte kroki i pola, których ta wersja nie zna, zostają bez zmian.
  Scene _scene() => (widget.scene ?? Scene(id: _newId ??= newLocalId('s'), name: ''))
      .copyWith(
        name: doc.name,
        actions: [for (final j in doc.stacks.single.toAutomation().then) ?SceneAction.fromJson(j)],
      )
      .basedOn(doc.stacks.single.source.updatedAt);

  Future<void> _saveScene() async {
    final navigator = Navigator.of(context);
    final scene = _scene();
    setState(() {
      _saving = true;
      _stopTrial();
      _hubProblems = const [];
    });
    try {
      await widget.saveScene!(scene);
      await _saved(scene.id);
      navigator.pop(scene);
    } on ThermostatException catch (e) {
      if (mounted) setState(() => _hubProblems = [e.message]);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _leave() async {
    final navigator = Navigator.of(context);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nie zapisano zmian'),
        content: Text(
          'Szkic zostanie $inThisDevice i wrócisz do niego z listy ${_isScene ? 'scen' : 'automatyk'}. Hub go nie zobaczy.',
        ),
        actions: [
          TextButton(
            key: const Key('blockDiscard'),
            onPressed: () => Navigator.pop(ctx, 'discard'),
            child: const Text('Odrzuć zmiany'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Wróć')),
          FilledButton(
            key: const Key('blockKeepDraft'),
            onPressed: () => Navigator.pop(ctx, 'keep'),
            child: const Text('Zostaw szkic'),
          ),
        ],
      ),
    );
    if (v == null) return;
    if (v == 'keep') {
      await _drafts.put(_draftId, doc.toDraft());
    } else {
      await _drafts.put(_draftId, null);
      await _drafts.putAside(_draftId, _isNew ? const [] : _asideBefore);
    }
    // Lista ma się odświeżyć, gdy część stosów trafiła już do huba.
    navigator.pop(_isScene ? null : _wrote);
  }

  Future<void> _menu(String v) async {
    switch (v) {
      case 'rename':
        await _rename();
      case 'enabled':
        _mutate(() => doc.enabled = !doc.enabled);
      case 'mode':
        final known = doc.stacks.contains(doc.stackOf(_sel));
        final s = await (known ? Future.value(_stack) : _pickStack('Którego stosu to dotyczy?'));
        if (s != null && mounted) await _pickMode(s.hat);
      case 'form':
        // Formularz nie zna pustych miejsc.
        if (doc.problems(features: _features, yesNo: _yesNo).any((p) => p.slot != null)) {
          _complete();
          return;
        }
        if (_isScene) {
          final navigator = Navigator.of(context);
          final saved = await widget.openSceneForm!(context, _scene());
          if (saved == null) return;
          await _saved(saved.id);
          return navigator.pop(saved);
        }
        // Nowa reguła dostanie id od nazwy wpisanej w formularzu.
        final rule = doc.toAutomations().single;
        final navigator = Navigator.of(context);
        final saved = await widget.openForm!(context, doc.name == _newRuleName ? rule.copyWith(name: '') : rule);
        if (saved == null) return;
        await _saved(saved);
        navigator.pop(true);
      case 'run' when _isScene:
        final ok = await _confirm(
          'Uruchomić naprawdę?',
          '${_hasHub ? 'Hub' : 'Telefon'} wykona bloki tej sceny od razu i ruszy prawdziwe urządzenia.',
          'Uruchom',
        );
        if (!ok) return;
        try {
          final problems = await widget.hub.runScene(widget.scene!);
          if (mounted) _say(problems.isEmpty ? 'Scena uruchomiona.' : problems.join(' '));
        } on ThermostatException catch (e) {
          if (mounted) _say(e.message);
        }
      case 'run':
        final stack = await _pickStack('Który stos uruchomić?');
        if (stack == null) return;
        final ok = await _confirm(
          'Uruchomić naprawdę?',
          'Hub wykona bloki tej reguły od razu i ruszy prawdziwe urządzenia. Nie sprawdzi przy tym '
              '${stack.ruleIf == null ? '„Kiedy”' : '„Kiedy” ani warunku pierwszego „jeżeli”'}.',
          'Uruchom',
        );
        if (!ok) return;
        try {
          await widget.service!.run(stack.source.id);
          if (mounted) _say('Hub uruchomił regułę.');
        } on ThermostatException catch (e) {
          if (mounted) _say(e.message);
        }
    }
  }

  // ---------------------------------------------------------------------------------------------- wygląd

  /// Na wąskim ekranie bloki odłożone na bok leżą pod stosami; w szerokim oknie tam, gdzie je upuszczono.
  bool get _asideBelow => _view < 480;

  /// Stosy jeden pod drugim, miejsce na kolejny i bloki na boku; na końcu prostokąty stosów i grup.
  (BlockScene, Size, List<Rect>) _layout(List<StepBlock> ghost, GapRef? at) {
    BlockLayouter layer(RuleDoc s) => BlockLayouter(doc: s, text: _text, font: _font, ghost: ghost, ghostAt: at);
    final d = _drag, layers = [for (final s in doc.stacks) layer(s)];
    final s = BlockScene(
      colors: BlockPalette.of(context),
      marks: BlockMarks(
        selected: _sel,
        selectedSlot: _slot,
        running: _trialAt >= 0 ? _trial[_trialAt].block : _drag?.overHat,
        hotSlot: _drag?.slot,
        problems: _marked,
      ),
    );
    _asideDrop = null;
    final all = <Rect>[], areas = <Rect>[];
    var y = _padTop;
    Rect put(Lay l, [Offset? at]) {
      final r = (at ?? Offset(_padX, y)) & Size(l.w, l.h);
      l.place(r.left, r.top, s);
      all.add(r);
      if (at == null) y = r.bottom + stackGap;
      return r;
    }

    for (final l in layers) {
      areas.add(put(l.rule(_width)));
    }
    _stacksRight = areas.fold(0, (m, r) => math.max(m, r.right));
    if (doc.stacks.every((s) => !s.scene && s.when.isNotEmpty)) {
      put(layers.last.nextStack(hot: d?.overNew ?? false));
    }
    final groups = [
      for (final g in doc.aside)
        if (!g.doc.isEmpty) g,
    ];
    if (_asideBelow && groups.isNotEmpty) y = put(layers.last.asideHead(drop: false)).bottom + 8;
    final right = _view - _padX;
    for (final g in groups) {
      if (_asideBelow) {
        areas.add(put(layer(g.doc).aside(_width)));
        continue;
      }
      final l = layer(g.doc).aside(_pieceWidth, label: 'na boku, nie działa');
      final x = math.min(g.x ?? _stacksRight + 24, math.max(_padX, right - l.w));
      areas.add(put(l, freeSpot(Offset(x, g.y ?? _padTop) & Size(l.w, l.h), all, right: right).topLeft));
    }
    if (_asideBelow && d != null && d.kind != _DragKind.event) {
      _asideDrop = put(layers.last.asideHead(drop: true, hot: d.aside));
    }
    final w = all.fold(0.0, (m, r) => math.max(m, r.right)), h = all.fold(0.0, (m, r) => math.max(m, r.bottom));
    return (s, Size(w + _padX, h + _padBottom), areas);
  }

  Widget _canvasView(BoxConstraints box) {
    // Na szerokim oknie wiersze nie ciągną się przez cały ekran.
    _view = box.maxWidth / _scale;
    _width = (_view - _padX * 2).clamp(240.0, 620.0);
    final d = _drag;
    final (s, size, _) = _layout([
      if (d?.gap != null) ...[d!.block as StepBlock, ...d.more],
    ], d?.gap);
    scene = s;
    final colors = BlockPalette.of(context);
    final w = size.width * _scale, h = size.height * _scale;
    final canvas = Size(w > box.maxWidth ? w : box.maxWidth, h > box.maxHeight ? h : box.maxHeight);
    final view = RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
          TapGestureRecognizer.new,
          (r) => r
            ..onTapUp = ((t) => _tap(t.globalPosition))
            ..onSecondaryTapUp = ((t) => unawaited(_contextMenu(t.globalPosition))),
        ),
        ..._lifting(_liftFromCanvas),
      },
      child: CustomPaint(key: _canvas, size: canvas, painter: _CanvasPainter(s, _scale, colors, _semantics(s))),
    );
    // Mysz nie przewija przeciąganiem (przeciąga klocki); przewija kółko i pasek.
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(dragDevices: _fingers),
      child: Scrollbar(
        controller: _scroll,
        child: SingleChildScrollView(
          key: const Key('blockCanvas'),
          controller: _scroll,
          child: canvas.width > box.maxWidth
              ? SingleChildScrollView(scrollDirection: Axis.horizontal, primary: false, child: view)
              : view,
        ),
      ),
    );
  }

  static const _fingers = {
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
    PointerDeviceKind.invertedStylus,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.unknown,
  };

  /// Palec podnosi klocek po przytrzymaniu, mysz od razu.
  static Map<Type, GestureRecognizerFactory> _lifting(Drag? Function(Offset global) start) => {
    DelayedMultiDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<DelayedMultiDragGestureRecognizer>(
      () => DelayedMultiDragGestureRecognizer(delay: blockLiftDelay, supportedDevices: _fingers),
      (r) => r.onStart = start,
    ),
    ImmediateMultiDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<ImmediateMultiDragGestureRecognizer>(
      () => ImmediateMultiDragGestureRecognizer(supportedDevices: {PointerDeviceKind.mouse}),
      (r) => r.onStart = start,
    ),
  };

  /// Czytnik ekranu: bloki, pola i puste miejsca jako przyciski.
  List<CustomPainterSemantics> _semantics(BlockScene s) {
    CustomPainterSemantics node(Rect r, String label, VoidCallback onTap, {bool selected = false}) =>
        CustomPainterSemantics(
          rect: Rect.fromLTRB(r.left * _scale, r.top * _scale, r.right * _scale, r.bottom * _scale),
          properties: SemanticsProperties(
            label: label,
            button: true,
            selected: selected,
            textDirection: TextDirection.ltr,
            onTap: onTap,
          ),
        );
    return [
      for (final b in s.bodies)
        node(
          b.rect,
          isHat(b.id)
              ? '${_isScene ? 'Scena' : 'Kiedy'}: ${_hatText(doc.stackOf(b.id)!)}'
              : '${doc.asideOf(b.id) == null ? '' : 'Na boku: '}${_sentence(doc.find(b.id)!)}',
          () => _select(b.id),
          selected: _sel == b.id,
        ),
      for (final f in s.fields) node(f.rect, 'Zmień: ${_fieldLabel(f.ref)}', () => unawaited(editField(f.ref))),
      for (final h in s.slots)
        if (doc.isHole(h.ref))
          node(
            h.rect,
            RuleDoc.isValueSlot(h.ref) ? 'Puste miejsce na pomiar' : 'Puste miejsce na warunek',
            () => _select(null, slot: h.ref),
          ),
      if (s.addStack != null) node(s.addStack!, 'Dodaj kolejne „Kiedy”', _addStack),
    ];
  }

  String _fieldLabel(FieldRef f) {
    final b = doc.find(f.block);
    final tokens = switch (b) {
      EventBlock() => _text.event(b),
      CondBlock() => _text.cond(b),
      OvalBlock() => _text.value(b),
      StepBlock() => _text.step(b),
      // Pola podglądu, którego nie ma jeszcze w regule, nie mają swojego bloku.
      null => switch (doc.stackOf(f.block)) {
        null => const <Token>[],
        final s => _text.hat(s),
      },
    };
    final fields = [for (final t in tokens) t is SlotToken ? t.number : t].whereType<FieldToken>();
    return fields.where((t) => t.ref == f).firstOrNull?.text ?? '';
  }

  /// Paski nad płótnem: skąd reguła, ostrzeżenia, błędy z huba.
  List<Widget> _notes() {
    final cs = Theme.of(context).colorScheme;
    Widget note(String text, {IconData icon = Icons.info_outline, bool error = false, Widget? action, Key? key}) =>
        Container(
          key: key,
          color: error ? cs.errorContainer : cs.secondaryContainer,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: [
              Icon(icon, size: 20, color: error ? cs.onErrorContainer : cs.onSecondaryContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(text, style: TextStyle(color: error ? cs.onErrorContainer : cs.onSecondaryContainer)),
              ),
              ?action,
            ],
          ),
        );
    final a = widget.initial;
    final owner = a?.owner;
    final schedule = a != null && owner == null && widget.more.isEmpty ? OutputSchedule.from(a) : null;
    return [
      for (final (i, p) in _hubProblems.indexed)
        note(p, icon: Icons.error_outline, error: true, key: i == 0 ? const Key('blockHubProblem') : null),
      if (_fromDraft)
        note(
          'To szkic z tego urządzenia, hub go jeszcze nie zna.',
          key: const Key('blockDraftNote'),
          action: _isNew
              ? null
              : TextButton(
                  onPressed: () {
                    _mutate(() => doc = _fromHub()..loadAside(doc.asideJson()));
                    setState(() => _fromDraft = false);
                  },
                  child: const Text('Wersja z huba'),
                ),
        ),
      if (!_hasHub && doc.stacks.single.steps.any((s) => !_phoneRuns(s)))
        note(
          'Bez huba scenę wykonuje telefon. Umie tylko ustawić urządzenie, uruchomić inną scenę i poczekać '
          'najwyżej minutę; reszta bloków potrzebuje huba.',
          icon: Icons.warning_amber,
          key: const Key('blockPhoneNote'),
        ),
      if (owner != null) note('Reguła z ekranu urządzenia „${_catalog.deviceName(owner)}”. Tam też ją zmienisz.'),
      if (schedule != null)
        note('To harmonogram urządzenia „${_catalog.deviceName(schedule.device)}”. Zmienisz go też na jego ekranie.'),
      if (doc.stacks.map((s) => s.timerNotLast).nonNulls.firstOrNull case final timer?)
        note(
          'Daj „uruchom timer $timer” na koniec stosu. Gdy timer skończy, zanim stos się skończy, ten koniec przepadnie.',
          icon: Icons.warning_amber,
          key: const Key('blockTimerNote'),
        ),
      if (doc.stacks.any((s) => s.restartBreaksDelay))
        note(
          'Każde kolejne zdarzenie przerwie odliczanie, nawet gdy warunek „jeżeli” nie będzie spełniony.',
          icon: Icons.warning_amber,
          key: const Key('blockRestartNote'),
        ),
      if (doc.stacks.any(
        (s) => s.when.any((w) => clockPressCollides(_catalog.device(w.json['device'])?.config, w.json)),
      ))
        note('$clockRadioPressWarning.', icon: Icons.warning_amber),
    ];
  }

  /// Krok, który telefon wykona sam, bez huba ([DeviceHub.runScene]).
  static bool _phoneRuns(StepBlock s) =>
      s is LeafStep &&
      !s.skipped &&
      switch (s.kind) {
        StepKind.set || StepKind.bubble || StepKind.scene => true,
        StepKind.delay => (s.json['delay'] as num) <= maxPhoneDelay,
        _ => false,
      };

  /// Komunikat: w telefonie nad regułą (jak w makiecie), w szerokim oknie na dole, gdzie nic nie zasłania.
  Widget _messageCard({required bool bottom}) {
    final cs = Theme.of(context).colorScheme;
    return Positioned(
      left: 14,
      right: 14,
      top: bottom ? null : 10,
      bottom: bottom ? 18 : null,
      child: IgnorePointer(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Semantics(
              liveRegion: true,
              child: Material(
                key: const Key('blockMessage'),
                color: cs.inverseSurface,
                elevation: 4,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Text(_message!, style: TextStyle(color: cs.onInverseSurface)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbar({bool column = false}) {
    final actions = _actions();
    final hint = _slot == null
        ? null
        : (RuleDoc.isValueSlot(_slot!)
              ? 'Puste miejsce: wybierz pomiar (owal).'
              : 'Puste miejsce: wybierz warunek albo operator.');
    if (actions.isEmpty && hint == null) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    Widget button(_Action a, {bool filled = false, bool short = false}) => Padding(
      padding: const EdgeInsets.all(3),
      child: OutlinedButton.icon(
        key: Key('block-${a.id}'),
        onPressed: a.run,
        icon: Icon(a.icon, size: 18),
        label: Text(
          short ? 'Usuń' : a.label,
          semanticsLabel: a.label,
          maxLines: column ? null : 1,
          overflow: column ? null : TextOverflow.ellipsis,
        ),
        style: OutlinedButton.styleFrom(
          alignment: column ? Alignment.centerLeft : null,
          foregroundColor: filled
              ? cs.onErrorContainer
              : a.delete
              ? cs.error
              : null,
          backgroundColor: filled ? cs.errorContainer : null,
          side: filled ? BorderSide.none : null,
          padding: column ? null : const EdgeInsets.symmetric(horizontal: 14),
        ),
      ),
    );
    // Na pasku usuwanie jest zawsze widoczne, z lewej; reszta się przewija, a całość jest też pod „⋯”.
    final first = column ? null : actions.where((a) => a.delete).firstOrNull;
    final buttons = [
      if (hint != null) Padding(padding: const EdgeInsets.all(8), child: Text(hint)),
      for (final a in actions)
        if (a != first) button(a),
    ];
    return column
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: buttons)
        : Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHigh,
              border: Border(top: BorderSide(color: cs.outlineVariant)),
            ),
            child: LayoutBuilder(
              builder: (_, box) => Row(
                children: [
                  // „Kiedy” ma i zdarzenie, i cały stos; na wąskim ekranie „Usuń” to zdarzenie.
                  if (first != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(7, 3, 0, 3),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: box.maxWidth * 0.55),
                        child: button(first, filled: true, short: box.maxWidth < 500),
                      ),
                    ),
                  Expanded(
                    child: SingleChildScrollView(
                      key: const Key('blockTools'),
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.fromLTRB(first == null ? 7 : 0, 3, 7, 3),
                      child: Row(children: buttons),
                    ),
                  ),
                  if (actions.length > 1)
                    Builder(
                      builder: (context) => IconButton(
                        key: const Key('blockActions'),
                        tooltip: 'Wszystkie czynności',
                        icon: const Icon(Icons.more_horiz),
                        onPressed: () {
                          final b = context.findRenderObject()! as RenderBox;
                          unawaited(_showActions(b.localToGlobal(Offset.zero) & b.size, _actions));
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
  }

  Widget _groupButton(int i, {required bool rail}) {
    final g = _groupList[i], on = i == _group, cs = Theme.of(context).colorScheme;
    final fill = BlockPalette.fill(g.color);
    return Semantics(
      selected: on,
      button: true,
      child: InkWell(
        key: Key('blockGroup-${g.color.name}'),
        onTap: () => setState(() => _group = i),
        child: Container(
          constraints: BoxConstraints(minWidth: rail ? 84 : 66, maxWidth: rail ? 84 * _scale : double.infinity),
          padding: const EdgeInsets.fromLTRB(4, 7, 4, 5),
          decoration: BoxDecoration(
            border: rail
                ? Border(left: BorderSide(width: 4, color: on ? fill : Colors.transparent))
                : Border(bottom: BorderSide(width: 3, color: on ? fill : Colors.transparent)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(8)),
                child: Icon(BlockPalette.icons[g.color], size: 20, color: BlockPalette.onFill(g.color)),
              ),
              const SizedBox(height: 2),
              Text(
                g.name,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: on ? cs.onSurface : cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _shelfList(double width) {
    final g = _groupList[_group];
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(dragDevices: _fingers),
      child: ListView(
        key: PageStorageKey('shelf-${g.color.name}'),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
        children: [
          if (g.color == BlockColor.variable && (_vars?.hub.canConfig ?? false))
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton.icon(
                  key: const Key('shelfNewVariable'),
                  onPressed: () => unawaited(_createVariable()),
                  icon: const Icon(Icons.add),
                  label: const Text('Nowa zmienna'),
                ),
              ),
            ),
          if (g.hint != null) Text(g.hint!),
          for (final (i, item) in g.items.indexed) _shelfPiece(i, item, width - 24),
        ],
      ),
    );
  }

  Widget _shelfPiece(int i, ShelfItem item, double width) {
    final painter = BlockPiecePainter(
      layoutPiece(item.block, _text, _font, (width / _scale).clamp(200.0, 340.0)),
      colors: BlockPalette.of(context),
      scale: _scale,
    );
    final key = GlobalObjectKey(item);
    final (label, _) = switch (item.block) {
      final IfStep s => (s.otherwise == null ? 'jeżeli … to' : 'jeżeli … to … w przeciwnym razie', 0),
      final b => (_text.sentence(RuleDoc.empty(), b), 0),
    };
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        button: true,
        label: 'Dodaj: $label',
        onTap: () => addFromShelf(item),
        excludeSemantics: true,
        child: RawGestureDetector(
          key: Key('shelf-$i'),
          behavior: HitTestBehavior.opaque,
          gestures: {
            TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              TapGestureRecognizer.new,
              (r) => r.onTap = () => addFromShelf(item),
            ),
            ..._lifting(
              (global) => _liftFromShelf(
                item,
                global,
                (key.currentContext!.findRenderObject()! as RenderBox).globalToLocal(global),
              ),
            ),
          },
          child: Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: FittedBox(
              key: key,
              fit: BoxFit.scaleDown,
              child: CustomPaint(size: painter.size, painter: painter),
            ),
          ),
        ),
      ),
    );
  }

  /// Półka; w czasie przeciągania klocka z reguły jest koszem.
  Widget _shelf({required bool wide}) {
    final cs = Theme.of(context).colorScheme, d = _drag;
    final bin = d != null && !d.fresh;
    return Material(
      color: cs.surface,
      child: Stack(
        key: _bin,
        children: [
          if (wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [for (var i = 0; i < _groupList.length; i++) _groupButton(i, rail: true)],
                  ),
                ).constrained(88),
                const VerticalDivider(width: 1),
                Expanded(child: LayoutBuilder(builder: (_, b) => _shelfList(b.maxWidth))),
              ],
            )
          else
            Column(
              children: [
                SingleChildScrollView(
                  key: const Key('blockGroups'),
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [for (var i = 0; i < _groupList.length; i++) _groupButton(i, rail: false)]),
                ),
                Expanded(child: LayoutBuilder(builder: (_, b) => _shelfList(b.maxWidth))),
              ],
            ),
          if (bin)
            Positioned.fill(
              child: ColoredBox(
                color: BlockPalette.fill(BlockColor.note).withValues(alpha: d.overBin ? 1 : 0.9),
                child: Center(
                  child: Text(
                    'Upuść tutaj, żeby usunąć',
                    key: const Key('blockBin'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: d.overBin ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Prawa kolumna na szerokim oknie: zaznaczony blok i przebieg próby.
  Widget _side() {
    final theme = Theme.of(context), b = doc.find(_sel);
    return Material(
      color: theme.colorScheme.surface,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Text('Zaznaczony blok', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          if (_sel == null && _slot == null)
            const Text(
              'Kliknij blok, żeby go zmienić albo usunąć; prawy przycisk otwiera menu. '
              'Nowe bloki przeciągnij z lewej albo kliknij.',
            )
          else if (b != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(doc.asideOf(b.id) == null ? _sentence(b) : '${_sentence(b)}\n\n$_asideText'),
            ),
          _toolbar(column: true),
          const Divider(height: 28),
          Text('Przebieg próby', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          if (_trial.isEmpty)
            const Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: 'Próba ('),
                  // Znaku ▶ nie ma w Roboto; ikona ta sama co na przycisku.
                  WidgetSpan(alignment: PlaceholderAlignment.middle, child: Icon(Icons.play_arrow_outlined, size: 18)),
                  TextSpan(text: ') pokaże blok po bloku, co by się stało. Niczym nie steruje.'),
                ],
              ),
            ),
          for (final (i, s) in _trial.indexed)
            if (_trialAt < 0 || i <= _trialAt)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(s.text, style: i == _trialAt ? const TextStyle(fontWeight: FontWeight.w600) : null),
              ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    _scale = (MediaQuery.textScalerOf(context).scale(15) / 15).clamp(1.0, 1.6);
    _font = Theme.of(context).textTheme.bodyMedium!;
    _signalBook = null;
    return PopScope(
      canPop: (!_unsaved && !_wrote) || _saving,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_leave());
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.delete): _deleteSelected,
          const SingleActivator(LogicalKeyboardKey.backspace): _deleteSelected,
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () => _step(_undo, _redo),
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): () => _step(_redo, _undo),
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): () => _step(_redo, _undo),
          if (_sel != null || _slot != null) const SingleActivator(LogicalKeyboardKey.escape): () => _select(null),
        },
        child: Focus(
          focusNode: _focus,
          autofocus: true,
          child: Scaffold(
            resizeToAvoidBottomInset: false,
            appBar: AppBar(
              titleSpacing: 0,
              title: Semantics(
                button: true,
                child: InkWell(
                  key: const Key('blockTitle'),
                  onTap: _rename,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      doc.name.isEmpty ? (_isScene ? 'Nowa scena' : _newRuleName) : doc.name,
                      style: size.width < blockWideWidth
                          ? Theme.of(context).textTheme.titleSmall?.copyWith(height: 1.15)
                          : Theme.of(context).textTheme.titleMedium,
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              actions: [
                for (final (key, tip, icon, on) in [
                  ('undo', 'Cofnij', Icons.undo, _undo.isEmpty ? null : () => _step(_undo, _redo)),
                  ('redo', 'Ponów', Icons.redo, _redo.isEmpty ? null : () => _step(_redo, _undo)),
                  (
                    'trial',
                    _trialAt >= 0 ? 'Przerwij próbę' : 'Próba (niczym nie steruje)',
                    _trialAt >= 0 ? Icons.stop : Icons.play_arrow_outlined,
                    _testing ? null : () => unawaited(_toggleTrial()),
                  ),
                ])
                  IconButton(
                    key: Key('block-$key'),
                    tooltip: tip,
                    visualDensity: const VisualDensity(horizontal: -2),
                    icon: Icon(icon),
                    onPressed: on,
                  ),
                FilledButton(
                  key: const Key('blockSave'),
                  onPressed: _saving ? null : _save,
                  style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 16)),
                  child: const Text('Zapisz'),
                ),
                PopupMenuButton<String>(
                  key: const Key('blockMenu'),
                  onSelected: _menu,
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'rename', child: Text('Zmień nazwę')),
                    if (!_isScene) ...[
                      CheckedPopupMenuItem(value: 'enabled', checked: doc.enabled, child: const Text('Włączona')),
                      const PopupMenuItem(value: 'mode', child: Text('Gdy reguła już trwa…')),
                    ],
                    if ((widget.openForm != null || widget.openSceneForm != null) && doc.fitsForm)
                      const PopupMenuItem(value: 'form', child: Text('Edytuj w formularzu')),
                    if (!_isNew && !doc.changed && (_isScene || widget.service!.canAsk))
                      const PopupMenuItem(value: 'run', child: Text('Uruchom naprawdę…')),
                  ],
                ),
              ],
            ),
            body: MouseRegion(
              onEnter: (_) => _browserMenu(over: true),
              onExit: (_) => _browserMenu(over: false),
              child: LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth >= blockWideWidth, side = box.maxWidth >= 1120;
                  final canvas = Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: KeyedSubtree(
                            key: _viewport,
                            child: LayoutBuilder(builder: (_, b) => _canvasView(b)),
                          ),
                        ),
                        if (_message != null) _messageCard(bottom: wide),
                      ],
                    ),
                  );
                  final middle = Column(children: [..._notes(), canvas, if (!side) _toolbar()]);
                  if (!wide) {
                    // Półka jak w makiecie, na niskim ekranie trochę niższa.
                    final shelf = (size.height * 0.31).clamp(170.0, 238.0);
                    return SafeArea(
                      top: false,
                      child: Column(
                        children: [
                          Expanded(child: middle),
                          const Divider(height: 1),
                          SizedBox(height: shelf, child: _shelf(wide: false)),
                        ],
                      ),
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(width: 400, child: _shelf(wide: true)),
                      const VerticalDivider(width: 1),
                      Expanded(child: middle),
                      if (side) ...[const VerticalDivider(width: 1), SizedBox(width: 300, child: _side())],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

extension on Widget {
  Widget constrained(double width) => SizedBox(width: width, child: this);
}

/// Podniesiony klocek: przekazuje ruch palca edytorowi.
class _BlockDrag extends Drag {
  _BlockDrag(this.editor);

  final BlockEditorScreenState editor;

  @override
  void update(DragUpdateDetails details) => editor._dragTo(details.globalPosition);

  @override
  void end(DragEndDetails details) => editor._drop();

  @override
  void cancel() => editor._drop(cancel: true);
}

class _CanvasPainter extends CustomPainter {
  _CanvasPainter(this.scene, this.scale, this.colors, this.nodes);

  final BlockScene scene;
  final double scale;
  final BlockPalette colors;
  final List<CustomPainterSemantics> nodes;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = colors.work);
    final dot = Paint()..color = colors.dot;
    for (var y = 10.0; y < size.height; y += 20) {
      for (var x = 10.0; x < size.width; x += 20) {
        canvas.drawCircle(Offset(x, y), 1.2, dot);
      }
    }
    canvas.scale(scale);
    scene.paint(canvas);
  }

  @override
  SemanticsBuilderCallback get semanticsBuilder =>
      (_) => nodes;

  @override
  bool shouldRepaint(_CanvasPainter old) => true;

  @override
  bool shouldRebuildSemantics(_CanvasPainter old) => true;
}
