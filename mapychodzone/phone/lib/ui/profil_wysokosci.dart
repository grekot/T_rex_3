import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../trasa/trasa.dart';

/// Profil wysokości trasy: wysokość (oś Y) od odległości (oś X).
///
/// Z [onWskazanie] profil jest interaktywny: przesunięcie palca (w przeglądarce kursora) po profilu
/// pokazuje pionową kreskę z odległością i wysokością, a mapa – to miejsce na trasie.
/// Po puszczeniu palca (zejściu kursorem) [onWskazanie] dostaje null.
class ProfilWysokosci extends StatefulWidget {
  const ProfilWysokosci({super.key, required this.trasa, this.wysokosc = 90, this.pozycja, this.onWskazanie});

  final Trasa trasa;
  final double wysokosc;

  /// Metry od startu, w których jesteśmy (nawigacja): pionowa kreska na profilu.
  final double? pozycja;

  /// Wskazane miejsce na profilu: metry od startu, null = nic nie wskazane.
  final ValueChanged<double?>? onWskazanie;

  @override
  State<ProfilWysokosci> createState() => _ProfilWysokosciState();
}

/// Lewy margines profilu na napisy wysokości.
const _lewy = 40.0;

class _ProfilWysokosciState extends State<ProfilWysokosci> {
  double? _wskazane;

  void _wskaz(double x, double szerokosc) {
    final t = widget.trasa;
    if (t.dlugosc <= 0) return;
    final m = ((x - _lewy) / (szerokosc - _lewy)).clamp(0.0, 1.0) * t.dlugosc;
    setState(() => _wskazane = m);
    widget.onWskazanie?.call(m);
  }

  // profil znika (zmiana układu, koniec trasy), gdy coś wskazywał: kółko na mapie też znika
  @override
  void dispose() {
    if (_wskazane != null) widget.onWskazanie?.call(null);
    super.dispose();
  }

  void _pusc() {
    if (_wskazane == null) return;
    setState(() => _wskazane = null);
    widget.onWskazanie?.call(null);
  }

  @override
  Widget build(BuildContext context) {
    final schemat = Theme.of(context).colorScheme;
    final malowanie = SizedBox(
      height: widget.wysokosc,
      width: double.infinity,
      child: CustomPaint(
        painter: _Malarz(
          widget.trasa,
          schemat.primary,
          schemat.onSurfaceVariant,
          Theme.of(context).textTheme.labelSmall!,
          widget.pozycja,
          schemat.error,
          _wskazane,
          schemat.tertiary,
          schemat.surface,
        ),
      ),
    );
    if (widget.onWskazanie == null) return malowanie;
    return LayoutBuilder(
      builder: (context, granice) {
        final szer = granice.maxWidth;
        return MouseRegion(
          cursor: SystemMouseCursors.precise,
          onHover: (e) => _wskaz(e.localPosition.dx, szer),
          onExit: (_) => _pusc(),
          child: GestureDetector(
            // poziomy ruch palca po profilu nie przewija panelu ani nie przesuwa mapy
            behavior: HitTestBehavior.opaque,
            onTapDown: (e) => _wskaz(e.localPosition.dx, szer),
            onTapUp: (_) {},
            onHorizontalDragStart: (e) => _wskaz(e.localPosition.dx, szer),
            onHorizontalDragUpdate: (e) => _wskaz(e.localPosition.dx, szer),
            onHorizontalDragEnd: (_) => _pusc(),
            onHorizontalDragCancel: _pusc,
            child: malowanie,
          ),
        );
      },
    );
  }
}

/// Wysokość trasy [metry] od startu (liniowo między punktami); null bez wysokości.
double? wysokoscNaTrasie(Trasa trasa, double metry) {
  PunktTrasy? poprzedni;
  for (final p in trasa.punkty) {
    if (p.wysokosc == null) continue;
    if (p.odStartu >= metry) {
      final a = poprzedni;
      if (a == null || p.odStartu == a.odStartu) return p.wysokosc;
      final t = (metry - a.odStartu) / (p.odStartu - a.odStartu);
      return a.wysokosc! + t * (p.wysokosc! - a.wysokosc!);
    }
    poprzedni = p;
  }
  return poprzedni?.wysokosc;
}

