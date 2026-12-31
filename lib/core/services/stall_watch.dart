import 'dart:async';

import 'real_view_tracker.dart';

/// Notices a video that stops to load in the middle: it should play, but it has
/// not moved for [patience]. A pause by the user is not a stop.
class StallWatch {
  static const Duration patience = Duration(seconds: 5);

  /// Called with true when the video stops to load, false when it goes on.
  final void Function(bool isStalled) onChanged;

  Timer? _timer;
  Duration? _lastPosition;
  bool _isStalled = false;

  StallWatch(this.onChanged);

  /// [saysWhenWaiting]: the player tells by itself that it waits (YouTube), so
  /// a position that stands still, as during its own ads, means nothing.
  void report(PlaybackProgress progress, {bool saysWhenWaiting = false}) {
    if (!progress.isPlaying && !progress.isWaiting) {
      reset();
      return;
    }
    if (saysWhenWaiting || progress.isLive) {
      if (progress.isWaiting) {
        _timer ??= Timer(patience, _stop);
      } else {
        reset();
      }
      return;
    }
    final position = progress.position;
    if (position == null || position == _lastPosition) return;
    _lastPosition = position;
    _timer?.cancel();
    _timer = Timer(patience, _stop);
    _set(false);
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    _lastPosition = null;
    _set(false);
  }

  void dispose() => _timer?.cancel();

  void _stop() => _set(true);

  void _set(bool isStalled) {
    if (_isStalled == isStalled) return;
    _isStalled = isStalled;
    onChanged(isStalled);
  }
}
