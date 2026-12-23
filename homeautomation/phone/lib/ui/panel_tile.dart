// Podgląd kafla i przodu panelu z przyciskami (SmartTermostatOLED nodes/panel, wygląd A „kafle”): te same kolory
// co firmware (src/Gui.cpp) - bursztyn = włączone, zieleń = radio gra, niebieski = scena, szary = wyłączone,
// pusty klawisz = blady obrys.

import 'package:flutter/material.dart';

import '../controllers/device_hub.dart';
import '../models/panel.dart';
import 'app_icons.dart';

const _bg = Color(0xFF10131A);
const _tileOff = Color(0xFF262B36);
const _text = Color(0xFFEEF1F6);
const _dim = Color(0xFF8C94A2);
const _on = Color(0xFFFFB74D);
const _scene = Color(0xFF7EB0FF);
const _radio = Color(0xFF78D6AA);
const _emptyEdge = Color(0xFF343946);
const _offlineEdge = Color(0xFF464C5A);

/// Ikony panelu spoza katalogu aplikacji (firmware tools/gen_icons.py: radio, tree, all-off, next, vol).
const panelExtraIcons = <AppIcon>[
  AppIcon('radio', 'Radio', Icons.radio, 'Panel'),
  AppIcon('tree', 'Choinka', Icons.park_outlined, 'Panel'),
  AppIcon('all-off', 'Wyłącz wszystko', Icons.highlight_off, 'Panel'),
  AppIcon('next', 'Następna', Icons.skip_next, 'Panel'),
  AppIcon('vol', 'Głośność', Icons.volume_up_outlined, 'Panel'),
];

/// Ikony do wyboru dla klawisza panelu: katalog aplikacji i dodatkowe panelu.
List<AppIcon> get panelIcons => [...appIcons, ...panelExtraIcons];

AppIcon? panelIcon(String? key) =>
    key == null ? null : appIcon(key) ?? panelExtraIcons.where((i) => i.key == key).firstOrNull;

/// Kolor kafla jak 30 % koloru stanu na tle (firmware blend30).
Color _blend(Color c) => Color.lerp(_bg, c, 0.30)!;

enum PanelTileLook { off, on, radio, scene, empty, offline }

/// Wygląd kafla z klawisza i stanu urządzeń w hubie (podgląd; panel liczy to sam z `ext`).
({PanelTileLook look, String sub}) panelTileState(PanelButton? b, DeviceHub? hub) {
  if (b == null || b.isEmpty) return (look: PanelTileLook.empty, sub: '');
  final a = b.press ?? b.hold!;
  if (a.isScene && b.show == null) return (look: PanelTileLook.scene, sub: 'scena');
  final p = b.statePoint;
  final ctl = p == null ? null : hub?.controller(p.device);
  final s = ctl?.stateJson;
  if (p != null && hub != null && hub.device(p.device) == null) {
    return (look: PanelTileLook.offline, sub: 'brak urządzenia');
  }
  final v = s?[p?.point];
  String second() {
    final vp = b.value;
    if (vp == null) return '';
    final x = hub?.controller(vp.device)?.stateJson?[vp.point];
    if (x == null) return '';
    final txt = x is num ? (vp.decimals != null ? x.toStringAsFixed(vp.decimals!) : '$x').replaceAll('.', ',') : '$x';
    final u = vp.unit;
    return u == null ? txt : (u.startsWith('%') || u == '°' ? '$txt$u' : '$txt $u');
  }

  final extra = second();
  if (v is bool) {
    final base = v ? 'wł.' : 'wył.';
    final look = v ? (a.key?.startsWith('radio') ?? false ? PanelTileLook.radio : PanelTileLook.on) : PanelTileLook.off;
    return (look: look, sub: extra.isEmpty ? base : '$base · $extra');
  }
  if (v != null) return (look: PanelTileLook.off, sub: extra.isEmpty ? '$v'.replaceAll('.', ',') : extra);
  return (look: PanelTileLook.off, sub: extra.isEmpty ? '—' : extra);
}

/// Kafel jak na panelu (131 × 95 px ekranu, skalowany do [width]).
class PanelTile extends StatelessWidget {
  const PanelTile({super.key, required this.button, this.hub, this.width = 131, this.left = true, this.onTap});

  final PanelButton? button;
  final DeviceHub? hub;
  final double width;

  /// Klawisz po lewej: ikona przy lewej krawędzi, napisy od lewej (jak firmware).
  final bool left;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final k = width / 131;
    final st = panelTileState(button, hub);
    final b = button;
    final (Color fill, Color? edge, Color iconC, Color subC) = switch (st.look) {
      PanelTileLook.on => (_blend(_on), _on, _on, _on),
      PanelTileLook.radio => (_blend(_radio), _radio, _radio, _radio),
      PanelTileLook.scene => (_tileOff, null, _scene, _scene),
      PanelTileLook.empty => (Colors.transparent, _emptyEdge, _dim, _dim),
      PanelTileLook.offline => (const Color(0xFF1A1E26), _offlineEdge, _dim, _dim),
      PanelTileLook.off => (_tileOff, null, _dim, _dim),
    };
    final align = left ? CrossAxisAlignment.start : CrossAxisAlignment.end;
    final icon = panelIcon(b?.icon)?.icon;
    final hold = b?.hold == null ? null : panelIcon(b!.holdIcon)?.icon ?? Icons.more_horiz;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: width,
        height: 95 * k,
        padding: EdgeInsets.fromLTRB(10 * k, 8 * k, 10 * k, 6 * k),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(12 * k),
          border: edge == null ? null : Border.all(color: edge, width: (st.look == PanelTileLook.empty ? 1 : 2) * k),
        ),
        child: st.look == PanelTileLook.empty
            ? null
            : Column(
                crossAxisAlignment: align,
                children: [
                  Row(
                    textDirection: left ? TextDirection.ltr : TextDirection.rtl,
                    children: [
                      Icon(icon ?? Icons.crop_square, size: 32 * k, color: iconC),
                      const Spacer(),
                      if (hold != null)
                        Container(
                          width: 22 * k,
                          height: 22 * k,
                          decoration: const BoxDecoration(color: Color(0xFF141820), shape: BoxShape.circle),
                          child: Icon(hold, size: 14 * k, color: _dim),
                        ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    b?.label ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: _text, fontSize: 19 * k, fontWeight: FontWeight.w500, height: 1.1),
                  ),
                  Text(
                    st.sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: subC, fontSize: 14 * k, height: 1.2),
                  ),
                ],
              ),
      ),
    );
  }
}