class _Malarz extends CustomPainter {
  _Malarz(
    this.trasa,
    this.kolor,
    this.kolorOsi,
    this.styl,
    this.pozycja,
    this.kolorPozycji,
    this.wskazane,
    this.kolorWskazania,
    this.tlo,
  );

  final Trasa trasa;
  final Color kolor;
  final Color kolorOsi;
  final TextStyle styl;
  final double? pozycja;
  final Color kolorPozycji;
  final double? wskazane;
  final Color kolorWskazania;
  final Color tlo;

  @override
  void paint(Canvas canvas, Size size) {
    final punkty = [
      for (final p in trasa.punkty)
        if (p.wysokosc != null) p,
    ];
    if (punkty.length < 2 || trasa.dlugosc <= 0) return;
    final hMin = trasa.najnizej!;
    final hMax = trasa.najwyzej!;
    // co najmniej 50 m zakresu, żeby płaska trasa nie wyglądała jak ściana
    final zakres = math.max(50.0, hMax - hMin);
    final szer = size.width - _lewy;
    final wys = size.height - 4;

    double xOd(double metry) => _lewy + (metry / trasa.dlugosc).clamp(0.0, 1.0) * szer;
    double yOd(double h) => 2 + wys - (h - hMin) / zakres * wys;

    final linia = Path()..moveTo(xOd(punkty.first.odStartu), yOd(punkty.first.wysokosc!));
    for (final p in punkty.skip(1)) {
      linia.lineTo(xOd(p.odStartu), yOd(p.wysokosc!));
    }
    final wypelnienie = Path.from(linia)
      ..lineTo(_lewy + szer, size.height)
      ..lineTo(_lewy, size.height)
      ..close();
    canvas.drawPath(wypelnienie, Paint()..color = kolor.withValues(alpha: 0.18));
    canvas.drawPath(
      linia,
      Paint()
        ..color = kolor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    TextPainter tekst(String t, Color c, {FontWeight? waga}) => TextPainter(
      text: TextSpan(text: t, style: styl.copyWith(color: c, fontWeight: waga)),
      textDirection: TextDirection.ltr,
    )..layout();

    void napis(String t, double y) {
      final tp = tekst(t, kolorOsi);
      tp.paint(canvas, Offset(0, y.clamp(0, size.height - tp.height)));
    }

    if (pozycja case final p?) {
      final x = xOd(p);
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = kolorPozycji
          ..strokeWidth = 2,
      );
    }

    napis('${hMax.round()} m', yOd(hMax) - 6);
    napis('${hMin.round()} m', size.height - 12);

    if (wskazane case final m?) {
      final x = xOd(m);
      final h = wysokoscNaTrasie(trasa, m);
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = kolorWskazania
          ..strokeWidth = 1.5,
      );
      if (h != null) {
        canvas.drawCircle(Offset(x, yOd(h)), 5, Paint()..color = kolorWskazania);
        canvas.drawCircle(
          Offset(x, yOd(h)),
          5,
          Paint()
            ..color = tlo
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }
      // napis przy kresce: po prawej, a przy prawym brzegu po lewej
      final tp = tekst('${opisDlugosci(m)} · ${h == null ? '–' : '${h.round()} m'}', kolorWskazania,
          waga: FontWeight.bold);
      final lewo = x + 6 + tp.width > size.width;
      final o = Offset(lewo ? x - 6 - tp.width : x + 6, 0);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(o.dx - 3, o.dy, tp.width + 6, tp.height + 2), const Radius.circular(4)),
        Paint()..color = tlo.withValues(alpha: 0.9),
      );
      tp.paint(canvas, o + const Offset(0, 1));
    }
  }

  @override
  bool shouldRepaint(_Malarz old) =>
      old.trasa != trasa || old.kolor != kolor || old.pozycja != pozycja || old.wskazane != wskazane;
}
