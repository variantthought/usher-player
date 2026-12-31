import 'dart:convert';

/// Lets the yellow button pause the video, and go on, in a player that can be
/// told to. A player that cannot (Odysee, Twitch and Archive's own player)
/// never attaches, and the button stays as it was.
class PlaybackRemote {
  Object? _player;
  bool Function(bool play)? _send;

  bool get isAttached => _send != null;

  /// [send] returns false when the player could not be told.
  void attach(Object player, bool Function(bool play) send) {
    _player = player;
    _send = send;
  }

  /// Does nothing when another player has attached since.
  void detach(Object player) {
    if (!identical(_player, player)) return;
    _player = null;
    _send = null;
  }

  bool play() => _send?.call(true) ?? false;
  bool pause() => _send?.call(false) ?? false;
}

/// Whether the video runs, as the yellow button shows it: "Pause" while it
/// runs, "Play" before, when paused and at the end.
class RunningState {
  /// After a tap, an older message that is still on its way is not believed.
  static const Duration _tapHold = Duration(seconds: 1);

  final DateTime Function() _clock;
  bool _isRunning = false;
  DateTime? _heldUntil;

  RunningState({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  bool get isRunning => _isRunning;

  void reset() {
    _isRunning = false;
    _heldUntil = null;
  }

  /// The user tapped the button, and the player was told.
  void tapped({required bool play}) {
    _isRunning = play;
    _heldUntil = _clock().add(_tapHold);
  }

  /// The player says whether it plays. Waiting for data changes nothing.
  /// Returns true when the button has to change.
  bool reported({required bool isPlaying, bool isWaiting = false}) {
    if (isWaiting) return false;
    if (isPlaying == _isRunning) return false;
    final heldUntil = _heldUntil;
    if (heldUntil != null && _clock().isBefore(heldUntil)) return false;
    _heldUntil = null;
    _isRunning = isPlaying;
    return true;
  }
}

/// What PeerTube's own player is told to pause, or to go on.
String peerTubePlayRequest({required bool play}) => jsonEncode({
      'id': play ? 7201 : 7202,
      'method': play ? 'peertube::play' : 'peertube::pause',
    });

/// Phone app: tells the YouTube player inside Usher's own page.
String youTubePagePlayJs({required bool play}) => '''
  (function() {
    var frame = document.getElementById('usher-yt-frame');
    if (!frame || !frame.contentWindow) return;
    try {
      frame.contentWindow.postMessage(
        JSON.stringify({ event: 'command', func: '${play ? 'playVideo' : 'pauseVideo'}', args: [], id: 1, channel: 'widget' }),
        'https://www.youtube-nocookie.com'
      );
    } catch (e) {}
  })();
''';

/// Phone app: tells the video of a page that Usher opened by itself, such as
/// PeerTube's own player.
String pageVideoPlayJs({required bool play}) => '''
  (function() {
    var video = document.querySelector('video');
    if (!video) return;
    try {
      ${play ? "var p = video.play(); if (p && p.catch) p.catch(function() {});" : 'video.pause();'}
    } catch (e) {}
  })();
''';
