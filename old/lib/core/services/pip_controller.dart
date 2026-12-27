import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Zero-dependency bridge to Android Picture-in-Picture via MainActivity.
class PipController {
  PipController._() {
    if (!kIsWeb) {
      _channel.setMethodCallHandler(_handleNativeCall);
    }
  }

  static final PipController instance = PipController._();

  static const MethodChannel _channel = MethodChannel('com.usherplayer/pip');

  final ValueNotifier<bool> isInPipMode = ValueNotifier<bool>(false);
  bool? _cachedSupported;
  bool? _lastAutoEnabled;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onPipModeChanged') {
      final active = call.arguments == true;
      if (isInPipMode.value != active) {
        isInPipMode.value = active;
      }
    }
  }

  Future<bool> isSupported() async {
    if (kIsWeb) return false;
    if (_cachedSupported != null) return _cachedSupported!;
    try {
      final res = await _channel.invokeMethod<bool>('isPipSupported');
      _cachedSupported = res ?? false;
    } catch (_) {
      _cachedSupported = false;
    }
    return _cachedSupported!;
  }

  Future<void> setAutoPipEnabled(bool enabled) async {
    if (kIsWeb) return;
    if (_lastAutoEnabled == enabled) return;
    _lastAutoEnabled = enabled;
    try {
      await _channel.invokeMethod<bool>(
        'setAutoPipEnabled',
        {'enabled': enabled},
      );
    } catch (_) {}
  }

  Future<bool> enterPip({int width = 16, int height = 9}) async {
    if (kIsWeb) return false;
    try {
      final res = await _channel.invokeMethod<bool>(
        'enterPip',
        {'width': width, 'height': height},
      );
      return res ?? false;
    } catch (_) {
      return false;
    }
  }
}
