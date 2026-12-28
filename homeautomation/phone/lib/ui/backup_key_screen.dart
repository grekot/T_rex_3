import 'package:flutter/material.dart';

import '../data/backup_key.dart';
import '../data/backup_key_setup.dart';
import 'secret_view.dart';

typedef BackupText = ({IconData icon, String title, String text, bool alarm});

String _date(DateTime t) =>
    '${t.day}.${t.month.toString().padLeft(2, '0')}.${t.year} '
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

BackupText describeBackup(BackupSafety s, {required bool atHome, required bool keeps, DateTime? at}) => switch (s) {
  BackupSafety.none => (
    icon: Icons.cloud_off,
    title: 'Hub nie ma jeszcze kopii ustawień',
    text: 'Zapisze ją w chmurze, gdy będzie mieć urządzenia i internet.',
    alarm: false,
  ),
  BackupSafety.plain => (
    icon: Icons.lock_open,
    title: 'Kopia ustawień huba nie jest zaszyfrowana',
    text: atHome && keeps
        ? 'Są w niej hasła i tokeny urządzeń. Załóż klucz, a odczytasz ją tylko Ty.'
        : 'Klucz do niej założysz w domu, w aplikacji.',
    alarm: false,
  ),
  BackupSafety.unfinished => (
    icon: Icons.lock_clock,
    title: 'Dokończ zakładanie klucza kopii',
    text: 'Dotychczasowa kopia nadal działa.',
    alarm: false,
  ),
  BackupSafety.sealed => (
    icon: Icons.lock,
    title: 'Kopia ustawień huba jest zaszyfrowana',
    text: ['Klucz jest w tej aplikacji i na kartce.', if (at != null) 'Kopia z ${_date(at)}.'].join(' '),
    alarm: false,
  ),
  BackupSafety.sealedElsewhere => (
    icon: Icons.lock,
    title: 'Kopia ustawień huba jest zaszyfrowana',
    text: keeps
        ? 'W tej aplikacji nie ma do niej klucza. Wpisz kod z kartki.'
        : 'Przy wymianie huba będzie potrzebny kod z kartki.',
    alarm: false,
  ),
  BackupSafety.foreign => (
    icon: Icons.gpp_maybe,
    title: 'Kopię huba zaszyfrowano innym kluczem',
    text: 'Klucz z tej aplikacji i kartki jej nie otworzy.',
    alarm: true,
  ),
  BackupSafety.plainAgain => (
    icon: Icons.gpp_maybe,
    title: 'Kopia ustawień huba znów jest jawna',
    text: 'Hub przestał szyfrować kopię Twoim kluczem.',
    alarm: true,
  ),
};

/// Klucz kopii jednego huba: co jest w chmurze i co można z tym zrobić.
class BackupKeyScreen extends StatefulWidget {
  const BackupKeyScreen({super.key, required this.setup});

  final BackupKeySetup setup;

  @override
  State<BackupKeyScreen> createState() => _BackupKeyScreenState();
}

class _BackupKeyScreenState extends State<BackupKeyScreen> {
  BackupKeySetup get s => widget.setup;

