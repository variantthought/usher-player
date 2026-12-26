import 'dart:convert';

/// Turns captions on or off inside PeerTube's own embedded player.
///
/// On a phone Usher works directly in the player's page ([pageJs]). On the web
/// build it sends the messages of PeerTube's embed API (`api=1` in the address).
class PeerTubeEmbedCaptions {
  PeerTubeEmbedCaptions._();

  static const int _listRequestId = 7101;
  static const int _selectRequestId = 7102;

  /// PeerTube hides every caption track whose id is not the one asked for, so
  /// an id that no track has turns the captions off.
  static const String _noTrack = 'usher-off';

  static String listRequest() =>
      jsonEncode({'id': _listRequestId, 'method': 'peertube::getCaptions'});

  /// Shows the track [id], or none when [id] is null.
  static String selectRequest(String? id) => jsonEncode({
        'id': _selectRequestId,
        'method': 'peertube::setCaption',
        'params': id ?? _noTrack,
      });

  /// The answer PeerTube waits for before it listens, or null when [data] is
  /// not its greeting. Older versions send a plain "ping".
  static String? handshakeReply(String data) {
    final message = _decode(data);
    if (message?['method'] != 'peertube::__ready') return null;
    final params = message?['params'];
    if (params == 'ping') {
      return jsonEncode({'method': 'peertube::__ready', 'params': 'pong'});
    }
    if (params is Map && params['type'] == 'publish-request') {
      return jsonEncode({
        'method': 'peertube::__ready',
        'params': {'type': 'publish-reply', 'publish': <Object>[]},
      });
    }
    return null;
  }

  static bool isReady(String data) =>
      _decode(data)?['method'] == 'peertube::ready';

  /// From the answer to [listRequest]: the track in [language], else the first
  /// one. Null when a track is already showing or there is none.
  static String? trackToShow(String data, String language) {
    final message = _decode(data);
    if (message?['id'] != _listRequestId) return null;
    final result = message?['result'];
    if (result is! List) return null;
    final tracks = result.whereType<Map>().toList();
    if (tracks.any((track) => track['mode'] == 'showing')) return null;
    final ids = tracks
        .map((track) => track['id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toList();
    if (ids.isEmpty) return null;
    return ids.firstWhere(
      (id) {
        final lower = id.toLowerCase();
        return lower == language || lower.startsWith('$language-');
      },
      orElse: () => ids.first,
    );
  }

  /// Phone build: runs inside the player's page. The tracks can arrive a little
  /// after the video, so a missing player or track is tried again for a while.
  static String pageJs({required bool captionsOn, required String language}) =>
      '''
(function() {
  var on = $captionsOn, lang = ${jsonEncode(language)};
  var run = window.__usherCaptionsRun = (window.__usherCaptionsRun || 0) + 1;
  function apply(triesLeft) {
    if (run !== window.__usherCaptionsRun) return;
    var tracks = [];
    try {
      var player = document.querySelector('.video-js').player;
      tracks = Array.prototype.filter.call(player.textTracks(), function(t) {
        return t.kind === 'subtitles' || t.kind === 'captions';
      });
    } catch (_) {}
    if (!tracks.length) {
      if (triesLeft > 0) setTimeout(function() { apply(triesLeft - 1); }, 700);
      return;
    }
    if (!on) {
      tracks.forEach(function(t) { t.mode = 'disabled'; });
      return;
    }
    if (tracks.some(function(t) { return t.mode === 'showing'; })) return;
    var match = tracks.filter(function(t) {
      var l = (t.language || '').toLowerCase();
      return l === lang || l.indexOf(lang + '-') === 0;
    })[0];
    (match || tracks[0]).mode = 'showing';
  }
  apply(8);
})();
''';

  static Map<String, dynamic>? _decode(String data) {
    try {
      final decoded = jsonDecode(data);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}

/// Turns captions on or off inside the Internet Archive's own player (phone
/// build). Entry 0 of that player's caption list is "Off".
String archiveEmbedCaptionsJs({
  required bool captionsOn,
  required String language,
}) =>
    '''
(function() {
  var on = $captionsOn, lang = ${jsonEncode(language)};
  var run = window.__usherCaptionsRun = (window.__usherCaptionsRun || 0) + 1;
  function apply(triesLeft) {
    if (run !== window.__usherCaptionsRun) return;
    var player = null, list = [];
    try {
      player = window.jwplayer();
      list = player.getCaptionsList() || [];
    } catch (_) {}
    if (list.length < 2) {
      if (triesLeft > 0) setTimeout(function() { apply(triesLeft - 1); }, 700);
      return;
    }
    if (!on) {
      player.setCurrentCaptions(0);
      return;
    }
    if (player.getCurrentCaptions() > 0) return;
    var pick = 1, tag = new RegExp('(^|[^a-z])' + lang + '([^a-z]|\$)');
    for (var i = 1; i < list.length; i++) {
      var name = String(list[i].id || '').split('/').pop() + ' ' + (list[i].label || '');
      if (tag.test(name.toLowerCase())) { pick = i; break; }
    }
    player.setCurrentCaptions(pick);
  }
  apply(8);
})();
''';