/// Przód panelu: ramka, 4 + 4 klawisze przy ekranie, ekran z kaflami strony, 2 klawisze stron pod ekranem.
/// [selected] - zaznaczony klawisz (obwódka); dotknięcie klawisza albo kafla - [onKey].
class PanelFront extends StatelessWidget {
  const PanelFront({
    super.key,
    required this.page,
    required this.pageIndex,
    required this.pageCount,
    this.hub,
    this.selected,
    this.onKey,
    this.width = 300,
  });

  final PanelPage page;
  final int pageIndex;
  final int pageCount;
  final DeviceHub? hub;
  final String? selected;
  final ValueChanged<String>? onKey;
  final double width;

  @override
  Widget build(BuildContext context) {
    // Proporcje jak makieta aplikacji: ekran 272 × 480 skalowany, klawisze po bokach na wysokości rzędów kafli
    final s = width / 300;
    final screenW = 150 * s, screenH = screenW * 480 / 272;
    final tileW = (screenW - 6 * s) / 2;
    final rowH = (screenH - 2 * 14 * s) / 4;
    Widget key(String k) => GestureDetector(
      key: Key('panelKey-$k'),
      onTap: onKey == null ? null : () => onKey!(k),
      child: Container(
        width: 34 * s,
        height: 34 * s,
        margin: EdgeInsets.symmetric(vertical: (rowH - 34 * s) / 2),
        decoration: BoxDecoration(
          color: const Color(0xFF26262A),
          borderRadius: BorderRadius.circular(4 * s),
          border: Border.all(
            color: selected == k ? const Color(0xFF9EC6FF) : const Color(0xFF3A3A40),
            width: selected == k ? 2 : 1,
          ),
        ),
      ),
    );
    final screen = Container(
      width: screenW,
      height: screenH,
      color: _bg,
      child: Column(
        children: [
          SizedBox(
            height: 14 * s,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 4 * s),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      page.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: _text, fontSize: 8 * s),
                    ),
                  ),
                  Text(
                    '18:42',
                    style: TextStyle(color: _dim, fontSize: 8 * s),
                  ),
                ],
              ),
            ),
          ),
          for (var r = 0; r < 4; r++)
            SizedBox(
              height: rowH,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final k in [panelKeys[r], panelKeys[4 + r]])
                    Padding(
                      padding: EdgeInsets.symmetric(vertical: (rowH - tileW * 95 / 131) / 2),
                      child: PanelTile(
                        key: Key('panelTile-$k'),
                        button: page.button(k),
                        hub: hub,
                        width: tileW,
                        left: k.startsWith('L'),
                        onTap: onKey == null ? null : () => onKey!(k),
                      ),
                    ),
                ],
              ),
            ),
          SizedBox(
            height: 14 * s,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.chevron_left, size: 8 * s, color: _dim),
                SizedBox(width: 8 * s),
                for (var i = 0; i < pageCount && pageCount > 1; i++)
                  Container(
                    width: 3 * s,
                    height: 3 * s,
                    margin: EdgeInsets.symmetric(horizontal: 1.5 * s),
                    decoration: BoxDecoration(color: i == pageIndex ? _text : _offlineEdge, shape: BoxShape.circle),
                  ),
                SizedBox(width: 8 * s),
                Icon(Icons.chevron_right, size: 8 * s, color: _dim),
              ],
            ),
          ),
        ],
      ),
    );
    return Container(
      width: width,
      padding: EdgeInsets.all(10 * s),
      decoration: BoxDecoration(
        color: const Color(0xFF3A3A3E),
        borderRadius: BorderRadius.circular(26 * s),
        border: Border.all(color: const Color(0xFFC08A4E), width: 5 * s),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Padding(
                padding: EdgeInsets.only(top: 14 * s),
                child: Column(children: [for (final k in panelKeys.take(4)) key(k)]),
              ),
              SizedBox(width: 12 * s),
              screen,
              SizedBox(width: 12 * s),
              Padding(
                padding: EdgeInsets.only(top: 14 * s),
                child: Column(children: [for (final k in panelKeys.skip(4)) key(k)]),
              ),
            ],
          ),
          SizedBox(height: 14 * s),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < 2; i++)
                Container(
                  width: 36 * s,
                  height: 8 * s,
                  margin: EdgeInsets.symmetric(horizontal: 4 * s),
                  decoration: BoxDecoration(color: const Color(0xFF26262A), borderRadius: BorderRadius.circular(4 * s)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