  BackupSafety? _safety;
  DateTime? _at;
  BackupKey? _mine, _pending, _shared;
  List<OldBackup> _old = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await s.status();
      final ring = await s.keys.read(s.homeId);
      final mine = await ring.key(ring.kidOf(s.hubId));
      final pending = await ring.key(ring.nextOf(s.hubId));
      final shared = await ring.shared(s.hubId);
      final old = await s.oldPlain().catchError((Object _) => const <OldBackup>[]);
      if (!mounted) return;
      setState(() {
        _error = null;
        _safety = r.safety;
        _at = r.at;
        _mine = mine;
        _pending = pending;
        _shared = shared;
        _old = old;
      });
    } on Object {
      if (mounted) setState(() => _error = 'Nie udało się sprawdzić kopii. Sprawdź internet i spróbuj ponownie.');
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted) await _load();
  }

  Future<void> _cancel() async {
    try {
      await s.cancel();
    } on Object catch (e) {
      if (mounted) setState(() => _error = '$e');
      return;
    }
    await _load();
  }

  Future<void> _change() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Założyć nowy klucz?'),
        content: const Text(
          'Powstanie nowy kod, a dotychczasowy przestanie pasować do kopii tego huba. Stary klucz działa, dopóki hub nie '
          'potwierdzi nowego.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
          FilledButton(
            key: const Key('backupKeyChangeOk'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Nowy klucz'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await _open(BackupKeySetupScreen(setup: s));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Klucz kopii huba')),
    body: ListView(padding: const EdgeInsets.all(16), children: _content(context)),
  );

  List<Widget> _content(BuildContext context) {
    final safety = _safety, cs = Theme.of(context).colorScheme;
    final error = _error == null
        ? null
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              _error!,
              key: const Key('backupKeyError'),
              style: TextStyle(color: cs.error),
            ),
          );
    if (safety == null) {
      return [
        if (error == null) const LinearProgressIndicator() else error,
        if (error != null) FilledButton(onPressed: _load, child: const Text('Spróbuj ponownie')),
      ];
    }
    final atHome = s.api != null, canSet = atHome && s.keys.keeps;
    final t = describeBackup(safety, atHome: atHome, keeps: s.keys.keeps, at: _at);
    final ink = t.alarm ? cs.onErrorContainer : null;
    final why = switch (safety) {
      BackupSafety.plain =>
        'Hub zapisuje w chmurze kopię, z której odtworzysz go po awarii. Zaszyfrowaną otworzy tylko ta aplikacja '
            'albo kod z kartki. Samo Twoje konto nie wystarczy, także komuś, kto je przejmie.',
      BackupSafety.foreign =>
        'Jeśli klucz zmieniono na innym Twoim telefonie albo komputerze, wpisz tu nowy kod. Jeśli nie, załóż klucz od '
            'nowa i sprawdź listę telefonów huba: ktoś z dostępem do niego mógł podstawić swój.',
      BackupSafety.plainAgain =>
        'Tak się dzieje po powrocie huba do starszej wersji albo wyczyszczeniu jego pamięci. Zaktualizuj hub, a potem '
            'zaszyfruj kopię ponownie. Kod na kartce się nie zmieni.',
      BackupSafety.unfinished =>
        'Hub nie potwierdził jeszcze nowego klucza. Możesz dokończyć albo zrezygnować. W obu przypadkach kopia zostaje.',
      _ => null,
    };
    Widget action(String key, IconData icon, String title, VoidCallback onTap, {String? text}) => ListTile(
      key: Key(key),
      leading: Icon(icon),
      title: Text(title),
      subtitle: text == null ? null : Text(text),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
    Widget main(String key, String text, VoidCallback onPressed) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: FilledButton(key: Key(key), onPressed: onPressed, child: Text(text)),
    );
    final mine = _mine, pending = _pending, shared = _shared;
    return [
      Card(
        color: t.alarm ? cs.errorContainer : null,
        child: ListTile(
          key: Key('backupState-${safety.name}'),
          leading: Icon(t.icon, color: ink),
          title: Text(t.title, style: TextStyle(color: ink)),
          subtitle: Text(t.text, style: TextStyle(color: ink)),
        ),
      ),
      if (why != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(why)),
      if (!canSet && safety != BackupSafety.sealed && safety != BackupSafety.sealedElsewhere)
        const Text('Klucz ustawisz tylko w sieci domowej, w aplikacji na telefonie albo komputerze.'),
      if (canSet)
        ...switch (safety) {
          BackupSafety.plain || BackupSafety.none => [
            if (shared != null)
              main(
                'backupKeyShared',
                'Użyj klucza z drugiego huba',
                () => _open(BackupKeySetupScreen(setup: s, ready: shared)),
              ),
            main(
              'backupKeyNew',
              shared == null ? 'Załóż klucz' : 'Załóż osobny klucz',
              () => _open(BackupKeySetupScreen(setup: s)),
            ),
          ],
          BackupSafety.unfinished => [
            if (pending != null)
              main('backupKeyResume', 'Dokończ', () => _open(BackupKeySetupScreen(setup: s, ready: pending))),
            TextButton(
              key: const Key('backupKeyCancel'),
              onPressed: _cancel,
              child: const Text('Zrezygnuj z nowego klucza'),
            ),
          ],
          BackupSafety.plainAgain => [
            if (mine != null)
              main('backupKeyAgain', 'Zaszyfruj ponownie', () => _open(BackupKeySetupScreen(setup: s, ready: mine))),
          ],
          BackupSafety.foreign => [
            main('backupKeyNew', 'Załóż klucz od nowa', () => _open(BackupKeySetupScreen(setup: s))),
          ],
          _ => const <Widget>[],
        },
      ?error,
      const SizedBox(height: 8),
      if (s.keys.keeps && (safety == BackupSafety.sealedElsewhere || safety == BackupSafety.foreign))
        action('backupKeyEnter', Icons.keyboard, 'Wpisz kod z kartki', () => _open(_EnterCodeScreen(setup: s))),
      if (mine != null) ...[
        action(
          'backupKeyShow',
          Icons.visibility,
          'Pokaż kod',
          () => _open(_ShowCodeScreen(code: mine)),
          text: 'Gdy trzeba zapisać go jeszcze raz',
        ),
        action(
          'backupKeyCheck',
          Icons.fact_check_outlined,
          'Sprawdź kod z kartki',
          () => _open(_CheckCodeScreen(expected: mine)),
        ),
      ],
      if (canSet && (safety == BackupSafety.sealed || safety == BackupSafety.sealedElsewhere))
        action('backupKeyChange', Icons.key, 'Nowy klucz', _change, text: 'Gdy kartka zginęła albo ktoś ją widział'),
      if (_old.isNotEmpty)
        action(
          'backupOld',
          Icons.delete_outline,
          'Jawne kopie dawnych hubów (${_old.length})',
          () => _open(OldBackupsScreen(setup: s, list: _old)),
          text: 'Leżą w chmurze niezaszyfrowane',
        ),
    ];
  }
}

