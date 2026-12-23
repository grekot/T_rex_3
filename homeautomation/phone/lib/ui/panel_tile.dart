// Podgląd kafla i przodu panelu z przyciskami w obu wyglądach panelu, kolory jak w firmware (SmartTermostatOLED
// nodes/panel src/Gui.cpp i src/TilePaint.cpp). „Czarne klawisze”: ciemny klawisz z jasną obwódką, włączony świeci
// ciepło. „Kolorowy OLED”: czarny kafel z cienką ramką, włączony w kolorze rodzaju urządzenia. Fiolet ma tylko
// automatyka, pusty klawisz to blady obrys.

import 'package:flutter/material.dart';

import '../controllers/device_hub.dart';
import '../models/panel.dart';
import 'app_icons.dart';

/// Ekran panelu.
const panelScreenColor = Colors.black;
const _text = Color(0xFFF4F6FA);
const _dim = Color(0xFFA0A8B8);
const _dotOff = Color(0xFF5C6476);
const _signal = Color(0xFFC9A0FF);

/// Wygląd kafli panelu (Config i State `look`).
enum PanelLook {
  keys('Czarne klawisze'),
  oled('Kolorowy OLED');

  const PanelLook(this.label);
  final String label;

  static PanelLook? of(Object? wire) => values.where((l) => l.name == wire).firstOrNull;
}

/// Ikony panelu spoza katalogu aplikacji (firmware tools/gen_icons.py: radio, tree, all-off, next, vol, signal).
const panelExtraIcons = <AppIcon>[
  AppIcon('radio', 'Radio', Icons.radio, 'Panel'),
  AppIcon('tree', 'Choinka', Icons.park_outlined, 'Panel'),
  AppIcon('all-off', 'Wyłącz wszystko', Icons.highlight_off, 'Panel'),
  AppIcon('next', 'Następna', Icons.skip_next, 'Panel'),
  AppIcon('vol', 'Głośność', Icons.volume_up_outlined, 'Panel'),
  AppIcon('signal', 'Sygnał', Icons.campaign_outlined, 'Panel'),
];

/// Ikony do wyboru dla klawisza panelu: katalog aplikacji i dodatkowe panelu.
List<AppIcon> get panelIcons => [...appIcons, ...panelExtraIcons];

AppIcon? panelIcon(String? key) =>
    key == null ? null : appIcon(key) ?? panelExtraIcons.where((i) => i.key == key).firstOrNull;

/// Kolor włączonego kafla w „Kolorowym OLED” z klucza ikony (firmware tileHue): dźwięk zieleń, sprzęty błękit, reszta
/// bursztyn.
Color panelHue(String? icon) => switch (icon) {
  'radio' || 'speaker' || 'vol' || 'next' => const Color(0xFF48DCA0),
  'tv' ||
  'power' ||
  'socket' ||
  'energy' ||
  'coffee' ||
  'kitchen' ||
  'laundry' ||
  'water' ||
  'fan' ||
  'frost' ||
  'humidity' ||
  'pool' ||
  'relay' ||
  'router' ||
  'hub' ||
  'node' => const Color(0xFF5CBAFF),
  _ => const Color(0xFFFFB84D),
};

enum PanelTileLook { off, on, radio, scene, signal, empty, offline }

typedef PanelTileState = ({PanelTileLook look, String sub});

