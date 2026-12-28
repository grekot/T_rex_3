// Wybór urządzenia i jego punktu w puzlach: najpierw lista urządzeń, potem tylko to, co ma wybrane.

import 'package:flutter/material.dart';

import '../data/device_icons.dart';
import '../ui/app_icons.dart';
import 'block_catalog.dart';
import 'block_layout.dart' show BlockColor, BlockPalette;
import 'block_model.dart' show varDevice;
import 'block_sheets.dart';

/// Urządzenie z tym, co można w nim wybrać.
typedef _Group = ({CatalogDevice device, List<CatalogPoint> points});

/// Podpisy urządzeń: pokój i model, bez powtarzania nazwy. Gdy dwa urządzenia o tej samej nazwie miałyby ten sam
/// podpis, dochodzi końcówka identyfikatora. [rooms] - id urządzenia → nazwa pokoju.
Map<String, String> deviceCaptions(Iterable<CatalogDevice> devices, Map<String, String> rooms) {
  String plain(String s) => s.trim().toLowerCase();
  String caption(CatalogDevice d) =>
      [?rooms[d.id], if (d.typeLabel.isNotEmpty && plain(d.typeLabel) != plain(d.name)) d.typeLabel].join(' · ');
  final seen = <String, List<CatalogDevice>>{};
  for (final d in devices) {
    seen.putIfAbsent('${plain(d.name)}\n${plain(caption(d))}', () => []).add(d);
  }
  String tail(CatalogDevice d) => d.id.split('-').last;
  return {
    for (final same in seen.values)
      for (final d in same)
        d.id: [
          if (caption(d).isNotEmpty) caption(d),
          if (same.length > 1) 'nr ${same.where((x) => tail(x) == tail(d)).length > 1 ? d.id : tail(d)}',
        ].join(' · '),
  };
}

/// Wybór punktu urządzenia. Obecny wybór ([device], [point]) otwiera listę od razu na swoim urządzeniu, chyba że
/// [browse] - wartość podpowiedziała półka, więc zaczynamy od wszystkich urządzeń.
Future<CatalogPoint?> pickPlace(
  BuildContext context,
  String title,
  BlockCatalog catalog,
  List<CatalogPoint> points, {
  String? device,
  String? point,
  bool browse = false,
  Map<String, String> rooms = const {},
}) => blockSheet<CatalogPoint>(
  context,
  title,
  (_) => _Places(catalog: catalog, points: points, device: device, point: point, browse: browse, rooms: rooms),
);

class _Places extends StatefulWidget {
  const _Places({
    required this.catalog,
    required this.points,
    required this.device,
    required this.point,
    required this.browse,
    required this.rooms,
  });

  final BlockCatalog catalog;
  final List<CatalogPoint> points;
  final String? device, point;
  final bool browse;
  final Map<String, String> rooms;

  @override
  State<_Places> createState() => _PlacesState();
}

class _PlacesState extends State<_Places> {
  final _search = TextEditingController();

  /// Wiersz, który ma być widać po zmianie widoku: obecny wybór albo urządzenie, z którego się wróciło.
  final _mark = GlobalKey();

  late final _captions = deviceCaptions(widget.catalog.devices, widget.rooms);
  late final List<_Group> _groups = _grouped(widget.points);

  /// Otwarte urządzenie; null = lista urządzeń.
  late String? _open = widget.browse
      ? null
      : _groups.where((g) => g.device.id == widget.device && g.points.length > 1).firstOrNull?.device.id;
  late String? _last = widget.device;

  /// Urządzenie otwarte z listy: „wstecz” wraca do niej, zamiast zamykać wybór.
  bool _entered = false;

  static List<_Group> _grouped(Iterable<CatalogPoint> points) {
    final byId = <String, _Group>{};
    for (final p in points) {
      byId.putIfAbsent(p.device.id, () => (device: p.device, points: [])).points.add(p);
    }
    return [...byId.values];
  }