class _ShowCodeScreen extends StatelessWidget {
  const _ShowCodeScreen({required this.code});

  final BackupKey code;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Kod odzyskiwania')),
    body: SecretView(
      builder: (_) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _Code(code: code),
          const SizedBox(height: 16),
          const _CodeAdvice(),
        ],
      ),
    ),
  );
}

class _Code extends StatefulWidget {
  const _Code({required this.code});

  final BackupKey code;

  @override
  State<_Code> createState() => _CodeState();
}

class _CodeState extends State<_Code> {
  late final Future<String> _text = widget.code.code();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _text,
    builder: (_, snap) => snap.data == null ? const SizedBox(height: 100) : RecoveryCodeText(snap.data!),
  );
}

class _CodeAdvice extends StatelessWidget {
  const _CodeAdvice();

  @override
  Widget build(BuildContext context) => const Text(
    'Przepisz kod na kartkę i trzymaj ją z ważnymi dokumentami, nie obok huba. Nie rób zdjęcia i nie wysyłaj kodu. '
    'Bez kartki i bez tej aplikacji kopii nie odczyta nikt.',
  );
}

class _CheckCodeScreen extends StatefulWidget {
  const _CheckCodeScreen({required this.expected});

  final BackupKey expected;

  @override
  State<_CheckCodeScreen> createState() => _CheckCodeScreenState();
}

class _CheckCodeScreenState extends State<_CheckCodeScreen> {
  bool _ok = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Sprawdź kod')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_ok)
          const ListTile(
            key: Key('recoveryCodeGood'),
            leading: Icon(Icons.check_circle),
            title: Text('Kod na kartce jest dobry'),
            subtitle: Text('Otworzy kopię tego huba.'),
          )
        else
          RecoveryCodeField(
            button: 'Sprawdź',
            onKey: (k) async {
              if (k.kid != widget.expected.kid) {
                throw const RecoveryCodeException(
                  'To kod do innego, zapewne starszego klucza. Zapisz aktualny z „Pokaż kod”.',
                );
              }
              setState(() => _ok = true);
            },
          ),
      ],
    ),
  );
}

class _EnterCodeScreen extends StatelessWidget {
  const _EnterCodeScreen({required this.setup});

