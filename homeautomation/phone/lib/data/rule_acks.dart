// Potwierdzenia reguł z huba na żywo i zdanie o ostatnim zapisie przez chmurę (strona i telefon poza domem).

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/rule_status.dart';
import 'cloud_store.dart';

/// Co wiadomo o ostatnim zapisie.
enum SyncKind {
  /// Zapisane w bazie, czekamy na hub.
  waiting,

  /// Hub offline: pobierze zmiany po powrocie.
  offline,

  /// Hub nie odpowiedział na polecenie albo je odrzucił.
  noAnswer,

  /// Hub dostał polecenie, ale nie potwierdził, że przyjął zmiany.
  unconfirmed,

  /// Hub przyjął zmiany.
  confirmed,

  /// Hub nie przyjął zmian albo ich nie wykonuje.
  rejected,

  /// W bazie albo w hubie jest już inna, nowsza wersja.
  replaced,
}

typedef SyncNote = ({SyncKind kind, String text});

/// Zapisany dokument: nazwa i `updatedAt`; `deleted` = usunięty.
typedef SavedDoc = ({String name, int? at, bool deleted});

/// Gałąź `devices/{hub}/rules` na żywo. Słucha bazy tylko wtedy, gdy ktoś słucha jego.
class RuleAcks extends ChangeNotifier {
  RuleAcks({
    required this.store,
    required this.homeId,
    required this.hubId,
    this.scenes = false,
    this.settleTime = const Duration(seconds: 25),
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final CloudStore store;
  final String homeId;
  final String hubId;

  /// Dotyczy scen, nie automatyk.
  final bool scenes;

  /// Po tym czasie mówimy, że hub jeszcze nie potwierdził. Nasłuch zostaje: odpowiedź może przyjść później.
  final Duration settleTime;
  final DateTime Function() clock;

  /// Ostatnie zapisy, o których mówi [note]: id → co zapisano.
  final _saved = <String, ({SavedDoc doc, DateTime when})>{};
  DateTime? _savedAt;
  bool _disposed = false;
  Timer? _late;

  Object? _rules, _fw;
  final _subs = <StreamSubscription<Object?>>[];
  HubRuleStatus _status = HubRuleStatus(null, null);

  HubRuleStatus get status => _status;

  @override
  void addListener(VoidCallback listener) {
    final first = !hasListeners;
    super.addListener(listener);
    if (first) _listen();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _stop();
  }

  void _listen() {
    final path = 'homes/$homeId/devices/$hubId';
    void watch(String key, void Function(Object?) set) => _subs.add(
      store.watch('$path/$key').listen((v) {
        set(v);
        _status = HubRuleStatus(_rules, _fw);
        notifyListeners();
      }, onError: (_) {}),
    );
    watch('rules', (v) => _rules = v);
    watch('info/fw', (v) => _fw = v);
    _wait();
  }

  /// Zapisano (albo usunięto) dokument [id]. Dawniejsze zapisy, na które hub już odpowiedział, schodzą z [note];
  /// świeże zostają, bo stosy jednej automatyki zapisują się po kolei.
  void track(String id, SavedDoc doc) {
    if (_disposed) return;
    final now = _savedAt = clock();
    _saved
      ..removeWhere((id, s) => now.difference(s.when) >= settleTime && _of(id, s.doc).ack != RuleAck.waiting)
      ..[id] = (doc: doc, when: now);
    _wait();
    notifyListeners();
  }

  RuleStatus _of(String id, SavedDoc d) => status.of(id, updatedAt: d.at, deleted: d.deleted, scene: scenes);

  /// Stan dokumentu z listy; null = nie ma o czym mówić (hub wykonuje tę wersję albo nie potwierdza reguł).
  RuleStatus? remark(String id, int? updatedAt) {
    final s = status.of(id, updatedAt: updatedAt, scene: scenes);
    return s.ack == RuleAck.unsupported || (s.ack == RuleAck.runs && !s.hasRemarks) ? null : s;
  }

  Duration get _left => _savedAt == null ? Duration.zero : settleTime - clock().difference(_savedAt!);

  void _wait() {
    _late?.cancel();
    _late = _saved.isEmpty || !hasListeners || _left <= Duration.zero ? null : Timer(_left, _elapsed);
  }

  /// Licznik liczy pełne milisekundy i na Androidzie, Linuksie i w przeglądarce budzi się ułamek przed czasem.
  /// Bez ponowienia „czekam” zostałoby na ekranie na zawsze. Zegar czytamy raz: między dwoma odczytami czas mógłby
  /// się skończyć i nikt by się o tym nie dowiedział.
  void _elapsed() {
    final left = _left;
    if (left <= Duration.zero) return notifyListeners();
    _late = Timer(left + const Duration(milliseconds: 1), _elapsed);
  }

  void _stop() {
    _late?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    _stop();
    super.dispose();
  }

  /// Zdanie o ostatnich zapisach; null = nic nie zapisano albo hub nie potwierdza reguł. [live] - hub jest online.
  SyncNote? note({bool live = true}) {
    if (!status.supported || _saved.isEmpty) return null;
    final all = [for (final e in _saved.entries) (name: '„${e.value.doc.name}”', status: _of(e.key, e.value.doc))];
    // Stosy jednej automatyki mają tę samą nazwę.
    String said(bool Function(RuleStatus s) which) => {
      for (final x in all)
        if (which(x.status)) '${x.name}: ${x.status.text(scene: scenes)}',
    }.join(' ');
    bool any(RuleAck a) => all.any((x) => x.status.ack == a);

    if (all.any((x) => x.status.failed)) return (kind: SyncKind.rejected, text: said((s) => s.failed));
    if (any(RuleAck.waiting)) {
      if (!live) {
        return (
          kind: SyncKind.offline,
          text:
              'Zapisane w chmurze, ale hub jest offline. Pobierze zmiany, gdy wróci do internetu. '
              'Do tego czasu działa po staremu.',
        );
      }
      return _left <= Duration.zero
          ? (
              kind: SyncKind.unconfirmed,
              text:
                  'Zapisane w chmurze, ale hub jeszcze nie potwierdził zmian. Sam sprawdza bazę co 5 minut, '
                  'a odpowiedź pokaże się tutaj.',
            )
          : (kind: SyncKind.waiting, text: 'Zapisane w chmurze. Czekam, aż hub przyjmie zmiany…');
    }
    if (any(RuleAck.hubNewer)) {
      return (kind: SyncKind.replaced, text: 'Hub ma już nowszą wersję, zapisaną w innym miejscu. Odśwież listę.');
    }
    final remarks = said((s) => s.hasRemarks);
    return (
      kind: SyncKind.confirmed,
      text: remarks.isNotEmpty
          ? remarks
          : all.every((x) => x.status.ack == RuleAck.removed)
          ? 'Usunięte, hub już tego nie wykonuje.'
          : 'Zapisane, hub przyjął zmiany.',
    );
  }
}