  @override
  void initState() {
    super.initState();
    _showMark();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _showMark() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final c = _mark.currentContext;
    if (c != null) Scrollable.ensureVisible(c, alignment: 0.5);
  });

  void _go(String? device) {
    setState(() {
      _search.clear();
      _last = device ?? _open;
      _open = device;
      _entered = device != null;
    });
    _showMark();
  }

  bool _current(CatalogPoint p) => p.device.id == widget.device && p.point.key == widget.point;

  String _pointName(CatalogPoint p) =>
      p.point.key == 'on' && p.device.point('on1') != null ? 'Wszystkie' : p.point.name;

  List<_Group> _found(Iterable<String> words) => _grouped(
    widget.points.where((p) {
      final all = [
        widget.catalog.placeName(p.device.id, p.point.key),
        p.device.name,
        _pointName(p),
        ?_captions[p.device.id],
      ].join(' ').toLowerCase();
      return words.every(all.contains);
    }),
  );

  Widget _icon(CatalogDevice d) => d.id == varDevice
      ? Icon(BlockPalette.icons[BlockColor.variable])
      : Icon((appIcon(DeviceIcons.instance.of(d.id)) ?? appIcon(deviceIconKey(d.type))!).icon);

  Widget? _note(Iterable<String?> parts, {int? maxLines}) {
    final text = [
      for (final p in parts)
        if (p != null && p.isNotEmpty) p,
    ].join(' · ');
    return text.isEmpty
        ? null
        : Text(text, maxLines: maxLines, overflow: maxLines == null ? null : TextOverflow.ellipsis);
  }

  /// Wiersz urządzenia. Z jedną możliwością wybiera ją od razu, z kilkoma otwiera ich listę.
  Widget _deviceTile(_Group g, {bool found = false}) {
    final d = g.device, id = d.id, caption = _captions[id];
    final all = _groups.firstWhere((x) => x.device.id == id).points, only = all.length == 1 ? all.single : null;
    final selected = only != null ? _current(only) : id == widget.device && !found;
    final place = only == null ? null : widget.catalog.placeName(id, only.point.key);
    return ListTile(
      key: Key('place-$id'),
      selected: selected,
      leading: _icon(d),
      title: Text(d.name, style: found && only == null ? const TextStyle(fontWeight: FontWeight.w600) : null),
      subtitle: _note([if (only != null && place != d.name) _pointName(only), caption]),
      trailing: only == null ? const Icon(Icons.chevron_right) : (selected ? const Icon(Icons.check) : null),
      onTap: () => only == null ? _go(id) : Navigator.pop(context, only),
    );
  }

  /// Punkt pod swoim urządzeniem, więc bez jego nazwy.
  Widget _pointTile(CatalogPoint p, List<CatalogPoint> among, {bool found = false}) {
    final name = _pointName(p), selected = _current(p);
    // Dwa punkty o tej samej nazwie rozróżnia tylko klucz.
    final twin = among.where((x) => _pointName(x) == name).length > 1;
    return ListTile(
      key: Key('place-${p.device.id}-${p.point.key}'),
      contentPadding: found ? const EdgeInsetsDirectional.only(start: 56, end: 24) : null,
      selected: selected,
      title: Text(name),
      subtitle: twin ? Text(p.point.key) : null,
      trailing: selected ? const Icon(Icons.check) : null,
      onTap: () => Navigator.pop(context, p),
    );
  }

  Widget _list(String view, List<Widget> rows) => SingleChildScrollView(
    key: ValueKey(view),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
  );

  @override
  Widget build(BuildContext context) {
    final words = _search.text.toLowerCase().split(' ').where((w) => w.isNotEmpty).toList();
    final open = _groups.where((g) => g.device.id == _open).firstOrNull;
    final Widget body;
    if (words.isNotEmpty) {
      final rows = [
        for (final g in _found(words)) ...[
          () => _deviceTile(g, found: true),
          if (_groups.firstWhere((x) => x.device.id == g.device.id).points.length > 1)
            for (final p in g.points) () => _pointTile(p, g.points, found: true),
        ],
      ];
      body = rows.isEmpty
          ? const Padding(padding: EdgeInsets.all(20), child: Text('Nic nie pasuje.'))
          : ListView.builder(shrinkWrap: true, itemCount: rows.length, itemBuilder: (_, i) => rows[i]());
    } else if (open != null) {
      body = _list(open.device.id, [
        for (final p in open.points) KeyedSubtree(key: _current(p) ? _mark : null, child: _pointTile(p, open.points)),
      ]);
    } else if (_groups.isEmpty) {
      body = const Padding(padding: EdgeInsets.all(20), child: Text('Nie ma tu jeszcze niczego do wyboru.'));
    } else {
      body = _list('', [
        for (final g in _groups) KeyedSubtree(key: g.device.id == _last ? _mark : null, child: _deviceTile(g)),
      ]);
    }
    return PopScope(
      canPop: !_entered,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _go(null);
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.points.length > 10)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                key: const Key('blockSearch'),
                controller: _search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Szukaj wszędzie',
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Wyczyść',
                          onPressed: () => setState(_search.clear),
                          icon: const Icon(Icons.close),
                        ),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
          if (words.isEmpty && open != null) ...[
            ListTile(
              key: const Key('placeBack'),
              leading: const Icon(Icons.arrow_back, semanticLabel: 'Wszystkie urządzenia'),
              title: Text(open.device.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: _note([_captions[open.device.id]], maxLines: 1),
              trailing: _icon(open.device),
              onTap: () => _go(null),
            ),
            const Divider(height: 1),
          ],
          Flexible(child: body),
        ],
      ),
    );
  }
}
