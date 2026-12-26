import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'package:web/web.dart' as web;

/// Opens the phone's or tablet's own share window. Returns false on a computer
/// or in a browser without one, where the link is copied instead.
bool openWebShareSheet({required String title, required String url}) {
  try {
    final navigator = web.window.navigator;
    if (navigator.maxTouchPoints == 0 ||
        !(navigator as JSObject).has('share')) {
      return false;
    }
    // Closing the share window without choosing is reported as an error.
    navigator
        .share(web.ShareData(title: title, url: url))
        .toDart
        .then((_) {}, onError: (_) {});
    return true;
  } catch (_) {
    return false;
  }
}

/// Changes the address the browser shows, without loading anything.
void showAddressInBrowser(String url) {
  try {
    final history = web.window.history;
    history.replaceState(history.state, '', url);
  } catch (_) {}
}
