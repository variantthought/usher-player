import 'dart:convert';

/// A single playback sample reported by any Usher player widget.
class PlaybackProgress {
  final bool isPlaying;
  final Duration? position;
  final Duration? duration;
  final bool isLive;

  /// The player waits for data: neither paused by the user nor playing.
  final bool isWaiting;

  const PlaybackProgress({
    required this.isPlaying,
    this.position,
    this.duration,
    this.isLive = false,
    this.isWaiting = false,
  });

  /// Reads the `progress` payload posted by [mediaProgressHookJs].
  factory PlaybackProgress.fromBridge(Map<String, dynamic> data) {
    return PlaybackProgress(
      isPlaying: data['isPlaying'] == true,
      position: parseSeconds(data['currentTime']),
      duration: parseSeconds(data['duration']),
      isLive: data['isLive'] == true,
    );
  }

  /// Reads the play, pause, and time messages an embedded player posts to its
  /// parent page. Returns null for any other message.
  static PlaybackProgress? tryParseEmbedMessage(String message) {
    try {
      final data = jsonDecode(message);
      if (data is! Map) return null;
      final event =
          (data['event'] ?? data['type'] ?? data['method'])?.toString();
      const playing = {
        'play',
        'playing',
        'firstframe',
        'time',
        'timeupdate',
        'progress',
      };
      const stopped = {'pause', 'paused', 'ended', 'complete'};
      final name = event?.toLowerCase();
      if (!playing.contains(name) && !stopped.contains(name)) return null;
      return PlaybackProgress(
        isPlaying: playing.contains(name) && data['paused'] != true,
        position: parseSeconds(
          data['position'] ?? data['currentTime'] ?? data['time'],
        ),
        duration: parseSeconds(data['duration']),
      );
    } catch (_) {
      return null;
    }
  }

  /// Reads the message that PeerTube's own player sends twice a second to the
  /// page around it (`api=1` in its address). Null for any other message.
  static PlaybackProgress? tryParsePeerTubeMessage(String message) {
    try {
      final data = jsonDecode(message);
      if (data is! Map || data['method'] != 'peertube::playbackStatusUpdate') {
        return null;
      }
      final params = data['params'];
      if (params is! Map) return null;
      final state = params['playbackState'];
      final duration = parseSeconds(params['duration']);
      return PlaybackProgress(
        isPlaying: state == 'playing',
        position: parseSeconds(params['position']),
        duration: duration,
        // A live video has no length.
        isLive: duration == null && state != 'unstarted',
      );
    } catch (_) {
      return null;
    }
  }

  /// Converts a JavaScript seconds value to a [Duration], or null when it is
  /// missing, negative, or not finite.
  static Duration? parseSeconds(dynamic raw) {
    final seconds =
        raw is num ? raw.toDouble() : double.tryParse(raw?.toString() ?? '');
    if (seconds == null || !seconds.isFinite || seconds < 0) return null;
    return Duration(milliseconds: (seconds * 1000).round());
  }
}

typedef PlaybackProgressCallback = void Function(PlaybackProgress progress);

/// Decides when a video counts as watched: once [watchedFraction] of its length
/// has actually been played. Seeking ahead, pausing, and buffering add nothing.
/// Streams without a length (live) count after [liveThreshold] of playback.
class RealViewTracker {
  static const double watchedFraction = 0.5;
  static const Duration liveThreshold = Duration(seconds: 30);

  /// Longest gap between two samples credited when no position is available.
  static const Duration _maxUntrackedStep = Duration(seconds: 5);

  /// Fastest playback speed offered by the supported players.
  static const int _maxPlaybackSpeed = 2;
  static const Duration _positionSlack = Duration(milliseconds: 1500);

  final Duration Function() _clock;
  Duration? _duration;
  Duration _played = Duration.zero;
  Duration? _lastSampleAt;
  Duration? _lastPosition;
  bool _wasPlaying = false;
  bool _isLive = false;

  /// [expectedDuration] is the length already known from Feed metadata.
  RealViewTracker({Duration? expectedDuration, Duration Function()? clock})
      : _duration = (expectedDuration != null && expectedDuration > Duration.zero)
            ? expectedDuration
            : null,
        _clock = clock ?? _stopwatchClock();

  static Duration Function() _stopwatchClock() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  Duration get played => _played;
  Duration? get duration => _isLive ? null : _duration;

  bool get isWatched {
    final total = duration;
    if (total == null) return _played >= liveThreshold;
    return _played.inMilliseconds >= total.inMilliseconds * watchedFraction;
  }

  /// Adds a sample and returns true once the video counts as watched.
  bool addProgress(PlaybackProgress progress) {
    final now = _clock();
    if (progress.isLive) _isLive = true;

    // Keep the longest length seen, so a short pre-roll ad cannot shrink it.
    final reported = progress.duration;
    if (reported != null && reported > (_duration ?? Duration.zero)) {
      _duration = reported;
    }

    final lastSampleAt = _lastSampleAt;
    if (_wasPlaying && lastSampleAt != null) {
      _played += _playedSince(now - lastSampleAt, progress.position);
    }

    _lastSampleAt = now;
    _lastPosition = progress.position ?? _lastPosition;
    _wasPlaying = progress.isPlaying;
    return isWatched;
  }

  Duration _playedSince(Duration elapsed, Duration? position) {
    final lastPosition = _lastPosition;
    if (!_isLive && lastPosition != null) {
      // The next sample with a position covers this step.
      if (position == null) return Duration.zero;
      final advanced = position - lastPosition;
      final isPlausible =
          advanced <= elapsed * _maxPlaybackSpeed + _positionSlack;
      return advanced > Duration.zero && isPlausible ? advanced : Duration.zero;
    }
    return elapsed < _maxUntrackedStep ? elapsed : _maxUntrackedStep;
  }
}

/// JavaScript that reports the playback of any media element on a page to the
/// WebView channel named [bridgeName], about once per second. It listens on the
/// document, so elements created after page load are covered too.
String mediaProgressHookJs(String bridgeName) => '''
  (function() {
    if (window.__usherProgressHooked) return;
    window.__usherProgressHooked = true;
    var lastSentAt = 0;
    function report(e) {
      var v = e.target;
      if (!v || typeof v.currentTime !== 'number') return;
      var now = Date.now();
      if (e.type === 'timeupdate' && now - lastSentAt < 900) return;
      if (!window.$bridgeName) return;
      lastSentAt = now;
      try {
        window.$bridgeName.postMessage(JSON.stringify({
          event: 'progress',
          isPlaying: !v.paused && !v.ended,
          currentTime: v.currentTime,
          duration: isFinite(v.duration) && v.duration > 0 ? v.duration : null,
          isLive: v.duration === Infinity
        }));
      } catch (_) {}
    }
    ['playing', 'pause', 'seeked', 'ended', 'timeupdate'].forEach(function(type) {
      document.addEventListener(type, report, true);
    });
  })();
''';