  final BackupKeySetup setup;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Kod z kartki')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Aplikacja zapamięta klucz w szyfrowanym magazynie tego urządzenia i przy wymianie huba użyje go sama.',
        ),
        const SizedBox(height: 16),
        RecoveryCodeField(
          button: 'Zapamiętaj',
          onKey: (k) async {
            await setup.remember(k);
            if (context.mounted) Navigator.pop(context);
          },
        ),
      ],
    ),
  );
}

enum _Step { show, check, running, done }

/// Zakładanie klucza: kod na kartkę, przepisanie, hub. Wyjście w dowolnej chwili nie psuje działającej kopii.
class BackupKeySetupScreen extends StatefulWidget {
  const BackupKeySetupScreen({super.key, required this.setup, this.ready});

  final BackupKeySetup setup;

  /// Klucz, którego kod jest już na kartce: dokończenie, drugi hub, ponowne szyfrowanie.
  final BackupKey? ready;

  @override
  State<BackupKeySetupScreen> createState() => _BackupKeySetupScreenState();
}

class _BackupKeySetupScreenState extends State<BackupKeySetupScreen> {
  BackupKey? _key;
  late _Step _step = widget.ready == null ? _Step.show : _Step.running;
  final _lines = <String>[];
  String? _error;
  bool _clean = true;

  @override
  void initState() {
    super.initState();
    final ready = widget.ready;
    if (ready != null) {
      _key = ready;
      _run();
    } else {
      BackupKey.random().then((k) {
        if (mounted) setState(() => _key = k);
      });
    }
  }

  Future<void> _run() async {
    final key = _key!;
    setState(() {
      _step = _Step.running;
      _error = null;
      _lines
        ..clear()
        ..add('Podaję hubowi nowy klucz');
    });
    try {
      await widget.setup.propose(key);
      final clean = await widget.setup.finish(
        key,
        onStep: (t) {
          if (mounted) setState(() => _lines.add(t));
        },
      );
      if (mounted) {
        setState(() {
          _clean = clean;
          _step = _Step.done;
        });
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Klucz kopii huba')),
    body: ListView(padding: const EdgeInsets.all(16), children: _content(context)),
  );

  List<Widget> _content(BuildContext context) {
    final t = Theme.of(context).textTheme, cs = Theme.of(context).colorScheme;
    const gap = SizedBox(height: 16);
    switch (_step) {
      case _Step.show:
        return [
          Text('1 z 3 · Zapisz kod na kartce', style: t.titleMedium),
          gap,
          if (_key != null) SecretView(builder: (_) => _Code(code: _key!)),
          gap,
          const _CodeAdvice(),
          gap,
          FilledButton(
            key: const Key('backupKeyWritten'),
            onPressed: _key == null ? null : () => setState(() => _step = _Step.check),
            child: const Text('Mam kod na kartce'),
          ),
        ];
      case _Step.check:
        return [
          Text('2 z 3 · Przepisz kod z kartki', style: t.titleMedium),
          gap,
          const Text('Tak sprawdzimy, czy na kartce nie ma pomyłki.'),
          gap,
          RecoveryCodeField(
            button: 'Dalej',
            onKey: (k) async {
              if (k.kid != _key!.kid) {
                throw const RecoveryCodeException('To inny kod niż ten, który był przed chwilą na ekranie.');
              }
              // Bez czekania: pole z kodem ma zniknąć od razu
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _run();
              });
              WidgetsBinding.instance.ensureVisualUpdate();
            },
          ),
          TextButton(
            key: const Key('backupKeyBack'),
            onPressed: () => setState(() => _step = _Step.show),
            child: const Text('Pokaż kod jeszcze raz'),
          ),
        ];
      case _Step.running:
        return [
          Text(widget.ready == null ? '3 z 3 · Hub szyfruje kopię' : 'Hub szyfruje kopię', style: t.titleMedium),
          gap,
          for (final (i, l) in _lines.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: i < _lines.length - 1
                  ? Icon(Icons.check_circle, color: cs.primary)
                  : _error == null
                  ? const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3))
                  : Icon(Icons.error, color: cs.error),
              title: Text(l),
            ),
          if (_error == null)
            Text('Możesz stąd wyjść i dokończyć później. Dotychczasowa kopia zostaje do końca.', style: t.bodySmall)
          else ...[
            Text(
              _error!,
              key: const Key('backupKeySetupError'),
              style: TextStyle(color: cs.error),
            ),
            const SizedBox(height: 8),
            const Text(
              'Dotychczasowa kopia jest nienaruszona. Kod na kartce zachowaj, będzie potrzebny po dokończeniu.',
            ),
            gap,
            FilledButton(key: const Key('backupKeyRetry'), onPressed: _run, child: const Text('Spróbuj ponownie')),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Dokończę później')),
          ],
        ];
      case _Step.done:
        return [
          Card(
            child: ListTile(
              key: const Key('backupKeyDone'),
              leading: Icon(Icons.lock, color: cs.primary),
              title: const Text('Kopia jest zaszyfrowana'),
              subtitle: Text(
                _clean
                    ? 'W chmurze nie ma już jej poprzedniej wersji.'
                    : 'Hub potwierdził klucz. Poprzednią kopię usunie, gdy tylko połączy się z chmurą.',
              ),
            ),
          ),
          gap,
          const Text(
            'Po awarii huba ta aplikacja otworzy kopię sama. Gdy zginie też telefon, wystarczą Twoje konto i kod z kartki.',
          ),
          gap,
          const Text(
            'Dotąd kopia była jawna. Jeśli podejrzewasz, że ktoś miał dostęp do Twojego konta, zmień hasła urządzeń.',
          ),
          gap,
          FilledButton(
            key: const Key('backupKeyClose'),
            onPressed: () => Navigator.pop(context),
            child: const Text('Gotowe'),
          ),
        ];
    }
  }
}

