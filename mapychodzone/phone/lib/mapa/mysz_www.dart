import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui';

void ustawNakladki(List<Rect> prostokaty, {required bool okno}) {
  final stan = globalContext.getProperty<JSObject?>('mapyChodzone'.toJS);
  if (stan == null) return;
  stan.setProperty('okno'.toJS, okno.toJS);
  stan.setProperty(
    'prostokaty'.toJS,
    [
      for (final r in prostokaty) [r.left.toJS, r.top.toJS, r.right.toJS, r.bottom.toJS].toJS,
    ].toJS,
  );
}

/// Regiony i mapa tła dla protokołu `mozaika://` w web/index.html (JSON z [Mozaika.jsonDlaStrony]).
void ustawRegionyWww(String json) {
  final stan = globalContext.getProperty<JSObject?>('mapyChodzone'.toJS);
  final parse = (globalContext.getProperty<JSObject>('JSON'.toJS)).getProperty<JSFunction>('parse'.toJS);
  stan?.setProperty('mozaika'.toJS, parse.callAsFunction(null, json.toJS));
}
