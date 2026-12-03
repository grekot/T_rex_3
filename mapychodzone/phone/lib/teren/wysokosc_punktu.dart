import 'model_terenu.dart';

/// Wysokość terenu (m n.p.m.) w punkcie: interpolacja dwuliniowa między środkami czterech
/// najbliższych pikseli modelu (ok. 25 m). Null poza danymi modelu.
Future<double?> wysokoscTerenu(ModelTerenu model, double lon, double lat) async {
  // środek piksela i leży w i + 0,5
  final x = lonNaPx(lon) - 0.5, y = latNaPx(lat) - 0.5;
  final x0 = x.floor(), y0 = y.floor();
  final fx = x - x0, fy = y - y0;
  Future<double?> px(int px, int py) async {
    const r = ModelTerenu.rozmiar;
    final k = await model.kafel(px ~/ r, py ~/ r);
    if (k == null) return null;
    final h = k[(py % r) * r + px % r];
    return h.isNaN ? null : h;
  }

  final a = await px(x0, y0), b = await px(x0 + 1, y0);
  final c = await px(x0, y0 + 1), d = await px(x0 + 1, y0 + 1);
  if (a == null || b == null || c == null || d == null) return a ?? b ?? c ?? d;
  return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy;
}