/// Jawne kopie hubów, których nie ma już w domu: lista, wybór i osobne potwierdzenie.
class OldBackupsScreen extends StatefulWidget {
  const OldBackupsScreen({super.key, required this.setup, required this.list});

  final BackupKeySetup setup;
  final List<OldBackup> list;

  @override
  State<OldBackupsScreen> createState() => _OldBackupsScreenState();
}

class _OldBackupsScreenState extends State<OldBackupsScreen> {
  final _chosen = <String>{};
  String? _error;

  static String _label(OldBackup o) => o.name == null ? o.hubId : '${o.name} (${o.hubId})';

  Future<void> _delete() async {
    final list = [
      for (final o in widget.list)
        if (_chosen.contains(o.hubId)) o,
    ];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(list.length == 1 ? 'Usunąć kopię na zawsze?' : 'Usunąć kopie na zawsze (${list.length})?'),
        content: Text(
          '${list.map(_label).join('\n')}\n\nTego nie da się cofnąć. Urządzeń z tych hubów nie przeniesiesz już na nowy hub '
          'z kopii w chmurze.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Anuluj')),
          FilledButton(
            key: const Key('backupOldOk'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Usuń na zawsze'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.setup.deletePlain([for (final o in list) o.hubId]);
      if (mounted) Navigator.pop(context);
    } on Object {
      if (mounted) setState(() => _error = 'Nie udało się usunąć. Sprawdź internet i spróbuj ponownie.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Jawne kopie dawnych hubów')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'To kopie hubów, których nie ma już w domu. Są w nich hasła i tokeny urządzeń. Zostaw kopię, jeśli chcesz jeszcze '
          'przenieść z niej urządzenia na nowy hub.',
        ),
        const SizedBox(height: 8),
        for (final o in widget.list)
          CheckboxListTile(
            key: Key('backupOld-${o.hubId}'),
            contentPadding: EdgeInsets.zero,
            value: _chosen.contains(o.hubId),
            onChanged: (v) => setState(() => v == true ? _chosen.add(o.hubId) : _chosen.remove(o.hubId)),
            title: Text(_label(o)),
            subtitle: o.at == null ? null : Text('Kopia z ${_date(o.at!)}'),
          ),
        if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const Key('backupOldDelete'),
          icon: const Icon(Icons.delete_outline),
          label: const Text('Usuń zaznaczone'),
          onPressed: _chosen.isEmpty ? null : _delete,
        ),
      ],
    ),
  );
}
