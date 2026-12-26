import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the phone's screen on while a video plays.
///
/// Every player reports about once per second while it plays. When the reports
/// stop (paused, ended, closed), the screen may sleep again after [_grace],
/// which is long enough not to give up during buffering.
class ScreenAwake {
  ScreenAwake({Future<void> Function(bool on)? setKeepScreenOn})
      : _setKeepScreenOn = setKeepScreenOn ?? _setOnDevice;

  static const MethodChannel _channel = MethodChannel('com.usherplayer/browser');
  static const Duration _grace = Duration(seconds: 30);

  final Future<void> Function(bool on) _setKeepScreenOn;
  Timer? _timer;
  bool _isOn = false;

  void videoIsPlaying() {
    _timer?.cancel();
    _timer = Timer(_grace, release);
    if (_isOn) return;
    _isOn = true;
    _setKeepScreenOn(true);
  }

  void release() {
    _timer?.cancel();
    _timer = null;
    if (!_isOn) return;
    _isOn = false;
    _setKeepScreenOn(false);
  }

  static Future<void> _setOnDevice(bool on) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<bool>('setKeepScreenOn', {'on': on});
    } catch (_) {}
  }
}
