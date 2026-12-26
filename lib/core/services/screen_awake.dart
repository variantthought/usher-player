import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the phone's screen on while a video plays.
///
/// Every player reports about once per second while it plays. A slow film can
/// stop reporting while it loads, so the screen stays on for [_loadingGrace]
/// without news. Once a player says it paused or ended, the screen may sleep
/// again after [_pausedGrace].
class ScreenAwake {
  ScreenAwake({Future<void> Function(bool on)? setKeepScreenOn})
      : _setKeepScreenOn = setKeepScreenOn ?? _setOnDevice;

  static const MethodChannel _channel = MethodChannel('com.usherplayer/browser');
  static const Duration _loadingGrace = Duration(minutes: 5);
  static const Duration _pausedGrace = Duration(seconds: 30);

  final Future<void> Function(bool on) _setKeepScreenOn;
  Timer? _timer;
  bool _isOn = false;
  bool _isPaused = false;

  /// The video plays, or is loading and will play by itself.
  void videoIsPlaying() {
    _isPaused = false;
    _timer?.cancel();
    _timer = Timer(_loadingGrace, release);
    if (_isOn) return;
    _isOn = true;
    _setKeepScreenOn(true);
  }

  /// The video paused or ended. Repeated calls do not extend the wait.
  void videoIsPaused() {
    if (!_isOn || _isPaused) return;
    _isPaused = true;
    _timer?.cancel();
    _timer = Timer(_pausedGrace, release);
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