/// Wygląd kafla z klawisza i stanu urządzeń w hubie (podgląd; panel liczy to sam z `ext`).
PanelTileState panelTileState(PanelButton? b, DeviceHub? hub) {
  if (b == null || b.isEmpty) return (look: PanelTileLook.empty, sub: '');
  final a = b.press ?? b.hold!;
  if (a.isScene && b.show == null) return (look: PanelTileLook.scene, sub: 'scena');
  if (a.isEvent && b.show == null) return (look: PanelTileLook.signal, sub: 'automatyka');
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

/// Kolory kafla: tło, ramka, ikona, nazwa, drugi wiersz.
typedef _Paint = ({Color fill, Color edge, double line, Color icon, Color name, Color sub});

_Paint _paint(PanelLook style, PanelTileLook look, String? icon) {
  final on = look == PanelTileLook.on || look == PanelTileLook.radio;
  if (style == PanelLook.oled) {
    final hue = panelHue(icon);
    return (
      fill: Colors.black,
      edge: switch (look) {
        _ when on => hue,
        PanelTileLook.empty => const Color(0xFF1E1F22),
        PanelTileLook.offline => const Color(0xFF28292C),
        _ => const Color(0xFF54565A),
      },
      line: on ? 2 : 1,
      icon: switch (look) {
        _ when on => hue,
        PanelTileLook.signal => _signal,
        PanelTileLook.offline => const Color(0xFF54555A),
        _ => const Color(0xFFE2E2DE),
      },
      name: on ? Colors.white : (look == PanelTileLook.offline ? const Color(0xFF82848A) : const Color(0xFFE2E2DE)),
      sub: switch (look) {
        _ when on => hue,
        PanelTileLook.signal => _signal,
        PanelTileLook.offline => const Color(0xFFF0705C),
        _ => const Color(0xFF96989C),
      },
    );
  }
  return (
    fill: switch (look) {
      _ when on => const Color(0xFF2E2418),
      PanelTileLook.empty => Colors.transparent,
      PanelTileLook.offline => const Color(0xFF151617),
      _ => const Color(0xFF212225),
    },
    edge: switch (look) {
      _ when on => const Color(0xFFFFD080),
      PanelTileLook.empty => const Color(0xFF2C2D30),
      PanelTileLook.offline => const Color(0xFF333332),
      _ => const Color(0xFF96948E),
    },
    line: on ? 2 : (look == PanelTileLook.empty ? 1 : 1.6),
    icon: on
        ? const Color(0xFFFFCE78)
        : (look == PanelTileLook.offline ? const Color(0xFF4C4B48) : const Color(0xFFECE6DA)),
    name: look == PanelTileLook.offline ? const Color(0xFFA0A2A8) : Colors.white,
    sub: switch (look) {
      _ when on => const Color(0xFFFFCC80),
      PanelTileLook.signal => _signal,
      PanelTileLook.offline => const Color(0xFFF4826E),
      _ => const Color(0xFFCECAC2),
    },
  );
}

/// Kafel jak na panelu (131 × 95 px ekranu, skalowany do [width]).
class PanelTile extends StatelessWidget {
  const PanelTile({
    super.key,
    required this.button,
    this.hub,
    this.width = 131,
    this.left = true,
    this.onTap,
    this.style = PanelLook.keys,
    this.sample,
  });

  final PanelButton? button;
  final PanelLook style;

  /// Stan na pokaz zamiast prawdziwego.
  final PanelTileState? sample;
  final DeviceHub? hub;
  final double width;

  /// Klawisz po lewej: ikona przy lewej krawędzi, napisy od lewej (jak firmware).
  final bool left;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final k = width / 131;
    final st = sample ?? panelTileState(button, hub);
    final b = button, c = _paint(style, st.look, b?.icon);
    // „Czarne klawisze”: włączony świeci.
    final glow = style == PanelLook.keys && (st.look == PanelTileLook.on || st.look == PanelTileLook.radio);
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
          color: c.fill,
          borderRadius: BorderRadius.circular(14 * k),
          border: Border.all(color: c.edge, width: c.line * k),
        ),
        child: st.look == PanelTileLook.empty
            ? null
            : Column(
                crossAxisAlignment: align,
                children: [
                  Row(
                    textDirection: left ? TextDirection.ltr : TextDirection.rtl,
                    children: [
                      Icon(
                        icon ?? Icons.crop_square,
                        size: 36 * k,
                        color: c.icon,
                        shadows: glow ? [Shadow(color: const Color(0x99FFBE60), blurRadius: 10 * k)] : null,
                      ),
                      const Spacer(),
                      if (hold != null) Icon(hold, size: 16 * k, color: c.sub),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    b?.label ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.name, fontSize: 19 * k, fontWeight: FontWeight.w500, height: 1.1),
                  ),
                  Text(
                    st.sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.sub, fontSize: 14 * k, height: 1.2),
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
    this.style = PanelLook.keys,
  });

  final PanelPage page;
  final int pageIndex;
  final int pageCount;
  final DeviceHub? hub;
  final String? selected;
  final ValueChanged<String>? onKey;
  final double width;
  final PanelLook style;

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
      color: panelScreenColor,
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
                        style: style,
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
                    decoration: BoxDecoration(color: i == pageIndex ? _text : _dotOff, shape: BoxShape.circle),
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
