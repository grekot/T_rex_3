import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'login_tab.dart';

LoginTab createLoginTab() => _BrowserTab();

/// Podstrona ewelink.html oddaje kod przez BroadcastChannel - dochodzi tylko do kart z tego samego adresu.
class _BrowserTab implements LoginTab {
  _BrowserTab() {
    _channel.onmessage = _received.toJS;
  }

  @override
  String? expected;

  final _channel = web.BroadcastChannel('homeautomation-ewelink');
  final _replies = StreamController<EwelinkReply>.broadcast();

  void _received(web.MessageEvent e) {
    final data = e.data.dartify();
    if (data is! Map || data['kind'] != 'reply' || expected == null || data['state'] != expected) return;
    if (_replies.isClosed || !_replies.hasListener) return;
    String? text(String k) => data[k] is String ? data[k] as String : null;
    _replies.add(EwelinkReply(code: text('code'), region: text('region'), state: text('state')));
    // Podstrona wie wtedy, że ktoś odebrał kod.
    _channel.postMessage({'kind': 'taken', 'state': text('state')}.jsify());
  }

  @override
  String? get pageAddress => Uri.base.resolve('ewelink.html').toString();

  @override
  bool open(Uri page) => web.window.open(page.toString(), '_blank') != null;

  @override
  Stream<EwelinkReply> get replies => _replies.stream;

  @override
  void dispose() {
    _channel.close();
    unawaited(_replies.close());
  }
}
